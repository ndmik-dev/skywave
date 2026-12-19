import AppKit
import SwiftUI
import SkywaveKit

/// The panel's visual language, taken from the "Ефір" mockups.
enum Theme {
    /// Selection, the play button, waveforms — the one accent the panel uses.
    static let signal = Color(red: 0xC6 / 255, green: 0x38 / 255, blue: 0x2E / 255)
    static let onAir = Color(red: 0x37 / 255, green: 0xC2 / 255, blue: 0x6B / 255)
    static let idle = Color(red: 0xD2 / 255, green: 0xA0 / 255, blue: 0x3C / 255)
    static let offAir = Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x93 / 255)

    static let width: CGFloat = 356
}

struct Artwork: View {
    let station: Station
    var size: CGFloat = 46

    var body: some View {
        ZStack {
            LinearGradient(colors: [shade(0.55), shade(0.26)], startPoint: .topLeading, endPoint: .bottomTrailing)
            ForEach(0..<7) { ring in
                Circle().stroke(.white.opacity(0.17), lineWidth: 1)
                    .frame(width: size * (0.32 + CGFloat(ring) * 0.18))
                    .offset(x: size * 0.32, y: -size * 0.30)
            }
            Text(initial)
                .font(.system(size: size * 0.36, weight: .black, design: .rounded))
                .tracking(-0.8)
                .foregroundStyle(.white)
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .padding(4)
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.17, style: .continuous))
        .accessibilityHidden(true)
    }

    private var initial: String {
        let words = station.name.split(separator: " ")
        return words.count == 1 ? String(station.name.prefix(3)).uppercased()
            : String(words.prefix(3).compactMap(\.first)).uppercased()
    }

    /// Stable hue per station — `hashValue` is salted per process and would give
    /// a station a different colour on every launch.
    private var hue: Double {
        var hash: UInt64 = 5381
        for byte in station.id.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return Double(hash % 360) / 360
    }

    private func shade(_ brightness: Double) -> Color {
        Color(hue: hue, saturation: 0.62, brightness: brightness)
    }
}

/// Whether a station is on air.
///
/// Filled means the station's API answered: green on air, amber answering but
/// with no title, grey off air. An outline means there is no API to ask — the
/// twelve ICY and HLS stations say nothing about themselves, and a filled dot
/// there would be an invention.
struct StatusDot: View {
    let playing: NowPlaying?
    var unreachable = false

    var body: some View {
        Group {
            if unreachable {
                Circle().fill(Theme.offAir)
            } else if let playing {
                Circle().fill(color(playing))
            } else {
                Circle().strokeBorder(.tertiary, lineWidth: 1)
            }
        }
        .frame(width: 6, height: 6)
        // Decoration: the row's own label already says the state in words.
        .accessibilityHidden(true)
    }

    private func color(_ playing: NowPlaying) -> Color {
        if playing.isOffAir { return Theme.offAir }
        return playing.isEmpty ? Theme.idle : Theme.onAir
    }
}
