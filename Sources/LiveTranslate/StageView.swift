import LiveTranslateKit
import SwiftUI

/// A stage's own page: Overview, and for Voice a second tab, the voice library.
struct StageView: View {
    @Environment(Navigation.self) private var navigation
    let stage: Stage

    var body: some View {
        let tab = navigation.tab(stage)
        Group {
            switch tab.wrappedValue {
            case .overview: StageOverview(stage: stage)
            case .voices: VoicesView()
            }
        }
        .toolbar {
            // One tab needs no tab bar.
            if StageTab.of(stage).count > 1 {
                ToolbarItem(placement: .principal) {
                Picker("Tab", selection: tab) {
                    ForEach(StageTab.of(stage)) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .handCursor()
                }
            }
        }
    }
}

/// A stage with the model that runs it, and its model's fixes.
private struct StageOverview: View {
    @Environment(Session.self) private var session
    @Environment(FixBook.self) private var fixes
    @Environment(Navigation.self) private var navigation
    let stage: Stage

    var body: some View {
        CardPage {
            CardList {
                StageCard(stage: stage)

                if stage == .voice {
                    CardTitle(symbol: "person.wave.2", title: "Voices",
                              subtitle: "Presets and cloned voices", state: (.gray, "None yet")) {
                        Button("Show Voices") { navigation.show(stage, .voices) }.glassButton()
                    }
                    .padding(16)
                    .glassCard()
                }

            }
            SectionFooter("A model runs on a Swift engine (MLX Swift, in the app) or a Python engine (MLX in a "
                + "worker process), used until a Swift one gives the same output. GigaAM-v4 runs on its Python "
                + "engine; translation and the voice have none yet.")

            FixesSection(model: stage.model)
        }
    }
}

/// One card for a stage and the model that runs it: Start and Stop, then the
/// model, the engine it runs on and where that is.
private struct StageCard: View {
    @Environment(Session.self) private var session
    let stage: Stage

    var body: some View {
        let model = stage.model
        let status = session.engines[model] ?? .missing
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(symbol: stage.symbol, title: stage.rawValue, subtitle: stage.does,
                      state: session.state(stage)) {
                StageButton(stage: stage)
            }
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "cpu").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.name).fontWeight(.semibold)
                        Badge(text: "\(model.startingEngine.name) engine",
                              tint: model.startingEngine == .swift ? .orange : .blue)
                            .help("The engine it starts on")
                    }
                    Text(model.weights).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Stat(symbol: "circle.dotted", value: status.state.words, name: "Engine")
                if status == .ready {
                    Button("Unload") { Task { await session.unload(model) } }
                        .glassButton()
                        .help("Free \(model.name)'s memory; Start loads it again")
                } else {
                    Button("Load") { Task { await session.load(model) } }
                        .glassButton(prominent: true)
                        .disabled(status == .missing || status.isLoading)
                        .help(status == .missing ? session.whyNot(stage) ?? ""
                              : "Load \(model.name), downloading it first if it isn't on this Mac")
                }
            }
            if case .loading(let fraction) = status {
                ProgressView(value: fraction).progressViewStyle(.linear)
            }
            if case .failed(let message) = status { ErrorLabel(message) }
        }
        .padding(16)
        .glassCard()
    }
}
