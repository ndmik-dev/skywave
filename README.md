<p align="center"><img src="docs/icon.png" width="76" alt=""></p>

<h1 align="center">Skywave</h1>

<p align="center">Independent radio in your Mac’s menu bar.<br>Pick a live show. Keep the minute you just heard.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/stations-light.png">
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/stations.png">
    <img src="docs/skywave.gif" width="356" alt="Skywave playing NTS, saving a minute of audio and opening Moments. Sample data.">
  </picture>
</p>

<p align="center"><a href="#install">Install</a> · <a href="#keys">Shortcuts</a> · <a href="#moments">Moments</a> · <a href="https://ndmik.dev/apps/skywave/">Website</a></p>

Browse twenty stations including NTS, dublab, Kiosk and WFMU. Eight publish show listings that Skywave checks while the panel is open. Search by city, station or show, then press Return to listen.

Caught something you liked? Press **⌥⌘M** without switching apps. Skywave saves roughly the last minute to your Music folder. The Lot Radio, Drone Zone and Groove Salad are playback only.

## Install

Requires **macOS 14+** and Swift 6 (Xcode 16+ or matching command line tools).

### Homebrew

```sh
brew install ndmik-dev/tap/skywave
skywave-install
```

The [tap](https://github.com/ndmik-dev/homebrew-tap) builds Skywave on your Mac.
Run `brew upgrade skywave` followed by `skywave-install` to update the app.

### Build from source

```sh
git clone https://github.com/ndmik-dev/skywave.git
cd skywave
Scripts/bundle.sh --install
```

The script builds, verifies and opens Skywave in `/Applications`. To update, run `git pull --ff-only` and repeat the last command.

## Keys

| Anywhere | |
|---|---|
| `⌥⌘P` | play or pause the current station (or the last one, or the first favourite) |
| `⌥⌘M` | keep a recent clip |
| media keys | play, pause, and the Now Playing card |

| In the panel | |
|---|---|
| type | search by station, city, or what's on air |
| `↑` `↓` `⏎` | pick a station and play it |
| `Esc` | clear the search, then close the panel |
| `⌘1` `⌘2` | Stations · Moments |
| right-click | add to or remove from favourites |

## Moments

Skywave keeps a second connection to the station you are playing and holds the last sixty seconds of it as the raw broadcast bytes. Saving writes them to `~/Music/Skywave/<date> — <station> — <show>.mp3` (or `.aac`), byte for byte what the station sent. Moments play in place from the panel, or in anything else that plays audio.

Capture works on 17 stations. The buffer fills as you listen, so a clip can be shorter just after switching.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/moments-light.png">
    <img src="docs/moments.png" width="356" alt="Two saved clips with waveforms and playback controls">
  </picture>
</p>

## Privacy

No account, backend, telemetry or update checks. Skywave talks only to the stations and their listing services. While the panel is open it checks the listings of all eight stations that publish them, once a minute. While you listen it streams the audio and, if the station you are tuned to is one of the eight, checks its listing once a minute even with the panel closed.
Capture opens a second stream, roughly doubling audio traffic. Favourites, listening days and saved clips stay on your Mac.

Broadcasters retain rights to their programming. Clips are for your own listening.

[Stations and adapters](docs/development.md#stations) · [Development](docs/development.md) · [Changelog](CHANGELOG.md) · [Report a bug](https://github.com/ndmik-dev/skywave/issues/new?template=bug.yml) · [MIT](LICENSE)
