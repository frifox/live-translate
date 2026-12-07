import AppKit
import LiveTranslateKit
import SwiftUI

/// The General page of the Settings window: built like the stage pages (the
/// same tab bar, sections of glass cards), so moving between them doesn't
/// shift the window.
struct SettingsView: View {
    var body: some View {
        CardPage {
            LanguageSettings()
            CaptionSettings()
            StorageSettings()
            DevelopmentSettings()
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Tab", selection: .constant(0)) { Text("General").tag(0) }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
            }
        }
    }
}

/// A section of a settings page: its title, a card of rows, a footer.
struct SettingsSection<Rows: View>: View {
    let symbol: String
    let title: String
    var footer: String?
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: symbol, title: title)
            VStack(spacing: 0) { rows }
                .glassCard()
            if let footer { SectionFooter(footer) }
        }
    }
}

/// Between two rows of a card.
struct RowDivider: View {
    var body: some View { Divider().padding(.leading, 16) }
}

/// A row of a settings card: what it is (and a line on it), then its control.
struct SettingRow<Control: View>: View {
    let name: String
    var detail: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

private struct LanguageSettings: View {
    @AppStorage(SettingKey.target) private var target = "en"

    var body: some View {
        let language = Language.named(target)
        SettingsSection(symbol: "globe", title: "Languages",
                        footer: language.voice == nil ? "The voice does not speak \(language.name): captions only." : nil) {
            SettingRow(name: "Spoken") { Text("Russian").foregroundStyle(.secondary) }
            RowDivider()
            SettingRow(name: "Translate into") {
                Picker("Translate into", selection: $target) {
                    ForEach(Language.targets) { Text($0.name).tag($0.tag) }
                }
                .labelsHidden()
                .fixedSize()
                .handCursor()
            }
        }
    }
}

private struct CaptionSettings: View {
    @AppStorage(SettingKey.showPending) private var showPending = true
    @AppStorage(SettingKey.audienceSize) private var size = 54.0
    @AppStorage(SettingKey.audienceShows) private var shows = "translation"

    var body: some View {
        SettingsSection(symbol: "captions.bubble", title: "Captions") {
            SettingRow(name: "Show unfinished text", detail: "The sentence being spoken, under the finished ones") {
                Toggle("Show unfinished text", isOn: $showPending).labelsHidden().toggleStyle(GreenSwitch())
            }
            RowDivider()
            SettingRow(name: "Audience display shows") {
                Picker("Audience display shows", selection: $shows) {
                    Text("Translation").tag("translation")
                    Text("Original").tag("source")
                }
                .labelsHidden()
                .fixedSize()
                .handCursor()
            }
            RowDivider()
            SettingRow(name: "Audience text size") {
                Slider(value: $size, in: 28 ... 120, step: 2).frame(width: 160).handCursor()
                Text("\(Int(size)) pt").monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }
}

/// Where the engines' Python, packages and models are kept.
private struct StorageSettings: View {
    @Environment(Session.self) private var session
    @State private var problem: String?

    var body: some View {
        let engines = session.engines
        VStack(alignment: .leading, spacing: 10) {
            SettingsSection(symbol: "internaldrive", title: "Files",
                            footer: engines.busy
                                ? "Stop and unload every engine, and let any setup finish, to move the files."
                                : "Each engine's Python, packages and model. Moving them takes a quick Set Up of "
                                    + "each engine afterwards; models are not downloaded again.") {
                SettingRow(name: "Saved in") {
                    Text(engines.store.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .help(engines.store.root.path)
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: engines.store.root, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([engines.store.root])
                    }
                    .glassButton()
                }
                RowDivider()
                SettingRow(name: "Move to", detail: "An empty folder, or one to put a LiveTranslate folder in") {
                    if engines.moving { ProgressView().controlSize(.small) }
                    Group {
                        Button("Choose Folder…") { choose(engines) }.glassButton()
                        Button("Default") { move(engines, to: EngineStore.defaultRoot) }
                            .glassButton()
                            .disabled(engines.store.root.standardizedFileURL
                                == EngineStore.defaultRoot.standardizedFileURL)
                    }
                    .disabled(engines.busy || engines.moving)
                }
            }
            if let problem { ErrorLabel(problem) }
        }
    }

    private func choose(_ engines: EngineCenter) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Move Here"
        panel.message = "Choose an empty folder, or one to put a LiveTranslate folder in"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        // An empty folder is used as it is; any other gets its own LiveTranslate folder.
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?
            .filter { $0 != ".DS_Store" } ?? []
        move(engines, to: contents.isEmpty ? folder : folder.appendingPathComponent("LiveTranslate", isDirectory: true))
    }

    private func move(_ engines: EngineCenter, to folder: URL) {
        problem = nil
        Task {
            do { try await engines.move(to: folder) } catch { problem = error.localizedDescription }
        }
    }
}

private struct DevelopmentSettings: View {
    @Environment(Session.self) private var session
    @AppStorage(SettingKey.demo) private var demo = false
    @AppStorage(SettingKey.testEngines) private var testEngines = false

    var body: some View {
        SettingsSection(symbol: "hammer", title: "Development") {
            SettingRow(name: "Demo mode", detail: "Starting a stage plays sample captions, without models") {
                Toggle("Demo mode", isOn: $demo)
                    .labelsHidden()
                    .toggleStyle(GreenSwitch())
                    .onChange(of: demo) { if !demo { session.stopAll() } }
            }
            RowDivider()
            SettingRow(name: "Show test engines", detail: "Engines without a model, for trying setup and switching") {
                Toggle("Show test engines", isOn: $testEngines).labelsHidden().toggleStyle(GreenSwitch())
            }
        }
    }
}
