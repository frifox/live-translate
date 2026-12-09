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

    public init(engine: any TranslationEngine, splits: Bool = true, short: Bool = true, repetition: Bool = true,
                verses: Bool = true) {
        self.engine = engine
        self.splits = splits
        self.short = short
        self.repetition = repetition
        self.verses = verses
    }

    /// `text` in `language` (MADLAD's tag: "en"). `partial` gets the
    /// translation so far as it is decoded.
    public func translate(_ text: String, to language: String,
                          partial: @Sendable (String) -> Void = { _ in }) async throws -> String {
        var done: [String] = []
        for sentence in splits ? Self.sentences(text) : [text] {
            if short, language == "en", let known = Self.shortReply(sentence) {
                done.append(known)
                partial(done.joined(separator: " "))
                continue
            }
            var pieces = ""
            for try await piece in engine.translate(sentence, to: language) {
                pieces += piece
                // A number alone may be a verse number about to go: held back
                // until the word after it shows.
                let shown = verses && pieces.allSatisfy({ $0.isNumber || $0.isWhitespace }) ? ""
                    : verses ? Self.withoutVerseNumber(pieces, source: sentence) : pieces
                partial((done + [shown]).joined(separator: " "))
            }
            // A cancelled stream just ends: its text is only some of it.
            try Task.checkCancellation()
            var translated = pieces.trimmingCharacters(in: .whitespacesAndNewlines)
            if verses { translated = Self.withoutVerseNumber(translated, source: sentence) }
            done.append(repetition ? TextClean.collapseRepeats(translated) : translated)
        }
        return done.filter { !$0.isEmpty }.joined(separator: " ")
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
