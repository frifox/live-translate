import XCTest
@testable import LiveTranslateKit

/// Ported from the Python app's tests/test_startup_progress.py, plus the step
/// list and its report.
final class StepTimingsTests: XCTestCase {
    func testTheFirstLoadHasNothingToGoOnButIsRecorded() {
        var timings = StepTimings()
        XCTAssertNil(timings.expected("A"))
        timings.record(["A": 2, "B": 6])
        XCTAssertEqual(timings.runs, [.init(steps: ["A": 2, "B": 6], total: 8)])
    }

    func testEachStepIsExpectedToTakeItsAverage() {
        var timings = StepTimings()
        timings.record(["A": 2, "B": 6])
        timings.record(["A": 4, "B": 8])
        XCTAssertEqual(timings.expected("A"), 3)
        XCTAssertEqual(timings.expected("B"), 7)
    }

    func testOnlyTheLastThreeAreKept() {
        var timings = StepTimings()
        for seconds in [1.0, 2, 3, 4] { timings.record(["A": seconds]) }
        XCTAssertEqual(timings.runs.map(\.total), [2, 3, 4])
        XCTAssertEqual(timings.expected("A"), 3)
    }

    func testAStepNeverSeenLeavesEqualShares() {
        var timings = StepTimings()
        timings.record(["A": 4])
        var activity = Activity(.load, package: EngineCatalog.testWords,
                                steps: [ActivityStep(id: "A", title: "A"), ActivityStep(id: "New", title: "New")])
        timings.apply(to: &activity)
        XCTAssertNil(activity.steps[0].expected)
    }

    func testItSurvivesBeingSaved() throws {
        var timings = StepTimings()
        timings.record(["A": 1.234])
        let back = try JSONDecoder().decode(StepTimings.self, from: JSONEncoder().encode(timings))
        XCTAssertEqual(back, timings)
        XCTAssertEqual(back.expected("A"), 1.23)
    }
}

final class ActivityTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1000)

    private func load(_ timed: [String: Double]? = nil) -> Activity {
        var activity = Activity(.load, package: EngineCatalog.testWords,
                                steps: [ActivityStep(id: "A", title: "First"), ActivityStep(id: "B", title: "Second")],
                                started: t0)
        if let timed {
            var timings = StepTimings()
            timings.record(timed)
            timings.apply(to: &activity)
        }
        return activity
    }

    func testTimedStepsRunTheBarSmoothlyByTheirShare() {
        // A 3 s, B 7 s: A runs 0 → 30 %, B 30 → 100 % (never past 99).
        var activity = load(["A": 3, "B": 7])
        activity.begin("A", at: t0)
        XCTAssertEqual(activity.progress(at: t0), 0)
        XCTAssertEqual(activity.progress(at: t0 + 1.5), 0.15, accuracy: 1e-9)
        // A runs long: the bar waits at A's share, never past it.
        XCTAssertEqual(activity.progress(at: t0 + 9), 0.3 * 0.99, accuracy: 1e-9)
        activity.begin("B", at: t0 + 9)
        XCTAssertEqual(activity.progress(at: t0 + 9 + 3.5), 0.65, accuracy: 1e-9)
        XCTAssertEqual(activity.progress(at: t0 + 60), 0.99, accuracy: 1e-9)
        activity.finish(at: t0 + 20)
        XCTAssertEqual(activity.progress(at: t0 + 20), 1)
        XCTAssertEqual(activity.durations, ["A": 9, "B": 11])
    }

    func testUntimedStepsShareEquallyAndAMeasuredStepCounts() {
        var activity = load()
        activity.begin("A", at: t0)
        XCTAssertEqual(activity.progress(at: t0 + 100), 0)
        activity.begin("B", at: t0 + 1)
        activity.update("B", fraction: 0.5, detail: "1 MB of 2 MB")
        XCTAssertEqual(activity.progress(at: t0 + 2), 0.75, accuracy: 1e-9)
        XCTAssertEqual(activity.steps[1].detail, "1 MB of 2 MB")
    }

    func testAStepNotNeededIsSkipped() {
        var activity = load()
        activity.begin("B", at: t0)
        XCTAssertEqual(activity.steps[0].state, .skipped)
        activity.finish(at: t0 + 1)
        XCTAssertEqual(activity.steps.map(\.state), [.skipped, .done])
    }

    func testOutputShowsOnTheRunningStepAndIsCapped() {
        var activity = load()
        activity.begin("A", at: t0)
        for i in 0 ..< Activity.keptLines + 10 { activity.log("line \(i)", at: t0) }
        XCTAssertEqual(activity.output.count, Activity.keptLines)
        XCTAssertEqual(activity.output.last?.text, "line \(Activity.keptLines + 9)")
        XCTAssertEqual(activity.steps[0].detail, "line \(Activity.keptLines + 9)")
    }

    func testAFailureReportSaysWhereAndWhy() {
        var activity = load()
        activity.begin("A", at: t0)
        activity.log("Resolved 12 packages", at: t0 + 0.5)
        activity.begin("B", at: t0 + 1)
        activity.fail("No space left on device", at: t0 + 3)
        XCTAssertEqual(activity.steps.map(\.state), [.done, .failed])
        let home = FileManager.default.homeDirectoryForCurrentUser
        let report = activity.report(app: "Live Translate 1.0 (1)",
                                     folder: home.appendingPathComponent("Library/Application Support/LiveTranslate"))
        XCTAssertTrue(report.contains("Loading Test words: failed after 3.0 s"), report)
        XCTAssertTrue(report.contains("✓ First — 1.0 s"), report)
        XCTAssertTrue(report.contains("✗ Second — 2.0 s"), report)
        XCTAssertTrue(report.contains("Error: No space left on device"), report)
        XCTAssertTrue(report.contains("[+0.5s] Resolved 12 packages"), report)
        XCTAssertTrue(report.contains("Folder: ~/Library/Application Support/LiveTranslate"), report)
        XCTAssertFalse(report.contains(home.path), "the report must not carry the user's name")
    }

    func testCancelling() {
        var activity = load()
        activity.begin("A", at: t0)
        activity.cancel(at: t0 + 1)
        XCTAssertTrue(activity.cancelled)
        XCTAssertFalse(activity.running)
        XCTAssertEqual(activity.steps[0].state, .failed)
    }
}

