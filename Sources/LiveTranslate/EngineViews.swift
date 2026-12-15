import LiveTranslateKit
import SwiftUI

/// The engine a stage runs, under its name on the Live page: the pointer over
/// it, or a click, lists the stage's enabled engines, each with where it is, to
/// switch to another while the stage is stopped. Opened by the pointer, the
/// list closes when the pointer leaves both; a click keeps it open until the
/// next click.
struct EngineMenu: View {
    @Environment(Session.self) private var session
    @State private var open = false
    /// Opened, or kept open, by a click.
    @State private var pinned = false
    /// When it last closed, and whether it was pinned: the click that closes
    /// the list, as one anywhere outside it does, isn't one to open it.
    @State private var closed: (at: Date, pinned: Bool) = (.distantPast, false)
    @State private var opening: Task<Void, Never>?
    @State private var label = ViewPlace()
    @State private var list = ViewPlace()
    let model: Model
    let stage: Stage

    var body: some View {
        let engines = session.engines
        let chosen = engines.chosen(model)
        Button(action: click) {
            HStack(spacing: 5) {
                if let chosen { StatusDot(status: engines.status(chosen)) }
                Text(chosen?.name ?? "No engine").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .handCursor()
        .accessibilityHint("Choose the \(model.role.lowercased()) engine")
        .background(PlaceReader(place: label))
        .onHover(perform: hover)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            EngineList(model: model, stage: stage) { open = false }
                .background(PlaceReader(place: list))
        }
        .onChange(of: open) {
            guard !open else { return }
            closed = (.now, pinned)
            pinned = false
        }
        // Looks where the pointer is: leaving the label isn't told once the
        // list has the keyboard.
        .task(id: open && !pinned) {
            guard open, !pinned else { return }
            var away = 0
            while away < 4 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                away = label.hasPointer(margin: 8) || list.windowHasPointer ? 0 : away + 1
            }
            open = false
        }
    }

    private func click() {
        opening?.cancel()
        if open && pinned {
            open = false
        } else if !(closed.pinned && Date.now.timeIntervalSince(closed.at) < 0.3) {
            pinned = true
            open = true
        }
    }

    /// Opens after a moment, not as the pointer passes by.
    private func hover(_ inside: Bool) {
        opening?.cancel()
        guard inside, !open, Date.now.timeIntervalSince(closed.at) > 0.5 else { return }
        opening = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, !open, NSEvent.pressedMouseButtons == 0, label.hasPointer(margin: 2) else { return }
            open = true
        }
    }
}

/// Where a view is on the screen, to tell whether the pointer is over it.
@MainActor
private final class ViewPlace {
    weak var view: NSView?

    func hasPointer(margin: CGFloat) -> Bool {
        guard let view, let window = view.window else { return false }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
            .insetBy(dx: -margin, dy: -margin).contains(NSEvent.mouseLocation)
    }

    /// Over the view's window: a popover's, with its arrow.
    var windowHasPointer: Bool { view?.window?.frame.contains(NSEvent.mouseLocation) ?? false }
}

private struct PlaceReader: NSViewRepresentable {
    let place: ViewPlace

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        place.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { place.view = view }
}

/// Whether the stage's engine console shows under the captions: each stage
/// its own, so up to three at once.
private struct ConsoleButton: View {
    @AppStorage private var shown: Bool
    let stage: Stage

    init(stage: Stage) {
        self.stage = stage
        _shown = AppStorage(wrappedValue: false, SettingKey.console(stage))
    }

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "terminal").foregroundStyle(shown ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.borderless)
        .handCursor()
        .help(shown ? "Hide the engine's output, under the captions" : "Show the engine's output, under the captions")
        .accessibilityLabel(shown ? "Hide Console" : "Show Console")
    }
}

/// The popover: the enabled engines, the chosen one ticked, each with Load or
/// Unload in place of its state when it has one; at the top right, its
/// console and a gear for the stage's Settings.
private struct EngineList: View {
    @Environment(Session.self) private var session
    @Environment(Navigation.self) private var navigation
    @Environment(\.openWindow) private var openWindow
    let model: Model
    let stage: Stage
    let close: () -> Void

