import XCTest
@testable import LiveTranslateKit

/// Ports of the Python app's test_textclean.py and test_transcript.py.
final class TextCleanTests: XCTestCase {
    func testShortWordStutterCollapses() {
        XCTAssertEqual(TextClean.clean("Я я я думаю, что это так."), "я думаю, что это так.")
        XCTAssertEqual(TextClean.clean("Мы в в церкви."), "Мы в церкви.")
    }

    func testPhraseRestartCollapses() {
        XCTAssertEqual(TextClean.clean("Я думаю я думаю что надо идти."), "я думаю что надо идти.")
    }

    func testDeliberateEmphasisKept() {
        XCTAssertEqual(TextClean.clean("Истинно, истинно говорю вам."), "Истинно, истинно говорю вам.")
        XCTAssertEqual(TextClean.clean("Свят, свят, свят Господь."), "Свят, свят, свят Господь.")
    }

    func testRunawayLoopCapped() {
        XCTAssertEqual(TextClean.collapseRepeats(Array(repeating: "once", count: 100).joined(separator: " ")),
                       "once once")
        XCTAssertEqual(TextClean.collapseRepeats("Тогда " + Array(repeating: "снова,", count: 50).joined(separator: " ")
                                                   + " всё."), "Тогда снова, снова, всё.")
    }

    func testFragmentsRemoved() {
        XCTAssertEqual(TextClean.clean("Христос гово- говорит нам."), "Христос говорит нам.")
        XCTAssertEqual(TextClean.clean("Нужно по-по-покаяние."), "Нужно покаяние.")
        XCTAssertEqual(TextClean.clean("Он пре... преступил закон."), "Он преступил закон.")
    }

    func testRealHyphenatedWordsKept() {
        XCTAssertEqual(TextClean.clean("Он сказал по-русски, кто-то слышал."), "Он сказал по-русски, кто-то слышал.")
    }

    func testFillersRemoved() {
        XCTAssertEqual(TextClean.clean("Ну, э-э, вот мы э пришли, ммм сюда."), "Ну, вот мы пришли, сюда.")
    }

    func testNormalTextUntouched() {
        let text = "Иисус серьезно предупреждает. Нет, здесь Христос говорит: всякую ветвь."
        XCTAssertEqual(TextClean.clean(text), text)
    }
}

final class SentenceTests: XCTestCase {
    func testSentencesSplitAtEndMarksAndDropStrayLeadingPunctuation() {
        let words = [TimedWord(".Братья", start: 0, end: 0.5), TimedWord("и", start: 0.6, end: 0.7),
                     TimedWord("сёстры.", start: 0.8, end: 1.2), TimedWord("Аминь", start: 1.5, end: 2)]
        XCTAssertEqual(Sentences.from(words), [Sentence("Братья и сёстры.", start: 0, end: 1.2, complete: true),
                                               Sentence("Аминь", start: 1.5, end: 2, complete: false)])
    }

    func testLowercaseContinuationJoinsThePreviousSentence() {
        let joined = Sentences.joinContinuations([Sentence("Какие здесь плоды.", start: 0, end: 1, complete: true),
                                                  Sentence("и будете думать.", start: 1.5, end: 3, complete: true)])
        XCTAssertEqual(joined, [Sentence("Какие здесь плоды и будете думать.", start: 0, end: 3, complete: true)])
    }

    func testEndMarkStrippedButClosingQuoteKept() {
        XCTAssertEqual(Sentences.stripEndMark("ветви.»"), "ветви»")
        XCTAssertEqual(Sentences.stripEndMark("Так ли?! "), "Так ли")
    }
}

/// Hears the words of a script (absolute times) inside the audio it is given;
/// the fake samples carry their own absolute index.
private final class FakeRecognizer: @unchecked Sendable {
    static let rate = 16_000.0
    var script: [(String, Double, Double)]
    var during: (() -> Void)?
    var heard: [(Double, Double)] = []

    init(_ script: [(String, Double, Double)] = []) { self.script = script }

    func recognize(_ audio: [Float]) -> [TimedWord] {
        let begin = Double(audio[0]) / Self.rate, end = Double(audio[audio.count - 1] + 1) / Self.rate
        heard.append((begin, end))
        during?()
        return script.filter { $0.1 >= begin && $0.2 <= end }
            .map { TimedWord($0.0, start: $0.1 - begin, end: $0.2 - begin) }
    }

