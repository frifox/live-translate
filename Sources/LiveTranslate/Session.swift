import AVFoundation
import LiveTranslateKit
import os
import SwiftUI

/// The three switches on the Live page, one per stage of the pipeline.
enum Stage: String, CaseIterable, Identifiable {
    case caption = "Caption", translate = "Translate", voice = "Voice"
    var id: Self { self }

    var model: Model {
        switch self {
        case .caption: .recognition
        case .translate: .translation
        case .voice: .voice
        }
    }

    var symbol: String {
        switch self {
        case .caption: "mic"
        case .translate: "character.bubble"
        case .voice: "speaker.wave.2"
        }
    }

    /// What it does, for its card.
    var does: String {
        switch self {
        case .caption: "Speech to text"
        case .translate: "Captions into the chosen language"
        case .voice: "Translation spoken aloud"
        }
    }
}

/// A finished sentence and, once ready, its translation.
struct CaptionLine: Identifiable, Equatable {
    let id = UUID()
    var source: String
    var translation: String?
    /// Translated with the sentences before it, it didn't come out right:
    /// translated alone instead, and marked.
    var fellBack = false
    /// The first part of a long sentence, split at a comma: the next line goes
    /// on with it.
    var continues = false
    /// A new participation (a song, a sermon) begins with it: what came before
    /// isn't context for it.
    var begins = false
    /// What begins with it, if known: for the first sentence of a context.
    var kind: ParticipationKind?
    /// The conversation it is translated in (Session's, as it was then).
    var conversation = UUID()
    /// When it was said, in seconds since Caption began listening; nil for
    /// one typed, or heard before Caption last started.
    var heardAt: Double?
    /// When it began to be said, or was typed.
    var said = Date()
}

enum SettingKey {
    static let target = "targetLanguage"
    /// The language spoken, chosen from those Caption's engine hears.
    static let speech = "caption.language"
    static let showPending = "showPendingText"
    static let input = "inputDevice"
    static let output = "outputDevice"
    /// Whether the stage's engine is loaded, and the stage started, when the app starts.
    static func loadAtStart(_ stage: Stage) -> String { "appStart.load.\(stage.rawValue.lowercased())" }
    static func loadsAtStartByDefault(_ stage: Stage) -> Bool { stage != .voice }
    /// The voice Voice speaks in (ClonedVoice's id).
    static let voice = "voice.voice"
    static let standardVoice = "default-1-15"
    static let demo = "demoMode"
    /// Whether the stage's engine console shows under the captions.
    static func console(_ stage: Stage) -> String { "console.\(stage.rawValue.lowercased())" }
    static let testEngines = "showTestEngines"
    static let storage = "storageFolder"
    /// The user's folder for models in place of Hugging Face's, and a bookmark
    /// of it, which finds it after its disk is renamed; and the same for one
    /// model, in place of that.
    static let models = "modelsFolder"
    static func models(_ package: EnginePackage, _ weights: EnginePackage.Weights) -> String {
        "modelsFolder.\(package.id).\(weights.id)"
    }
    static func bookmark(_ folder: String) -> String { folder + ".bookmark" }
    static let lockAfterUnchanged = "caption.lockAfterUnchanged"
    static let lockAfterSilence = "caption.lockAfterSilence"
    /// Seconds into a sentence after which the next comma splits it; past
    /// `longestSplit`, never.
    static let splitAfter = "caption.splitAfter"
    /// Whether the translator's context starts over where a new participation
    /// is heard to begin.
    static let newContext = "translate.newContext"
    static let standardSplit = 7.0
    static let longestSplit = 30.0
    /// Seconds of quiet between spoken sentences, for every voice.
    static let sentencePause = "voice.sentencePause"
    static let standardSentencePause = 0.3
    /// At most this between the parts of a split sentence.
    static let partPause = 0.1
}

/// A language: its tag, its English name, and the name the voice engine is
/// told: Qwen3-TTS's own for those it speaks, the English name for others.
struct Language: Identifiable, Hashable {
    let tag: String
    let name: String
    let voice: String
    var id: String { tag }

    /// Qwen3-TTS's names for the languages it speaks.
    private static let voiceNames = [
        "zh": "Chinese", "en": "English", "fr": "French", "de": "German", "it": "Italian",
        "ja": "Japanese", "ko": "Korean", "pt": "Portuguese", "ru": "Russian", "es": "Spanish",
    ]

    /// Any language, by its tag. Whether a voice engine speaks it is its
    /// package's `languages`.
    static func any(_ tag: String) -> Language {
        let name = Locale(identifier: "en").localizedString(forLanguageCode: tag) ?? tag
        return Language(tag: tag, name: name, voice: voiceNames[tag] ?? name)
    }

    /// What `translator` translates into, by name: English alone for none.
    static func targets(of translator: EnginePackage?) -> [Language] {
        let tags = translator?.languages ?? []
        return (tags.isEmpty ? ["en"] : tags).map(any).sorted { $0.name < $1.name }
    }

