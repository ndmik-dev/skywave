/// What one press of play/pause does. The panel button, its label, the hotkey
/// and the media keys all ask here, so they cannot disagree.
public enum PlaybackToggle: Sendable {
    case play
    case pause

    /// - Parameter gaveUp: retrying was abandoned. Nothing is running then, so a
    ///   press has to retry rather than pause silence.
    public init(isTuned: Bool, isPaused: Bool, gaveUp: Bool) {
        self = isTuned && !isPaused && !gaveUp ? .pause : .play
    }
}