    var closure: Transcript.Recognize { { [self] audio, _ in self.recognize(audio) } }
}

private func samples(_ from: Double, _ to: Double) -> [Float] {
    (Int(from * FakeRecognizer.rate) ..< Int(to * FakeRecognizer.rate)).map(Float.init)
}

final class TranscriptTests: XCTestCase {
    func testSilenceDoesNotPileUpInTheBuffer() async throws {
        let asr = FakeRecognizer()
        let t = Transcript(afterUnchanged: 5, afterSilence: 10)
        for second in 0 ..< 120 {
            t.add(samples(Double(second), Double(second + 1)))
            _ = try await t.step(asr.closure)
        }
        let (begin, end) = asr.heard.last!
        XCTAssertEqual(end, 120, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(end - begin, 1 + Transcript.context + 1e-6)
    }

    func testOpenSpeechIsKeptFromItsFirstWord() async throws {
        let asr = FakeRecognizer([("Братья", 30, 30.5), ("и", 30.6, 30.7)])
        let t = Transcript(afterUnchanged: 5, afterSilence: 10)
        t.add(samples(0, 31))
        let open = try await t.step(asr.closure).open
        XCTAssertEqual(open, ["Братья и"])
        t.add(samples(31, 32))
        _ = try await t.step(asr.closure)
        XCTAssertEqual(asr.heard.last!.0, 30 - Transcript.context, accuracy: 1e-4)
    }

    func testAudioArrivingDuringAStepIsKeptForTheNext() async throws {
        let t = Transcript(afterUnchanged: 5, afterSilence: 10)
        let asr = FakeRecognizer()
        asr.during = { t.add(samples(2, 3)) } // capture goes on while this recognizes
        t.add(samples(0, 2))
        _ = try await t.step(asr.closure)
        asr.during = nil
        _ = try await t.step(asr.closure)
        XCTAssertEqual(asr.heard.last!.0, 2 - Transcript.context, accuracy: 1e-4)
        XCTAssertEqual(asr.heard.last!.1, 3, accuracy: 1e-4)
    }

    func testAStepAcrossClearReturnsNothingOfTheOldSpeaker() async throws {
        let t = Transcript(afterUnchanged: 5, afterSilence: 10)
        let asr = FakeRecognizer([("Старое.", 0.1, 0.9)])
        asr.during = { t.clear() }
        t.add(samples(0, 1))
        let result = try await t.step(asr.closure)
        XCTAssertEqual(result.final, [])
        XCTAssertEqual(result.open, [])
    }

    func testFlushReturnsWhatIsStillOpenAsFinal() async throws {
        let asr = FakeRecognizer([("Первое.", 0.1, 0.9), ("Второе", 1, 1.5)])
        let t = Transcript(afterUnchanged: 5, afterSilence: 10)
        t.add(samples(0, 2))
        _ = try await t.step(asr.closure)
        XCTAssertEqual(t.flush().map(\.text), ["Первое.", "Второе"])
        XCTAssertEqual(t.flush(), [])
    }

    func testUnchangedCompleteSentenceBecomesFinal() async throws {
        let asr = FakeRecognizer([("Второе.", 1, 2)])
        let t = Transcript(afterUnchanged: 5, afterSilence: 10)
        t.add(samples(0, 3))
        _ = try await t.step(asr.closure) // first seen at 3 s
        t.add(samples(3, 6))
        let early = try await t.step(asr.closure)
        XCTAssertEqual(early.final, [])
        t.add(samples(6, 8))
        let late = try await t.step(asr.closure)
        XCTAssertEqual(late.final.map(\.text), ["Второе."])
    }

    func testPunctuationInsideASentenceIsNoChange() {
        let same = [("this is a test.", "this is, a test."), ("this is, a test.", "this is: a test."),
                    ("Бог есть любовь.", "Бог — есть любовь."), ("Бог — есть любовь.", "бог - есть любовь."),
                    ("Он сказал: идите.", "Он сказал: \"идите\"."), ("Слово—дело.", "Слово дело."),
                    ("This is Vera.", "this is Vera."), ("This is Vera.", "This is vera.")]
        for (a, b) in same { XCTAssertTrue(Sentences.sameText(a, b), "\(a) / \(b)") }
        let changed = [("this is a test.", "this is a test"), ("this is a test.", "this is a test,"),
                       ("this is a test.", "this is a test?"), ("this is a test.", "this is the test."),
                       ("Он из-за стола.", "Он из за стола."), ("Было 2.5 часа.", "Было 25 часа."),
                       ("Около 5% людей.", "Около 5 людей."), ("Было -5 утром.", "Было 5 утром.")]
        for (a, b) in changed { XCTAssertFalse(Sentences.sameText(a, b), "\(a) / \(b)") }
    }

    /// Steps at 3, 6 and 8 s, 5 s needed: what each version of the sentence leaves final.
    private func finals(_ versions: [String]) async throws -> [[String]] {
        let asr = FakeRecognizer()
        let t = Transcript(afterUnchanged: 5, afterSilence: 20)
        var result: [[String]] = []
        for (text, (from, to)) in zip(versions, [(0.0, 3.0), (3, 6), (6, 8)]) {
            asr.script = text.split(separator: " ").enumerated().map {
                (String($0.element), 1 + Double($0.offset) * 0.2, 1.1 + Double($0.offset) * 0.2)
            }
            t.add(samples(from, to))
            result.append(try await t.step(asr.closure).final.map(\.text))
        }
        return result
    }

    func testPunctuationInsideASentenceDoesNotRestartItsWait() async throws {
        let moved = try await finals(["Это есть проверка.", "Это есть, проверка.", "Это есть: проверка."])
        XCTAssertEqual(moved, [[], [], ["Это есть: проверка."]], "the latest version is the one locked")
        let ended = try await finals(["Это есть проверка.", "Это есть проверка,", "Это есть проверка."])
        XCTAssertEqual(ended, [[], [], []], "its end mark went and came back: the wait starts over")
        let capitals = try await finals(["Это есть Вера.", "это есть Вера.", "Это есть вера."])
        XCTAssertEqual(capitals, [[], [], ["Это есть вера."]])
        let word = try await finals(["Это есть проверка.", "Это была проверка.", "Это была проверка."])
        XCTAssertEqual(word, [[], [], []])
    }

    func testACapitalThatJoinsOrSplitsSentencesDoesNotRestartTheirWait() async throws {
        let two = "Мы пришли. Это есть Вера.", one = "Мы пришли. это есть Вера."
        let back = try await finals([two, one, two])
        XCTAssertEqual(back, [[], [], ["Мы пришли.", "Это есть Вера."]])
        let joined = try await finals([two, one, one])
        XCTAssertEqual(joined, [[], [], ["Мы пришли это есть Вера."]])
        let split = try await finals([one, two, two])
        XCTAssertEqual(split, [[], [], ["Мы пришли.", "Это есть Вера."]])
        let more = try await finals([two, "Мы пришли. это есть Вера и", "Мы пришли. это есть Вера и Анна."])
        XCTAssertEqual(more, [[], [], []], "more was said")
    }

    func testWhatDoesNotRestartTheWaitIsStillShown() async throws {
        let asr = FakeRecognizer()
        let t = Transcript(afterUnchanged: 5, afterSilence: 20)
        var now = 0.0
        for text in ["Это есть Вера.", "Это есть, Вера.", "это есть: вера."] {
            asr.script = text.split(separator: " ").enumerated().map {
                (String($0.element), 1 + Double($0.offset) * 0.2, 1.1 + Double($0.offset) * 0.2)
            }
            t.add(samples(now, now + 2))
            now += 2
            let open = try await t.step(asr.closure).open
            XCTAssertEqual(open, [text])
        }
    }

    /// `text` said a word every half second from 1 s, stepped every half
    /// second to `seconds`, the words heard so far each time; `write` changes
    /// how they are written from the step at that time on.
    private func said(_ text: String, seconds: Double, splitAfter: Double,
                      write: (Double, [String]) -> [String] = { $1 }) async throws -> [(Double, Sentence)] {
        let asr = FakeRecognizer()
        let t = Transcript(afterUnchanged: 2, afterSilence: 20, splitAfter: splitAfter)
        var result: [(Double, Sentence)] = []
        for step in 1 ... Int(seconds * 2) {
            let now = Double(step) / 2
            asr.script = write(now, text.split(separator: " ").map(String.init)).enumerated()
                .map { ($1, 1 + Double($0) * 0.5, 1.4 + Double($0) * 0.5) }
            t.add(samples(now - 0.5, now))
            result += try await t.step(asr.closure).final.map { (now, $0) }
        }
        return result + t.flush().map { (seconds, $0) }
    }

    private let long = "один два, три четыре пять шесть семь, восемь девять десять одиннадцать, двенадцать тринадцать конец."

    func testTheNextCommaSplitsALongSentence() async throws {
        let parts = try await said(long, seconds: 12, splitAfter: 3)
        XCTAssertEqual(parts.map(\.1.text), ["один два, три четыре пять шесть семь,",
                                             "восемь девять десять одиннадцать, двенадцать тринадцать конец."])
        XCTAssertEqual(parts.map(\.1.continues), [true, false])
        // "семь," ends at 4.4 s and is unchanged for 2 s at 6.5: the sentence goes on to 7.4.
        XCTAssertEqual(parts[0].0, 6.5)
        let whole = try await said(long, seconds: 12, splitAfter: 0)
        XCTAssertEqual(whole.map(\.1.text), [long])
    }

    func testAChangeBeforeTheCommaPutsTheSplitOff() async throws {
        // At 6 s "пять" turns out to be "опять": the wait starts over.
        let parts = try await said(long, seconds: 12, splitAfter: 3) { now, words in
            words.map { $0 == "пять" && now >= 6 ? "опять" : $0 }
        }
        XCTAssertEqual(parts.map(\.1.text).first, "один два, три четыре опять шесть семь,")
        XCTAssertEqual(parts[0].0, 8)
        // A change after it doesn't.
        let after = try await said(long, seconds: 12, splitAfter: 3) { now, words in
            words.map { $0 == "девять" && now >= 6 ? "десять" : $0 }
        }
        XCTAssertEqual(after[0].0, 6.5)
    }

    func testTheRestOfASplitSentenceKeepsItsSmallLetter() async throws {
        let parts = try await said(long, seconds: 12, splitAfter: 3) { now, words in
            words.map { $0 == "восемь" && now > 6.5 ? "Восемь" : $0 }
        }
        XCTAssertEqual(parts.map(\.1.text).last, "восемь девять десять одиннадцать, двенадцать тринадцать конец.")
    }

    func testWhereASentenceSplits() {
        func point(_ text: String, _ after: Double) -> Int? {
            Sentences.splitPoint(text.split(separator: " ").enumerated().map {
                TimedWord(String($1), start: Double($0), end: Double($0) + 0.9)
            }, splitAfter: after)
        }
        XCTAssertEqual(point("a b c, d e f, g h i", 2), 2)
        XCTAssertEqual(point("a b c, d e f, g h i", 4), 5)
        XCTAssertEqual(point("a b c: «d e f», g h i", 4), 5)
        XCTAssertNil(point("a b c, d e f, g h", 4), "too little follows")
        XCTAssertNil(point("a, b c d e f", 0.5), "too little before")
        XCTAssertNil(point("a b c — d e f g", 2), "a dash is no comma")
        XCTAssertNil(point("a b c, d e f", 0))
    }

    func testEachSentenceKeepsItsOwnWait() {
        let seen = [("Первое.", 1.0), ("Второе.", 2.0), ("Третье", 3.0)]
        XCTAssertEqual(Sentences.unchangedSince(["Первое.", "Второе.", "Третье."], seen: seen, now: 9), [1, 2, 9])
        XCTAssertEqual(Sentences.unchangedSince(["Другое.", "Второе."], seen: seen, now: 9), [9, 2])
        XCTAssertEqual(Sentences.unchangedSince(["Первое второе.", "Третье"], seen: seen, now: 9), [2, 3])
        XCTAssertEqual(Sentences.unchangedSince(["Первое?", "Второе."], seen: seen, now: 9), [9, 2])
        XCTAssertEqual(Sentences.unchangedSince(["Новое."], seen: [], now: 9), [9])
    }

    func testSilenceFinalizesAnUnfinishedSentence() async throws {
        let asr = FakeRecognizer([("Аминь", 1, 1.5)])
        let t = Transcript(afterUnchanged: 3, afterSilence: 7)
        t.add(samples(0, 2))
        _ = try await t.step(asr.closure)
        t.add(samples(2, 9))
        let result = try await t.step(asr.closure)
        XCTAssertEqual(result.final.map(\.text), ["Аминь"])
        XCTAssertEqual(result.open, [])
    }

    func testTimeRulesCanBeTurnedOff() async throws {
        let asr = FakeRecognizer([("Второе", 1, 1.5)])
        let t = Transcript(afterUnchanged: 0, forceAfter: 0, afterSilence: 0)
        t.add(samples(0, 60))
        _ = try await t.step(asr.closure)
        t.add(samples(60, 120))
        let result = try await t.step(asr.closure)
        XCTAssertEqual(result.final, [])
        XCTAssertEqual(result.open, ["Второе"])
    }

    func testAFailedStepKeepsItsAudio() async throws {
        let t = Transcript()
        t.add(samples(0, 1))
        struct Boom: Error {}
        do {
            _ = try await t.step { _, _ in throw Boom() }
            XCTFail("should throw")
        } catch is Boom {}
        let asr = FakeRecognizer()
        _ = try await t.step(asr.closure)
        XCTAssertEqual(asr.heard.last!.0, 0, accuracy: 1e-6)
    }
}

/// GigaAM-v4's patch recognition.foreign.
final class InventedEnglishTests: XCTestCase {
    private func kept(_ text: String) -> String {
        let words = text.split(separator: " ").enumerated().map {
            TimedWord(String($1), start: Double($0), end: Double($0) + 0.5)
        }
        return Sentences.withoutInventedEnglish(words).map(\.text).joined(separator: " ")
    }

