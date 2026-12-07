import LiveTranslateKit
import SwiftUI

/// The three switches on the Live page, one per stage of the pipeline.
enum Stage: String, CaseIterable, Identifiable {
    case caption = "Caption", translate = "Translate", voice = "Voice"
    var id: Self { self }

    var model: Model {
        switch self {
        case .caption: .recognition
        case .translate: .translation
        case .voice: .voice
        }
    }

    var symbol: String {
        switch self {
        case .caption: "captions.bubble"
        case .translate: "character.bubble"
        case .voice: "speaker.wave.2"
        }
    }

    /// What it does, for its card.
    var does: String {
        switch self {
        case .caption: "Speech to text"
        case .translate: "Captions into the chosen language"
        case .voice: "Translation spoken aloud"
        }
    }
}

/// A finished sentence and, once ready, its translation.
struct CaptionLine: Identifiable, Equatable {
    let id = UUID()
    var source: String
    var translation: String?
}

/// Where a model's engine is.
enum EngineStatus: Equatable {
    /// There is no engine for it yet.
    case missing
    case idle
    case loading(Double?)
    case ready
    case failed(String)

    var state: (color: Color, words: String) {
        switch self {
        case .missing: (.gray, "No engine yet")
        case .idle: (.gray, "Not loaded")
        case .loading: (.orange, "Loading")
        case .ready: (.green, "Ready")
        case .failed: (.red, "Failed")
        }
    }
}

enum SettingKey {
    static let target = "targetLanguage"
    static let showPending = "showPendingText"
    static let audienceSize = "audienceTextSize"
    static let audienceShows = "audienceShows"
    static let input = "inputDevice"
    static let output = "outputDevice"
    static let demo = "demoMode"
}

/// Languages MADLAD translates into that the app offers: its tag, and the name
/// Qwen3-TTS knows the language by, if it speaks it.
struct Language: Identifiable, Hashable {
    let tag: String
    let name: String
    let voice: String?
    var id: String { tag }

    static let targets = [
        Language(tag: "en", name: "English", voice: "English"),
        Language(tag: "de", name: "German", voice: "German"),
        Language(tag: "es", name: "Spanish", voice: "Spanish"),
        Language(tag: "fr", name: "French", voice: "French"),
        Language(tag: "it", name: "Italian", voice: "Italian"),
        Language(tag: "pt", name: "Portuguese", voice: "Portuguese"),
        Language(tag: "uk", name: "Ukrainian", voice: nil),
        Language(tag: "ro", name: "Romanian", voice: nil),
    ]

    static func named(_ tag: String) -> Language { targets.first { $0.tag == tag } ?? targets[0] }
}

/// What the pipeline is doing: which stages run, the captions so far. The
/// stages' own Start and Stop drive it: listening is any stage running. The
/// pipeline itself is step 3 of the plan; until then the demo feeds the
/// captions, and starting needs it.
@MainActor @Observable
final class Session {
    private(set) var lines: [CaptionLine] = []
    /// The sentence being spoken, not final yet.
    private(set) var pending = ""
    private(set) var inputLevel: Float = 0
    private(set) var outputLevel: Float = 0
    private(set) var engines: [Model: EngineStatus] = Dictionary(uniqueKeysWithValues: Model.allCases.map { ($0, .missing) })
    /// Every launch starts with none running: nothing listens until asked to.
    private var stages: Set<Stage> = []
    private var feeding: Task<Void, Never>?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var demo: Bool { defaults.bool(forKey: SettingKey.demo) || CommandLine.arguments.contains("--demo") }

    /// Caption runs whenever any stage does, so it is the one that listens.
    var listening: Bool { isOn(.caption) }

    /// Starting a stage starts those before it, so it needs all their engines,
    /// or the demo.
    func canStart(_ stage: Stage) -> Bool {
        demo || Stage.allCases.prefix(through: Stage.allCases.firstIndex(of: stage)!)
            .allSatisfy { engines[$0.model] == .ready }
    }

    var whyNot: String {
        "No engines yet: they arrive with the engine spikes. Turn on Demo mode in Settings to try the window."
    }

    func isOn(_ stage: Stage) -> Bool { stages.contains(stage) }

    /// Translation needs captions, and the voice needs translation: starting a
    /// stage starts those before it, and stopping one, those after it.
    func set(_ stage: Stage, on: Bool) {
        if on && !canStart(stage) { return }
        let all = Stage.allCases
        let index = all.firstIndex(of: stage)!
        let was = listening
        if on { stages.formUnion(all[...index]) } else { stages.subtract(all[index...]) }
        if !isOn(.voice) { outputLevel = 0 }
        if listening && !was { begin() }
        if !listening && was { end() }
    }

    func binding(_ stage: Stage) -> Binding<Bool> {
        Binding { self.isOn(stage) } set: { self.set(stage, on: $0) }
    }

    func stopAll() { set(.caption, on: false) }

    private func begin() {
        if demo { feeding = Task { await feedDemo() } }
    }

    private func end() {
        feeding?.cancel()
        feeding = nil
        pending = ""
        inputLevel = 0
        outputLevel = 0
    }

    func clear() { lines = [] }

    // MARK: Demo

    /// Sample captions spoken word by word, for trying the window without models.
    private func feedDemo() async {
        while !Task.isCancelled {
            for (source, translation) in Self.demoScript {
                for word in source.split(separator: " ") {
                    guard await pause(0.28) else { return }
                    inputLevel = .random(in: 0.35 ... 0.8)
                    if isOn(.caption) { pending += (pending.isEmpty ? "" : " ") + word }
                }
                guard await pause(0.4) else { return }
                inputLevel = 0.05
                guard isOn(.caption) else { continue }
                lines.append(CaptionLine(source: pending))
                pending = ""
                let index = lines.count - 1
                guard await pause(0.6) else { return }
                if isOn(.translate), lines.indices.contains(index) { lines[index].translation = translation }
                if isOn(.voice) { outputLevel = .random(in: 0.4 ... 0.7) }
            }
        }
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        if isOn(.voice) && outputLevel > 0 { outputLevel = max(0, outputLevel - 0.15) }
        return !Task.isCancelled
    }

    private static let demoScript = [
        ("Добрый день, дорогие братья и сёстры.", "Good afternoon, dear brothers and sisters."),
        ("Сегодня мы откроем Евангелие от Иоанна, третью главу.", "Today we will open the Gospel of John, chapter three."),
        ("Давайте прочитаем шестнадцатый стих вместе.", "Let us read the sixteenth verse together."),
        ("Это слово обращено к каждому из нас.", "This word is addressed to each of us."),
        ("Спасибо, что вы сегодня здесь.", "Thank you for being here today."),
    ]
}
