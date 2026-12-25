/// How long the recorder waits before dialling a station again.
package struct CaptureRetry: Sendable {
    package var first: Duration
    package var longest: Duration
    /// After a 4xx. The server has answered and said no; asking every few seconds
    /// will not change its mind.
    package var refused: Duration
    /// How long a connection has to deliver audio before the delays start over.
    package var stableCapture: Duration

    package init(
        first: Duration = .seconds(3),
        longest: Duration = .seconds(60),
        refused: Duration = .seconds(15 * 60),
        stableCapture: Duration = .seconds(30)
    ) {
        self.first = first
        self.longest = longest
        self.refused = refused
        self.stableCapture = stableCapture
    }

    package static func isRefusal(_ status: Int?) -> Bool {
        status.map((400..<500).contains) ?? false
    }

    /// - Parameter failures: connections lost in a row before this one.
    package func delay(afterFailures failures: Int, status: Int?) -> Duration {
        Self.isRefusal(status) ? refused : min(longest, first * (1 << min(failures, 16)))
    }
}