    /// The language translated into: `chosen`, if `translator` translates
    /// into it, else English. The choice is kept for a translator that does.
    static func target(of translator: EnginePackage?, chosen: String) -> Language {
        any(translator?.languages.contains(chosen) == true ? chosen : "en")
    }

    /// The language spoken: `chosen`, if Caption's engine `package` hears
    /// it, else the first it hears (Russian for none).
    static func spoken(by package: EnginePackage?, chosen: String) -> Language {
        let heard = package?.languages ?? []
        return any(heard.contains(chosen) ? chosen : heard.first ?? "ru")
    }
}

/// What the pipeline is doing: which stages run, the captions so far. The
/// stages' own Start and Stop drive it: listening is any stage running.
/// Each stage runs the engine package chosen for it (EngineCenter). The demo
/// feeds all three without models.
@MainActor @Observable
final class Session {
    private(set) var lines: [CaptionLine] = []
    /// The last thing that went wrong while listening, for the Live page.
    private(set) var problem: String?
    /// What is being spoken, not final yet: one sentence each.
    private(set) var pending: [String] = []
    private(set) var inputLevel: Float = 0
    private(set) var outputLevel: Float = 0
    /// Started, not running yet: loading the engine, asking for the microphone.
    private(set) var starting = false
    /// Translate started, its engine still loading.
    private(set) var translateStarting = false
    /// Voice started, its engine still loading.
    private(set) var voiceStarting = false
    /// The line whose translation is being heard now.
    private(set) var speaking: UUID?
    /// Voice's audio is playing.
    private(set) var voicePlaying = false
    /// Voice stops once the sentence it's on has played (pause, on the Live page).
    private(set) var voiceEnding = false
    /// The bundled voice whose sample is playing (Settings, Voice).
    private(set) var auditioning: String?
    private var audition: Task<Void, Never>?
    /// Every launch starts with none running: nothing listens until asked to.
    private var stages: Set<Stage> = []
    private var feeding: Task<Void, Never>?
    /// Translates each sentence finished while Translate runs, in order.
    private var translating: Task<Void, Never>?
    private var translationQueue: AsyncStream<UUID>.Continuation?
    /// The line being translated, until its translation is whole: pieces
    /// still on their way after that are dropped.
    private var translatingLine: UUID?
    /// Speaks each translation finished while Voice runs, in order.
    private var voicing: Task<Void, Never>?
    private var voiceQueue: AsyncStream<UUID>.Continuation?
    /// Where Voice plays, while it runs: Clear stops it.
    private var voicePlayback: AudioPlayback?
    /// The conversation a translator that keeps one (Qwen4) is in: a new one
    /// when the captions are cleared, or a new participation begins.
    private var conversation = UUID()
    /// A new participation began then, and nothing said since has finished
    /// yet: the first sentence that does begins it. Zero: the next one,
    /// whenever it was said (Reset Context).
    private(set) var beginning: Double?
    /// What begins then, if known.
    private var beginningKind: ParticipationKind?
    /// What Caption hears now, if it runs and knows.
    @ObservationIgnored private var hearing: ParticipationKind?
    /// When Caption last began listening: `heardAt` counts from it.
    private var listeningSince = Date()
    /// Captioning hears the input itself, and gives its level.
    private var capturing = false
    /// Hears the chosen input only for its level, while nothing captions:
    /// shows that the input works before Start.
    private var metering: AudioCapture?
    private var meteredDevice = ""
    /// What Caption hears, kept while a voice is taken from it.
    private let heard = HeardAudio()
    /// A voice is being taken from what Caption hears: the seconds so far.
    private(set) var takingVoice: Double?
    private let defaults: UserDefaults
    let engines: EngineCenter

    init(engines: EngineCenter, defaults: UserDefaults = .standard) {
        self.engines = engines
        self.defaults = defaults
    }

    var demo: Bool { defaults.bool(forKey: SettingKey.demo) || CommandLine.arguments.contains("--demo") }

    /// Caption is the stage that listens.
    var listening: Bool { isOn(.caption) }

    var running: Bool { !stages.isEmpty }

    /// A stage needs its own engine set up, or the demo. One not loaded yet
    /// is loaded on Start.
    func canStart(_ stage: Stage) -> Bool { demo || whyNot(stage) == nil }

    /// Why `stage` can't start, without the demo.
    func whyNot(_ stage: Stage) -> String? {
        let model = stage.model
        guard let package = engines.chosen(model) else {
            return engines.packages(model).contains(where: \.available)
                ? "Turn on a \(model.role.lowercased()) engine in Settings, \(stage.rawValue)"
                : "\(stage.rawValue) has no engine in this version yet"
        }
        if !engines.isSetUp(package), let weights = engines.weights(package),
           let away = engines.away(package, weights) { return away }
        if !engines.isSetUp(package) { return "Set up \(package.name) in Settings, \(stage.rawValue)" }
        if stage == .voice, !package.languages.contains(targetLanguage.tag) {
            return "\(package.name) doesn't speak \(targetLanguage.name)"
        }
        if stage == .voice, engines.voices.voices.isEmpty { return "Add a voice in Settings, Voice" }
        return nil
    }

