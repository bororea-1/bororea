# Website notes

The site is `docs/` (Netlify publishes that folder). These notes live outside it, so they are not public on bororea.com.

## Section colours

Each band uses one album palette, set as a class on the section: `p-nevermind`, `p-meteora`, `p-fromzero`, `p-trick`, `p-flaki`, plus `p-dark` for the demo. The values are at the top of `docs/style.css`:

- `--bg` background, `--ink` main text, `--soft` second text
- `--accent` buttons, `--on-accent` text on buttons

Keep every text colour at 4.5:1 contrast or more against its background.

## Footage to record

**Hero clip (loops, autoplays muted):**

- 8 to 15 seconds, recorded on a MacBook lock screen with Halo running.
- Pick a song with a clear beat and a colourful album cover, so the rings visibly react.
- Make the end match the start so the loop doesn't jump.
- No notifications, no personal info on screen (name, photo, Wi-Fi name).
- Export: MP4 (H.264) and WebM, 1600 px wide, no audio, ideally under 3 MB each (a guess at a sensible size).
- Also export: one poster frame (`hero-poster.jpg`) and one still for people who turn off motion (`hero-still.jpg`).

**Demo clip (plays when clicked):**

- One full chorus or about 30 to 60 seconds, same rules.
- Sound is fine here if the song is yours to use. Otherwise keep it silent (copyright).

Free tools: QuickTime (record), HandBrake (MP4 and WebM export).

## Hero video markup

Replace the `.footage-empty` div in the hero with:

```html
<video autoplay muted loop playsinline poster="img/hero-poster.jpg"
       aria-label="Bororea Halo on a Mac lock screen: rings pulsing around album art">
  <source src="img/hero.webm" type="video/webm">
  <source src="img/hero.mp4" type="video/mp4">
</video>
<img class="still" src="img/hero-still.jpg" alt="Bororea Halo on a Mac lock screen: rings around album art" width="1600" height="1000">
<figcaption>Real recording of Bororea Halo.</figcaption>
```

For the demo clip use the same markup with `controls` instead of `autoplay`.

The CSS already hides the autoplaying video and shows the still image for people who have reduced motion turned on.

## Still to do

- Social preview image: `docs/img/social-card.png`, 1200 × 630, then point `og:image` at it.
- Install guide screenshots (DMG window, Open Anyway button, the two permission prompts).
- Discord link in the footer when the server is ready.
- Real buy link once payments are set up (currently "not open yet").

## Marker scribbles

The hand-drawn underlines and the circle round £3 are inline SVGs with the class `scribble`. `docs/draw.js` (the site's only script) draws each one when it scrolls into view. With the script blocked, or reduced motion turned on, they simply show already drawn. The security header in `netlify.toml` allows scripts from bororea.com only.
