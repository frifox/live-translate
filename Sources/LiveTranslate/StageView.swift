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
            case .voice:
                SpeechOptions()
                VoicesCard()
            case .translate: ContextOptions()
            }
        }
    }
}

private struct EnginesSection: View {
    @Environment(Session.self) private var session
    let stage: Stage

    var body: some View {
        let packages = session.engines.packages(stage.model)
        let grouped = EnginePackage.Group.allCases.filter { group in packages.contains { $0.group == group } }
        if grouped.isEmpty {
            list("Engines", symbol: "shippingbox", packages)
        } else {
            ForEach(grouped, id: \.self) { group in
                list(group.rawValue, symbol: group.symbol, packages.filter { $0.group == group })
            }
        }
    }

    private func list(_ title: String, symbol: String, _ packages: [EnginePackage]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: symbol, title: title)
            VStack(spacing: 0) {
                ForEach(Array(packages.enumerated()), id: \.element.id) { index, package in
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

private extension EnginePackage.Group {
    var symbol: String {
        switch self {
        case .cloud: "cloud"
        case .local: "desktopcomputer"
        case .special: "character.book.closed"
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
    @AppStorage(SettingKey.splitAfter) private var split = SettingKey.standardSplit

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "text.line.last.and.arrowtriangle.forward", title: "Sentences")
            VStack(spacing: 0) {
                SecondsRow(name: "Final when unchanged for",
                           detail: "A sentence with its end mark is locked once the model stops revising its words",
                           value: $unchanged, range: 1 ... 10)
                Divider().padding(.leading, 16)
                SecondsRow(name: "Final after a pause of",
                           detail: "Everything still open is locked when nothing new is heard",
                           value: $silence, range: 3 ... 20)
                Divider().padding(.leading, 16)
                SecondsRow(name: "Next comma splits after",
                           detail: "A sentence longer than this is translated and spoken in parts, split at a comma. "
                               + "Only with a translator that remembers the sermon, such as Qwen4.",
                           value: $split, range: 4 ... SettingKey.longestSplit + 1, step: 1,
                           offAbove: SettingKey.longestSplit)
            }
            .glassCard()
            SectionFooter("Changes take effect at once, while Caption runs.")
        }
    }
}

/// When a translator that is given what was said before starts over.
private struct ContextOptions: View {
    @Environment(Session.self) private var session
    @AppStorage(SettingKey.newContext) private var newContext = true

    var body: some View {
        let voices = session.engines.isSetUp(EngineCatalog.qwen3TTS)
        SettingsSection(symbol: "text.badge.star", title: "Context",
                        footer: voices ? nil : "To notice a new speaker, install Qwen3-TTS in Settings, Voice: "
                            + "its model tells voices apart.") {
            SettingRow(name: "Start over for each participation",
                       detail: "Where a song starts or ends" + (voices ? ", or a new speaker begins after a pause," : "")
                           + " the translator forgets what was said before. A dashed line marks the place.") {
                Toggle("Start over for each participation", isOn: $newContext)
                    .labelsHidden()
                    .toggleStyle(GreenSwitch())
            }
        }
    }
}

/// How Voice paces what it says: the same for every voice.
private struct SpeechOptions: View {
    @AppStorage(SettingKey.sentencePause) private var pause = SettingKey.standardSentencePause

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(symbol: "waveform", title: "Speech")
            SecondsRow(name: "Pause between sentences",
                       detail: "0 plays each sentence right after the one before",
                       value: $pause, range: 0 ... 3, step: 0.1)
                .glassCard()
        }
    }
}

