import Foundation
import os

/// Keeps the last minute of a station on hand, over its own connection.
///
/// It stores the broadcast bytes exactly as they arrive and never decodes them.
/// Saving a moment is then a copy, not a re-encode: bit-identical to what went
/// out, and none of the CoreAudio machinery a PCM pipeline would need.
///
/// The player's own audio cannot be used for this — `MTAudioProcessingTap`
/// yields nothing on 15 of the catalog's 20 stations.
public final class StreamRecorder: NSObject, @unchecked Sendable {
    /// How much history to keep.
    public let seconds: TimeInterval

    private let lock = OSAllocatedUnfairLock()
    /// Timestamped so the window is exactly `seconds` whatever the bitrate is,
    /// including variable ones.
    private var chunks: [(at: ContinuousClock.Instant, data: Data)] = []
    private var codec: AudioCodec?
    /// What the current connection has sent before proving to be audio. Kept
    /// apart so an error page neither joins nor replaces the held audio.
    private var unproven = Data()
    /// When the current connection proved to be audio.
    private var audioSince: ContinuousClock.Instant?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    /// The URL to hold, while it is wanted. Nil once stopped, which is how a
    /// finished request tells a deliberate stop from a dropped connection.
    private var wanted: URL?
    private var retry: Task<Void, Never>?
    private let retryPolicy: CaptureRetry
    private var failures = 0
    /// The status of the current or last connection, if it was turned away.
    private var rejection: Int?
    private let configuration: URLSessionConfiguration

    /// Called, on any thread, when there starts or stops being audio to save.
    /// Set it before `start`.
    public var onAvailabilityChange: (@Sendable () -> Void)?

    public convenience init(seconds: TimeInterval = 60) {
        self.init(seconds: seconds, retry: CaptureRetry(), configuration: .ephemeral)
    }

    package init(seconds: TimeInterval = 60, retry: CaptureRetry, configuration: URLSessionConfiguration) {
        self.seconds = seconds
        retryPolicy = retry
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.configuration = configuration
        super.init()
    }

    public var isRunning: Bool {
        lock.withLock { wanted != nil }
    }

    /// Whether a moment saved now would hold anything.
    public var hasAudio: Bool {
        lock.withLock {
            trimLocked()
            return !chunks.isEmpty
        }
    }

    /// Asking again for the URL already being held keeps what is held. It also
    /// cuts a retry delay short, since the player has just redialled the same
    /// station, unless the station refused.
    public func start(url: URL) {
        change {
            if wanted == url {
                guard task == nil, !CaptureRetry.isRefusal(rejection) else { return }
                retry?.cancel()
                retry = nil
                connectLocked(to: url)
            } else {
                stopLocked()
                wanted = url
                connectLocked(to: url)
            }
        }
    }

    private func connectLocked(to url: URL) {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)

        // No `Icy-MetaData` header: metadata would be interleaved into the audio
        // and corrupt anything saved from it.
        let task = session.dataTask(with: URLRequest(url: url))
        self.session = session
        self.task = task
        rejection = nil
        task.resume()
    }

    public func stop() {
        change { stopLocked() }
    }

    private func stopLocked() {
        retry?.cancel()
        retry = nil
        session?.invalidateAndCancel()
        session = nil
        task = nil
        wanted = nil
        codec = nil
        unproven = Data()
        audioSince = nil
        rejection = nil
        failures = 0
        chunks.removeAll()
    }

    /// Runs `body` under the lock and reports, outside it, if availability changed.
    private func change(_ body: () -> Void) {
        let changed = lock.withLockUnchecked {
            let hadAudio = !chunks.isEmpty
            body()
            return hadAudio == chunks.isEmpty
        }
        if changed { onAvailabilityChange?() }
    }

    /// The capture connection is separate from the player's, so it can die on
    /// its own while playback carries on — and then a moment would quietly hold
    /// nothing but stale audio. Reconnects until told to stop.
    private func reconnectLocked() {
        guard let url = wanted else { return }
        let delay = retryPolicy.delay(afterFailures: failures, status: rejection)
        failures += 1
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            self.change {
                guard !Task.isCancelled, self.wanted == url, self.task == nil else { return }
                self.trimLocked()
                self.connectLocked(to: url)
            }
        }
    }

    /// The held audio, oldest byte first, with the extension its codec calls for.
    ///
    /// Usually holds rather more than `seconds`: Icecast sends several seconds of
    /// pre-buffer the moment you connect, so the bytes that arrive in the first
    /// instant already cover a stretch of airtime. The window is trimmed by
    /// arrival time, which bounds memory; the real duration is read from the
    /// finished file.
    ///
    /// - Returns: `nil` when nothing has been captured yet.
    public func snapshot() -> (data: Data, fileExtension: String)? {
        lock.withLock {
            trimLocked()
            guard !chunks.isEmpty, let codec else { return nil }
            var data = Data()
            data.reserveCapacity(chunks.reduce(0) { $0 + $1.data.count })
            for chunk in chunks { data.append(chunk.data) }

            // The window opens mid-frame. Players tolerate that, but converters
            // do not: afconvert refuses an ADTS file whose first bytes are the
            // tail of a frame, so the leading partial frame is dropped.
            if let start = codec.firstFrame(in: data), start > 0 {
                data = data.subdata(in: start..<data.count)
            }
            return (data, codec.rawValue)
        }
    }

    private func trimLocked() {
        let cutoff = ContinuousClock.now - .seconds(seconds)
        guard let keepFrom = chunks.firstIndex(where: { $0.at >= cutoff }) else {
            chunks.removeAll()
            return
        }
        chunks.removeFirst(keepFrom)
    }
}

extension StreamRecorder: URLSessionDataDelegate {
    public func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let accepted = lock.withLock {
            guard task === dataTask, let http = response as? HTTPURLResponse else { return false }
            guard (200..<300).contains(http.statusCode) else {
                rejection = http.statusCode
                return false
            }
            return true
        }
        completionHandler(accepted ? .allow : .cancel)
    }

    public func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        change {
            guard task === dataTask else { return }
            if audioSince != nil {
                chunks.append((ContinuousClock.now, data))
            } else {
                unproven.append(data)
                guard let found = AudioCodec.detect(in: unproven) else {
                    // Completion then schedules the retry.
                    let searched = unproven.count - AudioCodec.tagLength(in: unproven)
                    if searched >= AudioCodec.searchLimit { dataTask.cancel() }
                    return
                }
                // One file cannot hold two codecs.
                if codec != found { chunks.removeAll() }
                codec = found
                audioSince = ContinuousClock.now
                chunks.append((ContinuousClock.now, unproven.dropFirst(AudioCodec.tagLength(in: unproven))))
                unproven = Data()
            }
            trimLocked()
        }
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        // An endless stream only ends by failing, so any completion while the
        // recorder is still wanted means the connection dropped. Held audio is
        // kept: a gap is better than losing the last minute entirely.
        change {
            guard self.task === task else { return }
            self.task = nil
            self.session = nil
            unproven = Data()
            if let audioSince, ContinuousClock.now - audioSince >= retryPolicy.stableCapture { failures = 0 }
            audioSince = nil
            session.finishTasksAndInvalidate()
            reconnectLocked()
        }
    }
}
