import Foundation

/// Which words of the unfinished captions changed, and when: the recognizer
/// rewrites its guess as it hears more, and the pane can mark what it rewrote.
///
/// The words are those of all unfinished sentences in a row. Between two
/// versions, the words the new one shares with the old (their longest common
/// run, in order) keep when they last changed; the rest are new, marked now.
/// A sentence leaving for the finished ones takes its words off the start,
/// and what follows it still matches.
public struct ChangedWords: Equatable, Sendable {
    public private(set) var words: [String] = []
    /// For each of `words`: when it last changed.
    public private(set) var changed: [Date] = []

    public init() {}

    public static func words(_ sentence: String) -> [String] {
        sentence.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public mutating func update(_ sentences: [String], at now: Date) {
        let new = sentences.flatMap(Self.words)
        let old = words
        // Longest common subsequence, by table: a few dozen words at most.
        var table = [[Int]](repeating: [Int](repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                table[i][j] = old[i] == new[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var marks = [Date](repeating: now, count: new.count)
        var i = 0, j = 0
        while i < old.count, j < new.count {
            if old[i] == new[j] {
                marks[j] = changed[i]
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        words = new
        changed = marks
    }
}
