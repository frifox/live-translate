import CryptoKit
import Foundation

/// Sets up an engine package from the app on a Mac with nothing installed: no
/// Python, no developer tools, no git. uv, carried in the app, downloads a
/// standalone Python into the app's folder and installs the package's
/// requirements (prebuilt wheels, or pure-Python archives: nothing is
/// compiled) into the package's own environment; then the package's worker
/// downloads its weights. Run again, it repairs: what is already there is
/// reused.
public struct EngineSetup: Sendable {
    public enum Step: String, Sendable, CaseIterable {
        case python, packages, weights

        /// As a step in the list.
        public var title: String {
            switch self {
            case .python: "Download Python"
            case .packages: "Install the engine"
            case .weights: "Download the model"
            }
        }

        public var doing: String {
            switch self {
            case .python: "Getting Python"
            case .packages: "Installing the engine"
            case .weights: "Downloading the model"
            }
        }
    }

    public struct Progress: Equatable, Sendable {
        public var step: Step
        /// 0...1, or nil when it can't be told.
        public var fraction: Double?
        /// "230 MB of 476 MB", for the weights.
        public var detail: String?

        public init(step: Step, fraction: Double? = nil, detail: String? = nil) {
            self.step = step
            self.fraction = fraction
            self.detail = detail
        }
    }

    public enum SetupError: LocalizedError {
        case unavailable(String)
        case missing(String)
        case failed(Step, String)
        case away(String)

        public var errorDescription: String? {
            switch self {
            case .unavailable(let name): "\(name) can't be set up by this version of the app"
            case .missing(let what): "The app is missing \(what): download it again"
            case .away(let path): "The disk with the models folder (\(path)) isn't connected"
            case .failed(let step, let why):
                "\(step.doing) failed. Check the internet connection and try again. (\(why))"
            }
        }
    }

    public let store: EngineStore
    public let uv: URL
    public let worker: URL
    /// The user's Hugging Face token, for the model download.
    public let token: String?

    public init(store: EngineStore, uv: URL, worker: URL, token: String? = nil) {
        self.store = store
        self.uv = uv
        self.worker = worker
        self.token = token
    }

    /// The steps it takes for `package`, in order: the engine, unless
    /// `environment` is false (it is installed), then `weights`, if any.
    public static func steps(_ package: EnginePackage, environment: Bool = true,
                             weights: EnginePackage.Weights? = nil) -> [Step] {
        guard let runtime = package.runtime else { return [] }
        let engine: [Step] = environment ? [.python] + (runtime.requirements.isEmpty ? [] : [.packages]) : []
        return engine + (weights == nil ? [] : [.weights])
    }

    /// Installs the engine if `environment`, then downloads `weights`, if
    /// given. `output` gets every line the tools and the worker write.
    public func run(_ package: EnginePackage, environment: Bool = true, weights: EnginePackage.Weights? = nil,
                    progress: @escaping @Sendable (Progress) -> Void,
                    output: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        guard let runtime = package.runtime else { throw SetupError.unavailable(package.name) }
        guard FileManager.default.isExecutableFile(atPath: uv.path) else { throw SetupError.missing("uv") }
        guard FileManager.default.fileExists(atPath: worker.path) else { throw SetupError.missing("its worker script") }
        if let weights, EngineStore.missingDisk(store.hub(weights)) != nil { throw SetupError.away(store.hub(weights).path) }
        if environment { try await install(package, runtime: runtime, progress: progress, output: output) }
        if let weights {
            progress(Progress(step: .weights, fraction: 0))
            try await fetch(package, weights, progress: progress, output: output)
        }
    }

    /// Python, the packages, and the record that says they are there.
    private func install(_ package: EnginePackage, runtime: EnginePackage.Runtime,
                         progress: @escaping @Sendable (Progress) -> Void,
                         output: @escaping @Sendable (String) -> Void) async throws {
        let folder = store.folder(package)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        progress(Progress(step: .python))
        let pythons = Self.watch([store.root.appendingPathComponent("python")], total: nil, step: .python,
                                 progress: progress)
        defer { pythons.cancel() }
        try await Self.run(uv, ["venv", "--clear", "--python", runtime.python, "--no-project",
                                folder.appendingPathComponent("venv").path],
                           environment: store.uvEnvironment, step: .python, output: output)
        pythons.cancel()

        progress(Progress(step: .packages))
        if !runtime.requirements.isEmpty {
            // uv downloads into its cache, then links from there.
            let packages = Self.watch([store.root.appendingPathComponent("cache")], total: nil, step: .packages,
                                      progress: progress)
            defer { packages.cancel() }
            let file = folder.appendingPathComponent("requirements.txt")
            try (runtime.requirements.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
            try await Self.run(uv, ["pip", "install", "--python", store.python(package).path, "-r", file.path],
                               environment: store.uvEnvironment, step: .packages, output: output)
        }

        if let program = runtime.program {
            try await unpack(program, into: folder, output: output)
        }

        try store.markInstalled(package)
    }

    /// Downloads `program`'s archive, checks it, and unpacks it into `folder`.
    private func unpack(_ program: EnginePackage.Program, into folder: URL,
                        output: @escaping @Sendable (String) -> Void) async throws {
        output("$ download \(program.url.absoluteString)")
        let downloaded: URL
        do {
            let (file, response) = try await URLSession.shared.download(from: program.url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw SetupError.failed(.packages, "\(program.url.lastPathComponent) wasn't found")
            }
            downloaded = file
        } catch let error as SetupError {
            throw error
        } catch {
            throw SetupError.failed(.packages, error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: downloaded) }
        let digest = SHA256.hash(data: try Data(contentsOf: downloaded)).map { String(format: "%02x", $0) }.joined()
        guard digest == program.sha256 else {
            throw SetupError.failed(.packages, "\(program.url.lastPathComponent) isn't the file expected")
        }
        try await Self.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-xzf", downloaded.path, "-C", folder.path],
                           environment: [:], step: .packages, output: output)
    }

