import AVFoundation
import SwiftUI

/// Measured amplitude envelope for a saved moment, normalized to `0...1`.
struct MomentEnvelope: Sendable, Equatable {
    let bars: [CGFloat]
    /// `true` when derived from decoded audio via `AVAssetReader`; `false` when
    /// the file could not be read and a restrained static fallback is shown.
    let isMeasured: Bool

    static func fallback(barCount: Int) -> MomentEnvelope {
        let count = max(barCount, 1)
        return MomentEnvelope(
            bars: [CGFloat](repeating: 0.22, count: count),
            isMeasured: false
        )
    }
}

/// Decodes local moment audio off the main thread with `AVAssetReader` and
/// caches the resulting amplitude envelopes across tab switches and redraws.
actor MomentEnvelopeStore {
    static let shared = MomentEnvelopeStore()

    private struct CacheKey: Hashable, Sendable {
        let url: URL
        let fileSize: Int64
        let modifiedAt: TimeInterval
        let barCount: Int
    }

    private var cache: [CacheKey: MomentEnvelope] = [:]
    private var inFlight: [CacheKey: Task<MomentEnvelope, Never>] = [:]

    func envelope(for url: URL, barCount: Int) async -> MomentEnvelope {
        let key = Self.cacheKey(for: url, barCount: barCount)
        if let cached = cache[key] {
            return cached
        }
        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task.detached(priority: .utility) {
            await Self.extract(url: url, barCount: barCount)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        cache[key] = result
        return result
    }

    func invalidate(url: URL) {
        cache = cache.filter { $0.key.url != url }
        for (key, task) in inFlight where key.url == url {
            task.cancel()
            inFlight[key] = nil
        }
    }

    private static func cacheKey(for url: URL, barCount: Int) -> CacheKey {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return CacheKey(
            url: url,
            fileSize: Int64(values?.fileSize ?? 0),
            modifiedAt: values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0,
            barCount: barCount
        )
    }

    /// Reads interleaved Float32 PCM samples from the first audio track and
    /// collapses them into `barCount` normalized RMS amplitude bars.
    private static func extract(url: URL, barCount: Int) async -> MomentEnvelope {
        guard barCount > 0, FileManager.default.isReadableFile(atPath: url.path) else {
            return .fallback(barCount: barCount)
        }

        do {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let track = tracks.first else {
                return .fallback(barCount: barCount)
            }
            if Task.isCancelled { return .fallback(barCount: barCount) }

            let reader = try AVAssetReader(asset: asset)
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                return .fallback(barCount: barCount)
            }
            reader.add(output)
            guard reader.startReading() else {
                return .fallback(barCount: barCount)
            }

            // Aggregate into small fixed-length RMS micro-windows so peak memory
            // stays minimal and binning uses the real decoded length rather than
            // an estimated header duration.
            let windowFloats = 512
            var microRMS: [Float] = []
            microRMS.reserveCapacity(4096)
            var sumSquares: Double = 0
            var countInWindow = 0
            var scratch: [Float] = []

            while reader.status == .reading {
                if Task.isCancelled {
                    reader.cancelReading()
                    return .fallback(barCount: barCount)
                }
                guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
                guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }

                let byteLength = CMBlockBufferGetDataLength(blockBuffer)
                let floatCount = byteLength / MemoryLayout<Float>.stride
                guard floatCount > 0 else { continue }

                var dataPointer: UnsafeMutablePointer<CChar>?
                var lengthAtOffset = 0
                let pointerStatus = CMBlockBufferGetDataPointer(
                    blockBuffer,
                    atOffset: 0,
                    lengthAtOffsetOut: &lengthAtOffset,
                    totalLengthOut: nil,
                    dataPointerOut: &dataPointer
                )

                if pointerStatus == kCMBlockBufferNoErr, lengthAtOffset >= byteLength, let dataPointer {
                    dataPointer.withMemoryRebound(to: Float.self, capacity: floatCount) { samples in
                        accumulate(
                            samples: UnsafeBufferPointer(start: samples, count: floatCount),
                            windowFloats: windowFloats,
                            sumSquares: &sumSquares,
                            countInWindow: &countInWindow,
                            microRMS: &microRMS
                        )
                    }
                } else {
                    if scratch.count < floatCount {
                        scratch = [Float](repeating: 0, count: floatCount)
                    }
                    let copyStatus = scratch.withUnsafeMutableBytes { rawBuffer -> OSStatus in
                        guard let base = rawBuffer.baseAddress else {
                            return kCMBlockBufferBadLengthParameterErr
                        }
                        return CMBlockBufferCopyDataBytes(
                            blockBuffer,
                            atOffset: 0,
                            dataLength: byteLength,
                            destination: base
                        )
                    }
                    if copyStatus == kCMBlockBufferNoErr {
                        scratch.withUnsafeBufferPointer { buffer in
                            let slice = UnsafeBufferPointer(start: buffer.baseAddress, count: floatCount)
                            accumulate(
                                samples: slice,
                                windowFloats: windowFloats,
                                sumSquares: &sumSquares,
                                countInWindow: &countInWindow,
                                microRMS: &microRMS
                            )
                        }
                    }
                }
            }

            if countInWindow > 0 {
                microRMS.append(Float(sqrt(sumSquares / Double(countInWindow))))
            }

            // Broadcast ring-buffer clips can end on a partial final frame, which
            // may leave the reader in `.failed` after decoding valid audio. Keep
            // any real samples already decoded unless cancelled.
            guard !Task.isCancelled, reader.status != .cancelled, !microRMS.isEmpty else {
                return .fallback(barCount: barCount)
            }

            return MomentEnvelope(
                bars: downsampleAndNormalize(microRMS: microRMS, barCount: barCount),
                isMeasured: true
            )
        } catch {
            return .fallback(barCount: barCount)
        }
    }

    private static func accumulate(
        samples: UnsafeBufferPointer<Float>,
        windowFloats: Int,
        sumSquares: inout Double,
        countInWindow: inout Int,
        microRMS: inout [Float]
    ) {
        for sample in samples {
            if sample.isFinite {
                let value = Double(sample)
                sumSquares += value * value
            }
            countInWindow += 1
            if countInWindow >= windowFloats {
                microRMS.append(Float(sqrt(sumSquares / Double(countInWindow))))
                sumSquares = 0
                countInWindow = 0
            }
        }
    }

    private static func downsampleAndNormalize(microRMS: [Float], barCount: Int) -> [CGFloat] {
        var buckets = [Double](repeating: 0, count: barCount)
        let total = microRMS.count

        if total >= barCount {
            for bar in 0..<barCount {
                let start = (bar * total) / barCount
                let end = max(start + 1, ((bar + 1) * total) / barCount)
                var sumSquares = 0.0
                for index in start..<min(end, total) {
                    let v = Double(microRMS[index])
                    sumSquares += v * v
                }
                let count = Double(max(min(end, total) - start, 1))
                buckets[bar] = sqrt(sumSquares / count)
            }
        } else {
            for bar in 0..<barCount {
                let position = Double(bar) * Double(total - 1) / Double(max(barCount - 1, 1))
                let low = Int(position.rounded(.down))
                let high = min(low + 1, total - 1)
                let fraction = position - Double(low)
                let interpolated = Double(microRMS[low]) * (1 - fraction) + Double(microRMS[high]) * fraction
                buckets[bar] = interpolated
            }
        }

        let maxAmplitude = buckets.max() ?? 0
        // Keep genuinely silent clips quiet instead of amplifying noise floor.
        guard maxAmplitude >= 0.0008 else {
            return [CGFloat](repeating: 0.12, count: barCount)
        }

        let sorted = buckets.sorted()
        let p95Index = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * 0.95)))
        let ceiling = max(sorted[p95Index], maxAmplitude * 0.65, 0.001)

        return buckets.map { value in
            let normalized = min(max(value / ceiling, 0), 1)
            // Slight expansion keeps dynamics readable on heavily mastered radio streams.
            let shaped = pow(normalized, 1.1)
            return CGFloat(max(0.12, min(shaped, 1.0)))
        }
    }
}

