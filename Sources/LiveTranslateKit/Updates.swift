import CryptoKit
import Foundation

// In-app updates, as Word Projector does them: the releases are read from
// GitHub, one is downloaded next to the running app and put in its place.
// The running copy keeps going; the new one is what opens next (see
// `Updater.restart`).
//
// Releases are tagged with the day they were made, YYYY-MM-DD, and ".n" for
// the n-th one that day ("2026-12-10", "2026-12-10.2"). Each holds
// LiveTranslate-arm64.zip, with "Live Translate.app" inside, and from
// 2026-12-11 on checksums.txt (its SHA-256).

/// A release's version, from its tag ("2026-12-10.2") or the app's
/// CFBundleShortVersionString ("2026.12.10.2").
public struct ReleaseVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let year: Int, month: Int, day: Int, number: Int

    public init?(_ text: String) {
        let pattern = #"^(\d{4})[-.](\d{2})[-.](\d{2})(?:\.(\d+))?"#
        guard let match = try? NSRegularExpression(pattern: pattern)
            .firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func part(_ i: Int) -> Int? {
            Range(match.range(at: i), in: text).flatMap { Int(text[$0]) }
        }
        guard let year = part(1), let month = part(2), let day = part(3) else { return nil }
        self.year = year
        self.month = month
        self.day = day
        number = part(4) ?? 1
    }

    /// The release tag: "2026-12-10", "2026-12-10.2".
    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day) + (number > 1 ? ".\(number)" : "")
    }

    public static func < (a: Self, b: Self) -> Bool {
        (a.year, a.month, a.day, a.number) < (b.year, b.month, b.day, b.number)
    }
}

/// One release on GitHub.
public struct AppRelease: Identifiable, Hashable, Sendable {
    public let tag: String
    public let name: String
    /// "2026-12-10".
    public let published: String
    public let notes: String
    public let prerelease: Bool
    public let page: URL?
    /// Its build for this Mac, and the file with its checksum.
    public let download: URL?
    public let downloadSize: Int64
    public let checksums: URL?
    /// The commit its tag names, when GitHub said.
    public var commit: String?

    public var id: String { tag }
    public var version: ReleaseVersion? { ReleaseVersion(tag) }
    /// It has a build for this Mac.
    public var installable: Bool { download != nil }
}

public enum UpdateError: LocalizedError {
    case github(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .github(let text), .failed(let text): text
        }
    }
}

/// Finds and installs releases of the running app.
public struct Updater: Sendable {
    public static let repository = "frifox/live-translate"
    /// The build of a release for this Mac.
    public static let asset = "LiveTranslate-arm64.zip"

    /// The running app's version ("2026-12-10.2"), and the commit it was
    /// built from (nil when not known).
    public let current: String
    public let commit: String?
    /// The running app bundle.
    public let bundle: URL
    let api: URL
    let web: URL

    public init(current: String, commit: String?, bundle: URL,
                api: URL = URL(string: "https://api.github.com/repos/\(Updater.repository)")!,
                web: URL = URL(string: "https://github.com/\(Updater.repository)")!) {
        self.current = current
        self.commit = commit
        self.bundle = bundle
        self.api = api
        self.web = web
    }

