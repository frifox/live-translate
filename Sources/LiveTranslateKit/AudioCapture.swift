import AVFoundation
import CoreAudio
import Foundation

/// Listens to an input device and hands on its sound as 16 kHz mono float32,
/// the rate the recognizer takes, with a level for the meter.
public final class AudioCapture: @unchecked Sendable {
    public static let sampleRate = 16_000.0

    public enum CaptureError: LocalizedError {
        case noDevice(String)
        case deviceNotSet(OSStatus)
        case noInput
        case noConverter

        public var errorDescription: String? {
            switch self {
            case .noDevice(let uid): "The input device is not connected (\(uid))"
            case .deviceNotSet(let status): "Could not switch to the input device (Core Audio \(status))"
            case .noInput: "The input device has no channels to listen to"
            case .noConverter: "Could not convert the input to 16 kHz"
            }
        }
    }

    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                       channels: 1, interleaved: false)!

    public init() {}

    /// Starts listening to the device with `uid`, or the system's default input
    /// if nil. `samples` and `level` (0...1) are called on an audio thread.
    public func start(deviceUID: String?, samples: @escaping @Sendable ([Float]) -> Void,
                      level: @escaping @Sendable (Float) -> Void) throws {
        stop()
        let input = engine.inputNode
        if let uid = deviceUID {
            guard let device = AudioDeviceList.all().first(where: { $0.uid == uid && $0.isInput }) else {
                throw CaptureError.noDevice(uid)
            }
            var id = device.objectID
            let status = AudioUnitSetProperty(input.audioUnit!, kAudioOutputUnitProperty_CurrentDevice,
                                              kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else { throw CaptureError.deviceNotSet(status) }
        }
        // The device's own format: the node's output format still describes
        // the default input after a switch (1 ch 48 kHz for a 2 ch 44.1 kHz
        // Loopback device), and a tap in it never gets a buffer.
        let format = input.inputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw CaptureError.noInput }
        guard let converter = AVAudioConverter(from: format, to: target) else { throw CaptureError.noConverter }
        converter.downmix = true
        let target = target
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            guard let mono = Self.convert(buffer, with: converter, to: target) else { return }
            samples(mono)
            level(Self.level(mono))
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    public func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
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
