import Foundation

/// A recognizer on a Python engine: MLX in a worker process (python/worker.py
/// and the package's module in python/engines), until a Swift engine gives the
/// same words.
public final class PythonRecognitionEngine: RecognitionEngine, WorkerEngine, @unchecked Sendable {
    public static let sampleRate = 16_000
    public let kind = EngineKind.python
    private let worker: PythonWorker
    private let weights: String
    private let key: String?

    /// The MLX conversion of GigaAM-v4's RNN-T (MIT), about 476 MB.
    public static let repository = "aystream/GigaAM-v4-e2e-rnnt-mlx"

    /// `engine` is the worker's module: "gigaam_v4", or "stand_in" for tests.
    /// `weights` is a Hugging Face repository, already downloaded to the
    /// Hugging Face cache (HF_HUB_CACHE) in `environment`.
    /// `output` gets each line the worker writes to stderr.
    /// `key`: the user's API key, for a cloud captioner.
    public init(python: URL, script: URL, engine: String = "gigaam_v4", weights: String = repository, key: String? = nil,
                environment: [String: String] = [:], output: (@Sendable (String) -> Void)? = nil) {
        self.key = key
        worker = PythonWorker(.init(python: python, script: script, arguments: [engine], environment: environment),
                              name: "recognition")
        worker.output = output
        self.weights = weights
    }

    public func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws {
        for try await frame in worker.request(.load, text: weights, key: key) {
            if let value = frame.header.progress { progress(value) }
        }
        progress(LoadProgress(phase: .ready, fraction: 1))
    }

    public func unload() async { worker.stop() }

    /// Whether the worker is up: if it died, the model has to be loaded again.
    public var alive: Bool { worker.running }

    public func recognize(_ audio: [Float], language: String?, start: Double) -> AsyncThrowingStream<TimedWord, Error> {
        let replies = worker.request(.transcribe, source: language, start: start, audio: audio)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await frame in replies where frame.header.type == .word {
                        let header = frame.header
                        continuation.yield(TimedWord(header.text ?? "", start: header.start ?? 0, end: header.end ?? 0))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// A recognizer's adapter: what the app calls instead of the engine, with the
/// package's patches, each one on or off.
public struct RecognitionAdapter: Sendable {
    public let engine: any RecognitionEngine
    /// recognition.clean: disfluencies removed from what it hears.
    public var cleans: Bool
    /// recognition.foreign: short sentences without Russian, heard in noise,
    /// are dropped. Only for a recognizer of Russian alone.
    public var dropsInventedEnglish: Bool
    /// The language spoken (its tag), or nil for the engine to find out.
    public var language: String?

    public init(engine: any RecognitionEngine, cleans: Bool = true, dropsInventedEnglish: Bool = false,
                language: String? = nil) {
        self.language = language
        self.engine = engine
        self.cleans = cleans
        self.dropsInventedEnglish = dropsInventedEnglish
    }

    /// Words with times, for a Transcript's step: `start` is when the audio
    /// begins (Transcript.Recognize).
    public func words(_ audio: [Float], start: Double = 0) async throws -> [TimedWord] {
        var words: [TimedWord] = []
        for try await word in engine.recognize(audio, language: language, start: start) { words.append(word) }
        // A cancelled stream just ends: its words are only some of them.
        try Task.checkCancellation()
        return dropsInventedEnglish ? Sentences.withoutInventedEnglish(words) : words
    }

    public var clean: @Sendable (String) -> String {
        if cleans { return { TextClean.clean($0) } }
        return { $0.trimmingCharacters(in: .whitespaces) }
    }
}
