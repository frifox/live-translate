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

    /// All the speech is kept, cut-off words at the edges too; only the
    /// silence before the first word and after the last is left out.
    func testHeardVoiceKeepsAllSpeech() throws {
        let heard = words([("сказал", 0.5, 0.9), ("Он.", 1.0, 1.3),
                           ("В", 1.6, 1.7), ("начале", 1.8, 2.2), ("было", 2.3, 2.6), ("Слово.", 2.7, 3.2),
                           ("И", 3.6, 3.7), ("Слово", 3.8, 4.2)])
        let voice = try XCTUnwrap(HeardVoice.spoken(heard, duration: 5))
        XCTAssertEqual(voice.words, "сказал Он. В начале было Слово. И Слово")
        XCTAssertEqual(voice.start, 0.4, accuracy: 1e-9)
        XCTAssertEqual(voice.end, 4.4, accuracy: 1e-9)
    }

    /// Speech from the very start to the very end: all of it, no further.
    func testHeardVoiceAtTheEdges() throws {
        let voice = try XCTUnwrap(HeardVoice.spoken(words([("и", 0.0, 0.3), ("было", 0.4, 1.05)]), duration: 1.1))
        XCTAssertEqual(voice.start, 0)
        XCTAssertEqual(voice.end, 1.1, accuracy: 1e-9)
    }

    /// Nothing said: no voice.
    func testHeardVoiceNothingSaid() {
        XCTAssertNil(HeardVoice.spoken([], duration: 30))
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

/// The output changing under the voice (AirPods connected becoming the
/// default): playback starts again and plays what was left, instead of
/// stopping for good with Voice waiting on it.
final class PlaybackRestartTests: XCTestCase {
    func testWhatWasLeftPlaysAfterTheOutputChanges() async throws {
        let playback = AudioPlayback()
        do {
            try playback.start(deviceUID: nil, sampleRate: 24_000, level: { _ in })
        } catch {
            throw XCTSkip("No audio output here: \(error.localizedDescription)")
        }
        defer { playback.stop() }
        let tag = UUID()
        // Two seconds of silence, in two pieces.
        playback.play([Float](repeating: 0, count: 24_000), tag: tag)
        playback.play([Float](repeating: 0, count: 24_000), tag: tag)
        try await Task.sleep(for: .milliseconds(500))
        playback.outputChanged()
        let began = Date()
        let drained = Task { await playback.drained() }
        let waited = Task {
            try await Task.sleep(for: .seconds(6))
            drained.cancel()
        }
        await drained.value
        waited.cancel()
        let took = Date().timeIntervalSince(began)
        XCTAssertEqual(playback.restartCount, 1)
        // The rest, about 1.5 s, played: not dropped, and not stuck.
        XCTAssertGreaterThan(took, 0.8, "what was left was dropped")
        XCTAssertLessThan(took, 4, "it didn't play on after the restart")
    }
}
