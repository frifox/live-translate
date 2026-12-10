import AppKit
import SwiftUI

// Building blocks shared by the pages, the same as in hidbridge's native app.

struct IconTile: View {
    let symbol: String
    /// A sound level, 0...1: the tile fills from the bottom with it, green
    /// rising to red, as a meter standing behind the symbol.
    var level: Float?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Image(systemName: symbol)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 38, height: 38)
            .background {
                ZStack(alignment: .bottom) {
                    shape.fill(Color.neutral.opacity(0.18))
                    if let level {
                        LinearGradient(colors: [.appGreen, .appGreen, .appAmber, .appRed], startPoint: .bottom, endPoint: .top)
                            .opacity(0.55)
                            .mask(alignment: .bottom) {
                                Rectangle().frame(height: 38 * CGFloat(min(max(level, 0), 1)))
                            }
                            .animation(.linear(duration: 0.08), value: level)
                    }
                }
                .clipShape(shape)
            }
            .accessibilityElement()
            .accessibilityHidden(level == nil)
            .accessibilityLabel("Level")
            .accessibilityValue(level.map { "\(Int($0 * 100)) percent" } ?? "")
    }
}

/// A card's title line: tile, name with a state dot, and what it is.
struct CardTitle<Trailing: View>: View {
    let symbol: String
    let title: String
    let subtitle: String
    /// The state, as a colour and as words for those who cannot see it.
    let state: (color: Color, words: String)
    /// A sound level shown in the tile (IconTile).
    var level: Float?
    /// In place of the subtitle's text: a control, such as the engine menu.
    var subtitleView: AnyView?
    /// In place of the tile: a control showing it.
    var tileView: AnyView?
    /// After the title, on its line: a control, such as the device menu.
    var titleAccessory: AnyView?
    @ViewBuilder var trailing: Trailing

    init(symbol: String, title: String, subtitle: String, state: (color: Color, words: String),
         @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self.state = state
        self.trailing = trailing()
    }

    init(symbol: String, title: String, state: (color: Color, words: String), subtitle: some View,
         level: Float? = nil, tile: AnyView? = nil, titleAccessory: AnyView? = nil,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(symbol: symbol, title: title, subtitle: "", state: state, trailing: trailing)
        subtitleView = AnyView(subtitle)
        self.level = level
        tileView = tile
        self.titleAccessory = titleAccessory
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let tileView { tileView } else { IconTile(symbol: symbol, level: level) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // The state no longer shows as a dot: still said to VoiceOver.
                    Text(title).font(.headline).lineLimit(1)
                        .fixedSize()
                        .accessibilityValue(state.words)
                    if let titleAccessory { titleAccessory }
                }
                if let subtitleView {
                    subtitleView
                } else {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(subtitle)
                }
            }
            Spacer(minLength: 4)
            trailing
        }
    }
}

extension CardTitle where Trailing == EmptyView {
    init(symbol: String, title: String, subtitle: String, state: (color: Color, words: String)) {
        self.init(symbol: symbol, title: title, subtitle: subtitle, state: state) { EmptyView() }
    }
}

/// A small word on a capsule of its colour.
struct Badge: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.18), in: Capsule())
    }
}

/// Cards one under another, each the width of the page.
struct CardList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 16) { content }
            .frame(maxWidth: .infinity)
    }
}

/// The scrolling body of a page. Clipped to its own bounds: the window's
/// toolbar has no background of its own, so content scrolled under it would
/// show through the page's name and tabs.
struct CardPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { content }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipped()
    }
}

/// A failure, told by symbol and words and not by colour alone.
struct ErrorLabel: View {
    let message: String
    init(_ message: String) { self.message = message }

    var body: some View {
        Label {
            Text(message).textSelection(.enabled)
        } icon: {
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.appRed)
        }
    }
}

/// Explanatory text under a section, set as macOS sets it.
struct SectionFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
    }
}

/// A switch whose pill is green when on. The system's own follows the accent
/// colour, gray for Graphite and in a window that is not in front, so this one
/// is drawn here. To VoiceOver it is a toggle.
struct GreenSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            Button {
                withAnimation(.snappy(duration: 0.2)) { configuration.isOn.toggle() }
            } label: {
                Capsule()
                    .fill(configuration.isOn ? AnyShapeStyle(Color.appGreen) : AnyShapeStyle(.quaternary))
                    .frame(width: 36, height: 16)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule()
                            .fill(.white)
                            .shadow(radius: 1, y: 0.5)
                            .frame(width: 22, height: 13)
                            .padding(.horizontal, 1.5)
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .handCursor()
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
        } label: {
            configuration.label
        }
    }
}

extension View {
    /// A pointing hand while the pointer is over it, as over anything that can
    /// be clicked; none while it is disabled.
    func handCursor(enabled: Bool = true) -> some View { modifier(HandCursor(allowed: enabled)) }
}

private struct HandCursor: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    /// For a view that isn't a control: whether a click does anything now.
    let allowed: Bool
    private var enabled: Bool { isEnabled && allowed }
    /// Before macOS 15: whether this view pushed the hand, so it pops only its own.
    @State private var pushed = false

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(enabled ? .link : nil)
        } else {
            content
                .onHover { inside in show(inside && enabled) }
                .onChange(of: enabled) { if !enabled { show(false) } }
                .onDisappear { show(false) }
        }
    }

    private func show(_ hand: Bool) {
        guard hand != pushed else { return }
        pushed = hand
        if hand { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}
