import AppKit
import LiveTranslateKit
import SwiftUI

extension SettingKey {
    static let checkUpdatesAtLaunch = "updates.checkAtLaunch"
    static let installUpdatesAutomatically = "updates.installAutomatically"
}

/// What the app knows about its releases: the list from GitHub, an install
/// under way, one installed that opens next.
@MainActor @Observable
final class UpdateCenter {
    let updater = Updater.running()
    private(set) var releases: [AppRelease] = []
    private(set) var checkedAt: Date?
    private(set) var checking = false
    private(set) var problem: String?
    /// The tag being installed, and how far it is.
    private(set) var installing: String?
    private(set) var progress = ""
    /// The tag installed, opening the next time the app starts.
    private(set) var pending: String?

    var latest: AppRelease? { Updater.latest(releases) }
    /// The latest release is newer than this app, and not installed yet.
    var newer: Bool { latest.map(updater.isNewer) ?? false && pending == nil }

    /// Cleans up after an earlier update; a few seconds on, looks for a
    /// newer release, and installs it when that's turned on.
    func atLaunch() {
        updater.cleanUp()
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: SettingKey.checkUpdatesAtLaunch) as? Bool ?? true else { return }
        Task {
            try? await Task.sleep(for: .seconds(8))
            await check()
            guard defaults.bool(forKey: SettingKey.installUpdatesAutomatically), newer,
                  updater.unsupported == nil, let latest else { return }
            try? await install(latest)
        }
    }

    func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            releases = try await updater.releases()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        checkedAt = Date()
    }

    func install(_ release: AppRelease) async throws {
        guard installing == nil else { return }
        installing = release.tag
        progress = ""
        defer { installing = nil }
        try await updater.install(release) { said in
            Task { @MainActor in self.progress = said }
        }
        pending = release.tag
    }

    func restart() {
        do { try updater.restart { NSApp.terminate(nil) } } catch {
            problem = "Couldn't restart: \(error.localizedDescription)"
        }
    }
}

/// Settings › Updates: how updating happens, the version in use, and every
/// release to pick from and install.
struct UpdatesView: View {
    @Environment(UpdateCenter.self) private var center
    @AppStorage(SettingKey.checkUpdatesAtLaunch) private var checkAtLaunch = true
    @AppStorage(SettingKey.installUpdatesAutomatically) private var installAutomatically = false
    @State private var picked: String?
    @State private var asking: AppRelease?
    @State private var failure: String?

