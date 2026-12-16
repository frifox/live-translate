import AppKit
import LiveTranslateKit
import SwiftUI

/// The General page of the Settings window: built like the stage pages (the
/// same tab bar, sections of glass cards), so moving between them doesn't
/// shift the window. Its second tab is Hugging Face: the token, and where
/// the files are.
struct SettingsView: View {
    @Environment(Navigation.self) private var navigation

    var body: some View {
        @Bindable var navigation = navigation
        CardPage {
            switch navigation.generalTab {
            case .general:
                AppStartSettings()
                DevelopmentSettings()
            case .huggingFace:
                HuggingFaceSettings()
                StorageSettings()
            }
        }
        .id(navigation.generalTab)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Tab", selection: $navigation.generalTab) {
                    Text("General").tag(GeneralTab.general)
                    Text("Hugging Face").tag(GeneralTab.huggingFace)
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
    /// Beside the name, on its line, styled as `detail`.
    var trailingDetail: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name)
                    if let trailingDetail { Text(trailingDetail).font(.callout).foregroundStyle(.secondary) }
                }
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

/// What happens when the app opens.
private struct AppStartSettings: View {
    var body: some View {
        SettingsSection(symbol: "power", title: "App Start") {
            SettingRow(name: "Automatically load and start models") {
                HStack(spacing: 14) {
                    ForEach(Stage.allCases, id: \.self) { LoadAtStartBox(stage: $0) }
                }
            }
        }
    }
}

private struct LoadAtStartBox: View {
    @AppStorage private var on: Bool
    let stage: Stage

    init(stage: Stage) {
        self.stage = stage
        _on = AppStorage(wrappedValue: SettingKey.loadsAtStartByDefault(stage), SettingKey.loadAtStart(stage))
    }

    var body: some View {
        Toggle(stage.rawValue, isOn: $on)
            .toggleStyle(.checkbox)
            .handCursor()
            .help("Load \(stage.rawValue)'s engine and start \(stage.rawValue) when the app opens")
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
        guard let token = session.engines.token() else { return }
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
                                ? "Stop and unload every engine, and let any setup finish, to change these."
                                : "Moving the engines takes a quick Set Up of each afterwards. Choosing another "
                                    + "folder for models moves nothing: it can be on an external disk, with models "
                                    + "already in it. Keep that disk connected while they run; from a slow one "
                                    + "they take longer to load. A model can have a folder of its own: the folder "
                                    + "button beside it, in its engine's tab.") {
                SettingRow(name: "Engines", detail: "Their Python and packages") {
                    if engines.moving { ProgressView().controlSize(.small) }
                    path(engines.store.root)
                    Button("Show") { show(engines.store.root) }.glassButton().help("Show in Finder")
                    Group {
                        Button("Move…") { choose(engines) }.glassButton()
                        Button("Default") { move(engines, to: EngineStore.defaultRoot) }
                            .glassButton()
                            .disabled(engines.store.root.standardizedFileURL
                                == EngineStore.defaultRoot.standardizedFileURL)
                    }
                    .disabled(engines.busy || engines.moving)
                }
                RowDivider()
                SettingRow(name: "Models",
                           detail: engines.ownModelsFolder ? "In your folder" : "In Hugging Face's cache, shared with other apps") {
                    path(engines.store.hub)
                    Button("Show") { show(engines.store.hub) }.glassButton().help("Show in Finder")
                        .disabled(engines.modelsAway != nil)
                    Group {
                        Button("Choose…") { chooseModels(engines) }.glassButton()
                        Button("Default") { keepModels(engines, in: nil) }
                            .glassButton()
                            .disabled(!engines.ownModelsFolder)
                            .help("Hugging Face's own cache")
                    }
                    .disabled(engines.busy || engines.moving)
                }
            }
            if let away = engines.modelsAway { ErrorLabel(away) }
            if let problem { ErrorLabel(problem) }
        }
    }

    private func path(_ folder: URL) -> some View {
        Text(folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
            .lineLimit(1).truncationMode(.middle)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .help(folder.path)
    }

    private func show(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private func chooseModels(_ engines: EngineCenter) {
        guard let folder = NSOpenPanel.modelsFolder("Keep Models Here") else { return }
        keepModels(engines, in: folder)
    }

    private func keepModels(_ engines: EngineCenter, in folder: URL?) {
        problem = nil
        do { try engines.keepModels(in: folder) } catch {
            problem = "Can't keep models there: \(error.localizedDescription)"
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

extension NSOpenPanel {
    /// Asks for a folder to keep models in; nil when cancelled.
    static func modelsFolder(_ prompt: String, at current: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = "Choose a Hugging Face cache, or a folder or disk to keep one in"
        panel.directoryURL = current
        return panel.runModal() == .OK ? panel.url : nil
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
