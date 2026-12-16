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
                                  engine: .python, setup: 2, license: "", source: nil, weights: [],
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

    func testHubCacheFollowsHuggingFace() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(EngineStore.hubCache([:]).path, home + "/.cache/huggingface/hub")
        XCTAssertEqual(EngineStore.hubCache(["HF_HOME": "/x/hf"]).path, "/x/hf/hub")
        XCTAssertEqual(EngineStore.hubCache(["HF_HOME": "/x/hf", "HF_HUB_CACHE": "~/models"]).path, home + "/models")
    }

    func testWeightsInTheSharedCache() throws {
        let hub = temp.appendingPathComponent("hub")
        let store = EngineStore(root: temp.appendingPathComponent("a"), hub: hub)
        let package = EngineCatalog.madlad
        let small = package.weights("3b")!, large = package.weights("10b")!
        XCTAssertEqual(package.standardWeights, large)
        XCTAssertEqual(store.folder(small).lastPathComponent, "models--google--madlad400-3b-mt")
        XCTAssertEqual(store.environment(package.weights.first, offline: true)["HF_HUB_CACHE"], hub.path)
        // The engine is installed whatever its weights.
        try fakeSetUp(package, in: store)
        XCTAssertEqual(store.installed(package), .yes)
        XCTAssertFalse(store.has(small))
        for weights in [small, large] {
            let snapshot = store.folder(weights).appendingPathComponent("snapshots/abc")
            try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: snapshot.appendingPathComponent("w").path, contents: Data(count: 10))
        }
        XCTAssertTrue(store.has(small) && store.has(large))
        // One set of weights alone: the engine and the others stay.
        try store.remove(package, engine: false, weights: [small])
        XCTAssertFalse(store.has(small))
        XCTAssertTrue(store.has(large))
        XCTAssertEqual(store.installed(package), .yes)
        // Removing the engine keeps the weights; asked, removes them too.
        try store.remove(package)
        XCTAssertEqual(store.installed(package), .no)
        XCTAssertTrue(store.has(large))
        try store.remove(package, weights: [large])
        XCTAssertFalse(store.has(large))
    }

    func testSetupStepsInstallTheEngineOnlyWhenAsked() {
        let package = EngineCatalog.madlad
        XCTAssertEqual(EngineSetup.steps(package), [.python, .packages])
        XCTAssertEqual(EngineSetup.steps(package, weights: package.weights[0]), [.python, .packages, .weights])
        XCTAssertEqual(EngineSetup.steps(package, environment: false, weights: package.weights[0]), [.weights])
    }
}