    /// The engine each running stage uses, so it isn't switched under it.
    private func markInUse() {
        engines.inUse = demo ? [] : Set(stages.compactMap { engines.chosen($0.model)?.id })
    }

    func isOn(_ stage: Stage) -> Bool { stages.contains(stage) }

    /// The language spoken, as Caption's engine hears it.
    var speech: Language {
        Language.spoken(by: engines.chosen(.recognition), chosen: defaults.string(forKey: SettingKey.speech) ?? "")
    }

    /// The language translated into, by the translator chosen now.
    var targetLanguage: Language {
        Language.target(of: engines.chosen(.translation), chosen: defaults.string(forKey: SettingKey.target) ?? "en")
    }

    /// Started, its engine still loading.
    func isStarting(_ stage: Stage) -> Bool {
        guard isOn(stage) else { return false }
        switch stage {
        case .caption: return starting
        case .translate: return translateStarting
        case .voice: return voiceStarting
        }
    }

    /// Starts or stops `stage`, and only it: each runs on its own, with what
    /// the others give it while they run. Translate works on typed text
    /// without Caption, which then needs no microphone; with Caption stopped
    /// it finishes what was heard. Voice says what is translated, and speaks
    /// again once Translate is back, stopped to switch its engine.
    func set(_ stage: Stage, on: Bool) {
        if on && !canStart(stage) { return }
        let was = listening
        if on {
            if !isOn(stage) { problem = nil }
            // The engine it starts with is the one its menu names.
            engines.hold(stage.model)
            stages.insert(stage)
        } else {
            stages.remove(stage)
        }
        if !isOn(.voice) { outputLevel = 0 }
        if !on {
            markInUse()
            // Its engine, if still waiting its turn, isn't loaded.
            if let package = engines.chosen(stage.model) { engines.cancelWaiting(package) }
        }
        if listening && !was { begin() }
        if !listening && was { end() }
        if isOn(.translate) && translating == nil && !demo { beginTranslating() }
        if !isOn(.translate) && translating != nil { endTranslating() }
        if isOn(.voice) && voicing == nil && !demo { beginVoicing() }
        if !isOn(.voice) && voicing != nil { endVoicing() }
        meter()
    }

    /// Meters the chosen input whenever captioning doesn't hear it (stopped,
    /// or still loading its engine), once the microphone is allowed: asking
    /// is left to Start. Called again when the input changes.
    func meter() {
        let device = defaults.string(forKey: SettingKey.input) ?? ""
        let wanted = !capturing && !(demo && listening)
            && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if wanted, metering != nil, meteredDevice == device { return }
        metering?.stop()
        metering = nil
        if !capturing && !(demo && listening) { inputLevel = 0 }
        guard wanted else { return }
        let capture = AudioCapture()
        do {
            try capture.start(deviceUID: device.isEmpty ? nil : device, samples: { _ in },
                              level: { level in Task { @MainActor in self.showMetered(level, from: capture) } })
            metering = capture
            meteredDevice = device
        } catch {
            // No level then: Start says what's wrong.
        }
    }

    /// A metered level, unless that metering has stopped since.
    private func showMetered(_ level: Float, from capture: AudioCapture) {
        if metering === capture { inputLevel = level }
    }

    func binding(_ stage: Stage) -> Binding<Bool> {
        Binding { self.isOn(stage) } set: { self.set(stage, on: $0) }
    }

    func stopAll() { for stage in Stage.allCases.reversed() { set(stage, on: false) } }

    /// Stops `stage`, lets its run finish with the
    /// engine, then unloads the engine.
    func stopAndUnload(_ stage: Stage, _ package: EnginePackage) async {
        let run = feeding
        set(stage, on: false)
        if !listening { await run?.value }
        await engines.unload(package)
    }

    private func begin() {
        starting = !demo
        feeding = Task { demo ? await feedDemo() : await caption() }
    }

    private func end() {
        feeding?.cancel()
        feeding = nil
        starting = false
        // A captioning run flushes what it heard as it ends.
        if demo { pending = [] }
        inputLevel = 0
        // The demo's voice speaks what its captions say.
        if demo { outputLevel = 0 }
    }

    /// Clears the captions, and Voice's speech with them: what plays now
    /// stops, and nothing made or being made for them is heard.
    func clear() {
        lines = []
        // What Qwen4 heard before is forgotten with them.
        conversation = UUID()
        beginning = nil
        voicePlayback?.dropAll()
    }

    // MARK: The translator's context

    /// Whether the translator chosen is given what was said before.
    var sendsContext: Bool {
        guard !demo, let package = engines.chosen(.translation) else { return false }
        let switches = PatchSwitches(defaults: defaults)
        return ["translation.memory", "translation.context"].compactMap(Patches.named).contains {
            $0.applies(to: package) && switches.isOn($0)
        }
    }

