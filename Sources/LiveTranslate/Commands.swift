import SwiftUI

/// Everything the app can do, in the menu bar.
struct AppCommands: Commands {
    let navigation: Navigation
    let session: Session

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            SettingsMenuItems(navigation: navigation)
        }
        CommandMenu("Live") {
            LiveMenu(session: session)
        }
        // There is no help book to open.
        CommandGroup(replacing: .help) {}
    }
}

// Views, so that the items follow the state they read.
private struct LiveMenu: View {
    let session: Session

    var body: some View {
        Button("Stop All") { session.stopAll() }
            .keyboardShortcut(".")
            .disabled(!session.listening)
        Button("Clear Captions") { session.clear() }
            .keyboardShortcut("k")
        Divider()
        ForEach(Array(Stage.allCases.enumerated()), id: \.element) { index, stage in
            Toggle(stage.rawValue, isOn: session.binding(stage))
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
        }
    }
}

/// Settings… (⌘,) opens on General; the stage pages have ⌃⌘1–3 under it.
private struct SettingsMenuItems: View {
    let navigation: Navigation
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") { open(.general) }.keyboardShortcut(",")
        ForEach(Array(Stage.allCases.enumerated()), id: \.element) { index, stage in
            Button("\(stage.rawValue) Settings…") { open(.stage(stage)) }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .control])
        }
    }

    private func open(_ page: Page) {
        navigation.page = page
        SettingsWindow.open(openWindow)
    }
}
