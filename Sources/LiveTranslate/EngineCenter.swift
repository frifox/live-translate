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
        case settingUp(EngineSetup.Progress)
        case ready
        case loading(Double?)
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

        var color: Color {
            switch self {
            case .unavailable, .notSetUp: .gray
            case .stale, .settingUp, .loading: .orange
            case .ready: .blue
            case .loaded, .inUse: .green
            case .failed: .red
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
    /// What the session is running: switched only when stopped.
    var inUse: Set<String> = []

    private var installed: [String: EngineStore.Installed] = [:]
    private var progress: [String: EngineSetup.Progress] = [:]
    private var setups: [String: Task<Void, Never>] = [:]
    private var loading: [String: Task<Bool, Never>] = [:]
    private var loadFraction: [String: Double?] = [:]
    private var loaded: [String: PythonRecognitionEngine] = [:]
    private var errors: [String: String] = [:]
    private var enabledIDs: Set<String>
    private var chosen: [Model: String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let root = defaults.string(forKey: SettingKey.storage).map { URL(fileURLWithPath: $0, isDirectory: true) }
        store = EngineStore(root: root ?? EngineStore.defaultRoot)
        enabledIDs = Set(EngineCatalog.all.filter { package in
            defaults.object(forKey: Self.enabledKey(package)) as? Bool ?? !package.developer
        }.map(\.id))
        chosen = Dictionary(uniqueKeysWithValues: Model.allCases.compactMap { model in
            defaults.string(forKey: Self.chosenKey(model)).map { (model, $0) }
        })
        refresh()
    }

    private static func enabledKey(_ package: EnginePackage) -> String { "engine.enabled.\(package.id)" }
    private static func chosenKey(_ model: Model) -> String { "engine.chosen.\(model.rawValue)" }

    /// Looks at the disk again.
    func refresh() {
        installed = Dictionary(uniqueKeysWithValues: EngineCatalog.all.map { ($0.id, store.installed($0)) })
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

    func choose(_ package: EnginePackage) {
        guard canChoose(package.model), isEnabled(package) else { return }
        let before = chosen(package.model)
        chosen[package.model] = package.id
        defaults.set(package.id, forKey: Self.chosenKey(package.model))
        if let before, before != package, loaded[before.id] != nil { Task { await unload(before) } }
    }

    func status(_ package: EnginePackage) -> EngineCenter.Status {
        guard package.available else { return .unavailable }
        if let progress = progress[package.id] { return .settingUp(progress) }
        if inUse.contains(package.id) { return .inUse }
        if loaded[package.id] != nil { return .loaded }
        if let fraction = loadFraction[package.id] { return .loading(fraction) }
        if let error = errors[package.id] { return .failed(error) }
        switch installed[package.id] ?? .no {
        case .no: return .notSetUp
        case .stale: return .stale
        case .yes: return .ready
        }
    }

    func error(_ package: EnginePackage) -> String? { errors[package.id] }

    /// Set up by this app, in this folder: it can be loaded (a failed load
    /// is tried again on Start).
    func isSetUp(_ package: EnginePackage) -> Bool { installed[package.id] == .yes && progress[package.id] == nil }

    /// Bytes on disk, for its tab and Remove's question.
    func size(_ package: EnginePackage) -> Int64 { store.size(package) }

    // MARK: Setup

    private var tools: (uv: URL, worker: URL) {
        let env = ProcessInfo.processInfo.environment
        let uv = env["LT_UV"].map(URL.init(fileURLWithPath:))
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/uv")
        let worker = env["LT_WORKER"].map(URL.init(fileURLWithPath:))
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/python/worker.py")
        return (uv, worker)
    }

    func setUp(_ package: EnginePackage) {
        guard package.available, setups[package.id] == nil, !moving else { return }
        errors[package.id] = nil
        progress[package.id] = EngineSetup.Progress(step: .python)
        let setup = EngineSetup(store: store, uv: tools.uv, worker: tools.worker)
        setups[package.id] = Task {
            do {
                try await setup.run(package) { step in
                    Task { @MainActor in
                        if self.setups[package.id] != nil { self.progress[package.id] = step }
                    }
                }
            } catch is CancellationError {
            } catch {
                errors[package.id] = error.localizedDescription
            }
            progress[package.id] = nil
            setups[package.id] = nil
            refresh()
        }
    }

    func cancelSetUp(_ package: EnginePackage) { setups[package.id]?.cancel() }

    /// Deletes its environment and weights. Not while it runs.
    func remove(_ package: EnginePackage) async {
        guard !inUse.contains(package.id) else { return }
        setups[package.id]?.cancel()
        await unload(package)
        do {
            try store.remove(package)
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
        guard installed[package.id] == .yes, progress[package.id] == nil, let runtime = package.runtime else {
            return false
        }
        for other in EngineCatalog.of(package.model) where other != package && loaded[other.id] != nil {
            await unload(other)
        }
        errors[package.id] = nil
        loadFraction[package.id] = .some(nil)
        let engine = PythonRecognitionEngine(
            python: store.python(package), script: tools.worker, engine: runtime.worker,
            weights: runtime.weights ?? "", environment: store.environment(package, offline: true))
        let task = Task<Bool, Never> {
            do {
                try await engine.load { step in
                    Task { @MainActor in
                        if self.loading[package.id] != nil, step.phase != .ready {
                            self.loadFraction[package.id] = .some(step.fraction)
                        }
                    }
                }
                loaded[package.id] = engine
                return true
            } catch {
                await engine.unload()
                errors[package.id] = error.localizedDescription
                return false
            }
        }
        loading[package.id] = task
        let done = await task.value
        loading[package.id] = nil
        loadFraction[package.id] = nil
        return done
    }

    func unload(_ package: EnginePackage) async {
        guard !inUse.contains(package.id), let engine = loaded.removeValue(forKey: package.id) else { return }
        await engine.unload()
    }

    /// The loaded recognizer of `package`, for the session.
    func recognizer(_ package: EnginePackage) -> PythonRecognitionEngine? { loaded[package.id] }

    /// The worker died: it has to be loaded again.
    func lost(_ package: EnginePackage, _ why: String) {
        loaded[package.id] = nil
        errors[package.id] = why
    }

    // MARK: Where the files are

    var busy: Bool { !setups.isEmpty || !loading.isEmpty || !loaded.isEmpty || !inUse.isEmpty }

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
        self.store = EngineStore(root: destination)
        if destination == EngineStore.defaultRoot.standardizedFileURL {
            defaults.removeObject(forKey: SettingKey.storage)
        } else {
            defaults.set(destination.path, forKey: SettingKey.storage)
        }
        refresh()
    }
}
