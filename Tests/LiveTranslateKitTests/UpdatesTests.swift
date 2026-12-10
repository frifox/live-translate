import Foundation
@testable import LiveTranslateKit
import Testing

struct UpdatesTests {
    @Test func versionsFromTagsAndTheApp() {
        #expect(ReleaseVersion("2026-12-10")?.description == "2026-12-10")
        #expect(ReleaseVersion("2026.12.10.2")?.description == "2026-12-10.2")
        #expect(ReleaseVersion("2026-12-10.1") == ReleaseVersion("2026-12-10"))
        #expect(ReleaseVersion("2026-12-10")! < ReleaseVersion("2026-12-10.2")!)
        #expect(ReleaseVersion("2026-12-10.9")! < ReleaseVersion("2026-12-11")!)
        #expect(ReleaseVersion("0.1.0") == nil)
    }

    @Test func releasesFromTheAPI() throws {
        let json = """
        [{"tag_name":"2026-12-10.2","name":"LiveTranslate 2026-12-10.2","body":"Notes","draft":false,"prerelease":false,
          "published_at":"2026-12-10T18:00:00Z","html_url":"https://github.com/frifox/live-translate/releases/tag/2026-12-10.2",
          "assets":[{"name":"LiveTranslate-arm64.zip","browser_download_url":"https://example.com/a.zip","size":42},
                    {"name":"checksums.txt","browser_download_url":"https://example.com/sums","size":1}]},
         {"tag_name":"2026-12-10","name":null,"body":null,"draft":false,"prerelease":true,"published_at":null,
          "html_url":null,"assets":[]},
         {"tag_name":"2026-12-11","name":"","body":"","draft":true,"prerelease":false,"published_at":null,
          "html_url":null,"assets":[]}]
        """
        let list = try Updater.releases(fromAPI: Data(json.utf8))
        #expect(list.map(\.tag) == ["2026-12-10.2", "2026-12-10"])
        #expect(list[0].installable && list[0].downloadSize == 42 && list[0].checksums != nil)
        #expect(list[0].published == "2026-12-10")
        #expect(!list[1].installable)
        #expect(Updater.latest(list)?.tag == "2026-12-10.2")
    }

    @Test func releasesFromTheFeed() {
        let feed = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Release notes</title>
          <entry><updated>2026-12-10T18:00:00Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/frifox/live-translate/releases/tag/2026-12-10.2"/>
            <title>LiveTranslate 2026-12-10.2</title>
            <content type="html">&lt;p&gt;Signed &amp;amp; notarized.&lt;/p&gt;</content></entry>
        </feed>
        """
        let web = URL(string: "https://github.com/frifox/live-translate")!
        let list = Updater.releases(fromFeed: Data(feed.utf8), web: web)
        #expect(list.map(\.tag) == ["2026-12-10.2"])
        #expect(list[0].notes == "Signed & notarized.")
        #expect(list[0].download?.absoluteString
            == "https://github.com/frifox/live-translate/releases/download/2026-12-10.2/LiveTranslate-arm64.zip")
    }

    @Test func newerAndInstalled() {
        let bundle = URL(fileURLWithPath: "/Applications/Live Translate.app")
        let updater = Updater(current: "2026-12-10", commit: "abc", bundle: bundle)
        func release(_ tag: String, _ commit: String? = nil) -> AppRelease {
            AppRelease(tag: tag, name: "", published: "", notes: "", prerelease: false, page: nil,
                       download: nil, downloadSize: 0, checksums: nil, commit: commit)
        }
        #expect(updater.isNewer(release("2026-12-10.2")))
        #expect(!updater.isNewer(release("2026-12-09")))
        #expect(updater.isInstalled(release("2026-12-10", "abc")))
        #expect(!updater.isInstalled(release("2026-12-10", "def")))  // the tag was moved
        #expect(updater.isInstalled(release("2026-12-10")))
        #expect(Updater(current: "0.1.0", commit: nil, bundle: bundle).unsupported != nil)
        let development = Updater(current: "0.1.0", commit: "abc", bundle: bundle)
        #expect(development.isInstalled(release("2026-12-10", "abc")))
        #expect(!development.isInstalled(release("2026-12-10", "def")))
        #expect(!development.isInstalled(release("2026-12-10")))
    }

    @Test func replacesTheBundle() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = folder.appendingPathComponent("A.app"), fresh = folder.appendingPathComponent("new/A.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: app.appendingPathComponent("v"))
        try Data("new".utf8).write(to: fresh.appendingPathComponent("v"))
        defer { try? FileManager.default.removeItem(at: folder) }
        try Updater.replace(app, with: fresh)
        #expect(try String(contentsOf: app.appendingPathComponent("v"), encoding: .utf8) == "new")
        #expect(!FileManager.default.fileExists(atPath: app.appendingPathExtension("old").path))
    }
}