    var body: some View {
        CardPage {
            SettingsSection(symbol: "gearshape.2", title: "Updating") {
                SettingRow(name: "Check for updates when the app opens") {
                    Toggle("", isOn: $checkAtLaunch).labelsHidden().toggleStyle(.switch).handCursor()
                }
                RowDivider()
                SettingRow(name: "Install updates automatically",
                           detail: "The newest release is installed by itself and opens the next time the app starts") {
                    Toggle("", isOn: $installAutomatically).labelsHidden().toggleStyle(.switch).handCursor()
                        .disabled(!checkAtLaunch)
                }
            }
            releasesSection
        }
        .task {
            if center.checkedAt == nil { await center.check() }
        }
        .onChange(of: center.releases) {
            if picked == nil || !center.releases.contains(where: { $0.tag == picked }) {
                picked = center.latest?.tag ?? center.releases.first?.tag
            }
        }
        .onAppear { picked = picked ?? center.latest?.tag ?? center.releases.first?.tag }
        .alert(asking.map { isOlder($0) ? "Install an older version?" : "Install \($0.tag)?" } ?? "",
               isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } },
               presenting: asking) { release in
            Button("Install and Restart") { install(release, restart: true) }
            Button("Install for Next Launch") { install(release, restart: false) }
            Button("Cancel", role: .cancel) {}
        } message: { release in
            Text(isOlder(release)
                 ? "\(release.tag) is older than the version in use, \(center.updater.current)."
                 : "Live Translate \(release.tag) replaces the version in use, \(center.updater.current).")
        }
        .alert("The update didn't work", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var releasesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "shippingbox", title: "Releases")
            VStack(spacing: 0) {
                SettingRow(name: "Releases on GitHub", trailingDetail: checkedText) {
                    Button(center.checking ? "Checking…" : "Check Now") { Task { await center.check() } }
                        .glassButton()
                        .disabled(center.checking || center.installing != nil)
                }
                RowDivider()
                releaseList
                if let release = center.releases.first(where: { $0.tag == picked }) {
                    RowDivider()
                    details(release)
                }
            }
            .glassCard()
            if let pending = center.pending {
                HStack(spacing: 10) {
                    SectionFooter("\(pending) is installed and opens the next time Live Translate starts")
                    Button("Restart Now") { center.restart() }.glassButton(prominent: true)
                }
                .padding(.trailing, 10)
            }
            if let unsupported = center.updater.unsupported {
                SectionFooter("Updating from here isn't possible: \(unsupported)")
            }
            if let problem = center.problem { ErrorLabel(problem).padding(.horizontal, 10) }
        }
    }

    private var checkedText: String {
        guard let at = center.checkedAt else { return "Not checked yet" }
        return "Checked " + at.formatted(date: .omitted, time: .shortened)
    }

    private var releaseList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(center.releases) { release in
                    ReleaseRow(release: release, picked: release.tag == picked,
                               installed: center.updater.isInstalled(release),
                               latest: release.tag == center.latest?.tag)
                        .onTapGesture { picked = release.tag }
                }
                if center.releases.isEmpty {
                    Text(center.problem == nil ? (center.checking ? "Looking…" : "No releases found")
                                               : "The releases couldn't be fetched")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
            }
            .padding(8)
        }
        .frame(height: 180)
    }

    private func details(_ release: AppRelease) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !release.notes.isEmpty {
                Text(Self.formatted(release.notes))
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                if let page = release.page {
                    Link("Release page", destination: page).handCursor()
                }
                Spacer()
                if center.installing != nil {
                    ProgressView().controlSize(.small)
                    Text(center.progress.isEmpty ? "Installing…" : center.progress)
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                if !center.updater.isInstalled(release) {
                    Button("Install Now") { asking = release }
                        .glassButton(prominent: true)
                        .disabled(!release.installable || center.updater.unsupported != nil
                                  || center.installing != nil || center.pending == release.tag)
                        .help(center.updater.unsupported
                              ?? (release.installable ? "Download \(release.tag) and put it in place of this app"
                                                      : "This release has no download for this Mac"))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// A release's notes, written in GitHub's Markdown, with its basic
    /// formatting: bold, italics, code and links in a line; a heading as a
    /// bold line; a list item after a bullet.
    static func formatted(_ notes: String) -> AttributedString {
        var result = AttributedString()
        let lines = notes.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            var text = line
            var heading = false
            if let match = text.range(of: #"^\s{0,3}#{1,6}\s+"#, options: .regularExpression) {
                text.removeSubrange(match)
                heading = true
            } else if let match = text.range(of: #"^(\s*)[-*+]\s+"#, options: .regularExpression) {
                let indent = text[match].prefix { $0 == " " }
                text.replaceSubrange(match, with: indent + "• ")
            }
            var piece = (try? AttributedString(
                markdown: text,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
            if heading { piece.font = .callout.bold() }
            result += piece
            if index < lines.count - 1 { result += AttributedString("\n") }
        }
        return result
    }

    private func isOlder(_ release: AppRelease) -> Bool {
        guard let mine = center.updater.version, let theirs = release.version else { return false }
        return theirs < mine
    }

    private func install(_ release: AppRelease, restart: Bool) {
        Task {
            do {
                try await center.install(release)
                if restart { center.restart() }
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct ReleaseRow: View {
    let release: AppRelease
    let picked: Bool
    let installed: Bool
    let latest: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(release.tag).monospacedDigit().fontWeight(.medium)
            if installed { Chip("Installed", on: true) }
            if latest { Chip("Latest") }
            if release.prerelease { Chip("Pre-release") }
            if !release.installable { Chip("No download for this Mac") }
            Spacer()
            if let commit = release.commit {
                Text(commit.prefix(7)).font(.callout.monospaced()).foregroundStyle(.tertiary).help(commit)
            }
            Text(release.published).font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(picked ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .opacity(release.installable ? 1 : 0.55)
        .contentShape(Rectangle())
        .handCursor()
    }
}

private struct Chip: View {
    let text: String
    var on = false
    init(_ text: String, on: Bool = false) {
        self.text = text
        self.on = on
    }

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background((on ? Color.green : Color.secondary).opacity(0.22), in: Capsule())
    }
}
