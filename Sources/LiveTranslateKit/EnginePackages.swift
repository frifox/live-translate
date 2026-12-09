import Foundation

// An engine package: one model on one engine, set up and kept on its own, like
// a container. Each has its own Python environment and its own copy of its
// weights, in its own folder, so a new version (GigaAM-v3 → v4) or a different
// model (Qwen3-TTS → another voice) is a new package beside the old one: the
// user sets it up from the app, switches between them while the app runs, and
// removes the one they no longer want. A package's files never change under
// another's.
//
// The catalog is part of the app: a new version of the app brings new packages,
// and a changed `setup` number on an old one asks for it to be set up again.

public struct EnginePackage: Identifiable, Hashable, Sendable {
    /// Its folder's name, and its key in settings: never reused.
    public let id: String
    /// The stage's model kind it fills.
    public let model: Model
    /// "GigaAM-v4".
    public let name: String
    /// What it is, in a few words: "Speech recognition, RNN-T, on MLX".
    public let detail: String
    public let engine: EngineKind
    /// Bumped when what setting it up installs changes; an older setup then
    /// has to be redone.
    public let setup: Int
    public let license: String
    public let source: URL?
    /// The weights' size, for the download's progress and the Set Up button.
    public let weightsBytes: Int64
    /// How it runs, or nil when this version of the app can't run it yet.
    public let runtime: Runtime?
    /// Shown only in Development mode.
    public let developer: Bool
    /// The GPU memory it takes at its peak, loaded and working; 0 for none.
    public var memoryBytes: Int64 = 0

    public struct Runtime: Hashable, Sendable {
        /// The Python it needs, downloaded by the app ("3.12").
        public let python: String
        /// pip requirements, each one line of a requirements file. URLs to
        /// archives, not git: a Mac without developer tools has no git.
        public let requirements: [String]
        /// The module in python/engines that runs it.
        public let worker: String
        /// A Hugging Face repository downloaded at setup, if any.
        public let weights: String?
        /// What loading it does, in order, as the worker reports it. Starting
        /// the worker comes first, for every package (`LoadStep.start`).
        public let loadSteps: [LoadStep]
    }

    /// One step of loading, as the user sees it.
    public struct LoadStep: Hashable, Sendable {
        public let id: String
        public let title: String

        public init(_ id: String, _ title: String) {
            self.id = id
            self.title = title
        }

        /// Starting Python and the worker, until it reports its first step.
        public static let start = LoadStep("start", "Starting the engine")
    }

    /// Every step of loading it: starting, then its own.
    public var loadSteps: [LoadStep] { [.start] + (runtime?.loadSteps ?? []) }

    public var available: Bool { runtime != nil }

    /// "946 MB", or "1.4 GB" over 1000 MB; nil for none.
    public var memorySize: String? {
        guard memoryBytes > 0 else { return nil }
        let megabytes = Double(memoryBytes) / 1_000_000
        if megabytes > 1000 {
            return (megabytes / 1000).formatted(.number.precision(.fractionLength(0...1))) + " GB"
        }
        return megabytes.formatted(.number.precision(.fractionLength(0))) + " MB"
    }

    /// "476 MB", "21 GB".
    public var weightsSize: String {
        ByteCountFormatter.string(fromByteCount: weightsBytes, countStyle: .file)
    }
}