    /// For the running app: its version and commit from its Info.plist, where
    /// the release build puts them (CFBundleShortVersionString, LTCommit).
    public static func running(_ main: Bundle = .main) -> Updater {
        let short = main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let commit = (main.object(forInfoDictionaryKey: "LTCommit") as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Updater(current: ReleaseVersion(short)?.description ?? short, commit: commit,
                       bundle: main.bundleURL.resolvingSymlinksInPath())
    }

    public var version: ReleaseVersion? { ReleaseVersion(current) }

    /// Why this copy can't replace itself, or nil when it can.
    public var unsupported: String? {
        if version == nil { return "This is a development build, without a release's version." }
        if bundle.pathExtension != "app" { return "The app's place is not known." }
        if bundle.path.contains("/AppTranslocation/") {
            return "macOS runs this copy from a read-only place: move Live Translate to Applications first."
        }
        if !FileManager.default.isWritableFile(atPath: bundle.deletingLastPathComponent().path) {
            return "\(bundle.deletingLastPathComponent().path) can't be written to."
        }
        return nil
    }

    /// Whether `release` is newer than the running app.
    public func isNewer(_ release: AppRelease) -> Bool {
        guard let mine = version, let theirs = release.version else { return false }
        return theirs > mine
    }

    /// Whether the running app is `release`'s very build: a tag can be moved
    /// to another commit, and that build can be installed over this one. A
    /// build without a release's version is one when it's made from the
    /// release's commit.
    public func isInstalled(_ release: AppRelease) -> Bool {
        if version == nil, let mine = commit, let theirs = release.commit { return mine == theirs }
        guard ReleaseVersion(release.tag) == version, version != nil else { return false }
        guard let mine = commit, let theirs = release.commit else { return true }
        return mine == theirs
    }

    /// The newest release that is not a pre-release and has a build for this Mac.
    public static func latest(_ releases: [AppRelease]) -> AppRelease? {
        releases.first { !$0.prerelease && $0.installable }
    }

    // MARK: The list

    /// The releases, newest first. Without a login GitHub answers 60
    /// questions an hour from each address; past that the releases feed on
    /// its web pages is read instead.
    public func releases() async throws -> [AppRelease] {
        let (data, response) = try await get(api.appendingPathComponent("releases"), query: "per_page=50")
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 403 || status == 429 {
            if let list = try? await releasesFromFeed() { return list }
            throw UpdateError.github("GitHub's limit on questions was reached\(Self.resetNote(response)); try again later")
        }
        guard status == 200 else { throw UpdateError.github("GitHub answered \(status)") }
        var list = try Self.releases(fromAPI: data)
        let commits = await tagCommits()
        for i in list.indices { list[i].commit = commits[list[i].tag] }
        return list
    }

    /// The releases in an answer of GitHub's API, newest first; drafts left out.
    public static func releases(fromAPI data: Data) throws -> [AppRelease] {
        struct Release: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
                let size: Int64
            }
            let tag_name: String
            let name: String?
            let body: String?
            let draft: Bool
            let prerelease: Bool
            let published_at: String?
            let html_url: URL?
            let assets: [Asset]
        }
        let decoded: [Release]
        do { decoded = try JSONDecoder().decode([Release].self, from: data) } catch {
            throw UpdateError.github("Unreadable answer from GitHub")
        }
        return decoded.filter { !$0.draft && !$0.tag_name.isEmpty }.map { release in
            let build = release.assets.first { $0.name == asset }
            let sums = release.assets.first { $0.name == "checksums.txt" || $0.name == "SHA256SUMS" }
            return AppRelease(tag: release.tag_name, name: release.name ?? "",
                              published: String((release.published_at ?? "").prefix(10)),
                              notes: release.body ?? "", prerelease: release.prerelease, page: release.html_url,
                              download: build?.browser_download_url, downloadSize: build?.size ?? 0,
                              checksums: sums?.browser_download_url, commit: nil)
        }
    }

    /// The releases in the repository's Atom feed. It lists no files: a
    /// release's are named by rule (one without them fails to download).
    public func releasesFromFeed() async throws -> [AppRelease] {
        let (data, response) = try await get(web.appendingPathComponent("releases.atom"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.github("No releases feed") }
        let list = Self.releases(fromFeed: data, web: web)
        if list.isEmpty { throw UpdateError.github("The feed lists no releases") }
        return list
    }

    public static func releases(fromFeed data: Data, web: URL) -> [AppRelease] {
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return reader.entries.compactMap { entry in
            guard let link = URL(string: entry.link) else { return nil }
            let tag = link.lastPathComponent
            guard !tag.isEmpty, tag != "/" else { return nil }
            let base = web.appendingPathComponent("releases/download/\(tag)")
            let notes = entry.content
                .replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return AppRelease(tag: tag, name: entry.title.trimmingCharacters(in: .whitespacesAndNewlines),
                              published: String(entry.updated.prefix(10)), notes: notes, prerelease: false,
                              page: link, download: base.appendingPathComponent(asset), downloadSize: 0,
                              checksums: base.appendingPathComponent("checksums.txt"), commit: nil)
        }
    }

    private final class FeedReader: NSObject, XMLParserDelegate {
        struct Entry { var title = "", updated = "", link = "", content = "" }
        var entries: [Entry] = []
        private var entry: Entry?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "entry" { entry = Entry() }
            if name == "link", entry != nil, let href = attributes["href"] { entry?.link = href }
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "title": entry?.title = text
            case "updated": entry?.updated = text
            case "content": entry?.content = text
            case "entry":
                if let entry { entries.append(entry) }
                entry = nil
            default: break
            }
        }
    }

    /// The commit of each tag, from one question (one for each tag would use
    /// up the hourly limit). Empty when GitHub won't say.
    private func tagCommits() async -> [String: String] {
        struct Tag: Decodable {
            struct Commit: Decodable { let sha: String }
            let name: String
            let commit: Commit
        }
        guard let (data, response) = try? await get(api.appendingPathComponent("tags"), query: "per_page=100"),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let tags = try? JSONDecoder().decode([Tag].self, from: data) else { return [:] }
        return Dictionary(tags.map { ($0.name, $0.commit.sha) }, uniquingKeysWith: { first, _ in first })
    }

    private func get(_ url: URL, query: String? = nil) async throws -> (Data, URLResponse) {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.query = query
        var request = URLRequest(url: components.url!, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LiveTranslate/\(current)", forHTTPHeaderField: "User-Agent")
        return try await URLSession.shared.data(for: request)
    }

    /// " (in about 12 minutes)", when GitHub said when it answers again.
    private static func resetNote(_ response: URLResponse) -> String {
        guard let reset = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-RateLimit-Reset"),
              let seconds = TimeInterval(reset) else { return "" }
        let minutes = Int(Date(timeIntervalSince1970: seconds).timeIntervalSinceNow / 60) + 1
        return minutes > 0 ? " (in about \(minutes) minutes)" : ""
    }

    // MARK: Installing

    private static let staging = ".livetranslate-update-"

    /// Downloads `release` and puts it where the running app is. The running
    /// app keeps going; the new one is what opens next. `progress` gets short
    /// texts: "Downloading 42%", "Unpacking", "Checking", "Installing".
    public func install(_ release: AppRelease, progress: @escaping @Sendable (String) -> Void) async throws {
        if let unsupported { throw UpdateError.failed(unsupported) }
        guard let download = release.download else {
            throw UpdateError.failed("Release \(release.tag) has no download for this Mac")
        }
        let files = FileManager.default
        let parent = bundle.deletingLastPathComponent()
        // Beside the app, on the same disk: putting it in place is a rename.
        let folder = parent.appendingPathComponent(Self.staging + UUID().uuidString.prefix(8))
        do { try files.createDirectory(at: folder, withIntermediateDirectories: false) } catch {
            throw UpdateError.failed("Can't write to \(parent.path): \(error.localizedDescription)")
        }
        defer { try? files.removeItem(at: folder) }

        progress("Downloading")
        let expected = try await checksum(of: release)
        let archive = folder.appendingPathComponent(Self.asset)
        try await fetch(download, to: archive, progress: progress)
        try Task.checkCancellation()
        if let expected {
            let got = try Self.sha256(of: archive)
            guard got == expected else {
                throw UpdateError.failed("The download is damaged (checksum \(got.prefix(12)), expected \(expected.prefix(12)))")
            }
        }

        progress("Unpacking")
        let unpacked = folder.appendingPathComponent("new")
        try Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path], failure: "The download can't be unpacked")
        try? files.removeItem(at: archive)
        guard let fresh = try files.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError.failed("The download holds no app")
        }

        progress("Checking")
        try verify(fresh)

        progress("Installing")
        try Self.replace(bundle, with: fresh)
    }

    /// The new app is this app, signed by the same team, untouched since.
    private func verify(_ fresh: URL) throws {
        try Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", fresh.path],
                     failure: "The downloaded app's signature doesn't hold")
        let mine = Self.signature(of: bundle), theirs = Self.signature(of: fresh)
        if let id = Bundle(url: bundle)?.bundleIdentifier, Bundle(url: fresh)?.bundleIdentifier != id {
            throw UpdateError.failed("The download is another app")
        }
        if let team = mine.team, theirs.team != team {
            throw UpdateError.failed("The downloaded app is signed by someone else (\(theirs.team ?? "no team"))")
        }
    }

    private static func signature(of app: URL) -> (team: String?, identifier: String?) {
        let output = (try? run("/usr/bin/codesign", ["-dv", app.path], failure: "")) ?? ""
        func value(_ key: String) -> String? {
            output.split(separator: "\n").first { $0.hasPrefix(key + "=") }
                .map { String($0.dropFirst(key.count + 1)) }
                .flatMap { $0 == "not set" ? nil : $0 }
        }
        return (value("TeamIdentifier"), value("Identifier"))
    }

    /// Puts `fresh` where `bundle` is; the old one back if that fails.
    static func replace(_ bundle: URL, with fresh: URL) throws {
        let files = FileManager.default
        let old = bundle.appendingPathExtension("old")
        try? files.removeItem(at: old)
        do { try files.moveItem(at: bundle, to: old) } catch {
            throw UpdateError.failed("Can't replace \(bundle.path): \(error.localizedDescription)")
        }
        do { try files.moveItem(at: fresh, to: bundle) } catch {
            try? files.moveItem(at: old, to: bundle)
            throw UpdateError.failed("Can't install into \(bundle.path): \(error.localizedDescription)")
        }
        try? files.removeItem(at: old)
    }

    /// Removes what an earlier update left behind: the old app, unfinished
    /// downloads. Called when the app opens.
    public func cleanUp() {
        let files = FileManager.default
        try? files.removeItem(at: bundle.appendingPathExtension("old"))
        let parent = bundle.deletingLastPathComponent()
        for item in (try? files.contentsOfDirectory(atPath: parent.path)) ?? [] where item.hasPrefix(Self.staging) {
            try? files.removeItem(at: parent.appendingPathComponent(item))
        }
    }

    /// Opens the app again once this copy has quit; `quit` makes it quit.
    @MainActor public func restart(quit: () -> Void) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; sleep 0.5; exec open -n "$0""#,
                             bundle.path, String(ProcessInfo.processInfo.processIdentifier)]
        try process.run()
        quit()
    }

    // MARK: Downloading

    /// The SHA-256 listed for the build in the release's checksum file; nil
    /// when the release has none (those before it was added).
    private func checksum(of release: AppRelease) async throws -> String? {
        guard let url = release.checksums,
              let (data, response) = try? await get(url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.count >= 2, fields.last.map({ $0.hasPrefix("*") ? $0.dropFirst() : $0 }) == Substring(Self.asset) {
                return fields[0].lowercased()
            }
        }
        throw UpdateError.failed("\(Self.asset) is not in the release's checksum file")
    }

    private func fetch(_ url: URL, to file: URL, progress: @escaping @Sendable (String) -> Void) async throws {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue("LiveTranslate/\(current)", forHTTPHeaderField: "User-Agent")
        let watch = DownloadWatch(progress)
        let session = URLSession(configuration: .default, delegate: watch, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (downloaded, response) = try await session.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: downloaded)
            throw UpdateError.failed("The download failed: \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        try FileManager.default.moveItem(at: downloaded, to: file)
    }

    /// Says how far a download is, a few times a second.
    private final class DownloadWatch: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let progress: @Sendable (String) -> Void
        private var last = Date.distantPast

        init(_ progress: @escaping @Sendable (String) -> Void) { self.progress = progress }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten written: Int64, totalBytesExpectedToWrite total: Int64) {
            guard Date().timeIntervalSince(last) > 0.3 else { return }
            last = Date()
            progress(total > 0 ? "Downloading \(written * 100 / total)%" : "Downloading \(written >> 20) MB")
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Runs a tool; its output, or `failure` with what it said when it fails.
    @discardableResult
    static func run(_ tool: String, _ arguments: [String], failure: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if process.terminationStatus != 0, !failure.isEmpty {
            let said = output.split(separator: "\n").last.map { ": \($0)" } ?? ""
            throw UpdateError.failed(failure + said)
        }
        return output
    }
}
