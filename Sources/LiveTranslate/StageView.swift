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
            // Always shown, with General alone when no engine is on, so turning
            // engines on and off doesn't make the page jump.
            ToolbarItem(placement: .principal) {
                Picker("Tab", selection: Binding(get: { shown }, set: { tab.wrappedValue = $0 })) {
                    ForEach(tabs) { Text($0 == .general ? stage.rawValue : $0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .handCursor()
            }
        }
    }
}

// MARK: General

/// The stage's engines to turn on or off, and the options that don't depend
/// on the engine. Starting and stopping is on the Live page only.
private struct StageGeneral: View {
    let stage: Stage

    var body: some View {
        CardPage {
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
    let stage: Stage

    var body: some View {
        let engines = session.engines
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "shippingbox", title: "Engines")
            VStack(spacing: 0) {
                ForEach(Array(engines.packages(stage.model).enumerated()), id: \.element.id) { index, package in
                    if index > 0 { Divider().padding(.leading, 16) }
                    EngineSwitchRow(stage: stage, package: package)
                }
            }
            // The rows' hover wash keeps to the card's corners.
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .glassCard()
        }
    }
}

/// An engine to turn on or off; a click on the row (when on) opens its tab.
private struct EngineSwitchRow: View {
    @Environment(Session.self) private var session
    @Environment(Navigation.self) private var navigation
    @State private var hovering = false
    let stage: Stage
    let package: EnginePackage

