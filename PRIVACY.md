# Bororea Halo privacy

**Short version:** no accounts, no analytics, no ads, no tracking, and audio is never recorded. The app makes at most three kinds of internet request, all listed below with the code that makes them, so you can check.

## What leaves your Mac

| When | Sent to | What is sent | Code |
|---|---|---|---|
| Only if **Settings → Lyrics → Show** is on (it's off by default) | [LRCLIB](https://lrclib.net), a free community lyrics database | The song's title, artist, album and length, and the app name and version (`Bororea Halo v1.4.2 (…/issues)`) | `Sources/BororeaHalo/Lyrics.swift`, `lrclib(_:)` (search for `PRIVACY: network call 1`) |
| Only when you press **Share with LRCLIB** in Sync Lyrics | LRCLIB | The song's title, artist, album and length, its lyrics and the timing you made, and the app name and version. Anonymous: no account | `Sources/BororeaHalo/LyricSync.swift`, `LRCLIBPublisher` (`PRIVACY: network call 3`) |
| When a Spotify song starts | Spotify's image server, at the cover-art address the Spotify app itself provides | Nothing about you: it's a plain download of the album cover | `Sources/BororeaHalo/Player.swift`, `loadArtwork(for:)` (`PRIVACY: network call 2`) |

Like every internet request, these also carry your IP address. The app sends no account details, identifiers or listening history. LRCLIB and Spotify have their own privacy policies; the app doesn't control what they log. Apple Music cover art comes from the Music app on your Mac, not the internet.

All requests use an ephemeral session with no disk cache, no cookies and no stored credentials (`Sources/BororeaHalo/Housekeeping.swift`, `enum Net`).

"Report a Problem…" in the menu only opens a pre-filled GitHub page in your browser. Nothing is sent unless you submit it there yourself.

## What stays on your Mac

- **Audio:** for the beat-reactive visuals, the app listens to the music app's sound (Spotify or Music only; never the microphone or other apps). It's analysed in memory as it plays and then overwritten. **It is never recorded or saved.** See `Sources/BororeaHalo/BeatMeter.swift` (`PRIVACY:` comment): the Core Audio tap is built only from the music app's own audio processes.
- **Lyrics:** held in memory for the current song only, and dropped when the song changes. Never written to disk, never logged.
- **Lyric timing you make** (Sync Lyrics): saved in the app's preferences as numbers only. The song is stored as a fingerprint (a one-way hash of its title, artist, album and length) and the lyrics as another hash, so no song names or lyrics are written to disk. Uninstall removes it.
- **What's playing:** read from Spotify or Music with AppleScript (macOS asks your permission for each app). It stays on your Mac.
- **Settings:** stored in the app's preferences (`~/Library/Preferences/com.bororea.halo.plist`). If you use icon tint, your original tint is saved there too, so it can be put back.
- **Open at Login:** if you choose it, a small launch file at `~/Library/LaunchAgents/com.bororea.halo.plist`.
- **Lyric translation** (Settings → Lyrics → Translate, off by default): done on your Mac by macOS's built-in translation. The lyrics are never sent anywhere by this app. If a language isn't on your Mac yet, macOS itself offers to download it from Apple.
- **Logs:** public builds log only technical events (for example "audio tap rebuilt"), never song names or lyrics. Song details are only logged by developer builds with debug flags.

## Permissions

- **Automation → Spotify / Music:** to read the current song and run play, pause, skip and seek.
- **System audio recording:** to make the visuals follow the music. macOS calls this "Screen & System Audio Recording"; the app uses only "System Audio Recording Only".

You can turn either off at any time in **System Settings → Privacy & Security**. The app keeps working without them: no song info without Automation, and no moving visuals without audio.

## Removing it

Right-click the menu bar icon and choose **Uninstall Bororea Halo…**. It puts your icon tint back, removes the login item and preferences, resets the app's permissions and moves the app to the Bin. It also removes files left by earlier test versions (named Lyra).

To do it by hand: choose **Restore My Icon Tint** from the menu first if you used icon tint, quit the app, then delete `Bororea Halo.app`, `~/Library/LaunchAgents/com.bororea.halo.plist` and `~/Library/Preferences/com.bororea.halo.plist`.

## Check it yourself

See [BUILDING.md → Verify the privacy claims](BUILDING.md#verify-the-privacy-claims).

---

Bororea Halo is an independent project. It is not affiliated with, endorsed by, or sponsored by Spotify or Apple. Spotify and Apple Music are trademarks of their respective owners.