    var body: some View {
        let engines = session.engines
        let chosen = engines.chosen(model)
        let switchable = engines.canChoose(model)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("\(stage.rawValue) engine").font(.headline)
                Spacer()
                ConsoleButton(stage: stage)
                Button { settings(.general) } label: {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .handCursor()
                .help("\(stage.rawValue) settings")
                .accessibilityLabel("\(stage.rawValue) settings")
            }
            // In line with the rows' buttons.
            .padding(.trailing, 8)
            let options = engines.enabled(model)
            if options.isEmpty {
                Text(engines.packages(model).contains(where: \.available)
                     ? "No engine is turned on." : "No engine in this version yet.")
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 2) {
                ForEach(options) { package in
                    EngineRow(package: package, stage: stage, chosen: package == chosen, switchable: switchable) {
                        settings(.engine(package.id))
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func settings(_ tab: StageTab) {
        close()
        navigation.show(stage, tab)
        SettingsWindow.open(openWindow)
    }
}

private struct EngineRow: View {
    @Environment(Session.self) private var session
    let package: EnginePackage
    let stage: Stage
    let chosen: Bool
    let switchable: Bool
    let setUp: () -> Void

    var body: some View {
        let engines = session.engines
        let status = engines.status(package)
        let usable = engines.isSetUp(package)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.callout.weight(.semibold))
                    .opacity(chosen ? 1 : 0)
                    .frame(width: 14)
                // Its name and the memory its selected weights take; under
                // them, their size, precision and what runs them.
                let weights = engines.weights(package)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(package.name)
                        if let weights, let memory = weights.memorySize {
                            Text(memory)
                                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                .help("With \(weights.name), takes about \(memory) of GPU memory while it runs")
                        }
                    }
                    // "10B params, 4-bit, on MLX".
                    Text(weights.map { "\($0.parameters) params, \($0.precision)"
                                           + (package.acceleration.map { ", on \($0.name)" } ?? "") } ?? package.detail)
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                if status == .inUse {
                    // In place of its Running badge: stops the stage, as the
                    // Live page's Stop does.
                    Button("Stop") { session.set(stage, on: false) }
                        .glassButton(prominent: true)
                        .help(stage == .caption ? "Stop Caption and the stages after it" : "Stop \(stage.rawValue)")
                } else if LoadButton.shows(package, engines) {
                    LoadButton(package: package, chooses: true)
                } else if status == .loaded {
                    // In place of its Loaded badge.
                    MemoryButton(package: package)
                } else if usable || status == .settingUp {
                    StatusBadge(package: package)
                } else {
                    Button("Set Up…", action: setUp).glassButton(prominent: true)
                }
            }
            if let activity = engines.activity(package) {
                ActivityStrip(activity: activity, details: setUp)
                    .padding(.leading, 24)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(chosen ? Color.neutral.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { if usable && switchable { session.engines.choose(package) } }
        .handCursor(enabled: usable && switchable && !chosen)
        .opacity(usable || !switchable ? 1 : 0.85)
        .help(usable ? (switchable ? "Use \(package.name)" : "") : "Set up \(package.name) first")
    }
}

/// A setup or load in a line: the step it is on, how far, and a bar; when it
/// has failed, where, with a way to its details in Settings.
private struct ActivityStrip: View {
    let activity: Activity
    let details: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if activity.failed || activity.cancelled {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.appRed)
                        Text(activity.cancelled ? "Cancelled"
                             : "Failed at \(activity.steps.first { $0.state == .failed }?.title ?? "a step")")
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("Details…", action: details)
                            .buttonStyle(.link)
                            .handCursor()
                            .help("The steps, the output and Copy Report, in Settings")
                    } else if activity.running {
                        Text(stepLine).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text("\(Int(activity.progress(at: now) * 100))%").monospacedDigit()
                    } else {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.appGreen)
                        Text("\(activity.kind == .load ? "Loaded" : "Set up") in "
                             + ActivityCard.seconds(activity.ended!.timeIntervalSince(activity.started)))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if activity.running {
                    ProgressView(value: activity.progress(at: now))
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                    if let detail = activity.current?.detail {
                        Text(detail)
                            .font(.caption2.monospaced()).foregroundStyle(.tertiary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
    }

    /// "Step 2 of 4: Reading the model into memory".
    private var stepLine: String {
        let counted = activity.steps.filter { $0.state != .skipped }
        guard let current = activity.current, let index = counted.firstIndex(where: { $0.id == current.id }) else {
            return activity.title
        }
        return "Step \(index + 1) of \(counted.count): \(current.title)"
    }
}

/// Unload, for a package in memory (Load is LoadButton, where the package's
/// state is shown).
struct MemoryButton: View {
    @Environment(Session.self) private var session
    let package: EnginePackage

    var body: some View {
        let engines = session.engines
        switch engines.status(package) {
        case .loaded:
            Button("Unload") { Task { await engines.unload(package) } }
                .glassButton()
                .help("Free \(package.name)'s memory; Start loads it again")
        case .inUse:
            Button("Unload") {}
                .glassButton()
                .disabled(true)
                .help("Stop the stage to unload it")
        default:
            EmptyView()
        }
    }
}

/// Load, in place of a package's Ready state, when it can be loaded: set up,
/// not in memory, nothing running on it (a failed load can be tried again).
struct LoadButton: View {
    @Environment(Session.self) private var session
    let package: EnginePackage
    /// From the engine list: loading one makes it the stage's engine.
    var chooses = false

    static func shows(_ package: EnginePackage, _ engines: EngineCenter) -> Bool {
        guard engines.isSetUp(package) else { return false }
        switch engines.status(package) {
        case .ready, .failed: return true
        default: return false
        }
    }

    var body: some View {
        let engines = session.engines
        Button("Load") {
            if chooses { engines.choose(package) }
            Task { await engines.load(package) }
        }
        .glassButton(prominent: true)
        .disabled(chooses && !engines.canChoose(package.model))
        .help(chooses && !engines.canChoose(package.model) ? "Stop the stage to switch engines"
              : "Load \(package.name) into memory, ready to start")
    }
}

struct StatusDot: View {
    let status: EngineCenter.Status

    var body: some View {
        Circle().fill(status.color).frame(width: 7, height: 7)
            .help(status.words)
            .accessibilityLabel(status.words)
    }
}

/// A package's state, but for Ready; while it sets up or loads, with how
/// far it has got.
struct StatusBadge: View {
    @Environment(Session.self) private var session
    let package: EnginePackage

    var body: some View {
        let status = session.engines.status(package)
        if let activity = session.engines.activity(package), activity.running {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Badge(text: "\(status.words) \(Int(activity.progress(at: context.date) * 100))%", tint: status.color)
            }
        } else if status != .ready {
            // Ready (set up, not loaded) is the usual state: no badge for it.
            Badge(text: status.words, tint: status.color)
        }
    }
}