    func testShortSentencesWithoutRussianGo() {
        for text in ["Okay.", "Okay", "Oh.", "Of course.", "Oh my God!"] { XCTAssertEqual(kept(text), "", text) }
        XCTAssertEqual(kept("Слава Богу. Okay. Откроем Библию. Okay."), "Слава Богу. Откроем Библию.")
    }

    func testTheRestStays() {
        for text in ["Окей.", "Да.", "Посмотрите на YouTube.", "YouTube это сайт.", "10.", "I have a dream."] {
            XCTAssertEqual(kept(text), text)
        }
    }

    func testCaptionEnginesAreCloudOrLocal() {
        let engines = EngineCatalog.of(.recognition)
        XCTAssertEqual(engines.filter { $0.group == .cloud }.map(\.name), ["Soniox", "ElevenLabs", "Gemini", "OpenAI"])
        XCTAssertEqual(engines.filter { $0.group == .local }.map(\.id),
                       ["gigaam-multilingual-v2", "gigaam-v4-mlx", "parakeet-tdt-0.6b-v3", "test-words"])
        XCTAssertTrue(engines.allSatisfy { $0.group != nil })
        for package in EngineCatalog.cloudCaptioners {
            XCTAssertEqual(package.runtime?.worker, "cloud_stt")
            XCTAssertTrue(package.weights.isEmpty && package.languages.first == "ru")
            XCTAssertEqual(Set(Patches.of(package).map(\.id)), ["recognition.clean"])
        }
        XCTAssertEqual(EngineCatalog.sonioxCaptions.cloud?.locator, "soniox:stt-rt-v6")
        // One key a company: OpenAI's is the one its translator uses.
        let companies = EngineCatalog.all.compactMap(\.cloud?.company)
        XCTAssertEqual(Set(companies).count, companies.count - 1, "\(companies)")
        XCTAssertEqual(EngineCatalog.openAICaptions.cloud?.company, EngineCatalog.gptLuna.cloud?.company)
        XCTAssertFalse(EngineCatalog.cloudTranslators.contains(EngineCatalog.sonioxCaptions))
    }

