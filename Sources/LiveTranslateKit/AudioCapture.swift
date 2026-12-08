import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Listens to an input device and hands on its sound as 16 kHz mono float32,
/// the rate the recognizer takes, with a level for the meter.
///
/// On Core Audio's input unit (AUHAL) with only its input side turned on, and
/// pointed at the chosen device before it starts: no other device is opened.
/// AVAudioEngine opened the default input first, and with AirPods as the
/// default that put them in their headset mode, the Mac's sound going mono;
/// the switch also stopped the engine, and the captions froze.
public final class AudioCapture: @unchecked Sendable {
    public static let sampleRate = 16_000.0

    public enum CaptureError: LocalizedError {
        case noDevice(String)
        case noDefaultInput
        case deviceNotSet(OSStatus)
        case noInput
        case noConverter
        case unit(String, OSStatus)

        public var errorDescription: String? {
            switch self {
            case .noDevice(let uid): "The input device is not connected (\(uid))"
            case .noDefaultInput: "There is no input device to listen to"
            case .deviceNotSet(let status): "Could not switch to the input device (Core Audio \(status))"
            case .noInput: "The input device has no channels to listen to"
            case .noConverter: "Could not convert the input to 16 kHz"
            case .unit(let step, let status): "Could not listen to the input device: \(step) (Core Audio \(status))"
            }
        }
    }