public enum EngineCatalog {
    public static let gigaamV4 = EnginePackage(
        id: "gigaam-v4-mlx", model: .recognition, name: "GigaAM-v4",
        detail: "Russian speech recognition, RNN-T, on MLX", engine: .python, setup: 1,
        license: "MIT", source: URL(string: "https://github.com/aystream/gigaam-mlx"),
        weightsBytes: 476_000_000,
        runtime: .init(python: "3.12",
                       requirements: ["gigaam-mlx @ https://github.com/aystream/gigaam-mlx/archive/"
                           + "3cc96995b7e5d8b5e427933f35b089670567eef6.tar.gz"],
                       worker: "gigaam_v4", weights: "aystream/GigaAM-v4-e2e-rnnt-mlx",
                       loadSteps: [.init("import", "Loading MLX"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        // Measured with MLX: 946 MB loaded, 1,410 MB at its peak (loading,
        // and recognizing a 22 s chunk).
        developer: false, memoryBytes: 1_410_000_000)

    public static let madlad = EnginePackage(
        id: "madlad-400-10b", model: .translation, name: "MADLAD-400-10B-MT",
        detail: "Translation, 10B parameters, bf16, on PyTorch (Metal)", engine: .python, setup: 1,
        license: "Apache-2.0", source: URL(string: "https://huggingface.co/google/madlad400-10b-mt"),
        // Google's fp32 safetensors and tokenizer (its GGUF files are skipped),
        // cast to bf16 as they load.
        weightsBytes: 42_870_000_000,
        runtime: .init(python: "3.12",
                       requirements: ["torch==2.14.0", "transformers==5.17.0", "sentencepiece==0.2.2"],
                       worker: "madlad", weights: "google/madlad400-10b-mt",
                       loadSteps: [.init("import", "Loading PyTorch"),
                                   .init("weights", "Reading the model into memory"),
                                   .init("warmup", "Warming up")]),
        // Measured on Metal: 21,441 MB loaded, 21,553 MB at its peak
        // (translating a long sentence).
        developer: false, memoryBytes: 21_600_000_000)

    public static let qwen3TTS = EnginePackage(
        id: "qwen3-tts-1.7b", model: .voice, name: "Qwen3-TTS",
        detail: "Voice, 1.7B parameters, presets and cloned voices", engine: .python, setup: 1,
        license: "Apache-2.0", source: URL(string: "https://huggingface.co/Qwen"),
        // Not runnable yet: its weights, plus a little.
        weightsBytes: 4_500_000_000, runtime: nil, developer: false, memoryBytes: 5_000_000_000)

    /// No model: one Russian word per second. For trying setup and switching.
    public static let testWords = EnginePackage(
        id: "test-words", model: .recognition, name: "Test words",
        detail: "No model: one word per second, for testing", engine: .python, setup: 1,
        license: "—", source: nil, weightsBytes: 0,
        runtime: .init(python: "3.12", requirements: [], worker: "stand_in", weights: nil,
                       loadSteps: [.init("import", "Pretending to load"), .init("warmup", "Warming up")]),
        developer: true)

    public static let all = [gigaamV4, testWords, madlad, qwen3TTS]

    public static func of(_ model: Model) -> [EnginePackage] { all.filter { $0.model == model } }

    public static func named(_ id: String) -> EnginePackage? { all.first { $0.id == id } }
}

/// Where the app keeps what it sets up, under one folder the user picks:
///
///     engines/<package id>/venv          its Python environment
///     engines/<package id>/setup.json    what was set up, and where
///     python/                            the Pythons the environments use
///     cache/                             downloaded packages, reused
///
/// The weights are not there: they go to Hugging Face's own cache (`hub`),
/// where `hf` and other apps keep theirs, so a model is on disk once.
public struct EngineStore: Sendable {
    public let root: URL
    /// Hugging Face's cache of models, shared with other apps.
    public let hub: URL

    public init(root: URL, hub: URL = EngineStore.hubCache()) {
        self.root = root
        self.hub = hub
    }

    /// Where Hugging Face's own tools keep models: $HF_HUB_CACHE, else
    /// $HF_HOME/hub, else ~/.cache/huggingface/hub.
    public static func hubCache(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let path = { (value: String) in URL(fileURLWithPath: (value as NSString).expandingTildeInPath, isDirectory: true) }
        if let cache = environment["HF_HUB_CACHE"], !cache.isEmpty { return path(cache) }
        if let home = environment["HF_HOME"], !home.isEmpty { return path(home).appendingPathComponent("hub", isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub", isDirectory: true)
    }

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LiveTranslate", isDirectory: true)
    }

    public func folder(_ package: EnginePackage) -> URL {
        root.appendingPathComponent("engines/\(package.id)", isDirectory: true)
    }

    public func python(_ package: EnginePackage) -> URL {
        folder(package).appendingPathComponent("venv/bin/python")
    }

    /// Its model's folder in Hugging Face's cache, if it has one:
    /// models--<owner>--<name>, as Hugging Face names it.
    public func weights(_ package: EnginePackage) -> URL? {
        guard let repository = package.runtime?.weights else { return nil }
        return hub.appendingPathComponent("models--" + repository.replacingOccurrences(of: "/", with: "--"),
                                          isDirectory: true)
    }

    /// Whether its model is in the cache (or it needs none).
    public func hasWeights(_ package: EnginePackage) -> Bool {
        guard let weights = weights(package) else { return true }
        let snapshots = weights.appendingPathComponent("snapshots")
        return !((try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)) ?? []).isEmpty
    }

    private func record(_ package: EnginePackage) -> URL { folder(package).appendingPathComponent("setup.json") }

    public struct Record: Codable, Equatable, Sendable {
        public var setup: Int
        /// The folder it was set up in: an environment moved with the folder
        /// points at the old one, and needs setting up again.
        public var root: String
    }

    public enum Installed: Equatable, Sendable {
        case no
        /// Set up, but by an older app, in another folder, or its model has
        /// gone from the cache: Set Up again (quick if the model is there).
        case stale
        case yes
    }

    public func installed(_ package: EnginePackage) -> Installed {
        guard let data = try? Data(contentsOf: record(package)),
              let record = try? JSONDecoder().decode(Record.self, from: data) else { return .no }
        guard FileManager.default.isExecutableFile(atPath: python(package).path), hasWeights(package) else { return .stale }
        return record.setup == package.setup && record.root == root.path ? .yes : .stale
    }

    public func markInstalled(_ package: EnginePackage) throws {
        let data = try JSONEncoder().encode(Record(setup: package.setup, root: root.path))
        try data.write(to: record(package), options: .atomic)
    }

    /// Deletes its environment and setup if `engine`; its model if `model`,
    /// which other apps may share.
    public func remove(_ package: EnginePackage, engine: Bool = true, model: Bool = false) throws {
        var folders = engine ? [folder(package)] : []
        if model, let weights = weights(package) { folders.append(weights) }
        for folder in folders where FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    /// Bytes on disk under `url`.
    public static func size(of url: URL) -> Int64 {
        guard let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey],
                                                         options: [], errorHandler: nil) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in items {
            total += Int64((try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Its environment and its model.
    public func size(_ package: EnginePackage) -> Int64 {
        Self.size(of: folder(package)) + (weights(package).map(Self.size(of:)) ?? 0)
    }

    /// Its model alone, in the shared cache.
    public func modelSize(_ package: EnginePackage) -> Int64 { weights(package).map(Self.size(of:)) ?? 0 }

    /// What a worker runs with. Offline once set up: the weights are here, and
    /// nothing is fetched while the app runs. Downloading (setup), Hugging
    /// Face's Xet transfer is off: it assembles each file only at the end,
    /// where a plain download grows on disk as it arrives, which is how its
    /// progress and speed are measured. `token` is the user's Hugging Face
    /// token, if they gave one: higher limits, faster downloads.
    public func environment(_ package: EnginePackage, offline: Bool, token: String? = nil) -> [String: String] {
        var environment = [
            "HF_HUB_CACHE": hub.path,
            "HF_HUB_OFFLINE": offline ? "1" : "0",
            "HF_HUB_DISABLE_TELEMETRY": "1",
            "PYTHONNOUSERSITE": "1",
        ]
        if !offline {
            environment["HF_HUB_DISABLE_XET"] = "1"
            if let token, !token.isEmpty { environment["HF_TOKEN"] = token }
        }
        return environment
    }

    /// For uv: its Pythons and cache here, no user config read.
    public var uvEnvironment: [String: String] {
        [
            "UV_PYTHON_INSTALL_DIR": root.appendingPathComponent("python").path,
            "UV_CACHE_DIR": root.appendingPathComponent("cache").path,
            "UV_NO_CONFIG": "1",
            "UV_MANAGED_PYTHON": "1",
            "UV_PYTHON_DOWNLOADS": "automatic",
        ]
    }

    /// Moves everything to `destination`, which must be empty or missing. The
    /// environments then point at the old folder: each package needs a quick
    /// Set Up again (installed → .stale), its weights moved with it.
    public func move(to destination: URL) throws {
        let manager = FileManager.default
        guard !destination.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else {
            throw StoreError.inside
        }
        if manager.fileExists(atPath: destination.path) {
            let contents = try manager.contentsOfDirectory(atPath: destination.path).filter { $0 != ".DS_Store" }
            guard contents.isEmpty else { throw StoreError.notEmpty(destination.path) }
            try manager.removeItem(at: destination)
        }
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: root.path) {
            try manager.moveItem(at: root, to: destination)
        }
    }

    public enum StoreError: LocalizedError {
        case notEmpty(String)
        case inside
        public var errorDescription: String? {
            switch self {
            case .inside: "Choose a folder outside the current one"
            case .notEmpty(let path): "Choose an empty folder: \(path) already has files in it"
            }
        }
    }
}
