import AVFoundation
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
        case .caption: "mic"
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

enum SettingKey {
    static let target = "targetLanguage"
    static let showPending = "showPendingText"
    static let audienceSize = "audienceTextSize"
    static let audienceShows = "audienceShows"
    static let input = "inputDevice"
    static let output = "outputDevice"
    static let demo = "demoMode"
    /// Whether the stage's engine console shows under the captions.
    static func console(_ stage: Stage) -> String { "console.\(stage.rawValue.lowercased())" }
    static let testEngines = "showTestEngines"
    static let storage = "storageFolder"
    static let lockAfterUnchanged = "caption.lockAfterUnchanged"
    static let lockAfterSilence = "caption.lockAfterSilence"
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
/// stages' own Start and Stop drive it: listening is any stage running.
/// Each stage runs the engine package chosen for it (EngineCenter); only
/// captions have one yet. The demo feeds all three without models.
@MainActor @Observable
final class Session {
    private(set) var lines: [CaptionLine] = []
    /// The last thing that went wrong while listening, for the Live page.
    private(set) var problem: String?
    /// What is being spoken, not final yet: one sentence each.
    private(set) var pending: [String] = []
    private(set) var inputLevel: Float = 0
    private(set) var outputLevel: Float = 0
    /// Started, not running yet: loading the engine, asking for the microphone.
    private(set) var starting = false
    /// Every launch starts with none running: nothing listens until asked to.
    private var stages: Set<Stage> = []
    private var feeding: Task<Void, Never>?
    /// Captioning hears the input itself, and gives its level.
    private var capturing = false
    /// Hears the chosen input only for its level, while nothing captions:
    /// shows that the input works before Start.
    private var metering: AudioCapture?
    private var meteredDevice = ""
    private let defaults: UserDefaults
    let engines: EngineCenter

    init(engines: EngineCenter, defaults: UserDefaults = .standard) {
        self.engines = engines
        self.defaults = defaults
    }

    var demo: Bool { defaults.bool(forKey: SettingKey.demo) || CommandLine.arguments.contains("--demo") }

    /// Caption runs whenever any stage does, so it is the one that listens.
    var listening: Bool { isOn(.caption) }

    /// Starting a stage starts those before it, so it needs a set-up engine
    /// for each, or the demo. One not loaded yet is loaded on Start.
    func canStart(_ stage: Stage) -> Bool { demo || whyNot(stage) == nil }

    /// Why `stage` can't start, without the demo.
    func whyNot(_ stage: Stage) -> String? {
        for earlier in Stage.allCases.prefix(through: Stage.allCases.firstIndex(of: stage)!) {
            let model = earlier.model
            guard let package = engines.chosen(model) else {
                return engines.packages(model).contains(where: \.available)
                    ? "Turn on a \(model.role.lowercased()) engine in Settings, \(earlier.rawValue)"
                    : "\(earlier.rawValue) has no engine in this version yet"
            }
            if !engines.isSetUp(package) { return "Set up \(package.name) in Settings, \(earlier.rawValue)" }
            if earlier != .caption { return "\(earlier.rawValue) has no engine in this version yet" }
        }
        return nil
    }

    /// The engine each running stage uses, so it isn't switched under it.
    private func markInUse() {
        engines.inUse = demo ? [] : Set(stages.compactMap { engines.chosen($0.model)?.id })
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
        if !on { markInUse() }
        if listening && !was { begin() }
        if !listening && was { end() }
        meter()
    }

    /// Meters the chosen input whenever captioning doesn't hear it (stopped,
    /// or still loading its engine), once the microphone is allowed: asking
    /// is left to Start. Called again when the input changes.
    func meter() {
        let device = defaults.string(forKey: SettingKey.input) ?? ""
        let wanted = !capturing && !(demo && listening)
            && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if wanted, metering != nil, meteredDevice == device { return }
        metering?.stop()
        metering = nil
        if !capturing && !(demo && listening) { inputLevel = 0 }
        guard wanted else { return }
        let capture = AudioCapture()
        do {
            try capture.start(deviceUID: device.isEmpty ? nil : device, samples: { _ in },
                              level: { level in Task { @MainActor in self.showMetered(level, from: capture) } })
            metering = capture
            meteredDevice = device
        } catch {
            // No level then: Start says what's wrong.
        }
    }