private struct SecondsRow: View {
    let name: String
    let detail: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 0.5
    /// Past this, "Off".
    var offAbove = Double.infinity

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Slider(value: $value, in: range, step: step).frame(width: 160).handCursor()
            Text(value > offAbove ? "Off" : String(format: "%.1f s", value)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

/// The voices Voice speaks in, as the Live page's voice picker offers them:
/// each to hear or delete, a new one to add from a recording, and the app's
/// own back once any is deleted.
private struct VoicesCard: View {
    @Environment(Session.self) private var session
    @Environment(Navigation.self) private var navigation
    @State private var adding = false
    @State private var editing: ClonedVoice?
    @State private var deleting: ClonedVoice?

    var body: some View {
        let library = session.engines.voices
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SectionTitle(symbol: "person.wave.2", title: "Voices")
                Spacer()
                Group {
                    if library.defaultsHidden {
                        Button { library.restoreDefaults() } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .help("Bring back the voices the app comes with")
                        .accessibilityLabel("Restore default voices")
                    }
                    Button { navigation.cloning = .settings } label: { Image(systemName: "mic.badge.plus") }
                        .help("Add the voice of whoever Caption hears now")
                        .accessibilityLabel("Add voice from Caption")
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .help("Add a voice from a recording")
                        .accessibilityLabel("Add voice")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .handCursor()
                .padding(.top, 6)
                .padding(.trailing, 4)
            }
            if library.voices.isEmpty {
                VStack(spacing: 8) {
                    Text("No voices").font(.headline)
                    Text("Add one from a recording of a few seconds of speech.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .glassCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(library.voices.enumerated()), id: \.element.id) { index, voice in
                        if index > 0 { Divider().padding(.leading, 16) }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(voice.name)
                                Text(voice.builtIn ? "Comes with the app" : voice.cloned ? "Cloned voice" : "Imported voice")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button { editing = voice } label: {
                                Image(systemName: "pencil").frame(width: 14, height: 14)
                            }
                            .glassButton()
                            .help("Edit this voice")
                            .accessibilityLabel("Edit voice")
                            SampleButton(voice: voice)
                            Button {
                                if voice.builtIn { library.delete(voice) } else { deleting = voice }
                            } label: {
                                Image(systemName: "trash").frame(width: 14, height: 14)
                            }
                            .glassButton()
                            .help(voice.builtIn ? "Delete: the ↺ by Voices brings it back" : "Delete this voice")
                            .accessibilityLabel("Delete voice")
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                    }
                }
                .glassCard()
            }
        }
        .sheet(isPresented: $adding) { AddVoiceSheet() }
        .sheet(item: $editing) { EditVoiceSheet(voice: $0) }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let deleting { library.delete(deleting) }
                deleting = nil
            }
        } message: {
            Text("Its recording is deleted from this Mac.")
        }
    }
}

