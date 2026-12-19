# Skywave

Skywave is a small Mac radio for people who listen while working. Open the menu bar to pick a live show, close it to listen, and save something you just heard without leaving your editor.

## Product decisions

- Keep one panel. A station change takes one click. Starting from the keyboard must work without a pointer.
- Give the current show enough room to read. Eight stations supply listings before playback. For the rest, use the city and any metadata actually received. Missing listings say nothing about stream health.
- Keep the catalogue curated. Require a stable HTTPS source, a successful bundled playback check and a measured gain for each new station.
- Make capture visible beside playback. Explain unsupported streams and an empty buffer. A saved clip reports its measured length. Never promise exactly 60 seconds.
- Keep listening local. No account, cloud collection or archive. Streaming connects directly to stations. Capture uses a second connection and stores only clips the listener saves.
- Keep a deliberate pause through sleep and network recovery.

## Release checks

A fresh installation must play from the keyboard, switch without mixing streams, save and reopen a clip, and recover from an outage. Check both appearances, VoiceOver, long titles, an empty collection and a missing feed. Verify that quitting stops network activity. Review the rights for every bundled asset before distribution.
