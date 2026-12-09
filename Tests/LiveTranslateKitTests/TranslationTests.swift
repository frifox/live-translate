import Foundation
import Testing
@testable import LiveTranslateKit

/// Stands in for MADLAD: "[en] <text>", one word per piece, and every source
/// it was given.
private final class EchoTranslator: TranslationEngine, @unchecked Sendable {
    let kind = EngineKind.python
    let lock = NSLock()
    var given: [String] = []
    let output: (String) -> String

    init(output: @escaping (String) -> String = { $0 }) { self.output = output }

    func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws {}
    func unload() async {}

    func translate(_ text: String, to language: String) -> AsyncThrowingStream<String, Error> {
        lock.withLock { given.append(text) }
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
    func translate(_ text: String, to language: String) -> AsyncThrowingStream<String, Error> {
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
        let text = try await adapter.translate("Он пришёл. Аминь. Мы пели вместе.", to: "en")
        #expect(engine.given == ["Он пришёл. Аминь.", "Мы пели вместе."])
        #expect(text == "[en] Он пришёл. Аминь. [en] Мы пели вместе.")
    }

    @Test func shortRepliesSkipTheModel() async throws {
        let engine = EchoTranslator()
        #expect(try await TranslationAdapter(engine: engine).translate("Аминь.", to: "en") == "Amen.")
        #expect(engine.given.isEmpty)
        // Only into English; and the patch can be turned off.
        #expect(try await TranslationAdapter(engine: engine).translate("Аминь.", to: "de") == "[de] Аминь.")
        #expect(try await TranslationAdapter(engine: engine, short: false).translate("Аминь.", to: "en")
            == "[en] Аминь.")
    }

    @Test func collapsesRepeats() async throws {
        let engine = EchoTranslator { _ in "and and and and and he said" }
        #expect(try await TranslationAdapter(engine: engine).translate("И сказал.", to: "en") == "[en] and he said")
        #expect(try await TranslationAdapter(engine: engine, repetition: false).translate("И сказал.", to: "en")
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

    @Test func verseNumbersNeverShow() async throws {
        let bare = TranslatorWithoutTag()
        let shown = Pieces()
        let clean = try await TranslationAdapter(engine: bare).translate("Многие из иудеев.", to: "en") {
            shown.add($0)
        }
        #expect(clean == "Many of the Jews")
        #expect(!shown.all.contains { $0.contains("20") })
        #expect(try await TranslationAdapter(engine: bare, verses: false).translate("Многие из иудеев.", to: "en")
            == "20 Many of the Jews")
    }

    @Test func givesTheTranslationSoFar() async throws {
        let pieces = Pieces()
        _ = try await TranslationAdapter(engine: EchoTranslator()).translate("Он пришёл. Мы пели.", to: "en") {
            pieces.add($0)
        }
        #expect(pieces.all.first == "[en] ")
        #expect(pieces.all.contains("[en] Он пришёл. [en] "))
        #expect(pieces.all.last == "[en] Он пришёл. [en] Мы пели. ")
    }
}
