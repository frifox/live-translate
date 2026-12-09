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

/// A voice the app comes with: a reference clip and the words said in it, in
/// python/voices/<id> (voice.json and reference.wav), from the Python app.
public struct BundledVoice: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Seconds of silence between its sentences at the least: its own pace.
    public let pause: Double

    /// Each voice in `folder`, by name.
    public static func all(in folder: URL) -> [BundledVoice] {
        struct File: Decodable { let name: String; let pause: Double? }
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { item in
            guard let data = try? Data(contentsOf: item.appendingPathComponent("voice.json")),
                  let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
            return BundledVoice(id: item.lastPathComponent, name: file.name, pause: file.pause ?? 0)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
