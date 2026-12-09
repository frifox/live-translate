import Foundation

// The model adapter layer: each model's patches, in Swift, so they outlive a move
// of the model's engine from Python to Swift. Each patch is named and separate,
// and can be turned off to show it still helps.

/// Why a patch exists, decided against the reference set in step 1.
public enum PatchCause: String, Sendable, Codable {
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

public struct Patch: Identifiable, Hashable, Sendable {
    public let id: String
    /// The engine package it belongs to: a new model starts with none.
    public let package: String
    public let name: String
    /// What goes wrong without it.
    public let purpose: String
    public let cause: PatchCause
    /// Whether it is on until the user switches it.
    public let standard: Bool
    /// A number it takes, set beside its switch, if any.
    public let amount: Amount?

    /// A patch's number: how much of what it does.
    public struct Amount: Hashable, Sendable {
        /// Where it is kept in settings.
        public let key: String
        /// What it counts, as "2 sentences" says it: ("sentence", "sentences").
        public let unit: (String, String)
        public let range: ClosedRange<Int>
        public let standard: Int

        public init(key: String, unit: (String, String), range: ClosedRange<Int>, standard: Int) {
            self.key = key
            self.unit = unit
            self.range = range
            self.standard = standard
        }

        public func words(_ value: Int) -> String { "\(value) \(value == 1 ? unit.0 : unit.1)" }

        public func value(_ defaults: UserDefaults = .standard) -> Int {
            (defaults.object(forKey: key) as? Int).map { min(max($0, range.lowerBound), range.upperBound) } ?? standard
        }

        public static func == (a: Amount, b: Amount) -> Bool { a.key == b.key }
        public func hash(into hasher: inout Hasher) { hasher.combine(key) }
    }

    public init(_ id: String, _ package: EnginePackage, _ name: String, _ purpose: String, cause: PatchCause = .unchecked,
                standard: Bool = true, amount: Amount? = nil) {
        self.id = id
        self.package = package.id
        self.name = name
        self.purpose = purpose
        self.cause = cause
        self.standard = standard
        self.amount = amount
    }
}

/// Today's patches, by the engine package they belong to (from the Python app's
/// src/sts). A new package's adapter starts with none.
public enum Patches {
    public static let all: [Patch] = [
        // Qwen3-TTS
        Patch("voice.hold", EngineCatalog.qwen3TTS, "Hold and release",
            "Holds streamed audio until enough is ready to play without gaps"),
        Patch("voice.stall", EngineCatalog.qwen3TTS, "Stall cut-off",
            "Stops a generation that has stopped making speech"),
        Patch("voice.ramble", EngineCatalog.qwen3TTS, "Ramble cut-off",
            "Stops a generation that runs on past its text"),
        Patch("voice.pace", EngineCatalog.qwen3TTS, "Pace history",
            "Keeps the speaking pace steady from one sentence to the next"),
        Patch("voice.level", EngineCatalog.qwen3TTS, "Level and tone matching",
            "Matches loudness and tone across sentences"),
        Patch("voice.bridge", EngineCatalog.qwen3TTS, "English-reference bridge",
            "Lets a voice cloned from Russian speech speak English, with an accent donor"),
        Patch("voice.prompt", EngineCatalog.qwen3TTS, "Clone prompt",
            "How the voice-cloning prompt is built from the reference clip"),
        Patch("voice.numbers", EngineCatalog.qwen3TTS, "Number spelling",
            "Spells numbers out so they are read correctly"),
        // MADLAD-400-10B
        Patch("translation.glossary", EngineCatalog.madlad, "Glossary placeholders",
            "Protects glossary terms so the translation keeps them"),
        Patch("translation.repetition", EngineCatalog.madlad, "Repetition guard",
            "Stops output that repeats itself, and catches mangled placeholders"),
        Patch("translation.split", EngineCatalog.madlad, "Sentence splitting",
            "Translates one sentence at a time: long input drops or invents text"),
        Patch("translation.short", EngineCatalog.madlad, "Short replies",
            "Fixed translations for short replies it would turn into an invented sentence"),
        Patch("translation.verse", EngineCatalog.madlad, "Verse numbers",
            "Removes a Bible verse number it adds to a sentence that matches a verse", cause: .model),
        Patch("translation.god", EngineCatalog.madlad, "Allah as God",
            "Writes \"God\" wherever it writes \"Allah\""),
        Patch("translation.context", EngineCatalog.madlad, "Sentences before",
            "Translates each sentence with those said before it, for who \"he\" is; if the output doesn't split "
                + "into as many sentences, translates it again alone, marked with a warning. Waits for each "
                + "translation to finish instead of showing it word by word",
            standard: false,
            amount: .init(key: "patch.translation.context.sentences", unit: ("sentence", "sentences"),
                          range: 1 ... 5, standard: 2)),
        // GigaAM-v4
        Patch("recognition.words", EngineCatalog.gigaamV4, "Word timing",
            "Turns tokens into words with times"),
        Patch("recognition.clean", EngineCatalog.gigaamV4, "Text cleaning",
            "Cleaning specific to its output; carried over from v3 only if v4 needs it"),
    ]

    public static func of(_ package: EnginePackage) -> [Patch] { all.filter { $0.package == package.id } }

    public static func named(_ id: String) -> Patch? { all.first { $0.id == id } }
}

/// Which patches are on: each its standard (most on) until switched.
public struct PatchSwitches {
    private let defaults: UserDefaults
    private static let prefix = "patch."
    /// Where they were kept when patches were called fixes.
    private static let oldPrefix = "fix."

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Switches saved under the old name move to the new one, once.
        for patch in Patches.all {
            let old = Self.oldPrefix + patch.id
            guard let on = defaults.object(forKey: old) as? Bool else { continue }
            if defaults.object(forKey: Self.prefix + patch.id) == nil { defaults.set(on, forKey: Self.prefix + patch.id) }
            defaults.removeObject(forKey: old)
        }
    }

    public func isOn(_ patch: Patch) -> Bool {
        defaults.object(forKey: Self.prefix + patch.id) as? Bool ?? patch.standard
    }

    public func set(_ patch: Patch, on: Bool) { defaults.set(on, forKey: Self.prefix + patch.id) }
}