    var body: some View {
        let engines = session.engines
        let opens = engines.isEnabled(package)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(package.name)
                    StatusBadge(package: package)
                }
                Text(package.detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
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
        .background(opens && hovering ? Color.neutral.opacity(0.14) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if opens { navigation.show(stage, .engine(package.id)) } }
        .handCursor(enabled: opens)
        .help(opens ? "\(package.name)'s setup and settings" : "")
        .accessibilityAddTraits(opens ? .isButton : [])
        .accessibilityAction(named: "Configure") { if opens { navigation.show(stage, .engine(package.id)) } }
        .animation(.easeOut(duration: 0.12), value: hovering)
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

/// Before a model download without a Hugging Face token: why one helps, and
/// the way to General to add it. Setting up without one still works.
private struct TokenPrompt: View {
    @Environment(Navigation.self) private var navigation

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "key").foregroundStyle(.appAmber)
            VStack(alignment: .leading, spacing: 4) {
                Text("Add a Hugging Face token first, for a faster download").fontWeight(.semibold)
                Text("Without one, Hugging Face limits how fast and how much you can download. A token is free: "
                     + "Settings, General, Hugging Face shows how to get one in about two minutes. Or set up "
                     + "without one.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Add a Token…") { navigation.page = .general }
                .glassButton(prominent: true)
        }
        .padding(12)
        .background(Color.appAmber.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// One engine package: setting it up, memory, removing it, then its patches.
private struct EngineTab: View {
    let stage: Stage
    let package: EnginePackage

    var body: some View {
        CardPage {
            CardList { PackageCard(stage: stage, package: package) }
            if !Patches.of(package).isEmpty { PatchesSection(package: package) }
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
            // Centred: Load, or what stands in its place, sits level with the name.
            HStack(alignment: .center, spacing: 12) {
                IconTile(symbol: package.model.symbol)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(package.name).font(.headline)
                        Badge(text: "\(package.engine.name) engine", tint: package.engine == .swift ? .appAmber : .blue)
                        StatusBadge(package: package)
                    }
                    if let source = package.source {
                        // Where it comes from, in the subtitle's own look.
                        Link(source.host().map { $0 + source.path() } ?? source.absoluteString, destination: source)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                            .handCursor()
                            .help(source.absoluteString)
                    }
                }
                Spacer(minLength: 4)
                if setUp {
                    if engines.chosen(package.model) == package {
                        if LoadButton.shows(package, engines) {
                            LoadButton(package: package)
                        } else if status == .loaded {
                            MemoryButton(package: package)
                        } else if status == .inUse {
                            Button("Stop & Unload") { Task { await session.stopAndUnload(stage, package) } }
                                .glassButton()
                                .help("Stop \(stage.rawValue) and free \(package.name)'s memory")
                        }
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
                Sizes(package: package, engines: engines)
                Spacer()
                // Close together: they act on the same files.
                HStack(spacing: 8) {
                    let folder = engines.store.folder(package)
                    if FileManager.default.fileExists(atPath: folder.path) {
                        Button("Show in Finder") { NSWorkspace.shared.open(folder) }
                            .glassButton()
                            .help(folder.path)
                    }
                    if setUp || status == .stale || engines.error(package) != nil {
                        Button("Uninstall", role: .destructive) { removing = true }
                            .glassButton()
                            .disabled(status == .inUse || status.busy)
                            .help("Delete its files from this Mac")
                    }
                    if !setUp && engines.activity(package)?.running != true {
                        Button(status == .stale ? "Reinstall" : "Install") { engines.setUp(package) }
                            .glassButton(prominent: true)
                            .disabled(engines.moving)
                            .help(status == .stale
                                  ? "Made by an older version, before the files moved, or its model has gone: "
                                    + "quick if the model is still there"
                                  : "Downloads Python, the engine and the model"
                                    + (package.weightsBytes > 0 ? " (about \(package.weightsSize))" : ""))
                    }
                }
            }
            // Only when there is something to show: a run, an error, or the token tip.
            if engines.activity(package) != nil || engines.error(package) != nil || tokenTip(engines, setUp) {
                Divider()
                actions(engines, status, setUp)
            }
        }
        .padding(16)
        .glassCard()
        .sheet(isPresented: $removing) {
            UninstallSheet(package: package, engines: engines)
        }
    }

    /// Before its first install: a token makes the download faster.
    private func tokenTip(_ engines: EngineCenter, _ setUp: Bool) -> Bool {
        !setUp && package.weightsBytes > 0 && engines.tokenHint == nil
    }

    @ViewBuilder
    private func actions(_ engines: EngineCenter, _ status: EngineCenter.Status, _ setUp: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let activity = engines.activity(package) {
                ActivityCard(activity: activity, framed: false)
                if !activity.running { Divider() }
            }
            if engines.activity(package)?.running != true {
                VStack(alignment: .leading, spacing: 10) {
                    if tokenTip(engines, setUp) { TokenPrompt() }
                    if let error = engines.error(package), engines.activity(package)?.failed != true {
                        ErrorLabel(error)
                    }
                }
            }
        }
    }
}

/// Asks before uninstalling an engine: its files and its model, each ticked
/// to go.
private struct UninstallSheet: View {
    @Environment(\.dismiss) private var dismiss
    let package: EnginePackage
    let engines: EngineCenter
    @State private var deleteEngine = true
    @State private var deleteModel = true

    var body: some View {
        let model = engines.modelSize(package)
        let engine = FileManager.default.fileExists(atPath: engines.store.folder(package).path)
            ? engines.size(package) - model : 0
        let deletes = (deleteEngine && engine > 0) || (deleteModel && model > 0)
        VStack(alignment: .leading, spacing: 14) {
            Text("Uninstall \(package.name)?").font(.headline)
            if engine > 0 {
                choice("Delete Engine", size: engine, note: "Python and packages, in the app's folder",
                       isOn: $deleteEngine)
            }
            if model > 0 {
                choice("Delete Model", size: model, note: "NOTE: other apps may be using the files",
                       isOn: $deleteModel)
            }
            HStack(spacing: 10) {
                Button(role: .cancel) { dismiss() } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    let (engineGoes, modelGoes) = (deleteEngine && engine > 0, deleteModel && model > 0)
                    dismiss()
                    Task { await engines.remove(package, engine: engineGoes, model: modelGoes) }
                } label: {
                    Text("Delete").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(.appRed)
                .disabled(!deletes)
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 340)
    }

    /// A checkbox with its size and a line on what it is.
    private func choice(_ title: String, size: Int64, note: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Text(note)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
    }
}

/// On disk: the engine's files, if installed, and its model, in the cache or
/// (not downloaded yet) to download.
private struct Sizes: View {
    let package: EnginePackage
    let engines: EngineCenter

    var body: some View {
        let model = engines.modelSize(package)
        let installed = FileManager.default.fileExists(atPath: engines.store.folder(package).path)
        HStack(spacing: 14) {
            if installed {
                Label("\(Self.size(engines.size(package) - model)) Engine", systemImage: "internaldrive")
                    .help("Its Python and packages, in the app's folder")
            }
            if model > 0 {
                Label("\(Self.size(model)) Model", systemImage: "cube").help("In Hugging Face's cache")
            } else if package.weightsBytes > 0 {
                Label("\(package.weightsSize) Model", systemImage: "cube").help("To download on Install")
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.callout.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(bytes, 0), countStyle: .file)
    }
}
