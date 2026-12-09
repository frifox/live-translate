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
}
