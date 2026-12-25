# Development

## Stations

The catalog is [`stations.json`](../Sources/SkywaveKit/Resources/stations.json), and it is data rather than code: adding a station is adding an entry.

```json
{
  "id": "dublab",
  "name": "dublab",
  "city": "Los Angeles",
  "stream": "https://dublab.out.airtime.pro/dublab_a",
  "adapter": "airtime",
  "adapterId": "dublab",
  "gain": 0.977,
  "measuredLufs": -15.8,
  "favorite": true
}
```

| Field | |
|---|---|
| `playbackOnly` | set to true when a station does not accept the capture connection |
| `stream` | the audio URL — Icecast/Shoutcast over MP3 or AAC, or an HLS playlist |
| `adapter` | how to find out what's on: `airtime`, `radiocult`, `radioco`, `nts`, `icy`, or `hls` |
| `adapterId` | the station's key in that adapter's API; omit for `icy` and `hls` |
| `gain` | applied straight to the player's volume, so it can only turn a station down; stations quieter than the −16 LUFS target stay at `1.0` |

The adapters and what each one can tell you:

| Adapter | Asks | Gives |
|---|---|---|
| `airtime` | `<id>.airtime.pro/api/live-info-v2` | show and track |
| `radiocult` | `api.radiocult.fm/api/station/<id>/schedule/live` | show, or off air |
| `radioco` | `public.radio.co/stations/<id>/status` | track, or off air |
| `nts` | `nts.live/api/v2/live` | show |
| `icy` | nothing — reads the `StreamTitle` the stream itself carries | track, on most stations |
| `hls` | nothing | — |

Favourites are edited in the panel and stored in user defaults, so a catalog update never overwrites them.

## From the command line

The installed app doubles as a diagnostic tool. These run the real bundle, with its real entitlements, which is the only way to catch a stream that App Transport Security would block:

```bash
/Applications/Skywave.app/Contents/MacOS/Skywave --check              # the catalog loads
/Applications/Skywave.app/Contents/MacOS/Skywave --play dublab 20     # a station plays, muted
/Applications/Skywave.app/Contents/MacOS/Skywave --moment dublab 25   # a moment is captured and saved
/Applications/Skywave.app/Contents/MacOS/Skywave --played             # days each station has been heard
```

Run the offline suite before the optional network checks.

```bash
swift run Checks          # catalog, adapters, text handling, resilience, recorder, moments
swift run Checks --live   # also polls every station that has an API
./Scripts/check-streams.sh # verify muted playback starts for each station (Python 3)
```

`swift run Probe --station nts --minutes 40 --mute` is the endurance test the whole design rests on: forty minutes of an endless Icecast stream through `AVPlayer` without a single stall.

## Limitations

- **Track titles** are absent on Drone Zone, Groove Salad and Operator Radio — the streams don't carry them — and are placeholders on Kool, Rinse and SWU, which the panel filters out.
- **The second connection doubles bandwidth** while a station plays. About 2 MB a minute at 256 kbps.
- **The app is ad-hoc signed.** Build locally from source.

## Layout

```
Sources/
  SkywaveKit/         everything that isn't UI
    Core/             player, recorder, resilience, catalog, moments, play log
    Adapters/         one file per station API, plus ICY and text cleanup
  Skywave/            the menubar app
    App/              state, headless modes
    UI/               panel, station list, moments list, theme
    System/           hotkeys, media keys, notifications, login item
  Checks/             self-checks (swift run Checks)
  Probe/              the AVPlayer endurance test
Scripts/bundle.sh     builds the .app; --install puts it in /Applications
```

Decisions and verified facts about every API live in [`CLAUDE.md`](../CLAUDE.md).

Regenerate sample screenshots with `swift run Skywave --screenshots` from the repo root.
