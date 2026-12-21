import AppKit
import LiveTranslateKit
import SwiftUI

/// The operator's page: the three stages and the two caption panes.
struct LiveView: View {
    @Environment(Session.self) private var session
    @Environment(Navigation.self) private var navigation
    @Environment(UpdateCenter.self) private var updates
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingKey.target) private var target = "en"
    // Read so the page follows Demo mode being turned on in Settings.
    @AppStorage(SettingKey.demo) private var demo = false
    /// The panes' settings popover is open (the gear, on the Translate pane).
    @State private var configuring = false
    /// The font under the pointer in the open font menu: shown until it closes.
    @State private var trying: String?
    /// Russian typed in place of speech: the ⋯ button on the Caption pane
    /// opens a box for it under the pane, and closes it.
    @State private var typing = false
    /// The window too narrow for the stage buttons' words: icons, and less
    /// room around them, so the three cards don't run into each other.
    @State private var narrow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(Stage.allCases) { StageCard(stage: $0) }
            }
            .environment(\.narrowStages, narrow)
            // As tall as the tallest card's content, all three alike: the
            // panes below take the rest of the window.
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: Bool.self) { $0.size.width < StageCard.narrowBelow } action: { narrow = $0 }
            if let problem = session.problem { ErrorLabel(problem) }
            ForEach(session.engines.failedActivities) { ActivityCard(activity: $0) }
            CaptionCard(configuring: $configuring, trying: $trying, typing: $typing)
            .frame(maxHeight: .infinity)
        }

        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        // The toolbar has no background, so the gap under the window's title
        // reads as part of it: the cards sit as far from the title as from the
        // window's sides.
        .padding(.top, 0)
        .toolbar {
            // A newer release found: a click opens Settings at Updates.
            if updates.newer, let latest = updates.latest {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        navigation.page = .updates
                        SettingsWindow.open(openWindow)
                    } label: {
                        Label("Update", systemImage: "arrow.down.circle.fill").labelStyle(.titleAndIcon)
                    }
                    // Filled: it keeps its colour while the window is in the background.
                    .buttonStyle(FilledButtonStyle(color: .appGreen))
                    .fixedSize()
                    .help("Version \(latest.tag) is available: open Updates in Settings")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Clear Captions", systemImage: "eraser") { session.clear() }
                    .disabled(session.lines.isEmpty)
                    .handCursor()
                    .help("Clear the captions")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Settings", systemImage: "gearshape") { SettingsWindow.open(openWindow) }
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
            return (.appAmber, "Loading")
        }
        return isOn(stage) ? (.appGreen, "Running") : (.gray, "Stopped")
    }
}

/// A stage with its Start and Stop. Caption and Voice also have a menu for the
/// device they hear or speak through: the stage's tile, which fills with its level.
private struct StageCard: View {
    @Environment(Session.self) private var session
    @Environment(AudioDeviceList.self) private var devices
    @AppStorage(SettingKey.input) private var input = ""
    @AppStorage(SettingKey.output) private var output = ""
    /// The device's name shows while the pointer is over the card, its menu
    /// is open, or for a few seconds after the app opens or the device
    /// changes (one unplugged, say); it fades out after.
    @State private var overCard = false
    @State private var menuOpen = false
    @State private var revealed = false
    /// Counts reveals: each starts the few seconds again.
    @State private var reveals = 0
    @Environment(\.narrowStages) private var narrow
    let stage: Stage
    /// The width of the three cards together under which they go narrow.
    static let narrowBelow: CGFloat = 1060

    var body: some View {
        CardTitle(symbol: stage.symbol, title: stage.rawValue, state: session.state(stage),
                  subtitle: EngineMenu(model: stage.model, stage: stage), level: level,
                  titleAccessory: device) {
            HStack(spacing: narrow ? 4 : 8) {
                if stage == .translate, session.isOn(.translate), !session.isStarting(.translate), session.sendsContext {
                    ResetContextButton()
                }
                StageButton(stage: stage)
            }
        }
        .onAppear { reveal() }
        .onChange(of: deviceName) { reveal() }
        .task(id: reveals) {
            guard reveals > 0 else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { revealed = false }
        }
        // The input's level shows even before Start: it works.
        .onChange(of: input, initial: true) { if stage == .caption { session.meter() } }
        .padding(narrow ? 10 : 12)
        // No minimum from the content: the three cards always split the row
        // evenly, whatever the device or engine names (those truncate).
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassCard()
        .contentShape(Rectangle())
        .onHover { overCard = $0 }
    }

    /// Caption's microphone and Voice's speaker, named after the title: a
    /// click chooses the device.
    private var device: AnyView? {
        let shown = overCard || menuOpen || revealed
        let menu: DeviceMenu
        switch stage {
        case .caption:
            menu = DeviceMenu(title: "Input", choices: devices.inputs, systemDefault: devices.defaultInput,
                              selection: $input, open: $menuOpen)
        case .voice:
            menu = DeviceMenu(title: "Output", choices: devices.outputs, systemDefault: devices.defaultOutput,
                              selection: $output, open: $menuOpen)
        case .translate:
            return nil
        }
        return AnyView(menu
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            // In quickly, out slowly.
            .animation(shown ? .easeOut(duration: 0.2) : .easeOut(duration: 0.5), value: shown))
    }

    /// The device in use, by name: a change shows it.
    private var deviceName: String {
        switch stage {
        case .caption: DeviceMenu.name(selection: input, choices: devices.inputs, systemDefault: devices.defaultInput)
        case .voice: DeviceMenu.name(selection: output, choices: devices.outputs, systemDefault: devices.defaultOutput)
        case .translate: ""
        }
    }

