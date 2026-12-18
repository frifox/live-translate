import AVFoundation
import Foundation
import SoundAnalysis

// A service is many participations: a song, a poem, a sermon. What was said in
// one is poor context for translating the next, so the app listens for where
// each begins: where singing starts or ends (macOS's own sound classifier), and
// where, after a pause, another voice speaks (a voiceprint). Tried on a whole
// service of two hours: docs/participations.md.

public enum ParticipationKind: Sendable { case song, speech }

/// Where a new participation began, in seconds since listening started.
public struct ParticipationStart: Equatable, Sendable {
    public enum Cause: String, Sendable { case song, speech, voice }
    public let cause: Cause
    public let at: Double
    /// What begins: a song, or speech (a new voice is only looked for in it).
    public var kind: ParticipationKind { cause == .song ? .song : .speech }

    public init(_ cause: Cause, at: Double) {
        self.cause = cause
        self.at = at
    }
}

/// Singing or speech, from the classifier's windows: changes once most of the
/// last ten seconds agree, so a hummed word or a cough changes nothing.
public struct SongTracker: Sendable {
    /// Windows looked at, one each 1.5 s, and how many must agree.
    static let windows = 7
    static let agreeing = 6
    /// Quieter than this in both, a window is a pause, and isn't counted.
    static let heard = 0.3

    private var recent: [(song: Bool, at: Double)] = []
    /// Whether it is a song now; nil until known.
    public private(set) var song: Bool?

    public init() {}

    /// A window beginning at `at`: how sure the classifier is of speech, and
    /// of singing or music. The change it completes, if any: not the first,
    /// which is only what was going on when listening started.
    public mutating func add(at: Double, speech: Double, song other: Double) -> ParticipationStart? {
        guard max(speech, other) >= Self.heard else { return nil }
        recent = (recent + [(other > speech, at)]).suffix(Self.windows)
        guard recent.count == Self.windows else { return nil }
        for kind in [true, false] where kind != song && recent.filter({ $0.song == kind }).count >= Self.agreeing {
            let before = song
            song = kind
            guard before != nil, let first = recent.first(where: { $0.song == kind }) else { return nil }
            return ParticipationStart(kind ? .song : .speech, at: first.at)
        }
        return nil
    }
}

/// Hears what Caption hears, and tells where participations begin.
public final class ParticipationListener: @unchecked Sendable {
    /// The voice in some audio, at `sampleRate`, as a vector of length 1.
    public typealias Voiceprint = @Sendable ([Float]) async throws -> [Float]

    public static let sampleRate = 16_000
    /// Another voice counts after a pause this long: in a poem said by a group
    /// the voices follow each other closely, and it stays one participation.
    static let pause = 2.0
    /// Seconds of the voice after the pause, compared with those before it.
    static let after = 11.0
    static let before = 30.0
    /// Less than this before the pause is too little to know a voice by.
    static let least = 5.0
    /// Voiceprints less alike than this (cosine) are two people's. In two
    /// services and two sermons one preacher's were 0.990 alike or more, and
    /// two people's 0.984 at most (docs/participations.md).
    static let alike: Float = 0.987
    /// Seconds of audio kept, for the voices on both sides of a pause.
    static let kept = 90.0

    private struct Pause {
        let from: Double
        let to: Double
    }

    private let lock = NSLock()
    private var audio: [Float] = []
    /// The samples heard before `audio`'s first.
    private var dropped = 0
    private var tracker = SongTracker()
    /// Each window's kind, for as long as its audio is kept.
    private var kinds: [(song: Bool, at: Double)] = []
    private var found: [ParticipationStart] = []
    private var pauses: [Pause] = []
    private var lastEnd: Double?
    private var lastStart = 0.0

