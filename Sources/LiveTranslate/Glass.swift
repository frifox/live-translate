import SwiftUI

// The look: a translucent window and glass cards, all of one neutral colour.
// Liquid Glass needs macOS 26; before that, materials.

extension Color {
    /// The one colour of every card, tile and the window's wash.
    static let neutral = Color.gray
}

/// The state colours, muted to sit with the grey glass: the system's own
/// green, red and orange are too loud beside it.
extension ShapeStyle where Self == Color {
    /// Running, ready, done, Start.
    static var appGreen: Color { Color(red: 0x34 / 255, green: 0x89 / 255, blue: 0x55 / 255) }  // #348955
    /// Failed, Stop.
    static var appRed: Color { Color(red: 0xB1 / 255, green: 0x38 / 255, blue: 0x30 / 255) }  // #B13830
    /// Working on it: loading, setting up, starting.
    static var appAmber: Color { Color(red: 0xC3 / 255, green: 0x7D / 255, blue: 0x1F / 255) }  // #C37D1F
}

extension View {
    @ViewBuilder
    func glassCard(radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            glassEffect(.regular.tint(Color.neutral.opacity(0.14)), in: shape)
        } else {
            background(Color.neutral.opacity(0.10), in: shape)
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.15)))
        }
    }

    func glassButton(prominent: Bool = false) -> some View {
        glassStyled(prominent: prominent).handCursor()
    }

    @ViewBuilder
    private func glassStyled(prominent: Bool) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }

    /// Lets the desktop tint the whole window, toolbar included. `cover` goes
    /// over that tint, behind everything else.
    @ViewBuilder
    func translucentWindow(@ViewBuilder cover: () -> some View) -> some View {
        let backdrop = ZStack {
            Backdrop()
            cover()
        }
        if #available(macOS 15.0, *) {
            containerBackground(for: .window) { backdrop }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            background(backdrop.ignoresSafeArea())
        }
    }
}

/// Blurred desktop with a faint neutral wash for the glass to pick up.
struct Backdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        if opaque {
            Color(nsColor: .windowBackgroundColor)
        } else {
            ZStack {
                BehindWindowBlur()
                Color.neutral.opacity(0.14)
            }
        }
    }
}

private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// A button that is its colour even in a window that is not in front, where the
/// system's own tinted buttons turn grey.
struct FilledButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let color: Color
    /// A set height (a card's tile), in place of the usual small one.
    var height: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, height == nil ? 14 : 18)
            .padding(.vertical, height == nil ? 5 : 0)
            .frame(height: height)
            .background { raised }
            .brightness(configuration.isPressed ? -0.15 : 0)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(shape)
            .handCursor()
    }

    /// Lightly raised, as a Mac push button: a touch lighter at the top and
    /// darker at the bottom, a faint light top edge, a fine dark rim and a
    /// small shadow under it.
    private var raised: some View {
        shape
            .fill(color)
            .overlay {
                shape.fill(LinearGradient(colors: [.white.opacity(0.05), .clear, .black.opacity(0.05)],
                                          startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                // Stroked twice as wide and clipped: a 1 pt inner edge.
                shape.stroke(LinearGradient(colors: [.white.opacity(0.2), .clear],
                                            startPoint: .top, endPoint: .center), lineWidth: 2)
                    .clipShape(shape)
            }
            .background(shape.fill(.black.opacity(0.25)).padding(-0.5))
            .shadow(color: .black.opacity(0.32), radius: 0.5, y: 1)
    }

    /// Beside a tile, its rounded corners (IconTile); else a capsule.
    private var shape: AnyShape {
        height == nil ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