    func testKeysAreCheckedByTheirCompanysBeginning() {
        XCTAssertEqual(APIKeys.cleaned(" sk_0123456789abcdef0123 ", prefix: "sk_"), "sk_0123456789abcdef0123")
        XCTAssertNil(APIKeys.cleaned("sk-0123456789abcdef0123", prefix: "sk_"))
        XCTAssertEqual(APIKeys.cleaned("AIzaSy0123456789abcdef", prefix: "AIza"), "AIzaSy0123456789abcdef")
        XCTAssertEqual(APIKeys.cleaned("0123456789abcdef0123456789", prefix: nil), "0123456789abcdef0123456789")
        XCTAssertNil(APIKeys.cleaned("short", prefix: nil))
        XCTAssertNil(APIKeys.cleaned("0123456789 abcdef0123456789", prefix: nil))
    }

    func testOnForGigaAMOnly() throws {
        let patch = try XCTUnwrap(Patches.named("recognition.foreign"))
        XCTAssertTrue(patch.standard)
        XCTAssertTrue(patch.applies(to: EngineCatalog.gigaamV4))
        XCTAssertTrue(patch.applies(to: EngineCatalog.gigaamMultilingual))
        XCTAssertFalse(patch.applies(to: EngineCatalog.parakeetV3))
    }
}
