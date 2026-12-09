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
