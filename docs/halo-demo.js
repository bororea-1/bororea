// Bororea Halo, running in the browser.
// A port of the app's demo mode (DemoPlaylist.swift) and halo drawing (Halo.swift):
// the same made-up songs, the same code-drawn artwork, and the same ring maths.
// The beat is generated from each song's pattern instead of from real audio, so there
// is no sound and nothing is downloaded.
(() => {
  const stage = document.querySelector(".mac-stage");
  const mac = document.querySelector(".mac");
  const canvas = document.getElementById("halo-screen");
  if (!stage || !mac || !canvas || !canvas.getContext) return;
  const ctx = canvas.getContext("2d");
  if (!ctx.createConicGradient || !window.IntersectionObserver) return;

  const root = document.documentElement;
  root.classList.add("has-halo");
  const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
  const wide = matchMedia("(min-width: 1100px)");

  // The screen in points, like a 13-inch MacBook Air.
  const SW = 1470, SH = 956;
  // Each lyric is [seconds, line, translation?]. An empty line is an instrumental gap ("• • •").
  // Lines are timed like the app's demo, stretched a little so the page isn't too busy.
  const L = (...lines) => [[0, ""], ...lines];

  // ---- Songs (from DemoPlaylist.swift) --------------------------------------------
  const beat = (o) => Object.assign({ kick: 0.9, snare: 0.35, hat: 0.12, hatsPerBeat: 2, pad: 0.05,
    bass: 0, guitar: 0, fourOnTheFloor: false }, o);
  const SONGS = [
    { name: "Neon Coastline", genre: "Synthwave", art: "sunset",
      lyrics: L([1.2, "Chrome lights racing down the coast"], [5, "We drive until the night runs out"]),
      beat: beat({ bpm: 118, snare: 0.4, pad: 0.07 }),
      colors: ["#f2546c", "#e548c8", "#ffd36e"] },
    { name: "Concrete Garden", genre: "Hip-hop", art: "garden",
      lyrics: L([1.2, "Concrete blooming where the bassline hits"], [5, "Every block's alive when the rhythm sits"]),
      beat: beat({ bpm: 90, kick: 1.1, snare: 0.45, hat: 0.1, hatsPerBeat: 4, pad: 0.02, bass: 0.55 }),
      colors: ["#2fa36b", "#e0b341", "#1f7a4d"] },
    { name: "Static Bloom", genre: "Rock", art: "bolt",
      lyrics: L([1.2, "Turn it up until the windows shake"], [5, "Every chord's a promise we won't break"]),
      beat: beat({ bpm: 150, kick: 1.0, snare: 0.6, hat: 0.18, pad: 0, guitar: 0.22 }),
      colors: ["#ff3b30", "#ffe24d", "#5e0b0f"] },
    { name: "Rain on Tuesday", genre: "Lo-fi", art: "rain",
      lyrics: L([1.2, "Rain on the window, tea going cold"], [5, "Slow afternoons that never get old"]),
      beat: beat({ bpm: 76, kick: 0.6, snare: 0.18, hat: 0.06, pad: 0.09 }),
      colors: ["#4e7c8c", "#9bb7b5", "#f4ebd0"] },
    { name: "Luna de Agosto", genre: "Latin pop", art: "waves",
      lyrics: L([1.2, "Bailamos bajo la luna llena", "We dance under the full moon"],
                [5, "El ritmo nos lleva hasta el amanecer", "The rhythm carries us until sunrise"]),
      beat: beat({ bpm: 96, kick: 1.0, snare: 0.42, hat: 0.1, pad: 0.05, bass: 0.35, fourOnTheFloor: true }),
      colors: ["#24a6a0", "#f0896a", "#ffe7b8"] },
    { name: "Golden Hour Heart", genre: "Pop", art: "heart",
      lyrics: L([1.2, "Dancing in the gold of the afternoon"], [5, "Every heartbeat sings a brighter tune"]),
      beat: beat({ bpm: 124, kick: 0.95, snare: 0.4, hat: 0.13, pad: 0.06, fourOnTheFloor: true }),
      colors: ["#e8326e", "#ffc46b", "#ff8fb1"] },
  ];
  // How long each song plays: a few seconds after its last line starts, 10 at least.
  for (const s of SONGS) s.length = Math.max(10, s.lyrics[s.lyrics.length - 1][0] + 4.5);

  // ---- Colour helpers -------------------------------------------------------------
  const hexRgb = (h) => [1, 3, 5].map((i) => parseInt(h.substr(i, 2), 16) / 255);
  const toHex = (r, g, b) => "#" + [r, g, b].map((v) => Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16).padStart(2, "0")).join("");
  function rgbHsv([r, g, b]) {
    const max = Math.max(r, g, b), min = Math.min(r, g, b), d = max - min;
    let h = 0;
    if (d) h = max === r ? ((g - b) / d) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
    return [(h * 60 + 360) % 360, max ? d / max : 0, max];
  }
  function hsvHex(h, s, v) {
    const f = (n) => { const k = (n + h / 60) % 6; return v - v * s * Math.max(0, Math.min(k, 4 - k, 1)); };
    return toHex(f(5), f(3), f(1));
  }
  // Halo.swift: "vivid version of the album colour, like neon on black".
  const haloColor = (hex) => { const [h, s] = rgbHsv(hexRgb(hex)); return hsvHex(h, Math.max(s, 0.6), 1); };
  function oklch(hex) {
    const lin = (v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
    const [r, g, b] = hexRgb(hex).map(lin);
    const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    const A = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s;
    const B = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s;
    return { c: Math.hypot(A, B), h: (Math.atan2(B, A) * 180 / Math.PI + 360) % 360 };
  }

  // ---- Page colours follow the song ---------------------------------------------------
  // Three tones per song. Lightness is fixed per tone, so text contrast holds whatever the hue.
  const ok = (L, c, h) => `oklch(${L} ${c.toFixed(3)} ${h.toFixed(1)})`;
  function applyPagePalette(song) {
    const [p, s, t] = song.colors.map(oklch);
    const tones = {
      dark:  { bg: ok(0.25, Math.min(p.c, 0.09), p.h), ink: ok(0.97, 0.01, p.h), soft: ok(0.85, 0.03, p.h),
               second: ok(0.74, Math.min(s.c, 0.15), s.h), "on-second": ok(0.18, 0.03, s.h),
               third: ok(0.8, Math.min(t.c, 0.15), t.h), "on-third": ok(0.2, 0.03, t.h), line: "rgb(255 255 255 / 0.28)", "line-strong": "rgb(255 255 255 / 0.55)" },
      light: { bg: ok(0.93, Math.min(p.c * 0.4, 0.05), p.h), ink: ok(0.2, 0.03, p.h), soft: ok(0.38, 0.04, p.h),
               second: ok(0.5, Math.min(s.c, 0.14), s.h), "on-second": ok(0.99, 0, 0),
               third: ok(0.47, Math.min(t.c, 0.15), t.h), "on-third": ok(0.99, 0, 0), line: "rgb(0 0 0 / 0.2)", "line-strong": "rgb(0 0 0 / 0.5)" },
      mid:   { bg: ok(0.76, Math.min(p.c, 0.12), p.h), ink: ok(0.18, 0.03, p.h), soft: ok(0.3, 0.04, p.h),
               second: ok(0.42, Math.min(s.c, 0.12), s.h), "on-second": ok(0.99, 0, 0),
               third: ok(0.32, Math.min(t.c, 0.1), t.h), "on-third": ok(0.99, 0, 0), line: "rgb(0 0 0 / 0.22)", "line-strong": "rgb(0 0 0 / 0.5)" },
    };
    for (const [tone, vars] of Object.entries(tones))
      for (const [k, v] of Object.entries(vars)) root.style.setProperty(`--${tone}-${k}`, v);
    root.classList.add("song-sync");
  }

  // ---- Artwork (from DemoPlaylist.swift, y flipped for canvas) -------------------------
  function drawArt(kind) {
    const c = document.createElement("canvas"); c.width = c.height = 600;
    const g = c.getContext("2d");
    const lin = (x0, y0, x1, y1, cols) => { const gr = g.createLinearGradient(x0, y0, x1, y1);
      cols.forEach((col, i) => gr.addColorStop(i / (cols.length - 1), col)); return gr; };
    const oval = (x, y, w, h) => { g.beginPath(); g.ellipse(x + w / 2, 600 - y - h / 2, w / 2, h / 2, 0, 0, Math.PI * 2); };
    const F = (y) => 600 - y;
    if (kind === "sunset") {
      g.fillStyle = lin(0, 0, 0, 600, ["#1B0B3A", "#6A1B6E", "#F2546C"]); g.fillRect(0, 0, 600, 600);
      g.save(); oval(150, 220, 300, 300); g.clip();
      g.fillStyle = lin(0, 80, 0, 380, ["#FFD36E", "#FF5E8A"]); g.fillRect(150, 80, 300, 300);
      g.fillStyle = "#6A1B6E";
      [250, 285, 315, 340, 362].forEach((y, i) => { const hh = 6 + i * 2; g.fillRect(150, F(y) - hh, 300, hh); });
      g.restore();
      g.fillStyle = "#150A2E"; g.fillRect(0, 360, 600, 240);
      g.strokeStyle = "rgba(229,72,200,0.8)"; g.lineWidth = 2;
      for (let i = 0; i <= 12; i++) { g.beginPath(); g.moveTo(300, 360); g.lineTo(i * 100 - 300, 600); g.stroke(); }
      let y = 238, step = 8;
      while (y > 0) { g.beginPath(); g.moveTo(0, F(y)); g.lineTo(600, F(y)); g.stroke(); y -= step; step *= 1.35; }
    } else if (kind === "garden") {
      g.fillStyle = "#0F2A1D"; g.fillRect(0, 0, 600, 600);
      [[80, 330, 300, "#1F7A4D"], [290, 120, 260, "#E0B341"], [330, 360, 170, "#2FA36B"], [120, 90, 150, "#F2D27A"], [440, 440, 110, "#E0B341"]]
        .forEach(([x, y, d, col]) => { g.fillStyle = col; oval(x, y, d, d); g.fill(); });
      g.strokeStyle = "#0F2A1D"; g.lineWidth = 7;
      for (let i = 0; i < 6; i++) { g.beginPath(); g.moveTo(0, F(60 + i * 95)); g.lineTo(600, F(20 + i * 95)); g.stroke(); }
    } else if (kind === "bolt") {
      g.fillStyle = lin(150, 40, 450, 560, ["#120607", "#5E0B0F"]); g.fillRect(0, 0, 600, 600);
      g.fillStyle = "rgba(255,59,48,0.25)"; oval(60, 60, 480, 480); g.fill();
      g.beginPath();
      [[340, 560], [200, 300], [300, 300], [230, 40], [420, 340], [310, 340], [400, 560]]
        .forEach(([x, y], i) => (i ? g.lineTo(x, F(y)) : g.moveTo(x, F(y))));
      g.closePath(); g.fillStyle = "#FFE24D"; g.fill();
      g.strokeStyle = "rgba(255,255,255,0.9)"; g.lineWidth = 6; g.lineJoin = "miter"; g.stroke();
    } else if (kind === "rain") {
      g.fillStyle = lin(0, 0, 0, 600, ["#1E3A52", "#4E7C8C", "#9BB7B5"]); g.fillRect(0, 0, 600, 600);
      g.fillStyle = "#F4EBD0"; oval(360, 380, 140, 140); g.fill();
      g.fillStyle = "rgba(30,58,82,0.9)"; oval(395, 400, 130, 130); g.fill();
      g.strokeStyle = "rgba(230,240,240,0.55)"; g.lineWidth = 2.5;
      let seed = 7;
      for (let i = 0; i < 70; i++) {
        seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; const x = seed % 600;
        seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; const y = seed % 600;
        g.beginPath(); g.moveTo(x, F(y)); g.lineTo(x - 10, F(y - 34)); g.stroke();
      }
      g.fillStyle = "#16293A"; g.fillRect(0, 510, 600, 90);
    } else if (kind === "waves") {
      g.fillStyle = lin(0, 0, 0, 600, ["#0E3B5C", "#1B7F8C", "#F0896A"]); g.fillRect(0, 0, 600, 600);
      g.fillStyle = "#FFE7B8"; oval(190, 300, 220, 220); g.fill();
      ["#24A6A0", "#15807F", "#0B5E66", "#073F4A"].forEach((col, i) => {
        const base = 250 - i * 60;
        g.beginPath(); g.moveTo(0, F(0)); g.lineTo(0, F(base));
        for (let k = 0; k < 4; k++) { const x0 = k * 150;
          g.bezierCurveTo(x0 + 50, F(base + 40), x0 + 100, F(base - 40), x0 + 150, F(base)); }
        g.lineTo(600, F(0)); g.closePath(); g.fillStyle = col; g.fill();
      });
    } else if (kind === "heart") {
      g.fillStyle = lin(0, 0, 600, 600, ["#FF8FB1", "#FFC46B"]); g.fillRect(0, 0, 600, 600);
      g.fillStyle = "rgba(255,255,255,0.22)";
      for (let i = 0; i < 12; i++) { const a = i * Math.PI / 6;
        g.beginPath(); g.moveTo(300, 300);
        g.lineTo(300 + Math.cos(a - 0.12) * 500, F(300 + Math.sin(a - 0.12) * 500));
        g.lineTo(300 + Math.cos(a + 0.12) * 500, F(300 + Math.sin(a + 0.12) * 500)); g.closePath(); g.fill(); }
      g.beginPath(); g.moveTo(300, F(150));
      g.bezierCurveTo(230, F(220), 140, F(300), 160, F(380));
      g.bezierCurveTo(180, F(470), 280, F(470), 300, F(400));
      g.bezierCurveTo(320, F(470), 420, F(470), 440, F(380));
      g.bezierCurveTo(460, F(300), 370, F(220), 300, F(150));
      g.fillStyle = "#E8326E"; g.fill(); g.strokeStyle = "rgba(255,255,255,0.85)"; g.lineWidth = 8; g.stroke();
    }
    return c;
  }
  SONGS.forEach((s) => { s.image = drawArt(s.art); s.halo = s.colors.map(haloColor); });

  // ---- Generated beat -> 32 frequency bands ----------------------------------------------
  const BANDS = 32;
  const bands = new Float32Array(BANDS);
  const jitter = new Float32Array(BANDS);
  const db = new Float32Array(BANDS);
  let peakDB = -20;
  const bump = (centre, width) => (i) => Math.exp(-(((i - centre) / width) ** 2));
  const KICK = bump(2, 2.2), BASS = bump(1, 1.6), SNARE = bump(15, 7), HAT = bump(29, 3.5), PAD = bump(13, 3), GTR = bump(16, 5);
  function beatState(b, t) {
    const len = 60 / b.bpm, pos = t / len, n = Math.floor(pos), frac = pos - n, since = frac * len;
    const kickOn = b.fourOnTheFloor || n % 2 === 0;
    const kick = kickOn ? Math.exp(-since / 0.12) : 0;
    const snare = n % 2 === 1 ? Math.exp(-since / 0.1) : 0;
    const sub = pos * b.hatsPerBeat, hat = Math.exp(-((sub % 1) * len / b.hatsPerBeat) / 0.03);
    const bass = kickOn ? Math.exp(-since / 0.35) : 0;
    const half = (pos * 2) % 1, gtr = (Math.floor(pos * 2) % 2 === 1) ? Math.exp(-(half * len / 2) / 0.15) : 0;
    return { kick, snare, hat, bass, gtr };
  }
  function updateBands(b, t, dt, playing) {
    const s = beatState(b, t);
    let frameMax = 0;
    for (let i = 0; i < BANDS; i++) {
      jitter[i] += ((Math.random() - 0.5) * 0.25 - jitter[i]) * Math.min(1, dt * 12);
      let e = 0;
      if (playing) {
        e = b.kick * s.kick * KICK(i) + b.bass * s.bass * BASS(i) * 1.4
          + b.snare * s.snare * (SNARE(i) * 0.9 + 0.15) + b.hat * s.hat * HAT(i) * 1.6
          + b.pad * 3 * PAD(i) * (0.8 + 0.2 * Math.sin(t * 1.6 + i)) + b.guitar * s.gtr * GTR(i) * 2;
        e *= 1 + jitter[i];
      }
      // a little of everything, like real music, which is never fully silent in any band
      e += playing ? 0.012 * (1 + jitter[i]) : 0;
      db[i] = 20 * Math.log10(Math.max(e, 1e-6));
      frameMax = Math.max(frameMax, db[i]);
    }
    // Same as BeatMeter: each band in decibels against a slowly adapting loudness peak,
    // over a 34 dB window, curved so quiet bands stay low; quick rise, slower fall.
    peakDB = Math.max(frameMax, peakDB - 12 * dt);
    const rise = 1 - Math.exp(-dt / 0.006), fall = 1 - Math.exp(-dt / 0.06);
    for (let i = 0; i < BANDS; i++) {
      const norm = Math.min(Math.max((db[i] - (peakDB - 34)) / 34, 0), 1) ** 1.6;
      bands[i] += (norm - bands[i]) * (norm > bands[i] ? rise : fall);
    }
    return playing ? Math.min(1.4, (b.kick * s.kick + 0.6 * b.snare * s.snare + 0.5 * b.guitar * s.gtr) * 1.3) : 0;
  }

  // ---- Halo (from Halo.swift) -------------------------------------------------------------
  const N = 96, RINGS = 16, TENSION = 0.35;
  const dirs = [];
  for (let k = 0; k < RINGS; k++) for (let i = 0; i < N; i++) {
    const a = i / N * 2 * Math.PI + k * 0.018 - Math.PI / 2; dirs.push([Math.cos(a), Math.sin(a)]);
  }
  const disp = new Float32Array(N), raw = new Float32Array(N);
  const pts = Array.from({ length: N }, () => [0, 0]);
  let autoPeak = 0.5, autoIntensity = 1, sinceTrack = 0;
  const MIX = { bass: 1, mids: 0.55, treble: 0.35 };   // stand-in for the app's Auto mix
  const haloResponse = (level, intensity) => {
    const l = Math.min(Math.max(level, 0), 1);
    return (1 - (1 - l) ** intensity) * (0.4 + 0.6 * intensity);
  };
  function intensityFor(peak, goal) {
    let lo = 0.35, hi = 2;
    for (let i = 0; i < 12; i++) { const mid = (lo + hi) / 2; if (haloResponse(peak, mid) < goal) lo = mid; else hi = mid; }
    return (lo + hi) / 2;
  }
  function stepHalo(dt) {
    const ranges = [[0, 8, MIX.bass], [9, 24, MIX.mids], [25, 31, MIX.treble]];
    const norm = (MIX.bass + MIX.mids + MIX.treble) / Math.max(MIX.bass, MIX.mids, MIX.treble);
    const half = N / 2;
    const sample = ([lo, hi, w], along) => {
      const pos = lo + (hi - lo) * along, b0 = Math.floor(pos), b1 = Math.min(b0 + 1, hi), t = pos - b0;
      return w * (bands[b0] * (1 - t) + bands[b1] * t);
    };
    for (let i = 0; i < N; i++) {
      const j = i < half ? i : N - 1 - i, along = j / (half - 1);
      raw[i] = (sample(ranges[0], along) + sample(ranges[1], along) + sample(ranges[2], along)) / norm;
    }
    let mean = 0; for (let i = 0; i < N; i++) mean += raw[i]; mean /= N;
    const floor = mean * 0.6; let frameMax = 0;
    for (let i = 0; i < N; i++) {
      const v = (Math.max(0, raw[i] - floor) / Math.max(1 - floor, 0.001)) ** 1.4;
      raw[i] = isFinite(v) ? v : 0; frameMax = Math.max(frameMax, raw[i]);
    }
    sinceTrack += dt;
    if (frameMax > 0.02) autoPeak += (frameMax - autoPeak) * (1 - Math.exp(-dt / (sinceTrack < 6 ? 1.5 : 12)));
    autoIntensity += (intensityFor(autoPeak, 0.9) - autoIntensity) * (1 - Math.exp(-dt / 1.5));
    for (let i = 0; i < N; i++) raw[i] = haloResponse(raw[i], autoIntensity);
    for (let i = 0; i < N; i++) {
      const s = 0.2 * raw[(i - 1 + N) % N] + 0.6 * raw[i] + 0.2 * raw[(i + 1) % N];
      const k = 1 - Math.exp(-dt / (s > disp[i] ? 0.018 : 0.07));
      disp[i] += (s - disp[i]) * k;
    }
  }
  function smoothClosed(path) {
    const n = path.length, k = TENSION / 6;
    ctx.moveTo(path[0][0], path[0][1]);
    for (let i = 0; i < n; i++) {
      const p0 = path[(i - 1 + n) % n], p1 = path[i], p2 = path[(i + 1) % n], p3 = path[(i + 2) % n];
      ctx.bezierCurveTo(p1[0] + (p2[0] - p0[0]) * k, p1[1] + (p2[1] - p0[1]) * k,
                        p2[0] - (p3[0] - p1[0]) * k, p2[1] - (p3[1] - p1[1]) * k, p2[0], p2[1]);
    }
    ctx.closePath();
  }
  function drawHalo(cx, cy, artSide, pulse, spin, colors) {
    const base = artSide * 0.5, reach = artSide * 0.55 * (1 + 0.35 * pulse);
    const ringPath = (k) => {
      const f = 0.2 + 0.8 * k / (RINGS - 1), row = k * N;
      for (let i = 0; i < N; i++) {
        const r = base + k * 1.6 + disp[i] * reach * f;
        pts[i][0] = cx + dirs[row + i][0] * r; pts[i][1] = cy + dirs[row + i][1] * r;
      }
    };
    ctx.save();
    ctx.translate(cx, cy); ctx.rotate(spin); ctx.translate(-cx, -cy);
    // soft glow behind the rings
    ringPath(RINGS - 1);
    ctx.globalAlpha = 0.25 + 0.45 * pulse;
    ctx.shadowColor = colors[1]; ctx.shadowBlur = 80;
    ctx.fillStyle = colors[0] + "99";
    ctx.beginPath(); smoothClosed(pts); ctx.fill();
    ctx.shadowBlur = 0;
    // rings, coloured by a colour wheel that starts at the top
    const wheel = ctx.createConicGradient(-Math.PI / 2, cx, cy);
    colors.concat(colors[0]).forEach((c, i, a) => wheel.addColorStop(i / (a.length - 1), c));
    ctx.globalAlpha = 0.7 + 0.3 * pulse;
    ctx.strokeStyle = wheel; ctx.lineWidth = 1.1; ctx.lineJoin = "round";
    ctx.beginPath();
    for (let k = 0; k < RINGS; k++) { ringPath(k); smoothClosed(pts); }
    ctx.stroke();
    ctx.restore();
  }

  // ---- Lock screen -------------------------------------------------------------------------
  // Ported from the app: layout (RootView.swift), clock (ClockView), background ("Flowing",
  // BackgroundView.swift), lyrics (LyricsView.swift) and the glass player (ControlsPanel.swift).
  const artS = Math.min(SW * 0.27, SH * 0.42), artCX = SW * 0.26, artY = SH * 0.31;
  const panel = { w: 300, h: 128, x: artCX - 150, y: artY + artS + SH * 0.04 };
  const lyr = { x: SW * 0.5, y: SH * 0.29, w: SW * 0.43, h: SH * 0.68 };
  const FONT = '-apple-system, BlinkMacSystemFont, system-ui, "Segoe UI", sans-serif';
  const FS = Math.min(Math.max(SH * 0.036, 24), 46);          // lyric size, "Medium"
  const pxScale = () => canvas.width / SW;                      // canvas pixels per screen point

  function roundRect(x, y, w, h, r) { ctx.beginPath(); ctx.roundRect(x, y, w, h, r); }

  // Background: six soft blobs of the album colours drifting over black, then a light dim.
  const BLOB_PATHS = [
    [[0.25, 0.3], [0.45, 0.15], [0.3, 0.55], [0.15, 0.35]],
    [[0.75, 0.25], [0.6, 0.45], [0.85, 0.5], [0.7, 0.1]],
    [[0.5, 0.8], [0.3, 0.7], [0.6, 0.95], [0.45, 0.6]],
    [[0.85, 0.85], [0.95, 0.6], [0.7, 0.75], [0.9, 0.95]],
    [[0.1, 0.85], [0.25, 0.95], [0.05, 0.6], [0.2, 0.75]],
    [[0.5, 0.45], [0.4, 0.55], [0.6, 0.35], [0.55, 0.5]],
  ];
  const BLOB_LEVELS = [[0, 0.62], [1, 0.5], [2, 0.45], [3, 0.5], [1, 0.35], [0, 0.4]];
  const bg = document.createElement("canvas"); bg.width = 192; bg.height = Math.round(192 * SH / SW);
  const bgx = bg.getContext("2d");
  const catmull = (a, b, c, d, t) => 0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t * t * t);
  function blobColor(hex, level) {
    const [h, s, v] = rgbHsv(hexRgb(hex));
    return hsvHex(h, Math.min(s * 1.15, 1), level * (0.55 + 0.45 * v));
  }
  function drawBackground(song, t) {
    const w = bg.width, h = bg.height, big = Math.max(w, h);
    bgx.globalCompositeOperation = "source-over";
    bgx.fillStyle = "#000"; bgx.fillRect(0, 0, w, h);
    BLOB_PATHS.forEach((pts, i) => {
      const u = (((t + i * 3) / (26 + i * 5)) % 1) * 4, seg = Math.floor(u), f = u - seg;
      const p = (k) => pts[(seg + k + 4) % 4];
      const x = catmull(p(-1)[0], p(0)[0], p(1)[0], p(2)[0], f) * w;
      const y = catmull(p(-1)[1], p(0)[1], p(1)[1], p(2)[1], f) * h;
      const ph = (t / (13 + i * 3)) % 2, e = ph < 1 ? ph : 2 - ph;
      const r = big * 0.95 / 2 * (0.85 + 0.3 * e * e * (3 - 2 * e));
      const [idx, level] = BLOB_LEVELS[i];
      const c = blobColor(song.colors[idx % song.colors.length], level);
      const g = bgx.createRadialGradient(x, y, 0, x, y, r);
      g.addColorStop(0, c); g.addColorStop(0.45, c + "8c"); g.addColorStop(1, c + "00");
      bgx.fillStyle = g; bgx.fillRect(0, 0, w, h);
    });
    bgx.fillStyle = "rgba(0,0,0,0.18)"; bgx.fillRect(0, 0, w, h);
    ctx.imageSmoothingEnabled = true; ctx.imageSmoothingQuality = "high";
    ctx.drawImage(bg, 0, 0, SW, SH);
  }

  // Clock: white at 62%, added onto the background so it takes on the colour behind it.
  function drawClock() {
    const now = new Date();
    const date = now.toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short" }).replace(",", "");
    const time = now.toLocaleTimeString("en-GB", { hour: "numeric", minute: "2-digit" });
    ctx.save();
    ctx.globalCompositeOperation = "lighter";
    ctx.fillStyle = "rgba(255,255,255,0.62)"; ctx.textAlign = "center";
    const top = SH * 0.07;
    ctx.font = `600 ${SH * 0.027}px ${FONT}`; ctx.fillText(date, SW / 2, top + SH * 0.027 * 0.95);
    const timeTop = top + SH * 0.027 * 1.2 - SH * 0.015;
    ctx.font = `600 ${SH * 0.15}px ${FONT}`; ctx.fillText(time, SW / 2, timeTop + SH * 0.15 * 0.95);
    ctx.restore();
  }

  // Glass player, as it sits under the art on the lock screen.
  const fmt = (s) => { const t = Math.floor(Math.max(0, s)); return `${Math.floor(t / 60)}:${String(t % 60).padStart(2, "0")}`; };
  function tri(x, y, s, dir) { ctx.beginPath(); ctx.moveTo(x, y - s); ctx.lineTo(x + dir * s * 1.2, y); ctx.lineTo(x, y + s); ctx.closePath(); ctx.fill(); }
  function drawPanel(song, t, playing) {
    const { x, y, w, h } = panel, sc = pxScale();
    // frosted glass: the screen behind it, blurred, then a light film and a bright rim
    ctx.save(); roundRect(x, y, w, h, 24); ctx.clip();
    if ("filter" in ctx) {
      ctx.filter = `blur(${18 * sc}px)`;
      ctx.drawImage(canvas, x * sc, y * sc, w * sc, h * sc, x, y, w, h);
      ctx.filter = "none";
    }
    ctx.fillStyle = "rgba(255,255,255,0.10)"; ctx.fillRect(x, y, w, h);
    ctx.restore();
    const rim = ctx.createLinearGradient(0, y, 0, y + h);
    rim.addColorStop(0, "rgba(255,255,255,0.45)"); rim.addColorStop(0.5, "rgba(255,255,255,0.12)"); rim.addColorStop(1, "rgba(255,255,255,0.28)");
    roundRect(x + 0.5, y + 0.5, w - 1, h - 1, 23.5); ctx.strokeStyle = rim; ctx.lineWidth = 1; ctx.stroke();

    const ix = x + 18, iw = w - 36, top = y + (h - 98) / 2;
    // title row: name and genre in the middle, the waveform button on the right
    ctx.textAlign = "center"; ctx.fillStyle = "#fff";
    ctx.font = `600 13px ${FONT}`; ctx.fillText(song.name, x + w / 2, top + 15);
    ctx.fillStyle = "rgba(255,255,255,0.65)"; ctx.font = `400 12px ${FONT}`; ctx.fillText(song.genre, x + w / 2, top + 30);
    ctx.fillStyle = "rgba(255,255,255,0.85)";
    [5, 9, 13, 8, 4].forEach((bh, i) => { roundRect(ix + iw - 20 + i * 4, top + 17 - bh / 2, 2, bh, 1); ctx.fill(); });
    // scrubber
    const sy = top + 34 + 10 + 7, len = song.length;
    ctx.font = `500 10px ${FONT}`; ctx.fillStyle = "rgba(255,255,255,0.6)";
    ctx.textAlign = "right"; ctx.fillText(fmt(t), ix + 30, sy + 3.5);
    ctx.textAlign = "left"; ctx.fillText("-" + fmt(len - t), ix + iw - 34, sy + 3.5);
    const bx = ix + 38, bw = iw - 38 - 42;
    roundRect(bx, sy - 2.5, bw, 5, 2.5); ctx.fillStyle = "rgba(255,255,255,0.22)"; ctx.fill();
    roundRect(bx, sy - 2.5, Math.max(5, bw * Math.min(1, t / len)), 5, 2.5); ctx.fillStyle = "rgba(255,255,255,0.9)"; ctx.fill();
    // transport: repeat, back, play/pause, forward, shuffle
    const ty = top + 34 + 10 + 14 + 10 + 15, step = (iw - 8 - 36) / 4, cx = (k) => ix + 4 + 18 + step * k;
    ctx.fillStyle = "#fff";
    tri(cx(1) + 1, ty, 6, -1); tri(cx(1) - 7, ty, 6, -1);
    tri(cx(3) - 1, ty, 6, 1); tri(cx(3) + 7, ty, 6, 1);
    if (playing) { roundRect(cx(2) - 7, ty - 9, 5, 18, 1.5); ctx.fill(); roundRect(cx(2) + 2, ty - 9, 5, 18, 1.5); ctx.fill(); }
    else tri(cx(2) - 5, ty, 9, 1);
    ctx.strokeStyle = "rgba(255,255,255,0.55)"; ctx.lineWidth = 1.8; ctx.lineCap = "round"; ctx.lineJoin = "round";
    roundRect(cx(0) - 7, ty - 4.5, 14, 9, 3.5); ctx.stroke();                        // repeat
    ctx.beginPath(); ctx.moveTo(cx(4) - 7, ty - 4); ctx.bezierCurveTo(cx(4), ty - 4, cx(4), ty + 4, cx(4) + 7, ty + 4);
    ctx.moveTo(cx(4) - 7, ty + 4); ctx.bezierCurveTo(cx(4), ty + 4, cx(4), ty - 4, cx(4) + 7, ty - 4); ctx.stroke(); // shuffle
    ctx.lineCap = "butt"; ctx.textAlign = "left";
  }

  // Lyrics: a scrolling list. The current line is white and fills in letter by letter; the
  // others are dimmer, smaller and blurred the further away they are, and fade at the edges.
  const lyrCanvas = document.createElement("canvas"), lx = lyrCanvas.getContext("2d");
  let lyrLayout = null, lyrScroll = 0, rowDist = [];
  function wrap(c, text, width) {
    const words = text.split(" "), out = []; let line = "";
    for (const w of words) { const test = line ? line + " " + w : w;
      if (c.measureText(test).width > width && line) { out.push(line); line = w; } else line = test; }
    out.push(line); return out;
  }
  function layoutLyrics(song) {
    const width = lyr.w - 24 - 24;
    let y = lyr.h * 0.35;
    const rows = song.lyrics.map(([time, text, tr]) => {
      const row = { time, text, top: y };
      if (!text) row.h = FS * 1.1 + 12;
      else {
        lx.font = `700 ${FS}px ${FONT}`;
        row.lines = wrap(lx, text, width).map((s) => {
          const widths = []; for (let i = 1; i <= s.length; i++) widths.push(lx.measureText(s.slice(0, i)).width);
          return { s, widths };
        });
        lx.font = `600 ${FS * 0.6}px ${FONT}`;
        row.tr = tr ? wrap(lx, tr, width) : [];
        row.h = row.lines.length * FS * 1.2 + (row.tr.length ? FS * 0.18 + row.tr.length * FS * 0.72 : 0) + 12;
      }
      y += row.h + FS * 0.55;
      return row;
    });
    return { song, rows };
  }
  const currentLine = (song, t) => { let c = -1; song.lyrics.forEach(([time], i) => { if (t + 0.25 >= time) c = i; }); return c; };
  function drawLyrics(song, t, dt) {
    if (!lyrLayout || lyrLayout.song !== song) { lyrLayout = layoutLyrics(song); rowDist = []; lyrScroll = NaN; }
    const { rows } = lyrLayout, cur = currentLine(song, t);
    const anchor = (i) => rows[i].top + 0.38 * rows[i].h - 0.38 * lyr.h;
    const target = cur >= 0 ? anchor(cur) : 0;
    const k = dt > 0 ? 1 - Math.exp(-dt / 0.16) : 1;
    lyrScroll = Number.isNaN(lyrScroll) ? target : lyrScroll + (target - lyrScroll) * k;

    const sc = pxScale(), W = Math.round(lyr.w * sc), H = Math.round(lyr.h * sc);
    if (lyrCanvas.width !== W || lyrCanvas.height !== H) { lyrCanvas.width = W; lyrCanvas.height = H; }
    lx.setTransform(1, 0, 0, 1, 0, 0); lx.clearRect(0, 0, W, H);
    lx.setTransform(sc, 0, 0, sc, 0, -lyrScroll * sc);
    lx.textBaseline = "alphabetic"; lx.fillStyle = "#fff";
    rows.forEach((row, i) => {
      const want = cur >= 0 ? i - cur : 99;
      const d = rowDist[i] = rowDist[i] === undefined ? want : rowDist[i] + (want - rowDist[i]) * (dt > 0 ? 1 - Math.exp(-dt / 0.12) : 1);
      const ad = Math.abs(d), lit = Math.max(0, 1 - ad);
      if (row.top + row.h < lyrScroll - 20 || row.top > lyrScroll + lyr.h + 20) return;
      const alpha = lit + (1 - lit) * Math.max(0.16, 0.42 - ad * 0.05);
      const blur = Math.min(ad * 0.8, 3.5);
      const s = 0.95 + 0.05 * lit, x0 = 12, y0 = row.top + 6;
      lx.save();
      lx.translate(x0, y0 + row.h / 2 - 6); lx.scale(s, s); lx.translate(-x0, -(y0 + row.h / 2 - 6));
      if (blur > 0.05 && "filter" in lx) lx.filter = `blur(${blur * sc}px)`;
      if (!row.text) {                                         // instrumental gap: • • •
        const active = want === 0;
        for (let k = 0; k < 3; k++) {
          const wave = Math.sin(clockT * 3.2 - k * 0.9);
          const r = FS * 0.15 * (active ? 0.85 + 0.2 * wave : 0.8);
          lx.globalAlpha = alpha * (active ? 0.65 + 0.35 * wave : 0.6);
          lx.beginPath(); lx.arc(x0 + FS * 0.15 + k * FS * 0.58, y0 + FS * 0.55, r, 0, Math.PI * 2); lx.fill();
        }
      } else {
        lx.font = `700 ${FS}px ${FONT}`;
        const total = row.lines.reduce((n, l) => n + l.s.length, 0);
        const end = i + 1 < rows.length ? rows[i + 1].time : song.length;
        const progress = Math.min(Math.max((t + 0.25 - row.time) / (Math.max(end - row.time, 0.3) * 0.78), 0), 1);
        const head = progress * (total + 3);
        let gi = 0, y = y0 + FS * 0.95;
        for (const line of row.lines) {
          if (want === 0) {                                    // karaoke fill, letter by letter
            for (let c = 0; c < line.s.length; c++, gi++) {
              const on = Math.min(Math.max((head - gi) / 3, 0), 1);
              lx.globalAlpha = 0.38 + 0.62 * on;
              lx.fillText(line.s[c], x0 + (c ? line.widths[c - 1] : 0), y);
            }
          } else { lx.globalAlpha = alpha; lx.fillText(line.s, x0, y); }
          y += FS * 1.2;
        }
        if (row.tr.length) {
          lx.font = `600 ${FS * 0.6}px ${FONT}`; lx.globalAlpha = alpha * 0.62;
          y += FS * 0.18 - FS * 1.2 + FS * 0.72;
          for (const l of row.tr) { lx.fillText(l, x0, y); y += FS * 0.72; }
        }
      }
      lx.restore();
    });
    // fade out at the top and bottom
    lx.setTransform(1, 0, 0, 1, 0, 0);
    lx.globalAlpha = 1; lx.globalCompositeOperation = "destination-in";
    const m = lx.createLinearGradient(0, 0, 0, H);
    m.addColorStop(0, "rgba(0,0,0,0)"); m.addColorStop(0.12, "#000"); m.addColorStop(0.8, "#000"); m.addColorStop(1, "rgba(0,0,0,0)");
    lx.fillStyle = m; lx.fillRect(0, 0, W, H);
    lx.globalCompositeOperation = "source-over";
    ctx.save(); ctx.globalCompositeOperation = "lighter";
    ctx.drawImage(lyrCanvas, lyr.x, lyr.y, lyr.w, lyr.h);
    ctx.restore();
  }

  // Artwork: rounded, with a soft shadow; a little beat bump, smaller while paused.
  function drawArtwork(song) {
    const s = artS * artScale, x = artCX - s / 2, y = artY + artS / 2 - s / 2, sc = pxScale();
    ctx.save();
    ctx.shadowColor = "rgba(0,0,0,0.4)"; ctx.shadowBlur = 18 * 1.6 * sc; ctx.shadowOffsetY = 18 * 0.7 * sc;
    roundRect(x, y, s, s, 18); ctx.fillStyle = "#000"; ctx.fill();
    ctx.restore();
    ctx.save(); roundRect(x, y, s, s, 18); ctx.clip();
    ctx.drawImage(song.image, x, y, s, s); ctx.restore();
  }

  // ---- Playback ----------------------------------------------------------------------------
  let index = 0, songTime = 0, clockT = 0, spin = 0, playing = !reduceMotion.matches, pulse = 0, artScale = 1;
  let visible = true, last = 0, raf = 0;
  const pauseBtn = document.getElementById("demo-pause"), nextBtn = document.getElementById("demo-next");
  const nowPlaying = document.getElementById("demo-now");
  function setSong(i) {
    index = (i + SONGS.length) % SONGS.length; songTime = 0; sinceTrack = 0;
    applyPagePalette(SONGS[index]);
    if (nowPlaying) nowPlaying.textContent = `${SONGS[index].name}, ${SONGS[index].genre}`;
  }
  function setPlaying(p) {
    playing = p;
    if (pauseBtn) { pauseBtn.textContent = p ? "Pause" : "Play"; pauseBtn.setAttribute("aria-pressed", String(!p)); }
    wake();
  }
  pauseBtn && pauseBtn.addEventListener("click", () => setPlaying(!playing));
  nextBtn && nextBtn.addEventListener("click", () => { setSong(index + 1); wake(); });

  function render(dt = 0) {
    const song = SONGS[index];
    const scale = canvas.width / SW;
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    // same order as the app: background, halo, clock, lyrics, player, artwork
    drawBackground(song, clockT);
    drawHalo(artCX, artY + artS / 2, artS, pulse, spin, song.halo);
    drawClock();
    drawLyrics(song, songTime, dt);
    drawPanel(song, songTime, playing);
    drawArtwork(song);
  }

  function frame(now) {
    raf = 0;
    const dt = last ? Math.min((now - last) / 1000, 0.1) : 1 / 60; last = now;
    const posing = updatePose(dt);
    const open = pose.lid > -40;
    if (open && visible) {
      if (playing) {
        songTime += dt; clockT += dt; spin += dt * 2 * Math.PI / 90;
        if (songTime >= SONGS[index].length) setSong(index + 1);
        pulse = updateBands(SONGS[index].beat, songTime, dt, true) / 1.4;
        stepHalo(dt);
      }
      artScale += ((playing ? 1 + 0.035 * pulse : 0.9) - artScale) * (1 - Math.exp(-dt / 0.12));
      render(dt);
    }
    if (visible && ((open && (playing || artScale > 0.901)) || posing)) wake();
    else last = 0;
  }
  function wake() { if (!raf) raf = requestAnimationFrame(frame); }

  // ---- The Mac model: pose follows the scroll --------------------------------------------
  // Closed and seen from above at the top, opens, turns all the way round, closes at the bottom.
  const KEYS = [
    // lid/rx/ry in degrees; s = size; ty = shift up/down as a share of the Mac's width
    { p: 0.0,  lid: -88, rx: -62, ry: -18, s: 0.8, ty: -0.3 },
    { p: 0.03, lid: -88, rx: -62, ry: -18, s: 0.8, ty: -0.3 },
    { p: 0.17, lid: 12,  rx: -10, ry: 0,   s: 1,   ty: 0 },
    { p: 0.38, lid: 12,  rx: -10, ry: 0,   s: 1,   ty: 0 },
    { p: 0.68, lid: 12,  rx: -10, ry: 360, s: 1,   ty: 0 },
    { p: 0.85, lid: 12,  rx: -10, ry: 360, s: 1,   ty: 0 },
    { p: 0.98, lid: -88, rx: -62, ry: 378, s: 0.8, ty: -0.3 },
    { p: 1.0,  lid: -88, rx: -62, ry: 378, s: 0.8, ty: -0.3 },
  ];
  const PARTS = ["lid", "rx", "ry", "s", "ty"];
  const smooth = (x) => x * x * (3 - 2 * x);
  function poseAt(p) {
    let i = 0; while (i < KEYS.length - 2 && p > KEYS[i + 1].p) i++;
    const a = KEYS[i], b = KEYS[i + 1], t = smooth(Math.min(1, Math.max(0, (p - a.p) / (b.p - a.p || 1))));
    const out = {};
    for (const key of PARTS) out[key] = a[key] + (b[key] - a[key]) * t;
    return out;
  }
  function targetProgress() {
    if (reduceMotion.matches) return 0.2;
    if (wide.matches) {
      const max = document.documentElement.scrollHeight - innerHeight;
      return max > 0 ? scrollY / max : 0;
    }
    // Phones and small screens: the Mac sits in the hero and only opens as you scroll.
    const r = stage.getBoundingClientRect();
    const q = Math.min(1, Math.max(0, (innerHeight * 0.95 - r.top) / (innerHeight * 0.55)));
    return 0.03 + q * 0.14;
  }
  const pose = poseAt(targetProgress());
  function updatePose(dt) {
    const want = poseAt(targetProgress());
    const k = reduceMotion.matches ? 1 : 1 - Math.exp(-dt / 0.12);
    let moving = false;
    for (const key of PARTS) {
      const d = want[key] - pose[key];
      if (Math.abs(d) > 0.001) moving = true;
      pose[key] += d * k;
    }
    mac.style.setProperty("--lid", pose.lid.toFixed(2) + "deg");
    mac.style.setProperty("--rx", pose.rx.toFixed(2) + "deg");
    mac.style.setProperty("--ry", pose.ry.toFixed(2) + "deg");
    mac.style.setProperty("--s", pose.s.toFixed(3));
    mac.style.setProperty("--ty", pose.ty.toFixed(3));
    return moving;
  }

  // ---- Size, visibility, start -------------------------------------------------------------
  function resize() {
    const w = canvas.getBoundingClientRect().width || 600;
    const px = Math.min(SW, Math.round(w * Math.min(devicePixelRatio || 1, 2)));
    if (canvas.width !== px) { canvas.width = px; canvas.height = Math.round(px * SH / SW); }
    wake();
  }
  new IntersectionObserver((e) => { visible = e[0].isIntersecting; wake(); }).observe(stage);
  document.addEventListener("visibilitychange", () => { visible = !document.hidden; wake(); });
  addEventListener("scroll", wake, { passive: true });
  addEventListener("resize", resize);
  reduceMotion.addEventListener("change", () => { setPlaying(!reduceMotion.matches); });

  setSong(0);
  setPlaying(playing);
  resize();
  // Warm up a second of music so the first frame (and the reduced-motion still) isn't empty.
  for (let i = 0; i < 60; i++) { songTime += 1 / 60; pulse = updateBands(SONGS[0].beat, songTime, 1 / 60, true) / 1.4; stepHalo(1 / 60); }
  if (!playing) { artScale = 0.9; render(); }
})();