/// Weights that name their files, several to one repository (unsloth's GGUF
/// quantizations): each is found, measured and removed on its own.
final class NamedFilesTests: XCTestCase {
    func testEachQuantizationIsItsOwn() throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: hub) }
        let store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let package = EngineCatalog.qwen4
        let q4 = try XCTUnwrap(package.weights("ud-q4_k_xl")), q8 = try XCTUnwrap(package.weights("q8_0"))
        let repo = store.folder(q4), snapshot = repo.appendingPathComponent("snapshots/\(try XCTUnwrap(q4.revision))")
        // Q4 whole (both parts), Q8 only its first part.
        for (folder, name, bytes) in [("UD-Q4_K_XL", "Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf", 300),
                                       ("UD-Q4_K_XL", "Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf", 200),
                                       ("Q8_0", "Qwen4-35B-A3B-Q8_0-00001-of-00002.gguf", 500)] {
            let blob = repo.appendingPathComponent("blobs/\(name).blob")
            try FileManager.default.createDirectory(at: blob.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: blob)
            let link = snapshot.appendingPathComponent("\(folder)/\(name)")
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: blob)
        }
        XCTAssertTrue(store.has(q4))
        XCTAssertFalse(store.has(q8), "one part of two isn't the weights")
        XCTAssertEqual(store.files(q4).count, 2)
        XCTAssertGreaterThan(store.size(q4), 0)
        XCTAssertLessThan(store.size(q4), store.size(q4) + store.size(q8))
        try store.remove(package, engine: false, weights: [q4])
        XCTAssertFalse(store.has(q4))
        XCTAssertEqual(store.files(q8).count, 1, "removing Q4 left Q8 alone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: repo.path))
    }

    /// A fake repository: each blob's bytes, and the files linked to it.
    private func repository(_ store: EngineStore, _ weights: EnginePackage.Weights,
                            _ blobs: [(name: String, bytes: Int, files: [String])]) throws -> URL {
        let repo = store.folder(weights)
        let snapshot = repo.appendingPathComponent("snapshots/\(try XCTUnwrap(weights.revision))")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("blobs"), withIntermediateDirectories: true)
        for blob in blobs {
            try Data(count: blob.bytes).write(to: repo.appendingPathComponent("blobs/\(blob.name)"))
            for file in blob.files {
                let link = snapshot.appendingPathComponent(file)
                try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Relative, as Hugging Face makes them.
                try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "../../../blobs/\(blob.name)")
            }
        }
        return repo
    }

    func testRemovingKeepsAPartAnotherQuantizationShares() throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: hub) }
        let store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let package = EngineCatalog.qwen4
        let xl = try XCTUnwrap(package.weights("ud-q4_k_xl")), m = try XCTUnwrap(package.weights("ud-q4_k_m"))
        let repo = try repository(store, xl, [
            ("xl", 300, ["UD-Q4_K_XL/XL-00001-of-00002.gguf"]),
            ("m", 200, ["UD-Q4_K_M/M-00001-of-00002.gguf"]),
            ("shared", 100, ["UD-Q4_K_XL/XL-00002-of-00002.gguf", "UD-Q4_K_M/M-00002-of-00002.gguf"]),
        ])
        let blobs = { try FileManager.default.contentsOfDirectory(atPath: repo.appendingPathComponent("blobs").path).sorted() }
        try store.remove(package, engine: false, weights: [xl])
        XCTAssertTrue(store.has(m))
        XCTAssertEqual(try blobs(), ["m", "shared"])
        try store.remove(package, engine: false, weights: [m])
        XCTAssertEqual(try blobs(), [])
    }

    func testProgressCountsOnlyWhatIsBeingDownloaded() throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: hub) }
        let store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let q6 = try XCTUnwrap(EngineCatalog.qwen4.weights("ud-q6_k_xl"))
        // Another quantization is there, and a stopped download's leftover.
        let repo = try repository(store, q6, [
            ("q4", 900_000, ["UD-Q4_K_XL/XL-00001-of-00001.gguf"]),
            ("old.1.incomplete", 500_000, []),
        ])
        let leftovers = Set(store.unfinished(q6).keys)
        XCTAssertEqual(leftovers, ["old.1.incomplete"])
        XCTAssertEqual(store.arrived(q6, leftovers: leftovers), 0)
        let arriving = repo.appendingPathComponent("blobs/new.2.incomplete")
        try Data(count: 100_000).write(to: arriving)
        let have = store.arrived(q6, leftovers: leftovers)
        XCTAssertTrue((100_000..<200_000).contains(have), "\(have)")
        // Whole, and linked: still counted, once.
        try FileManager.default.removeItem(at: arriving)
        _ = try repository(store, q6, [("new", 100_000, ["UD-Q6_K_XL/Q6-00001-of-00002.gguf"])])
        XCTAssertEqual(store.arrived(q6, leftovers: leftovers), have)
    }

    private func link(_ path: URL, to target: String) throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: path.path, withDestinationPath: target)
    }

    func testKeptSaysWhatStays() throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: hub) }
        let store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let package = EngineCatalog.qwen4
        let xl = try XCTUnwrap(package.weights("ud-q4_k_xl")), m = try XCTUnwrap(package.weights("ud-q4_k_m"))
        _ = try repository(store, xl, [
            ("xl", 300_000, ["UD-Q4_K_XL/XL-00001-of-00002.gguf"]),
            ("m", 200_000, ["UD-Q4_K_M/M-00001-of-00002.gguf"]),
            ("shared", 100_000, ["UD-Q4_K_XL/XL-00002-of-00002.gguf", "UD-Q4_K_M/M-00002-of-00002.gguf"]),
        ])
        XCTAssertTrue((100_000..<200_000).contains(store.kept(xl)), "\(store.kept(xl))")
        XCTAssertEqual(store.kept(xl, removing: [xl, m]), 0, "both go, and what they share")
    }

    func testAFileAnotherRepositoryLinksToStays() throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: hub) }
        let store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let gguf = EngineCatalog.qwen4, mlx = EngineCatalog.translateGemma
        let q4 = try XCTUnwrap(gguf.weights("ud-q4_k_xl")), whole = try XCTUnwrap(mlx.weights.first)
        let repo = try repository(store, q4, [("a", 300, ["UD-Q4_K_XL/XL-00001-of-00001.gguf"])])
        let other = hub.appendingPathComponent("models--someone--else/snapshots/1")
        try link(other.appendingPathComponent("a.gguf"), to: "../../../\(repo.lastPathComponent)/blobs/a")
        try store.remove(gguf, engine: false, weights: [q4])
        XCTAssertFalse(store.has(q4))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.appendingPathComponent("a.gguf").path))
        // A repository deleted whole, that another links into: refused.
        let blob = store.folder(whole).appendingPathComponent("blobs/b")
        try FileManager.default.createDirectory(at: blob.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 10).write(to: blob)
        try link(store.folder(whole).appendingPathComponent("snapshots/1/b"), to: "../../blobs/b")
        try link(other.appendingPathComponent("b"), to: "../../../\(store.folder(whole).lastPathComponent)/blobs/b")
        XCTAssertThrowsError(try store.remove(mlx, engine: false, weights: [whole]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.appendingPathComponent("b").path))
        XCTAssertTrue(store.has(whole))
    }

    func testASharedStoreFileGoesWithItsLastUser() throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: hub) }
        let store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let mlx = EngineCatalog.translateGemma
        let one = try XCTUnwrap(mlx.weights.first), two = try XCTUnwrap(mlx.weights.dropFirst().first)
        let blobs = hub.appendingPathComponent("blobs")
        // "shared": both use it. "own": only the first. "unlisted": no list of its users.
        let payload = { (digit: String) in blobs.appendingPathComponent("\(digit)\(digit)/" + String(repeating: digit, count: 64)) }
        let shared = payload("a"), own = payload("b"), unlisted = payload("c")
        for file in [shared, own, unlisted] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: 100_000).write(to: file)
            if file != unlisted { try "".write(toFile: file.path + ".refs", atomically: true, encoding: .utf8) }
        }
        try "1\n".write(to: blobs.appendingPathComponent(".huggingface-shared-blobs"), atomically: true, encoding: .utf8)
        for (weights, files) in [(one, [shared, own, unlisted]), (two, [shared])] {
            for file in files {
                let name = file.lastPathComponent, repo = store.folder(weights)
                try link(repo.appendingPathComponent("blobs/e\(name)"), to: "../../blobs/\(name.prefix(2))/\(name)")
                try link(repo.appendingPathComponent("snapshots/1/\(name)"), to: "../../blobs/e\(name)")
            }
        }
        let exists = { (file: URL) in FileManager.default.fileExists(atPath: file.path) }
        XCTAssertTrue((200_000..<300_000).contains(store.kept(one)), "\(store.kept(one))")
        try store.remove(mlx, engine: false, weights: [one])
        XCTAssertFalse(store.has(one))
        XCTAssertTrue(exists(shared), "the other model uses it")
        XCTAssertEqual(try Data(contentsOf: store.folder(two).appendingPathComponent("snapshots/1/\(shared.lastPathComponent)")).count, 100_000)
        XCTAssertFalse(exists(own))
        XCTAssertTrue(exists(unlisted), "kept when Hugging Face's list is missing, as its own tools do")
        XCTAssertEqual(store.kept(two), 0)
        try store.remove(mlx, engine: false, weights: [two])
        XCTAssertFalse(exists(shared))
    }

    func testAnUnmarkedStoreIsLeftAlone() throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: hub) }
        let store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let mlx = EngineCatalog.translateGemma, whole = try XCTUnwrap(mlx.weights.first)
        let name = String(repeating: "a", count: 64), file = hub.appendingPathComponent("blobs/aa/\(name)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 100_000).write(to: file)
        try "".write(toFile: file.path + ".refs", atomically: true, encoding: .utf8)
        try link(store.folder(whole).appendingPathComponent("snapshots/1/w"), to: "../../../blobs/aa/\(name)")
        try store.remove(mlx, engine: false, weights: [whole])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testNothingGoesWhenTheCacheCannotBeRead() throws {
        let hub = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let gguf = EngineCatalog.qwen4, q4 = try XCTUnwrap(gguf.weights("ud-q4_k_xl"))
        _ = try repository(store, q4, [("a", 300, ["UD-Q4_K_XL/XL-00001-of-00001.gguf"])])
        let locked = hub.appendingPathComponent("models--someone--else/snapshots")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: hub)
        }
        XCTAssertThrowsError(try store.remove(gguf, engine: false, weights: [q4]))
        XCTAssertTrue(store.has(q4))
    }
}

