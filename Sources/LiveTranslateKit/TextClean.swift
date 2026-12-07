import Foundation

// Cleans up disfluencies in transcribed speech before it is shown and
// translated: stutters ("я я думаю"), abandoned word fragments ("гово-
// говорит", "по-по-покаяние"), filler sounds ("э-э", "ммм") and runaway
// repetition. Ported from the Python app's sts/textclean.py.
//
// A speaker who restarts a word leaves both versions in the transcript, and
// the translator then faithfully translates the mess. These rules only remove
// what is safely recognizable as a disfluency.

public enum TextClean {
    /// A truncated word followed by the word it was heading for. The fragment
    /// must be a prefix of what follows, which keeps real hyphenated words
    /// ("по-русски", "кто-то").
    private static let fragment = regex(#"\b(\w{1,8})(?:-|…|\.\.\.)\s*(?=\1)"#, caseInsensitive: true)
    /// Filler sounds only ("э", "э-э", "эм", "мм", "гм", "хм"), never real words.
    private static let filler = regex(#"\b(?:э(?:-э)*|э+м*|м{2,}|гм+|хм+)\b[,.]?\s*"#, caseInsensitive: true)
    private static let spaceBeforePunctuation = regex(#"\s+([,.!?;:])"#)
    private static let doubledPunctuation = regex(#"([,.;:])\1+"#)
    private static let edges = regex(#"^\W+|\W+$"#)

    /// Single words this short repeated are stutter ("я я думаю"); longer ones
    /// are usually deliberate emphasis ("истинно, истинно говорю").
    private static let stutterMaxLetters = 3
    /// Repeated more often than this is a stuck loop, not emphasis.
    private static let maxEmphasisRepeats = 3
    private static let loopCap = 2

    public static func clean(_ text: String) -> String {
        var text = replace(filler, in: text, with: "")
        var previous: String?
        while previous != text { // "по-по-покаяние" needs more than one pass
            previous = text
            text = replace(fragment, in: text, with: "")
        }
        text = collapseRepeats(text)
        text = replace(spaceBeforePunctuation, in: text, with: "$1")
        text = replace(doubledPunctuation, in: text, with: "$1")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Collapses stutters and loops: runs of a repeated word or phrase.
    public static func collapseRepeats(_ text: String) -> String {
        var tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        for n in [4, 3, 2, 1] {
            var out: [String] = []
            var i = 0
            while i < tokens.count {
                let gram = tokens[i ..< min(i + n, tokens.count)].map(norm)
                // A phrase made of one word repeated is the n = 1 case's job.
                if gram.count < n || gram.contains(where: \.isEmpty) || (n > 1 && Set(gram).count == 1) {
                    out.append(tokens[i])
                    i += 1
                    continue
                }
                var run = 1
                while i + (run + 1) * n <= tokens.count,
                      tokens[(i + run * n) ..< (i + (run + 1) * n)].map(norm) == gram {
                    run += 1
                }
                if run == 1 {
                    out.append(tokens[i])
                    i += 1
                    continue
                }
                let stutter = n > 1 || gram[0].count <= stutterMaxLetters
                let keep = stutter ? 1 : (run <= maxEmphasisRepeats ? run : loopCap)
                // The last copy's tokens, so trailing punctuation survives.
                for k in 0 ..< (keep - 1) { out += tokens[(i + k * n) ..< (i + (k + 1) * n)] }
                out += tokens[(i + (run - 1) * n) ..< (i + run * n)]
                i += run * n
            }
            tokens = out
        }
        return tokens.joined(separator: " ")
    }

    private static func norm(_ token: String) -> String { replace(edges, in: token, with: "").lowercased() }

    private static func regex(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
        // The patterns are fixed: a failure is a bug, found by the tests.
        try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