    /// The worker downloads the weights; their size on disk tells how far.
    private func fetch(_ package: EnginePackage, _ weights: EnginePackage.Weights,
                       progress: @escaping @Sendable (Progress) -> Void,
                       output: @escaping @Sendable (String) -> Void) async throws {
        let worker = PythonWorker(.init(python: store.python(package), script: worker, arguments: [package.runtime!.worker],
                                        environment: store.environment(weights, offline: false, token: token)),
                                  name: "setup.\(package.id)")
        worker.output = output
        defer { worker.stop() }
        let leftovers = Set(store.unfinished(weights).keys)
        let watch = Self.watch(total: max(weights.bytes, 1), step: .weights, progress: progress) { [store] in
            store.arrived(weights, leftovers: leftovers)
        }
        defer { watch.cancel() }
        do {
            for try await _ in worker.request(.fetch, text: weights.locator) {}
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SetupError.failed(.weights, error.localizedDescription)
        }
        try Task.checkCancellation()
    }

    private static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }

    /// `watch` for all that is in `folders`.
    static func watch(_ folders: [URL], total: Int64?, step: Step,
                      progress: @escaping @Sendable (Progress) -> Void) -> Task<Void, Never> {
        watch(total: total, step: step, progress: progress) {
            folders.reduce(Int64(0)) { $0 + EngineStore.size(of: $1) }
        }
    }

    /// Reports how much has arrived, by `size`, and how fast, every half
    /// second until cancelled: "230 MB of 476 MB · 12.3 MB/s" with a known
    /// total (and the fraction), "45 MB downloaded · 8.1 MB/s" without one,
    /// nothing while nothing arrives (already there).
    static func watch(total: Int64?, step: Step, progress: @escaping @Sendable (Progress) -> Void,
                      size: @escaping @Sendable () -> Int64) -> Task<Void, Never> {
        Task.detached {
            let baseline = size()
            var rate = TransferRate()
            while !Task.isCancelled {
                let have = size()
                rate.add(have, at: Date())
                let speed = rate.bytesPerSecond.map { " · \(TransferRate.format($0))" } ?? ""
                if let total {
                    progress(Progress(step: step, fraction: min(Double(have) / Double(total), 0.99),
                                      detail: "\(bytes(have)) of \(bytes(total))\(speed)"))
                } else if have > baseline {
                    progress(Progress(step: step, detail: "\(bytes(have - baseline)) downloaded\(speed)"))
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Runs a tool to its end; cancelling the task stops it.
    static func run(_ tool: URL, _ arguments: [String], environment: [String: String], step: Step,
                    output: @escaping @Sendable (String) -> Void) async throws {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        output("$ \(tool.lastPathComponent) \(arguments.joined(separator: " "))")
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        let lines = LockedLines()
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            lines.add(text)
            for line in lines.whole(text) { output(line) }
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in continuation.resume() }
                do { try process.run() } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: SetupError.failed(step, error.localizedDescription))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        errors.fileHandleForReading.readabilityHandler = nil
        for line in lines.rest() { output(line) }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            throw SetupError.failed(step, lines.last ?? "exit \(process.terminationStatus)")
        }
    }
}

/// The last non-empty line a tool wrote, collected from its output thread.
private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    private var buffer = LineBuffer()

    func whole(_ piece: String) -> [String] { lock.withLock { buffer.feed(piece) } }
    func rest() -> [String] { lock.withLock { buffer.flush() } }

    func add(_ piece: String) {
        lock.withLock {
            text += piece
            if text.count > 4000 { text = String(text.suffix(2000)) }
        }
    }

    var last: String? {
        lock.withLock {
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .last { !$0.isEmpty }
        }
    }
}