    /// Something was said since the context last started over.
    var hasContext: Bool { beginning == nil && !lines.isEmpty }

    /// When the first sentence of the context was said; nil without one.
    var contextSince: Date? {
        hasContext ? (lines.last(where: \.begins) ?? lines.first)?.said : nil
    }

    /// The next sentence is translated without those before it. Those said
    /// already keep theirs.
    func resetContext() {
        guard hasContext else { return }
        beginning = 0
        beginningKind = hearing
    }

    /// Starts the context over where `start` was heard: with the sentence said
    /// then, if it has finished, else with the first one that does. Those
    /// translated already stay as they are.
    private func begin(_ start: ParticipationStart) {
        // The classifier hears in steps of 1.5 s.
        let at = start.at - 1.5
        guard let index = lines.firstIndex(where: { $0.heardAt.map { $0 >= at } ?? false }) else {
            if hasContext { beginning = max(at, 0.001) }
            beginningKind = start.kind
            return
        }
        // Begun there already, as by a new voice just before a song.
        if let begun = lines[index...].lastIndex(where: \.begins) {
            lines[begun].kind = start.kind
            return
        }
        lines[index].kind = start.kind
        guard index > 0 else { return }
        lines[index].begins = true
        conversation = UUID()
        for i in lines.indices[index...] where lines[i].translation == nil && lines[i].id != translatingLine {
            lines[i].conversation = conversation
        }
    }

    /// Listens for new participations while Caption runs: where a song starts
    /// or ends, and where another voice speaks after a pause, if Qwen3-TTS,
    /// whose voiceprints tell voices apart, is installed.
    private func listenForParticipations(_ listener: ParticipationListener) async {
        var prints: PythonVoiceprints?
        var failed = false
        defer {
            prints?.stop()
            hearing = nil
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            hearing = listener.kind
            // The context's first sentence came before that was known.
            let first = lines.lastIndex(where: \.begins) ?? 0
            if let hearing, lines.indices.contains(first), lines[first].kind == nil, lines[first].heardAt != nil {
                lines[first].kind = hearing
            }
            let wanted = sendsContext && defaults.object(forKey: SettingKey.newContext) as? Bool ?? true
            if wanted, prints == nil, !failed { prints = engines.voiceprints() }
            do {
                let starts = try await listener.starts(voiceprint: wanted ? prints.map { prints in
                    { try await prints.voiceprint($0) }
                } : nil)
                if wanted, !Task.isCancelled { starts.forEach(begin) }
            } catch {
                // Songs are still heard without it.
                guard !Task.isCancelled else { return }
                Logger(subsystem: "com.frifox.livetranslate", category: "participations")
                    .error("No voiceprints: \(error.localizedDescription, privacy: .public)")
                prints?.stop()
                prints = nil
                failed = true
            }
        }
    }

    // MARK: Captions

    /// Listens and captions until stopped: loads GigaAM if it isn't, then
    /// re-recognizes what is still open every half second.
    private func caption() async {
        guard let package = engines.chosen(.recognition) else { return set(.caption, on: false) }
        let loaded = await engines.load(package)
        guard loaded, let recognizer = engines.recognizer(package), !Task.isCancelled else {
            if !Task.isCancelled {
                // The engine's activity shows why, step by step.
                set(.caption, on: false)
            }
            return
        }
        markInUse()
        guard await Self.microphoneAllowed() else {
            problem = "Live Translate may not use the microphone: allow it in System Settings, "
                + "Privacy & Security, Microphone"
            set(.caption, on: false)
            return
        }
        let switches = PatchSwitches(defaults: defaults)
        let cleans = Patches.named("recognition.clean").map { !$0.applies(to: package) || switches.isOn($0) } ?? true
        let listens = RecognitionAdapter(engine: recognizer, cleans: cleans)
        let transcript = Transcript(afterUnchanged: setting(SettingKey.lockAfterUnchanged, or: 3),
                                    afterSilence: setting(SettingKey.lockAfterSilence, or: 7),
                                    splitAfter: splitAfter,
                                    clean: listens.clean)
        // Times are of this run from now on.
        for i in lines.indices { lines[i].heardAt = nil }
        if beginning != nil { beginning = 0 }
        let participations = ParticipationListener()
        let listening = Task { await listenForParticipations(participations) }
        defer { listening.cancel() }
        let capture = AudioCapture()
        var device = defaults.string(forKey: SettingKey.input) ?? ""
        let listen = { [heard] (device: String) in
            try capture.start(deviceUID: device.isEmpty ? nil : device,
                              samples: { [heard] in transcript.add($0); heard.add($0); participations.add($0) },
                              level: { level in Task { @MainActor in self.inputLevel = level } })
        }
        do {
            try listen(device)
            listeningSince = Date()
            capturing = true
            meter()
            starting = false
            while true {
                try await Task.sleep(for: .milliseconds(500))
                // The input chosen while it listens: heard from now on.
                let chosen = defaults.string(forKey: SettingKey.input) ?? ""
                if chosen != device {
                    device = chosen
                    try listen(device)
                }
                // Settings, Caption, Sentences: as set now, while it listens.
                transcript.afterUnchanged = setting(SettingKey.lockAfterUnchanged, or: 3)
                transcript.afterSilence = setting(SettingKey.lockAfterSilence, or: 7)
                transcript.splitAfter = splitAfter
                // Read each time: the language can be changed while it listens.
                var adapter = listens
                adapter.language = speech.tag
                adapter.dropsInventedEnglish = dropsInventedEnglish(package)
                let heard = try await transcript.step { [adapter] in try await adapter.words($0, start: $1) }
                finish(heard.final)
                participations.heard(heard.final)
                pending = heard.open
            }
        } catch is CancellationError {
            // Stopped.
        } catch {
            problem = error.localizedDescription
            if !recognizer.alive {
                engines.inUse.remove(package.id)
                engines.lost(package, error.localizedDescription)
            }
        }
        capture.stop()
        capturing = false
        finish(transcript.flush())
        pending = []
        inputLevel = 0
        meter()
        if !Task.isCancelled { set(.caption, on: false) }
    }