/// Renders a real measured audio envelope (or a calm fallback while loading /
/// when unreadable). Vermilion is reserved strictly for active playback.
struct MomentWaveformView: View {
    let url: URL
    let duration: TimeInterval
    let isPlaying: Bool
    let isHighlighted: Bool
    let playStartedAt: Date?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var envelope: MomentEnvelope?

    private static let barCount = 34
    private static let maxBarHeight: CGFloat = 18

    var body: some View {
        Group {
            if isPlaying, !reduceMotion, duration > 0, let playStartedAt {
                TimelineView(.periodic(from: playStartedAt, by: 0.12)) { context in
                    let elapsed = max(0, context.date.timeIntervalSince(playStartedAt))
                    let progress = min(max(elapsed / duration, 0), 1)
                    barsRow(progress: progress)
                }
            } else {
                barsRow(progress: isPlaying ? 1 : nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.maxBarHeight)
        .task(id: url) {
            envelope = await MomentEnvelopeStore.shared.envelope(
                for: url,
                barCount: Self.barCount
            )
        }
        .accessibilityHidden(true)
    }

    private func barsRow(progress: Double?) -> some View {
        let bars = envelope?.bars ?? MomentEnvelope.fallback(barCount: Self.barCount).bars
        let isMeasured = envelope?.isMeasured ?? false

        return HStack(alignment: .center, spacing: 2) {
            ForEach(Array(bars.enumerated()), id: \.offset) { index, level in
                let barHeight = max(2.5, level * Self.maxBarHeight)
                Capsule(style: .continuous)
                    .fill(barColor(index: index, count: bars.count, isMeasured: isMeasured, progress: progress))
                    .frame(maxWidth: .infinity)
                    .frame(height: barHeight)
            }
        }
    }

    private func barColor(index: Int, count: Int, isMeasured: Bool, progress: Double?) -> Color {
        if isPlaying {
            if let progress, progress < 1 {
                let threshold = Double(index) / Double(max(count, 1))
                if threshold <= progress {
                    return isMeasured ? Theme.signal : Theme.signal.opacity(0.65)
                }
                return Theme.signal.opacity(colorScheme == .dark ? 0.34 : 0.28)
            }
            return isMeasured ? Theme.signal : Theme.signal.opacity(0.65)
        }

        if !isMeasured {
            return Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.12)
        }
        if isHighlighted {
            return Color.primary.opacity(colorScheme == .dark ? 0.50 : 0.44)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.30 : 0.24)
    }
}
