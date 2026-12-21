import AppKit
import LiveTranslateKit
import SwiftUI

@main
struct LiveTranslateApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var navigation = Navigation()
    @State private var session = Session(engines: EngineCenter())
    @State private var devices = AudioDeviceList()
    @State private var patches = PatchBook()
    @State private var updates = UpdateCenter()
    @State private var launched = false

    var body: some Scene {
        Window("Live Translate", id: "main") {
            RootView()
                .environment(session)
                .environment(navigation)
                .environment(devices)
                .environment(updates)
                .frame(minWidth: 760, minHeight: 520)
                .onAppear {
                    devices.watch()
                    // Ready before a pane's gear is first opened.
                    FontList.shared.load()
                    guard !launched else { return }
                    launched = true
                    Task { await session.loadAtStart() }
                    updates.atLaunch()
                }
        }
        .defaultSize(width: 1000, height: 720)
        .commands { AppCommands(navigation: navigation, session: session) }

        Window("Settings", id: "settings") {
            SettingsRoot()
                .environment(navigation)
                .environment(session)
                .environment(patches)
                .environment(updates)
                .frame(minWidth: 720, minHeight: 480)
                .background(CenterOnMainWindow())
        }
        .defaultSize(width: 900, height: 620)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Dark whatever the Mac is set to: every window, sheet, popover and menu of
    /// the app's. Set before the first is drawn.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when run unpackaged, by `swift run`.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Which patches are on, kept for the views to follow.
@MainActor @Observable
final class PatchBook {
    private let switches: PatchSwitches
    private var on: [String: Bool]

    init(switches: PatchSwitches = PatchSwitches()) {
        self.switches = switches
        on = Dictionary(uniqueKeysWithValues: Patches.all.map { ($0.id, switches.isOn($0)) })
    }

    func binding(_ patch: Patch) -> Binding<Bool> {
        Binding { self.on[patch.id] ?? patch.standard } set: {
            self.on[patch.id] = $0
            self.switches.set(patch, on: $0)
        }
    }

    func count(on package: EnginePackage) -> Int { Patches.of(package).filter { on[$0.id] ?? $0.standard }.count }
}
