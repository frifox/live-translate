import Foundation

/// A voice on a Python engine: Qwen3-TTS on MLX in a worker process
/// (python/worker.py and the package's module in python/engines).
public final class PythonSpeechEngine: SpeechEngine, WorkerEngine, @unchecked Sendable {
    public let kind = EngineKind.python
    /// What the worker says it speaks at; Qwen3-TTS's 24 kHz until it does.
    public private(set) var sampleRate = 24_000
    private let worker: PythonWorker
    private let weights: String

    /// `engine` is the worker's module: "qwen3_tts". `weights` is a Hugging
    /// Face repository, already downloaded to the Hugging Face cache
    /// (HF_HUB_CACHE) in `environment`. `output` gets each line the worker
    /// writes to stderr.
    public init(python: URL, script: URL, engine: String, weights: String,
                environment: [String: String] = [:], output: (@Sendable (String) -> Void)? = nil) {
        worker = PythonWorker(.init(python: python, script: script, arguments: [engine], environment: environment),
                              name: "voice")
        worker.output = output
        self.weights = weights
    }

    public func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws {
        for try await frame in worker.request(.load, text: weights) {
            if let value = frame.header.progress { progress(value) }
        }
        progress(LoadProgress(phase: .ready, fraction: 1))
    }

    public func unload() async { worker.stop() }

    public var alive: Bool { worker.running }

    /// The request's speech, in pieces as it is generated. Stopping reading
    /// stops the worker generating it.
    public func synthesize(_ request: SpeechRequest) -> AsyncThrowingStream<[Float], Error> {
        let replies = worker.request(.synthesize, text: request.text, language: request.language,
                                     voice: request.voice, sampling: request.sampling.isEmpty ? nil : request.sampling)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await frame in replies where frame.header.type == .audio {
                        if let rate = frame.header.sampleRate { self.sampleRate = rate }
                        continuation.yield(frame.audio)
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
