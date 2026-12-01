# Changelog

## 1.3 (build 4) — 2026-11-30

- New app icon: "Wide awake", a wide-open eye (`src/AppIcon.icns`, also in `docs/`).
- About Dilat shows the colour app icon (falls back to the drawn eye if the icon is missing).
- Menu bar eyes that change with the mode (sleepy, wide open, cross-eyed, side glance, coffee cup, lightning, bloodshot, twitch, teardrop), with blink, wobble, yawn and Zzz animations and pupils that follow the pointer. Reduce motion turns all animation off.
- Random puyat lines: a new light-hearted Taglish line each time the menu opens, with special lines after midnight and in the morning.
- Taglish status lines ("tulog na" / "gising pa").
- Kape mode: a 30-minute keep-awake with its own coffee-cup eye.
- Puyat streak: "Puyat today" shows how long Dilat kept the Mac awake since midnight.
- Midnight reminder: one notification after midnight if a session is still running (can be turned off).
- JZP Labs branding: bundle id `com.jzplabs.dilat`, About panel credits and link, footer "Dilat 1.3 · JZP Labs", MIT license.

## 1.2 — earlier

- Renamed to Dilat, with an eye icon in the menu bar.
- Quit cleanup: quitting stops every `caffeinate` Dilat started; "Quit and stop all keep-awake" offers to stop the others too.
