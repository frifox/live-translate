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

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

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

/// Where the recognizer's Python engine is: the Python to run (with
/// gigaam-mlx installed) and the worker script.
struct WorkerSetup {
    let python: URL
    let script: URL
    /// The worker's engine: "gigaam", or "stand-in" to try the app without the
    /// model.
    let engine: String

    /// LT_PYTHON, LT_WORKER and LT_RECOGNIZER override what the app was built
    /// with: the project's .venv, and the script in its Resources.
    struct Missing: Error { let why: String }

    static func find() -> Result<WorkerSetup, Missing> {
        let env = ProcessInfo.processInfo.environment
        let python = env["LT_PYTHON"] ?? Bundle.main.object(forInfoDictionaryKey: "LTPython") as? String
        let script = env["LT_WORKER"] ?? Bundle.main.url(forResource: "worker", withExtension: "py",
                                                         subdirectory: "python")?.path
        guard let python, FileManager.default.isExecutableFile(atPath: python) else {
            return .failure(Missing(why: "No Python for GigaAM's engine: set up the project's .venv (see the "
                + "README), then build the app again"))
        }
        guard let script, FileManager.default.fileExists(atPath: script) else {
            return .failure(Missing(why: "The engine's worker script is missing from the app"))
        }
        return .success(WorkerSetup(python: URL(fileURLWithPath: python), script: URL(fileURLWithPath: script),
                                    engine: env["LT_RECOGNIZER"] ?? "gigaam"))
    }
}

/// What the pipeline is doing: which stages run, the captions so far. The
/// stages' own Start and Stop drive it: listening is any stage running.
/// Captions come from GigaAM-v4; translation and the voice have no engines
/// yet. The demo feeds all three without models.
@MainActor @Observable
final class Session {
    private(set) var lines: [CaptionLine] = []
    /// The last thing that went wrong while listening, for the Live page.
    private(set) var problem: String?
    /// The sentence being spoken, not final yet.
    private(set) var pending = ""
    private(set) var inputLevel: Float = 0
    private(set) var outputLevel: Float = 0
    private(set) var engines: [Model: EngineStatus] = Dictionary(uniqueKeysWithValues: Model.allCases.map { ($0, .missing) })
    /// Every launch starts with none running: nothing listens until asked to.
    private var stages: Set<Stage> = []
    private var feeding: Task<Void, Never>?
    private let defaults: UserDefaults
    private var recognizer: PythonRecognitionEngine?
    /// Why the recognizer has no engine, when it has none.
    private var noRecognizer: String?
    private var loading: [Model: Task<Bool, Never>] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        switch WorkerSetup.find() {
        case .success(let setup):
            recognizer = PythonRecognitionEngine(python: setup.python, script: setup.script, engine: setup.engine)
            engines[.recognition] = .idle
        case .failure(let missing):
            noRecognizer = missing.why
        }
    }

    var demo: Bool { defaults.bool(forKey: SettingKey.demo) || CommandLine.arguments.contains("--demo") }

    /// Caption runs whenever any stage does, so it is the one that listens.
    var listening: Bool { isOn(.caption) }

    /// Starting a stage starts those before it, so it needs an engine for
    /// each, or the demo. One not loaded yet is loaded on Start.
    func canStart(_ stage: Stage) -> Bool { demo || whyNot(stage) == nil }

    /// Why `stage` can't start, without the demo.
    func whyNot(_ stage: Stage) -> String? {
        for earlier in Stage.allCases.prefix(through: Stage.allCases.firstIndex(of: stage)!)
        where engines[earlier.model] == .missing {
            let why = earlier == .caption ? noRecognizer ?? "" : "\(earlier.model.name) has no engine yet"
            return why + ". Turn on Demo mode in Settings to try the window without it."
        }
        return nil
    }

    // MARK: Engines

    /// Loads `model`'s engine, once at a time; whether it is ready.
    @discardableResult
    func load(_ model: Model) async -> Bool {
        if engines[model] == .ready { return true }
        if let running = loading[model] { return await running.value }
        guard model == .recognition, let recognizer else { return false }
        engines[model] = .loading(nil)
        let task = Task<Bool, Never> {
            do {
                try await recognizer.load { progress in
                    Task { @MainActor in
                        if progress.phase != .ready { self.engines[model] = .loading(progress.fraction) }
                    }
                }
                engines[model] = .ready
                return true
            } catch {
                await recognizer.unload()
                engines[model] = .failed(error.localizedDescription)
                return false
            }
        }
        loading[model] = task
        let ready = await task.value
        loading[model] = nil
        return ready
    }

    func unload(_ model: Model) async {
        guard model == .recognition, let recognizer, engines[model] == .ready else { return }
        if isOn(.caption) && !demo { stopAll() }
        await recognizer.unload()
        engines[model] = .idle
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
        problem = nil
        feeding = Task { demo ? await feedDemo() : await caption() }
    }

    private func end() {
        feeding?.cancel()
        feeding = nil
        // A captioning run flushes what it heard as it ends.
        if demo { pending = "" }
        inputLevel = 0
        outputLevel = 0
    }

    func clear() { lines = [] }

    // MARK: Captions

    /// Listens and captions until stopped: loads GigaAM if it isn't, then
    /// re-recognizes what is still open every half second.
    private func caption() async {
        guard await load(.recognition), let recognizer, !Task.isCancelled else {
            if !Task.isCancelled { set(.caption, on: false) }
            return
        }
        guard await Self.microphoneAllowed() else {
            problem = "Live Translate may not use the microphone: allow it in System Settings, "
                + "Privacy & Security, Microphone"
            set(.caption, on: false)
            return
        }
        let cleans = Fixes.all.first { $0.id == "recognition.clean" }.map(FixSwitches(defaults: defaults).isOn) ?? true
        let adapter = GigaAMAdapter(engine: recognizer, cleans: cleans)
        let transcript = Transcript(clean: adapter.clean)
        let capture = AudioCapture()
        let device = defaults.string(forKey: SettingKey.input) ?? ""
        do {
            try capture.start(deviceUID: device.isEmpty ? nil : device,
                              samples: { transcript.add($0) },
                              level: { level in Task { @MainActor in self.inputLevel = level } })
            while true {
                try await Task.sleep(for: .milliseconds(500))
                let heard = try await transcript.step { try await adapter.words($0) }
                lines += heard.final.map { CaptionLine(source: $0.text) }
                pending = heard.open.joined(separator: " ")
            }
        } catch is CancellationError {
            // Stopped.
        } catch {
            problem = error.localizedDescription
            if !recognizer.alive {
                engines[.recognition] = .failed(error.localizedDescription)
            }
        }
        capture.stop()
        lines += transcript.flush().map { CaptionLine(source: $0.text) }
        pending = ""
        inputLevel = 0
        if !Task.isCancelled { set(.caption, on: false) }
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
