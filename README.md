<p align="center">
  <img src="docs/icon-512.png" alt="Dilat app icon" width="160">
</p>

# Dilat

**Dilat** (Tagalog for "eyes wide open") is a tiny macOS menu bar app that keeps your Mac awake.
It is a friendly front end for the built-in `caffeinate` command: click the eye, pick how you want to stay awake, done.
No Dock icon, no window, no background service.

Gising pa? Dilat ka pa. 👀

## What's in the menu

| Item | What it does |
|---|---|
| Status line | Shows what Dilat is doing, in Taglish: `Dilat: tulog na · Mac sleeps normally` or `Dilat: gising pa · until 3:45 PM` |
| Puyat line | A random, light-hearted line each time you open the menu (different ones after midnight and in the morning) |
| Puyat today | How long Dilat has kept your Mac awake since midnight |
| Keep screen on (until I stop) | Display and Mac stay on |
| Keep Mac awake, screen may sleep (until I stop) | The Mac stays awake, the display can turn off |
| Keep screen on for… | 15 min, 30 min, 1 h, 2 h, 4 h, 8 h or Custom… |
| Kape mode (30 min) | A 30-minute coffee break with a coffee cup in the eye |
| Keep awake until a download or app finishes… | Pick a running app; Dilat lets the Mac sleep again when that app quits |
| Keep awake while on power only | Stops keeping awake when you unplug the charger |
| Stop (let Mac sleep) | Ends the current session |
| Show what's keeping the Mac awake… | Lists the current power assertions (`pmset -g assertions`) |
| Midnight reminder | One notification after midnight if Dilat is still keeping you up: "Hatinggabi na! Matulog ka na. 😴" |
| Open at login | Start Dilat when you log in |
| About Dilat | Version and credits |
| Quit Dilat | Quits and stops every `caffeinate` that Dilat started |
| Quit and stop all keep-awake | Also offers to stop other `caffeinate` processes of your user (asks first) |

### The eye

The menu bar icon is a little pair of eyes that changes with the mode: sleepy when off, wide open when the screen is kept on, cross-eyed when only the Mac is kept awake, a side glance while waiting for an app, a coffee cup in Kape mode, a lightning bolt on power-only, bloodshot after more than 8 hours in a day, and a twitch and a teardrop in the last minutes of a timer.
It blinks now and then, yawns and shows Zzz when a session ends, and its pupils follow the pointer when it is close.
With **Reduce motion** turned on in macOS, all animation stops.

## Requirements

- macOS 13 (Ventura) or later
- Apple silicon or Intel (the app is a universal binary: arm64 + x86_64)

## Install

### A. Download the release

1. Download `Dilat-1.3.zip` from the Releases page.
2. Unzip it and move `Dilat.app` to your **Applications** folder.
3. First launch: Dilat is ad-hoc signed (not notarized), so macOS will warn you. **Right-click `Dilat.app` > Open**, then click **Open**.
   Or, in Terminal:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Dilat.app
   ```

### B. Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). No Xcode project is needed.

```sh
zsh build.sh     # builds out/Dilat.app (universal, ad-hoc signed)
zsh test.sh      # optional: runs the logic and icon tests
```

Then move `out/Dilat.app` to your Applications folder.

The app can also check itself from the command line without showing any UI:

```sh
out/Dilat.app/Contents/MacOS/Dilat --self-test
```

## Start at login

Either tick **Open at login** in the Dilat menu, or add it yourself in
**System Settings > General > Login Items** (click **+** and pick `Dilat.app`).

## How it works

Every option runs `/usr/bin/caffeinate` with the matching flags (`-d`, `-i`, `-s`, `-t`), always with `-w <Dilat's own pid>`, so a `caffeinate` started by Dilat ends on its own even if Dilat crashes.
**Quit stops every `caffeinate` Dilat started.** Dilat never changes `pmset` or system settings; it only reads `pmset -g assertions` for the "Show what's keeping the Mac awake…" window.

## License

MIT. See [LICENSE](LICENSE).

---

Dilat is made by **JZP Labs** · [jzplabs.com](https://jzplabs.com)
