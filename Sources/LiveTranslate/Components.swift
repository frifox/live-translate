import AppKit
import SwiftUI

// Building blocks shared by the pages, the same as in hidbridge's native app.

struct IconTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 38, height: 38)
            .background(Color.neutral.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A card's title line: tile, name with a state dot, and what it is.
struct CardTitle<Trailing: View>: View {
    let symbol: String
    let title: String
    let subtitle: String
    /// The state, as a colour and as words for those who cannot see it.
    let state: (color: Color, words: String)
    /// In place of the subtitle's text: a control, such as the engine menu.
    var subtitleView: AnyView?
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
         @ViewBuilder trailing: () -> Trailing) {
        self.init(symbol: symbol, title: title, subtitle: "", state: state, trailing: trailing)
        subtitleView = AnyView(subtitle)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: symbol)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.headline).lineLimit(1)
                    Circle().fill(state.color).frame(width: 8, height: 8)
                        .help(state.words)
                        .accessibilityLabel(state.words)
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

struct Stat: View {
    let symbol: String
    let value: String
    let name: String

    var body: some View {
        Label(value, systemImage: symbol)
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .help(name)
            .accessibilityLabel("\(name): \(value)")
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

/// The scrolling body of a page.
struct CardPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { content }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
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
                    .fill(configuration.isOn ? AnyShapeStyle(Color.green) : AnyShapeStyle(.quaternary))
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

/// A sound level, 0...1, as a bar that runs green into yellow and red.
struct LevelMeter: View {
    let level: Float
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { box in
            Capsule()
                .fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [.green, .green, .yellow, .red],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: box.size.width)
                        .mask(alignment: .leading) {
                            Capsule().frame(width: box.size.width * CGFloat(min(max(level, 0), 1)))
                        }
                }
        }
        .frame(height: height)
        .animation(.linear(duration: 0.08), value: level)
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue("\(Int(level * 100)) percent")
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