/// A new voice: a name, a recording, and the words said in it.
private struct AddVoiceSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var clip: URL?
    @State private var seconds: Double?
    @State private var words = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add Voice").font(.headline)
                Text(verbatim: "Voice speaks in the voice of a recording: \(Int(VoiceClip.shortest)) to "
                     + "\(Int(VoiceClip.longest)) s of one person speaking clearly, with no music or noise, "
                     + "and the words they say, exactly.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Name").foregroundStyle(.secondary)
                    TextField("Voice name", text: $name).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Recording").foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("Choose…") { choose() }.glassButton()
                        if let clip {
                            Text(clip.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            if let seconds {
                                Text("\(seconds, specifier: "%.1f") s").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                GridRow(alignment: .top) {
                    Text("Words said").foregroundStyle(.secondary)
                    TextEditor(text: $words)
                        .font(.body)
                        .frame(height: 80)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                }
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button("Add") { add() }
                    .keyboardShortcut(.defaultAction)
                    .glassButton(prominent: true)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || clip == nil
                              || words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a recording of the voice"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        clip = url
        seconds = try? VoiceClip.duration(url)
        problem = nil
        if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
    }

    private func add() {
        guard let clip else { return }
        do {
            try session.engines.voices.add(
                named: name.trimmingCharacters(in: .whitespaces), clip: clip,
                words: words.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// A voice's name, to change.
private struct EditVoiceSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    let voice: ClonedVoice
    @State private var name = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Voice").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Name").foregroundStyle(.secondary)
                    TextField("Voice name", text: $name).textFieldStyle(.roundedBorder)
                }
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .glassButton(prominent: true)
                    .disabled(trimmed.isEmpty || trimmed == voice.name)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { name = voice.name }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func save() {
        do {
            try session.engines.voices.rename(voice, to: trimmed)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// A new voice from whoever Caption hears: 30 s of it, captioned, the
/// silence at its ends cut. Saved as spoken in the language Caption hears:
/// other languages take only its timbre.
struct TakeVoiceSheet: View {
    @Environment(Session.self) private var session
    @State private var task: Task<Void, Never>?
    @State private var taken: (clip: URL, voice: HeardVoice)?
    @State private var name = ""
    @State private var problem: String?
    /// A click outside it, once there is a recording to lose: asks first.
    @State private var confirming = false
    /// Closes it.
    let done: () -> Void

    /// Recording, or recorded and not saved: closing would lose it.
    private var recorded: Bool { taken != nil || session.takingVoice != nil }

    var body: some View {
        // Over the whole window, dimmed: a click outside the dialog closes it.
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { if recorded { confirming = true } else { close() } }
                .accessibilityHidden(true)
            dialog
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.4), radius: 24, y: 8)
        }
        .alert(session.takingVoice != nil ? "Stop recording and discard it?" : "Discard the recording?",
               isPresented: $confirming) {
            Button("Discard", role: .destructive) { close() }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("The voice isn't saved.")
        }
    }

    private var dialog: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Clone Voice").font(.headline)
                Text(verbatim: "Record \(Int(VoiceClip.longest))s worth of audio and automatically create a "
                     + "Custom Voice for the speaker.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                // Named before or while it listens, to save time after.
                GridRow {
                    Text("Name").foregroundStyle(.secondary)
                    TextField("Voice name", text: $name).textFieldStyle(.roundedBorder)
                }
                GridRow(alignment: .top) {
                    Text("Recording").foregroundStyle(.secondary)
                    recording
                }
                if let taken {
                    GridRow(alignment: .top) {
                        Text("Words said").foregroundStyle(.secondary)
                        ScrollView {
                            Text(taken.voice.words)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(height: 80)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { close() }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button("Save") { add() }
                    .keyboardShortcut(.defaultAction)
                    .glassButton(prominent: true)
                    .disabled(taken == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onDisappear { task?.cancel(); discard() }
    }

    /// Start, then how far it has listened, then how long the kept speech is.
    @ViewBuilder private var recording: some View {
        if let taken {
            HStack(spacing: 10) {
                Text("\(taken.voice.seconds, specifier: "%.1f") s").monospacedDigit()
                Spacer()
                Button("Take Again") { take() }
                    .glassButton()
                    .disabled(session.whyNotTakeVoice != nil)
            }
        } else if let seconds = session.takingVoice {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: seconds, total: VoiceClip.longest)
                Text(seconds < VoiceClip.longest ? "Listening… \(Int(VoiceClip.longest - seconds)) s left"
                                                 : "Captioning…")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Button(problem == nil ? "Start Recording" : "Try Again") { take() }
                    .glassButton(prominent: true)
                    .disabled(session.whyNotTakeVoice != nil)
                if let why = session.whyNotTakeVoice {
                    Text(why).font(.callout).foregroundStyle(.appAmber)
                }
                if let problem {
                    Text(problem).font(.callout).foregroundStyle(.red)
                }
            }
        }
    }

    private func take() {
        discard()
        problem = nil
        task = Task {
            do {
                taken = try await session.takeVoice()
            } catch is CancellationError {
                // Closed.
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func add() {
        guard let taken else { return }
        do {
            try session.engines.voices.add(named: name.trimmingCharacters(in: .whitespaces), clip: taken.clip,
                                           words: taken.voice.words, language: session.speech.name.lowercased(), cloned: true)
            close()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func close() {
        task?.cancel()
        discard()
        done()
    }

    private func discard() {
        if let clip = taken?.clip { try? FileManager.default.removeItem(at: clip) }
        taken = nil
    }
}

/// Plays a voice saying Genesis 1:1; while it plays, stops it.
private struct SampleButton: View {
    @Environment(Session.self) private var session
    let voice: ClonedVoice

    var body: some View {
        let engines = session.engines
        let playing = session.auditioning == voice.id
        let ready = engines.chosen(.voice).map(engines.isSetUp) ?? false
        Button { session.audition(voice) } label: {
            Image(systemName: playing ? "stop.fill" : "play.fill")
                .frame(width: 14, height: 14)
        }
        .glassButton()
        .disabled(!ready)
        .help(!ready ? "Set up a voice engine to hear it"
              : playing ? "Stop" : "Hear \(voice.name) say \"\(Session.sample)\"")
        .accessibilityLabel(playing ? "Stop sample" : "Play sample")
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
            Button("Add a Token…") { navigation.show(.huggingFace) }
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
        VStack(alignment: .leading, spacing: 14) {
            header(engines)
            if !package.weights.isEmpty {
                ForEach(engines.away(package), id: \.self) { ErrorLabel($0) }
                Divider()
                VStack(spacing: 0) {
                    ForEach(Array(package.weights.enumerated()), id: \.element.id) { index, weights in
                        if index > 0 { Divider() }
                        WeightsRow(package: package, weights: weights)
                    }
                }
            }
            if let cloud = package.cloud {
                Divider()
                KeySection(package: package, cloud: cloud)
            }
            // Only when there is something to show: a run, an error, or the token tip.
            if engines.activity(package) != nil || engines.error(package) != nil || tokenTip(engines) {
                Divider()
                actions(engines)
            }
        }
        .padding(16)
        .glassCard()
        .sheet(isPresented: $removing) {
            UninstallSheet(package: package, engines: engines)
        }
    }

    /// The engine: its name and source, its size on disk, then Load (or what
    /// stands in its place) and Uninstall, level with the name.
    private func header(_ engines: EngineCenter) -> some View {
        let status = engines.status(package)
        let setUp = engines.isSetUp(package)
        let folder = engines.store.folder(package)
        let onDisk = FileManager.default.fileExists(atPath: folder.path)
        return HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: package.model.symbol)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(package.name).font(.headline)
                    if package.cloud == nil {
                        Badge(text: "\(package.engine.name) engine", tint: package.engine == .swift ? .appAmber : .blue)
                    } else {
                        Badge(text: "Cloud", tint: .blue)
                    }
                    if let acceleration = package.acceleration {
                        Badge(text: "\(acceleration.name) acceleration", tint: .purple)
                    }
                    StatusBadge(package: package)
                }
                if onDisk {
                    // Its own size on disk, in the subtitle's place.
                    Button { NSWorkspace.shared.open(folder) } label: {
                        Label(Self.size(engines.size(package)), systemImage: "internaldrive")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.plain)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .handCursor()
                    .help("Its Python and packages, in the app's folder: click to show in Finder")
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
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
                if engines.activity(package)?.running != true {
                    // Weights are installed from their rows; the engine alone here
                    // when it has none, when its weights are already on this Mac
                    // (another app's, or the engine was removed), or when it
                    // needs installing again.
                    if engines.isInstalled(package) == .stale
                        || (engines.isInstalled(package) == .no
                            // A cloud translator installs once its key is saved.
                            && (package.cloud == nil || engines.keyHint(package) != nil)
                            && (package.weights.isEmpty || package.weights.contains { engines.has(package, $0) })) {
                        let again = engines.isInstalled(package) == .stale
                        Button(again ? "Reinstall" : "Install") { engines.setUp(package) }
                            .glassButton(prominent: true)
                            .disabled(engines.moving)
                            .help(again ? "Made by an older version, or before the files moved: quick, its "
                                          + "models are kept"
                                        : "Downloads Python and the engine")
                    }
                }
                if onDisk || package.weights.contains(where: { engines.has(package, $0) }) {
                    Button("Uninstall", role: .destructive) { removing = true }
                        .glassButton()
                        .disabled(status == .inUse || status.busy)
                        .help("Delete the engine, and any of its models, from this Mac")
                }
            }
        }
    }

    /// Before its first model download: a token makes it faster.
    private func tokenTip(_ engines: EngineCenter) -> Bool {
        !package.weights.isEmpty && !package.weights.contains { engines.has(package, $0) } && engines.tokenHint == nil
    }

    @ViewBuilder
    private func actions(_ engines: EngineCenter) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let activity = engines.activity(package) {
                ActivityCard(activity: activity, framed: false)
                if !activity.running { Divider() }
            }
            if engines.activity(package)?.running != true {
                VStack(alignment: .leading, spacing: 10) {
                    if tokenTip(engines) { TokenPrompt() }
                    if let error = engines.error(package), engines.activity(package)?.failed != true {
                        ErrorLabel(error)
                    }
                }
            }
        }
    }

    /// "805 MB"; a dash until it is counted.
    static func size(_ bytes: Int64?) -> String {
        bytes.map { ByteCountFormatter.string(fromByteCount: max($0, 0), countStyle: .file) } ?? "—"
    }
}

/// A cloud engine's API key: pasted once, kept in the Keychain; and where
/// what is said goes.
private struct KeySection: View {
    @Environment(Session.self) private var session
    @State private var pasted = ""
    @State private var problem: String?
    let package: EnginePackage
    let cloud: EnginePackage.Cloud

    var body: some View {
        let engines = session.engines
        VStack(alignment: .leading, spacing: 10) {
            Label((package.model == .recognition
                   ? "Everything heard while Caption runs is sent to \(cloud.companyName) over the internet as audio, "
                     + "voices, names and prayer requests included, silence too. "
                   : "Every sentence captioned while it runs is sent to \(cloud.companyName) over the internet, "
                     + "names and prayer requests included. ")
                  + "\(cloud.companyName) charges your account for it.",
                  systemImage: "exclamationmark.shield")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text("API key").fontWeight(.medium)
                if let hint = engines.keyHint(package) {
                    Text(hint).monospaced().foregroundStyle(.secondary)
                        .help("Kept in your Keychain")
                    Spacer(minLength: 8)
                    Button("Remove", role: .destructive) { engines.removeKey(package) }
                        .glassButton()
                        .disabled(engines.status(package) == .inUse || engines.status(package).busy)
                } else {
                    Link("Make one at \(cloud.companyName)", destination: cloud.keyPage).font(.callout).handCursor()
                    Spacer(minLength: 8)
                    SecureField(cloud.keyPrefix.map { $0 + "…" } ?? "Key", text: $pasted)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .onSubmit(save)
                        .accessibilityLabel("\(cloud.companyName) API key")
                    Button("Save", action: save)
                        .glassButton(prominent: true)
                        .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let problem { ErrorLabel(problem) }
        }
    }

    private func save() {
        problem = nil
        guard let key = APIKeys.cleaned(pasted, prefix: cloud.keyPrefix) else {
            problem = "That doesn't look like an API key: " + (cloud.keyPrefix.map { "it starts with \($0) and " } ?? "it ")
                + "has no spaces"
            return
        }
        do {
            try session.engines.saveKey(key, for: package)
            pasted = ""
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// One set of the engine's weights, in a line: its size on disk (or to
/// download), and Install or Uninstall; at its left edge, whether it is the one
/// the engine loads.
private struct WeightsRow: View {
    @Environment(Session.self) private var session
    @State private var removing = false
    @State private var problem: String?
    let package: EnginePackage
    let weights: EnginePackage.Weights

    var body: some View {
        let engines = session.engines
        let has = engines.has(package, weights)
        let selected = has && engines.weights(package) == weights
        let installing = engines.installing[package.id] == weights.id
        let busy = engines.activity(package)?.running == true
        let selectable = has && !selected && engines.canSelect(package)
        let hint = !has ? "Install it to use it" : selected ? "\(package.name) loads \(weights.name)"
            : selectable ? "Load \(weights.name) from now on" : "Stop the stage to switch"
        HStack(spacing: 12) {
            // The one the engine loads, and its name, a click on either
            // choosing it; what sets it apart; its size, beside its button.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button { if selectable { engines.select(weights, of: package) } } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected ? AnyShapeStyle(Color.appGreen) : AnyShapeStyle(.secondary))
                            .opacity(has ? 1 : 0.35)
                        Text(weights.name).fontWeight(.medium).lineLimit(1).fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .handCursor(enabled: selectable)
                .help(hint)
                .accessibilityLabel("Use \(weights.name)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                Text(weights.detail).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
                    .help(weights.detail)
                if engines.isLoaded(package, weights) { Badge(text: "Loaded", tint: .appGreen) }
            }
            Spacer(minLength: 8)
            Text(has ? PackageCard.size(engines.size(package, weights)) : weights.size)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .help(has ? "In \(engines.store.hub(weights).path)" : "To download on Install")
            HStack(spacing: 8) {
                if has {
                    Button("Uninstall", role: .destructive) { removing = true }
                        .glassButton()
                        .disabled(busy || (engines.isLoaded(package, weights) && engines.status(package) == .inUse))
                        .help("Delete \(weights.name) from this Mac")
                } else if installing {
                    Button("Cancel") { engines.cancelSetUp(package) }
                        .glassButton()
                } else {
                    Button("Install") { engines.setUp(package, weights: weights) }
                        .glassButton(prominent: true)
                        .disabled(busy || engines.moving || engines.away(package, weights) != nil)
                        .help("Downloads \(weights.name) (about \(weights.size))"
                              + (engines.isInstalled(package) == .yes ? "" : ", after Python and the engine"))
                }
            }
            // As wide as Uninstall, so every row's size lines up.
            .frame(width: 77, alignment: .trailing)
            folder(engines)
        }
        .padding(.vertical, 6)
        .alert("Can't keep \(weights.name) there", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
        .confirmationDialog("Uninstall \(package.name) \(weights.name)?", isPresented: $removing) {
            Button("Delete \(weights.name)", role: .destructive) {
                Task { await engines.remove(weights, of: package) }
            }
        } message: {
            // Looked up only when asking: it reads the whole cache's links.
            Text((removing ? "\(PackageCard.size(engines.size(package, weights))) on this Mac. " + (engines.keeps(weights).map { $0 + " " } ?? "") : "")
                 + "Its files are in Hugging Face's cache, where other apps may be using them.")
        }
    }
}

private extension WeightsRow {
    /// Where the model is kept: a folder of its own, filled in, or with the others.
    func folder(_ engines: EngineCenter) -> some View {
        let own = engines.hasOwnFolder(weights), hub = engines.store.hub(weights)
        let path = hub.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        return Menu {
            Section(own ? "In its own folder: \(path)" : "With the other models: \(path)") {
                Button("Choose Folder…") {
                    if let folder = NSOpenPanel.modelsFolder("Keep \(weights.name) Here", at: own ? hub : nil) { keep(folder, engines) }
                }
                .disabled(!engines.canKeep(weights, of: package))
                Button("Keep with the Other Models") { keep(nil, engines) }
                    .disabled(!own || !engines.canKeep(weights, of: package))
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([engines.store.folder(weights)]) }
                    .disabled(!engines.has(package, weights))
            }
            if !engines.canKeep(weights, of: package) { Text("Unload it to change its folder") }
        } label: {
            Image(systemName: own ? "folder.fill" : "folder")
                .foregroundStyle(own ? AnyShapeStyle(Color.blue) : AnyShapeStyle(.secondary))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .handCursor()
        .help(own ? "In its own folder: \(path)" : "Keep \(weights.name) in a folder of its own")
        .accessibilityLabel("Folder of \(weights.name)")
    }

    private func keep(_ folder: URL?, _ engines: EngineCenter) {
        do { try engines.keep(weights, of: package, in: folder) } catch { problem = error.localizedDescription }
    }
}

/// Asks before uninstalling an engine: its files, ticked to go, and each of
/// its models on this Mac, ticked only if asked.
private struct UninstallSheet: View {
    @Environment(\.dismiss) private var dismiss
    let package: EnginePackage
    let engines: EngineCenter
    @State private var deleteEngine = true
    @State private var deleteWeights: Set<String> = []

    var body: some View {
        let engine = FileManager.default.fileExists(atPath: engines.store.folder(package).path)
        let models = package.weights.filter { engines.has(package, $0) }
        let deletes = (deleteEngine && engine) || !deleteWeights.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            Text("Uninstall \(package.name)?").font(.headline)
            if engine {
                choice("Delete Engine", size: engines.size(package), note: "Python and packages, in the app's folder",
                       isOn: $deleteEngine)
            }
            ForEach(models) { weights in
                choice("Delete \(weights.name) Model", size: engines.size(package, weights),
                       note: [engines.keeps(weights, removing: models.filter { deleteWeights.contains($0.id) }),
                              "NOTE: other apps may be using the files"].compactMap { $0 }.joined(separator: "\n"),
                       isOn: Binding(get: { deleteWeights.contains(weights.id) },
                                     set: { on in
                                         if on { deleteWeights.insert(weights.id) } else { deleteWeights.remove(weights.id) }
                                     }))
            }
            HStack(spacing: 10) {
                Button(role: .cancel) { dismiss() } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    let engineGoes = deleteEngine && engine
                    let weightsGo = models.filter { deleteWeights.contains($0.id) }
                    dismiss()
                    Task { await engines.remove(package, engine: engineGoes, weights: weightsGo) }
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
    private func choice(_ title: String, size: Int64?, note: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(PackageCard.size(size))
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
