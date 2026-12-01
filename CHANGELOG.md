# Changelog

## Unreleased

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
