import AVFoundation
import XCTest
@testable import LiveTranslateKit

final class VoiceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// A stereo 44.1 kHz tone of `seconds`.
    private func recording(_ seconds: Double) throws -> URL {
        let url = folder.appendingPathComponent("clip-\(seconds).caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0 ..< 2 {
            for i in 0 ..< Int(frames) { buffer.floatChannelData![channel][i] = 0.2 * sin(Float(i) * 0.05) }
        }
        try file.write(from: buffer)
        return url
    }

    func testARecordingBecomesAVoiceAt24kHzMono() throws {
        let voices = folder.appendingPathComponent("voices")
        let voice = try ClonedVoice.create(named: "Pastor", clip: recording(5), words: "In the beginning.", in: voices)
        let clip = try AVAudioFile(forReading: voice.folder.appendingPathComponent("reference.wav"))
        XCTAssertEqual(clip.fileFormat.sampleRate, 24_000)
        XCTAssertEqual(clip.fileFormat.channelCount, 1)
        XCTAssertEqual(Double(clip.length) / 24_000, 5, accuracy: 0.05)
        XCTAssertEqual(ClonedVoice.all(in: voices, builtIn: false).map(\.name), ["Pastor"])
        XCTAssertEqual(voice.pause, 1)
    }

    func testTooShortARecordingIsRefusedAndLeavesNothing() throws {
        let voices = folder.appendingPathComponent("voices")
        XCTAssertThrowsError(try ClonedVoice.create(named: "Short", clip: recording(1), words: "Hi.", in: voices))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: voices.path), [])
    }

    // MARK: A voice from what Caption hears

    private func words(_ spec: [(String, Double, Double)]) -> [TimedWord] {
        spec.map { TimedWord($0.0, start: $0.1, end: $0.2) }
    }

    /// A sentence under way as recording began, and one cut off at its end,
    /// are dropped; the audio runs from just before the first kept word to
    /// just after the last.
    func testHeardVoiceKeepsWholeSentences() throws {
        let heard = words([("сказал", 0.0, 0.4), ("Он.", 0.5, 0.8),
                           ("В", 1.0, 1.1), ("начале", 1.2, 1.6), ("было", 1.7, 2.0), ("Слово.", 2.1, 2.6),
                           ("И", 3.0, 3.1), ("Слово", 3.2, 3.6), ("было", 3.7, 4.0), ("у", 4.1, 4.2), ("Бога.", 4.3, 4.9),
                           ("И", 5.5, 5.6), ("Слово", 5.7, 6.0)])
        let voice = try XCTUnwrap(HeardVoice.pick(heard, duration: 6.1))
        XCTAssertEqual(voice.words, "В начале было Слово. И Слово было у Бога.")
        XCTAssertEqual(voice.start, 0.9, accuracy: 1e-9)
        XCTAssertEqual(voice.end, 5.1, accuracy: 1e-9)
    }

    /// After a pause, a capitalized first sentence is whole; so is a last
    /// one that ends with a mark well before the end.
    func testHeardVoiceKeepsWholeEdges() throws {
        let heard = words([("В", 1.0, 1.1), ("начале.", 1.2, 1.6), ("Аминь.", 2.0, 2.5)])
        let voice = try XCTUnwrap(HeardVoice.pick(heard, duration: 4))
        XCTAssertEqual(voice.words, "В начале. Аминь.")
    }

    /// Speech all through, one sentence cut at both ends: nothing to keep.
    func testHeardVoiceNoneWhole() {
        XCTAssertNil(HeardVoice.pick(words([("и", 0.0, 0.3), ("было", 0.4, 1.0)]), duration: 1.1))
    }

    /// A voice taken from Caption names its clip's language.
    func testVoiceLanguageSaved() throws {
        let voice = try ClonedVoice.create(named: "Pastor", clip: recording(4), words: "Аминь.", language: "russian",
                                           in: folder)
        let json = try String(contentsOf: voice.folder.appendingPathComponent("voice.json"), encoding: .utf8)
        XCTAssertTrue(json.contains("\"language\" : \"russian\""))
    }

    /// A renamed voice keeps its clip, words and the rest; only its name changes.
    func testRenameVoice() throws {
        let voice = try ClonedVoice.create(named: "Pastor", clip: recording(4), words: "Аминь.", language: "russian",
                                           cloned: true, in: folder)
        try ClonedVoice.rename(voice, to: "Osipov")
        let again = try XCTUnwrap(ClonedVoice.all(in: folder, builtIn: false).first)
        XCTAssertEqual(again.id, voice.id)
        XCTAssertEqual(again.name, "Osipov")
        XCTAssertTrue(again.cloned)
    }
}
