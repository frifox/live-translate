import Foundation
import Testing
@testable import LiveTranslateKit

struct ChangedWordsTests {
    let first = Date(timeIntervalSince1970: 1)
    let second = Date(timeIntervalSince1970: 2)

    @Test func newTextIsMarked() {
        var marks = ChangedWords()
        marks.update(["и сказал Бог"], at: first)
        #expect(marks.changed == [first, first, first])
    }

    @Test func aRewrittenWordIsMarkedAndTheRestKeepTheirTime() {
        var marks = ChangedWords()
        marks.update(["и сказал Бог да будет"], at: first)
        marks.update(["и сказал Бог: да будет свет"], at: second)
        #expect(marks.words == ["и", "сказал", "Бог:", "да", "будет", "свет"])
        // "Бог" became "Бог:", and "свет" is new: only they are marked.
        #expect(marks.changed == [first, first, second, first, first, second])
    }

    @Test func unchangedTextKeepsItsTime() {
        var marks = ChangedWords()
        marks.update(["и стал свет"], at: first)
        marks.update(["и стал свет"], at: second)
        #expect(marks.changed == [first, first, first])
    }

    @Test func aSentenceLeavingKeepsWhatFollows() {
        var marks = ChangedWords()
        marks.update(["и стал свет.", "и увидел Бог"], at: first)
        marks.update(["и увидел Бог"], at: second)
        #expect(marks.changed == [first, first, first])
    }

    @Test func emptyClears() {
        var marks = ChangedWords()
        marks.update(["и стал свет"], at: first)
        marks.update([], at: second)
        #expect(marks.words.isEmpty && marks.changed.isEmpty)
    }
}
