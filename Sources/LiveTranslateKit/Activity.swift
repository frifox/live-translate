import Foundation

// What an engine is doing while the user waits: setting up (downloads and
// installs) or loading into memory. A list of steps, each pending, running,
// done, skipped or failed, with its own progress; everything the tools and the
// worker wrote along the way; and, when it fails, a report to copy into a bug
// report.

public struct ActivityStep: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case pending, running, done, skipped, failed }

    public let id: String
    public let title: String
    public var state: State = .pending
    public var started: Date?
    public var ended: Date?
    /// The step's own progress, when it can be measured (a download): 0...1.
    public var fraction: Double?
    /// What it is doing now: "230 MB of 476 MB", or the last line of output.
    public var detail: String?
    /// The detail is measured (a download's size and speed): output lines
    /// don't replace it.
    public var measured = false
    /// How long it took the last few times (StepTimings), to run its bar
    /// forward smoothly while it can't be measured.
    public var expected: Double?

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    public func elapsed(at now: Date) -> Double? {
        guard let started else { return nil }
        return (ended ?? now).timeIntervalSince(started)
    }

    /// 0...1 where it can be told: measured, else from its expected time
    /// (never quite 1 until done), else nil.
    public func progress(at now: Date) -> Double? {
        switch state {
        case .done, .skipped: return 1
        case .pending: return 0
        case .running, .failed:
            if let fraction { return fraction }
            guard let expected, expected > 0, let elapsed = elapsed(at: now) else { return nil }
            return min(0.99, elapsed / expected)
        }
    }
}

public struct ActivityLine: Equatable, Sendable {
    public let time: Date
    public let text: String
}

public struct Activity: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case setup, load }

    public let id = UUID()
    public let kind: Kind
    public let package: EnginePackage
    public var steps: [ActivityStep]
    public private(set) var output: [ActivityLine] = []
    public let started: Date
    public var ended: Date?
    public var error: String?
    public var cancelled = false

    /// Lines kept for the report: the end of a long install is what matters.
    public static let keptLines = 400

    public init(_ kind: Kind, package: EnginePackage, steps: [ActivityStep], started: Date = Date()) {
        self.kind = kind
        self.package = package
        self.steps = steps
        self.started = started
    }

    public var title: String {
        switch kind {
        case .setup: "Setting up \(package.name)"
        case .load: "Loading \(package.name)"
        }
    }

    public var running: Bool { ended == nil }
    public var failed: Bool { error != nil }
    public var current: ActivityStep? { steps.first { $0.state == .running } }

    // MARK: Changes

    /// Ends the step running now (done) and starts `id`. Steps between are
    /// skipped: they weren't needed.
    public mutating func begin(_ id: String, at now: Date = Date()) {
        guard let index = steps.firstIndex(where: { $0.id == id }), steps[index].state == .pending else { return }
        for i in steps.indices where i < index {
            if steps[i].state == .running { finishStep(i, at: now) }
            if steps[i].state == .pending { steps[i].state = .skipped }
        }
        steps[index].state = .running
        steps[index].started = now
    }

    public mutating func update(_ id: String, fraction: Double?, detail: String?) {
        guard let index = steps.firstIndex(where: { $0.id == id }), steps[index].state == .running else { return }
        if let fraction { steps[index].fraction = min(max(fraction, 0), 1) }
        if let detail {
            steps[index].detail = detail
            steps[index].measured = true
        }
    }

    /// A line of output. One starting with "\r" (LineBuffer) redraws the
    /// line before it, as a progress bar does.
    public mutating func log(_ text: String, at now: Date = Date()) {
        let redraw = text.hasPrefix("\r")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if redraw, !output.isEmpty {
            output[output.count - 1] = ActivityLine(time: now, text: trimmed)
        } else {
            output.append(ActivityLine(time: now, text: trimmed))
        }
        if output.count > Self.keptLines { output.removeFirst(output.count - Self.keptLines) }
        // The running step shows what is happening, unless it is measured.
        if let index = steps.firstIndex(where: { $0.state == .running }), !steps[index].measured {
            steps[index].detail = String(trimmed.prefix(160))
        }
    }

    public mutating func finish(at now: Date = Date()) {
        for i in steps.indices {
            switch steps[i].state {
            case .running: finishStep(i, at: now)
            case .pending: steps[i].state = .skipped
            default: break
            }
        }
        ended = now
    }

    public mutating func fail(_ error: String, at now: Date = Date()) {
        if let index = steps.firstIndex(where: { $0.state == .running }) {
            steps[index].state = .failed
            steps[index].ended = now
        }
        self.error = error
        log("Error: \(error)", at: now)
        ended = now
    }

    public mutating func cancel(at now: Date = Date()) {
        if let index = steps.firstIndex(where: { $0.state == .running }) {
            steps[index].state = .failed
            steps[index].ended = now
        }
        cancelled = true
        log("Cancelled", at: now)
        ended = now
    }

    private mutating func finishStep(_ index: Int, at now: Date) {
        steps[index].state = .done
        steps[index].ended = now
        steps[index].fraction = 1
    }

    /// Seconds each finished step took, for StepTimings.
    public var durations: [String: Double] {
        Dictionary(uniqueKeysWithValues: steps.compactMap { step in
            step.state == .done ? step.elapsed(at: step.ended ?? Date()).map { (step.id, $0) } : nil
        })
    }

    // MARK: Progress

    /// The whole of it, 0...1, never 1 before it ends. With past timings each
    /// step takes its share of the expected total (as in the Python app's
    /// startup_progress.py); without, each step an equal share.
    public func progress(at now: Date) -> Double {
        if ended != nil && error == nil && !cancelled { return 1 }
        let counted = steps.filter { $0.state != .skipped }
        guard !counted.isEmpty else { return 0 }
        let timed = counted.allSatisfy { ($0.expected ?? 0) > 0 }
        let weights = counted.map { timed ? $0.expected! : 1 }
        let total = weights.reduce(0, +)
        var done = 0.0
        for (step, weight) in zip(counted, weights) {
            done += weight * (step.progress(at: now) ?? 0)
        }
        return min(0.99, done / total)
    }

    // MARK: Report

    /// For a bug report: what was done, where it stopped, and the output.
    public func report(app: String, folder: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let process = ProcessInfo.processInfo
        var lines: [String] = []
        lines.append("\(app) — macOS \(process.operatingSystemVersionString), \(Self.architecture)")
        lines.append("Engine: \(package.name) (\(package.id), setup \(package.setup), \(package.engine.name) engine)")
        lines.append("Folder: \(folder.path.replacingOccurrences(of: home, with: "~"))")
        let outcome = cancelled ? "cancelled" : error != nil ? "failed" : ended != nil ? "finished" : "still running"
        let took = ((ended ?? Date()).timeIntervalSince(started)).formatted(.number.precision(.fractionLength(1)))
        lines.append("\(title): \(outcome) after \(took) s")
        lines.append("")
        lines.append("Steps:")
        for step in steps {
            let mark = switch step.state {
            case .done: "✓"
            case .failed: "✗"
            case .running: "…"
            case .skipped: "–"
            case .pending: "·"
            }
            let seconds = step.elapsed(at: ended ?? Date()).map { " — \($0.formatted(.number.precision(.fractionLength(1)))) s" } ?? ""
            lines.append("  \(mark) \(step.title)\(seconds)")
        }
        if let error {
            lines.append("")
            lines.append("Error: \(error)")
        }
        lines.append("")
        lines.append("Output (last \(Self.keptLines) lines):")
        for line in output {
            let offset = line.time.timeIntervalSince(started).formatted(.number.precision(.fractionLength(1)))
            lines.append("[+\(offset)s] \(line.text)")
        }
        return lines.joined(separator: "\n").replacingOccurrences(of: home, with: "~")
    }

    private static var architecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }
}

