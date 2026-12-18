import XCTest
@testable import LiveTranslateKit

final class ParticipationTests: XCTestCase {
    func testASongStartsAndEnds() {
        var tracker = SongTracker()
        var starts: [ParticipationStart] = []
        for i in 0 ..< 60 {
            let song = (20 ..< 40).contains(i)
            if let start = tracker.add(at: Double(i) * 1.5, speech: song ? 0.1 : 0.9, song: song ? 0.8 : 0.1) { starts.append(start) }
        }
        XCTAssertEqual(starts, [.init(.song, at: 30), .init(.speech, at: 60)])
        XCTAssertEqual(starts.map(\.kind), [.song, .speech])
        XCTAssertEqual(ParticipationStart(.voice, at: 0).kind, .speech)
    }

    func testAShortHumOrAPauseChangesNothing() {
        var tracker = SongTracker()
        for i in 0 ..< 60 {
            let hum = (20 ..< 24).contains(i), quiet = (30 ..< 40).contains(i)
            XCTAssertNil(tracker.add(at: Double(i) * 1.5, speech: hum || quiet ? 0.1 : 0.9, song: hum ? 0.8 : 0.2))
        }
    }

    /// Two voices, told apart by their level: a stand-in for a voiceprint.
    private func starts(pause: Double) async throws -> [ParticipationStart] {
        let listener = ParticipationListener(), rate = ParticipationListener.sampleRate
        listener.add([Float](repeating: 0.1, count: 20 * rate))
        listener.add([Float](repeating: 0, count: Int(pause * Double(rate))))
        listener.add([Float](repeating: 0.2, count: 20 * rate))
        listener.heard([Sentence("Раз.", start: 0, end: 20, complete: true),
                        Sentence("Два.", start: 20 + pause, end: 30, complete: true)])
        return try await listener.starts { audio in
            audio.filter { $0 > 0.15 }.count > audio.count / 2 ? [0, 1] : [1, 0]
        }
    }

    func testAnotherVoiceAfterAPauseIsAnotherParticipation() async throws {
        let found = try await starts(pause: 3)
        XCTAssertEqual(found, [.init(.voice, at: 23)])
    }

    func testAnotherVoiceAtOnceIsTheSameParticipation() async throws {
        let found = try await starts(pause: 1)
        XCTAssertEqual(found, [], "a poem said by a group")
    }

    func testWithoutVoiceprintsAPauseIsNothing() async throws {
        let listener = ParticipationListener()
        listener.add([Float](repeating: 0.1, count: 60 * ParticipationListener.sampleRate))
        listener.heard([Sentence("Раз.", start: 0, end: 20, complete: true), Sentence("Два.", start: 25, end: 30, complete: true)])
        let found = try await listener.starts(voiceprint: nil)
        XCTAssertEqual(found, [])
    }
}
