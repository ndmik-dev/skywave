import Foundation
import Network

#if canImport(AppKit)
import AppKit
#endif

public enum ReconnectReason: String, Sendable {
    /// The machine woke up; a stream socket rarely survives sleep.
    case wake
    /// The network came back after being unreachable.
    case networkReturned
    case stalled
    case failed
    /// Nothing failed outright, but playback never resumed either.
    case watchdog
}

/// Watches for the things that quietly kill a long-running stream and asks for a
/// reconnect, backing off so a station that is genuinely down is not hammered.
///
/// It holds no player of its own — it only observes and signals.
@MainActor
public final class Resilience {
    /// Called with the reason and how many attempts have been made in a row since
    /// playback last held.
    public var onReconnect: ((ReconnectReason, Int) -> Void)?
    /// Called once when retrying is abandoned. Without this the panel says
    /// "reconnecting" forever, which is indistinguishable from a slow station.
    public var onGaveUp: (() -> Void)?

    /// Injectable so the checks can exercise the same logic in milliseconds.
    public struct Policy: Sendable {
        /// Rises while reconnects keep failing, resets once playback has held.
        public var backoff: [Duration]
        /// How long playback may stay stopped, while a station is selected,
        /// before the watchdog treats it as stuck.
        public var watchdogGrace: Duration
        public var watchdogPoll: Duration
        /// Consecutive failures before giving up. With the default backoff that
        /// is about a minute and a half of trying, which separates a station
        /// having a bad moment from one that is gone.
        public var maxAttempts: Int
        /// How long playback has to hold before the backoff and the attempts start
        /// over. A server that sends a moment of audio and hangs up would
        /// otherwise be redialled forever.
        public var stablePlayback: Duration

        public init(
            backoff: [Duration] = [.seconds(2), .seconds(5), .seconds(10), .seconds(20), .seconds(30)],
            watchdogGrace: Duration = .seconds(25),
            watchdogPoll: Duration = .seconds(5),
            maxAttempts: Int = 6,
            stablePlayback: Duration = .seconds(10)
        ) {
            self.backoff = backoff
            self.watchdogGrace = watchdogGrace
            self.watchdogPoll = watchdogPoll
            self.maxAttempts = maxAttempts
            self.stablePlayback = stablePlayback
        }
    }

    private let policy: Policy

    /// Given up, but willing to try again if the network drops and returns.
    private var waitingForNetwork = false
    /// True between a play request and an explicit stop.
    private var isWanted = false
    private var isPlaying = false
    /// Reconnects made in a row, while online, without playback holding.
    private var attempt = 0
    private var backoffStep = 0
    private var playingSince: ContinuousClock.Instant?
    private var notPlayingSince: ContinuousClock.Instant?

    private var tasks: [Task<Void, Never>] = []
    private var pendingReconnect: Task<Void, Never>?
    private var monitor: NWPathMonitor?
    private var isOnline = true

    public init(policy: Policy = Policy()) {
        self.policy = policy
    }

    public func start() {
        guard tasks.isEmpty else { return }

        #if canImport(AppKit)
        let wakes = NSWorkspace.shared.notificationCenter
            .notifications(named: NSWorkspace.didWakeNotification)
        tasks.append(Task { [weak self] in
            for await _ in wakes { self?.reconnect(.wake) }
        })
        #endif

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(satisfied: satisfied) }
        }
        monitor.start(queue: DispatchQueue(label: "skywave.path"))
        self.monitor = monitor

        tasks.append(Task { [weak self] in await self?.watchdogLoop() })
    }

    public func stop() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        cancelPending()
        monitor?.cancel()
        monitor = nil
    }

    // MARK: - Playback state

    /// A station was requested. Reconnects are armed from here until `noteStopped`.
    public func noteStarted() {
        waitingForNetwork = false
        isWanted = true
        isPlaying = false
        playingSince = nil
        notPlayingSince = ContinuousClock.now
    }

    public func notePlaying() {
        waitingForNetwork = false
        isPlaying = true
        notPlayingSince = nil
        if playingSince == nil { playingSince = ContinuousClock.now }
        // AVPlayer recovered by itself; reconnecting now would cut healthy audio.
        cancelPending()
    }

    public func notePaused() {
        guard isWanted, isPlaying else { return }
        endPlayback()
    }

    public func noteStalled() { reconnect(.stalled) }

    public func noteFailed() { reconnect(.failed) }

    public func noteStopped() {
        waitingForNetwork = false
        isWanted = false
        isPlaying = false
        playingSince = nil
        notPlayingSince = nil
        attempt = 0
        backoffStep = 0
        cancelPending()
    }

    private func endPlayback() {
        if let playingSince, ContinuousClock.now - playingSince >= policy.stablePlayback {
            attempt = 0
            backoffStep = 0
        }
        playingSince = nil
        isPlaying = false
        notPlayingSince = ContinuousClock.now
    }

    private func cancelPending() {
        pendingReconnect?.cancel()
        pendingReconnect = nil
    }

    // MARK: - Triggers

    public func networkChanged(satisfied: Bool) {
        let returned = satisfied && !isOnline
        isOnline = satisfied
        // Only the return matters; the loss already shows up as a stall.
        guard returned, isWanted || waitingForNetwork else { return }
        waitingForNetwork = false
        isWanted = true
        // Earlier failures were the network's, not the station's: start clean,
        // and do not sit out a delay that was chosen while offline.
        cancelPending()
        endPlayback()
        attempt = 0
        backoffStep = 0
        fire(.networkReturned)
    }

    private func watchdogLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: policy.watchdogPoll)
            guard !Task.isCancelled, isWanted, !isPlaying,
                  let since = notPlayingSince,
                  ContinuousClock.now - since > policy.watchdogGrace else { continue }
            reconnect(.watchdog)
        }
    }

    private func reconnect(_ reason: ReconnectReason) {
        guard isWanted, pendingReconnect == nil else { return }
        endPlayback()
        guard attempt < policy.maxAttempts || !isOnline else {
            // Stop asking. The caller decides what to tell the user; hammering a
            // dead host forever helps nobody.
            waitingForNetwork = true
            isWanted = false
            notPlayingSince = nil
            onGaveUp?()
            return
        }
        let delay = policy.backoff[min(backoffStep, policy.backoff.count - 1)]

        pendingReconnect = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.isWanted else { return }
            self.pendingReconnect = nil
            self.backoffStep += 1
            self.fire(reason)
        }
    }

    /// Counted here rather than when scheduled, so a reconnect called off by a
    /// recovery is not held against the station. Neither is one made offline.
    private func fire(_ reason: ReconnectReason) {
        if isOnline { attempt += 1 }
        onReconnect?(reason, attempt)
    }
}
