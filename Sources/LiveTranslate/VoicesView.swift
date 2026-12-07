import SwiftUI

/// The voice library: presets and cloned voices.
struct VoicesView: View {
    var body: some View {
        CardPage {
            VStack(spacing: 12) {
                IconTile(symbol: "person.wave.2")
                Text("No voices yet").font(.title3.weight(.semibold))
                Text("Presets and cloned voices appear here once the Qwen3-TTS engine runs.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: .infinity)
            .glassCard()
        }
    }
}
