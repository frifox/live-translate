import AppKit
import Foundation
import LiveTranslateKit
import SwiftUI

/// The engine packages on this Mac, for the views and the session: which are
/// enabled and chosen for each stage, set up, loaded or in use, and the work of
/// getting them there.
///
/// A package goes: not set up → (Set Up) → ready → (Load, or Start) → loaded →
/// (Start) → in use. The stage's engine can be switched while the stage is
/// stopped; switching unloads the one before, freeing its memory.
@MainActor @Observable
final class EngineCenter {
    enum Status: Equatable {
        /// This version of the app can't run it.
        case unavailable
        case notSetUp
        /// Set up by an older app, or before the files were moved: Set Up again.
        case stale
        case settingUp
        case ready
        case loading
        case loaded
        case inUse
        case failed(String)

        var words: String {
            switch self {
            case .unavailable: "Not in this version"
            case .notSetUp: "Not set up"
            case .stale: "Needs setup"
            case .settingUp: "Setting up"
            case .ready: "Ready"
            case .loading: "Loading"
            case .loaded: "Loaded"
            case .inUse: "Running"
            case .failed: "Failed"
            }
        }

        /// Amber: not set up yet (or needing it again, or failed); green: in
        /// memory, running or not. Set up and idle, or loading, is grey.
        var color: Color {
            switch self {
            case .unavailable, .ready, .loading: .gray
            case .notSetUp, .stale, .settingUp, .failed: .appAmber
            case .loaded, .inUse: .appGreen
            }
        }

        /// Set up, so it can be chosen, loaded and started.
        var configured: Bool {
            switch self {
            case .ready, .loading, .loaded, .inUse: true
            case .failed, .unavailable, .notSetUp, .stale, .settingUp: false
            }
        }

        var busy: Bool {
            switch self {
            case .settingUp, .loading: true
            default: false
            }
        }
    }

    private(set) var store: EngineStore
    private(set) var moving = false
    /// The saved Hugging Face token, as a hint ("hf_…k3Qz"), or nil. Read
    /// without the token itself, so launching doesn't ask for Keychain access.
    private(set) var tokenHint: String? = HuggingFace.savedHint
    /// The saved API keys, as hints, by company.
    /// A company's key serves all its engines: OpenAI's, a translator and a captioner.
    private var keyHints = Dictionary(Set(EngineCatalog.all.compactMap(\.cloud?.company))
        .compactMap { company in APIKeys.savedHint(company).map { (company, $0) } }, uniquingKeysWith: { first, _ in first })
    /// What the session is running: switched only when stopped.
    var inUse: Set<String> = []

