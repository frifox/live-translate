import Foundation

// Turns a stream of audio into sentences, locking each one once it has
// settled. Ported from the Python app's sts/transcript.py.
//
// The audio that isn't final yet is re-transcribed every step, so the model
// keeps hearing more context and can revise what it heard. A sentence is
// final (its audio dropped, never re-transcribed or reworded again) as soon as
// any of these holds:
//
// - it ends with a sentence-ending mark and its text hasn't changed for
//   `afterUnchanged` seconds. The wait starts once the mark is there; a change
//   only in capitalization, or in the punctuation before its end, doesn't
//   restart it, nor does the same speech split into sentences otherwise. What
//   locks is the latest version;
// - `forceAfter` seconds have passed since its first word;
// - nothing new has been heard for `afterSilence` seconds: everything open is
//   final, end mark or not.
//
// A long sentence needn't wait for its end: once it has gone on for `splitAfter`
// seconds, the next comma in it splits it, as soon as what comes before the
// comma has been unchanged for `afterUnchanged` seconds. That part is final; the
// rest stays open, and may be split again, counting from its own first word.
// Speakers pause in the middle of a phrase and hardly ever at a comma, so a
// pause doesn't split one.
//
// A "sentence" the model starts with a lowercase letter is the rest of the
// previous one, split by a pause, and is joined back onto it while both are
// open.

/// A sentence, or the unfinished tail of one, timed in seconds since
/// listening started.
public struct Sentence: Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    /// Ends with a sentence-ending mark.
    public var complete: Bool
    /// The first part of a sentence split at a comma: the next one goes on
    /// with it.
    public var continues: Bool

    public init(_ text: String, start: Double, end: Double, complete: Bool, continues: Bool = false) {
        self.continues = continues
        self.text = text
        self.start = start
        self.end = end
        self.complete = complete
    }
}

