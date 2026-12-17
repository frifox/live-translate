import XCTest
@testable import LiveTranslateKit

/// The Swift side of a Python engine against the real worker script in its
/// stand-in mode, which needs only the system's Python, no model.
final class WorkerTests: XCTestCase {
    private var script: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("python/worker.py")
    }

    private func engine() throws -> PythonRecognitionEngine {
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "no system Python")
        return PythonRecognitionEngine(python: python, script: script, engine: "stand_in",
                                       environment: ["LT_STAND_IN_STEP_S": "0"])
    }

    func testLoadThenRecognize() async throws {
        let engine = try engine()
        try await engine.load { _ in }
        let words = try await RecognitionAdapter(engine: engine).words([Float](repeating: 0.1, count: 16_000 * 5))
        XCTAssertEqual(words.map(\.text), ["Раз", "два", "три", "четыре.", "Раз"])
        XCTAssertEqual(words[1].start, 1.1, accuracy: 1e-6)
        await engine.unload()
    }

    func testLoadReportsItsStepsAndOutput() async throws {
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "no system Python")
        let lines = Lines()
        let engine = PythonRecognitionEngine(python: python, script: script, engine: "stand_in",
                                             environment: ["LT_STAND_IN_STEP_S": "0"], output: { lines.add($0) })
        let steps = Lines()
        try await engine.load { if let step = $0.step { steps.add(step) } }
        XCTAssertEqual(steps.all, ["import", "warmup"])
        XCTAssertEqual(EngineCatalog.testWords.loadSteps.map(\.id), ["start", "import", "warmup"])
        try await Task.sleep(for: .milliseconds(200)) // stderr may trail the frames
        XCTAssertTrue(lines.all.contains("load: warmup"), "\(lines.all)")
        await engine.unload()
    }

    func testSpeechComesInPiecesAtItsRate() async throws {
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "no system Python")
        let engine = PythonSpeechEngine(python: python, script: script, engine: "stand_in", weights: "",
                                        environment: ["LT_STAND_IN_STEP_S": "0"])
        try await engine.load { _ in }
        var pieces: [[Float]] = []
        // 25 characters: 2.5 s, in half-second pieces.
        for try await piece in engine.synthesize(SpeechRequest(text: "Good afternoon, brothers.", language: "English",
                                                                voice: .preset("Aiden"))) {
            pieces.append(piece)
        }
        XCTAssertEqual(pieces.count, 5)
        XCTAssertEqual(pieces.map(\.count).reduce(0, +), 60_000)
        XCTAssertEqual(engine.sampleRate, 24_000)
        XCTAssertGreaterThan(pieces[0].map(abs).max() ?? 0, 0.05)
        await engine.unload()
    }

    func testRequestsAnswerInOrderAndTheWorkerKeepsRunning() async throws {
        let engine = try engine()
        try await engine.load { _ in }
        for seconds in 1 ... 3 {
            let words = try await RecognitionAdapter(engine: engine).words([Float](repeating: 0, count: 16_000 * seconds))
            XCTAssertEqual(words.count, seconds)
        }
        XCTAssertTrue(engine.alive)
        await engine.unload()
        XCTAssertFalse(engine.alive)
    }

    func testAnUnknownRequestFailsWithTheWorkersMessage() async throws {
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "no system Python")
        let worker = PythonWorker(.init(python: python, script: script, arguments: ["stand_in"]), name: "test")
        do {
            for try await _ in worker.request(.translate, text: "Привет") {}
            XCTFail("should fail")
        } catch let error as PythonWorker.WorkerError {
            XCTAssertEqual(error, .failed("ValueError: Engine does not do translate"))
        }
        worker.stop()
    }

    func testAWorkerThatCannotStartSaysWhy() async throws {
        let python = URL(fileURLWithPath: "/usr/bin/python3")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "no system Python")
        let worker = PythonWorker(.init(python: python, script: script, arguments: ["no-such-engine"]), name: "test")
        do {
            for try await _ in worker.request(.load) {}
            XCTFail("should fail")
        } catch let error as PythonWorker.WorkerError {
            guard case .exited(let why) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(why.contains("usage"), why)
        }
    }

    func testTranscriptOverTheWorker() async throws {
        let engine = try engine()
        try await engine.load { _ in }
        let adapter = RecognitionAdapter(engine: engine)
        let transcript = Transcript(afterUnchanged: 1, afterSilence: 0)
        transcript.add([Float](repeating: 0.1, count: 16_000 * 4))
        _ = try await transcript.step { try await adapter.words($0, start: $1) }
        transcript.add([Float](repeating: 0.1, count: 16_000 * 2))
        let result = try await transcript.step { try await adapter.words($0, start: $1) }
        XCTAssertEqual(result.final.map(\.text), ["Раз два три четыре."])
        await engine.unload()
    }
}

private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}