    private var installed: [String: EngineStore.Installed] = [:]
    /// The weights in the cache, as "<package id>/<weights id>".
    private var downloaded: Set<String> = []
    /// Bytes on disk: a package's engine by its id, weights as in `downloaded`.
    private var sizes: [String: Int64] = [:]
    @ObservationIgnored private var measuring: Task<Void, Never>?
    /// The weights each package loads, by id, as the user selected them.
    private var selected: [String: String]
    /// The weights each loaded package has in memory.
    private var loadedWeights: [String: String] = [:]
    /// The weights each running setup downloads, if any.
    private(set) var installing: [String: String] = [:]
    /// The last setup or load of each package, running or ended: what the
    /// user sees step by step, and copies when it fails.
    private(set) var activities: [String: Activity] = [:]
    private var setups: [String: Task<Void, Never>] = [:]
    private var loading: [String: Task<Bool, Never>] = [:]
    /// Packages waiting for their turn to load: one loads at a time, so
    /// each is quicker and its bar true. Next is the earliest stage's
    /// (caption, translation, voice), then the first to ask.
    private(set) var waiting: Set<String> = []
    private var loadRunning = false
    private var turns: [(id: String, rank: Int, go: CheckedContinuation<Bool, Never>)] = []
    private var loaded: [String: any WorkerEngine] = [:]
    private var errors: [String: String] = [:]
    /// What each worker has written (stderr), from its load on: the last
    /// lines, for a caption pane's console. Kept across loads.
    private(set) var consoles: [String: [String]] = [:]
    private var consoleSinks: [String: AsyncStream<String>.Continuation] = [:]
    private static let consoleLines = 300
    private var enabledIDs: Set<String>
    private var chosen: [Model: String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let root = defaults.string(forKey: SettingKey.storage).map { URL(fileURLWithPath: $0, isDirectory: true) }
        store = Self.store(root ?? EngineStore.defaultRoot, defaults)
        enabledIDs = Set(EngineCatalog.all.filter { package in
            defaults.object(forKey: Self.enabledKey(package)) as? Bool ?? Self.enabledAtFirst.contains(package.id)
        }.map(\.id))
        chosen = Dictionary(uniqueKeysWithValues: Model.allCases.compactMap { model in
            defaults.string(forKey: Self.chosenKey(model)).map { (model, $0) }
        })
        selected = Dictionary(uniqueKeysWithValues: EngineCatalog.all.compactMap { package in
            defaults.string(forKey: Self.weightsKey(package)).map { (package.id, $0) }
        })
        refresh()
        // A disk with the models connected, renamed or ejected.
        for change in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                       NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: change, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.findModels() }
            }
        }
    }

    /// On until turned off: one engine for each stage. The other translators
    /// are off until turned on in Settings.
    static let enabledAtFirst: Set<String> = [EngineCatalog.gigaamV4.id, EngineCatalog.madlad.id,
                                              EngineCatalog.qwen3TTS.id]

    private static func enabledKey(_ package: EnginePackage) -> String { "engine.enabled.\(package.id)" }
    private static func chosenKey(_ model: Model) -> String { "engine.chosen.\(model.rawValue)" }
    private static func weightsKey(_ package: EnginePackage) -> String { "engine.weights.\(package.id)" }
    private nonisolated static func key(_ package: EnginePackage, _ weights: EnginePackage.Weights) -> String {
        "\(package.id)/\(weights.id)"
    }

    /// Looks at the disk again.
    func refresh() {
        modelsAway = Self.connect(store.hub)
        weightsAway = Dictionary(uniqueKeysWithValues: EngineCatalog.all.flatMap { package in
            package.weights.compactMap { weights in
                Self.connect(store.hub(weights), hasOwnFolder(weights) ? weights.name : nil).map { (Self.key(package, weights), $0) }
            }
        })
        installed = Dictionary(uniqueKeysWithValues: EngineCatalog.all.map { ($0.id, store.installed($0)) })
        downloaded = Set(EngineCatalog.all.flatMap { package in
            package.weights.filter(store.has).map { Self.key(package, $0) }
        })
        measure()
    }

    /// Adds up what each engine and its weights take on disk, in the
    /// background: an engine can have 25,000 files, and counting them as its
    /// tab was drawn held the tab up. The sizes before stay until then.
    private func measure() {
        measuring?.cancel()
        let store = store, downloaded = downloaded
        measuring = Task {
            let sizes = await Task.detached(priority: .utility) {
                var sizes: [String: Int64] = [:]
                for package in EngineCatalog.all {
                    if FileManager.default.fileExists(atPath: store.folder(package).path) {
                        sizes[package.id] = store.size(package)
                    }
                    for weights in package.weights where downloaded.contains(Self.key(package, weights)) {
                        sizes[Self.key(package, weights)] = store.size(weights)
                    }
                }
                return sizes
            }.value
            if !Task.isCancelled { self.sizes = sizes }
        }
    }

    // MARK: Weights

    /// Whether `weights` are on this Mac.
    func has(_ package: EnginePackage, _ weights: EnginePackage.Weights) -> Bool {
        downloaded.contains(Self.key(package, weights))
    }

    /// The weights `package` loads: the ones selected, else the first on this
    /// Mac, else its standard ones. Nil for a package without a model.
    func weights(_ package: EnginePackage) -> EnginePackage.Weights? {
        if let id = selected[package.id], let weights = package.weights(id) { return weights }
        return package.weights.first { has(package, $0) } ?? package.standardWeights
    }

    /// Not while the engine runs: it would change under it.
    func canSelect(_ package: EnginePackage) -> Bool { !inUse.contains(package.id) }

    /// Makes `weights` the ones `package` loads; a loaded engine with others
    /// is unloaded.
    func select(_ weights: EnginePackage.Weights, of package: EnginePackage) {
        guard canSelect(package), has(package, weights) else { return }
        selected[package.id] = weights.id
        defaults.set(weights.id, forKey: Self.weightsKey(package))
        if let loaded = loadedWeights[package.id], loaded != weights.id { Task { await unload(package) } }
    }

    /// Whether `weights` are in memory or in use.
    func isLoaded(_ package: EnginePackage, _ weights: EnginePackage.Weights) -> Bool {
        loadedWeights[package.id] == weights.id
    }

    /// Deletes `weights` from the cache (other apps may share them); unloads
    /// the engine first if they are in its memory. Not while it runs them.
    func remove(_ weights: EnginePackage.Weights, of package: EnginePackage) async {
        guard !(inUse.contains(package.id) && isLoaded(package, weights)), installing[package.id] == nil else { return }
        if isLoaded(package, weights) { await unload(package) }
        do {
            try store.remove(package, engine: false, weights: [weights])
        } catch {
            errors[package.id] = "Could not remove \(weights.name): \(error.localizedDescription)"
        }
        refresh()
    }

    // MARK: What there is

    var showsTestEngines: Bool { defaults.bool(forKey: SettingKey.testEngines) }

    /// The packages for `model` the Settings page lists.
    func packages(_ model: Model) -> [EnginePackage] {
        EngineCatalog.of(model).filter { !$0.developer || showsTestEngines }
    }

    func isEnabled(_ package: EnginePackage) -> Bool { package.available && enabledIDs.contains(package.id) }

    /// Can't be turned off while it runs.
    func canDisable(_ package: EnginePackage) -> Bool { !inUse.contains(package.id) }

    func setEnabled(_ package: EnginePackage, _ on: Bool) {
        guard package.available, on || canDisable(package) else { return }
        if on { enabledIDs.insert(package.id) } else { enabledIDs.remove(package.id) }
        defaults.set(on, forKey: Self.enabledKey(package))
        if !on, loaded[package.id] != nil { Task { await unload(package) } }
    }

    /// The enabled packages for `model`, those the Live page offers.
    func enabled(_ model: Model) -> [EnginePackage] { packages(model).filter(isEnabled) }

    /// The stage's engine: the one chosen, while it is enabled, else the first
    /// enabled one that is set up, else the first enabled.
    func chosen(_ model: Model) -> EnginePackage? {
        let options = enabled(model)
        if let id = chosen[model], let package = options.first(where: { $0.id == id }) { return package }
        return options.first { status($0).configured } ?? options.first
    }

    /// Switching is for a stopped stage; the engine before is unloaded.
    func canChoose(_ model: Model) -> Bool { inUse.isDisjoint(with: EngineCatalog.of(model).map(\.id)) }

    /// Keeps the stage's engine what it is now while the stage runs: one
    /// fallen back to (none chosen) would otherwise change once another,
    /// earlier in the list, is ready, and the menu would name an engine
    /// other than the one translating. Not saved: it's still the fallback.
    func hold(_ model: Model) {
        if chosen[model] == nil, let package = chosen(model) { chosen[model] = package.id }
    }

    func choose(_ package: EnginePackage) {
        guard canChoose(package.model), isEnabled(package) else { return }
        let before = chosen(package.model)
        chosen[package.model] = package.id
        defaults.set(package.id, forKey: Self.chosenKey(package.model))
        if let before, before != package, loaded[before.id] != nil { Task { await unload(before) } }
    }

    func status(_ package: EnginePackage) -> EngineCenter.Status {
        guard package.available else { return .unavailable }
        if let activity = activities[package.id], activity.running {
            return activity.kind == .setup ? .settingUp : .loading
        }
        if inUse.contains(package.id) { return .inUse }
        if loaded[package.id] != nil { return .loaded }
        if let error = errors[package.id] { return .failed(error) }
        switch installed[package.id] ?? .no {
        case .no: return .notSetUp
        case .stale: return .stale
        case .yes: return hasWeights(package) && hasKey(package) ? .ready : .notSetUp
        }
    }

    func error(_ package: EnginePackage) -> String? { errors[package.id] }

    /// Set up by this app, in this folder, with its selected weights: it can
    /// be loaded (a failed load is tried again on Start).
    func isSetUp(_ package: EnginePackage) -> Bool {
        installed[package.id] == .yes && hasWeights(package) && hasKey(package) && setups[package.id] == nil
    }

    /// Its engine (Python and packages) is installed, whatever its weights.
    func isInstalled(_ package: EnginePackage) -> EngineStore.Installed { installed[package.id] ?? .no }

    /// Its selected weights are on this Mac, or it needs none.
    private func hasWeights(_ package: EnginePackage) -> Bool { weights(package).map { has(package, $0) } ?? true }

    /// Its last setup or load, to show: running, failed, or ended a moment ago.
    func activity(_ package: EnginePackage) -> Activity? { activities[package.id] }

    /// For the Live page: those that failed and aren't dismissed. Progress
    /// itself shows only in the engine list and the engine's tab.
    var failedActivities: [Activity] { EngineCatalog.all.compactMap { activities[$0.id] }.filter(\.failed) }

    func dismiss(_ activity: Activity) {
        if activities[activity.package.id]?.id == activity.id, !activity.running {
            activities[activity.package.id] = nil
        }
    }

    // MARK: Activity

    private enum Event: Sendable {
        case begin(String)
        case update(String, Double?, String?)
        case line(String)
    }

    /// A channel for an activity's events, from any thread, applied in order
    /// on the main actor.
    private func channel(for id: UUID, _ package: EnginePackage) -> AsyncStream<Event>.Continuation {
        let (events, sink) = AsyncStream.makeStream(of: Event.self)
        Task { @MainActor in
            for await event in events {
                guard var activity = activities[package.id], activity.id == id, activity.running else { continue }
                switch event {
                case .begin(let step): activity.begin(step)
                case .update(let step, let fraction, let detail): activity.update(step, fraction: fraction, detail: detail)
                case .line(let text): activity.log(text)
                }
                activities[package.id] = activity
            }
        }
        return sink
    }

    private func end(_ package: EnginePackage, _ id: UUID, error: Error?) {
        guard var activity = activities[package.id], activity.id == id else { return }
        switch error {
        case nil: activity.finish()
        case is CancellationError: activity.cancel()
        case let error?: activity.fail(error.localizedDescription)
        }
        activities[package.id] = activity
        if error == nil, activity.kind == .load {
            var timings = timings(package)
            timings.record(activity.durations)
            if let data = try? JSONEncoder().encode(timings) { defaults.set(data, forKey: Self.timingsKey(package)) }
        }
        // A finished one stays a moment, then the Live page lets it go.
        if error == nil {
            Task {
                try? await Task.sleep(for: .seconds(4))
                if activities[package.id]?.id == id { activities[package.id] = nil }
            }
        }
    }

    private static func timingsKey(_ package: EnginePackage) -> String { "timings.load.\(package.id)" }

    /// How long loading it took the last few times.
    func timings(_ package: EnginePackage) -> StepTimings {
        guard let data = defaults.data(forKey: Self.timingsKey(package)),
              let timings = try? JSONDecoder().decode(StepTimings.self, from: data) else { return StepTimings() }
        return timings
    }

    /// For a bug report.
    func report(_ activity: Activity) -> String {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "dev"
        let build = (info?["CFBundleVersion"] as? String) ?? "?"
        return activity.report(app: "Live Translate \(version) (\(build))", folder: store.root)
    }

    /// Bytes on disk, for its tab and Uninstall's question; nil until counted.
    func size(_ package: EnginePackage) -> Int64? { sizes[package.id] }
    func size(_ package: EnginePackage, _ weights: EnginePackage.Weights) -> Int64? {
        sizes[Self.key(package, weights)]
    }

    /// What Uninstall says of the files that stay; nil when all of them go.
    func keeps(_ weights: EnginePackage.Weights, removing others: [EnginePackage.Weights] = []) -> String? {
        let kept = store.kept(weights, removing: others)
        guard kept >= 1_000_000 else { return nil }
        return "\(ByteCountFormatter.string(fromByteCount: kept, countStyle: .file)) of it is shared with other models, and stays."
    }

    // MARK: Setup

    /// The voices Voice speaks in: the app's own, beside its worker, and the user's.
    @ObservationIgnored private(set) lazy var voices = VoiceLibrary(
        bundled: tools.worker.deletingLastPathComponent().appendingPathComponent("voices"))

    private var tools: (uv: URL, worker: URL) {
        let env = ProcessInfo.processInfo.environment
        let uv = env["LT_UV"].map(URL.init(fileURLWithPath:))
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/uv")
        let worker = env["LT_WORKER"].map(URL.init(fileURLWithPath:))
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/python/worker.py")
        return (uv, worker)
    }

    /// Installs its engine if it isn't (or is stale), then downloads
    /// `weights`, if given: the engine alone when nil.
    func setUp(_ package: EnginePackage, weights: EnginePackage.Weights? = nil) {
        guard package.available, setups[package.id] == nil, activities[package.id]?.running != true, !moving else {
            return
        }
        errors[package.id] = nil
        let environment = installed[package.id] != .yes || weights == nil
        let steps = EngineSetup.steps(package, environment: environment, weights: weights)
            .map { ActivityStep(id: $0.rawValue, title: $0.title) }
        let activity = Activity(.setup, package: package, steps: steps)
        activities[package.id] = activity
        let sink = channel(for: activity.id, package)
        let setup = EngineSetup(store: store, uv: tools.uv, worker: tools.worker, token: weights == nil ? nil : token())
        installing[package.id] = weights?.id
        setups[package.id] = Task {
            var failure: Error?
            do {
                try await setup.run(package, environment: environment, weights: weights, progress: { progress in
                    sink.yield(.begin(progress.step.rawValue))
                    sink.yield(.update(progress.step.rawValue, progress.fraction, progress.detail))
                }, output: { sink.yield(.line($0)) })
            } catch {
                failure = error
            }
            sink.finish()
            // Let the last lines land before the end is marked.
            try? await Task.sleep(for: .milliseconds(100))
            end(package, activity.id, error: failure)
            setups[package.id] = nil
            installing[package.id] = nil
            refresh()
        }
    }

    func cancelSetUp(_ package: EnginePackage) { setups[package.id]?.cancel() }

    /// Deletes its environment if `engine`, and `weights` (in Hugging Face's
    /// cache, which other apps may share). Not while it runs.
    func remove(_ package: EnginePackage, engine: Bool = true, weights: [EnginePackage.Weights] = []) async {
        guard !inUse.contains(package.id) else { return }
        setups[package.id]?.cancel()
        await unload(package)
        do {
            try store.remove(package, engine: engine, weights: weights)
            errors[package.id] = nil
        } catch {
            errors[package.id] = "Could not remove its files: \(error.localizedDescription)"
        }
        refresh()
    }

    // MARK: Memory

    /// Loads it, once at a time, unloading any other of its stage first;
    /// whether it is loaded.
    @discardableResult
    func load(_ package: EnginePackage) async -> Bool {
        if loaded[package.id] != nil { return true }
        if let running = loading[package.id] { return await running.value }
        guard isSetUp(package), package.runtime != nil else { return false }
        let task = Task<Bool, Never> {
            guard await turn(package) else { return false }
            defer { nextTurn() }
            return await loadNow(package)
        }
        loading[package.id] = task
        let done = await task.value
        loading[package.id] = nil
        return done
    }

    func isWaiting(_ package: EnginePackage) -> Bool { waiting.contains(package.id) }

    /// Waits until no other package loads and none before it in line:
    /// false if its wait is called off (cancelWaiting).
    private func turn(_ package: EnginePackage) async -> Bool {
        guard loadRunning else {
            loadRunning = true
            return true
        }
        waiting.insert(package.id)
        let rank = Model.allCases.firstIndex(of: package.model) ?? Model.allCases.count
        let go = await withCheckedContinuation { turns.append((package.id, rank, $0)) }
        waiting.remove(package.id)
        return go
    }

    /// `package` no longer waits to load: its stage was stopped first.
    func cancelWaiting(_ package: EnginePackage) {
        guard let index = turns.firstIndex(where: { $0.id == package.id }) else { return }
        turns.remove(at: index).go.resume(returning: false)
    }

    /// The next in line loads: the earliest stage's, the first to ask among equals.
    private func nextTurn() {
        guard let next = turns.indices.min(by: { turns[$0].rank < turns[$1].rank }) else {
            loadRunning = false
            return
        }
        turns.remove(at: next).go.resume(returning: true)
    }

    private func loadNow(_ package: EnginePackage) async -> Bool {
        guard let runtime = package.runtime else { return false }
        let weights = weights(package)
        for other in EngineCatalog.of(package.model) where other != package && loaded[other.id] != nil {
            await unload(other)
        }
        errors[package.id] = nil
        var activity = Activity(.load, package: package,
                                steps: package.loadSteps.map { ActivityStep(id: $0.id, title: $0.title) })
        timings(package).apply(to: &activity)
        activity.begin(EnginePackage.LoadStep.start.id)
        activities[package.id] = activity
        let sink = channel(for: activity.id, package)
        let console = consoleSink(package)
        let output: @Sendable (String) -> Void = { line in
            sink.yield(.line(line))
            console.yield(line)
        }
        let python = store.python(package), environment = store.environment(weights, offline: true)
        let repository = weights?.locator ?? ""
        let engine: any WorkerEngine = switch package.model {
        case .translation:
            PythonTranslationEngine(python: python, script: tools.worker, engine: runtime.worker,
                                    weights: package.cloud?.locator ?? repository,
                                    key: package.cloud.flatMap { APIKeys.key($0.company) }, environment: environment, output: output)
        case .voice:
            PythonSpeechEngine(python: python, script: tools.worker, engine: runtime.worker,
                               weights: repository, environment: environment, output: output)
        case .recognition:
            PythonRecognitionEngine(python: python, script: tools.worker, engine: runtime.worker,
                                    weights: package.cloud?.locator ?? repository,
                                    key: package.cloud.flatMap { APIKeys.key($0.company) }, environment: environment,
                                    output: output)
        }
        sink.yield(.line("$ python worker.py \(runtime.worker)"))
        console.yield("$ python worker.py \(runtime.worker)")
        var failure: Error?
        do {
            try await engine.load { progress in
                if let step = progress.step { sink.yield(.begin(step)) }
            }
        } catch {
            failure = error
        }
        sink.finish()
        try? await Task.sleep(for: .milliseconds(100))
        if let failure {
            await engine.unload()
            errors[package.id] = failure.localizedDescription
        } else {
            loaded[package.id] = engine
            loadedWeights[package.id] = weights?.id
        }
        end(package, activity.id, error: failure)
        return failure == nil
    }

    /// Tells voices apart, with the encoder in Qwen3-TTS's weights: nil when
    /// that engine isn't installed. Its worker starts with the first voice.
    func voiceprints() -> PythonVoiceprints? {
        let package = EngineCatalog.qwen3TTS
        guard isSetUp(package), let weights = weights(package) else { return nil }
        return PythonVoiceprints(python: store.python(package), script: tools.worker, weights: weights.locator,
                                 environment: store.environment(weights, offline: true))
    }

    func unload(_ package: EnginePackage) async {
        guard !inUse.contains(package.id), let engine = loaded.removeValue(forKey: package.id) else { return }
        loadedWeights[package.id] = nil
        await engine.unload()
        if let console = consoleSinks.removeValue(forKey: package.id) {
            console.yield("(unloaded)")
            console.finish()
        }
    }

    /// Lines for `package`'s console, from any thread, kept in order.
    private func consoleSink(_ package: EnginePackage) -> AsyncStream<String>.Continuation {
        consoleSinks.removeValue(forKey: package.id)?.finish()
        let (lines, sink) = AsyncStream.makeStream(of: String.self)
        consoleSinks[package.id] = sink
        Task { @MainActor in
            for await line in lines {
                var console = consoles[package.id] ?? []
                console.append(line)
                if console.count > Self.consoleLines { console.removeFirst(console.count - Self.consoleLines) }
                consoles[package.id] = console
            }
        }
        return sink
    }

    /// The loaded recognizer of `package`, for the session.
    func recognizer(_ package: EnginePackage) -> PythonRecognitionEngine? {
        loaded[package.id] as? PythonRecognitionEngine
    }

    /// The loaded translator of `package`, for the session.
    func translator(_ package: EnginePackage) -> PythonTranslationEngine? {
        loaded[package.id] as? PythonTranslationEngine
    }

    /// The loaded voice of `package`, for the session.
    func speaker(_ package: EnginePackage) -> PythonSpeechEngine? {
        loaded[package.id] as? PythonSpeechEngine
    }

    /// The worker died: it has to be loaded again.
    func lost(_ package: EnginePackage, _ why: String) {
        loaded[package.id] = nil
        loadedWeights[package.id] = nil
        errors[package.id] = why
    }

    // MARK: API keys

    /// The key saved for `package`'s company, as a hint ("…k3Qz"); nil for none.
    func keyHint(_ package: EnginePackage) -> String? { package.cloud.flatMap { keyHints[$0.company] } }

    /// Its API key is saved, or it needs none.
    private func hasKey(_ package: EnginePackage) -> Bool { package.cloud == nil || keyHint(package) != nil }

    /// Saves the key, then installs what asks with it, if it isn't. The key
    /// is tried when the translator loads.
    func saveKey(_ key: String, for package: EnginePackage) throws {
        guard let cloud = package.cloud else { return }
        try APIKeys.save(key, for: cloud.company, name: cloud.companyName)
        keyHints[cloud.company] = APIKeys.hint(key)
        errors[package.id] = nil
        if installed[package.id] != .yes { setUp(package) }
    }

    func removeKey(_ package: EnginePackage) {
        guard let cloud = package.cloud, !inUse.contains(package.id) else { return }
        APIKeys.remove(cloud.company)
        keyHints[cloud.company] = nil
        Task { await unload(package) }
    }

    // MARK: Hugging Face

    /// The saved token, read from the Keychain (macOS may ask to allow it):
    /// only to download a model, or to check the token.
    func token() -> String? {
        guard tokenHint != nil, let token = HuggingFace.token else { return nil }
        tokenHint = HuggingFace.hint(token)
        return token
    }

    func saveToken(_ token: String) throws {
        try HuggingFace.save(token)
        tokenHint = HuggingFace.hint(token)
    }

    func removeToken() {
        HuggingFace.remove()
        tokenHint = nil
    }

    // MARK: Where the files are

    var busy: Bool { !setups.isEmpty || !loading.isEmpty || !loaded.isEmpty || !inUse.isEmpty }

    /// The folder of the user's saved under `key`, wherever its disk is now.
    private static func folder(_ key: String, _ defaults: UserDefaults) -> URL? {
        guard let path = defaults.string(forKey: key) else { return nil }
        var stale = false
        if !FileManager.default.fileExists(atPath: path), let bookmark = defaults.data(forKey: SettingKey.bookmark(key)),
           let found = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                bookmarkDataIsStale: &stale),
           FileManager.default.fileExists(atPath: found.path) {
            defaults.set(found.path, forKey: key)
            return found
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// The store at `root`, with models where the user keeps them: each in
    /// its own folder, else in the one for all, else in Hugging Face's.
    private static func store(_ root: URL, _ defaults: UserDefaults) -> EngineStore {
        var hubs: [String: URL] = [:]
        for package in EngineCatalog.all {
            for weights in package.weights {
                hubs[weights.locator] = folder(SettingKey.models(package, weights), defaults)
            }
        }
        return EngineStore(root: root, hub: folder(SettingKey.models, defaults) ?? EngineStore.hubCache(), hubs: hubs)
    }

    /// Whether the user picked the models' folder.
    private(set) var ownModelsFolder = UserDefaults.standard.string(forKey: SettingKey.models) != nil

    /// Whether `weights` have a folder of their own.
    func hasOwnFolder(_ weights: EnginePackage.Weights) -> Bool { store.hubs[weights.locator] != nil }

    /// What to say while the disk of the models' folder isn't connected; nil
    /// when it is.
    private(set) var modelsAway: String?
    private var weightsAway: [String: String] = [:]

    /// The same for the folder `weights` are in.
    func away(_ package: EnginePackage, _ weights: EnginePackage.Weights) -> String? {
        weightsAway[Self.key(package, weights)]
    }

    /// The same for all of `package`'s models, each disk once.
    func away(_ package: EnginePackage) -> [String] {
        package.weights.reduce(into: []) { all, weights in
            if let away = away(package, weights), !all.contains(away) { all.append(away) }
        }
    }

    private static func connect(_ folder: URL, _ model: String? = nil) -> String? {
        EngineStore.missingDisk(folder).map { "Connect the disk \"\($0)\": \(model.map { $0 + " is" } ?? "your models are") on it" }
    }

    /// Looks for the models again: their disk may have come, gone, or been
    /// renamed. A worker that has its model open goes on.
    private func findModels() {
        store = Self.store(store.root, defaults)
        refresh()
    }

    /// Keeps models in `folder` from now on, or in Hugging Face's own cache
    /// when nil. Nothing is moved: the models already in it are there to use,
    /// and the ones in the folder before stay in it. Only while nothing is
    /// set up, loaded or running.
    func keepModels(in folder: URL?) throws {
        guard !busy, !moving else { return }
        try save(folder, SettingKey.models)
        ownModelsFolder = folder != nil
        findModels()
    }

    /// Not while `weights` are in memory, or the engine is busy.
    func canKeep(_ weights: EnginePackage.Weights, of package: EnginePackage) -> Bool {
        !moving && !isLoaded(package, weights) && setups[package.id] == nil && loading[package.id] == nil
    }

    /// Keeps `weights` alone in `folder`, or with the other models when nil;
    /// nothing is moved.
    func keep(_ weights: EnginePackage.Weights, of package: EnginePackage, in folder: URL?) throws {
        guard canKeep(weights, of: package) else { return }
        try save(folder, SettingKey.models(package, weights))
        errors[package.id] = nil
        findModels()
    }

    private func save(_ folder: URL?, _ key: String) throws {
        guard let folder else {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: SettingKey.bookmark(key))
            return
        }
        let hub = EngineStore.cache(in: folder.standardizedFileURL)
        try FileManager.default.createDirectory(at: hub, withIntermediateDirectories: true)
        // A disk that can only be read will do for models already on it.
        let names = try FileManager.default.contentsOfDirectory(atPath: hub.path)
        guard FileManager.default.isWritableFile(atPath: hub.path) || names.contains(where: { $0.hasPrefix("models--") }) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defaults.set(hub.path, forKey: key)
        defaults.set(try? hub.bookmarkData(), forKey: SettingKey.bookmark(key))
    }

    /// Moves every file to `folder`, which must be empty. Only while nothing is
    /// set up, loaded or running. Each package then needs a quick Set Up again.
    func move(to folder: URL) async throws {
        guard !busy, !moving else { return }
        let destination = folder.standardizedFileURL
        guard destination != store.root.standardizedFileURL else { return }
        moving = true
        defer { moving = false }
        let store = store
        try await Task.detached { try store.move(to: destination) }.value
        self.store = Self.store(destination, defaults)
        if destination == EngineStore.defaultRoot.standardizedFileURL {
            defaults.removeObject(forKey: SettingKey.storage)
        } else {
            defaults.set(destination.path, forKey: SettingKey.storage)
        }
        refresh()
    }
}
