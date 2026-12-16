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
    private let key: String?

    /// `engine` is the worker's module: "madlad". `weights` is a Hugging Face
    /// repository, already downloaded to the Hugging Face cache (HF_HUB_CACHE)
    /// in `environment`; for a cloud translator, its company and model, and
    /// `key` the user's API key. `output` gets each line the worker writes to stderr.
    public init(python: URL, script: URL, engine: String, weights: String, key: String? = nil,
                environment: [String: String] = [:], output: (@Sendable (String) -> Void)? = nil) {
        worker = PythonWorker(.init(python: python, script: script, arguments: [engine], environment: environment),
                              name: "translation")
        worker.output = output
        self.weights = weights
        self.key = key
    }

    public func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws {
        for try await frame in worker.request(.load, text: weights, key: key) {
            if let value = frame.header.progress { progress(value) }
        }
        progress(LoadProgress(phase: .ready, fraction: 1))
    }

    public func unload() async { worker.stop() }

    public var alive: Bool { worker.running }

    public func translate(_ text: String, from source: String, to language: String,
                          context: String?) -> AsyncThrowingStream<String, Error> {
        let replies = worker.request(.translate, text: text, language: language, source: source, context: context)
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
    /// translation.glossary: words replaced in the translation; nil when off.
    public var glossary: Glossary?
    /// translation.context: how many sentences before each one are fed with
    /// it, for what they say about it (who "he" is); 0 for none. Its own
    /// translation is then the output's last sentence, if the output has as
    /// many sentences as went in; else it is translated again alone.
    public var context: Int
    /// translation.memory: the conversation each sentence is the next one
    /// of, for an engine that keeps one (Qwen4); nil for each on its own.
    public var conversation: String?

    public init(engine: any TranslationEngine, splits: Bool = true, short: Bool = true, repetition: Bool = true,
                verses: Bool = true, glossary: Glossary? = nil, context: Int = 0, conversation: String? = nil) {
        self.conversation = conversation
        self.engine = engine
        self.splits = splits
        self.short = short
        self.repetition = repetition
        self.verses = verses
        self.glossary = glossary
        self.context = context
    }

    /// `text`, said in `source`, in `language` (MADLAD's tags: "ru", "en"); `before`, the sentences
    /// said before it, for the context patch. `partial` gets the translation
    /// so far as it is decoded: not with context, where a translation is
    /// kept or redone only once it is whole.
    public func translate(_ text: String, from source: String = "ru", to language: String, before: [String] = [],
                          partial: @Sendable (String) -> Void = { _ in }) async throws -> Translation {
        var done: [String] = []
        var fellBack = false
        var earlier = before.flatMap { Self.sentences($0) }
        for sentence in splits ? Self.sentences(text) : [text] {
            defer { earlier.append(sentence) }
            // Russian replies, known in English.
            if short, source == "ru", language == "en", let known = Self.shortReply(sentence) {
                done.append(known)
                if context == 0 { partial(done.joined(separator: " ")) }
                continue
            }
            var translated: String
            let given = context > 0 ? Array(earlier.suffix(context)) : []
            if given.isEmpty {
                translated = try await whole(sentence, from: source, to: language) { pieces in
                    // A number alone, or last after a mark, may be a verse
                    // number about to go: held back until the word after it.
                    var shown = verses && pieces.allSatisfy({ $0.isNumber || $0.isWhitespace }) ? ""
                        : verses ? Self.withoutVerseNumber(Self.withoutTrailingNumber(pieces), source: sentence)
                        : pieces
                    if let glossary { shown = glossary.apply(shown) }
                    partial((done + [shown]).joined(separator: " "))
                }
            } else {
                // Each sentence before ends as one, so the translation splits
                // there too: a verse ends with ":" or ";", and the whole
                // translation, the verse before included, was kept as its last.
                let ended = given.map(Self.endedAsSentence)
                let input = (ended + [sentence]).joined(separator: " ")
                let parts = Self.sentences(input, minWords: 1).count
                let output = parts == ended.count + 1
                    ? Self.sentences(try await whole(input, from: source, to: language), minWords: 1) : []
                if output.count == parts, let last = output.last {
                    translated = last
                } else {
                    translated = try await whole(sentence, from: source, to: language)
                    fellBack = true
                }
            }
            if verses { translated = Self.withoutVerseNumber(translated, source: sentence) }
            if let glossary { translated = glossary.apply(translated) }
            done.append(repetition ? TextClean.collapseRepeats(translated) : translated)
            if context == 0 { partial(done.joined(separator: " ")) }
        }
        return Translation(done.filter { !$0.isEmpty }.joined(separator: " "), fellBack: fellBack)
    }

    /// The engine's translation of `text`, whole; `pieces` gets it so far.
    private func whole(_ text: String, from source: String, to language: String,
                       pieces: (String) -> Void = { _ in }) async throws -> String {
        var translation = ""
        for try await piece in engine.translate(text, from: source, to: language, context: conversation) {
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

    /// `sentence` ending with a full stop where it ends with ":", ";" or ","
    /// or with nothing; as it is where it ends as a sentence already.
    static func endedAsSentence(_ sentence: String) -> String {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, !".!?…".contains(last) else { return trimmed }
        return (":;,".contains(last) ? String(trimmed.dropLast()) : trimmed) + "."
    }

    /// `translation` without the numbers, each before a capital letter, that
    /// start it or a sentence or clause in it and that `source` doesn't
    /// have: Bible verse numbers ("20 Many of the Jews…", "…on a cross: 11
    /// Wherefore God…"), which MADLAD writes when the text matches verses it
    /// learned from a numbered Bible. A number spoken ("2 других") is in the
    /// source; one counting what follows ("20 people") is lowercase; one in a
    /// reference ("3:16 For") has no space after its mark.
    public static func withoutVerseNumber(_ translation: String, source: String) -> String {
        let numbers = Set(source.split(whereSeparator: { !$0.isNumber }).map(String.init))
        var result = translation
        let range = NSRange(translation.startIndex..., in: translation)
        // Last first, so the ranges before stay right.
        for match in verseNumber.matches(in: translation, range: range).reversed() {
            guard let number = Range(match.range(at: 2), in: translation),
                  !numbers.contains(String(translation[number])),
                  let whole = Range(match.range, in: result) else { continue }
            let mark = Range(match.range(at: 1), in: translation).map { String(translation[$0]) } ?? ""
            result.replaceSubrange(whole, with: mark.isEmpty ? "" : mark + " ")
        }
        return result
    }

    /// `pieces` so far without a number it ends with after a sentence or
    /// clause mark: maybe a verse number, held back until the word after it.
    static func withoutTrailingNumber(_ pieces: String) -> String {
        let range = NSRange(pieces.startIndex..., in: pieces)
        guard let match = trailingNumber.firstMatch(in: pieces, range: range),
              let cut = Range(match.range, in: pieces) else { return pieces }
        return String(pieces[..<cut.lowerBound])
    }

    private static let verseNumber = try! NSRegularExpression(
        pattern: #"(?:^\s*|([.:;!?…])\s+)(\d{1,3})\s+(?=\p{Lu})"#)
    private static let trailingNumber = try! NSRegularExpression(pattern: #"(?<=[.:;!?…])\s+\d{1,3}\s*$"#)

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
