import Foundation

// How the app talks to a Python engine's worker process: frames over a pipe,
// each a small JSON header and raw float32 audio.
//
//   UInt32 big-endian  header length
//   header bytes       UTF-8 JSON, a WorkerHeader
//   UInt32 big-endian  payload length (0 for none)
//   payload bytes      float32 little-endian samples
//
// Frames go both ways over the worker's stdin and stdout. Before importing
// anything, the worker keeps a duplicate of its stdout for frames and points
// file descriptor 1 at stderr, so a print, warning or progress bar from any
// Python library cannot break the framing. Its stderr goes to the app's log.

public enum WorkerMessage: String, Sendable, Codable {
    // app → worker
    case load, fetch, transcribe, translate, synthesize, voiceprint, cancel
    // worker → app
    case progress, word, text, audio, done, error
}

public struct WorkerHeader: Equatable, Sendable, Codable {
    /// Ties every reply to its request. `cancel` names the request it stops.
    public var id: UInt64
    public var type: WorkerMessage
    /// Text to translate or speak, a word, a translated piece, a path to load from.
    public var text: String?
    public var language: String?
    /// The language translated from (its tag, "ru").
    public var source: String?
    /// The conversation a translation belongs to, for an engine that keeps
    /// one: a new name starts a new one; none, a sentence on its own.
    public var context: String?
    /// The user's API key, to load a cloud translator: sent to its worker
    /// alone, and never logged.
    public var key: String?
    public var voice: VoiceChoice?
    public var sampling: [String: Double]?
    public var progress: LoadProgress?
    public var start: Double?
    public var end: Double?
    public var sampleRate: Int?

    public init(id: UInt64, type: WorkerMessage, text: String? = nil, language: String? = nil,
                source: String? = nil, context: String? = nil, key: String? = nil, voice: VoiceChoice? = nil, sampling: [String: Double]? = nil, progress: LoadProgress? = nil,
                start: Double? = nil, end: Double? = nil, sampleRate: Int? = nil) {
        self.id = id
        self.type = type
        self.text = text
        self.language = language
        self.source = source
        self.context = context
        self.key = key
        self.voice = voice
        self.sampling = sampling
        self.progress = progress
        self.start = start
        self.end = end
        self.sampleRate = sampleRate
    }
}

public struct WorkerFrame: Equatable, Sendable {
    public var header: WorkerHeader
    public var audio: [Float]

    public init(_ header: WorkerHeader, audio: [Float] = []) {
        self.header = header
        self.audio = audio
    }

    public func encoded() throws -> Data {
        let json = try JSONEncoder().encode(header)
        var data = Data(capacity: 8 + json.count + audio.count * 4)
        data.appendLength(json.count)
        data.append(json)
        data.appendLength(audio.count * 4)
        audio.withUnsafeBufferPointer { samples in
            for sample in samples {
                withUnsafeBytes(of: sample.bitPattern.littleEndian) { data.append(contentsOf: $0) }
            }
        }
        return data
    }
}

public enum WorkerProtocolError: Error, Equatable {
    case headerTooLarge(Int)
    case payloadTooLarge(Int)
    case payloadNotSamples(Int)
}

/// Takes bytes as they come off the pipe, in any pieces, and gives back whole
/// frames.
public struct FrameReader {
    public static let maxHeader = 1 << 20
    /// 10 minutes of 24 kHz audio, far more than one message carries.
    public static let maxPayload = 64 << 20

    private var buffer = Data()

    public init() {}

    /// The frames `bytes` completes. A malformed frame throws, and the worker is
    /// then restarted: the stream cannot be trusted past it.
    public mutating func read(_ bytes: Data) throws -> [WorkerFrame] {
        buffer.append(bytes)
        var frames: [WorkerFrame] = []
        while let frame = try next() { frames.append(frame) }
        return frames
    }

    private mutating func next() throws -> WorkerFrame? {
        let base = buffer.startIndex
        guard let headerLength = buffer.length(at: base) else { return nil }
        guard headerLength <= Self.maxHeader else { throw WorkerProtocolError.headerTooLarge(headerLength) }
        let headerStart = base + 4
        guard let payloadLength = buffer.length(at: headerStart + headerLength) else { return nil }
        guard payloadLength <= Self.maxPayload else { throw WorkerProtocolError.payloadTooLarge(payloadLength) }
        guard payloadLength % 4 == 0 else { throw WorkerProtocolError.payloadNotSamples(payloadLength) }
        let payloadStart = headerStart + headerLength + 4
        guard buffer.endIndex >= payloadStart + payloadLength else { return nil }

        let header = try JSONDecoder().decode(WorkerHeader.self, from: buffer[headerStart ..< headerStart + headerLength])
        var audio = [Float](repeating: 0, count: payloadLength / 4)
        buffer[payloadStart ..< payloadStart + payloadLength].withUnsafeBytes { raw in
            for i in audio.indices {
                audio[i] = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)))
            }
        }
        buffer = Data(buffer[(payloadStart + payloadLength)...])
        return WorkerFrame(header, audio: audio)
    }
}

private extension Data {
    mutating func appendLength(_ length: Int) {
        Swift.withUnsafeBytes(of: UInt32(length).bigEndian) { append(contentsOf: $0) }
    }

    /// The big-endian UInt32 at `index`, if all four bytes are there.
    func length(at index: Index) -> Int? {
        guard endIndex - index >= 4 else { return nil }
        return self[index ..< index + 4].reduce(0) { $0 << 8 | Int($1) }
    }
}
