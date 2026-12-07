import XCTest
@testable import LiveTranslateKit

final class EngineStoreTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temp) }

    /// A package set up as far as the store can tell: a python and a record.
    private func fakeSetUp(_ package: EnginePackage, in store: EngineStore) throws {
        let python = store.python(package)
        try FileManager.default.createDirectory(at: python.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: python.path, contents: Data("#!/bin/sh\n".utf8),
                                       attributes: [.posixPermissions: 0o755])
        try store.markInstalled(package)
    }

    func testNotSetUpThenSetUp() throws {
        let store = EngineStore(root: temp.appendingPathComponent("a"))
        let package = EngineCatalog.testWords
        XCTAssertEqual(store.installed(package), .no)
        try fakeSetUp(package, in: store)
        XCTAssertEqual(store.installed(package), .yes)
        try store.remove(package)
        XCTAssertEqual(store.installed(package), .no)
    }

    func testANewerSetupMakesItStale() throws {
        let store = EngineStore(root: temp.appendingPathComponent("a"))
        try fakeSetUp(EngineCatalog.testWords, in: store)
        let newer = EnginePackage(id: EngineCatalog.testWords.id, model: .recognition, name: "Test words", detail: "",
                                  engine: .python, setup: 2, license: "", source: nil, weightsBytes: 0,
                                  runtime: EngineCatalog.testWords.runtime, developer: true)
        XCTAssertEqual(store.installed(newer), .stale)
    }

    func testMovingKeepsFilesAndMakesThemStale() throws {
        let store = EngineStore(root: temp.appendingPathComponent("a"))
        let package = EngineCatalog.testWords
        try fakeSetUp(package, in: store)
        let moved = EngineStore(root: temp.appendingPathComponent("b/LiveTranslate"))
        try store.move(to: moved.root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.path))
        XCTAssertEqual(moved.installed(package), .stale)
    }

    func testMovingRefusesAFullOrInnerFolder() throws {
        let store = EngineStore(root: temp.appendingPathComponent("a"))
        try fakeSetUp(EngineCatalog.testWords, in: store)
        let full = temp.appendingPathComponent("full")
        try FileManager.default.createDirectory(at: full, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: full.appendingPathComponent("x").path, contents: Data())
        XCTAssertThrowsError(try store.move(to: full))
        XCTAssertThrowsError(try store.move(to: store.root.appendingPathComponent("inner")))
    }

    func testRealPackagesInstallWithoutGit() {
        for package in EngineCatalog.all {
            for line in package.runtime?.requirements ?? [] {
                XCTAssertFalse(line.contains("git+"), "\(package.name) needs git, which a clean Mac lacks")
            }
        }
    }
}