final class ModelsFolderTests: XCTestCase {
    private func temporary() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testAFolderPickedIsUsedAsACache() throws {
        let folder = try temporary()
        let make = { (path: String) in
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        XCTAssertEqual(EngineStore.cache(in: folder).path, folder.path, "empty: becomes one")
        try make("photos")
        XCTAssertEqual(EngineStore.cache(in: folder).lastPathComponent, "hub", "others' files: one of its own")
        try make("hub/models--a--b")
        XCTAssertEqual(EngineStore.cache(in: folder).path, folder.path + "/hub", "Hugging Face's home")
        XCTAssertEqual(EngineStore.cache(in: folder.appendingPathComponent("hub")).path, folder.path + "/hub", "the cache itself")
        XCTAssertEqual(EngineStore.cache(in: URL(fileURLWithPath: "/", isDirectory: true)).path, "/hub", "a whole disk")
    }

    func testADiskNotConnectedIsAway() {
        XCTAssertEqual(EngineStore.missingDisk(URL(fileURLWithPath: "/Volumes/No Such Disk/hub")), "No Such Disk")
        XCTAssertNil(EngineStore.missingDisk(URL(fileURLWithPath: "/tmp/not made yet/hub")))
    }

    func testAModelsOwnFolderPickedIsItsCache() {
        let cache = { EngineStore.cache(in: URL(fileURLWithPath: $0)).path }
        XCTAssertEqual(cache("/a/hub/models--x--y"), "/a/hub")
        XCTAssertEqual(cache("/a/hub/models--x--y/snapshots/1"), "/a/hub")
    }

    /// One model in a cache of its own, another of the same repository in the
    /// one for all: each is found, loaded and deleted in its own.
    func testAModelWithAFolderOfItsOwn() throws {
        let hub = try temporary(), own = try temporary()
        let q4 = try XCTUnwrap(EngineCatalog.qwen4.weights("ud-q4_k_xl"))
        let other = try XCTUnwrap(EngineCatalog.qwen4.weights.first { $0 != q4 && $0.repository == q4.repository })
        let plain = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let store = EngineStore(root: plain.root, hub: hub, hubs: [q4.locator: own])
        func add(_ weights: EnginePackage.Weights, to cache: URL) throws -> URL {
            let folder = EngineStore(root: plain.root, hub: cache).folder(weights)
            let name = try XCTUnwrap(weights.files.first).replacingOccurrences(of: "*", with: "x")
            let file = folder.appendingPathComponent("snapshots/\(weights.revision ?? "main")/\(name)")
            let blob = folder.appendingPathComponent("blobs/\(weights.id)")
            for item in [file, blob] {
                try FileManager.default.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            try Data(count: 2_000_000).write(to: blob)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: blob)
            return blob
        }
        let shared = try add(q4, to: hub), otherBlob = try add(other, to: hub)
        XCTAssertTrue(plain.has(q4))
        XCTAssertFalse(store.has(q4), "only its own folder counts")
        let mine = try add(q4, to: own)
        XCTAssertTrue(store.has(q4))
        XCTAssertTrue(store.has(other))
        XCTAssertEqual(store.environment(q4, offline: true)["HF_HUB_CACHE"], own.path)
        XCTAssertEqual(store.environment(other, offline: true)["HF_HUB_CACHE"], hub.path)
        XCTAssertEqual(store.environment(nil, offline: true)["HF_HUB_CACHE"], hub.path)
        XCTAssertEqual(store.kept(q4, removing: [other]), 0)
        try store.remove(EngineCatalog.qwen4, engine: false, weights: [q4])
        XCTAssertFalse(FileManager.default.fileExists(atPath: mine.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.path), "the copy in the other cache stays")
        _ = try add(q4, to: own)
        try store.remove(EngineCatalog.qwen4, engine: false, weights: [q4, other])
        XCTAssertFalse(store.has(q4))
        XCTAssertFalse(FileManager.default.fileExists(atPath: otherBlob.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.path))
    }

    func testAttributeFilesAreNotModels() throws {
        let hub = try temporary(), store = EngineStore(root: hub.appendingPathComponent("app"), hub: hub)
        let q4 = try XCTUnwrap(EngineCatalog.qwen4.weights("ud-q4_k_xl"))
        let folder = store.folder(q4).appendingPathComponent("snapshots/\(try XCTUnwrap(q4.revision))/UD-Q4_K_XL")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["X-00001-of-00002.gguf", "X-00002-of-00002.gguf"] {
            for name in [name, "._" + name] { try Data(count: 10).write(to: folder.appendingPathComponent(name)) }
        }
        XCTAssertEqual(store.files(q4).count, 2)
        XCTAssertTrue(store.has(q4))
        let whole = try XCTUnwrap(EngineCatalog.madlad.weights.first)
        let snapshots = store.folder(whole).appendingPathComponent("snapshots")
        try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
        try Data().write(to: snapshots.appendingPathComponent(".DS_Store"))
        XCTAssertFalse(store.has(whole))
    }
}
