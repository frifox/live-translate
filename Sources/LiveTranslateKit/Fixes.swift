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
    /// The engine package it belongs to: a new model starts with none.
    public let package: String
    public let name: String
    /// What goes wrong without it.
    public let purpose: String
    public let cause: FixCause

    public init(_ id: String, _ package: EnginePackage, _ name: String, _ purpose: String, cause: FixCause = .unchecked) {
        self.id = id
        self.package = package.id
        self.name = name
        self.purpose = purpose
        self.cause = cause
    }
}

/// Today's fixes, by the engine package they belong to (from the Python app's
/// src/sts). A new package's adapter starts with none.
public enum Fixes {
    public static let all: [Fix] = [
        // Qwen3-TTS
        Fix("voice.hold", EngineCatalog.qwen3TTS, "Hold and release",
            "Holds streamed audio until enough is ready to play without gaps"),
        Fix("voice.stall", EngineCatalog.qwen3TTS, "Stall cut-off",
            "Stops a generation that has stopped making speech"),
        Fix("voice.ramble", EngineCatalog.qwen3TTS, "Ramble cut-off",
            "Stops a generation that runs on past its text"),
        Fix("voice.pace", EngineCatalog.qwen3TTS, "Pace history",
            "Keeps the speaking pace steady from one sentence to the next"),
        Fix("voice.level", EngineCatalog.qwen3TTS, "Level and tone matching",
            "Matches loudness and tone across sentences"),
        Fix("voice.bridge", EngineCatalog.qwen3TTS, "English-reference bridge",
            "Lets a voice cloned from Russian speech speak English, with an accent donor"),
        Fix("voice.prompt", EngineCatalog.qwen3TTS, "Clone prompt",
            "How the voice-cloning prompt is built from the reference clip"),
        Fix("voice.numbers", EngineCatalog.qwen3TTS, "Number spelling",
            "Spells numbers out so they are read correctly"),
        // MADLAD-400-10B
        Fix("translation.glossary", EngineCatalog.madlad, "Glossary placeholders",
            "Protects glossary terms so the translation keeps them"),
        Fix("translation.repetition", EngineCatalog.madlad, "Repetition guard",
            "Stops output that repeats itself, and catches mangled placeholders"),
        Fix("translation.split", EngineCatalog.madlad, "Sentence splitting",
            "Translates one sentence at a time: long input drops or invents text"),
        Fix("translation.short", EngineCatalog.madlad, "Short replies",
            "Fixed translations for short replies it would turn into an invented sentence"),
        // GigaAM-v4
        Fix("recognition.words", EngineCatalog.gigaamV4, "Word timing",
            "Turns tokens into words with times"),
        Fix("recognition.clean", EngineCatalog.gigaamV4, "Text cleaning",
            "Cleaning specific to its output; carried over from v3 only if v4 needs it"),
    ]

    public static func of(_ package: EnginePackage) -> [Fix] { all.filter { $0.package == package.id } }

    public static func named(_ id: String) -> Fix? { all.first { $0.id == id } }
}

/// Which fixes are on. All are, until turned off.
public struct FixSwitches {
    private let defaults: UserDefaults
    private static let prefix = "fix."

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func isOn(_ fix: Fix) -> Bool { defaults.object(forKey: Self.prefix + fix.id) as? Bool ?? true }

    public func set(_ fix: Fix, on: Bool) { defaults.set(on, forKey: Self.prefix + fix.id) }
}

