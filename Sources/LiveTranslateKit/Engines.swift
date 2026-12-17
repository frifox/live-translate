import Foundation

// The engine layer: runs a model, nothing else. One interface per model, each
// with a Swift (MLX Swift, in the app) and a Python (MLX, in a worker)
// implementation. Every engine streams its output and stops when the stream's
// consumer stops reading: that is cancel. An adapter needs both to make its
// checks as the output is produced.

/// The three models, one per stage of the pipeline.
public enum Model: String, CaseIterable, Identifiable, Sendable, Codable {
    case recognition, translation, voice
    public var id: Self { self }

    public var name: String {
        switch self {
        case .recognition: "GigaAM-v4"
        case .translation: "MADLAD-400-MT"
        case .voice: "Qwen3-TTS"
        }
    }

    public var role: String {
        switch self {
        case .recognition: "Speech recognition"
        case .translation: "Translation"
        case .voice: "Voice"
        }
    }

    public var symbol: String {
        switch self {
        case .recognition: "waveform"
        case .translation: "character.bubble"
        case .voice: "speaker.wave.2"
        }
    }

    /// What is known of its weights, for the Models page.
    public var weights: String {
        switch self {
        case .recognition: "236M parameters, RNN-T"
        case .translation: "3B to 10B parameters, bf16"
        case .voice: "1.7B parameters, Base"
        }
    }

    /// The engine it starts on.
    public var startingEngine: EngineKind { .python }
}

public enum EngineKind: String, CaseIterable, Sendable, Codable {
    case swift, python
    public var name: String { self == .swift ? "Swift" : "Python" }
}

/// Where loading is. A Python engine reports it from its worker.
public struct LoadProgress: Equatable, Sendable, Codable {
    public enum Phase: String, Sendable, Codable { case downloading, loading, ready }
    public var phase: Phase
    /// 0...1, or nil when it cannot be told.
    public var fraction: Double?
    /// The load step it is on now: one of its package's `loadSteps` ids.
    public var step: String?

    public init(phase: Phase, fraction: Double? = nil, step: String? = nil) {
        self.phase = phase
        self.fraction = fraction
        self.step = step
    }
}

public protocol Engine: AnyObject, Sendable {
    var kind: EngineKind { get }
    /// Loads the model, downloading its weights first if they are not on this
    /// Mac yet.
    func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws
    func unload() async
}

/// One recognized word, with any punctuation attached ("плода,"), and when it
/// was spoken, in seconds from the start of the audio given.
public struct TimedWord: Equatable, Sendable, Codable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(_ text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// Audio, 16 kHz mono, → words with times.
public protocol RecognitionEngine: Engine {
    static var sampleRate: Int { get }
    /// `language` is the one spoken (its tag, "ru"), for an engine that
    /// hears several and is helped by knowing. `start`: when the audio
    /// begins, in seconds since listening started, for an engine that hears
    /// a stream (a cloud one), which takes only what it hasn't heard; an
    /// earlier start than the last is a new stream.
    func recognize(_ audio: [Float], language: String?, start: Double) -> AsyncThrowingStream<TimedWord, Error>
}

/// Text → text, in pieces as they are decoded. Joined, the pieces are the
/// translation. `language` is MADLAD's target tag without its brackets: "en".
public protocol TranslationEngine: Engine {
    /// `text` in `source` (its tag, "ru") translated into `language`, piece by
    /// piece; `context` names the conversation it is the next sentence of,
    /// for an engine that keeps one (others ignore it).
    func translate(_ text: String, from source: String, to language: String,
                   context: String?) -> AsyncThrowingStream<String, Error>
}

/// Who speaks.
public enum VoiceChoice: Equatable, Hashable, Sendable, Codable {
    /// A CustomVoice preset, by its speaker name.
    case preset(String)
    /// A cloned voice from the library, by its id. The adapter builds its prompt.
    case cloned(String)
}

public struct SpeechRequest: Equatable, Sendable, Codable {
    public var text: String
    /// Qwen3-TTS's language name: "English".
    public var language: String
    public var voice: VoiceChoice
    /// Sampling settings, passed through as given.
    public var sampling: [String: Double]

    public init(text: String, language: String, voice: VoiceChoice, sampling: [String: Double] = [:]) {
        self.text = text
        self.language = language
        self.voice = voice
        self.sampling = sampling
    }
}

/// Text and a voice → audio, streamed in pieces of float32 samples.
public protocol SpeechEngine: Engine {
    var sampleRate: Int { get }
    func synthesize(_ request: SpeechRequest) -> AsyncThrowingStream<[Float], Error>
}
