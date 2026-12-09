import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Plays a voice's pieces of audio, one after another, on an output device,
/// with a level for the meter.
///
/// AVAudioEngine with only its output side used, pointed at the chosen device
/// before it starts: its input side is never touched, so no input is opened.
public final class AudioPlayback: @unchecked Sendable {
    public enum PlaybackError: LocalizedError {
        case noDevice(String)
        case deviceNotSet(OSStatus)
        case format

        public var errorDescription: String? {
            switch self {
            case .noDevice(let uid): "The output device is not connected (\(uid))"
            case .deviceNotSet(let status): "Could not switch to the output device (Core Audio \(status))"
            case .format: "Could not play the voice's audio"
            }
        }
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private let lock = NSLock()
    /// Pieces scheduled and not played yet.
    private var queued = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// When the last of what was given to play finished.
    private var finished = Date.distantPast

    public init() {}

    /// Opens the device with `uid`, or the system's default output if nil, for
    /// audio at `sampleRate`. `level` (0...1) is called on an audio thread.
    public func start(deviceUID: String?, sampleRate: Int, level: @escaping @Sendable (Float) -> Void) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate),
                                         channels: 1, interleaved: false) else { throw PlaybackError.format }
        self.format = format
        if let uid = deviceUID {
            var id = try Self.device(uid)
            guard let unit = engine.outputNode.audioUnit else { throw PlaybackError.format }
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else { throw PlaybackError.deviceNotSet(status) }
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        let mixer = engine.mainMixerNode
        mixer.installTap(onBus: 0, bufferSize: 2048, format: mixer.outputFormat(forBus: 0)) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            level(AudioCapture.level(samples))
        }
        engine.prepare()
        try engine.start()
        player.play()
    }

    /// Plays `samples` once those before them have played.
    public func play(_ samples: [Float]) {
        guard let format, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        lock.withLock { queued += 1 }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.played() }
    }

    /// Silence enough that what plays next starts at least `seconds` after
    /// what played before: none if that ended long enough ago.
    public func pause(_ seconds: Double) {
        guard let format, seconds > 0 else { return }
        let (busy, since) = lock.withLock { (queued > 0, Date().timeIntervalSince(finished)) }
        let silence = busy ? seconds : seconds - since
        guard silence > 0.01 else { return }
        play([Float](repeating: 0, count: Int(silence * format.sampleRate)))
    }

    /// Returns once everything given to play has played.
    public func drained() async {
        await withCheckedContinuation { continuation in
            let now = lock.withLock { () -> Bool in
                if queued == 0 { return true }
                waiting.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
    }

    public func stop() {
        player.stop()
        engine.mainMixerNode.removeTap(onBus: 0)
        engine.stop()
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            queued = 0
            defer { self.waiting = [] }
            return self.waiting
        }
        waiting.forEach { $0.resume() }
    }

    private func played() {
        let done = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            queued = max(0, queued - 1)
            guard queued == 0 else { return [] }
            finished = Date()
            defer { waiting = [] }
            return waiting
        }
        done.forEach { $0.resume() }
    }

    private static func device(_ uid: String) throws -> AudioDeviceID {
        guard let device = AudioDeviceList.all().first(where: { $0.uid == uid && $0.isOutput }) else {
            throw PlaybackError.noDevice(uid)
        }
        return device.objectID
    }
}
