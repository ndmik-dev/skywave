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
        maxAttempts: 3,
        stablePlayback: .zero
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

    var flapping = steep
    flapping.stablePlayback = .seconds(30)
    await check("a moment of sound does not reset the backoff", policy: flapping) { resilience, reasons in
        resilience.noteStarted()
        resilience.noteFailed()
        guard await until({ reasons.value.count == 1 }) else { return false }
        resilience.notePlaying()
        resilience.noteFailed()
        try? await Task.sleep(for: .milliseconds(300))
        return reasons.value.count == 1
    }

    // Retries by hand only: the watchdog would add attempts of its own.
    let patient = Resilience.Policy(
        backoff: [.milliseconds(20)], watchdogGrace: .seconds(30), watchdogPoll: .seconds(1), maxAttempts: 3
    )

    await check("a stall that recovers by itself is not restarted", policy: patient) { resilience, reasons in
        resilience.noteStarted()
        resilience.notePlaying()
        resilience.notePaused()
        resilience.noteStalled()
        resilience.notePlaying()
        try? await Task.sleep(for: .milliseconds(200))
        guard reasons.value.isEmpty else { return false }
        // Still armed for the next one.
        resilience.noteStalled()
        return await until { reasons.value == [.stalled] }
    }

    await check("gives up only after every reconnect was made", policy: patient) { resilience, reasons in
        var gaveUp = 0
        resilience.onGaveUp = { gaveUp += 1 }
        resilience.noteStarted()
        for made in 1...3 {
            resilience.noteFailed()
            // One failure is often reported more than once.
            resilience.noteFailed()
            guard await until({ reasons.value.count == made }), gaveUp == 0 else { return false }
        }
        resilience.noteFailed()
        guard gaveUp == 1 else { return false }
        resilience.noteFailed()
        try? await Task.sleep(for: .milliseconds(100))
        return reasons.value.count == 3 && gaveUp == 1
    }

    var brief = patient
    brief.maxAttempts = 2
    await check("gives up on a station that only ever plays for a moment", policy: brief) { resilience, reasons in
        var gaveUp = 0
        var numbers: [Int] = []
        resilience.onGaveUp = { gaveUp += 1 }
        resilience.onReconnect = { reason, attempt in
            reasons.value.append(reason)
            numbers.append(attempt)
        }
        resilience.noteStarted()
        for made in 1...5 {
            resilience.notePlaying()
            resilience.noteFailed()
            guard await until(within: .milliseconds(500), { reasons.value.count == made || gaveUp > 0 }) else { break }
            if gaveUp > 0 { break }
        }
        return numbers == [1, 2] && gaveUp == 1
    }

    brief.stablePlayback = .milliseconds(30)
    await check("playback that holds clears earlier attempts", policy: brief) { resilience, reasons in
        var gaveUp = false
        resilience.onGaveUp = { gaveUp = true }
        resilience.noteStarted()
        for made in 1...4 {
            resilience.notePlaying()
            try? await Task.sleep(for: .milliseconds(60))
            resilience.noteFailed()
            guard await until({ reasons.value.count == made }) else { return false }
        }
        return !gaveUp
    }

    await check("reconnects made offline are not held against the station", policy: patient, watching: false) { resilience, reasons in
        var gaveUp = false
        var counted = 0
        resilience.onGaveUp = { gaveUp = true }
        resilience.onReconnect = { reason, attempt in
            reasons.value.append(reason)
            counted = attempt
        }
        resilience.noteStarted()
        resilience.networkChanged(satisfied: false)
        for made in 1...5 {
            resilience.noteFailed()
            guard await until({ reasons.value.count == made }) else { return false }
        }
        return !gaveUp && counted == 0
    }

    var slow = patient
    slow.backoff = [.milliseconds(300)]
    await check("the network returning skips the rest of the backoff", policy: slow, watching: false) { resilience, reasons in
        resilience.noteStarted()
        resilience.networkChanged(satisfied: false)
        resilience.noteFailed()
        resilience.networkChanged(satisfied: true)
        guard reasons.value == [.networkReturned] else { return false }
        // And the delayed one it replaced never follows.
        try? await Task.sleep(for: .milliseconds(600))
        return reasons.value == [.networkReturned]
    }

    for stopped in [false, true] {
        let player = Resilience(policy: .init(backoff: [.milliseconds(5)], maxAttempts: 1))
        let events = Recorder()
        player.onReconnect = { reason, _ in events.value.append(reason) }
        player.noteStarted()
        player.noteFailed()
        _ = await until { events.value.count == 1 }
        player.noteFailed()
        player.networkChanged(satisfied: false)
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
        // Off where a check plays the network itself: the real monitor would
        // report this machine's in the middle of it.
        watching: Bool = true,
        _ body: (Resilience, Recorder) async -> Bool
    ) async {
        let resilience = Resilience(policy: policy ?? fast)
        let reasons = Recorder()
        resilience.onReconnect = { reason, _ in reasons.value.append(reason) }
        if watching { resilience.start() }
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
