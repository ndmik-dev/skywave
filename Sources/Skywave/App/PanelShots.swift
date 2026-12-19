#if DEBUG
import SwiftUI
import AVFoundation
import SkywaveKit

@MainActor
enum PanelShots {
    static func render() {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let samples = [("NTS", "The Early Bird Show", 60), ("dublab", "Beats of All-Nations", 37)]
        let moments = samples.map { station, title, seconds in
            let url = folder.appending(path: station + ".caf")
            let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
            let frames = AVAudioFrameCount(seconds * 8000)
            let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            audio.frameLength = frames
            for i in 0..<Int(frames) {
                let t = Double(i) / 8000
                audio.floatChannelData![0][i] = Float(sin(t * 1382) * (0.4 + 0.3 * sin(t * 0.7) + 0.2 * cos(t * 2.3)))
            }
            let file = try! AVAudioFile(forWriting: url, settings: format.settings)
            try! file.write(from: audio)
            return Moment(url: url, stationName: station, title: title,
                          capturedAt: Date(timeIntervalSince1970: 1797350400 + Double(seconds * 100)),
                          duration: Double(seconds))
        }
        for scheme in [ColorScheme.dark, .light] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            for scene in ["stations", "kept", "moments"] {
                if scene == "kept" && scheme == .light { continue }
                let mode: PanelMode = scene == "moments" ? .moments : .stations
                let state = AppState(demo: moments, showingSave: scene == "kept")
                let content = PanelView(state: state, mode: mode)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .clipShape(.rect(cornerRadius: 16))
                    .environment(\.colorScheme, scheme)
                let view = NSHostingView(rootView: content)
                view.frame.size = view.fittingSize
                view.layoutSubtreeIfNeeded()
                if mode == .moments {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    view.layoutSubtreeIfNeeded()
                }
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                let name = scene + (scheme == .dark ? "" : "-light")
                try! rep.representation(using: .png, properties: [:])!
                    .write(to: URL(fileURLWithPath: "docs/\(name).png"))
            }
        }
    }
}
#endif
