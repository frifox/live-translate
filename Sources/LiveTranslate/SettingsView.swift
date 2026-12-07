import AppKit
import LiveTranslateKit
import SwiftUI

/// The General page of the Settings window.
struct SettingsView: View {
    var body: some View {
        Form {
            LanguageSettings()
            CaptionSettings()
            StorageSettings()
            DevelopmentSettings()
        }
        .formStyle(.grouped)
        // Over the window's own backdrop, like the other pages.
        .scrollContentBackground(.hidden)
    }
}

private struct LanguageSettings: View {
    @AppStorage(SettingKey.target) private var target = "en"

    var body: some View {
        Section {
            LabeledContent("Spoken") { Text("Russian") }
            Picker("Translate into", selection: $target) {
                ForEach(Language.targets) { Text($0.name).tag($0.tag) }
            }
            .handCursor()
        } header: {
            Text("Languages")
        } footer: {
            if Language.named(target).voice == nil {
                SectionFooter("The voice does not speak \(Language.named(target).name): captions only.")
            }
        }
    }
}

private struct CaptionSettings: View {
    @AppStorage(SettingKey.showPending) private var showPending = true
    @AppStorage(SettingKey.audienceSize) private var size = 54.0
    @AppStorage(SettingKey.audienceShows) private var shows = "translation"

    var body: some View {
        Section("Captions") {
            Toggle(isOn: $showPending) {
                Text("Show unfinished text")
                Text("The sentence being spoken, under the finished ones")
            }
            .toggleStyle(GreenSwitch())
            Picker("Audience display shows", selection: $shows) {
                Text("Translation").tag("translation")
                Text("Original").tag("source")
            }
            .handCursor()
            LabeledContent("Audience text size") {
                HStack {
                    Slider(value: $size, in: 28 ... 120, step: 2).frame(width: 200).handCursor()
                    Text("\(Int(size)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                }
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
        Section {
            LabeledContent("Saved in") {
                HStack(spacing: 8) {
                    Text(engines.store.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .help(engines.store.root.path)
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: engines.store.root, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([engines.store.root])
                    }
                    .handCursor()
                }
            }
            LabeledContent("Move to") {
                HStack(spacing: 8) {
                    if engines.moving { ProgressView().controlSize(.small) }
                    Button("Choose Folder…") { choose(engines) }
                        .handCursor()
                    Button("Default") { move(engines, to: EngineStore.defaultRoot) }
                        .handCursor()
                        .disabled(engines.store.root.standardizedFileURL == EngineStore.defaultRoot.standardizedFileURL)
                }
                .disabled(engines.busy || engines.moving)
            }
            if let problem { ErrorLabel(problem) }
        } header: {
            Text("Files")
        } footer: {
            SectionFooter(engines.busy
                ? "Stop and unload every engine, and let any setup finish, to move the files."
                : "Each engine's Python, packages and model. Moving them takes a quick Set Up of each engine "
                    + "afterwards; models are not downloaded again.")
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
        Section("Development") {
            Toggle(isOn: $demo) {
                Text("Demo mode")
                Text("Starting a stage plays sample captions, without models")
            }
            .toggleStyle(GreenSwitch())
            .onChange(of: demo) { if !demo { session.stopAll() } }
            Toggle(isOn: $testEngines) {
                Text("Show test engines")
                Text("Engines without a model, for trying setup and switching")
            }
            .toggleStyle(GreenSwitch())
        }
    }
}
