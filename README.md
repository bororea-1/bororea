# Bororea Halo: your Mac's lock screen, as a music visualiser

Lock your Mac. Watch your music.

Bororea Halo is a free Mac app that turns your lock screen into a full-screen visualiser with pulsing album-art halos, flowing colours and (optional) synced lyrics. It works with Spotify and Apple Music, and can run as a live wallpaper.

<!-- TODO: 15-second demo GIF or video here (record with --demo, see "Demo mode" below) -->

**[Download the latest version](https://github.com/bororea-1/bororea/releases/latest)** · macOS 26 or later · Free and open source (MIT)

## What it does

- **Lock screen.** While music plays, a small glass media widget sits on the real macOS lock screen, with play, pause, skip, shuffle and repeat. Lock with music playing and it opens full screen: big album art, a glass player, a clock and the album's colours.
- **Halo visualiser.** Thin neon rings burst out from behind the album art, shaped live by the music and coloured from the cover. Auto mode tunes it to each song. Spectrum bars and a beat-pulse background are there too.
- **Live wallpaper.** While music plays, the same view can sit on your desktop behind your windows and icons.
- **Synced lyrics (optional, off by default).** Turn them on and each line fills in as it's sung. Click a line to jump to it. Songs in another language can show a translation under each line, done on your Mac. If a song's lyrics aren't timed, you can time them yourself in one listen and share them with LRCLIB so everyone gets them.
- **Make it yours.** Four themes (Glass, Album glow, Neon rings, Night club), glass or solid panels, and matching colours for the widget and buttons.
- **Private.** No accounts, analytics, ads or tracking. Audio is never recorded. See [PRIVACY.md](PRIVACY.md).

## Requirements

- macOS 26 (Tahoe) or later. It uses Liquid Glass, which needs macOS 26.
- The Spotify desktop app or Apple Music.
- Shows on your main display.

## Install

1. Download the DMG from the [latest release](https://github.com/bororea-1/bororea/releases/latest).
2. Drag **Bororea Halo** into **Applications**, then open it.
3. The first time, macOS says it "can't be verified" (the app isn't notarized yet). Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Bororea Halo.
4. Allow the two permissions it asks for (below).

The full illustrated guide is in [Installer/How to install Bororea Halo.txt](Installer/How%20to%20install%20Bororea%20Halo.txt).

### Permissions, and why

- **Control Spotify / Music:** to show what's playing and run the play controls.
- **System audio recording:** to make the visuals move with the music. It only listens to Spotify or Music, and nothing is recorded or saved.

Settings → Permissions shows whether each one is on, with a button to fix it.

## Using it

- **Menu bar icon** (five bars): click for settings. Right-click for About, Open at Login, Restore My Icon Tint, Disable Lock Screen Overlay, Copy Diagnostic Info, Report a Problem, Uninstall and Quit.
- **Spotify or Apple Music:** whichever is playing drives the app.
- **Battery saver:** Off, Auto (on battery) or On. Low Power Mode pauses animation.
- **Uninstall:** right-click the menu bar icon → Uninstall Bororea Halo….

## Honest limits

- **macOS 26 or later only.**
- **Main display only.**
- **Uses private macOS features** to draw on the lock screen and tint icons. That's why it can't be on the Mac App Store, and a macOS update may break it. If that happens, the lock screen overlay switches itself off and the wallpaper keeps working. On a macOS version it hasn't been tested on, the overlay stays off until an update says it's safe.
- **Not notarized** until further notice, so there's a one-time "Open Anyway" step.

## Build from source

See [BUILDING.md](BUILDING.md). In short, with Xcode or the Command Line Tools installed:

```bash
./build.sh               # → build/Bororea Halo.app
./make-installer.sh      # → dist/Bororea-Halo-<version>.dmg (universal, public build)
```

### Launch options

- `--demo`: a built-in placeholder track, gradient artwork, original demo lyrics and simulated audio. It talks to no music app and no server. Use it to record clean footage: quit the app, run `open -a "Bororea Halo" --args --demo`, then lock your Mac.
- `--safe-mode`: never touches the lock screen.

Developer builds (`./build.sh` without `--public`) also have test flags such as `--preview`; see `Sources/BororeaHalo/Dev.swift`.

## Licence

Bororea Halo is open source under the [MIT licence](LICENSE). In short: you can use, copy, change, share and sell it, as long as you keep the copyright and licence notice. It comes with no warranty.

The licence covers the code, not the name or the icon. If you share a changed version, please give it a different name and icon, and say it's "Based on Bororea Halo." so people can tell it apart from the original.

## Credits

Made by Bororea. Lyrics are provided by [LRCLIB](https://lrclib.net), a community database. Lyrics belong to their respective owners.

Bug reports and ideas: [open an issue](../../issues). See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).

---

Bororea Halo is an independent project. It is not affiliated with, endorsed by, or sponsored by Spotify or Apple. Spotify and Apple Music are trademarks of their respective owners.
