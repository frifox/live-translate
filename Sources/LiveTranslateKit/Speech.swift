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

/// A voice cloned from a short recording: its clip and the words said in it,
/// in a folder of its own (voice.json and reference.wav). The app comes with
/// some (python/voices, from the Python app); the user adds others.
public struct ClonedVoice: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Seconds of silence between its sentences at the least: its own pace.
    public let pause: Double
    public let folder: URL
    /// Came with the app: deleting it only hides it.
    public let builtIn: Bool
    /// Taken from what Caption heard (Clone Voice), not imported from a file.
    public let cloned: Bool

    struct File: Codable {
        var name: String
        var text: String
        var pause: Double?
        /// The language spoken in the clip, as Qwen3-TTS names it: only
        /// speech in that language continues from its words (in-context
        /// cloning); any other takes just its timbre. Absent: English.
        var language: String?
        /// Taken from what Caption heard. Absent in voices from before it
        /// was kept: those with a language were.
        var cloned: Bool?
    }

    /// Each voice in `folder`'s subfolders, by name.
    public static func all(in folder: URL, builtIn: Bool) -> [ClonedVoice] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { item in
            guard let data = try? Data(contentsOf: item.appendingPathComponent("voice.json")),
                  let file = try? JSONDecoder().decode(File.self, from: data),
                  FileManager.default.fileExists(atPath: item.appendingPathComponent("reference.wav").path)
            else { return nil }
            return ClonedVoice(id: item.lastPathComponent, name: file.name, pause: file.pause ?? 1,
                               folder: item, builtIn: builtIn, cloned: file.cloned ?? (file.language != nil))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Makes a voice in a new folder in `parent`: `clip` (any audio file
    /// AVFoundation reads) as 24 kHz mono, and the words said in it.
    public static func create(named name: String, clip: URL, words: String, pause: Double = 1,
                              language: String? = nil, cloned: Bool = false,
                              in parent: URL) throws -> ClonedVoice {
        let folder = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try VoiceClip.convert(clip, to: folder.appendingPathComponent("reference.wav"))
            let file = File(name: name, text: words, pause: pause, language: language, cloned: cloned)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(file).write(to: folder.appendingPathComponent("voice.json"))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return ClonedVoice(id: folder.lastPathComponent, name: name, pause: pause, folder: folder, builtIn: false,
                           cloned: cloned)
    }

    /// Renames a voice the user added, in its voice.json.
    public static func rename(_ voice: ClonedVoice, to name: String) throws {
        let url = voice.folder.appendingPathComponent("voice.json")
        var file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        file.name = name
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(file).write(to: url, options: .atomic)
    }

    /// The same voice by another name.
    public func named(_ name: String) -> ClonedVoice {
        ClonedVoice(id: id, name: name, pause: pause, folder: folder, builtIn: builtIn, cloned: cloned)
    }
}
