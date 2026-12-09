import Foundation

/// An engine run by a Python worker: it is loaded until unloaded, or until its
/// worker dies, when it has to be loaded again.
public protocol WorkerEngine: Engine {
    /// Whether the worker is up.
    var alive: Bool { get }
}

/// A translator on a Python engine: PyTorch in a worker process (python/worker.py
/// and the package's module in python/engines).
public final class PythonTranslationEngine: TranslationEngine, WorkerEngine, @unchecked Sendable {
    public let kind = EngineKind.python
    private let worker: PythonWorker
    private let weights: String

    /// `engine` is the worker's module: "madlad". `weights` is a Hugging Face
    /// repository, already downloaded to the Hugging Face cache (HF_HUB_CACHE)
    /// in `environment`. `output` gets each line the worker writes to stderr.
    public init(python: URL, script: URL, engine: String, weights: String,
                environment: [String: String] = [:], output: (@Sendable (String) -> Void)? = nil) {
        worker = PythonWorker(.init(python: python, script: script, arguments: [engine], environment: environment),
                              name: "translation")
        worker.output = output
        self.weights = weights
    }

    public func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws {
        for try await frame in worker.request(.load, text: weights) {
            if let value = frame.header.progress { progress(value) }
        }
        progress(LoadProgress(phase: .ready, fraction: 1))
    }

    public func unload() async { worker.stop() }

    public var alive: Bool { worker.running }

