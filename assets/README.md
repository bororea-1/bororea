# Marketing assets

**Never commit footage or screenshots that show real album art, real lyrics or real music.** Record with `--demo` (built-in placeholder track, gradient art, original demo lyrics, simulated audio). Raw captures go in `assets/raw/` (git-ignored).

## What to make

| File | Size | Notes |
|---|---|---|
| `icon-1024.png` | 1024×1024 | Use `Resources/IconSource/AppIcon-1024.png`. |
| `social-card.png` | 1200×630 | Icon on the left, "Bororea Halo" and "Your Mac's lock screen, as a music visualiser." Dark background in the icon's purple–pink. Used for the site's `og:image`. |
| `hero.mp4` + `hero.webm` | 1920×1080, 15 s, no sound, under 4 MB | Lock → full screen → halo pulsing → lyrics filling. For the site's hero. |
| `lockscreen-widget.jpg` | phone photo | The small widget on the real lock screen (macOS won't screenshot it). |

## Screenshot names

`<where>-<what>-<variant>.png`, all lowercase, for example:

- `lock-fullscreen-flowing.png`
- `lock-fullscreen-halo-only.png`
- `lock-widget-photo.jpg`
- `wallpaper-desktop.png`
- `settings-panel.png`
- `install-1-dmg.png` … `install-5-audio.png` (for `docs/install.md`)
