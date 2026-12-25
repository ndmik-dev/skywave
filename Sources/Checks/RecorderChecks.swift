import Foundation
import SkywaveKit

/// Drives the recorder through a stubbed connection, so what it keeps and how
/// often it dials are checked without a station.
@MainActor
func recorderChecks() async {
    let mp3 = sampleMP3(frames: 40), aac = sampleAAC(frames: 40)

    Expect.suite("audio validation") {
        Expect.equal(AudioCodec.detect(in: mp3), .mp3, "MPEG frames")
        Expect.equal(AudioCodec.detect(in: aac), .aac, "ADTS frames")
        Expect.equal(AudioCodec.detect(in: mp3.dropFirst(100)), .mp3, "a stream joined mid-frame")
        Expect.equal(AudioCodec.detect(in: Data("ID3".utf8) + Data(count: 500) + mp3), .mp3, "behind a tag")
        Expect.equal(AudioCodec.detect(in: id3Tag(size: 64 * 1024) + mp3), .mp3, "behind a 64 KiB tag")
        Expect.equal(AudioCodec.detect(in: id3Tag(size: 64 * 1024) + errorPage), nil, "a tag with no audio after it")
        Expect.equal(AudioCodec.detect(in: errorPage), nil, "an HTML page")
        Expect.equal(AudioCodec.detect(in: Data(repeating: 0xFF, count: 4096)), nil, "sync bytes alone")
        Expect.equal(AudioCodec.detect(in: Data([0xFF, 0xFB, 0x90, 0]) + Data(count: 4096)), nil,
                     "one header with nothing after it")
        Expect.equal(AudioCodec.detect(in: Data()), nil, "nothing")
    }

    Expect.suite("recorder retry policy") {
        let policy = CaptureRetry()
        Expect.equal((0..<7).map { policy.delay(afterFailures: $0, status: nil) },
                     [3, 6, 12, 24, 48, 60, 60].map(Duration.seconds), "doubles up to a cap")
        Expect.equal(policy.delay(afterFailures: 100_000, status: 503), .seconds(60), "a server error stays capped")
        for status in [401, 403, 404, 410] {
            Expect.equal(policy.delay(afterFailures: 0, status: status), .seconds(900), "\(status) waits far longer")
        }
    }

    // A generic MIME type must not cost a station its clips, nor pick the extension.
    for (body, ending) in [(mp3, "mp3"), (aac, "aac")] {
        await check("keeps \(ending) sent as application/octet-stream",
                    .init(status: 200, type: "application/octet-stream", body: body)) { recorder, _ in
            await until { recorder.hasAudio } && recorder.snapshot()?.fileExtension == ending
        }
    }

    let tagged = id3Tag(size: 300 * 1024) + mp3
    await check("keeps the audio behind a large tag, not the tag",
                .init(status: 200, type: "audio/mpeg", body: tagged)) { recorder, _ in
        await until { recorder.hasAudio } && recorder.snapshot()?.data == mp3
    }

    // Asked for, metadata blocks would be interleaved with the audio.
    await check("does not ask for ICY metadata", .init(status: 200, type: "audio/mpeg", body: mp3)) { _, url in
        guard await until({ StubStream.requests(to: url) >= 1 }) else { return false }
        return !StubStream.askedForMetadata(at: url)
    }

    await check("starts with nothing to keep", .init(status: 200, type: "audio/mpeg", body: Data())) { recorder, _ in
        !recorder.hasAudio && recorder.snapshot() == nil
    }

    // Labelled as audio on purpose: the label is what used to be believed.
    await check("never keeps an HTML page", .init(status: 200, type: "audio/mpeg", body: errorPage)) { recorder, url in
        await until { StubStream.requests(to: url) >= 2 } && !recorder.hasAudio && recorder.snapshot() == nil
    }

    await check("does not redial after a 404", .init(status: 404, type: "audio/mpeg", body: mp3)) { recorder, url in
        guard await until({ StubStream.requests(to: url) == 1 }) else { return false }
        try? await Task.sleep(for: .milliseconds(200))
        // Nor when the player redials the same station.
        recorder.start(url: url)
        try? await Task.sleep(for: .milliseconds(200))
        return StubStream.requests(to: url) == 1 && !recorder.hasAudio
    }

    await check("redials after a server error", .init(status: 503, type: "", body: Data())) { _, url in
        await until { StubStream.requests(to: url) >= 3 }
    }

    await check("a failed redial leaves the held audio alone",
                .init(status: 200, type: "audio/mpeg", body: mp3)) { recorder, url in
        guard await until({ recorder.hasAudio }) else { return false }
        StubStream.serve(.init(status: 200, type: "text/html", body: errorPage), at: url)
        let before = StubStream.requests(to: url)
        guard await until({ StubStream.requests(to: url) >= before + 2 }),
              let held = recorder.snapshot() else { return false }
        return held.fileExtension == "mp3" && held.data.range(of: Data("<html>".utf8)) == nil
    }

    let changes = Counter()
    await check("announces audio arriving and going",
                .init(status: 200, type: "audio/mpeg", body: mp3), onChange: { changes.bump() }) { recorder, _ in
        guard await until({ changes.count == 1 }) else { return false }
        recorder.stop()
        return changes.count == 2 && !recorder.hasAudio
    }

    @MainActor
    func check(
        _ name: String,
        _ response: StubStream.Response,
        onChange: (@Sendable () -> Void)? = nil,
        _ body: (StreamRecorder, URL) async -> Bool
    ) async {
        let url = URL(string: "https://\(UUID().uuidString).invalid/stream")!
        StubStream.serve(response, at: url)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubStream.self]
        let recorder = StreamRecorder(
            retry: CaptureRetry(first: .milliseconds(20), longest: .milliseconds(40)),
            configuration: configuration
        )
        recorder.onAvailabilityChange = onChange
        recorder.start(url: url)
        let passed = await body(recorder, url)
        recorder.stop()
        Expect.suite("recorder") { Expect.that(passed, name) }
    }
}