    public func translate(_ text: String, to language: String) -> AsyncThrowingStream<String, Error> {
        let replies = worker.request(.translate, text: text, language: language)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await frame in replies where frame.header.type == .text {
                        continuation.yield(frame.header.text ?? "")
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// A finished translation.
public struct Translation: Equatable, Sendable {
    public var text: String
    /// Translated with the sentences before it, the output didn't split into
    /// as many sentences as went in: translated again alone, without them.
    public var fellBack: Bool

    public init(_ text: String, fellBack: Bool = false) {
        self.text = text
        self.fellBack = fellBack
    }
}

/// A translator's adapter: what the app calls instead of the engine, with
/// MADLAD's patches (from the Python app's sts/translate), each on or off.
public struct TranslationAdapter: Sendable {
    public let engine: any TranslationEngine
    /// translation.split: one sentence at a time.
    public var splits: Bool
    /// translation.short: fixed English for short replies.
    public var short: Bool
    /// translation.repetition: runs of a repeated word or phrase collapsed.
    public var repetition: Bool
    /// translation.verse: a verse number the model added, removed.
    public var verses: Bool
    /// translation.god: "Allah" written as "God".
    public var god: Bool
    /// translation.context: how many sentences before each one are fed with
    /// it, for what they say about it (who "he" is); 0 for none. Its own
    /// translation is then the output's last sentence, if the output has as
    /// many sentences as went in; else it is translated again alone.
    public var context: Int

    public init(engine: any TranslationEngine, splits: Bool = true, short: Bool = true, repetition: Bool = true,
                verses: Bool = true, god: Bool = true, context: Int = 0) {
        self.engine = engine
        self.splits = splits
        self.short = short
        self.repetition = repetition
        self.verses = verses
        self.god = god
        self.context = context
    }

    /// `text` in `language` (MADLAD's tag: "en"); `before`, the sentences
    /// said before it, for the context patch. `partial` gets the translation
    /// so far as it is decoded: not with context, where a translation is
    /// kept or redone only once it is whole.
    public func translate(_ text: String, to language: String, before: [String] = [],
                          partial: @Sendable (String) -> Void = { _ in }) async throws -> Translation {
        var done: [String] = []
        var fellBack = false
        var earlier = before.flatMap { Self.sentences($0) }
        for sentence in splits ? Self.sentences(text) : [text] {
            defer { earlier.append(sentence) }
            if short, language == "en", let known = Self.shortReply(sentence) {
                done.append(known)
                if context == 0 { partial(done.joined(separator: " ")) }
                continue
            }
            var translated: String
            let given = context > 0 ? Array(earlier.suffix(context)) : []
            if given.isEmpty {
                translated = try await whole(sentence, to: language) { pieces in
                    // A number alone may be a verse number about to go: held
                    // back until the word after it shows.
                    var shown = verses && pieces.allSatisfy({ $0.isNumber || $0.isWhitespace }) ? ""
                        : verses ? Self.withoutVerseNumber(pieces, source: sentence) : pieces
                    if god { shown = Self.godForAllah(shown) }
                    partial((done + [shown]).joined(separator: " "))
                }
            } else {
                let input = (given + [sentence]).joined(separator: " ")
                let output = Self.sentences(try await whole(input, to: language), minWords: 1)
                if output.count == Self.sentences(input, minWords: 1).count, let last = output.last {
                    translated = last
                } else {
                    translated = try await whole(sentence, to: language)
                    fellBack = true
                }
            }
            if verses { translated = Self.withoutVerseNumber(translated, source: sentence) }
            if god { translated = Self.godForAllah(translated) }
            done.append(repetition ? TextClean.collapseRepeats(translated) : translated)
            if context == 0 { partial(done.joined(separator: " ")) }
        }
        return Translation(done.filter { !$0.isEmpty }.joined(separator: " "), fellBack: fellBack)
    }

    /// The engine's translation of `text`, whole; `pieces` gets it so far.
    private func whole(_ text: String, to language: String,
                       pieces: (String) -> Void = { _ in }) async throws -> String {
        var translation = ""
        for try await piece in engine.translate(text, to: language) {
            translation += piece
            pieces(translation)
        }
        // A cancelled stream just ends: its text is only some of it.
        try Task.checkCancellation()
        return translation.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits after sentence-ending punctuation; a piece shorter than
    /// `minWords` joins the sentence before it instead of going alone.
    public static func sentences(_ text: String, minWords: Int = 2) -> [String] {
        var sentences: [String] = []
        let marked = TextClean.replace(sentenceEnd, in: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                       with: "$1\u{1F}")
        for part in marked.split(separator: "\u{1F}").map({ $0.trimmingCharacters(in: .whitespaces) })
        where !part.isEmpty {
            if let last = sentences.last, part.split(whereSeparator: \.isWhitespace).count < minWords {
                sentences[sentences.count - 1] = last + " " + part
            } else {
                sentences.append(part)
            }
        }
        return sentences
    }

    private static let sentenceEnd = try! NSRegularExpression(pattern: #"([.!?…])\s+"#)

    /// `translation` without a number it starts with, before a capital
    /// letter, that `source` doesn't have: a Bible verse number ("20 Many
    /// of the Jews…"), which MADLAD writes when a sentence matches a verse
    /// it learned from a numbered Bible. A number spoken ("2 других") is in
    /// the source; one counting what follows ("20 people") is lowercase.
    public static func withoutVerseNumber(_ translation: String, source: String) -> String {
        let range = NSRange(translation.startIndex..., in: translation)
        guard let match = verseNumber.firstMatch(in: translation, range: range),
              let number = Range(match.range(at: 1), in: translation),
              let rest = Range(match.range, in: translation) else { return translation }
        let numbers = source.split(whereSeparator: { !$0.isNumber }).map(String.init)
        guard !numbers.contains(String(translation[number])) else { return translation }
        return String(translation[rest.upperBound...])
    }

    /// "Allah" as "God", wherever it stands as a word ("Allah's" too): MADLAD
    /// writes «Бог» as "Allah" now and then.
    public static func godForAllah(_ text: String) -> String {
        TextClean.replace(allah, in: text, with: "God")
    }

    private static let allah = try! NSRegularExpression(pattern: #"\bAllah\b"#)

    private static let verseNumber = try! NSRegularExpression(pattern: #"^\s*(\d{1,3})\s+(?=\p{Lu})"#)

    /// One- and two-word replies are what translation models handle worst:
    /// given «Аминь.» alone, a model may invent a sentence. These are
    /// translated exactly instead.
    static let shortReplies = [
        "аминь": "Amen.",
        "аллилуйя": "Hallelujah.",
        "алиллуйя": "Hallelujah.",
        "слава богу": "Praise God.",
        "слава господу": "Glory to the Lord.",
        "спасибо": "Thank you.",
        "благодарю": "Thank you.",
        "да": "Yes.",
        "нет": "No.",
        "хорошо": "Good.",
        "пожалуйста": "Please.",
    ]

    /// The exact English for a known short reply, else nil.
    public static func shortReply(_ text: String) -> String? {
        let words = text.lowercased()
            .unicodeScalars.filter { !CharacterSet.punctuationCharacters.contains($0) }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
            .split(whereSeparator: \.isWhitespace)
        return shortReplies[words.joined(separator: " ")]
    }
}
