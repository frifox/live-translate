import Foundation

/// Which words of the unfinished captions changed, and when: the recognizer
/// rewrites its guess as it hears more, and the pane can mark what it rewrote.
///
/// The words are those of all unfinished sentences in a row. Between two
/// versions, the words the new one shares with the old (their longest common
/// run, in order) keep when they last changed; the rest are new, marked now.
/// A sentence leaving for the finished ones takes its words off the start,
/// and what follows it still matches.
///
/// What doesn't restart a sentence's wait to be final (`Sentences.sameText`)
/// isn't marked either: capitals, and punctuation but for the mark a sentence
/// ends with. `words` are the new ones all the same, as they are now written.
public struct ChangedWords: Equatable, Sendable {
    public private(set) var words: [String] = []
    /// For each of `words`: when it last changed.
    public private(set) var changed: [Date] = []
    /// For the last word of each sentence, by its place in `words`: the marks
    /// the sentence ends with.
    private var endings: [Int: [Character]] = [:]

    public init() {}

    public static func words(_ sentence: String) -> [String] {
        sentence.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public mutating func update(_ sentences: [String], at now: Date) {
        var new: [String] = [], newEndings: [Int: [Character]] = [:]
        for sentence in sentences {
            new += Self.words(sentence)
            if !new.isEmpty { newEndings[new.count - 1] = Sentences.ending(sentence) }
        }
        // What is said, each with the written word it is in: "слово—дело" is
        // one written and two said, a dash alone one and none.
        let old = Self.said(words), fresh = Self.said(new)
        // Longest common subsequence, by table: a few dozen words at most.
        var table = [[Int]](repeating: [Int](repeating: 0, count: fresh.count + 1), count: old.count + 1)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: fresh.count - 1, through: 0, by: -1) {
                table[i][j] = old[i].text == fresh[j].text ? table[i + 1][j + 1] + 1
                    : max(table[i + 1][j], table[i][j + 1])
            }
        }
        // A written word changed when the latest of what it says did.
        var marks = [Date](repeating: .distantPast, count: new.count)
        var i = 0, j = 0
        while j < fresh.count {
            let place = fresh[j].place
            if i < old.count, old[i].text == fresh[j].text {
                let before = old[i].place
                // The end of its sentence then and now, with another mark.
                let ended = endings[before].flatMap { was in newEndings[place].map { $0 != was } } ?? false
                marks[place] = max(marks[place], ended ? now : changed[before])
                i += 1
                j += 1
            } else if i < old.count, table[i + 1][j] >= table[i][j + 1] {
                i += 1
            } else {
                marks[place] = now
                j += 1
            }
        }
        words = new
        changed = marks
        endings = newEndings
    }

    private static func said(_ words: [String]) -> [(text: String, place: Int)] {
        words.enumerated().flatMap { place, word in Sentences.spoken(word).map { ($0, place) } }
    }
}
