import Foundation

/// Radio.co. Reports only `current_track`, which turns over with every song, so it
/// is surfaced as the track: a show would announce each one as a new programme.
package struct RadioCoAdapter: NowPlayingAdapter {
    package func fetch(_ station: Station) async throws -> NowPlaying {
        let id = try HTTP.adapterId(station)
        let url = URL(string: "https://public.radio.co/stations/\(id)/status")!
        let response = try await HTTP.get(url, as: Response.self)

        return Self.nowPlaying(status: response.status, title: response.currentTrack?.title)
    }

    package static func nowPlaying(status: String?, title: String?) -> NowPlaying {
        guard status != "offline" else { return .offAir }
        return NowPlaying(track: Cleanup.title(title))
    }

    private struct Response: Decodable {
        let status: String?
        @Lenient var currentTrack: Track?

        struct Track: Decodable {
            let title: String?
        }
    }
}
