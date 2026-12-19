import Foundation
import SkywaveKit

/// Drives Resilience with a millisecond policy, so the reconnect logic is
/// checked without sleeping a laptop or pulling a cable.
@MainActor
func resilienceChecks() async {
    let fast = Resilience.Policy(
        backoff: [.milliseconds(40), .milliseconds(120)],
        watchdogGrace: .milliseconds(100),
        watchdogPoll: .milliseconds(20),
        maxAttempts: 3
    )

    await check("reconnects after a stall") { resilience, reasons in
        resilience.noteStarted()
        resilience.noteStalled()
        return await until { !reasons.value.isEmpty } && reasons.value.first == .stalled
    }

    await check("does not reconnect when nothing was requested") { resilience, reasons in
        resilience.noteStalled()
        try? await Task.sleep(for: .milliseconds(120))
        return reasons.value.isEmpty
    }

    await check("a stop cancels a pending reconnect") { resilience, reasons in
        resilience.noteStarted()
        resilience.noteFailed()
        resilience.noteStopped()
        try? await Task.sleep(for: .milliseconds(120))
        return reasons.value.isEmpty
    }

    // Delays far enough apart that a slow CI runner cannot blur them, and a
    // watchdog that stays out of the way.
    let steep = Resilience.Policy(
        backoff: [.milliseconds(20), .milliseconds(1500)],
        watchdogGrace: .seconds(30),
        watchdogPoll: .seconds(1),
        maxAttempts: 3
    )

    await check("backs off further on a second failure", policy: steep) { resilience, reasons in
        resilience.noteStarted()
        resilience.noteFailed()
        guard await until({ reasons.value.count == 1 }) else { return false }
        resilience.noteFailed()
        try? await Task.sleep(for: .milliseconds(300))
        let backedOff = reasons.value.count == 1
        return await until(within: .seconds(4)) { reasons.value.count == 2 } && backedOff
    }

    await check("confirmed playback resets the backoff", policy: steep) { resilience, reasons in
        resilience.noteStarted()
        resilience.noteFailed()
        guard await until({ reasons.value.count == 1 }) else { return false }
        resilience.notePlaying()
        resilience.noteFailed()
        // Back to the short delay: an escalated one would outlast the wait.
        return await until(within: .milliseconds(700)) { reasons.value.count == 2 }
    }

    await check("gives up rather than retrying a dead station forever") { resilience, reasons in
        resilience.noteStarted()
        for _ in 0..<8 {
            resilience.noteFailed()
            try? await Task.sleep(for: .milliseconds(60))
        }
        // Two delays in the policy, three attempts allowed by the check below.
        return reasons.value.count <= 3
    }

    for stopped in [false, true] {
        let player = Resilience(policy: .init(backoff: [.milliseconds(5)], maxAttempts: 1))
        let events = Recorder()
        player.onReconnect = { reason, _ in events.value.append(reason) }
        player.noteStarted()
        player.networkChanged(satisfied: false)
        player.noteFailed()
        _ = await until { events.value.count == 1 }
        player.noteFailed()
        if stopped { player.noteStopped() }
        player.networkChanged(satisfied: true)
        if stopped {
            try? await Task.sleep(for: .milliseconds(100))
        } else {
            _ = await until { events.value.count == 2 }
        }
        Expect.suite("resilience") {
            Expect.that(events.value == (stopped ? [.failed] : [.failed, .networkReturned]),
                        "network recovery after exhaustion respects explicit stop = \(stopped)")
        }
    }

    await check("the watchdog fires when playback never starts") { resilience, reasons in
        resilience.noteStarted()
        return await until { reasons.value.contains(.watchdog) }
    }

    await check("no watchdog while playing") { resilience, reasons in
        resilience.noteStarted()
        resilience.notePlaying()
        try? await Task.sleep(for: .milliseconds(300))
        return reasons.value.isEmpty
    }

    @MainActor
    func check(
        _ name: String,
        policy: Resilience.Policy? = nil,
        _ body: (Resilience, Recorder) async -> Bool
    ) async {
        let resilience = Resilience(policy: policy ?? fast)
        let reasons = Recorder()
        resilience.onReconnect = { reason, _ in reasons.value.append(reason) }
        resilience.start()
        let passed = await body(resilience, reasons)
        resilience.stop()
        Expect.suite("resilience") { Expect.that(passed, name) }
    }
}

/// Polls instead of sleeping a fixed time, so a busy machine only makes a
/// check slower, never wrong.
@MainActor
func until(within limit: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + limit
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// Collects the reasons a run reconnected for.
@MainActor
final class Recorder {
    var value: [ReconnectReason] = []
}
