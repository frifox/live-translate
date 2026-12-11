import AVFoundation
import Foundation

/// A recording to clone a voice from, as Qwen3-TTS reads it.
public enum VoiceClip {
    public enum ClipError: LocalizedError {
        case unreadable(String)
        case length(Double)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let name): "Couldn't read \(name) as audio"
            case .length(let seconds):
                "The clip is \(String(format: "%.1f", seconds)) s: use one of \(Int(shortest)) to \(Int(longest)) s"
            }
        }
    }

    /// Its speech is the model's prompt for every sentence: too short says
    /// too little of the voice, too long slows each one.
    public static let shortest = 3.0
    public static let longest = 30.0
    public static let sampleRate = 24_000.0

    /// Seconds of audio in `url`.
    public static func duration(_ url: URL) throws -> Double {
        guard let file = try? AVAudioFile(forReading: url) else { throw ClipError.unreadable(url.lastPathComponent) }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    /// Writes `source` to `destination` as 16-bit, 24 kHz mono WAV.
    public static func convert(_ source: URL, to destination: URL) throws {
        guard let input = try? AVAudioFile(forReading: source) else {
            throw ClipError.unreadable(source.lastPathComponent)
        }
        let seconds = Double(input.length) / input.processingFormat.sampleRate
        guard (shortest ... longest).contains(seconds) else { throw ClipError.length(seconds) }
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                                       interleaved: false),
              let converter = AVAudioConverter(from: input.processingFormat, to: mono),
              let whole = AVAudioPCMBuffer(pcmFormat: input.processingFormat,
                                           frameCapacity: AVAudioFrameCount(input.length))
        else { throw ClipError.unreadable(source.lastPathComponent) }
        try input.read(into: whole)
        let capacity = AVAudioFrameCount(seconds * sampleRate) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: capacity) else {
            throw ClipError.unreadable(source.lastPathComponent)
        }
        var given = false
        var failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true
            status.pointee = .haveData
            return whole
        }
        if let failure { throw failure }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let output = try AVAudioFile(forWriting: destination, settings: settings, commonFormat: .pcmFormatFloat32,
                                     interleaved: false)
        try output.write(from: out)
    }
}

/// A voice taken from what Caption hears: the stretch of a recording from
/// its first word to its last, and the words said in it.
public struct HeardVoice: Equatable, Sendable {
    /// Seconds into the recording.
    public var start: Double
    public var end: Double
    public var words: String

    public var seconds: Double { end - start }

    /// Kept around the first and last word, so neither is clipped.
    public static let leadIn = 0.1
    public static let tail = 0.2

    /// All of the speech in a recording `duration` s long that `heard`
    /// times, only the silence before and after it left out: a voice cloned
    /// by timbre alone takes it from all the speech there is, cut-off words
    /// at the edges included. Nil if nothing was heard.
    public static func spoken(_ heard: [TimedWord], duration: Double) -> HeardVoice? {
        let said = heard.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = said.first, let last = said.last else { return nil }
        return HeardVoice(start: max(0, first.start - leadIn), end: min(duration, last.end + tail),
                          words: said.map(\.text).joined(separator: " "))
    }
}

extension VoiceClip {
    /// Writes mono float `samples` at `rate` to `destination` as a WAV file.
    public static func write(_ samples: [Float], rate: Double, to destination: URL) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1,
                                         interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw ClipError.unreadable(destination.lastPathComponent) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let file = try AVAudioFile(forWriting: destination, settings: format.settings, commonFormat: .pcmFormatFloat32,
                                   interleaved: false)
        try file.write(from: buffer)
    }
}
