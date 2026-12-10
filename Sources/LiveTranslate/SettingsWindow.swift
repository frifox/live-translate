import AppKit
import SwiftUI

/// Settings opens over the middle of the main window, on its screen, wherever
/// either was last.
@MainActor
enum SettingsWindow {
    /// Opens Settings. A window not already on screen is centered on the main one;
    /// one already showing stays where the user put it.
    static func open(_ openWindow: OpenWindowAction) {
        let showing = window(prefix: "settings")?.isVisible == true
        openWindow(id: "settings")
        guard !showing else { return }
        // SwiftUI may put back the frame it saved once it has shown the window.
        DispatchQueue.main.async { centerOnMain() }
    }

    static func centerOnMain() {
        guard let settings = window(prefix: "settings"), let main = window(prefix: "main") else { return }
        center(settings, on: main)
    }

    static func center(_ settings: NSWindow, on main: NSWindow) {
        let size = settings.frame.size
        var origin = NSPoint(x: main.frame.midX - size.width / 2, y: main.frame.midY - size.height / 2)
        if let visible = (main.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        }
        settings.setFrameOrigin(origin)
    }

    /// SwiftUI names a scene's windows after its id ("settings-AppWindow-1").
    private static func window(prefix: String) -> NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(prefix) == true }
    }
}

/// Centers the Settings window on the main one as soon as it is made, before it
/// is first drawn.
struct CenterOnMainWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            SettingsWindow.centerOnMain()
        }
    }
}
