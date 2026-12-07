import LiveTranslateKit
import SwiftUI

/// A stage's page in Settings: General, whatever its engine, then a tab for
/// each engine turned on there, with that engine's setup and tweaks.
struct StageView: View {
    @Environment(Navigation.self) private var navigation
    @Environment(Session.self) private var session
    // Read so the tabs follow "Show test engines".
    @AppStorage(SettingKey.testEngines) private var testEngines = false
    let stage: Stage

    var body: some View {
        let tabs = [StageTab.general] + session.engines.enabled(stage.model).map { StageTab.engine($0.id) }
        let tab = navigation.tab(stage)
        let shown = tabs.contains(tab.wrappedValue) ? tab.wrappedValue : .general
        Group {
            switch shown {
            case .general: StageGeneral(stage: stage)
            case .engine(let id):
                if let package = EngineCatalog.named(id) { EngineTab(stage: stage, package: package) }
            }
        }
        .toolbar {
            // One tab needs no tab bar.
            if tabs.count > 1 {
                ToolbarItem(placement: .principal) {
                    Picker("Tab", selection: Binding(get: { shown }, set: { tab.wrappedValue = $0 })) {
                        ForEach(tabs) { Text($0.title).tag($0) }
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

// MARK: General

/// The stage, its engines to turn on or off, and the options that don't
/// depend on the engine.
private struct StageGeneral: View {
    @Environment(Session.self) private var session
    let stage: Stage

    var body: some View {
        CardPage {
            CardList {
                VStack(alignment: .leading, spacing: 0) {
                    CardTitle(symbol: stage.symbol, title: stage.rawValue, state: session.state(stage),
                              subtitle: EngineMenu(model: stage.model, stage: stage)) {
                        StageButton(stage: stage)
                    }
                }
                .padding(16)
                .glassCard()
            }

            EnginesSection(stage: stage)

            switch stage {
            case .caption: SentenceOptions()
            case .voice: VoicesCard()
            case .translate: EmptyView()
            }
        }
    }
}

private struct EnginesSection: View {
    @Environment(Session.self) private var session
    @Environment(Navigation.self) private var navigation
    let stage: Stage

    var body: some View {
        let engines = session.engines
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "shippingbox", title: "Engines")
            VStack(spacing: 0) {
                ForEach(Array(engines.packages(stage.model).enumerated()), id: \.element.id) { index, package in
                    if index > 0 { Divider().padding(.leading, 16) }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(package.name)
                                StatusBadge(status: engines.status(package))
                            }
                            Text(package.detail).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if engines.isEnabled(package) {
                            Button("Open") { navigation.show(stage, .engine(package.id)) }
                                .glassButton()
                                .help("\(package.name)'s setup and settings")
                        }
                        Toggle(package.name, isOn: Binding(get: { engines.isEnabled(package) },
                                                           set: { engines.setEnabled(package, $0) }))
                            .labelsHidden()
                            .toggleStyle(GreenSwitch())
                            .disabled(!package.available || (engines.isEnabled(package) && !engines.canDisable(package)))
                            .help(!package.available ? "Comes with a later version of the app"
                                  : "Offer \(package.name) on the Live page, with its own tab here")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                }
            }
            .glassCard()
            SectionFooter("Each engine is kept on its own, with its own Python and its own copy of the model, so a "
                + "new one sits beside the old: turn on those to choose from on the Live page, set each up in its "
                + "tab, and switch while the stage is stopped. Turning one off keeps its files.")
        }
    }
}

/// When a caption is final: the same for every recognizer.
private struct SentenceOptions: View {
    @AppStorage(SettingKey.lockAfterUnchanged) private var unchanged = 3.0
    @AppStorage(SettingKey.lockAfterSilence) private var silence = 7.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "text.line.last.and.arrowtriangle.forward", title: "Sentences")
            VStack(spacing: 0) {
                SecondsRow(name: "Final when unchanged for",
                           detail: "A sentence with its end mark is locked once the model stops revising it",
                           value: $unchanged, range: 1 ... 10)
                Divider().padding(.leading, 16)
                SecondsRow(name: "Final after a pause of",
                           detail: "Everything still open is locked when nothing new is heard",
                           value: $silence, range: 3 ... 20)
            }
            .glassCard()
            SectionFooter("Takes effect the next time Caption starts.")
        }
    }
}

