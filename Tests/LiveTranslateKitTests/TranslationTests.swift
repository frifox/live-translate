import Foundation
import Testing
@testable import LiveTranslateKit

/// Stands in for MADLAD: "[en] <text>", one word per piece, and every source
/// it was given.
private final class EchoTranslator: TranslationEngine, @unchecked Sendable {
    let kind = EngineKind.python
    let lock = NSLock()
    var given: [String] = []
    var contexts: [String?] = []
    let output: (String) -> String

    init(output: @escaping (String) -> String = { $0 }) { self.output = output }

    func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws {}
    func unload() async {}

    func translate(_ text: String, from source: String, to language: String,
                   context: String?) -> AsyncThrowingStream<String, Error> {
        lock.withLock { given.append(text); contexts.append(context) }
        let words = "[\(language)] \(output(text))".split(separator: " ")
        return AsyncThrowingStream { continuation in
            for word in words { continuation.yield(word + " ") }
            continuation.finish()
        }
    }
}

/// Gives "20 Many of the Jews", one word per piece, as MADLAD did.
private final class TranslatorWithoutTag: TranslationEngine, @unchecked Sendable {
    let kind = EngineKind.python
    func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws {}
    func unload() async {}
    func translate(_ text: String, from source: String, to language: String,
                   context: String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            for word in ["20 ", "Many ", "of ", "the ", "Jews"] { continuation.yield(word) }
            continuation.finish()
        }
    }
}

private final class Pieces: @unchecked Sendable {
    let lock = NSLock()
    var all: [String] = []
    func add(_ piece: String) { lock.withLock { all.append(piece) } }
}