    /// When a comma splits a long sentence, as set now; never (0) for a
    /// translator that forgets the part before: on its own, a part is
    /// translated as a sentence.
    private var splitAfter: Double {
        let seconds = setting(SettingKey.splitAfter, or: SettingKey.standardSplit)
        guard seconds <= SettingKey.longestSplit, let package = engines.chosen(.translation),
              let memory = Patches.named("translation.memory"), memory.applies(to: package),
              PatchSwitches(defaults: defaults).isOn(memory) else { return 0 }
        return seconds
    }

    private func dropsInventedEnglish(_ package: EnginePackage) -> Bool {
        speech.tag == "ru" && Patches.named("recognition.foreign").map {
            $0.applies(to: package) && PatchSwitches(defaults: defaults).isOn($0)
        } ?? false
    }

    // MARK: A voice from what Caption hears

    /// Why a voice can't be taken from the input now.
    var whyNotTakeVoice: String? {
        if demo { return "A voice can't be taken in Demo mode" }
        if !capturing { return "Start Caption first: the voice is taken from what it hears" }
        // A cloud captioner hears one stream: a clip of it can't be heard again.
        if engines.chosen(.recognition)?.cloud != nil { return "A voice is taken with a caption engine on this Mac" }
        if takingVoice != nil { return "A voice is being taken" }
        return nil
    }

    /// Keeps `seconds` of what Caption hears and captions it: its speech, from
    /// the first word to the last, as a WAV file the caller deletes, and the
    /// words said. Throws if Caption stops, or too little was said.
    func takeVoice(seconds: Double = VoiceClip.longest) async throws -> (clip: URL, voice: HeardVoice) {
        guard whyNotTakeVoice == nil, let package = engines.chosen(.recognition),
              let recognizer = engines.recognizer(package)
        else { throw TakeError.notListening }
        takingVoice = 0
        heard.start()
        defer {
            heard.stop()
            takingVoice = nil
        }
        let rate = Double(AudioCapture.sampleRate)
        while Double(heard.count) < seconds * rate {
            try await Task.sleep(for: .milliseconds(100))
            guard capturing else { throw TakeError.notListening }
            takingVoice = min(seconds, Double(heard.count) / rate)
        }
        // No more than asked for: a clip may be no longer.
        let audio = Array(heard.stop().prefix(Int(seconds * rate)))
        // The words as said, disfluencies too: they go with the audio.
        let words = try await RecognitionAdapter(engine: recognizer, cleans: false,
                                                 dropsInventedEnglish: dropsInventedEnglish(package),
                                                 language: speech.tag).words(audio)
        guard let voice = HeardVoice.spoken(words, duration: Double(audio.count) / rate),
              voice.seconds >= VoiceClip.shortest
        else { throw TakeError.tooLittle }
        let clip = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        let range = Int(voice.start * rate) ..< min(audio.count, Int(voice.end * rate))
        try VoiceClip.write(Array(audio[range]), rate: rate, to: clip)
        return (clip, voice)
    }

    enum TakeError: LocalizedError {
        case notListening, tooLittle

        var errorDescription: String? {
            switch self {
            case .notListening: "Caption stopped: start it, then try again"
            case .tooLittle:
                "Less than \(Int(VoiceClip.shortest)) s of speech was heard: try again while they speak"
            }
        }
    }

    // MARK: Typed captions

    /// Why typed text can't be translated now, if it can't: Translate runs,
    /// or can start on its own.
    var whyNotTyped: String? {
        if demo { return "Typed text isn't translated in Demo mode" }
        return isOn(.translate) ? nil : whyNot(.translate)
    }