private let errorPage = Data("<!DOCTYPE html><html><body>Station moved</body></html>".utf8)

/// 128 kbps, 44.1 kHz, layer III: 417 bytes a frame.
func sampleMP3(frames: Int) -> Data {
    let frame = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413)
    return (0..<frames).reduce(into: Data()) { data, _ in data.append(frame) }
}

/// An ID3v2.4 tag whose body is cover art, as far as a parser can tell.
private func id3Tag(size: Int) -> Data {
    let synchsafe = [21, 14, 7, 0].map { UInt8((size >> $0) & 0x7F) }
    return Data("ID3".utf8) + Data([4, 0, 0]) + Data(synchsafe) + Data(repeating: 0x55, count: size)
}

private func sampleAAC(frames: Int) -> Data {
    let length = 200
    let header: [UInt8] = [0xFF, 0xF1, 0x50, 0x80 | UInt8(length >> 11),
                           UInt8((length >> 3) & 0xFF), UInt8((length & 7) << 5) | 0x1F, 0xFC]
    let frame = Data(header) + Data(count: length - header.count)
    return (0..<frames).reduce(into: Data()) { data, _ in data.append(frame) }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func bump() { lock.withLock { value += 1 } }
}

/// Answers from memory, then closes the connection.
private final class StubStream: URLProtocol, @unchecked Sendable {
    struct Response {
        let status: Int
        let type: String
        let body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var responses: [URL: Response] = [:]
    nonisolated(unsafe) private static var counts: [URL: Int] = [:]
    nonisolated(unsafe) private static var metadataRequests: Set<URL> = []

    static func serve(_ response: Response, at url: URL) {
        lock.withLock { responses[url] = response }
    }

    static func requests(to url: URL) -> Int {
        lock.withLock { counts[url] ?? 0 }
    }

    static func askedForMetadata(at url: URL) -> Bool {
        lock.withLock { metadataRequests.contains(url) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let found = Self.lock.withLock {
            Self.counts[url, default: 0] += 1
            if request.value(forHTTPHeaderField: "Icy-MetaData") != nil { Self.metadataRequests.insert(url) }
            return Self.responses[url]
        }
        guard let found, let response = HTTPURLResponse(
            url: url, statusCode: found.status, httpVersion: nil, headerFields: ["Content-Type": found.type]
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: found.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
