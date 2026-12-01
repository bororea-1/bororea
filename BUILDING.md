# Building Bororea Halo

## Requirements

- macOS 26 or later.
- Xcode 26 or later, or just the Command Line Tools (`xcode-select --install`). Tested with Xcode 27.2 / Swift 6.4.2.
- No third-party dependencies.

## Build

```bash
./build.sh                # this Mac's architecture, with developer test flags → build/Bororea Halo.app
./build.sh --universal    # Apple Silicon + Intel
./build.sh --public       # without developer test flags (what users get)
```

`build.sh` runs `swift build -c release`, assembles the `.app`, fills in `Resources/Info.plist` from `scripts/config.sh`, and signs it.

**Signing.** Without anything set up, the app is **ad-hoc signed** (`codesign --sign -`). macOS then treats every rebuild as a new app and asks for permissions again. To avoid that, create a self-signed code-signing certificate in Keychain Access (Certificate Assistant → Create a Certificate → Certificate Type: Code Signing) and put its name in a file called `.signing-identity` (git-ignored), or set `SIGN_IDENTITY`. For notarized releases, see `scripts/sign-and-notarize.sh`.

## Make the installer

```bash
./make-installer.sh       # → dist/Bororea-Halo-<version>.dmg
```

The DMG holds the universal public build, an Applications shortcut, the install guide, `Privacy.md` and `Licence.txt`.

## Developer helpers

```bash
./install-login.sh        # start the build in ./build at login (relaunch if it crashes)
./uninstall-login.sh      # stop that and quit
open "build/Bororea Halo.app" --args --preview    # dev builds: show the lock screen view without locking
open "build/Bororea Halo.app" --args --demo       # any build: placeholder track for footage
```

Developer test runs (any launch flag in a dev build) don't migrate or change your real settings or login item.

## Verify the privacy claims

**1. Read the only network code.** There are exactly three network calls, all through `Net.session` (an ephemeral session with no cache, cookies or credentials, in `Sources/BororeaHalo/Housekeeping.swift`):

| Call | File | Search for |
|---|---|---|
| LRCLIB lyrics lookup (only when Settings → Lyrics → Show is on) | `Sources/BororeaHalo/Lyrics.swift` | `PRIVACY: network call 1` |
| Spotify cover-art download | `Sources/BororeaHalo/Player.swift` | `PRIVACY: network call 2` |
| Sharing lyric timing with LRCLIB (only when you press Share in Sync Lyrics) | `Sources/BororeaHalo/LyricSync.swift` | `PRIVACY: network call 3` |

Check there are no others:

```bash
grep -rn "Net.session\|URLSession\|NWConnection\|CFSocket\|http" Sources/
```

**2. Watch the traffic.** While music plays:

```bash
nettop -p "$(pgrep -x 'Bororea Halo')" -L 0 -J bytes_in,bytes_out
```

Or use Little Snitch or LuLu (free). With lyrics off you should only see Spotify's image server (usually `i.scdn.co`) when a Spotify song changes. With lyrics on, `lrclib.net` too. Nothing else.

**3. Check the audio tap only hears the music app.** The tap is built in `Sources/BororeaHalo/BeatMeter.swift` (`PRIVACY:` comment) from `processObjects(bundlePrefix:)`, which only returns audio processes whose bundle ID is `com.spotify.client` or `com.apple.Music` (or their helpers). To see it: play something in another app (for example a YouTube video in Safari) with Spotify paused; the halo and bars stay still. The tap is marked private and unmuted, and the samples are only kept in a 1,024-sample ring buffer for the FFT.

**4. Check nothing is saved.**

```bash
defaults read com.bororea.halo            # settings only
ls ~/Library/Caches/com.bororea.halo ~/Library/HTTPStorages/com.bororea.halo 2>&1   # should not exist
log show --last 10m --predicate 'process == "Bororea Halo"'   # no song names or lyrics in public builds
```