    /// A metered level, unless that metering has stopped since.
    private func showMetered(_ level: Float, from capture: AudioCapture) {
        if metering === capture { inputLevel = level }
    }

    func binding(_ stage: Stage) -> Binding<Bool> {
        Binding { self.isOn(stage) } set: { self.set(stage, on: $0) }
    }

    func stopAll() { set(.caption, on: false) }

    /// Stops `stage` (and those after it), lets its run finish with the
    /// engine, then unloads the engine.
    func stopAndUnload(_ stage: Stage, _ package: EnginePackage) async {
        let run = feeding
        set(stage, on: false)
        if !listening { await run?.value }
        await engines.unload(package)
    }

    private func begin() {
        problem = nil
        starting = !demo
        feeding = Task { demo ? await feedDemo() : await caption() }
    }

    private func end() {
        feeding?.cancel()
        feeding = nil
        starting = false
        // A captioning run flushes what it heard as it ends.
        if demo { pending = [] }
        inputLevel = 0
        outputLevel = 0
    }

    func clear() { lines = [] }

    // MARK: Captions

    /// Listens and captions until stopped: loads GigaAM if it isn't, then
    /// re-recognizes what is still open every half second.
    private func caption() async {
        guard let package = engines.chosen(.recognition) else { return set(.caption, on: false) }
        let loaded = await engines.load(package)
        guard loaded, let recognizer = engines.recognizer(package), !Task.isCancelled else {
            if !Task.isCancelled {
                // The engine's activity shows why, step by step.
                set(.caption, on: false)
            }
            return
        }
        markInUse()
        guard await Self.microphoneAllowed() else {
            problem = "Live Translate may not use the microphone: allow it in System Settings, "
                + "Privacy & Security, Microphone"
            set(.caption, on: false)
            return
        }
        let switches = PatchSwitches(defaults: defaults)
        let cleans = Patches.named("recognition.clean").map { $0.package != package.id || switches.isOn($0) } ?? true
        let adapter = RecognitionAdapter(engine: recognizer, cleans: cleans)
        let transcript = Transcript(afterUnchanged: setting(SettingKey.lockAfterUnchanged, or: 3),
                                    afterSilence: setting(SettingKey.lockAfterSilence, or: 7),
                                    clean: adapter.clean)
        let capture = AudioCapture()
        let device = defaults.string(forKey: SettingKey.input) ?? ""
        do {
            try capture.start(deviceUID: device.isEmpty ? nil : device,
                              samples: { transcript.add($0) },
                              level: { level in Task { @MainActor in self.inputLevel = level } })
            capturing = true
            meter()
            starting = false
            while true {
                try await Task.sleep(for: .milliseconds(500))
                let heard = try await transcript.step { try await adapter.words($0) }
                lines += heard.final.map { CaptionLine(source: $0.text) }
                pending = heard.open
            }
        } catch is CancellationError {
            // Stopped.
        } catch {
            problem = error.localizedDescription
            if !recognizer.alive {
                engines.inUse.remove(package.id)
                engines.lost(package, error.localizedDescription)
            }
        }
        capture.stop()
        capturing = false
        lines += transcript.flush().map { CaptionLine(source: $0.text) }
        pending = []
        inputLevel = 0
        meter()
        if !Task.isCancelled { set(.caption, on: false) }
    }

    private func setting(_ key: String, or fallback: Double) -> Double {
        defaults.object(forKey: key) as? Double ?? fallback
    }

    private static func microphoneAllowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }

    // MARK: Demo

    /// Sample captions spoken word by word, for trying the window without models.
    private func feedDemo() async {
        while !Task.isCancelled {
            for (source, translation) in Self.demoScript {
                var said = ""
                for word in source.split(separator: " ") {
                    guard await pause(0.28) else { return }
                    inputLevel = .random(in: 0.35 ... 0.8)
                    if isOn(.caption) {
                        said += (said.isEmpty ? "" : " ") + word
                        pending = [said]
                    }
                }
                guard await pause(0.4) else { return }
                inputLevel = 0.05
                guard isOn(.caption) else { continue }
                lines.append(CaptionLine(source: said))
                pending = []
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
