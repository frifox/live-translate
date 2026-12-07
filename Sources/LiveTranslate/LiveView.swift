import LiveTranslateKit
import SwiftUI

/// The operator's page: the three stages and the two caption panes.
struct LiveView: View {
    @Environment(Session.self) private var session
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingKey.target) private var target = "en"
    // Read so the page follows Demo mode being turned on in Settings.
    @AppStorage(SettingKey.demo) private var demo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(Stage.allCases) { StageCard(stage: $0) }
            }
            // As tall as the tallest card's content, all three alike: the
            // panes below take the rest of the window.
            .fixedSize(horizontal: false, vertical: true)
            if let problem = session.problem { ErrorLabel(problem) }
            ForEach(session.engines.failedActivities) { ActivityCard(activity: $0) }
            HStack(spacing: 16) {
                CaptionPane(stage: .caption, language: "Russian", texts: session.lines.map(\.source),
                            pending: session.pending)
                CaptionPane(stage: .translate, language: Language.named(target).name,
                            texts: session.lines.compactMap(\.translation), pending: "")
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        // The toolbar has no background, so the gap under the window's title
        // reads as part of it: the cards sit as far from the title as from the
        // window's sides.
        .padding(.top, 0)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Clear Captions", systemImage: "eraser") { session.clear() }
                    .disabled(session.lines.isEmpty)
                    .handCursor()
                    .help("Clear the captions on this page and the audience display")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Settings", systemImage: "gearshape") { openWindow(id: "settings") }
                    .handCursor()
                    .help("Open Settings (⌘,)")
            }
        }
    }
}

/// A stage running, as a colour and as words.
extension Session {
    func state(_ stage: Stage) -> (color: Color, words: String) {
        if isOn(stage), !demo, let package = engines.chosen(stage.model), engines.status(package).busy {
            return (.orange, "Loading")
        }
        return isOn(stage) ? (.green, "Running") : (.gray, "Stopped")
    }
}

/// A stage with its Start and Stop. Caption and Voice also have a menu for the
/// device they hear or speak through, its level filling the stage's tile.
private struct StageCard: View {
    @Environment(Session.self) private var session
    @Environment(AudioDeviceList.self) private var devices
    @AppStorage(SettingKey.input) private var input = ""
    @AppStorage(SettingKey.output) private var output = ""
    let stage: Stage

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(symbol: stage.symbol, title: stage.rawValue, state: session.state(stage),
                      subtitle: EngineMenu(model: stage.model, stage: stage), level: level) {
                HStack(spacing: 8) {
                    switch stage {
                    case .caption:
                        DeviceMenu(symbol: "mic", title: "Input", choices: devices.inputs,
                                   systemDefault: devices.defaultInput, selection: $input)
                    case .voice:
                        DeviceMenu(symbol: "speaker.wave.2", title: "Output", choices: devices.outputs,
                                   systemDefault: devices.defaultOutput, selection: $output)
                    case .translate:
                        EmptyView()
                    }
                    StageButton(stage: stage)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        // No minimum from the content: the three cards always split the row
        // evenly, whatever the device or engine names (those truncate).
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassCard()
    }

    /// The device's level, in the stage's tile.
    private var level: Float? {
        switch stage {
        case .caption: session.inputLevel
        case .voice: session.outputLevel
        case .translate: nil
        }
    }
}

/// Finished sentences, newest at the bottom, with the one being spoken under
/// them. Read only. Paused while its stage is stopped.
private struct CaptionPane: View {
    @Environment(Session.self) private var session
    @AppStorage(SettingKey.showPending) private var showPending = true
    let stage: Stage
    let language: String
    let texts: [String]
    let pending: String
    /// Kept at the newest text while true: scrolling up to read stops it,
    /// scrolling back to the end starts it again.
    @State private var following = true
    @State private var top: CGFloat = 0
    @State private var viewport: CGFloat = 0
    private var space: String { "captions-\(stage.rawValue)" }

    var body: some View {
        let on = session.isOn(stage)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: stage.symbol).foregroundStyle(.secondary)
                Text(language).font(.headline)
                Spacer()
                Text(texts.count, format: .number)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Sentences")
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                            Text(text)
                        }
                        if showPending && !pending.isEmpty {
                            Text(pending).foregroundStyle(.secondary)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .font(.title3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        GeometryReader { content in
                            Color.clear.preference(key: ScrollPlace.self,
                                                   value: content.frame(in: .named(space)))
                        }
                    }
                }
                .coordinateSpace(name: space)
                .background { GeometryReader { Color.clear.preference(key: ViewportHeight.self, value: $0.size.height) } }
                .onPreferenceChange(ViewportHeight.self) { viewport = $0 }
                .onPreferenceChange(ScrollPlace.self) { place in
                    // Only a scroll (the user's, or ours to the end) moves the
                    // top of the text: new text alone doesn't change whether
                    // the pane follows.
                    if place.minY != top {
                        top = place.minY
                        following = place.maxY <= viewport + 24
                    }
                }
                .onChange(of: texts.count) { _, count in
                    // A new session (cleared text) follows again.
                    if count == 0 { following = true }
                    if following { reader.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: pending) { if following { reader.scrollTo("end", anchor: .bottom) } }
                .overlay(alignment: .bottomTrailing) {
                    if !following && !texts.isEmpty {
                        Button {
                            following = true
                            withAnimation(.snappy) { reader.scrollTo("end", anchor: .bottom) }
                        } label: {
                            Label("Latest", systemImage: "arrow.down")
                        }
                        .glassButton()
                        .handCursor()
                        .help("Go to the newest text, and follow it again")
                        .padding(4)
                        .transition(.opacity)
                    }
                }
                .animation(.snappy, value: following)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay {
            if !on {
                PausedOverlay(stage: stage)
            } else if texts.isEmpty && pending.isEmpty {
                Text(session.listening ? "Listening…" : "Captions appear here once started")
                    .foregroundStyle(.tertiary)
            }
        }
        .glassCard()
        .animation(.snappy, value: on)
    }
}

