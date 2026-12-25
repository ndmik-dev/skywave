import Foundation
import SkywaveKit

/// Round-trips a moment through the folder the panel reads.
///
/// The moments list once showed nothing but what the running session had kept,
/// because the listing was never called — a bug entirely invisible from the code
/// and obvious from the disk.
@MainActor
func momentChecks() async {
    guard let station = try? Catalog.bundled().station(id: "dublab") else {
        Expect.suite("moments") { Expect.that(false, "catalog missing dublab") }
        return
    }

    let recorder = StreamRecorder()
    let stale = URLSession.shared.dataTask(with: station.stream)
    recorder.urlSession(.shared, dataTask: stale, didReceive: Data(repeating: 0x55, count: 256))
    Expect.suite("moments") {
        Expect.that(recorder.snapshot() == nil, "discard data arriving after stop")
    }

    await clipNameChecks(station: station)

    // Not real audio: this exercises naming, listing and deletion, not decoding.
    let payload = Data(repeating: 0x55, count: 4096)
    let title = "Check — Round / Trip"

    do {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let moment = try await Moments.save(
            data: payload,
            fileExtension: "mp3",
            station: station,
            title: title,
            directory: folder
        )
        let listed = await Moments.saved(directory: folder)

        Expect.suite("moments") {
            Expect.that(listed.count == 1, "saved moment appears in the listing")
            guard let found = listed.first(where: { $0.id == moment.id }) else {
                Expect.that(false, "saved moment not found by id")
                return
            }
            Expect.equal(found.stationName, station.name, "station recovered from the filename")
            // The slash has to survive as something a path can hold.
            Expect.that(found.title?.hasPrefix("Check") == true,
                        "title recovered, got \(found.title ?? "nil")")
            Expect.that(!moment.url.lastPathComponent.contains("/"), "filename is path-safe")
        }

        try Moments.delete(moment)
        let after = await Moments.saved(directory: folder)
        Expect.suite("moments") {
            Expect.that(!after.contains { $0.id == moment.id }, "deleted moment leaves the listing")
        }
    } catch {
        Expect.suite("moments") { Expect.that(false, "round trip threw \(error)") }
    }
}

@MainActor
private func clipNameChecks(station: Station) async {
    Expect.suite("clip names") {
        let long = Moments.filename(stem: String(repeating: "a", count: 300), number: 1, fileExtension: "mp3")
        Expect.equal(long, String(repeating: "a", count: 251) + ".mp3", "cut to 255 bytes")
        // Many bytes each, so the limit falls inside one.
        let astronaut = "👩🏽‍🚀"
        let emoji = Moments.filename(stem: "x" + String(repeating: astronaut, count: 60), number: 12, fileExtension: "aac")
        Expect.that(emoji.utf8.count <= 255 && emoji.hasSuffix(" (12).aac"), "number and extension survive the cut")
        Expect.that(emoji.dropFirst().dropLast(9).allSatisfy { String($0) == astronaut }, "no character is split")
        Expect.equal(Moments.filename(stem: "short", number: 1, fileExtension: "mp3"), "short.mp3", "short names untouched")
    }

    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()
    do {
        for title in [String(repeating: "й", count: 300), nil] {
            var kept: [Moment] = []
            for byte in UInt8(1)...3 {
                kept.append(try await Moments.save(
                    data: Data(repeating: byte, count: 64), fileExtension: "mp3", station: station,
                    title: title, capturedAt: now, directory: folder
                ))
            }
            let label = title == nil ? "untitled" : "300-character title"
            let contents = try kept.map { try Data(contentsOf: $0.url).first }
            Expect.suite("clip names") {
                Expect.equal(Set(kept.map(\.id)).count, 3, "\(label): same second, separate files")
                Expect.equal(contents, [1, 2, 3], "\(label): none overwritten")
            }
        }
        let listed = await Moments.saved(directory: folder)
        Expect.suite("clip names") {
            Expect.equal(listed.count, 6, "all listed")
            Expect.equal(Set(listed.map(\.stationName)), [station.name], "the number stays out of the station name")
        }
    } catch {
        Expect.suite("clip names") { Expect.that(false, "saving threw \(error)") }
    }
}
