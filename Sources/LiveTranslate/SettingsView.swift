import AppKit
import LiveTranslateKit
import SwiftUI

/// The General page of the Settings window: built like the stage pages (the
/// same tab bar, sections of glass cards), so moving between them doesn't
/// shift the window. Its second tab is Hugging Face: the token, and where
/// the files are.
struct SettingsView: View {
    private enum Tab { case general, huggingFace }
    @State private var tab = Tab.general

    var body: some View {
        CardPage {
            switch tab {
            case .general:
                LanguageSettings()
                CaptionSettings()
                DevelopmentSettings()
            case .huggingFace:
                HuggingFaceSettings()
                StorageSettings()
            }
        }
        .id(tab)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Tab", selection: $tab) {
                    Text("General").tag(Tab.general)
                    Text("Hugging Face").tag(Tab.huggingFace)
                }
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

/// The user's Hugging Face token: optional, for faster model downloads.
private struct HuggingFaceSettings: View {
    @Environment(Session.self) private var session
    @State private var pasted = ""
    @State private var problem: String?
    @State private var owner: String?
    @State private var checking = false
    /// What the last Check found, shown beside its button for a few seconds.
    @State private var checked: Checked?

    private struct Checked: Equatable {
        let ok: Bool
        let text: String
    }

    var body: some View {
        let engines = session.engines
        VStack(alignment: .leading, spacing: 10) {
            SettingsSection(symbol: "key", title: "Token",
                            footer: "Optional. Models download without a token, but more slowly and with lower "
                                + "limits. It is kept in your Mac's Keychain and sent only to Hugging Face.") {
                if let hint = engines.tokenHint {
                    SettingRow(name: "Token", detail: owner.map { "Belongs to \($0)" } ?? "Saved in the Keychain") {
                        Text(hint).monospaced().foregroundStyle(.secondary)
                        if checking { ProgressView().controlSize(.small) }
                        Button("Check") { check() }.glassButton().disabled(checking)
                            .help("Ask Hugging Face whether it accepts the token")
                            .overlay(alignment: .topTrailing) {
                                // A tooltip of the result, above the button, for a few seconds.
                                if let checked {
                                    Label(checked.text, systemImage: checked.ok ? "checkmark.circle.fill"
                                          : "exclamationmark.triangle.fill")
                                        .font(.callout)
                                        .foregroundStyle(checked.ok ? Color.appGreen : Color.appRed)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.12)))
                                        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                                        .fixedSize()
                                        .offset(y: -36)
                                        .transition(.opacity)
                                        .allowsHitTesting(false)
                                        .accessibilityAddTraits(.updatesFrequently)
                                }
                            }
                            .animation(.easeOut(duration: 0.2), value: checked)
                        Button("Remove", role: .destructive) {
                            engines.removeToken()
                            owner = nil
                            problem = nil
                            checked = nil
                        }
                        .glassButton()
                    }
                } else {
                    TokenSteps()
                    RowDivider()
                    SettingRow(name: "Token", detail: "Paste it here: it starts with hf_") {
                        SecureField("hf_…", text: $pasted)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                            .onSubmit { save() }
                        Button("Save") { save() }
                            .glassButton(prominent: true)
                            .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            if let problem { ErrorLabel(problem) }
        }
    }

    private func save() {
        problem = nil
        guard let token = HuggingFace.cleaned(pasted) else {
            problem = "That doesn't look like a Hugging Face token: it starts with hf_ and has no spaces"
            return
        }
        do {
            try session.engines.saveToken(token)
            pasted = ""
            check()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func check() {
        guard let token = HuggingFace.token else { return }
        checking = true
        problem = nil
        checked = nil
        Task {
            let result: Checked
            do {
                let name = try await HuggingFace.owner(of: token)
                owner = name
                result = Checked(ok: true, text: "Valid: belongs to \(name)")
            } catch {
                result = Checked(ok: false, text: error.localizedDescription)
            }
            checking = false
            checked = result
            try? await Task.sleep(for: .seconds(4))
            if checked == result { checked = nil }
        }
    }
}

/// How to get a token, for someone who has never used Hugging Face.
struct TokenSteps: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("To get a token (free, about two minutes):")
            step(1, "Make a free Hugging Face account, or sign in to yours.",
                 button: "Open Hugging Face", url: HuggingFace.joinPage)
            step(2, "Create a token: give it any name, keep the type \"Read\", and click Create token.",
                 button: "Open the Token Page", url: HuggingFace.newTokenPage)
            step(3, "Copy the token (it starts with hf_) and paste it below.", button: nil, url: nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ number: Int, _ text: String, button: String?, url: URL?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
            Text(text).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let button, let url {
                Link(button, destination: url).handCursor()
            }
        }
        .font(.callout)
    }
}

/// Where the engines' Python and packages are kept (models are in Hugging
/// Face's cache).
private struct StorageSettings: View {
    @Environment(Session.self) private var session
    @State private var problem: String?

    var body: some View {
        let engines = session.engines
        VStack(alignment: .leading, spacing: 10) {
            SettingsSection(symbol: "internaldrive", title: "Files",
                            footer: engines.busy
                                ? "Stop and unload every engine, and let any setup finish, to move the files."
                                : "Each engine's Python and packages. Moving them takes a quick Set Up of each "
                                    + "engine afterwards. Models stay in Hugging Face's cache, shared with other "
                                    + "apps; set HF_HUB_CACHE or HF_HOME to keep them elsewhere.") {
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
                SettingRow(name: "Models in", detail: "Hugging Face's cache") {
                    Text(engines.store.hub.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .help(engines.store.hub.path)
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: engines.store.hub, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([engines.store.hub])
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