    /// Russian typed in place of speech (the Live page's ⋯ button): each of
    /// its sentences joins the captions as a finished one does, to be
    /// translated, and spoken if Voice runs. Translate starts if it isn't
    /// running; Caption stays as it is.
    func type(_ text: String) {
        let sentences = text.split(whereSeparator: \.isNewline)
            .flatMap { TranslationAdapter.sentences(String($0), minWords: 1) }
        guard !sentences.isEmpty, whyNotTyped == nil else { return }
        if !isOn(.translate) { set(.translate, on: true) }
        finish(sentences.map { Sentence($0, start: 0, end: 0, complete: true) }, typed: true)
    }

    /// Finished sentences join the captions, and Translate's queue.
    private func finish(_ sentences: [Sentence], typed: Bool = false) {
        for sentence in sentences {
            var line = CaptionLine(source: sentence.text, continues: sentence.continues,
                                   heardAt: typed ? nil : sentence.start)
            // Not between the parts of one sentence.
            if let at = beginning, at == 0 || line.heardAt.map({ $0 >= at }) ?? false, lines.last?.continues != true {
                beginning = nil
                line.begins = !lines.isEmpty
                line.kind = typed ? nil : beginningKind
                conversation = UUID()
            }
            if lines.isEmpty, !typed { line.kind = hearing }
            line.conversation = conversation
            if let heardAt = line.heardAt { line.said = min(listeningSince + heardAt, line.said) }
            lines.append(line)
            translationQueue?.yield(line.id)
        }
    }

    // MARK: Translation

    private func beginTranslating() {
        let (queue, continuation) = AsyncStream.makeStream(of: UUID.self)
        translationQueue = continuation
        translateStarting = true
        translating = Task { await translate(queue) }
    }

    private func endTranslating() {
        translationQueue?.finish()
        translationQueue = nil
        translating?.cancel()
        translating = nil
        translatingLine = nil
        translateStarting = false
    }

    /// Loads the translator if it isn't, then translates each sentence
    /// finished from now on, in order, into the chosen language: shown piece
    /// by piece as it is decoded.
    private func translate(_ queue: AsyncStream<UUID>) async {
        guard let package = engines.chosen(.translation) else { return set(.translate, on: false) }
        let loaded = await engines.load(package)
        guard loaded, let translator = engines.translator(package), !Task.isCancelled else {
            if !Task.isCancelled {
                // The engine's activity shows why, step by step.
                set(.translate, on: false)
            }
            return
        }
        translateStarting = false
        markInUse()
        let switches = PatchSwitches(defaults: defaults)
        // A patch is on if it is one of this engine's and switched on.
        let on = { (id: String) in
            Patches.named(id).map { $0.applies(to: package) && switches.isOn($0) } ?? false
        }
        let adapter = TranslationAdapter(engine: translator, splits: on("translation.split"),
                                         short: on("translation.short"), repetition: on("translation.repetition"),
                                         verses: on("translation.verse"),
                                         glossary: on(Glossary.patch) ? Glossary.load(defaults) : nil,
                                         context: Patches.named("translation.context").map { patch in
                                             on(patch.id) ? patch.amount?.value(defaults) ?? 0 : 0
                                         } ?? 0)
        // The message shown is of a sentence left out: gone once one isn't.
        var skipping = false
        do {
            for await id in queue {
                guard let index = lines.firstIndex(where: { $0.id == id }) else { continue }
                let source = lines[index].source
                // The lines before it in its participation, for the context
                // patch: as many as it could use.
                let first = lines[...index].lastIndex(where: \.begins) ?? 0
                let before = lines[first ..< index].suffix(adapter.context).map(\.source)
                let target = targetLanguage.tag
                translatingLine = id
                var adapter = adapter
                adapter.conversation = on("translation.memory") ? lines[index].conversation.uuidString : nil
                let translation: LiveTranslateKit.Translation
                do {
                    translation = try await adapter.translate(source, from: speech.tag, to: target,
                                                              before: before) { partial in
                        Task { @MainActor in self.showTranslation(partial, of: id, partial: true) }
                    }
                } catch let error as PythonWorker.WorkerError where error.skipped != nil {
                    // A cloud translator couldn't have this one: the next may do.
                    translatingLine = nil
                    problem = error.skipped
                    skipping = true
                    showTranslation("", of: id, partial: false)
                    continue
                }
                translatingLine = nil
                if skipping { problem = nil }
                skipping = false
                showTranslation(translation.text, of: id, partial: false, fellBack: translation.fellBack)
                voiceQueue?.yield(id)
            }
        } catch is CancellationError {
            // Stopped.
        } catch {
            problem = error.localizedDescription
            if !translator.alive {
                engines.inUse.remove(package.id)
                engines.lost(package, error.localizedDescription)
            }
            if !Task.isCancelled { set(.translate, on: false) }
        }
    }

    private func showTranslation(_ text: String, of id: UUID, partial: Bool, fellBack: Bool = false) {
        guard !partial || translatingLine == id, let index = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[index].translation = text
        lines[index].fellBack = fellBack
    }

    // MARK: Voice

