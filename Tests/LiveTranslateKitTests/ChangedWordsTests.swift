import Foundation
import Testing
@testable import LiveTranslateKit

struct ChangedWordsTests {
    let first = Date(timeIntervalSince1970: 1)
    let second = Date(timeIntervalSince1970: 2)
    let third = Date(timeIntervalSince1970: 3)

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
        // Only "свет" is new: the colon is shown, and not marked.
        #expect(marks.changed == [first, first, first, first, first, second])
        marks.update(["и сказал Господь: да будет свет"], at: third)
        #expect(marks.changed == [first, first, third, first, first, second])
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

    /// What `after` marks, of a text first seen as `before`; its words are
    /// always the new ones.
    private func marked(_ before: [String], _ after: [String]) -> [String] {
        var marks = ChangedWords()
        marks.update(before, at: first)
        marks.update(after, at: second)
        #expect(marks.words == after.flatMap(ChangedWords.words))
        return zip(marks.words, marks.changed).filter { $0.1 == second }.map(\.0)
    }

    @Test func punctuationInsideAndCapitalsAreShownNotMarked() {
        #expect(marked(["this is a test."], ["this is, a test."]) == [])
        #expect(marked(["this is, a test."], ["this is: a test."]) == [])
        #expect(marked(["This is Vera."], ["this is vera."]) == [])
        #expect(marked(["Бог есть любовь."], ["Бог — есть любовь."]) == [])
        #expect(marked(["Слово—дело."], ["Слово дело."]) == [])
        #expect(marked(["Он сказал: идите."], ["Он сказал: «идите»."]) == [])
        // Joined, and split again.
        #expect(marked(["Мы пришли.", "Это Вера."], ["Мы пришли это Вера."]) == [])
        #expect(marked(["Мы пришли это Вера."], ["Мы пришли.", "Это Вера."]) == [])
    }

    @Test func anotherEndMarkIsMarked() {
        #expect(marked(["this is a test."], ["this is a test"]) == ["test"])
        #expect(marked(["this is a test."], ["this is a test,"]) == ["test,"])
        #expect(marked(["Это Вера.", "Она"], ["Это Вера?", "Она"]) == ["Вера?"])
    }
}