final class TransferRateTests: XCTestCase {
    func testSpeedOverTheLastSeconds() {
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        var rate = TransferRate(window: 3)
        rate.add(0, at: t0)
        XCTAssertNil(rate.bytesPerSecond, "one sample says nothing")
        rate.add(5_000_000, at: t0 + 1)
        XCTAssertEqual(rate.bytesPerSecond, 5_000_000)
        rate.add(10_000_000, at: t0 + 2)
        rate.add(10_000_000, at: t0 + 5) // stalled: the first samples age out
        XCTAssertEqual(rate.bytesPerSecond!, 0, accuracy: 1)
    }

    func testFormatting() {
        XCTAssertEqual(TransferRate.format(12_300_000), "12.3 MB/s")
        XCTAssertEqual(TransferRate.format(850_000), "850 KB/s")
        XCTAssertEqual(TransferRate.format(10), "0 KB/s")
    }

    func testAMeasuredDetailIsNotReplacedByOutput() {
        var activity = Activity(.setup, package: EngineCatalog.gigaamV4,
                                steps: [ActivityStep(id: "weights", title: "Download the model")])
        activity.begin("weights")
        activity.update("weights", fraction: nil, detail: "230 MB of 476 MB · 12.3 MB/s")
        activity.log("Fetching 4 files")
        XCTAssertEqual(activity.steps[0].detail, "230 MB of 476 MB · 12.3 MB/s")
    }
}

final class LineBufferTests: XCTestCase {
    func testPiecesCutAnywhereComeOutAsWholeLines() {
        // As uv's output arrived in the app: "typing-extensions==4", ".", "16.0".
        var buffer = LineBuffer()
        var lines: [String] = []
        for piece in [" + truststore==0.10.5\n + typing-extensions==4", ".", "16.0\n", "Done"] {
            lines += buffer.feed(piece)
        }
        lines += buffer.flush()
        XCTAssertEqual(lines, [" + truststore==0.10.5", " + typing-extensions==4.16.0", "Done"])
    }

    func testABarRedrawReplacesItsLine() {
        var buffer = LineBuffer()
        let lines = buffer.feed("Fetching 5 files:   0%|\rFetching 5 files:  20%|\rFetching 5 files: 100%|\nnext\n")
        XCTAssertEqual(lines, ["Fetching 5 files:   0%|", "\rFetching 5 files:  20%|",
                               "\rFetching 5 files: 100%|", "next"])
        var activity = Activity(.setup, package: EngineCatalog.gigaamV4, steps: [])
        for line in lines { activity.log(line) }
        XCTAssertEqual(activity.output.map(\.text), ["Fetching 5 files: 100%|", "next"])
    }

    func testWindowsLineEnds() {
        var buffer = LineBuffer()
        XCTAssertEqual(buffer.feed("a\r\nb\r\n"), ["a", "b"])
    }
}

final class HuggingFaceTests: XCTestCase {
    func testAPastedTokenIsCleanedOrRefused() {
        XCTAssertEqual(HuggingFace.cleaned("  hf_abcdefghijklmnopqrstuvwx\n"), "hf_abcdefghijklmnopqrstuvwx")
        XCTAssertNil(HuggingFace.cleaned("abcdefghijklmnopqrstuvwxyz"))
        XCTAssertNil(HuggingFace.cleaned("hf_short"))
        XCTAssertNil(HuggingFace.cleaned("hf_abcdefghij klmnopqrstuvwx"))
        XCTAssertEqual(HuggingFace.hint("hf_abcdefghijklmnopqrstuvwx"), "hf_…uvwx")
    }

    func testTheTokenGoesOnlyToTheDownload() {
        let store = EngineStore(root: URL(fileURLWithPath: "/tmp/lt"))
        let download = store.environment(EngineCatalog.gigaamV4.weights.first, offline: false, token: "hf_x")
        XCTAssertEqual(download["HF_TOKEN"], "hf_x")
        XCTAssertEqual(download["HF_HUB_DISABLE_XET"], "1", "Xet assembles files at the end: no progress")
        let running = store.environment(EngineCatalog.gigaamV4.weights.first, offline: true, token: "hf_x")
        XCTAssertNil(running["HF_TOKEN"])
        XCTAssertEqual(running["HF_HUB_OFFLINE"], "1")
    }
}