private struct SecondsRow: View {
    let name: String
    let detail: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Slider(value: $value, in: range, step: 0.5).frame(width: 160).handCursor()
            Text("\(value, specifier: "%.1f") s").monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

private struct VoicesCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "person.wave.2", title: "Voices")
            VStack(spacing: 8) {
                Text("No voices yet").font(.headline)
                Text("Presets and cloned voices appear here once a voice engine is set up.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .glassCard()
        }
    }
}

struct SectionTitle: View {
    let symbol: String
    let title: String
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            if let trailing {
                Text(trailing).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }
}

// MARK: An engine

/// One engine package: setting it up, memory, removing it, then its fixes.
private struct EngineTab: View {
    let stage: Stage
    let package: EnginePackage

    var body: some View {
        CardPage {
            CardList { PackageCard(stage: stage, package: package) }
            if !Fixes.of(package).isEmpty { FixesSection(package: package) }
        }
    }
}

private struct PackageCard: View {
    @Environment(Session.self) private var session
    @State private var removing = false
    let stage: Stage
    let package: EnginePackage

    var body: some View {
        let engines = session.engines
        let status = engines.status(package)
        let setUp = engines.isSetUp(package)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: package.model.symbol)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(package.name).font(.headline)
                        Badge(text: "\(package.engine.name) engine", tint: package.engine == .swift ? .orange : .blue)
                        StatusBadge(status: status)
                    }
                    Text(package.detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if setUp {
                    if engines.chosen(package.model) == package {
                        Badge(text: "In use for \(stage.rawValue)", tint: .green)
                    } else {
                        Button("Use for \(stage.rawValue)") { engines.choose(package) }
                            .glassButton(prominent: true)
                            .disabled(!engines.canChoose(package.model))
                            .help(engines.canChoose(package.model) ? "Switch \(stage.rawValue) to \(package.name)"
                                  : "Stop \(stage.rawValue) to switch")
                    }
                }
            }
            Divider()
            HStack(spacing: 24) {
                Stat(symbol: "arrow.down.circle", value: package.weightsBytes > 0 ? package.weightsSize : "None",
                     name: "Model download")
                Stat(symbol: "doc.text", value: package.license, name: "License")
                if setUp || status == .stale {
                    Stat(symbol: "internaldrive", value: ByteCountFormatter.string(
                        fromByteCount: engines.size(package), countStyle: .file), name: "On this Mac")
                }
                Spacer()
                if let source = package.source {
                    Link("Source", destination: source).handCursor()
                }
            }
            Divider()
            actions(engines, status, setUp)
        }
        .padding(16)
        .glassCard()
        .confirmationDialog("Remove \(package.name)?", isPresented: $removing) {
            Button("Remove", role: .destructive) { Task { await engines.remove(package) } }
        } message: {
            Text("Its Python, engine and model are deleted from this Mac. Set it up again to use it.")
        }
    }

    @ViewBuilder
    private func actions(_ engines: EngineCenter, _ status: EngineCenter.Status, _ setUp: Bool) -> some View {
        switch status {
        case .settingUp(let progress):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(progress.step.doing)…")
                    if let detail = progress.detail { Text(detail).foregroundStyle(.secondary).monospacedDigit() }
                    Spacer()
                    Button("Cancel") { engines.cancelSetUp(package) }.glassButton()
                }
                ProgressView(value: progress.fraction).progressViewStyle(.linear)
                Text("Step \(EngineSetup.Step.allCases.firstIndex(of: progress.step)! + 1) of "
                     + "\(package.runtime?.weights == nil ? 2 : 3)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        default:
            VStack(alignment: .leading, spacing: 10) {
                if let error = engines.error(package) { ErrorLabel(error) }
                HStack(spacing: 10) {
                    if setUp {
                        MemoryButton(package: package)
                        Text(status == .inUse ? "Running for \(stage.rawValue)"
                             : status == .loaded ? "In memory: Start begins at once"
                             : "Set up. Start loads it, or load it now")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Button(status == .stale ? "Set Up Again" : "Set Up") { engines.setUp(package) }
                            .glassButton(prominent: true)
                            .disabled(engines.moving)
                        Text(status == .stale
                             ? "Made by an older version or before the files moved. Quick: the model is kept."
                             : "Downloads Python, the engine and the model"
                                + (package.weightsBytes > 0 ? " (about \(package.weightsSize))" : "")
                                + ". Nothing is installed outside the app's folder.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if setUp || status == .stale || engines.error(package) != nil {
                        Button("Remove…", role: .destructive) { removing = true }
                            .glassButton()
                            .disabled(status == .inUse || status.busy)
                            .help("Delete its files from this Mac")
                    }
                }
            }
        }
    }
}
