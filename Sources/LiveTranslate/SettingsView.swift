import SwiftUI

/// The General page of the Settings window.
struct SettingsView: View {
    var body: some View {
        Form {
            LanguageSettings()
            CaptionSettings()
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

private struct DevelopmentSettings: View {
    @Environment(Session.self) private var session
    @AppStorage(SettingKey.demo) private var demo = false

    var body: some View {
        Section("Development") {
            Toggle(isOn: $demo) {
                Text("Demo mode")
                Text("Starting a stage plays sample captions, without models")
            }
            .toggleStyle(GreenSwitch())
            .onChange(of: demo) { if !demo { session.stopAll() } }
        }
    }
}
