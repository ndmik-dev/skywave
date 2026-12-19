# Release checklist

## 1. Testing

Automated and headless checks (all must pass on the release commit):

- [ ] `swift run Checks` — catalog, adapters, text cleanup, resilience, moments.
- [ ] `swift run Checks --live` — all API adapters against live station endpoints.
- [ ] `./Scripts/bundle.sh` and `codesign --verify --strict build/Skywave.app`.
- [ ] `build/Skywave.app/Contents/MacOS/Skywave --check` — bundled catalog resolves.
- [ ] `./Scripts/check-streams.sh` — muted playback starts for every station over HTTPS/ATS.
- [ ] `build/Skywave.app/Contents/MacOS/Skywave --moment dublab 25` — headless clip capture works.
- [ ] If playback or resilience changed: `swift run Probe --station nts --minutes 40 --mute`.

Manual checks on a fresh `/Applications/Skywave.app` install:

- [ ] Start playback from the keyboard (`⌥⌘P`, search, arrows, Return, `Esc`, `⌘1`/`⌘2`) without a pointer.
- [ ] Switch stations quickly without mixing audio streams.
- [ ] Save a moment (`⌥⌘M`), confirm measured length is shown, reopen and play it in place; verify HLS (The Lot Radio) and empty-buffer messages.
- [ ] Recover cleanly after sleep, network drop, and an unreachable stream; keep a deliberate pause through sleep and network recovery.
- [ ] Check light and dark appearance, VoiceOver, long titles, empty moments list, and stations with no live feed.
- [ ] Confirm quitting stops all network activity (playback and capture connections).
- [ ] Confirm Start at login (`SMAppService`) and notifications work from `/Applications/Skywave.app`.

## 2. Rights

- [ ] Audit every bundled and published asset (`Sources/SkywaveKit/Resources/`, `Bundling/`, `docs/`). Do not ship third-party station logos or artwork without permission.
- [ ] Confirm `LICENSE` and `README.md` match what ships.
- [ ] Confirm `stations.json` links only to direct live streams (no bundled audio, no archives, no stream redistribution).

## 3. Signing

- [ ] **Homebrew source builds (current):** `Scripts/bundle.sh` applies a local ad-hoc signature (`codesign --force --sign -`), verified with `codesign --verify --strict`. Suitable for local builds from source; does not require a Developer ID, cannot be redistributed as prebuilt binaries, and cannot use ShazamKit.
- [ ] **Prebuilt binary distribution (if added later):** sign with a Developer ID Application certificate (`--options runtime`), notarize with `xcrun notarytool`, staple with `xcrun stapler`, and verify with `codesign --verify --deep --strict` and `spctl -a -t exec -vv`.
- [ ] Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Bundling/Info.plist` before tagging.

## 4. Homebrew tap

The formula lives in [`ndmik-dev/homebrew-tap`](https://github.com/ndmik-dev/homebrew-tap) and builds from the release tarball.

- [ ] Add the release to `CHANGELOG.md`, commit the version bump and push `main`, then push a semver tag (`vX.Y.Z`) and publish a GitHub Release.
- [ ] In the tap, point `Formula/skywave.rb` at `https://github.com/ndmik-dev/skywave/archive/refs/tags/vX.Y.Z.tar.gz` and its `sha256`.
- [ ] Validate in the tap repo before pushing:
  - `brew style Formula/skywave.rb`
  - `brew audit --strict --online ndmik-dev/tap/skywave`
  - Clean `brew install --build-from-source`, `brew test`, and `skywave-install` on macOS.