    /// Loads, one after another, the engine of each stage set to load and
    /// start when the app starts (Settings, General), and starts it once
    /// loaded: those stages only.
    func loadAtStart() async {
        guard !demo else { return }
        // All at once: each stage's button shows "Waiting…" until its engine's
        // turn to load (Caption's first, then Translate's, then Voice's).
        for stage in Stage.allCases {
            let key = SettingKey.loadAtStart(stage)
            let on = defaults.object(forKey: key) as? Bool ?? SettingKey.loadsAtStartByDefault(stage)
            guard on, let package = engines.chosen(stage.model), engines.isSetUp(package) else { continue }
            if !isOn(stage) && canStart(stage) { set(stage, on: true) }
        }
    }

    /// Lets the sentence being spoken finish, then stops Voice: no sentence
    /// after it is generated or played.
    func finishVoicing() {
        guard voicing != nil, !voiceEnding else { return }
        voiceEnding = true
        // Wakes the voice if it's waiting for a sentence: it stops at the next one it takes.
        voiceQueue?.yield(UUID())
    }

    private func beginVoicing() {
        voiceEnding = false
        let (queue, continuation) = AsyncStream.makeStream(of: UUID.self)
        voiceQueue = continuation
        voiceStarting = true
        voicing = Task { await voice(queue) }
    }

    private func endVoicing() {
        voiceQueue?.finish()
        voiceQueue = nil
        voicing?.cancel()
        voicing = nil
        voiceStarting = false
        voiceEnding = false
        voicePlaying = false
        outputLevel = 0
        speaking = nil
    }

    /// Loads the voice if it isn't, then speaks each translation finished from
    /// now on, in order, on the chosen output: each one's audio plays as it is
    /// generated, after the one before.
    private func voice(_ queue: AsyncStream<UUID>) async {
        guard let package = engines.chosen(.voice) else { return set(.voice, on: false) }
        let loaded = await engines.load(package)
        guard loaded, let speaker = engines.speaker(package), !Task.isCancelled else {
            if !Task.isCancelled {
                // The engine's activity shows why, step by step.
                set(.voice, on: false)
            }
            return
        }
        voiceStarting = false
        markInUse()
        let playback = AudioPlayback()
        let device = defaults.string(forKey: SettingKey.output) ?? ""
        do {
            try playback.start(deviceUID: device.isEmpty ? nil : device, sampleRate: speaker.sampleRate,
                               level: { level in Task { @MainActor in self.showOutput(level) } },
                               playing: { id in
                                   // In order: each change after the one before.
                                   DispatchQueue.main.async { MainActor.assumeIsolated { self.showSpeaking(id) } }
                               },
                               busy: { busy in
                                   DispatchQueue.main.async {
                                       MainActor.assumeIsolated { self.voicePlaying = busy && self.voicing != nil }
                                   }
                               })
            voicePlayback = playback
            // Sentences to speak before the next from the queue: those whose
            // audio was dropped when the voice changed, to speak again in it.
            var again: [UUID] = []
            var sentences = queue.makeAsyncIterator()
            var voiceID = chosenVoiceID
            while true {
                let id: UUID
                if !again.isEmpty {
                    id = again.removeFirst()
                } else if let next = await sentences.next() {
                    id = next
                } else {
                    break
                }
                if voiceEnding {
                    // Paused: what's playing finishes, nothing after it starts.
                    await playback.drained()
                    if !Task.isCancelled { set(.voice, on: false) }
                    break
                }
                if chosenVoiceID != voiceID {
                    // Another voice: what was made in the old one and isn't heard
                    // yet is made again in the new one.
                    voiceID = chosenVoiceID
                    again = playback.dropUnheard() + [id] + again
                    continue
                }
                // The translation as it reads, without the marks the Live page
                // adds to it: those are for the eye.
                guard let index = lines.firstIndex(where: { $0.id == id }),
                      let text = lines[index].translation, !text.isEmpty,
                      let voice = engines.voices.chosen(voiceID) else { continue }
                // The rest of a split sentence follows its first part closely.
                let follows = index > 0 && lines[index - 1].continues
                let request = SpeechRequest(text: text, language: targetLanguage.voice, voice: .cloned(voice.folder.path))
                var first = true
                var changed = false
                for try await piece in speaker.synthesize(request) {
                    // Cleared: its line is gone, so nothing more of it is made.
                    guard lines.contains(where: { $0.id == id }) else { break }
                    // Another voice before this sentence is heard: made again in it.
                    if chosenVoiceID != voiceID, playback.current != id {
                        changed = true
                        break
                    }
                    if first {
                        // The pause after the sentence before, if that is still
                        // playing or just ended: as set now, from this sentence.
                        let pause = defaults.object(forKey: SettingKey.sentencePause) as? Double
                            ?? SettingKey.standardSentencePause
                        playback.pause(follows ? min(pause, SettingKey.partPause) : pause)
                        first = false
                    }
                    playback.play(piece, tag: id)
                }
                try Task.checkCancellation()
                if changed {
                    voiceID = chosenVoiceID
                    again = playback.dropUnheard().filter { $0 != id } + [id] + again
                }
            }
        } catch is CancellationError {
            // Stopped.
        } catch {
            problem = error.localizedDescription
            if !speaker.alive {
                engines.inUse.remove(package.id)
                engines.lost(package, error.localizedDescription)
            }
            if !Task.isCancelled { set(.voice, on: false) }
        }
        if voicePlayback === playback { voicePlayback = nil }
        playback.stop()
        outputLevel = 0
        speaking = nil
    }