    private func reveal() {
        guard stage != .translate else { return }
        revealed = true
        reveals += 1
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
/// them. Read only. Faded under "stopped" while its stage is stopped: the
/// text stays until Clear Captions.
/// The captions and their translation in one card: two columns, each
/// sentence beside its translation, both starting on the same line and
/// scrolling together.
private struct CaptionCard: View {
    @Environment(Session.self) private var session
    @AppStorage(SettingKey.target) private var target = "en"
    @AppStorage(SettingKey.speech) private var speech = ""
    @AppStorage(SettingKey.showPending) private var showPending = true
    /// How the panes set their text (the gear): one setting for both.
    @AppStorage private var font: String
    @AppStorage private var size: Double
    @AppStorage private var spacing: Double
    @AppStorage private var perLine: Bool
    @AppStorage private var highlight: Bool
    /// The stages whose engine consoles show, each its own toggle (in its
    /// engine menu).
    @AppStorage(SettingKey.console(.caption)) private var captionConsole = false
    @AppStorage(SettingKey.console(.translate)) private var translateConsole = false
    @AppStorage(SettingKey.console(.voice)) private var voiceConsole = false
    /// The consoles' height, set by dragging their top edge.
    @AppStorage("consoleHeight") private var consoleHeight = 130.0
    /// The height when the drag began.
    @State private var dragFrom: Double?
    @Binding var configuring: Bool
    @Binding var trying: String?
    @Binding var typing: Bool

    init(configuring: Binding<Bool>, trying: Binding<String?>, typing: Binding<Bool>) {
        _configuring = configuring
        _trying = trying
        _typing = typing
        let key = PaneKey(.caption)
        _font = AppStorage(wrappedValue: PaneFont.system.rawValue, key.font)
        _size = AppStorage(wrappedValue: 20, key.size)
        _spacing = AppStorage(wrappedValue: 10, key.spacing)
        _perLine = AppStorage(wrappedValue: true, key.perLine)
        _highlight = AppStorage(wrappedValue: false, key.highlight)
    }
    private func hideConsole(_ stage: Stage) {
        switch stage {
        case .caption: captionConsole = false
        case .translate: translateConsole = false
        case .voice: voiceConsole = false
        }
    }
    private var consoles: [Stage] {
        [(Stage.caption, captionConsole), (.translate, translateConsole), (.voice, voiceConsole)]
            .filter(\.1).map(\.0)
    }
    /// Kept at the newest text while true: scrolling up to read stops it,
    /// scrolling back to the end starts it again.
    @State private var following = true
    /// How far below its place the text still is, gliding up to it after a
    /// sentence finished; the sentences just finished, from `liftFrom` on, are
    /// `lift` further down: they glide past the rule.
    @State private var glide: CGFloat = 0
    @State private var lift: CGFloat = 0
    @State private var liftFrom = Int.max
    /// The rule's and the unfinished text's own way to their places, on top
    /// of `glide`: the rule moves down past the sentences just finished.
    @State private var ruleGlide: CGFloat = 0
    @State private var pendingGlide: CGFloat = 0
    /// The rule fades in under the first sentence, rather than gliding there.
    @State private var ruleOpacity = 1.0
    /// The heights of unfinished sentences as last laid out, by their text:
    /// kept after they finish, which may be laid out before it's seen.
    @State private var pendingHeights: [String: CGFloat] = [:]
    /// The text's height, as last laid out.
    @State private var contentHeight: CGFloat = 0
    @State private var top: CGFloat = 0
    @State private var viewport: CGFloat = 0
    /// The row under the pointer.
    @State private var hovered: Int?
    /// Whether the pointer is in the Caption pane's bottom quarter, where
    /// the ⋯ button for typed text shows.
    @State private var nearTyping = false
    /// The unfinished words, and when each last changed (Highlight changes).
    @State private var marks = ChangedWords()
    /// When the unfinished text last changed: highlights fade after it.
    @State private var lastChange = Date.distantPast
    private let space = "captions"

    /// A finished sentence and, once ready, its translation: in parts, if it
    /// was split at a comma as it was spoken.
    private struct Row {
        struct Part {
            var id: UUID?
            let source: String
            let translation: String?
        }

        var parts: [Part]
        /// The first of a new participation: a line over it.
        var begins = false
        /// What the context that starts with it is: an icon at the Caption
        /// side's right.
        var kind: ParticipationKind?
        var source: String { parts.map(\.source).joined(separator: " ") }
        /// Who it is: its first sentence (the sample's, by its text).
        var key: String { parts.first.map { $0.id?.uuidString ?? $0.source } ?? "" }
        var translation: String? {
            let ready = parts.compactMap(\.translation)
            return ready.isEmpty ? nil : ready.joined(separator: " ")
        }
    }

    /// The gear's popover open on an empty card: sample text (Genesis 1, its
    /// last two sentences unfinished), so its settings show as they change.
    private var previewing: Bool { configuring && session.lines.isEmpty && session.pending.isEmpty }
    /// The most sentences laid out: the newest. Every one shown is measured
    /// and laid out again on each update, so with hundreds the window stalls.
    static let shownSentences = 100

    private var rows: [Row] {
        guard previewing else {
            var rows: [Row] = [], goesOn = false
            for line in session.lines.suffix(Self.shownSentences) {
                let part = Row.Part(id: line.id, source: line.source, translation: line.translation)
                if goesOn { rows[rows.count - 1].parts.append(part) } else { rows.append(Row(parts: [part], begins: line.begins && !rows.isEmpty,
                                                            kind: line.kind)) }
                goesOn = line.continues
            }
            return rows
        }
        return zip(SampleText.sentences, SampleText.english).dropLast(2).map {
            Row(parts: [.init(source: $0, translation: $1)])
        }
    }
    /// Sentences not final yet, each its own paragraph, under the rule.
    private var pending: [String] { previewing ? Array(SampleText.sentences.suffix(2)) : session.pending }

    var body: some View {
        let rows = rows, pending = pending
        let captionOn = session.isOn(.caption) || previewing || typing
        let translateOn = session.isOn(.translate) || previewing
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    header(.caption, spoken.name)
                    header(.translate, Language.target(of: translator, chosen: target).name)
                }
                // Takes the space it's offered without measuring the text in
                // it: the window asks the size of its content on every
                // update, and measuring up to 100 sentences each time kept
                // the main thread busy (and the translations late) on an M1.
                FillSpace {
                    ScrollViewReader { reader in
                        ScrollView {
                            VStack(alignment: .leading, spacing: spacing) {
                                if perLine {
                                    // Each row by its first sentence: once the oldest leave, the
                                    // others keep theirs, and aren't measured again.
                                    ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
                                        pair(HStack(alignment: .top, spacing: 8) {
                                                 said(row).frame(maxWidth: .infinity, alignment: .leading)
                                                 if let kind = row.kind {
                                                     Image(systemName: kind.symbol)
                                                         .font(.system(size: 13))
                                                         .padding(.top, 2)
                                                         .help(kind.name)
                                                         .accessibilityLabel(kind.name)
                                                 }
                                             }, translated(row), captionOn, translateOn)
                                            // In the space between the rows: it takes none.
                                            .overlay(alignment: .top) {
                                                if row.begins { NewContextRule().offset(y: -spacing / 2) }
                                            }
                                            .offset(y: glide + (index >= liftFrom ? lift : 0))
                                            // Under the pointer: a band across both
                                            // columns, the sentence and its translation.
                                            .background {
                                                if hovered == index {
                                                    Color.primary.opacity(0.07).padding(.vertical, -3)
                                                }
                                            }
                                            .onHover { inside in
                                                if inside { hovered = index } else if hovered == index { hovered = nil }
                                            }
                                    }
                                } else if !rows.isEmpty {
                                    pair(rows.enumerated().reduce(Text("")) { text, item in
                                             text + Text(gap(item.element, first: item.offset == 0))
                                                 + (item.element.kind.map { Text(Image(systemName: $0.symbol)) + Text(" ") } ?? Text(""))
                                                 + said(item.element)
                                         },
                                         rows.filter { $0.translation != nil }.enumerated().reduce(Text("")) { text, item in
                                             text + Text(gap(item.element, first: item.offset == 0)) + translated(item.element)
                                         },
                                         captionOn, translateOn)
                                }
                                // The rule closes the final captions, when unfinished ones show.
                                if showPending && !rows.isEmpty {
                                    // A line drawn, not a Divider: in the row's HStack that stands upright.
                                    pair(Rectangle().fill(.separator).frame(height: 1),
                                         Rectangle().fill(.separator).frame(height: 1),
                                         captionOn, translateOn)
                                        .offset(y: glide + ruleGlide)
                                        .opacity(ruleOpacity)
                                }
                                if showPending {
                                    // The bottom quarter is the unfinished text's,
                                    // even while there's less of it: it grows there
                                    // without moving the text above, and at the end
                                    // the rule rests at three quarters down.
                                    // Redrawn while a highlight fades, still otherwise.
                                    TimelineView(.animation(paused: !glowing)) { timeline in
                                        VStack(alignment: .leading, spacing: spacing) {
                                            if perLine {
                                                let starts = wordStarts(pending)
                                                ForEach(Array(pending.enumerated()), id: \.offset) { index, text in
                                                    // An empty cell of no height: a bare Color.clear
                                                    // would stretch into the reserved quarter.
                                                    pair(unfinished(text, from: starts[index], at: timeline.date),
                                                         Color.clear.frame(height: 0), captionOn, translateOn)
                                                        .background {
                                                            GeometryReader {
                                                                Color.clear.preference(key: PendingHeights.self,
                                                                                       value: [text: $0.size.height])
                                                            }
                                                        }
                                                }
                                            } else if !pending.isEmpty {
                                                pair(unfinished(pending.joined(separator: " "), from: 0, at: timeline.date),
                                                     Color.clear.frame(height: 0), captionOn, translateOn)
                                            }
                                        }
                                    }
                                    .frame(minHeight: reserved, alignment: .top)
                                    .offset(y: glide + pendingGlide)
                                }
                                Color.clear.frame(height: 1).id("end")
                            }
                            .font(PaneFont.font(trying ?? font, size: size))
                            // All of it faded, finished or not: the sentence being
                            // spoken will be the bright one.
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background {
                                GeometryReader { content in
                                    Color.clear.preference(key: ScrollPlace.self,
                                                           value: content.frame(in: .named(space)))
                                }
                            }
                            .background(SmallScroller())
                        }
                        .coordinateSpace(name: space)
                        .background { GeometryReader { Color.clear.preference(key: ViewportHeight.self, value: $0.size.height) } }
                        .onPreferenceChange(ViewportHeight.self) { viewport = $0 }
                        .onPreferenceChange(PendingHeights.self) { heights in
                            if pendingHeights.count > 40 { pendingHeights = [:] }
                            pendingHeights.merge(heights) { $1 }
                        }
                        .onPreferenceChange(ScrollPlace.self) { place in
                            contentHeight = place.height
                            // Only a scroll (the user's, or ours to the end) moves the
                            // top of the text: new text alone doesn't change whether
                            // the card follows.
                            if place.minY != top {
                                top = place.minY
                                following = place.maxY <= viewport + 24
                            }
                        }
                        // All the sentences, not those shown: once the cap is
                        // reached, each new one still glides in (the oldest leaves).
                        .onChange(of: TextShape(rows: previewing ? rows.count : session.lines.count, pending: pending)) { old, new in
                            // A new session (cleared text) follows again.
                            if new.rows == 0 { following = true }
                            guard following else { return }
                            let added = min(new.rows - old.rows, rows.count)
                            if added > 0 { glideUp(finished: Array(rows.suffix(added)), of: rows.count - added) }
                            reader.scrollTo("end", anchor: .bottom)
                        }
                        .onChange(of: pending) { _, now in
                            let at = Date()
                            marks.update(now, at: at)
                            lastChange = at
                        }
                        // Still again once the last highlight has faded.
                        .task(id: lastChange) {
                            try? await Task.sleep(for: .seconds(ChangeGlow.lasts + 0.1))
                            if Date().timeIntervalSince(lastChange) >= ChangeGlow.lasts { lastChange = .distantPast }
                        }
                        .onChange(of: rows.last?.translation) { if following { reader.scrollTo("end", anchor: .bottom) } }
                        // The sample opens at its end, the unfinished sentences in
                        // view: a fresh scroll view, anchored at the bottom.
                        .defaultScrollAnchor(previewing ? .bottom : nil)
                        .id(previewing)
                        .onChange(of: previewing) { following = true }
                        .overlay(alignment: .bottomTrailing) {
                            if !following && !rows.isEmpty {
                                Button {
                                    following = true
                                    withAnimation(.snappy) { reader.scrollTo("end", anchor: .bottom) }
                                } label: {
                                    Label("Latest", systemImage: "arrow.down")
                                }
                                .glassButton()
                                .handCursor()
                                .help("Go to the newest text, and follow it again")
                                .padding(.trailing, 16)
                                .padding(4)
                                .transition(.opacity)
                            }
                        }
                        .animation(.snappy, value: following)
                    }
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 16)
            // The line between the columns, top to bottom.
            .background {
                HStack(spacing: 0) {
                    Color.clear
                    Divider()
                    Color.clear
                }
            }
            .overlay {
                HStack(spacing: 0) {
                    shade(.caption, on: captionOn, empty: rows.isEmpty && pending.isEmpty)
                    shade(.translate, on: translateOn, empty: rows.allSatisfy { $0.translation == nil })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Watched, not covered: the text under it still scrolls and
            // selects. (SwiftUI's hover never saw the pointer over the
            // scrolling text: an AppKit tracking area does.)
            .background {
                PointerWatch { at, size in
                    let near = at.map { $0.x < size.width / 2 && $0.y > size.height * 3 / 4 } ?? false
                    if near != nearTyping { nearTyping = near }
                }
            }
            // At the bottom centre of the Caption pane: opens and closes the
            // box to type in.
            .overlay(alignment: .bottom) {
                HStack(spacing: 0) {
                    Group {
                        if nearTyping {
                            Button { typing.toggle() } label: {
                                Image(systemName: "ellipsis")
                                    .foregroundStyle(typing ? Color.accentColor : .secondary)
                                    .frame(width: 28, height: 18)
                                    .background(.black.opacity(0.25), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.borderless)
                            .handCursor()
                            .help(typing ? "Close the box for typed text" : "Enter text to translate")
                            .accessibilityLabel("Typed text")
                            .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0).allowsHitTesting(false)
                }
                .padding(.bottom, 6)
                .animation(.easeOut(duration: 0.15), value: nearTyping)
            }
            // Under the Caption pane, the box to type in. It slides up from
            // the pane's bottom edge, not the window's: its own clipped
            // container is the edge it moves from.
            VStack(spacing: 0) {
                if typing {
                    HStack(spacing: 0) {
                        TypedCaption(typing: $typing).frame(maxWidth: .infinity)
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            // Full width even while empty: only its height grows, so the
            // box slides straight up, not in from the side too.
            .frame(maxWidth: .infinity)
            .clipped()
            // The card's footer, edge to edge.
            let consoles = consoles
            if !consoles.isEmpty {
                // Side by side, a line between each.
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 0) {
                        ForEach(Array(consoles.enumerated()), id: \.element) { index, stage in
                            if index > 0 { Divider() }
                            let engine = session.engines.chosen(stage.model)
                            EngineConsole(stage: stage, engine: engine?.name,
                                          lines: engine.flatMap { session.engines.consoles[$0.id] } ?? []) {
                                hideConsole(stage)
                            }
                        }
                    }
                    .frame(height: consoleHeight)
                }
                .background(.black.opacity(0.2))
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20,
                                                  style: .continuous))
                // The top edge drags to resize.
                .overlay(alignment: .top) {
                    Color.clear
                        .frame(height: 8)
                        .contentShape(Rectangle())
                        .offset(y: -4)
                        .onHover { inside in
                            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { drag in
                                    let from = dragFrom ?? consoleHeight
                                    dragFrom = from
                                    consoleHeight = min(max(from - drag.translation.height, 60), 600)
                                }
                                .onEnded { _ in dragFrom = nil }
                        )
                        .help("Drag to resize the consoles")
                }
            }
        }
        .glassCard()
        .animation(.snappy, value: typing)
        .animation(.snappy, value: captionOn)
        .animation(.snappy, value: translateOn)
    }

    /// The bottom quarter, kept for the unfinished text.
    private var reserved: CGFloat { max(viewport / 4 - spacing, 0) }

    /// Sentences just finished: everything is shown where it was and glides
    /// to its place over 0.2s. Once the rule rests three quarters down, the
    /// text rises past the still rule; before, the finished sentences rise
    /// into place above it and the rule moves down below them.
    private func glideUp(finished: [Row], of rowsBefore: Int) {
        let heights = finished.compactMap { pendingHeights[$0.source] }
        guard perLine, showPending, !previewing, heights.count == finished.count else { return }
        // The text rises by the finished sentences; they, by the rule as well.
        let rise = heights.reduce(0, +) + spacing * CGFloat(heights.count)
        // The text is laid out anew by now: how much taller it was made says
        // how far it scrolled up, if it fills the card.
        func block(_ heights: [CGFloat]) -> CGFloat {
            let tall = heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0))
            return max(reserved, tall)
        }
        let stillPending = pending.map { pendingHeights[$0] ?? 0 }
        let before = contentHeight - rise - block(stillPending) + block(heights + stillPending)
            // The first sentence brings the rule.
            - (rowsBefore == 0 ? 1 + spacing : 0)
        let scrolled = max(contentHeight - viewport, 0) - max(before - viewport, 0)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            glide = scrolled
            liftFrom = rowsBefore
            // Below the rule they were, past it as well; the first had none.
            lift = rowsBefore > 0 ? 1 + spacing : 0
            // The first sentence brings the rule: it fades in where it rests.
            ruleGlide = rowsBefore > 0 ? -rise : -scrolled
            ruleOpacity = rowsBefore > 0 ? 1 : 0
            pendingGlide = rowsBefore > 0 ? 0 : -(1 + spacing)
        }
        Task { @MainActor in
            withAnimation(.easeInOut(duration: ChangeGlow.glides)) {
                glide = 0
                lift = 0
                ruleGlide = 0
                pendingGlide = 0
                ruleOpacity = 1
            }
        }
    }

    /// A highlight is fading somewhere in the unfinished text.
    private var glowing: Bool {
        highlight && !previewing && Date().timeIntervalSince(lastChange) < ChangeGlow.lasts
    }

    /// Where each unfinished sentence's words start among all of theirs.
    private func wordStarts(_ sentences: [String]) -> [Int] {
        var starts: [Int] = [], at = 0
        for sentence in sentences {
            starts.append(at)
            at += ChangedWords.words(sentence).count
        }
        return starts
    }

    /// Unfinished text, its words just rewritten on a faint highlight when
    /// Highlight changes is on.
    private func unfinished(_ text: String, from start: Int, at now: Date) -> Text {
        let words = ChangedWords.words(text)
        guard highlight, !previewing, start + words.count <= marks.words.count,
              Array(marks.words[start..<start + words.count]) == words else { return Text(text) }
        var marked = AttributedString()
        for (offset, word) in words.enumerated() {
            let strength = ChangeGlow.strength(since: marks.changed[start + offset], at: now)
            var piece = AttributedString(word)
            if strength > 0 { piece.backgroundColor = ChangeGlow.color.opacity(strength) }
            marked += piece
            if offset < words.count - 1 {
                // The space between two marked words is marked too: one band.
                let next = ChangeGlow.strength(since: marks.changed[start + offset + 1], at: now)
                var space = AttributedString(" ")
                if min(strength, next) > 0 { space.backgroundColor = ChangeGlow.color.opacity(min(strength, next)) }
                marked += space
            }
        }
        return Text(marked)
    }

    /// Caption's engine: the languages it hears.
    private var recognizer: EnginePackage? { session.engines.chosen(.recognition) }
    /// Translate's engine: the languages it translates into.
    private var translator: EnginePackage? { session.engines.chosen(.translation) }
    /// Voice's engine: the languages it speaks.
    private var voiceEngine: EnginePackage? { session.engines.chosen(.voice) }
    private var voiceOn: Bool { session.isOn(.voice) }

    /// The language spoken: the one chosen, if Caption's engine hears it.
    private var spoken: Language { Language.spoken(by: recognizer, chosen: speech) }

    private func header(_ stage: Stage, _ language: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: stage.symbol).foregroundStyle(.secondary)
            if stage == .caption, let heard = recognizer?.languages, heard.count > 1 {
                // The language spoken, of those the engine hears: it tells
                // Translate what it translates from, from the next sentence.
                Menu {
                    Picker("Spoken language", selection: Binding(get: { spoken.tag }, set: { speech = $0 })) {
                        ForEach(heard.map(Language.any).sorted { $0.name < $1.name }) { Text($0.name).tag($0.tag) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    (Text(language).font(.headline) + Text(" ")
                        + Text(Image(systemName: "chevron.up.chevron.down")).font(.caption2.weight(.semibold)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .handCursor()
                .help("The language spoken")
                .accessibilityLabel("Spoken language")
            } else if stage == .translate {
                // The language translated into: a change applies from the next sentence.
                // A menu, not a pop-up: its title bold like the caption's language.
                Menu {
                    // The translator's languages; those Voice can't speak
                    // after them, and not chosen while Voice runs.
                    let languages = Language.targets(of: translator)
                    let speaks = { (language: Language) in
                        voiceEngine?.languages.contains(language.tag) == true
                    }
                    let chosen = Binding(get: { Language.target(of: translator, chosen: target).tag },
                                         set: { target = $0 })
                    if let voiceEngine {
                        Section("\(voiceEngine.name) speaks") {
                            Picker("Translate into", selection: chosen) {
                                ForEach(languages.filter(speaks)) { Text($0.name).tag($0.tag) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                        Section(voiceOn ? "\(voiceEngine.name) doesn't speak: stop Voice to choose"
                                        : "\(voiceEngine.name) doesn't speak") {
                            Picker("Translate into, not spoken", selection: chosen) {
                                ForEach(languages.filter { !speaks($0) }) { Text($0.name).tag($0.tag) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                            .disabled(voiceOn)
                        }
                    } else {
                        Picker("Translate into", selection: chosen) {
                            ForEach(languages) { Text($0.name).tag($0.tag) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                } label: {
                    // One text: the menu puts a separate image first.
                    (Text(language).font(.headline) + Text(" ")
                        + Text(Image(systemName: "chevron.up.chevron.down")).font(.caption2.weight(.semibold)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .handCursor()
                .help("The language the translation is in")
                .accessibilityLabel("Translate into")
            } else {
                Text(language).font(.headline)
            }
            Spacer()
            if stage == .translate { VoicePicker() }
            // The panes' settings, at the card's top right.
            if stage == .caption {
                Button { configuring.toggle() } label: {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .handCursor()
                .help("How the panes show their text")
                .accessibilityLabel("Pane settings")
                .popover(isPresented: $configuring, arrowEdge: .bottom) {
                    PaneSettings(font: $font, trying: $trying, size: $size, spacing: $spacing, perLine: $perLine,
                                 showPending: $showPending, highlight: $highlight)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }

    /// The sentence whose translation is being heard: white, both its sides.
    private func spoken(_ text: String, _ part: Row.Part) -> Text {
        part.id != nil && part.id == session.speaking ? Text(text).foregroundColor(.white) : Text(text)
    }

    /// Before a row in flowing text: a new participation is a new paragraph.
    private func gap(_ row: Row, first: Bool) -> String { first ? "" : row.begins ? "\n\n" : " " }

    private func said(_ row: Row) -> Text {
        joined(row.parts.map { spoken($0.source, $0) })
    }

    private func translated(_ row: Row) -> Text {
        joined(row.parts.compactMap { part in part.translation.map { spoken($0, part) } })
    }

    private func joined(_ texts: [Text]) -> Text {
        texts.dropFirst().reduce(texts.first ?? Text("")) { $0 + Text(" ") + $1 }
    }

    /// A line of the card: the Russian at the left, the English at the right,
    /// both from the same top. Stopped: kept, faded under "stopped".
    private func pair(_ left: some View, _ right: some View, _ leftOn: Bool, _ rightOn: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            left
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .opacity(leftOn ? 1 : 0.25)
            right
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .opacity(rightOn ? 1 : 0.25)
        }
    }

    /// Over a column: "stopped", or what shows before any text.
    @ViewBuilder private func shade(_ stage: Stage, on: Bool, empty: Bool) -> some View {
        Group {
            if !on {
                PausedOverlay(stage: stage)
            } else if empty {
                Text(session.listening ? "Listening…" : stage == .caption && typing ? "Typed sentences appear here"
                     : typing ? "Translations appear here" : "Start Caption, or type text with the ⋯ button")
                    .foregroundStyle(.tertiary)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

/// The box Russian is typed in, under the Caption pane (its ⋯ button): its
/// sentences go where spoken ones do, translated and spoken.
private struct TypedCaption: View {
    @Environment(Session.self) private var session
    @Binding var typing: Bool
    @State private var text = ""
    @State private var focused = false

    var body: some View {
        let why = session.whyNotTyped
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            // AppKit's text view, not SwiftUI's TextEditor: that one never
            // drew its selection (⌘A selected, unseen).
            TypingField(text: $text, focused: $focused) { typing = false }
                .frame(height: 72)
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
                .background(.black.opacity(0.2), in: shape)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Enter text to translate")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 11)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(shape.strokeBorder(focused ? Color.accentColor : Color(nsColor: .separatorColor),
                                            lineWidth: focused ? 2 : 1))
            HStack(spacing: 8) {
                if let why {
                    Label(why, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(session.isOn(.translate) ? "⌘↩ translates, Esc closes"
                         : "Translate starts on the first one. ⌘↩ translates, Esc closes")
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Button("Close") { typing = false }
                    .glassButton()
                    .help("Stop typing (Esc)")
                Button("Translate") { submit() }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(empty || why != nil)
                    .help(why ?? (session.isOn(.voice) ? "Translate it, and speak the translation (⌘↩)"
                                  : "Translate it (⌘↩)"))
            }
            .font(.callout)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .onAppear { focused = true }
    }

    private func submit() {
        guard session.whyNotTyped == nil else { return }
        session.type(text)
        text = ""
        focused = true
    }
}

/// Plain text to type in, with no background or scroller of its own;
/// `focused` follows it and, set, puts the cursor in it; Esc calls `escape`.
private struct TypingField: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let escape: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        // TextKit 1, which draws the selection however it is made.
        let view = Field(usingTextLayoutManager: false)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.font = .systemFont(ofSize: 15)
        view.textColor = .labelColor
        view.insertionPointColor = .labelColor
        view.textContainerInset = .zero
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? Field else { return }
        context.coordinator.parent = self
        view.focusChanged = { has in if focused != has { focused = has } }
        view.escape = escape
        if view.string != text { view.string = text }
        if focused, view.window?.firstResponder !== view {
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TypingField?

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent?.text = view.string
        }
    }

    final class Field: NSTextView {
        var focusChanged: ((Bool) -> Void)?
        var escape: (() -> Void)?

        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became { focusChanged?(true) }
            return became
        }

        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned { focusChanged?(false) }
            return resigned
        }

        override func cancelOperation(_ sender: Any?) { escape?() }
    }
}

/// A number field with its icon inside at the left: the text has its own room
/// after the icon, so what's typed never runs under it. Three digits at most;
/// up and down arrows, and the scroll wheel over it, step the value.
private struct IconNumberField: View {
    let symbol: String
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var hovering = false
    /// This trackpad swipe has stepped already.
    @State private var swiped = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .help(label)
            TextField(label, text: $text)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onChange(of: text) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(3))
                    if digits != new { text = digits; return }
                    // Kept while typed out of range ("1" on the way to "12"),
                    // fitted to it once done.
                    if let typed = Double(digits), range.contains(typed) { value = typed }
                }
                .onSubmit(settle)
                .onChange(of: focused) { if !focused { settle() } }
                .onKeyPress(.upArrow) { step(1); return .handled }
                .onKeyPress(.downArrow) { step(-1); return .handled }
                .accessibilityLabel(label)
        }
        .padding(.horizontal, 6)
        .frame(width: 62, height: 22)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor)))
        .overlay {
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(focused ? Color.accentColor : Color(nsColor: .separatorColor),
                              lineWidth: focused ? 2 : 1)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onHover { hovering = $0 }
        .onAppear {
            text = shown(value)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                guard hovering else { return event }
                scroll(event)
                return nil
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        // The stepper, the wheel, the arrows: the field shows what they set.
        .onChange(of: value) { _, new in
            if Double(text) != new { text = shown(new) }
        }
    }

    private func shown(_ number: Double) -> String { String(Int(number.rounded())) }

    private func settle() {
        let typed = Double(text) ?? value
        value = min(max(typed.rounded(), range.lowerBound), range.upperBound)
        text = shown(value)
    }

    private func step(_ by: Double) {
        value = min(max(value.rounded() + by, range.lowerBound), range.upperBound)
        text = shown(value)
    }

    /// One step a scroll: a wheel's notch, or a trackpad swipe (its glide
    /// after the fingers lift adds nothing). Away from you is up, whichever
    /// way scrolling is set.
    private func scroll(_ event: NSEvent) {
        var dy = event.scrollingDeltaY
        if event.isDirectionInvertedFromDevice { dy = -dy }
        if event.phase.isEmpty && event.momentumPhase.isEmpty {
            // A wheel: each notch is an event of its own.
            if dy != 0 { step(dy > 0 ? 1 : -1) }
            return
        }
        if event.phase.contains(.began) { swiped = false }
        guard !event.phase.isEmpty, !swiped, dy != 0 else { return }
        swiped = true
        step(dy > 0 ? 1 : -1)
    }
}

/// A tip beside the open font menu, at the pointer's height: shown at once,
/// unlike a tooltip, and in the warning's amber.
@MainActor private final class FontTip {
    static let shared = FontTip()
    private var panel: NSPanel?
    private var host: NSHostingView<Tip>?

    private struct Tip: View {
        let text: String
        var body: some View {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.appAmber, in: RoundedRectangle(cornerRadius: 7))
                .fixedSize()
        }
    }

    func show(_ text: String) {
        let panel = panel ?? make()
        host?.rootView = Tip(text: text)
        let size = host?.fittingSize ?? .zero
        let pointer = NSEvent.mouseLocation
        // Right of the menu when it can be found, else right of the pointer.
        let x = (menuFrame(around: pointer)?.maxX ?? pointer.x + 12) + 6
        panel.setFrame(NSRect(x: x, y: pointer.y - size.height / 2,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        // Over the menu.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
        let host = NSHostingView(rootView: Tip(text: ""))
        panel.contentView = host
        self.panel = panel
        self.host = host
        return panel
    }

    /// The open menu's frame, in screen points (origin bottom left): this
    /// app's pop-up-menu-level window under the pointer.
    private func menuFrame(around pointer: NSPoint) -> NSRect? {
        guard let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]],
              let screenTop = NSScreen.screens.first?.frame.maxY else { return nil }
        let pid = Int(ProcessInfo.processInfo.processIdentifier)
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        for info in infos where info[kCGWindowOwnerPID as String] as? Int == pid
            && info[kCGWindowLayer as String] as? Int == level {
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
            let frame = NSRect(x: rect.minX, y: screenTop - rect.maxY, width: rect.width, height: rect.height)
            if frame.minY <= pointer.y && pointer.y <= frame.maxY { return frame }
        }
        return nil
    }
}

/// Makes the enclosing scroll view's scroll bar the small, thinner kind, and
/// floating over the text rather than beside it, so a row's hover band runs
/// to the card's edge: set on AppKit's scroller, as SwiftUI has no say in it.
private struct SmallScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        // In the scroll view only once it's in the window.
        DispatchQueue.main.async {
            guard let scrollView = view.enclosingScrollView else { return }
            if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
            if let scroller = scrollView.verticalScroller, scroller.controlSize != .small {
                scroller.controlSize = .small
            }
        }
    }
}

/// What of the caption text changed: a finished sentence, or unfinished text.
private struct TextShape: Equatable {
    let rows: Int
    let pending: [String]
}

/// The highlight behind rewritten words: shown at once, held half a second, then
/// fading out over half a second.
private enum ChangeGlow {
    static let holds = 0.5, fades = 0.5
    /// A finished sentence's glide up past the rule.
    static let glides = 0.2
    static var lasts: Double { holds + fades }
    static let color = Color.yellow
    /// Its strongest: faint.
    static let peak = 0.28

    static func strength(since changed: Date, at now: Date) -> Double {
        let age = now.timeIntervalSince(changed)
        if age < 0 || age >= lasts { return 0 }
        if age < holds { return peak }
        return peak * (1 - (age - holds) / fades)
    }
}

/// The settings keys of a pane: "pane.caption.size" and so on.
private struct PaneKey {
    let font, size, spacing, perLine, highlight: String
    init(_ stage: Stage) {
        let base = "pane.\(stage.rawValue.lowercased())."
        font = base + "font"
        size = base + "size"
        spacing = base + "spacing"
        perLine = base + "perLine"
        highlight = base + "highlightChanges"
    }
}

/// A pane's typeface: the system's four designs, or any installed family by
/// name.
private enum PaneFont: String, CaseIterable {
    case system, rounded, serif, monospaced

    var title: String {
        switch self {
        case .system: "System"
        case .rounded: "Rounded"
        case .serif: "Serif"
        case .monospaced: "Monospaced"
        }
    }

    static func font(_ name: String, size: Double) -> Font {
        switch PaneFont(rawValue: name) {
        case .system: .system(size: size)
        case .rounded: .system(size: size, design: .rounded)
        case .serif: .system(size: size, design: .serif)
        case .monospaced: .system(size: size, design: .monospaced)
        case nil: .custom(name, size: size)
        }
    }

}

/// The installed font families, listed once, off the main thread, at launch:
/// listing them takes a moment, which opening the gear's popover mustn't.
@MainActor @Observable
final class FontList {
    static let shared = FontList()

    nonisolated private static let cyrillic = CharacterSet(
        charactersIn: "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюя")

    /// Nil when the family has every Cyrillic letter, else the family macOS
    /// substitutes for them.
    nonisolated static func cyrillicSubstitute(_ family: String) -> String? {
        let descriptor = CTFontDescriptorCreateWithAttributes(
            [kCTFontFamilyNameAttribute: family] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        if (CTFontCopyCharacterSet(font) as CharacterSet).isSuperset(of: cyrillic) { return nil }
        let sample = "Бог" as CFString
        let used = CTFontCreateForString(font, sample, CFRange(location: 0, length: CFStringGetLength(sample)))
        return CTFontCopyFamilyName(used) as String
    }
    private(set) var families: [String] = []
    /// Families with no Cyrillic letters, and the family macOS draws Russian
    /// in for each instead.
    private(set) var noCyrillic: [String: String] = [:]
    private var loading = false

    func load() {
        guard !loading else { return }
        loading = true
        Task {
            let (families, noCyrillic) = await Task.detached(priority: .utility) {
                let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }
                var noCyrillic: [String: String] = [:]
                for family in families {
                    if let substitute = FontList.cyrillicSubstitute(family) { noCyrillic[family] = substitute }
                }
                return (families, noCyrillic)
            }.value
            self.families = families
            self.noCyrillic = noCyrillic
        }
    }
}

/// A pop-up of the pane fonts: the system's designs, then every installed
/// family. Only the designs and the chosen font are in its menu until it
/// opens; the families are added then, as AppKit asks for them.
private struct FontPopUp: NSViewRepresentable {
    @Binding var selection: String
    /// The family under the pointer while the menu is open, else nil.
    @Binding var highlighted: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.chose(_:))
        button.menu?.delegate = context.coordinator
        context.coordinator.button = button
        // As wide as it's given, whatever names its menu holds: filled with
        // every family when it opens, it would grow to the longest.
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        (button.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
        button.setAccessibilityLabel("Font")
        context.coordinator.fill(button.menu!, all: false)
        button.select(button.menu!.items.first { $0.representedObject as? String == selection })
        return button
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView button: NSPopUpButton,
                      context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 160, height: button.intrinsicContentSize.height)
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        if button.selectedItem?.representedObject as? String != selection {
            context.coordinator.fill(button.menu!, all: false)
            button.select(button.menu!.items.first { $0.representedObject as? String == selection })
        }
    }

    @MainActor final class Coordinator: NSObject, NSMenuDelegate {
        var parent: FontPopUp
        weak var button: NSPopUpButton?
        init(_ parent: FontPopUp) { self.parent = parent }

        /// The designs, a line, then every family (`all`) or only the chosen one.
        func fill(_ menu: NSMenu, all: Bool) {
            menu.removeAllItems()
            for design in PaneFont.allCases { menu.addItem(item(design.title, design.rawValue)) }
            menu.addItem(.separator())
            let families = all ? FontList.shared.families
                : (PaneFont(rawValue: parent.selection) == nil ? [parent.selection] : [])
            for family in families { menu.addItem(item(family, family)) }
        }

        private func item(_ title: String, _ value: String) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = value
            if FontList.shared.noCyrillic[value] != nil { item.image = Self.warning }
            return item
        }

        private static let warning: NSImage? = {
            let amber = NSColor(red: 0xC3 / 255, green: 0x7D / 255, blue: 0x1F / 255, alpha: 1)
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [amber]))
            return NSImage(systemSymbolName: "exclamationmark.triangle.fill",
                           accessibilityDescription: "No Cyrillic")?
                .withSymbolConfiguration(config)
        }()

        // The pane tries each font the pointer passes, back to the chosen one
        // when the menu closes.
        // A font with no Cyrillic says so beside the menu at once.
        func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
            guard let value = item?.representedObject as? String else { return FontTip.shared.hide() }
            parent.highlighted = value
            if let substitute = FontList.shared.noCyrillic[value] {
                FontTip.shared.show("No Cyrillic: substituted with \(substitute)")
            } else {
                FontTip.shared.hide()
            }
        }

        func menuDidClose(_ menu: NSMenu) {
            parent.highlighted = nil
            FontTip.shared.hide()
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard menu.items.count < PaneFont.allCases.count + 1 + FontList.shared.families.count else { return }
            fill(menu, all: true)
            button?.select(menu.items.first { $0.representedObject as? String == parent.selection })
        }

        @objc func chose(_ sender: NSPopUpButton) {
            if let value = sender.selectedItem?.representedObject as? String { parent.selection = value }
        }
    }
}

/// A person with a + where the speaking person's waves would be: Clone Voice.
private struct CloneVoiceIcon: View {
    var body: some View {
        HStack(alignment: .top, spacing: -3) {
            Image(systemName: "person")
            Image(systemName: "plus")
                .font(.system(size: 9, weight: .semibold))
                // Its top level with the top of the head.
                .offset(y: -1.5)
        }
    }
}

/// The voice Voice speaks in, at the translation's top right.
private struct VoicePicker: View {
    @Environment(Session.self) private var session
    @AppStorage(SettingKey.voice) private var voice = SettingKey.standardVoice
    @Environment(Navigation.self) private var navigation
    @State private var choosing = false

    var body: some View {
        let library = session.engines.voices
        HStack(spacing: 4) {
            // While Voice's audio plays: pause, which stops Voice once the
            // sentence being spoken has played.
            if session.isOn(.voice) && (session.voicePlaying || session.voiceEnding) {
                Button { session.finishVoicing() } label: {
                    Image(systemName: "pause.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(session.voiceEnding ? Color.appAmber : .secondary)
                .disabled(session.voiceEnding)
                .handCursor()
                .help(session.voiceEnding ? "Voice stops after this sentence"
                      : "Stop Voice after the sentence being spoken")
                .accessibilityLabel("Pause Voice")
                .padding(.trailing, 4)
            }
            // Clone Voice, as in Settings: the voice of whoever Caption hears.
            Button { navigation.cloning = .live } label: { CloneVoiceIcon() }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .handCursor()
            .help("Clone the voice of whoever Caption hears")
            .accessibilityLabel("Clone voice")
            .padding(.trailing, 4)
            // A voice deleted in Settings: the first there is shows, as Voice speaks in it.
            Button { choosing.toggle() } label: {
                HStack(spacing: 3) {
                    Text(library.chosen(voice)?.name ?? "No voices")
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .handCursor()
            .accessibilityLabel("Voice")
            .accessibilityValue(library.chosen(voice)?.name ?? "No voices")
            .popover(isPresented: $choosing, arrowEdge: .bottom) { list }
            .help("The voice Voice speaks the translation in")
        }
        .onChange(of: voice) { session.voiceChanged() }
    }

    /// Each voice to choose; those the user added, to delete with their ✕.
    private var list: some View {
        let library = session.engines.voices
        let chosen = library.chosen(voice)?.id
        return VStack(alignment: .leading, spacing: 2) {
            Text("Voice").font(.headline)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            ForEach(library.voices) { item in
                if item.id == library.voices.first(where: { !$0.builtIn })?.id {
                    Divider().padding(.vertical, 3)
                }
                VoiceChoice(name: item.name, chosen: item.id == chosen,
                            delete: item.builtIn ? nil : { remove(item) }) {
                    voice = item.id
                    choosing = false
                }
            }
            if library.voices.isEmpty {
                Text("No voices").foregroundStyle(.secondary).padding(8)
            }
        }
        .padding(10)
        .frame(width: 260)
    }

    private func remove(_ item: ClonedVoice) {
        session.engines.voices.delete(item)
        // The voice chosen may have been it: Voice speaks in the next one there is.
        session.voiceChanged()
    }
}

/// A voice in the voice picker's list: chosen with a click. One the user
/// added has a ✕, which asks once more (Delete) before deleting it.
private struct VoiceChoice: View {
    let name: String
    let chosen: Bool
    let delete: (() -> Void)?
    let choose: () -> Void
    @State private var hovered = false
    @State private var asking = false

    var body: some View {
        HStack(spacing: 6) {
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .handCursor()
            .accessibilityAddTraits(chosen ? .isSelected : [])
            if let delete {
                if asking {
                    Button("Delete", role: .destructive) { delete() }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.red)
                        .handCursor()
                } else {
                    Button { asking = true } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .handCursor()
                    .help("Delete \(name)")
                    .accessibilityLabel("Delete \(name)")
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(hovered ? Color.neutral.opacity(0.25) : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { hovered = $0; if !$0 { asking = false } }
    }
}

/// The gear's popover: how the panes set their text.
private struct PaneSettings: View {
    @Binding var font: String
    @Binding var trying: String?
    @Binding var size: Double
    @Binding var spacing: Double
    @Binding var perLine: Bool
    @Binding var showPending: Bool
    @Binding var highlight: Bool

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow {
                // One cell across both columns: everything from the left.
                HStack(spacing: 6) {
                    // AppKit's pop-up, its long list of fonts made only when
                    // it opens: built up front, it held up the popover.
                    FontPopUp(selection: $font, highlighted: $trying)
                        .frame(width: 160, alignment: .leading)
                    number("textformat.size", "Font size in pixels", $size, 8 ... 96)
                        .padding(.leading, 6)
                    number("arrow.up.and.down.text.horizontal", "Space between paragraphs in pixels",
                           $spacing, 0 ... 48)
                        .padding(.leading, 6)
                    Spacer(minLength: 0)
                }
                .gridCellColumns(2)
            }
            Divider().gridCellColumns(2)
            GridRow {
                Text("Captions").font(.headline).gridCellColumns(2)
            }
            row("1 sentence per line", $perLine)
            row("Show unfinished captions", $showPending)
            row("Highlight changes", $highlight)
        }
        .padding(16)
        // A set width, so nothing chosen in it resizes it; as tall as it needs.
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A number in pixels, its icon inside the field: a field and a stepper.
    private func number(_ symbol: String, _ label: String, _ value: Binding<Double>,
                        _ range: ClosedRange<Double>) -> some View {
        HStack(spacing: 4) {
            IconNumberField(symbol: symbol, label: label, value: value, range: range)
            Stepper(label, value: value, in: range, step: 1).labelsHidden()
        }
    }

    private func row(_ title: String, _ isOn: Binding<Bool>, detail: String? = nil) -> some View {
        GridRow {
            // The switch first, at the left edge, then what it is.
            HStack(alignment: .top, spacing: 10) {
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(GreenSwitch())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .gridCellColumns(2)
        }
    }
}

/// The engine's output, newest at the bottom: a pane's footer, as wide as
/// the pane, its lower corners rounded with it.
private struct EngineConsole: View {
    let stage: Stage
    let engine: String?
    let lines: [String]
    /// Hides this console (its switch in the pane's settings).
    let close: () -> Void
    /// Just copied: a tick in place of the copy icon for a moment.
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Whose output: the stage, and its engine.
            HStack(spacing: 6) {
                Image(systemName: stage.symbol)
                Text([stage.rawValue, engine].compactMap { $0 }.joined(separator: " · "))
                Spacer()
                // All of the output, to paste elsewhere.
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .frame(width: 14, height: 14)
                        .padding(4)
                        .contentShape(Rectangle())
                        .handCursor(enabled: !lines.isEmpty)
                }
                .buttonStyle(.borderless)
                .padding(-4)
                .handCursor()
                .disabled(lines.isEmpty)
                // "Copied", beside the icon, for a moment (above, the
                // console's rounded clip would cut it off).
                .overlay(alignment: .trailing) {
                    if copied {
                        Text("Copied")
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.12)))
                            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                            .fixedSize()
                            .offset(x: -24)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: copied)
                .help("Copy the output")
                .accessibilityLabel("Copy \(stage.rawValue) console output")
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
                Button(action: close) {
                    Image(systemName: "xmark")
                        .frame(width: 14, height: 14)
                        .padding(4)
                        .contentShape(Rectangle())
                        .handCursor()
                }
                .buttonStyle(.borderless)
                .padding(-4)
                .handCursor()
                .help("Close the console")
                .accessibilityLabel("Close \(stage.rawValue) console")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        if lines.isEmpty {
                            Text("No engine output yet: it starts when the engine loads.")
                                .foregroundStyle(.tertiary)
                        }
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
                .onAppear { reader.scrollTo("end", anchor: .bottom) }
                .onChange(of: lines.count) { reader.scrollTo("end", anchor: .bottom) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(stage.rawValue) engine console")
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

/// The heights of the unfinished sentences, by their text.
private struct PendingHeights: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Where the pointer is over this view (top-left origin), with the view's
/// size; nil once it leaves. From a tracking area, which sees the pointer
/// whatever is on top; the view itself takes no clicks.
private struct PointerWatch: NSViewRepresentable {
    let moved: (CGPoint?, CGSize) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.moved = moved }

    final class Watcher: NSView {
        var moved: ((CGPoint?, CGSize) -> Void)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero,
                                           options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        override func mouseEntered(with event: NSEvent) { report(event) }
        override func mouseMoved(with event: NSEvent) { report(event) }
        override func mouseExited(with event: NSEvent) { moved?(nil, bounds.size) }

        private func report(_ event: NSEvent) {
            moved?(convert(event.locationInWindow, from: nil), bounds.size)
        }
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
        .transition(.opacity)
    }
}

/// The device a stage uses, chosen in a popover behind a small button, out of
/// the way until wanted. Refresh looks for devices again and leaves the popover
/// open; choosing a device closes it.
private struct DeviceMenu: View {
    @Environment(AudioDeviceList.self) private var devices
    let title: String
    let choices: [AudioDevice]
    let systemDefault: String?
    @Binding var selection: String
    @Binding var open: Bool
    @State private var hovering = false
    /// Turns the refresh arrow once per press, to show it was done.
    @State private var turns = 0.0

    var body: some View {
        Button { open.toggle() } label: { label }
        // Plain: a borderless button would dim the tile's symbol.
        .buttonStyle(.plain)
        .handCursor()
        .help("\(title): \(current)")
        .accessibilityLabel("\(title) device")
        .accessibilityValue(current)
        .popover(isPresented: $open, arrowEdge: .bottom) { list }
    }

    /// The device's name, brighter under the pointer or while open.
    private var label: some View {
        HStack(spacing: 3) {
            Image(systemName: title == "Input" ? "mic" : "speaker.wave.2")
            Text(current)
        }
            .font(.callout)
            .foregroundStyle(hovering || open ? .primary : .secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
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
        Self.name(selection: selection, choices: choices, systemDefault: systemDefault, plain: true)
    }

    private var defaultName: String { Self.defaultName(choices: choices, systemDefault: systemDefault) }

    /// The device in use, by name. Plain: the system default by its own name,
    /// without "System Default".
    static func name(selection: String, choices: [AudioDevice], systemDefault: String?,
                     plain: Bool = false) -> String {
        if selection.isEmpty {
            if plain, let name = choices.first(where: { $0.uid == systemDefault })?.name { return name }
            return defaultName(choices: choices, systemDefault: systemDefault)
        }
        return choices.first { $0.uid == selection }?.name ?? "Not connected"
    }

    static func defaultName(choices: [AudioDevice], systemDefault: String?) -> String {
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

private extension ParticipationKind {
    var symbol: String { self == .song ? "music.note" : "person.wave.2" }
    var name: String { self == .song ? "Song" : "Speech" }
}

/// Over the first sentence of a new participation: the translator's context
/// started over there.
private struct NewContextRule: View {
    var body: some View {
        Line()
            .stroke(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .frame(height: 1)
            .padding(.horizontal, 16)
            .help("The translator's context started over here")
            .accessibilityLabel("New context")
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
        }
    }
}

/// Beside Translate's Stop, for a translator given what was said before: the
/// next sentence starts without it.
private struct ResetContextButton: View {
    @Environment(Session.self) private var session
    @Environment(\.narrowStages) private var narrow
    @State private var hovering = false

    var body: some View {
        Button { session.resetContext() } label: {
            // How long the context goes back; under the pointer, what a click
            // does, in the same place, so the button keeps its width.
            let since = session.contextSince
            let resets = hovering && session.hasContext
            ZStack {
                TimelineView(.periodic(from: since ?? .now, by: 1)) { context in
                    Text(Self.time(since.map { context.date.timeIntervalSince($0) } ?? 0)).monospacedDigit()
                }
                .opacity(resets ? 0 : 1)
                Image(systemName: "arrow.counterclockwise").opacity(resets ? 1 : 0)
            }
            .frame(minWidth: narrow ? 24 : 34)
        }
        .buttonStyle(FilledButtonStyle(color: Color(white: 0.42), height: 38, compact: narrow))
        .disabled(!session.hasContext)
        .onHover { hovering = $0 }
        .fixedSize()
        .help(session.hasContext ? "Reset the context: what is said next is translated without what was said before"
              : "The next sentence is translated without those before it")
        .accessibilityLabel("Reset Context")
    }

    /// "45s", "1m 2s", "1h 5m".
    private static func time(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds))
        let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
        return hours > 0 ? "\(hours)h \(minutes)m" : minutes > 0 ? "\(minutes)m \(seconds % 60)s" : "\(seconds)s"
    }
}

/// A stage's Start and Stop: green and red, as hidbridge's devices have.
/// Each stage starts and stops on its own.
struct StageButton: View {
    @Environment(Session.self) private var session
    @Environment(\.narrowStages) private var narrow
    // Read so the button follows Demo mode being turned on in Settings.
    @AppStorage(SettingKey.demo) private var demo = false
    let stage: Stage

    var body: some View {
        let key = "⌥⌘\(Stage.allCases.firstIndex(of: stage)! + 1)"
        // As tall as the card's tile; never squeezed: in a narrow window the
        // names beside it give way.
        Group { button(key) }.fixedSize()
    }

    /// This stage's own engine loading, while it does.
    private var loading: Activity? {
        guard let package = session.engines.chosen(stage.model),
              let activity = session.engines.activity(package), activity.kind == .load, activity.running
        else { return nil }
        return activity
    }

    /// Started, but another engine loads first.
    private var waiting: Bool {
        session.engines.chosen(stage.model).map(session.engines.isWaiting) ?? false
    }

    /// Its word, or in a narrow window its icon (the word still read out).
    @ViewBuilder
    private func label(_ word: String, icon: String) -> some View {
        if narrow {
            Image(systemName: icon).frame(minWidth: 24).accessibilityLabel(word)
        } else {
            Text(word).frame(minWidth: 34)
        }
    }

    @ViewBuilder
    private func button(_ key: String) -> some View {
        if session.isStarting(stage) {
            // Started, not running yet: in amber, how far its own engine has
            // loaded, "Waiting…" while another loads first, then a spinner
            // while macOS asks for the microphone.
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                Button { session.set(stage, on: false) } label: {
                    Group {
                        if let loading {
                            Text("\(Int(loading.progress(at: context.date) * 100))%").monospacedDigit()
                        } else if waiting {
                            Text("Waiting…")
                        } else {
                            ProgressView().controlSize(.small).tint(.white)
                        }
                    }
                    .frame(minWidth: narrow ? 24 : 34)
                }
                .buttonStyle(FilledButtonStyle(color: .appAmber, height: 38, compact: narrow))
                .accessibilityLabel("Starting, stop")
            }
            .help(loading.map { "Loading \($0.package.name): \($0.current?.title ?? "starting"). Click to stop." }
                  ?? (waiting ? "Waiting for another engine to load first. Click to stop."
                      : "Starting: waiting for the microphone. Click to stop."))
        } else if stage == .voice && session.voiceEnding {
            // Paused: the sentence being spoken finishes, then Voice stops.
            Button { session.set(stage, on: false) } label: { label("Pausing", icon: "pause.fill") }
                .buttonStyle(FilledButtonStyle(color: .appAmber, height: 38, compact: narrow))
                .help("Stops once the sentence being spoken has played. Click to stop now.")
        } else if session.isOn(stage) {
            Button { session.set(stage, on: false) } label: { label("Stop", icon: "stop.fill") }
                .buttonStyle(FilledButtonStyle(color: .appRed, height: 38, compact: narrow))
                .help("Stop \(stage.rawValue) (\(key))")
        } else {
            Button { session.set(stage, on: true) } label: { label("Start", icon: "play.fill") }
                .buttonStyle(FilledButtonStyle(color: .appGreen, height: 38, compact: narrow))
                .disabled(!session.canStart(stage))
                .help(session.canStart(stage) ? "\(stage.does) (\(key))" : session.whyNot(stage) ?? "")
        }
    }
}

/// All the space offered, its view laid out in it: the view isn't asked its
/// own size, so a question about the window's size doesn't measure it.
struct FillSpace: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 10, height: 10))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }

    // No alignment guides of its view's: asking for them would lay it out.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

extension EnvironmentValues {
    /// The window is too narrow for the stage buttons' words (LiveView).
    @Entry var narrowStages = false
}