public enum Sentences {
    /// A word that ends a sentence: ., ?, ! or … last, perhaps followed by a
    /// closing quote or bracket ("ветви»." / "ветви.»").
    private static let endsSentence = try! NSRegularExpression(pattern: #"[.?!…]["»”)]*$"#)
    private static let endMark = try! NSRegularExpression(pattern: #"[.?!…]+(["»”)]*)$"#)
    private static let wordPattern = try! NSRegularExpression(pattern: #"\w+"#)

    public static func from(_ words: [TimedWord]) -> [Sentence] {
        var sentences: [Sentence] = []
        var current: [TimedWord] = []
        for var word in words {
            if current.isEmpty {
                // A sentence can't start with punctuation: GigaAM sometimes puts
                // a stray "." on the first word it hears (".способны").
                word.text = String(word.text.drop { ".,;:!?… ".contains($0) })
                if word.text.isEmpty { continue }
            }
            current.append(word)
            if matches(endsSentence, word.text) {
                sentences.append(Sentence(current.map(\.text).joined(separator: " "),
                                          start: current[0].start, end: current[current.count - 1].end, complete: true))
                current = []
            }
        }
        if let first = current.first, let last = current.last {
            sentences.append(Sentence(current.map(\.text).joined(separator: " "),
                                      start: first.start, end: last.end, complete: false))
        }
        return sentences
    }

    /// `words` without the short sentences that have no Russian in them: in
    /// background noise GigaAM-v4 hears "Okay.", "Oh." or "Of course.". It
    /// writes a spoken "окей" in Cyrillic, and a name such as "YouTube" stands
    /// in a Russian sentence, which stays whole, as does a longer foreign one.
    public static func withoutInventedEnglish(_ words: [TimedWord]) -> [TimedWord] {
        var kept: [TimedWord] = []
        var current: [TimedWord] = []
        func end() {
            if !inventedEnglish(current.map(\.text)) { kept += current }
            current = []
        }
        for word in words {
            current.append(word)
            if matches(endsSentence, word.text) { end() }
        }
        end()
        return kept
    }

    /// The most words a sentence is dropped with.
    static let mostInvented = 3

    private static func inventedEnglish(_ sentence: [String]) -> Bool {
        let letters = sentence.joined().unicodeScalars.filter(\.properties.isAlphabetic)
        guard !letters.isEmpty, !letters.contains(where: { (0x0400 ... 0x052F).contains($0.value) }) else { return false }
        return sentence.filter { $0.contains { $0.isLetter || $0.isNumber } }.count <= mostInvented
    }

    /// A "sentence" whose first letter is lowercase is joined onto the one
    /// before, whose end mark is dropped: the model ended a sentence where the
    /// speaker only paused.
    public static func joinContinuations(_ sentences: [Sentence]) -> [Sentence] {
        var joined: [Sentence] = []
        for sentence in sentences {
            if let previous = joined.last, startsLowercase(sentence.text) {
                joined[joined.count - 1] = Sentence("\(stripEndMark(previous.text)) \(sentence.text)",
                                                    start: previous.start, end: sentence.end,
                                                    complete: sentence.complete)
            } else {
                joined.append(sentence)
            }
        }
        return joined
    }

    /// `text` without its sentence-ending mark; a closing quote after it stays.
    public static func stripEndMark(_ text: String) -> String {
        let trimmed = String(text.reversed().drop(while: \.isWhitespace).reversed())
        return TextClean.replace(endMark, in: trimmed, with: "$1")
    }

    /// How many of the leading `sentences` are final: complete ones unchanged
    /// since `unchangedSince[i]` for `afterUnchanged` seconds, and any begun
    /// `forceAfter` or more seconds before `now` (0 turns a rule off). Only a
    /// leading run can be final.
    public static func countFinal(_ sentences: [Sentence], now: Double, unchangedSince: [Double],
                                  afterUnchanged: Double, forceAfter: Double) -> Int {
        var count = 0
        for (i, sentence) in sentences.enumerated() {
            let settled = afterUnchanged > 0 && sentence.complete && now - unchangedSince[i] >= afterUnchanged
            let forced = forceAfter > 0 && now - sentence.start >= forceAfter
            if !(settled || forced) { break }
            count = i + 1
        }
        return count
    }

    static func startsLowercase(_ text: String) -> Bool {
        text.first(where: \.isLetter)?.isLowercase ?? false
    }

    /// The fewest words on either side of a comma that splits a sentence.
    static let fewestSplit = 3

    /// Where to split `words`, those of one open sentence: after the first
    /// comma, semicolon or colon that comes `splitAfter` or more seconds into
    /// it, with words enough on both sides. Nil for nowhere yet.
    static func splitPoint(_ words: [TimedWord], splitAfter: Double) -> Int? {
        guard splitAfter > 0, let start = words.first?.start else { return nil }
        let said = words.map { spoken($0.text).count }
        var before = 0, after = said.reduce(0, +)
        for (i, word) in words.enumerated() {
            before += said[i]
            after -= said[i]
            if after < fewestSplit { return nil }
            if before >= fewestSplit, word.end - start >= splitAfter, matches(endsClause, word.text) { return i }
        }
        return nil
    }

    private static let endsClause = try! NSRegularExpression(pattern: #"[,;:]["»”)]*$"#)

    /// Two versions of a sentence say the same thing: the same words, with the
    /// same punctuation at the end. A change only in capitalization ("Бог" /
    /// "бог") or in the punctuation before the end ("this is, a test." / "this
    /// is: a test.") isn't a new sentence; another end mark, or none, is.
    static func sameText(_ a: String, _ b: String) -> Bool {
        ending(a) == ending(b) && spoken(a) == spoken(b)
    }

    /// Since when each of `new` says what it does, `seen` being the sentences
    /// of the step before, in order, with theirs; `now` for a changed one. The
    /// same words may be split into sentences otherwise: "Мы пришли. Это
    /// Вера." is one sentence once "это" loses its capital, and two again with
    /// it. That is no change either: they wait on from the latest of those
    /// they were.
    static func unchangedSince(_ new: [String], seen: [(String, Double)], now: Double) -> [Double] {
        var since = [Double](repeating: now, count: new.count)
        var i = 0, j = 0
        while i < seen.count, j < new.count {
            // The fewest sentences on each side with the same words.
            var endOld = i + 1, endNew = j + 1
            var old = spoken(seen[i].0), fresh = spoken(new[j])
            while old.count != fresh.count {
                if old.count < fresh.count {
                    guard endOld < seen.count else { break }
                    old += spoken(seen[endOld].0)
                    endOld += 1
                } else {
                    guard endNew < new.count else { break }
                    fresh += spoken(new[endNew])
                    endNew += 1
                }
            }
            guard old == fresh else {
                i += 1
                j += 1
                continue
            }
            if ending(seen[endOld - 1].0) == ending(new[endNew - 1]) {
                let latest = seen[i ..< endOld].map(\.1).max() ?? now
                for k in j ..< endNew { since[k] = latest }
            }
            i = endOld
            j = endNew
        }
        return since
    }

    private static let marks: Set<Character> = [".", ",", ";", ":", "!", "?", "…"]
    private static let quotes: Set<Character> = ["\"", "“", "”", "„", "«", "»", "(", ")", "[", "]"]
    private static let punctuation = marks.union(quotes)
    /// Between words, with or without spaces around them.
    private static let dashes: Set<Character> = ["—", "–"]

    /// The marks `text` ends with, but for quotes and brackets: "идите." ends
    /// as "«идите»." does.
    static func ending(_ text: String) -> [Character] {
        text.reversed()
            .prefix { punctuation.contains($0) || dashes.contains($0) || $0 == "-" || $0.isWhitespace }
            .filter { !$0.isWhitespace && !quotes.contains($0) }
    }

    /// `text`'s words, in lowercase, without the punctuation around them. What
    /// is inside a word or number ("из-за", "2.5") or says something ("-5",
    /// "5%") stays.
    static func spoken(_ text: String) -> [String] {
        text.lowercased().split { $0.isWhitespace || dashes.contains($0) }.compactMap { word in
            let bare = word.drop(while: punctuation.contains).reversed().drop(while: punctuation.contains).reversed()
            return bare.allSatisfy { $0 == "-" } ? nil : String(bare)
        }
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// The audio heard so far and what has been made of it. Each `step` re-
/// transcribes the audio not locked yet, locks the sentences that have become
/// final, and drops their audio.
///
/// A little of the locked audio (`context`) is kept in front of what is still
/// open, so the model hears how the next sentence begins in context; words
/// from it (centred before the cut) are discarded.
public final class Transcript: @unchecked Sendable {
    /// The audio, and when it begins: seconds since listening started.
    public typealias Recognize = @Sendable ([Float], Double) async throws -> [TimedWord]

    public static let context = 1.5

    public var afterUnchanged: Double
    public var forceAfter: Double
    public var afterSilence: Double
    /// Seconds into a sentence after which the next comma splits it; 0 for never.
    public var splitAfter: Double
    public let sampleRate: Int
    /// The recognizer's text cleaning, applied to every sentence it gives.
    public var clean: @Sendable (String) -> String

    // `add` is called from the audio thread while `step` runs elsewhere; the
    // lock covers the buffer, not the (slow) recognition.
    private let lock = NSLock()
    private var frames: [[Float]] = []
    /// When the first buffered sample was heard.
    private var offset = 0.0
    /// Words centred before this are already locked.
    private var cut = 0.0
    /// (text, unchanged since) of each still-open sentence, as of the last step.
    private var openSeen: [(String, Double)] = []
    /// The words open at the last step, as said, and since when each is: how
    /// long what comes before a comma has been unchanged.
    private var wordsSeen: [(String, Double)] = []
    /// The first word of the rest of a split sentence, as it was written
    /// there: heard without what came before, it gets a capital.
    private var restStart: String?
    private var lastOpen: [Sentence] = []
    private var generation = 0

    public init(afterUnchanged: Double = 3, forceAfter: Double = 0, afterSilence: Double = 7, splitAfter: Double = 0,
                sampleRate: Int = 16_000, clean: @escaping @Sendable (String) -> String = { TextClean.clean($0) }) {
        self.afterUnchanged = afterUnchanged
        self.forceAfter = forceAfter
        self.afterSilence = afterSilence
        self.splitAfter = splitAfter
        self.sampleRate = sampleRate
        self.clean = clean
    }

    public func add(_ samples: [Float]) {
        lock.withLock { frames.append(samples) }
    }

    public func clear() {
        lock.withLock {
            frames = []
            offset = 0
            cut = 0
            openSeen = []
            wordsSeen = []
            restStart = nil
            lastOpen = []
            generation += 1 // a step running across this drops its result
        }
    }

    /// (sentences that just became final, the text of those still open).
    public func step(_ recognize: Recognize) async throws -> (final: [Sentence], open: [String]) {
        let taken: (audio: [Float], generation: Int, offset: Double, cut: Double)? = lock.withLock {
            guard !frames.isEmpty else { return nil }
            let audio = frames.flatMap { $0 }
            frames = []
            return (audio, generation, offset, cut)
        }
        guard let taken else { return ([], lastOpen.map(\.text)) }
        let heard: [TimedWord]
        do {
            heard = try await recognize(taken.audio, taken.offset)
        } catch {
            // Put the audio back, so nothing heard is lost to one failed step.
            lock.withLock { if generation == taken.generation { frames.insert(taken.audio, at: 0) } }
            throw error
        }
        return lock.withLock {
            guard generation == taken.generation else { return ([], []) }
            var words = heard
                .map { TimedWord($0.text, start: $0.start + taken.offset, end: $0.end + taken.offset) }
                .filter { ($0.start + $0.end) / 2 >= taken.cut }
            if let restStart, let first = words.first, first.text != restStart,
               Sentences.sameText(first.text, restStart) {
                words[0].text = restStart
            }
            let sentences = Sentences.joinContinuations(Sentences.from(words))
            let now = taken.offset + Double(taken.audio.count) / Double(sampleRate)
            let unchangedSince = Sentences.unchangedSince(sentences.map(\.text), seen: openSeen, now: now)
            var locked = Sentences.countFinal(sentences, now: now, unchangedSince: unchangedSince,
                                              afterUnchanged: afterUnchanged, forceAfter: forceAfter)
            if afterSilence > 0, let last = sentences.last, now - last.end >= afterSilence {
                locked = sentences.count // nothing new for a while: the speaker has stopped
            }
            var final = Array(sentences[..<locked])
            var stillOpen = Array(sentences[locked...])
            if !final.isEmpty { restStart = nil }
            let spoken = words.enumerated().flatMap { i, word in Sentences.spoken(word.text).map { ($0, i) } }
            let since = spoken.enumerated().map { i, word in
                i < wordsSeen.count && wordsSeen[i].0 == word.0 ? wordsSeen[i].1 : now
            }
            if let (part, rest, first) = split(stillOpen.first, of: words, now: now, changed: { last in
                zip(spoken, since).filter { $0.0.1 <= last }.map(\.1).max() ?? now
            }) {
                final.append(part)
                stillOpen[0] = rest
                restStart = first
            }
            openSeen = zip(stillOpen, unchangedSince[locked...]).map { ($0.text, $1) }
            if let last = final.last { cut = last.end }
            wordsSeen = zip(spoken, since).filter { (words[$0.0.1].start + words[$0.0.1].end) / 2 >= cut }
                .map { ($0.0.0, $0.1) }
            // Audio before the first still-open word (less the context) is done
            // with: locked, or silence nobody said anything in.
            let keepFrom = (stillOpen.first?.start ?? now) - Self.context
            let seconds = min(max(0, keepFrom - taken.offset), Double(taken.audio.count) / Double(sampleRate))
            let drop = Int(seconds * Double(sampleRate))
            frames.insert(Array(taken.audio[drop...]), at: 0)
            offset = taken.offset + Double(drop) / Double(sampleRate)
            lastOpen = cleaned(stillOpen)
            return (cleaned(final), lastOpen.map(\.text))
        }
    }

    /// `sentence`, the first still open, split at a comma it is time for: the
    /// part before, final; the rest; and the rest's first word. `changed`
    /// tells when the latest of `words` up to one of them last changed.
    private func split(_ sentence: Sentence?, of words: [TimedWord], now: Double,
                       changed: (Int) -> Double) -> (Sentence, Sentence, String)? {
        guard let sentence, splitAfter > 0, afterUnchanged > 0,
              let from = words.firstIndex(where: { $0.start >= sentence.start }),
              let to = words.lastIndex(where: { $0.end <= sentence.end }), from <= to else { return nil }
        // As the sentence has them: without the end marks inside a joined one.
        let written = sentence.text.split(separator: " ").map(String.init)
        guard written.count == to - from + 1 else { return nil }
        let own = zip(words[from ... to], written).map { TimedWord($1, start: $0.start, end: $0.end) }
        guard let i = Sentences.splitPoint(own, splitAfter: splitAfter),
              now - changed(from + i) >= afterUnchanged else { return nil }
        return (Sentence(written[...i].joined(separator: " "), start: own[0].start, end: own[i].end, complete: false,
                         continues: true),
                Sentence(written[(i + 1)...].joined(separator: " "), start: own[i + 1].start, end: sentence.end,
                         complete: sentence.complete),
                written[i + 1])
    }

    /// Whatever was open at the last step, as final sentences, and a clear
    /// buffer: for when listening stops, so nothing heard is lost.
    public func flush() -> [Sentence] {
        let open = lock.withLock { lastOpen }
        clear()
        return open
    }

    private func cleaned(_ sentences: [Sentence]) -> [Sentence] {
        sentences.compactMap { sentence in
            let text = clean(sentence.text)
            return text.isEmpty ? nil : Sentence(text, start: sentence.start, end: sentence.end, complete: sentence.complete,
                                                  continues: sentence.continues)
        }
    }
}