struct TranslationTests {
    /// Each translator has languages to translate into, English among them,
    /// and every one the workers' prompts name; Voice speaks only those.
    @Test func everyTranslatorSaysWhatItTranslatesInto() throws {
        let names = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("python/engines/_qwen4.py"), encoding: .utf8)
        for package in EngineCatalog.all where package.model == .translation {
            #expect(package.languages.contains("en"), "\(package.name)")
            for tag in package.languages {
                #expect(names.contains("\"\(tag)\": \""), "\(package.name): \(tag) has no name in _qwen4.NAMES")
            }
        }
        #expect(Set(EngineCatalog.qwen3TTS.languages).isSubset(of: EngineCatalog.widelyTranslated))
        #expect(Set(["en", "ru", "ro"]).isSubset(of: EngineCatalog.higgsTTS.languages))
        #expect(EngineCatalog.higgsTTS.languages.count == 39)
        #expect(EngineCatalog.higgsTTS.standardWeights?.locator == "bosonai/higgs-tts-3-4b@239f63fb7b02b1aa085f98d9efae5e35cc5523e8")
        #expect(!EngineCatalog.hyMT.languages.contains("ro"))
    }

    @Test func pinnedWeightsNameTheirRevisionAndFiles() throws {
        let weights = try #require(EngineCatalog.qwen4.standardWeights)
        #expect(weights.locator == "unsloth/Qwen4-35B-A3B-GGUF@3260a77d6f04ad2a5b227b1915b6a1d148140fad"
            + "#UD-Q4_K_XL/*.gguf")
        #expect(EngineCatalog.qwen4.weights.count == 23)
        #expect(Set(EngineCatalog.qwen4.weights.map(\.id)).count == 23)
        #expect(EngineCatalog.translateGemma.weights("12b-4bit")?.locator == "mlx-community/translategemma-12b-it-4bit")
        #expect(EngineCatalog.named("qwen4-35b-a3b-gguf") == EngineCatalog.qwen4, "installed under this id")
        #expect(EngineCatalog.qwen4.runtime?.program?.url.scheme == "https")
    }

    @Test func qwen4KeepsItsConversationAndHasItsPatches() async throws {
        let ids = Set(Patches.of(EngineCatalog.qwen4).map(\.id))
        #expect(ids == ["translation.glossary", "translation.repetition", "translation.memory"])
        #expect(Patches.named("translation.memory")?.standard == true)
        let engine = EchoTranslator()
        var adapter = TranslationAdapter(engine: engine, conversation: "A")
        _ = try await adapter.translate("Её зовут Вера.", to: "en")
        adapter.conversation = nil
        _ = try await adapter.translate("Ей восемьдесят два года.", to: "en")
        #expect(engine.contexts == ["A", nil])
    }

    @Test func deepSeekComesInTwoSizesOfOneRepository() {
        let weights = EngineCatalog.deepSeekLocal.weights
        #expect(weights.map(\.id) == ["ud-iq1_s", "ud-q4_k_xl"])
        #expect(Set(weights.map(\.repository)).count == 1)
        #expect(weights.allSatisfy { $0.revision?.count == 40 })
        #expect(EngineCatalog.deepSeekLocal.standardWeights?.id == "ud-iq1_s")
    }

    @Test func translatorsAreGrouped() {
        let names = { (group: EnginePackage.Group) in
            EngineCatalog.of(.translation).filter { $0.group == group }.map(\.tabName)
        }
        #expect(names(.cloud) == ["Luna", "Haiku", "DeepSeek"])
        #expect(EngineCatalog.of(.translation).filter { $0.group == .local } == [EngineCatalog.qwen4, EngineCatalog.deepSeekLocal])
        #expect(EngineCatalog.of(.translation).filter { $0.group == .special }
            == [EngineCatalog.madlad, EngineCatalog.hyMT, EngineCatalog.translateGemma])
        #expect(EngineCatalog.of(.translation).allSatisfy { $0.group != nil })
    }

    @Test func cloudTranslatorsAreInterpretersWithAKey() {
        for package in EngineCatalog.cloudTranslators {
            #expect(package.weights.isEmpty && package.runtime?.requirements.count == 1)
            #expect(Set(Patches.of(package).map(\.id))
                == ["translation.glossary", "translation.repetition", "translation.memory"])
        }
        #expect(EngineCatalog.claudeHaiku.cloud?.locator == "anthropic:claude-haiku-5-5")
        #expect(APIKeys.cleaned("  sk-test-0123456789abcdef\n") == "sk-test-0123456789abcdef")
        #expect(APIKeys.cleaned("hf_0123456789abcdefghij") == nil)
        #expect(APIKeys.hint("sk-test-0123456789abcdef") == "…cdef")
    }

    @Test func aSentenceLeftOutIsToldFromAFailure() {
        typealias E = PythonWorker.WorkerError
        #expect(E.failed("Skipped: OpenAI is busy: a sentence was left out").skipped == "OpenAI is busy: a sentence was left out")
        #expect(E.failed("OpenAI doesn't accept the API key").skipped == nil)
        #expect(E.exited("Skipped: x").skipped == nil)
    }

    @Test func newTranslatorsShareThePatchesButVerseNumbers() {
        for package in [EngineCatalog.translateGemma, EngineCatalog.hyMT] {
            let ids = Set(Patches.of(package).map(\.id))
            #expect(ids == ["translation.glossary", "translation.repetition", "translation.split",
                            "translation.short", "translation.context"])
        }
        #expect(Patches.of(EngineCatalog.madlad).contains { $0.id == "translation.verse" })
    }

    @Test func splitsAfterSentenceEnds() {
        #expect(TranslationAdapter.sentences("Добрый день. Как ваши дела? Всё хорошо… Идём домой!")
            == ["Добрый день.", "Как ваши дела?", "Всё хорошо…", "Идём домой!"])
    }

    @Test func oneWordPiecesJoinTheSentenceBefore() {
        #expect(TranslationAdapter.sentences("Он сказал. Да. И ушёл домой.") == ["Он сказал. Да.", "И ушёл домой."])
        #expect(TranslationAdapter.sentences("Да. Он пришёл.") == ["Да.", "Он пришёл."])
    }

    @Test func knowsShortReplies() {
        #expect(TranslationAdapter.shortReply("Аминь.") == "Amen.")
        #expect(TranslationAdapter.shortReply("Слава Богу!") == "Praise God.")
        #expect(TranslationAdapter.shortReply("Аминь, братья.") == nil)
    }

    @Test func translatesEachSentenceAlone() async throws {
        let engine = EchoTranslator()
        let adapter = TranslationAdapter(engine: engine)
        let text = try await adapter.translate("Он пришёл. Аминь. Мы пели вместе.", to: "en").text
        #expect(engine.given == ["Он пришёл. Аминь.", "Мы пели вместе."])
        #expect(text == "[en] Он пришёл. Аминь. [en] Мы пели вместе.")
    }

    @Test func shortRepliesSkipTheModel() async throws {
        let engine = EchoTranslator()
        #expect(try await TranslationAdapter(engine: engine).translate("Аминь.", to: "en").text == "Amen.")
        #expect(engine.given.isEmpty)
        // Only into English; and the patch can be turned off.
        #expect(try await TranslationAdapter(engine: engine).translate("Аминь.", to: "de").text == "[de] Аминь.")
        #expect(try await TranslationAdapter(engine: engine, short: false).translate("Аминь.", to: "en").text
            == "[en] Аминь.")
        // Only from Russian: "Да." said in Ukrainian goes to the model.
        #expect(try await TranslationAdapter(engine: engine).translate("Да.", from: "uk", to: "en").text
            == "[en] Да.")
    }

    @Test func collapsesRepeats() async throws {
        let engine = EchoTranslator { _ in "and and and and and he said" }
        #expect(try await TranslationAdapter(engine: engine).translate("И сказал.", to: "en").text == "[en] and he said")
        #expect(try await TranslationAdapter(engine: engine, repetition: false).translate("И сказал.", to: "en").text
            == "[en] and and and and and he said")
    }

    @Test func removesAnAddedVerseNumber() {
        let source = "Эту надпись читали многие из иудеев."
        #expect(TranslationAdapter.withoutVerseNumber("20 Many of the Jews read this inscription.", source: source)
            == "Many of the Jews read this inscription.")
        // Spoken, or counting what follows: kept.
        #expect(TranslationAdapter.withoutVerseNumber("2 others were crucified.", source: "2 других распяли.")
            == "2 others were crucified.")
        #expect(TranslationAdapter.withoutVerseNumber("2 Others came.", source: "Пришли 2 других.")
            == "2 Others came.")
        #expect(TranslationAdapter.withoutVerseNumber("20 people came.", source: "Пришли двадцать человек.")
            == "20 people came.")
        #expect(TranslationAdapter.withoutVerseNumber("Many came.", source: source) == "Many came.")
    }

    @Test func removesVerseNumbersWithinTheText() {
        let source = "Быв послушным даже до смерти и смерти крестной, посему и Бог превознёс Его"
        #expect(TranslationAdapter.withoutVerseNumber(
            "Who was obedient unto death, even death on a cross: 11 Wherefore God also hath highly exalted him",
            source: source)
            == "Who was obedient unto death, even death on a cross: Wherefore God also hath highly exalted him")
        #expect(TranslationAdapter.withoutVerseNumber("9 Wherefore God. 10 That at the name; 11 And every tongue",
                                                      source: source)
            == "Wherefore God. That at the name; And every tongue")
        // In the source, a reference, or counting: kept.
        #expect(TranslationAdapter.withoutVerseNumber("He came. 12 Apostles followed.", source: "Он пришёл. 12 апостолов.")
            == "He came. 12 Apostles followed.")
        #expect(TranslationAdapter.withoutVerseNumber("See John 3:16 For God so loved", source: source)
            == "See John 3:16 For God so loved")
        #expect(TranslationAdapter.withoutVerseNumber("He came. 20 people followed.", source: source)
            == "He came. 20 people followed.")
        // While it streams, held back until the word after it shows.
        #expect(TranslationAdapter.withoutTrailingNumber("death on a cross: 11") == "death on a cross:")
        #expect(TranslationAdapter.withoutTrailingNumber("death on a cross: 11 ") == "death on a cross:")
        #expect(TranslationAdapter.withoutTrailingNumber("a cross: 11 Wherefore") == "a cross: 11 Wherefore")
        #expect(TranslationAdapter.withoutTrailingNumber("about 20") == "about 20")
    }

    @Test func glossaryReplacesWholeWords() async throws {
        let glossary = Glossary.standard
        #expect(glossary.apply("Allah loves you. Allah's word, by Allah.") == "God loves you. God's word, by God.")
        // A word that only starts with it stays.
        #expect(glossary.apply("Allahabad") == "Allahabad")
        // Phrases, and text a pattern would read as one.
        let more = Glossary([.init(from: "the Holy Ghost", to: "the Holy Spirit"), .init(from: "a.m.", to: "$1 am")])
        #expect(more.apply("by the Holy Ghost at 9 a.m.") == "by the Holy Spirit at 9 $1 am")
        // An empty entry does nothing.
        #expect(Glossary([.init(from: " ", to: "x")]).apply("Allah") == "Allah")
        let engine = EchoTranslator { _ in "Allah is love." }
        #expect(try await TranslationAdapter(engine: engine, glossary: glossary).translate("Бог есть любовь.", to: "en").text
            == "[en] God is love.")
        #expect(try await TranslationAdapter(engine: engine).translate("Бог есть любовь.", to: "en").text
            == "[en] Allah is love.")
    }

    @Test func glossaryIsKeptInSettings() {
        let defaults = UserDefaults(suiteName: "GlossaryTests")!
        defaults.removePersistentDomain(forName: "GlossaryTests")
        #expect(Glossary.load(defaults) == .standard)
        let saved = Glossary([.init(from: "Allah", to: "God"), .init(from: "Isa", to: "Jesus")])
        saved.save(defaults)
        #expect(Glossary.load(defaults) == saved)
        defaults.removePersistentDomain(forName: "GlossaryTests")
    }

    @Test func verseNumbersNeverShow() async throws {
        let bare = TranslatorWithoutTag()
        let shown = Pieces()
        let clean = try await TranslationAdapter(engine: bare).translate("Многие из иудеев.", to: "en") {
            shown.add($0)
        }.text
        #expect(clean == "Many of the Jews")
        #expect(!shown.all.contains { $0.contains("20") })
        #expect(try await TranslationAdapter(engine: bare, verses: false).translate("Многие из иудеев.", to: "en").text
            == "20 Many of the Jews")
    }

    @Test func withTheSentencesBeforeKeepsTheLastWhenTheyMatch() async throws {
        let engine = EchoTranslator { $0.uppercased() }
        let adapter = TranslationAdapter(engine: engine, context: 2)
        let translation = try await adapter.translate("Он взял его.", to: "en",
                                                      before: ["Пётр пришёл.", "Иисус дал ему хлеб. Он сел."])
        // The two sentences just before, then its own.
        #expect(engine.given == ["Иисус дал ему хлеб. Он сел. Он взял его."])
        #expect(translation == Translation("ОН ВЗЯЛ ЕГО."))
    }

    @Test func withTheSentencesBeforeFallsBackWhenTheyDont() async throws {
        // Merges what it is given into one sentence: the last can't be told apart.
        let engine = EchoTranslator { $0.replacingOccurrences(of: ". ", with: ", ") }
        let pieces = Pieces()
        let translation = try await TranslationAdapter(engine: engine, context: 1)
            .translate("Он взял его.", to: "en", before: ["Он сел."]) { pieces.add($0) }
        #expect(engine.given == ["Он сел. Он взял его.", "Он взял его."])
        #expect(translation == Translation("[en] Он взял его.", fellBack: true))
        // Kept or redone only once whole: nothing shows before.
        #expect(pieces.all.isEmpty)
    }

    @Test func aSentenceBeforeEndingWithAColonStillSplitsOff() async throws {
        // A verse ending with ":" read as one sentence with the next: the
        // whole translation, the verse before included, was kept.
        let engine = EchoTranslator { $0.uppercased() }
        let translation = try await TranslationAdapter(engine: engine, context: 1)
            .translate("Он, будучи образом Божиим, не почитал хищением быть равным Богу;", to: "en",
                       before: ["Ибо в вас должны быть те же чувствования, какие и во Христе Иисусе:"])
        #expect(engine.given == ["Ибо в вас должны быть те же чувствования, какие и во Христе Иисусе. "
                                 + "Он, будучи образом Божиим, не почитал хищением быть равным Богу;"])
        #expect(translation == Translation("ОН, БУДУЧИ ОБРАЗОМ БОЖИИМ, НЕ ПОЧИТАЛ ХИЩЕНИЕМ БЫТЬ РАВНЫМ БОГУ;"))
    }

    @Test func aSentenceBeforeThatWontSplitOffIsLeftOut() async throws {
        // "Да." rides with the sentence before it, which so splits in two:
        // its translation couldn't be lined up with the input. Alone.
        let engine = EchoTranslator()
        let translation = try await TranslationAdapter(engine: engine, context: 1)
            .translate("Он пошёл.", to: "en", before: ["Он сел. Да."])
        #expect(engine.given == ["Он пошёл."])
        #expect(translation == Translation("[en] Он пошёл.", fellBack: true))
    }

    @Test func theFirstSentenceHasNothingBefore() async throws {
        let engine = EchoTranslator()
        let translation = try await TranslationAdapter(engine: engine, context: 2).translate("Он пришёл.", to: "en")
        #expect(engine.given == ["Он пришёл."])
        #expect(translation == Translation("[en] Он пришёл."))
    }

    @Test func givesTheTranslationSoFar() async throws {
        let pieces = Pieces()
        _ = try await TranslationAdapter(engine: EchoTranslator()).translate("Он пришёл. Мы пели.", to: "en") {
            pieces.add($0)
        }
        #expect(pieces.all.first == "[en] ")
        #expect(pieces.all.contains("[en] Он пришёл. [en] "))
        #expect(pieces.all.last == "[en] Он пришёл. [en] Мы пели.")
    }
}
