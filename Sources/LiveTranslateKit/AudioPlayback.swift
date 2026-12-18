import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Plays a voice's pieces of audio, one after another, on an output device,
/// with a level for the meter.
///
/// AVAudioEngine with only its output side used, pointed at the chosen device
/// before it starts: its input side is never touched, so no input is opened.
///
/// When the output changes under it (AirPods connected become the default
/// output, a device's format changes), macOS stops the engine: it is started
/// again, on the default output or the chosen device, and what wasn't heard
/// plays on from where it stopped. Without that, nothing scheduled was ever
/// played, so nothing was ever finished, and Voice waited for it for good.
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
    /// Each scheduled piece, in order: the first is playing.
    private var tags: [UUID?] = []
    private var buffers: [AVAudioPCMBuffer] = []
    /// Where each scheduled piece starts, in frames since the player started.
    private var starts: [AVAudioFramePosition] = []
    private var scheduledFrames: AVAudioFramePosition = 0
    /// Counts restarts of the player: a piece's end from before one is ignored.
    private var generation = 0
    private var playing: UUID?
    private var onPlaying: (@Sendable (UUID?) -> Void)?
    private var onBusy: (@Sendable (Bool) -> Void)?
    private var onLevel: (@Sendable (Float) -> Void)?
    private var deviceUID: String?
    /// Told when the engine's output changed under it.
    private var observer: NSObjectProtocol?
    /// Restarts, one at a time, off the thread that tells of the change.
    private let restarts = DispatchQueue(label: "AudioPlayback.restart")
    /// Restarts done: for tests.
    public private(set) var restartCount = 0

    public init() {}

    /// Opens the device with `uid`, or the system's default output if nil, for
    /// audio at `sampleRate`. `level` (0...1) is called on an audio thread;
    /// `playing`, on any thread, with the tag of the piece now heard (nil
    /// between them), each time that changes; `busy`, whether anything is
    /// playing (a pause between pieces included), each time that changes.
    public func start(deviceUID: String?, sampleRate: Int, level: @escaping @Sendable (Float) -> Void,
                      playing: (@Sendable (UUID?) -> Void)? = nil, busy: (@Sendable (Bool) -> Void)? = nil) throws {
        onPlaying = playing
        onBusy = busy
        onLevel = level
        self.deviceUID = deviceUID
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate),
                                         channels: 1, interleaved: false) else { throw PlaybackError.format }
        self.format = format
        if let uid = deviceUID { try point(at: Self.device(uid)) }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        meter()
        engine.prepare()
        try engine.start()
        player.play()
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                          queue: nil) { [weak self] _ in
            self?.outputChanged()
        }
    }

    /// What the engine's change of output calls; tests call it too.
    func outputChanged() { restarts.async { self.restart() } }

    private func point(at device: AudioDeviceID) throws {
        var id = device
        guard let unit = engine.outputNode.audioUnit else { throw PlaybackError.format }
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else { throw PlaybackError.deviceNotSet(status) }
    }

    /// The level, from what the mixer sends out, in the mixer's format now.
    private func meter() {
        let mixer = engine.mainMixerNode
        let level = onLevel
        mixer.installTap(onBus: 0, bufferSize: 2048, format: mixer.outputFormat(forBus: 0)) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            level?(AudioCapture.level(samples))
        }
    }

    /// The output changed and the engine stopped: started again, with what
    /// wasn't heard yet scheduled again, the piece cut off from where it was.
    /// A start that keeps failing (the device a moment from ready) is tried a
    /// few times; if it never does, what was to play is dropped, so no one
    /// waits for it.
    private func restart() {
        guard let format, observer != nil else { return }
        let heard = player.lastRenderTime.flatMap { player.playerTime(forNodeTime: $0) }?.sampleTime ?? 0
        let pieces = lock.withLock { () -> [(UUID?, AVAudioPCMBuffer, AVAudioFramePosition)] in
            let pieces = (0 ..< tags.count).map { (tags[$0], buffers[$0], starts[$0]) }
            generation += 1
            queued = 0
            tags = []
            buffers = []
            starts = []
            scheduledFrames = 0
            playing = nil
            return pieces
        }
        player.stop()
        engine.stop()
        engine.mainMixerNode.removeTap(onBus: 0)
        if let uid = deviceUID, let device = try? Self.device(uid) { try? point(at: device) }
        engine.connect(player, to: engine.mainMixerNode, format: format)
        meter()
        var started = false
        for attempt in 0 ..< 5 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.2) }
            engine.prepare()
            if (try? engine.start()) != nil {
                started = true
                break
            }
        }
        restartCount += 1
        guard started else {
            if !pieces.isEmpty { finishedAll() }
            return
        }
        player.play()
        for (index, piece) in pieces.enumerated() {
            var buffer = piece.1
            if index == 0, heard > piece.2 {
                let skip = AVAudioFrameCount(min(Int64(buffer.frameLength), heard - piece.2))
                guard skip < buffer.frameLength,
                      let rest = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength - skip)
                else { continue }
                rest.frameLength = buffer.frameLength - skip
                rest.floatChannelData![0].update(from: buffer.floatChannelData![0] + Int(skip), count: Int(rest.frameLength))
                buffer = rest
            }
            schedule(buffer, tag: piece.0)
        }
        if !pieces.isEmpty, lock.withLock({ queued == 0 }) { finishedAll() }
    }

    /// Plays `samples` once those before them have played; while they play,
    /// `tag` is the one heard.
    public func play(_ samples: [Float], tag: UUID? = nil) {
        guard let format, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        schedule(buffer, tag: tag)
    }

    /// Under no lock.
    private func schedule(_ buffer: AVAudioPCMBuffer, tag: UUID?) {
        let (now, started, generation) = lock.withLock { () -> (UUID??, Bool, Int) in
            queued += 1
            tags.append(tag)
            buffers.append(buffer)
            starts.append(scheduledFrames)
            scheduledFrames += AVAudioFramePosition(buffer.frameLength)
            return (tags.count == 1 ? changed(to: tag) : nil, queued == 1, self.generation)
        }
        if started { onBusy?(true) }
        if let now { onPlaying?(now) }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.played(generation)
        }
    }

    /// The tag of the piece heard now.
    public var current: UUID? { lock.withLock { playing } }

    /// Drops everything given to play and not heard yet, except the rest of
    /// what is heard now (a sentence plays to its end): the tags dropped, in
    /// order, each once.
    @discardableResult
    public func dropUnheard() -> [UUID] {
        guard format != nil else { return [] }
        let heard = player.lastRenderTime.flatMap { player.playerTime(forNodeTime: $0) }?.sampleTime ?? 0
        let (dropped, kept) = lock.withLock { () -> ([UUID], [(UUID?, AVAudioPCMBuffer, AVAudioFramePosition)]) in
            // The piece heard now and those after it with the same tag.
            var keep = 0
            if let playing {
                while keep < tags.count, tags[keep] == playing { keep += 1 }
            }
            var dropped: [UUID] = []
            for tag in tags.dropFirst(keep) {
                if let tag, tag != playing, !dropped.contains(tag) { dropped.append(tag) }
            }
            return (dropped, (0 ..< keep).map { (tags[$0], buffers[$0], starts[$0]) })
        }
        guard !dropped.isEmpty else { return [] }
        lock.withLock {
            generation += 1
            queued = 0
            tags = []
            buffers = []
            starts = []
            scheduledFrames = 0
            playing = nil
        }
        player.stop()
        player.play()
        // What is heard now, from where it was.
        for (index, piece) in kept.enumerated() {
            var buffer = piece.1
            if index == 0, let format, heard > piece.2 {
                let skip = AVAudioFrameCount(min(Int64(buffer.frameLength), heard - piece.2))
                guard skip < buffer.frameLength,
                      let rest = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength - skip)
                else { continue }
                rest.frameLength = buffer.frameLength - skip
                rest.floatChannelData![0].update(from: buffer.floatChannelData![0] + Int(skip), count: Int(rest.frameLength))
                buffer = rest
            }
            schedule(buffer, tag: piece.0)
        }
        if kept.isEmpty { finishedAll() }
        return dropped
    }

    /// Stops what is heard now and drops everything given to play; the
    /// device stays open for what is given next.
    public func dropAll() {
        guard format != nil else { return }
        let had = lock.withLock { () -> Bool in
            let had = queued > 0
            generation += 1
            queued = 0
            tags = []
            buffers = []
            starts = []
            scheduledFrames = 0
            playing = nil
            return had
        }
        player.stop()
        player.play()
        if had { finishedAll() }
    }

    /// Silence enough that what plays next starts at least `seconds` after
    /// what played before: none if that ended long enough ago.
    public func pause(_ seconds: Double) {
        guard let format, seconds > 0 else { return }
        let (busy, since) = lock.withLock { (queued > 0, Date().timeIntervalSince(finished)) }
        let silence = busy ? seconds : seconds - since
        guard silence > 0.01 else { return }
        play([Float](repeating: 0, count: Int(silence * format.sampleRate)), tag: nil)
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
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        player.stop()
        engine.mainMixerNode.removeTap(onBus: 0)
        engine.stop()
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            queued = 0
            tags = []
            buffers = []
            starts = []
            playing = nil
            defer { self.waiting = [] }
            return self.waiting
        }
        waiting.forEach { $0.resume() }
        onPlaying?(nil)
        onBusy?(false)
    }

    /// Nothing is left to play: whoever waits for that is told.
    private func finishedAll() {
        let done = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            finished = Date()
            defer { waiting = [] }
            return waiting
        }
        onPlaying?(nil)
        onBusy?(false)
        done.forEach { $0.resume() }
    }

    private func played(_ generation: Int) {
        let (done, now) = lock.withLock { () -> ([CheckedContinuation<Void, Never>]?, UUID??) in
            guard generation == self.generation else { return (nil, nil) }
            queued = max(0, queued - 1)
            if !tags.isEmpty {
                tags.removeFirst()
                buffers.removeFirst()
                starts.removeFirst()
            }
            let now = changed(to: tags.first ?? nil)
            guard queued == 0 else { return ([], now) }
            finished = Date()
            defer { waiting = [] }
            return (waiting, now)
        }
        guard let done else { return }
        if let now { onPlaying?(now) }
        if !done.isEmpty || lock.withLock({ queued == 0 }) { onBusy?(false) }
        done.forEach { $0.resume() }
    }

    /// The tag heard is now `tag`: it, if that's a change. Under the lock.
    private func changed(to tag: UUID?) -> UUID?? {
        guard tag != playing else { return nil }
        playing = tag
        return .some(tag)
    }

    private static func device(_ uid: String) throws -> AudioDeviceID {
        guard let device = AudioDeviceList.all().first(where: { $0.uid == uid && $0.isOutput }) else {
            throw PlaybackError.noDevice(uid)
        }
        return device.objectID
    }
}
