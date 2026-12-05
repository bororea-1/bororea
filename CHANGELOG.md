# Changelog

## 1.4.3

- Removed the Neon rings and Night club themes from Settings → Customise. Glass and Album glow remain; anyone who had picked a removed theme goes back to Glass.

## 1.4.2

- Battery saver now turns off the halo and the beat pulse (the Pulse background falls back to Flowing, and content no longer bumps to the beat). Everything else that ticks runs at the lowest rate: mouse tracking and the bars slow down (lyric fill stays at 10 updates a second so it stays smooth). Applies on battery in Auto, always in On, and in Low Power Mode.

## 1.4.1

- Sync Lyrics: for songs whose lyrics aren't timed, time them yourself in one listen by pressing Space as each line starts (Settings → Lyrics, or the menu bar's right-click menu). Saved on your Mac. You can then share your timing with LRCLIB so everyone gets it; nothing is sent unless you press Share.
- After you share timing with LRCLIB, a thank-you card (with confetti) lets you know you've made this and every LRCLIB app a bit better.
- When a song's lyrics aren't timed, a small note slides down from the menu bar inviting you to time them (once per song, never on the lock screen, with a "Never remind me again" option and a Reminders switch in Settings → Lyrics).
- `--demo` now plays six made-up songs in different genres (synthwave, hip-hop, rock, lo-fi, Latin pop and pop), each with its own artwork, beat and lyrics, including a Spanish one to show translation.
- Lyrics: when a song's only match has no timing, the app also looks for a timed copy filed under another spelling of the artist's name, and uses it only if the title, length and album or words match.

## 1.4.0

- Settings → Customise: four themes (Glass, Album glow, Neon rings, Night club), a Glass effect switch for solid panels instead of glass, and an option to give the lock screen widget and round buttons the same colours. Settings descriptions rewritten to be friendlier.
- New Settings layout: a sidebar of pages (General, Appearance, Visualizer, Lyrics, Lock Screen, Wallpaper, Power, Permissions), with a short description under every setting. The Advanced section is gone: the sound-mix sliders now sit with the pulse and halo they control.
- Lyrics → Translate (off by default): songs in another language get a translation under each line, in your Mac's language. Songs that mix languages are translated line by line. Translated on the Mac by macOS; the first time, macOS asks to download the language.
- Glass: one frosted look everywhere, with an edge lit from above, a soft inner glow and a shadow underneath. The Clear / Frosted choice is gone.
- Settings → Show on: Lock screen and Desktop switches side by side, so each can be on or off on its own. Their own settings only show while they're on. The Lock screen switch is the same setting as the menu's Disable Lock Screen Overlay.

## 1.3.0 — first public release

- New name: **Bororea Halo** (it was called Lyra during testing). New bundle ID `com.bororea.halo`. Settings and Open at Login carry over from test versions; macOS asks for permissions once more.
- Now open source under the MIT licence.
- Synced lyrics are **off by default** (Settings → Lyrics → Show). While off, nothing is sent to LRCLIB.
- Lyrics are kept in memory for the current song only.
- First-run welcome screen that explains the permissions before macOS asks.
- Settings → Permissions: a health check for Spotify, Music and audio, with Fix buttons.
- Lock screen overlay safety: it stays off on untested macOS versions, switches itself off if the private calls fail, and can be turned off from the menu (Disable Lock Screen Overlay) or with `--safe-mode`.
- Menu: Copy Diagnostic Info and Report a Problem (opens a pre-filled GitHub issue; nothing is sent automatically).
- `--demo` launch option for recording footage without copyrighted music, art or lyrics.
- LRCLIB requests identify the app with a project URL and back off with jitter when rate-limited.

## 1.2.1 and earlier

Private test versions, released as "Lyra".