/// Where a pane's text is, in its scroll view's visible area.
private struct ScrollPlace: PreferenceKey {
    static let defaultValue = CGRect.zero
    // Views without it (the viewport's reader beside it) give the default:
    // kept from replacing the text's place.
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct ViewportHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Read only: the stage is started from its card above.
private struct PausedOverlay: View {
    let stage: Stage

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("\(stage.rawValue) is stopped").font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .transition(.opacity)
    }
}

/// The device a stage uses, chosen in a popover behind a small button, out of
/// the way until wanted. Refresh looks for devices again and leaves the popover
/// open; choosing a device closes it.
private struct DeviceMenu: View {
    @Environment(AudioDeviceList.self) private var devices
    let symbol: String
    let title: String
    let choices: [AudioDevice]
    let systemDefault: String?
    @Binding var selection: String
    @State private var open = false
    /// Turns the refresh arrow once per press, to show it was done.
    @State private var turns = 0.0

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                // Long names are cut, so they don't crowd the card's title.
                Text(shortName)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 150, alignment: .trailing)
                    .layoutPriority(-1)
                Image(systemName: symbol)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .handCursor()
        .help("\(title): \(current)")
        .accessibilityLabel("\(title) device")
        .accessibilityValue(current)
        .popover(isPresented: $open, arrowEdge: .bottom) { list }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("\(title) Device").font(.headline)
                Spacer()
                Button {
                    devices.refresh()
                    withAnimation(.easeInOut(duration: 0.5)) { turns += 1 }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(turns * 360))
                }
                .buttonStyle(.borderless)
                .handCursor()
                .help("Look for audio devices again")
                .accessibilityLabel("Refresh Devices")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            DeviceChoice(name: defaultName, chosen: selection.isEmpty) { choose("") }
            Divider().padding(.vertical, 3)
            ForEach(choices) { device in
                DeviceChoice(name: device.name, chosen: selection == device.uid) { choose(device.uid) }
            }
            // Chosen before, and unplugged now: kept, so it is used again when it
            // comes back.
            if !selection.isEmpty && !choices.contains(where: { $0.uid == selection }) {
                DeviceChoice(name: "Not connected", chosen: true) {}
                    .disabled(true)
            }
        }
        .padding(10)
        .frame(width: 300)
    }

    private func choose(_ uid: String) {
        selection = uid
        open = false
    }

    /// The device in use, by name.
    private var current: String {
        if selection.isEmpty { return defaultName }
        return choices.first { $0.uid == selection }?.name ?? "Not connected"
    }

    /// Beside the icon: just the device (the system default's own name).
    private var shortName: String {
        if selection.isEmpty {
            return choices.first { $0.uid == systemDefault }?.name ?? "System Default"
        }
        return choices.first { $0.uid == selection }?.name ?? "Not connected"
    }

    private var defaultName: String {
        let name = choices.first { $0.uid == systemDefault }?.name
        return name.map { "System Default (\($0))" } ?? "System Default"
    }
}

/// One device in the popover: a row that is lit under the pointer, ticked if
/// chosen.
private struct DeviceChoice: View {
    let name: String
    let chosen: Bool
    let choose: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.callout.weight(.semibold))
                    .opacity(chosen ? 1 : 0)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(hovered ? Color.neutral.opacity(0.25) : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .handCursor()
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A stage's Start and Stop: green and red, as hidbridge's devices have.
/// Starting one starts those before it, stopping one stops those after it.
struct StageButton: View {
    @Environment(Session.self) private var session
    // Read so the button follows Demo mode being turned on in Settings.
    @AppStorage(SettingKey.demo) private var demo = false
    let stage: Stage

    var body: some View {
        let key = "⌥⌘\(Stage.allCases.firstIndex(of: stage)! + 1)"
        // Never squeezed: in a narrow window the names beside it give way.
        Group { button(key) }.fixedSize()
    }

    @ViewBuilder
    private func button(_ key: String) -> some View {
        if session.isOn(stage) {
            Button("Stop") { session.set(stage, on: false) }
                .buttonStyle(FilledButtonStyle(color: .red))
                .help(stage == .voice ? "Stop \(stage.rawValue) (\(key))"
                      : "Stop \(stage.rawValue) and the stages after it (\(key))")
        } else {
            Button("Start") { session.set(stage, on: true) }
                .buttonStyle(FilledButtonStyle(color: .green))
                .disabled(!session.canStart(stage))
                .help(!session.canStart(stage) ? session.whyNot(stage) ?? ""
                      : stage == .caption ? "\(stage.does) (\(key))"
                      : "\(stage.does), with the stages before it (\(key))")
        }
    }
}