    private let queue = DispatchQueue(label: "participations", qos: .utility)
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1)!
    private var analyzer: SNAudioStreamAnalyzer?
    private var observer: Observer?
    /// Samples given to the classifier: used on `queue`.
    private var analyzed: AVAudioFramePosition = 0

    public init() {
        guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return }
        request.windowDuration = CMTime(seconds: 3, preferredTimescale: CMTimeScale(Self.sampleRate))
        request.overlapFactor = 0.5
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let observer = Observer { [weak self] in self?.window(at: $0, speech: $1, song: $2) }
        guard (try? analyzer.add(request, withObserver: observer)) != nil else { return }
        self.analyzer = analyzer
        self.observer = observer
    }

    /// Audio as it is heard, at `sampleRate`: from the audio thread.
    public func add(_ samples: [Float]) {
        lock.withLock {
            audio += samples
            // Dropped half a minute at a time: each time moves all the rest.
            let most = Int((Self.kept + 30) * Double(Self.sampleRate))
            if audio.count > most {
                let extra = audio.count - Int(Self.kept * Double(Self.sampleRate))
                audio.removeFirst(extra)
                dropped += extra
                kinds.removeAll { $0.at < Double(dropped) / Double(Self.sampleRate) }
            }
        }
        queue.async { self.classify(samples) }
    }

    /// Sentences Caption finished, in order: where the pauses are.
    public func heard(_ sentences: [Sentence]) {
        lock.withLock {
            for sentence in sentences {
                if let lastEnd, sentence.start - lastEnd >= Self.pause {
                    pauses.append(Pause(from: lastEnd, to: sentence.start))
                }
                lastEnd = max(lastEnd ?? 0, sentence.end)
            }
        }
    }

    /// The participations found to have begun since last asked. Without a
    /// `voiceprint`, only those a song starts or ends.
    public func starts(voiceprint: Voiceprint?) async throws -> [ParticipationStart] {
        var starts = lock.withLock { () -> [ParticipationStart] in
            defer { found = [] }
            if let last = found.last { lastStart = last.at }
            return found
        }
        let ready = lock.withLock { () -> [Pause] in
            let now = Double(dropped + audio.count) / Double(Self.sampleRate)
            let ready = pauses.filter { now >= $0.to + Self.after }
            pauses.removeAll { now >= $0.to + Self.after }
            return ready
        }
        guard let voiceprint else { return starts }
        for pause in ready {
            let sides = lock.withLock { () -> ([Float], [Float])? in
                let from = max(pause.from - Self.before, lastStart)
                let to = pause.to + Self.after
                guard pause.from - from >= Self.least, !sung(from, pause.from), !sung(pause.to, to) else { return nil }
                return (samples(from, pause.from + 1), samples(pause.to - 0.5, to))
            }
            guard let sides, Double(sides.0.count) >= Self.least * Double(Self.sampleRate) else { continue }
            let one = try await voiceprint(sides.0), other = try await voiceprint(sides.1)
            let alike = zip(one, other).reduce(Float(0)) { $0 + $1.0 * $1.1 }
            guard alike < Self.alike else { continue }
            let start = ParticipationStart(.voice, at: pause.to)
            lock.withLock { lastStart = start.at }
            starts.append(start)
        }
        return starts
    }

    /// What is heard now; nil until known.
    public var kind: ParticipationKind? { lock.withLock { tracker.song.map { $0 ? .song : .speech } } }

    /// Waits until all the audio given so far is classified.
    func settle() { queue.sync {} }

    // MARK: With the lock held

    /// Whether it is mostly singing from `from` to `to`.
    private func sung(_ from: Double, _ to: Double) -> Bool {
        let within = kinds.filter { $0.at + 1.5 >= from && $0.at + 1.5 <= to }
        return within.filter(\.song).count * 2 > within.count
    }

    private func samples(_ from: Double, _ to: Double) -> [Float] {
        let index = { (time: Double) in
            min(max(Int(time * Double(Self.sampleRate)) - self.dropped, 0), self.audio.count)
        }
        return Array(audio[index(from) ..< max(index(from), index(to))])
    }

    // MARK: The classifier

    private func classify(_ samples: [Float]) {
        guard let analyzer, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        analyzer.analyze(buffer, atAudioFramePosition: analyzed)
        analyzed += AVAudioFramePosition(samples.count)
    }

    private func window(at: Double, speech: Double, song: Double) {
        lock.withLock {
            if max(speech, song) >= SongTracker.heard { kinds.append((song > speech, at)) }
            if let start = tracker.add(at: at, speech: speech, song: song) { found.append(start) }
        }
    }

    private final class Observer: NSObject, SNResultsObserving {
        private static let songs = ["singing", "choir_singing", "music"]
        private let window: (Double, Double, Double) -> Void

        init(_ window: @escaping (Double, Double, Double) -> Void) { self.window = window }

        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let result = result as? SNClassificationResult else { return }
            let sure = { (name: String) in result.classification(forIdentifier: name)?.confidence ?? 0 }
            window(result.timeRange.start.seconds, sure("speech"), Self.songs.map(sure).max() ?? 0)
        }
    }
}

/// Voiceprints from the speaker encoder inside Qwen3-TTS's weights, in a small
/// worker of its own (python/engines/voiceprint.py) in that engine's
/// environment: the voice engine itself needn't be loaded.
public final class PythonVoiceprints: @unchecked Sendable {
    private let worker: PythonWorker
    private let weights: String
    private let lock = NSLock()
    private var loading: Task<Void, Error>?

    public init(python: URL, script: URL, weights: String, environment: [String: String] = [:]) {
        worker = PythonWorker(.init(python: python, script: script, arguments: ["voiceprint"], environment: environment),
                              name: "voiceprint")
        self.weights = weights
    }

    /// The voice in `audio` (16 kHz); the first one loads the encoder.
    public func voiceprint(_ audio: [Float]) async throws -> [Float] {
        let loading = lock.withLock { () -> Task<Void, Error> in
            if let loading = self.loading { return loading }
            let task = Task { for try await _ in self.worker.request(.load, text: self.weights) {} }
            self.loading = task
            return task
        }
        try await loading.value
        var print: [Float] = []
        for try await frame in worker.request(.voiceprint, audio: audio) where frame.header.type == .audio {
            print = frame.audio
        }
        return print
    }

    public func stop() { worker.stop() }
}
