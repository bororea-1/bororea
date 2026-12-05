# Website notes

The site is `docs/` (Netlify publishes that folder). These notes live outside it, so they are not public on bororea.com.

## Section colours

Each band uses one album palette, set as a class on the section: `p-nevermind`, `p-flaki`, `p-trick`, `p-fromzero`, `p-meteora-light`, `p-meteora-dark`. The values are at the top of `docs/style.css` (hex first, then an OKLCH version for browsers that support it):

- `--bg` background, `--ink` main text, `--soft` second text
- `--second` the spine colour, `--on-second` text on it
- `--third` buttons and tags, `--on-third` text on them
- `--line`, `--line-strong` borders

Keep every text colour at 4.5:1 contrast or more against its background.

These album colours only show if the demo script doesn't run. When it runs, the page takes its colours from the song playing (see below).

## The Mac demo

`docs/halo-demo.js` draws the lock screen on a canvas inside a CSS MacBook: the halo, album art, clock, glass player and lyrics. It uses the six made-up demo songs from the app (`DemoPlaylist.swift`), with the beat worked out in code. No audio, no video file.

Things you might want to change:

- `SONG_SECONDS`: how long each song plays (10 now).
- `SONGS`: names, genres, lyrics, halo colours and screen colour of each song.
- `KEYS`: the Mac's pose as you scroll. `p` is how far down the page (0 top, 1 bottom), `lid` the lid angle (-88 shut, 12 open), `rx`/`ry` the tilt and turn in degrees, `s` size, `ty` shift up or down.

Page colours: each band has `data-tone="dark"`, `"light"` or `"mid"` in `index.html`. The script makes a dark, light and mid version of the song's colours at fixed brightness, so text contrast stays safe (checked: lowest is 5.75:1).

On screens 1100 px and wider, the Mac stays fixed on the right while the page scrolls. On smaller screens it sits in the hero and opens as you scroll. With reduced motion on, it starts open and paused.

Parts that are my best guess at the real app, not copied from it: the clock style, the glass player, the moving background, the lyric styling, and the beat (the app analyses real audio; the site fakes the frequency bands).

## Still to do

- Screenshots of the real demo-mode lock screen, to make the web demo match exactly.
- Social preview image: `docs/img/social-card.png`, 1200 × 630, then point `og:image` at it.
- Install guide screenshots (DMG window, Open Anyway button, the two permission prompts).
- Discord link in the footer when the server is ready.
- Real buy link once payments are set up (currently "not open yet").

## Marker scribbles

The hand-drawn underlines and the circle round £3 are inline SVGs with the class `scribble`. `docs/draw.js` draws each one when it scrolls into view. With the script blocked, or reduced motion turned on, they simply show already drawn. The security header in `netlify.toml` allows scripts from bororea.com only.
