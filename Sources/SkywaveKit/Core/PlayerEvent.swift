import Foundation

/// Everything the player reports upward. The probe logs these and `AppState`
/// reacts to them.
public enum PlayerEvent: Sendable {
    /// `AVPlayer.timeControlStatus` transition.
    case timeControl(TimeControl)
    /// `AVPlayerItem.status` transition.
    case itemStatus(ItemStatus)
    /// ICY `StreamTitle`, delivered by AVPlayer itself — no ICY parser needed.
    /// Empty when the station has cleared it.
    case metadata(String)
    /// `AVPlayerItemPlaybackStalled`.
    case stalled
    case failedToPlayToEnd(String)
    /// The server closed the stream cleanly. For live radio that is a failure too.
    case ended
    /// New entry in the item's error log. Non-fatal on its own.
    case errorLog(String)

    public enum TimeControl: String, Sendable {
        case paused, waitingToPlay, playing

        init(_ raw: Int) {
            switch raw {
            case 1: self = .waitingToPlay
            case 2: self = .playing
            default: self = .paused
            }
        }
    }

    public enum ItemStatus: String, Sendable {
        case unknown, readyToPlay, failed
    }
}

extension PlayerEvent: CustomStringConvertible {
    public var description: String {
        switch self {
        case .timeControl(let s): "timeControl=\(s.rawValue)"
        case .itemStatus(let s): "itemStatus=\(s.rawValue)"
        case .metadata(let s): "metadata: \(s)"
        case .stalled: "STALLED"
        case .failedToPlayToEnd(let s): "FAILED: \(s)"
        case .ended: "ENDED"
        case .errorLog(let s): "errorLog: \(s)"
        }
    }
}

/// An event together with the playback it came from; see `StreamPlayer.isCurrent`.
public struct PlayerSignal: Sendable {
    public let event: PlayerEvent
    let generation: Int
}

/// Snapshot of `AVPlayerItem.accessLog()`, sampled on a timer by the probe.
public struct StreamStats: Sendable {
    public var stalls: Int
    public var bytesTransferred: Int64
    public var observedBitrate: Double
    public var indicatedBitrate: Double
    public var serverAddressChanges: Int
    public var isPlaybackLikelyToKeepUp: Bool
    public var isPlaybackBufferEmpty: Bool
}
