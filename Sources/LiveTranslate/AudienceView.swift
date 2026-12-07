import SwiftUI

/// Captions for the room: the last few sentences, large, on black, for a
/// projector or TV. No network: it is a window of the app's own.
struct AudienceView: View {
    @Environment(Session.self) private var session
    @AppStorage(SettingKey.audienceSize) private var size = 54.0
    @AppStorage(SettingKey.audienceShows) private var shows = "translation"

    private var texts: [String] {
        shows == "source" ? session.lines.map(\.source) : session.lines.compactMap(\.translation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.4) {
            Spacer(minLength: 0)
            ForEach(Array(texts.suffix(3).enumerated()), id: \.offset) { index, text in
                Text(text)
                    .opacity(index == texts.suffix(3).count - 1 ? 1 : 0.55)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .font(.system(size: size, weight: .semibold))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.horizontal, size)
        .padding(.vertical, size * 0.8)
        .background(.black)
        .animation(.snappy, value: texts.count)
        .ignoresSafeArea()
    }
}