/// How long each step took the last few times, to place a step on the whole
/// and run the bar forward smoothly (a port of the Python app's
/// startup_progress.py). Kept per engine package and kind: the last
/// `keptRuns` that finished. With none yet, there is nothing to go on.
public struct StepTimings: Codable, Equatable, Sendable {
    public struct Run: Codable, Equatable, Sendable {
        public var steps: [String: Double]
        public var total: Double
    }

    public static let keptRuns = 3
    public private(set) var runs: [Run]

    public init(runs: [Run] = []) { self.runs = Array(runs.filter { $0.total > 0 }.suffix(Self.keptRuns)) }

    /// The step's average over the runs that had it, or nil.
    public func expected(_ step: String) -> Double? {
        let seen = runs.compactMap { $0.steps[step] }
        return seen.isEmpty ? nil : seen.reduce(0, +) / Double(seen.count)
    }

    public mutating func record(_ steps: [String: Double]) {
        let total = steps.values.reduce(0, +)
        guard total > 0 else { return }
        runs = Array((runs + [Run(steps: steps.mapValues { ($0 * 100).rounded() / 100 }, total: total)])
            .suffix(Self.keptRuns))
    }

    /// Each step's expected time put on `activity`'s steps. Only when every
    /// step has one: otherwise the shares would be wrong, and equal shares
    /// are used instead.
    public func apply(to activity: inout Activity) {
        let expected = activity.steps.map { expected($0.id) }
        guard expected.allSatisfy({ $0 != nil }) else { return }
        for i in activity.steps.indices { activity.steps[i].expected = expected[i] }
    }
}

/// How fast something is arriving, over the last few seconds: a download
/// measured by how much is on disk.
public struct TransferRate: Sendable {
    public let window: TimeInterval
    private var samples: [(time: Date, bytes: Int64)] = []

    public init(window: TimeInterval = 3) { self.window = window }

    public mutating func add(_ bytes: Int64, at time: Date) {
        samples.append((time, bytes))
        samples.removeAll { time.timeIntervalSince($0.time) > window }
    }

    /// Bytes a second, once there is a second or so to go on.
    public var bytesPerSecond: Double? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let seconds = last.time.timeIntervalSince(first.time)
        guard seconds >= 0.9 else { return nil }
        return max(0, Double(last.bytes - first.bytes) / seconds)
    }

    /// "12.3 MB/s", "850 KB/s", "0 KB/s".
    public static func format(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond >= 1000 else { return "0 KB/s" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(bytesPerSecond)) + "/s"
    }
}

/// Turns a tool's output, which arrives in pieces cut anywhere, into whole
/// lines. A line ended by a carriage return (a progress bar drawing over
/// itself) comes out with a leading "\r": it replaces the line before it.
public struct LineBuffer: Sendable {
    private var pending = ""
    private var overwriting = false

    public init() {}

    public mutating func feed(_ text: String) -> [String] {
        var lines: [String] = []
        for character in text {
            switch character {
            case "\n", "\r\n":
                lines.append((overwriting ? "\r" : "") + pending)
                pending = ""
                overwriting = false
            case "\r":
                // A bar redraw: what follows replaces this line.
                if !pending.isEmpty { lines.append((overwriting ? "\r" : "") + pending) }
                pending = ""
                overwriting = true
            default:
                pending.append(character)
            }
        }
        return lines
    }

    /// Whatever is left when the tool ends.
    public mutating func flush() -> [String] {
        defer { pending = "" }
        return pending.isEmpty ? [] : [(overwriting ? "\r" : "") + pending]
    }
}
