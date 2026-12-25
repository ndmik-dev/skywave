import AVFoundation
import Foundation
import SkywaveKit

@MainActor
func toggleChecks() {
    Expect.suite("play/pause") {
        func press(tuned: Bool = true, paused: Bool = false, gaveUp: Bool = false) -> PlaybackToggle {
            PlaybackToggle(isTuned: tuned, isPaused: paused, gaveUp: gaveUp)
        }
        Expect.equal(press(tuned: false), .play, "nothing tuned yet")
        Expect.equal(press(), .pause, "playing or connecting")
        Expect.equal(press(paused: true), .play, "paused")
        Expect.equal(press(gaveUp: true), .play, "one press retries after giving up")
        Expect.equal(press(paused: true, gaveUp: true), .play, "paused after giving up")
    }
}

@MainActor
func adapterChecks() {
    Expect.suite("radio.co") {
        // Every show is compared with the last to announce a new programme, so
        // a song reported as one would post a notification each time.
        let playing = RadioCoAdapter.nowPlaying(status: "online", title: "Qlank - Owls")
        Expect.equal(playing.show, nil, "a song is not a show")
        Expect.equal(playing.track, "Qlank - Owls", "a song is a track")
        Expect.that(RadioCoAdapter.nowPlaying(status: "offline", title: "Qlank").isOffAir, "offline is off air")
    }
}

/// Posts the notifications AVPlayer would, since a CI runner may have no audio
/// device to play to the end on.
@MainActor
func playerChecks() async {
    let player = StreamPlayer()
    let ended = Tally()
    let listener = Task {
        for await signal in player.events {
            guard case .ended = signal.event else { continue }
            if player.isCurrent(signal) { ended.current += 1 }
        }
    }
    let url = URL(fileURLWithPath: "/dev/null")
    func post(_ item: AVPlayerItem?) {
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: item)
    }

    player.play(url: url)
    let first = player.item
    // Repeated because the observer attaches a moment after `play` returns.
    let reported = await until { post(first); return ended.current > 0 }

    // Queued by the first item, handled once the second is playing.
    post(first)
    await Task.yield()
    player.play(url: url)
    // Not before `play`: a slow runner may handle the event while the first item is still the current one.
    ended.current = 0
    for _ in 0..<20 {
        post(first)
        try? await Task.sleep(for: .milliseconds(5))
    }
    let ignored = ended.current == 0
    let second = player.item
    let stillReports = await until { post(second); return ended.current > 0 }

    player.finish()
    await listener.value
    Expect.suite("player") {
        Expect.that(reported, "a clean end of stream is reported")
        Expect.that(ignored, "events from a replaced item are not current")
        Expect.that(stillReports, "the replacement still reports its own end")
    }
}

@MainActor
private final class Tally {
    var current = 0
}
