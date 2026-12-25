import AVFoundation
import Foundation

/// Thin AVPlayer wrapper for a single live stream.
///
/// Deliberately does not retry, reconnect or hide anything: it reports AVPlayer's
/// raw behaviour, and `Resilience` decides what to do about it.
@MainActor
public final class StreamPlayer {
    public nonisolated let events: AsyncStream<PlayerSignal>
    private nonisolated let emit: AsyncStream<PlayerSignal>.Continuation

    private let player = AVPlayer()
    package private(set) var item: AVPlayerItem?
    /// Bumped by every `play` and `stop`, so what an earlier item left queued in
    /// `events` can be told from what the current one reports.
    private var generation = 0
    private var metadataOutput: AVPlayerItemMetadataOutput?
    private var metadataDelegate: MetadataDelegate?
    private var observations: [NSKeyValueObservation] = []
    private var notificationTasks: [Task<Void, Never>] = []

    public init() {
        (events, emit) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    /// Whether the signal is about what is playing now. Ask when handling it,
    /// not when it is queued.
    public func isCurrent(_ signal: PlayerSignal) -> Bool {
        signal.generation == generation
    }

    /// - Parameters:
    ///   - gain: per-station level from the catalog, assigned straight to
    ///     `AVPlayer.volume`. It can only attenuate, so stations quieter than the
    ///     −16 LUFS target stay at 1.0.
    ///   - muted: silences output only. The stream is still fetched and decoded,
    ///     so an endurance run stays valid while muted.
    public func play(url: URL, gain: Float = 1.0, muted: Bool = false) {
        stop()

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        self.item = item
        let send: @Sendable (PlayerEvent) -> Void = { [emit, generation] event in
            emit.yield(PlayerSignal(event: event, generation: generation))
        }

        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        let delegate = MetadataDelegate { title in send(.metadata(title)) }
        output.setDelegate(delegate, queue: .main)
        item.add(output)
        metadataOutput = output
        metadataDelegate = delegate

        observe(item: item, send: send)
        player.replaceCurrentItem(with: item)
        player.volume = gain
        player.isMuted = muted
        player.play()
    }

    /// Ramps the output down. Used by the sleep timer: cutting a stream off dead
    /// wakes people as surely as the sound did.
    public func fadeOut(over duration: Duration, steps: Int = 40) async {
        let start = player.volume
        guard start > 0, steps > 0 else { return }
        let step = duration / steps
        for index in 1...steps {
            try? await Task.sleep(for: step)
            guard !Task.isCancelled else { return }
            player.volume = start * Float(steps - index) / Float(steps)
        }
    }

    /// Restores the level after a fade that was called off.
    public func setVolume(_ volume: Float) {
        player.volume = volume
    }

    public func stop() {
        generation += 1
        notificationTasks.forEach { $0.cancel() }
        notificationTasks.removeAll()
        observations.removeAll()
        if let item, let metadataOutput { item.remove(metadataOutput) }
        metadataOutput = nil
        metadataDelegate = nil
        player.replaceCurrentItem(with: nil)
        item = nil
    }

    public func finish() {
        stop()
        emit.finish()
    }

    public var stats: StreamStats? {
        guard let item else { return nil }
        let event = item.accessLog()?.events.last
        return StreamStats(
            stalls: event?.numberOfStalls ?? 0,
            bytesTransferred: event?.numberOfBytesTransferred ?? 0,
            observedBitrate: event?.observedBitrate ?? 0,
            indicatedBitrate: event?.indicatedBitrate ?? 0,
            serverAddressChanges: event?.numberOfServerAddressChanges ?? 0,
            isPlaybackLikelyToKeepUp: item.isPlaybackLikelyToKeepUp,
            isPlaybackBufferEmpty: item.isPlaybackBufferEmpty
        )
    }

    // MARK: - Observation

    private func observe(item: AVPlayerItem, send: @escaping @Sendable (PlayerEvent) -> Void) {
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { player, _ in
            send(.timeControl(.init(player.timeControlStatus.rawValue)))
        })
        observations.append(item.observe(\.status, options: [.new]) { item, _ in
            let status: PlayerEvent.ItemStatus = switch item.status {
            case .readyToPlay: .readyToPlay
            case .failed: .failed
            default: .unknown
            }
            send(.itemStatus(status))
            if case .failed = status, let error = item.error {
                send(.failedToPlayToEnd(error.localizedDescription))
            }
        })

        watch(.AVPlayerItemPlaybackStalled, on: item) { _ in send(.stalled) }
        // A live stream has no end: this is the server closing the connection,
        // after which AVPlayer only pauses.
        watch(.AVPlayerItemDidPlayToEndTime, on: item) { _ in send(.ended) }
        watch(.AVPlayerItemFailedToPlayToEndTime, on: item) { note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            send(.failedToPlayToEnd(error?.localizedDescription ?? "unknown"))
        }
        watch(.AVPlayerItemNewErrorLogEntry, on: item) { note in
            guard let item = note.object as? AVPlayerItem,
                  let entry = item.errorLog()?.events.last else { return }
            send(.errorLog("\(entry.errorStatusCode) \(entry.errorComment ?? "")"))
        }
    }

    private func watch(
        _ name: Notification.Name,
        on object: AVPlayerItem,
        handler: @escaping @Sendable (Notification) -> Void
    ) {
        let stream = NotificationCenter.default.notifications(named: name, object: object)
        notificationTasks.append(Task {
            for await note in stream { handler(note) }
        })
    }
}

/// AVPlayer surfaces ICY `StreamTitle` through the item's timed metadata.
///
/// Stations also emit `icy/json`, which on NTS is a literal empty `{}`, so items
/// are matched by identifier rather than taken as they come.
private final class MetadataDelegate: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    private static let streamTitle = AVMetadataIdentifier("icy/StreamTitle")
    private static let streamURL = AVMetadataIdentifier("icy/StreamUrl")

    private let onTitle: @Sendable (String) -> Void

    init(onTitle: @escaping @Sendable (String) -> Void) {
        self.onTitle = onTitle
    }

    func metadataOutput(
        _ output: AVPlayerItemMetadataOutput,
        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
        from track: AVPlayerItemTrack?
    ) {
        for group in groups {
            let titles = group.items
                .filter { $0.identifier == Self.streamTitle || $0.commonKey == .commonKeyTitle }
                .compactMap { $0.value(forKey: "stringValue") as? String }
                .filter { !$0.isEmpty }
            titles.forEach(onTitle)
            // AVPlayer drops an empty StreamTitle, so the station clearing it shows
            // up as an ICY update without one: no items, or only the StreamUrl.
            if titles.isEmpty, group.items.allSatisfy({ $0.identifier == Self.streamURL }) {
                onTitle("")
            }
        }
    }
}
