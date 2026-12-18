import Foundation
import os

/// A Python engine's worker process: started by the app, spoken to in frames
/// (see WorkerProtocol). Each request gets an id; the worker's replies to it
/// come back as a stream that ends with its `done` or `error`.
///
/// If the process dies, every open request fails, and the next request starts
/// a new process: a crash never takes the app down. The engine then has to
/// load its model again.
public final class PythonWorker: @unchecked Sendable {
    public struct Launch: Sendable {
        public var python: URL
        public var script: URL
        public var arguments: [String]
        /// Added to the app's own environment.
        public var environment: [String: String]

        public init(python: URL, script: URL, arguments: [String] = [], environment: [String: String] = [:]) {
            self.python = python
            self.script = script
            self.arguments = arguments
            self.environment = environment
        }
    }

    public enum WorkerError: LocalizedError, Equatable {
        case failed(String)
        case exited(String)

        public var errorDescription: String? {
            switch self {
            // The workers raise RuntimeError with words meant for the user.
            case .failed(let message):
                message.hasPrefix("RuntimeError: ") ? String(message.dropFirst("RuntimeError: ".count)) : message
            case .exited(let why): "The worker stopped: \(why)"
            }
        }

        /// What to say of a sentence the engine left out (cloud.py's
        /// `Skipped`), going on with the next; nil for any other failure.
        public var skipped: String? {
            guard case .failed(let message) = self, message.hasPrefix("Skipped: ") else { return nil }
            return String(message.dropFirst("Skipped: ".count))
        }
    }

    public let launch: Launch
    private let name: String
    private let log: Logger
    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?
    private var reader = FrameReader()
    private var nextID: UInt64 = 1
    private var open: [UInt64: AsyncThrowingStream<WorkerFrame, Error>.Continuation] = [:]
    /// The last lines the worker wrote to stderr, for saying why it stopped.
    private var lastLines: [String] = []
    private var outputLines = LineBuffer()

    /// Each line the worker writes to stderr, as it comes, for the activity
    /// the user sees. Set before the first request.
    public var output: (@Sendable (String) -> Void)?

    public init(_ launch: Launch, name: String) {
        self.launch = launch
        self.name = name
        log = Logger(subsystem: "com.frifox.livetranslate", category: "worker.\(name)")
    }

    deinit { stop() }

    public var running: Bool { lock.withLock { process?.isRunning ?? false } }

    /// Sends a request; its replies, up to and without its `done`.
    public func request(_ type: WorkerMessage, text: String? = nil, language: String? = nil, source: String? = nil,
                        context: String? = nil, key: String? = nil,
                        voice: VoiceChoice? = nil, sampling: [String: Double]? = nil,
                        start: Double? = nil, audio: [Float] = []) -> AsyncThrowingStream<WorkerFrame, Error> {
        AsyncThrowingStream { continuation in
            let id: UInt64
            do {
                id = try lock.withLock { () throws -> UInt64 in
                    try startIfNeeded()
                    let id = nextID
                    nextID += 1
                    open[id] = continuation
                    return id
                }
                try send(WorkerFrame(WorkerHeader(id: id, type: type, text: text, language: language, source: source,
                                                  context: context, key: key, voice: voice,
                                                  sampling: sampling, start: start), audio: audio))
            } catch {
                continuation.finish(throwing: error)
                return
            }
            // The reader stopped reading: the worker stops working on it.
            continuation.onTermination = { [weak self] reason in
                guard case .cancelled = reason, let self else { return }
                let wasOpen = self.lock.withLock { self.open.removeValue(forKey: id) != nil }
                if wasOpen { try? self.send(WorkerFrame(WorkerHeader(id: id, type: .cancel))) }
            }
        }
    }

    public func stop() {
        let (process, continuations) = lock.withLock { () -> (Process?, [AsyncThrowingStream<WorkerFrame, Error>.Continuation]) in
            let taken = (self.process, Array(open.values))
            self.process = nil
            input = nil
            open = [:]
            return taken
        }
        process?.terminationHandler = nil
        if process?.isRunning == true { process?.terminate() }
        for continuation in continuations { continuation.finish(throwing: CancellationError()) }
    }

    // MARK: Process

    /// Called with the lock held.
    private func startIfNeeded() throws {
        if let process, process.isRunning { return }
        let process = Process()
        process.executableURL = launch.python
        process.arguments = ["-u", launch.script.path] + launch.arguments
        var environment = ProcessInfo.processInfo.environment
        environment.merge(launch.environment) { $1 }
        environment["PYTHONUNBUFFERED"] = "1"
        process.environment = environment
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty { self?.received(data) }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty { self?.logged(data) }
        }
        process.terminationHandler = { [weak self] process in
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            self?.exited(process)
        }
        reader = FrameReader()
        lastLines = []
        try process.run()
        log.info("started \(self.launch.script.lastPathComponent, privacy: .public) (pid \(process.processIdentifier))")
        self.process = process
        input = stdin.fileHandleForWriting
    }

    private func send(_ frame: WorkerFrame) throws {
        let data = try frame.encoded()
        guard let input = lock.withLock({ input }) else { throw WorkerError.exited("not running") }
        try input.write(contentsOf: data)
    }

    private func received(_ data: Data) {
        let delivered: [(WorkerFrame, AsyncThrowingStream<WorkerFrame, Error>.Continuation?)]
        do {
            delivered = try lock.withLock {
                try reader.read(data).map { frame -> (WorkerFrame, AsyncThrowingStream<WorkerFrame, Error>.Continuation?) in
                    let id = frame.header.id
                    let ends = frame.header.type == .done || frame.header.type == .error
                    return (frame, ends ? open.removeValue(forKey: id) : open[id])
                }
            }
        } catch {
            log.error("bad frame from the worker: \(error.localizedDescription, privacy: .public)")
            lock.withLock { process }?.terminate() // restarted on the next request
            return
        }
        for (frame, continuation) in delivered {
            switch frame.header.type {
            case .done: continuation?.finish()
            case .error: continuation?.finish(throwing: WorkerError.failed(frame.header.text ?? "The worker failed"))
            default: continuation?.yield(frame)
            }
        }
    }

    private func logged(_ data: Data) {
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        for line in lines { log.notice("\(line, privacy: .public)") }
        if let output { for line in lock.withLock({ outputLines.feed(text) }) { output(line) } }
        lock.withLock { lastLines = Array((lastLines + lines).suffix(12)) }
    }

    private func exited(_ process: Process) {
        let (continuations, lines) = lock.withLock { () -> ([AsyncThrowingStream<WorkerFrame, Error>.Continuation], [String]) in
            guard self.process === process else { return ([], []) }
            let taken = Array(open.values)
            open = [:]
            self.process = nil
            input = nil
            return (taken, lastLines)
        }
        let status = process.terminationStatus
        let why = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "exit status \(status)"
        log.error("exited with status \(status): \(why, privacy: .public)")
        for continuation in continuations { continuation.finish(throwing: WorkerError.exited(why)) }
    }
}
