import Foundation

// The model adapter layer: each model's fixes, in Swift, so they outlive a move
// of the model's engine from Python to Swift. Each fix is named and separate,
// and can be turned off to show it still helps.

/// Why a fix exists, decided against the reference set in step 1.
public enum FixCause: String, Sendable, Codable {
    /// The model's own behaviour: kept across engines.
    case model
    /// A bug in one engine: rechecked, and likely removed, when the engine changes.
    case engine
    /// Not sorted yet.
    case unchecked

    public var name: String {
        switch self {
        case .model: "Model"
        case .engine: "Engine"
        case .unchecked: "Unchecked"
        }
    }
}

public struct Fix: Identifiable, Hashable, Sendable {
    public let id: String
    public let model: Model
    public let name: String
    /// What goes wrong without it.
    public let purpose: String
    public let cause: FixCause

    public init(_ id: String, _ model: Model, _ name: String, _ purpose: String, cause: FixCause = .unchecked) {
        self.id = id
        self.model = model
        self.name = name
        self.purpose = purpose
        self.cause = cause
    }
}

/// Today's fixes, by the model they belong to (from the Python app's src/sts).
/// A new model's adapter starts with none.
public enum Fixes {
    public static let all: [Fix] = [
        // Qwen3-TTS
        Fix("voice.hold", .voice, "Hold and release",
            "Holds streamed audio until enough is ready to play without gaps"),
        Fix("voice.stall", .voice, "Stall cut-off",
            "Stops a generation that has stopped making speech"),
        Fix("voice.ramble", .voice, "Ramble cut-off",
            "Stops a generation that runs on past its text"),
        Fix("voice.pace", .voice, "Pace history",
            "Keeps the speaking pace steady from one sentence to the next"),
        Fix("voice.level", .voice, "Level and tone matching",
            "Matches loudness and tone across sentences"),
        Fix("voice.bridge", .voice, "English-reference bridge",
            "Lets a voice cloned from Russian speech speak English, with an accent donor"),
        Fix("voice.prompt", .voice, "Clone prompt",
            "How the voice-cloning prompt is built from the reference clip"),
        Fix("voice.numbers", .voice, "Number spelling",
            "Spells numbers out so they are read correctly"),
        // MADLAD-400-10B
        Fix("translation.glossary", .translation, "Glossary placeholders",
            "Protects glossary terms so the translation keeps them"),
        Fix("translation.repetition", .translation, "Repetition guard",
            "Stops output that repeats itself, and catches mangled placeholders"),
        Fix("translation.split", .translation, "Sentence splitting",
            "Translates one sentence at a time: long input drops or invents text"),
        Fix("translation.short", .translation, "Short replies",
            "Fixed translations for short replies it would turn into an invented sentence"),
        // GigaAM-v4
        Fix("recognition.words", .recognition, "Word timing",
            "Turns tokens into words with times"),
        Fix("recognition.clean", .recognition, "Text cleaning",
            "Cleaning specific to its output; carried over from v3 only if v4 needs it"),
    ]

    public static func of(_ model: Model) -> [Fix] { all.filter { $0.model == model } }
}

/// Which fixes are on. All are, until turned off.
public struct FixSwitches {
    private let defaults: UserDefaults
    private static let prefix = "fix."

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func isOn(_ fix: Fix) -> Bool { defaults.object(forKey: Self.prefix + fix.id) as? Bool ?? true }

    public func set(_ fix: Fix, on: Bool) { defaults.set(on, forKey: Self.prefix + fix.id) }
}