    /// The voice chosen now, by id.
    private var chosenVoiceID: String? { engines.voices.chosen(defaults.string(forKey: SettingKey.voice))?.id }

    /// Another voice was chosen: what Voice made in the old one and hasn't
    /// played yet is made again in it.
    func voiceChanged() {
        // Wakes the voice if it's waiting for a sentence: it sees the change.
        voiceQueue?.yield(UUID())
    }

    /// What a voice's sample says: Genesis 1:1 (King James).
    static let sample = "In the beginning God created the heaven and the earth."

    /// Plays `voice` saying the sample on the chosen output, loading the voice
    /// engine if it isn't; again for the same voice, stops it.
    func audition(_ voice: ClonedVoice) {
        let same = auditioning == voice.id
        audition?.cancel()
        audition = nil
        auditioning = nil
        guard !same, let package = engines.chosen(.voice) else { return }
        auditioning = voice.id
        audition = Task {
            await play(Self.sample, in: voice, on: package)
            if auditioning == voice.id {
                auditioning = nil
                audition = nil
            }
        }
    }

    private func play(_ text: String, in voice: ClonedVoice, on package: EnginePackage) async {
        guard await engines.load(package), let speaker = engines.speaker(package), !Task.isCancelled else { return }
        let playback = AudioPlayback()
        let device = defaults.string(forKey: SettingKey.output) ?? ""
        do {
            try playback.start(deviceUID: device.isEmpty ? nil : device, sampleRate: speaker.sampleRate, level: { _ in })
            let request = SpeechRequest(text: text, language: "English", voice: .cloned(voice.folder.path))
            for try await piece in speaker.synthesize(request) { playback.play(piece) }
            try Task.checkCancellation()
            await withTaskCancellationHandler { await playback.drained() } onCancel: { playback.stop() }
        } catch is CancellationError {
            // Stopped.
        } catch {
            problem = error.localizedDescription
        }
        playback.stop()
    }

    private func showSpeaking(_ id: UUID?) {
        speaking = voicing == nil ? nil : id
    }

    private func showOutput(_ level: Float) {
        if voicing != nil { outputLevel = level }
    }

    private func setting(_ key: String, or fallback: Double) -> Double {
        defaults.object(forKey: key) as? Double ?? fallback
    }

    private static func microphoneAllowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }

    // MARK: Demo

    /// Sample captions spoken word by word, for trying the window without models.
    private func feedDemo() async {
        while !Task.isCancelled {
            for (source, translation) in Self.demoScript {
                var said = ""
                for word in source.split(separator: " ") {
                    guard await pause(0.28) else { return }
                    inputLevel = .random(in: 0.35 ... 0.8)
                    if isOn(.caption) {
                        said += (said.isEmpty ? "" : " ") + word
                        pending = [said]
                    }
                }
                guard await pause(0.4) else { return }
                inputLevel = 0.05
                guard isOn(.caption) else { continue }
                lines.append(CaptionLine(source: said))
                pending = []
                let index = lines.count - 1
                guard await pause(0.6) else { return }
                if isOn(.translate), lines.indices.contains(index) { lines[index].translation = translation }
                if isOn(.voice) { outputLevel = .random(in: 0.4 ... 0.7) }
            }
        }
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        if isOn(.voice) && outputLevel > 0 { outputLevel = max(0, outputLevel - 0.15) }
        return !Task.isCancelled
    }

    private static let demoScript = [
        ("Добрый день, дорогие братья и сёстры.", "Good afternoon, dear brothers and sisters."),
        ("Сегодня мы откроем Евангелие от Иоанна, третью главу.", "Today we will open the Gospel of John, chapter three."),
        ("Давайте прочитаем шестнадцатый стих вместе.", "Let us read the sixteenth verse together."),
        ("Это слово обращено к каждому из нас.", "This word is addressed to each of us."),
        ("Спасибо, что вы сегодня здесь.", "Thank you for being here today."),
    ]
}


/// Samples from the audio thread, kept only between start and stop.
final class HeardAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var keeping = false

    var count: Int { lock.withLock { samples.count } }

    func start() { lock.withLock { samples = []; keeping = true } }

    /// Stops keeping: what was kept.
    @discardableResult
    func stop() -> [Float] {
        lock.withLock {
            keeping = false
            defer { samples = [] }
            return samples
        }
    }

    func add(_ new: [Float]) {
        lock.withLock { if keeping { samples += new } }
    }
}
