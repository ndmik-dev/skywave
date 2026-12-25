import Foundation

/// The two codecs a clip can be saved as, recognised from the bytes themselves.
///
/// `Content-Type` is not trusted: some stations send a generic MIME type with
/// real audio, and an error page can arrive with a 200. Containers such as Ogg
/// are deliberately not recognised, since raw bytes cut from the middle of one
/// do not make a playable file.
package enum AudioCodec: String, Sendable {
    case mp3
    case aac

    /// How far into a connection, past any tag, the first frames have to appear.
    package static let searchLimit = 64 * 1024
    /// Room for embedded cover art. A tag claiming more is not believed.
    private static let longestTag = 4 * 1024 * 1024

    package static func detect(in data: Data) -> AudioCodec? {
        let bytes = [UInt8](data.dropFirst(tagLength(in: data)).prefix(searchLimit))
        for index in bytes.indices where bytes[index] == 0xFF {
            if mp3.hasFrames(in: bytes, at: index) { return .mp3 }
            if aac.hasFrames(in: bytes, at: index) { return .aac }
        }
        return nil
    }

    /// Length of the ID3v2 tag the data opens with, or zero. It can exceed the
    /// data at hand while the tag is still arriving.
    package static func tagLength(in data: Data) -> Int {
        let header = [UInt8](data.prefix(10))
        // The size is four 7-bit bytes, so that it never looks like a sync word.
        guard header.count == 10, header.starts(with: Data("ID3".utf8)),
              header[6...].allSatisfy({ $0 < 0x80 }) else { return 0 }
        let body = header[6...].reduce(0) { $0 << 7 | Int($1) }
        let footer = header[5] & 0x10 == 0 ? 0 : 10
        return body <= longestTag ? header.count + body + footer : 0
    }

    /// Offset of the first whole frame.
    package func firstFrame(in data: Data) -> Int? {
        let bytes = [UInt8](data.prefix(Self.searchLimit))
        return bytes.indices.first { hasFrames(in: bytes, at: $0) }
    }

    /// Three headers in a row, each where the previous frame says it ends. A
    /// lone sync word turns up in any binary payload.
    private func hasFrames(in bytes: [UInt8], at start: Int) -> Bool {
        var index = start
        for _ in 0..<2 {
            guard let length = frameLength(in: bytes, at: index) else { return false }
            index += length
        }
        return frameLength(in: bytes, at: index) != nil
    }

    private func frameLength(in bytes: [UInt8], at index: Int) -> Int? {
        guard index + 6 < bytes.count, bytes[index] == 0xFF else { return nil }
        switch self {
        case .aac: return adtsLength(in: bytes, at: index)
        case .mp3: return mpegLength(bytes[index + 1], bytes[index + 2])
        }
    }

    private func adtsLength(in bytes: [UInt8], at index: Int) -> Int? {
        guard bytes[index + 1] & 0xF6 == 0xF0, (bytes[index + 2] >> 2) & 0x0F < 13 else { return nil }
        let length = (Int(bytes[index + 3] & 0x03) << 11)
            | (Int(bytes[index + 4]) << 3)
            | (Int(bytes[index + 5]) >> 5)
        return length > 7 ? length : nil
    }

    private func mpegLength(_ second: UInt8, _ third: UInt8) -> Int? {
        let version = (second >> 3) & 0x03 // 0: 2.5, 1: reserved, 2: 2, 3: 1
        let layer = 4 - Int((second >> 1) & 0x03) // 4 is reserved
        let bitrateIndex = Int(third >> 4)
        let rateIndex = Int((third >> 2) & 0x03)
        guard second & 0xE0 == 0xE0, version != 1, layer != 4,
              (1...14).contains(bitrateIndex), rateIndex != 3 else { return nil }

        let isVersion1 = version == 3
        let kbps: [Int] = switch (isVersion1, layer) {
        case (true, 1): [32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448]
        case (true, 2): [32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384]
        case (true, _): [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        case (false, 1): [32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256]
        case (false, _): [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        }
        let bitrate = kbps[bitrateIndex - 1] * 1000
        let sampleRate = [44_100, 48_000, 32_000][rateIndex] / (isVersion1 ? 1 : version == 2 ? 2 : 4)
        let padding = Int((third >> 1) & 0x01)

        if layer == 1 { return (12 * bitrate / sampleRate + padding) * 4 }
        let samplesOver8 = layer == 3 && !isVersion1 ? 72 : 144
        return samplesOver8 * bitrate / sampleRate + padding
    }
}