    private struct Listening {
        let uid: String?
        let samples: @Sendable ([Float]) -> Void
        let level: @Sendable (Float) -> Void
    }

    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                       channels: 1, interleaved: false)!
    /// Starts, stops and restarts, one at a time.
    private let queue = DispatchQueue(label: "AudioCapture")
    private var listening: Listening?

    // The open unit and what its input callback uses, on the audio thread.
    private var unit: AudioUnit?
    private var device = AudioDeviceID(kAudioObjectUnknown)
    private var rendered: AVAudioPCMBuffer?
    private var converter: AVAudioConverter?
    /// Property listeners: on the device (its rate, channels, being there),
    /// and on the system's default input when that is what's listened to.
    private var watching: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    public init() {}

    deinit {
        close()
    }

    /// Starts listening to the device with `uid`, or the system's default input
    /// if nil. `samples` and `level` (0...1) are called on an audio thread.
    public func start(deviceUID: String?, samples: @escaping @Sendable ([Float]) -> Void,
                      level: @escaping @Sendable (Float) -> Void) throws {
        try queue.sync {
            close()
            let listening = Listening(uid: deviceUID, samples: samples, level: level)
            try open(listening)
            self.listening = listening
        }
    }

    public func stop() {
        queue.sync {
            listening = nil
            close()
        }
    }

    // MARK: The unit

    private func open(_ listening: Listening) throws {
        let id = try resolve(listening.uid)
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw CaptureError.unit("no input unit", -1)
        }
        var made: AudioUnit?
        try check("make the unit", AudioComponentInstanceNew(component, &made))
        guard let unit = made else { throw CaptureError.unit("make the unit", -1) }
        do {
            // Input on (element 1), output off (element 0): nothing is played,
            // and no output device is opened.
            var on: UInt32 = 1, off: UInt32 = 0
            try set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, "turn on input")
            try set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, "turn off output")
            var deviceID = id
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                              kAudioUnitScope_Global, 0, &deviceID,
                                              UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else { throw CaptureError.deviceNotSet(status) }

            // The device's own format, then the same as float32 for us.
            var hardware = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try check("read the device's format",
                      AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1,
                                           &hardware, &size))
            guard hardware.mSampleRate > 0, hardware.mChannelsPerFrame > 0,
                  let format = AVAudioFormat(standardFormatWithSampleRate: hardware.mSampleRate,
                                             channels: hardware.mChannelsPerFrame)
            else { throw CaptureError.noInput }
            var client = format.streamDescription.pointee
            try set(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, "set the format")

            var most: UInt32 = 0
            size = UInt32(MemoryLayout<UInt32>.size)
            AudioUnitGetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0,
                                 &most, &size)
            guard let rendered = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(most, 8192)),
                  let converter = AVAudioConverter(from: format, to: target)
            else { throw CaptureError.noConverter }
            converter.downmix = true

            var callback = AURenderCallbackStruct(inputProc: inputArrived,
                                                  inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
            try set(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback,
                    "set the callback")

            self.unit = unit
            self.device = id
            self.rendered = rendered
            self.converter = converter
            try check("start the unit", AudioUnitInitialize(unit))
            try check("start the unit", AudioOutputUnitStart(unit))
        } catch {
            self.unit = nil
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            throw error
        }
        watch(id, followingDefault: listening.uid == nil)
    }

    private func close() {
        for (object, address, block) in watching {
            var address = address
            AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
        }
        watching = []
        if let unit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        unit = nil
        rendered = nil
        converter = nil
        device = AudioDeviceID(kAudioObjectUnknown)
    }

    /// On the audio thread: take the frames that came in, convert, hand on.
    fileprivate func arrived(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                             _ time: UnsafePointer<AudioTimeStamp>, _ frames: UInt32) -> OSStatus {
        guard let unit, let rendered, let converter, let listening,
              frames <= rendered.frameCapacity else { return noErr }
        rendered.frameLength = frames
        let buffers = UnsafeMutableAudioBufferListPointer(rendered.mutableAudioBufferList)
        for index in buffers.indices {
            buffers[index].mDataByteSize = frames * UInt32(MemoryLayout<Float>.size)
        }
        let status = AudioUnitRender(unit, flags, time, 1, frames, rendered.mutableAudioBufferList)
        guard status == noErr, let mono = Self.convert(rendered, with: converter, to: target) else { return status }
        listening.samples(mono)
        listening.level(Self.level(mono))
        return noErr
    }

    // MARK: Changes

    /// The device changing rate or channels, going away and coming back, or
    /// (listening to the default) another device becoming the default: open
    /// again, in its format then.
    private func watch(_ id: AudioDeviceID, followingDefault: Bool) {
        let restart: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.restart() }
        var addresses: [(AudioObjectID, AudioObjectPropertyAddress)] = [
            (id, AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                            mScope: kAudioObjectPropertyScopeGlobal,
                                            mElement: kAudioObjectPropertyElementMain)),
            (id, AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                            mScope: kAudioDevicePropertyScopeInput,
                                            mElement: kAudioObjectPropertyElementMain)),
            (id, AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive,
                                            mScope: kAudioObjectPropertyScopeGlobal,
                                            mElement: kAudioObjectPropertyElementMain)),
        ]
        if followingDefault {
            addresses.append((AudioObjectID(kAudioObjectSystemObject),
                              AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                         mScope: kAudioObjectPropertyScopeGlobal,
                                                         mElement: kAudioObjectPropertyElementMain)))
        }
        for (object, address) in addresses {
            var address = address
            if AudioObjectAddPropertyListenerBlock(object, &address, queue, restart) == noErr {
                watching.append((object, address, restart))
            }
        }
    }

    /// On `queue`. A few tries a moment apart: the device may be settling.
    private func restart() {
        guard let listening else { return }
        close()
        for attempt in 0..<10 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.3) }
            guard self.listening != nil else { return }
            if (try? open(listening)) != nil { return }
        }
    }

    // MARK: Helpers

    private func resolve(_ uid: String?) throws -> AudioDeviceID {
        if let uid {
            guard let device = AudioDeviceList.all().first(where: { $0.uid == uid && $0.isInput }) else {
                throw CaptureError.noDevice(uid)
            }
            return device.objectID
        }
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                                &size, &id)
        guard status == noErr, id != kAudioObjectUnknown else { throw CaptureError.noDefaultInput }
        return id
    }

    private func check(_ step: String, _ status: OSStatus) throws {
        guard status == noErr else { throw CaptureError.unit(step, status) }
    }

    private func set<Value>(_ unit: AudioUnit, _ property: AudioUnitPropertyID, _ scope: AudioUnitScope,
                            _ element: AudioUnitElement, _ value: inout Value, _ step: String) throws {
        try check(step, AudioUnitSetProperty(unit, property, scope, element, &value,
                                             UInt32(MemoryLayout<Value>.size)))
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter,
                                to target: AVAudioFormat) -> [Float]? {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
    }

    /// Loudness as the meter shows it: -60 dBFS and below is 0, 0 dBFS is 1.
    static func level(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
        guard rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 60) / 60))
    }
}

/// The input unit's callback: a C function, so it finds its capture through
/// the pointer it was given.
private func inputArrived(_ refCon: UnsafeMutableRawPointer,
                          _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                          _ time: UnsafePointer<AudioTimeStamp>, _ bus: UInt32, _ frames: UInt32,
                          _ data: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    Unmanaged<AudioCapture>.fromOpaque(refCon).takeUnretainedValue().arrived(flags, time, frames)
}
