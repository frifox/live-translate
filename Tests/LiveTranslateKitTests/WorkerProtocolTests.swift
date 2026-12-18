import XCTest
@testable import LiveTranslateKit

final class WorkerProtocolTests: XCTestCase {
    func testRoundTrip() throws {
        let frame = WorkerFrame(WorkerHeader(id: 7, type: .synthesize, text: "Добрый день", language: "English",
                                             voice: .cloned("pastor"), sampling: ["temperature": 0.7]),
                                audio: [0, 0.5, -1, .leastNonzeroMagnitude])
        var reader = FrameReader()
        XCTAssertEqual(try reader.read(frame.encoded()), [frame])
    }

    func testFramesSplitAnywhere() throws {
        let frames = [
            WorkerFrame(WorkerHeader(id: 1, type: .word, text: "плода,", start: 1.25, end: 1.5)),
            WorkerFrame(WorkerHeader(id: 2, type: .audio, sampleRate: 24000), audio: (0 ..< 1000).map { Float($0) / 1000 }),
            WorkerFrame(WorkerHeader(id: 2, type: .done)),
        ]
        let bytes = try frames.reduce(Data()) { $0 + (try $1.encoded()) }
        for piece in [1, 3, 7, 4096] {
            var reader = FrameReader()
            var read: [WorkerFrame] = []
            var offset = 0
            while offset < bytes.count {
                let end = min(offset + piece, bytes.count)
                read += try reader.read(bytes.subdata(in: offset ..< end))
                offset = end
            }
            XCTAssertEqual(read, frames, "in pieces of \(piece)")
        }
    }

    func testIncompleteFrameWaits() throws {
        let bytes = try WorkerFrame(WorkerHeader(id: 3, type: .done)).encoded()
        var reader = FrameReader()
        XCTAssertEqual(try reader.read(bytes.dropLast()), [])
        XCTAssertEqual(try reader.read(bytes.suffix(1)).count, 1)
    }

    func testOversizeHeaderThrows() {
        var reader = FrameReader()
        let length = UInt32(FrameReader.maxHeader + 1).bigEndian
        let bytes = withUnsafeBytes(of: length) { Data($0) }
        XCTAssertThrowsError(try reader.read(bytes)) {
            XCTAssertEqual($0 as? WorkerProtocolError, .headerTooLarge(FrameReader.maxHeader + 1))
        }
    }

    func testPayloadMustBeSamples() throws {
        var bytes = Data([0, 0, 0, 2]) + Data("{}".utf8)
        bytes += Data([0, 0, 0, 3, 1, 2, 3])
        var reader = FrameReader()
        XCTAssertThrowsError(try reader.read(bytes)) {
            XCTAssertEqual($0 as? WorkerProtocolError, .payloadNotSamples(3))
        }
    }
}

final class ContextHeaderTests: XCTestCase {
    func testTheConversationGoesToTheWorker() throws {
        let frame = WorkerFrame(WorkerHeader(id: 1, type: .translate, text: "Аминь.", context: "A"))
        let json = try XCTUnwrap(String(data: try frame.encoded().dropFirst(4).prefix(200), encoding: .utf8))
        XCTAssertTrue(json.contains("\"context\":\"A\""), json)
    }
}

final class PatchTests: XCTestCase {
    func testIdsAreUnique() {
        XCTAssertEqual(Set(Patches.all.map(\.id)).count, Patches.all.count)
    }

    func testASwitchSavedAsAFixCarriesOver() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "patch-migration-tests"))
        defaults.removePersistentDomain(forName: "patch-migration-tests")
        let patch = Patches.all[0]
        defaults.set(false, forKey: "fix.\(patch.id)")
        XCTAssertFalse(PatchSwitches(defaults: defaults).isOn(patch))
        XCTAssertNil(defaults.object(forKey: "fix.\(patch.id)"))
        defaults.removePersistentDomain(forName: "patch-migration-tests")
    }

    func testAWorkersOwnWordsShowWithoutTheirErrorsName() {
        typealias Failure = PythonWorker.WorkerError
        XCTAssertEqual(Failure.failed("RuntimeError: No internet connection: OpenAI can't be reached").errorDescription,
                       "No internet connection: OpenAI can't be reached")
        XCTAssertEqual(Failure.failed("KeyError: 'x'").errorDescription, "KeyError: 'x'")
        XCTAssertEqual(Failure.failed("Skipped: No internet connection: a sentence was left out").skipped,
                       "No internet connection: a sentence was left out")
    }

    func testEveryRealPackageHasPatches() {
        // A new package starts with none, until it is found to need one.
        let new = [EngineCatalog.higgsTTS.id]
        for package in EngineCatalog.all where !package.developer && !new.contains(package.id) {
            XCTAssertFalse(Patches.of(package).isEmpty, package.name)
        }
        XCTAssertTrue(Patches.all.allSatisfy { EngineCatalog.named($0.package) != nil })
    }

    func testSwitchesStartOnAndPersist() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "patch-tests"))
        defaults.removePersistentDomain(forName: "patch-tests")
        let switches = PatchSwitches(defaults: defaults)
        let patch = Patches.all[0]
        XCTAssertTrue(switches.isOn(patch))
        switches.set(patch, on: false)
        XCTAssertFalse(PatchSwitches(defaults: defaults).isOn(patch))
    }
}
