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
  const SONG_SECONDS = 10;                 // the app uses 6; longer here so the page isn't too busy
  const LYRIC_STRETCH = SONG_SECONDS / 6;

  // ---- Songs (from DemoPlaylist.swift) --------------------------------------------
  const beat = (o) => Object.assign({ kick: 0.9, snare: 0.35, hat: 0.12, hatsPerBeat: 2, pad: 0.05,
    bass: 0, guitar: 0, fourOnTheFloor: false }, o);
  const SONGS = [
    { name: "Neon Coastline", genre: "Synthwave", art: "sunset",
      lyrics: ["Chrome lights racing down the coast", "We drive until the night runs out"],
      beat: beat({ bpm: 118, snare: 0.4, pad: 0.07 }),
      colors: ["#f2546c", "#e548c8", "#ffd36e"], screen: "#1b0b3a" },
    { name: "Concrete Garden", genre: "Hip-hop", art: "garden",
      lyrics: ["Concrete blooming where the bassline hits", "Every block's alive when the rhythm sits"],
      beat: beat({ bpm: 90, kick: 1.1, snare: 0.45, hat: 0.1, hatsPerBeat: 4, pad: 0.02, bass: 0.55 }),
      colors: ["#2fa36b", "#e0b341", "#1f7a4d"], screen: "#0f2a1d" },
    { name: "Static Bloom", genre: "Rock", art: "bolt",
      lyrics: ["Turn it up until the windows shake", "Every chord's a promise we won't break"],
      beat: beat({ bpm: 150, kick: 1.0, snare: 0.6, hat: 0.18, pad: 0, guitar: 0.22 }),
      colors: ["#ff3b30", "#ffe24d", "#5e0b0f"], screen: "#120607" },
    { name: "Rain on Tuesday", genre: "Lo-fi", art: "rain",
      lyrics: ["Rain on the window, tea going cold", "Slow afternoons that never get old"],
      beat: beat({ bpm: 76, kick: 0.6, snare: 0.18, hat: 0.06, pad: 0.09 }),
      colors: ["#4e7c8c", "#9bb7b5", "#f4ebd0"], screen: "#1e3a52" },
    { name: "Luna de Agosto", genre: "Latin pop", art: "waves",
      lyrics: ["Bailamos bajo la luna llena", "El ritmo nos lleva hasta el amanecer"],
      beat: beat({ bpm: 96, kick: 1.0, snare: 0.42, hat: 0.1, pad: 0.05, bass: 0.35, fourOnTheFloor: true }),
      colors: ["#24a6a0", "#f0896a", "#ffe7b8"], screen: "#0e3b5c" },
    { name: "Golden Hour Heart", genre: "Pop", art: "heart",
      lyrics: ["Dancing in the gold of the afternoon", "Every heartbeat sings a brighter tune"],
      beat: beat({ bpm: 124, kick: 0.95, snare: 0.4, hat: 0.13, pad: 0.06, fourOnTheFloor: true }),
      colors: ["#e8326e", "#ffc46b", "#ff8fb1"], screen: "#3a0d22" },
  ];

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
  let loudest = 0.5;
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
      bands[i] = Math.max(0, e);
      frameMax = Math.max(frameMax, bands[i]);
    }
    // 0 = silent, 1 = loudest recently (like BeatMeter's bands)
    loudest = Math.max(frameMax, loudest * Math.exp(-dt / 3), 0.05);
    for (let i = 0; i < BANDS; i++) bands[i] = Math.min(1, bands[i] / loudest);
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
  // Positions from RootView.swift (expanded, lyrics on). Looks are approximate for now.
  const artS = Math.min(SW * 0.27, SH * 0.42), artCX = SW * 0.26, artY = SH * 0.31;
  const panel = { w: 300, h: 128, x: artCX - 150, y: artY + artS + SH * 0.04 };
  const lyr = { x: SW * 0.5, y: SH * 0.29, w: SW * 0.43, h: SH * 0.68 };
  const FONT = 'system-ui, -apple-system, "Archivo", sans-serif';
  const LYRIC_SIZE = Math.min(Math.max(SH * 0.036, 24), 46);

  function roundRect(x, y, w, h, r) { ctx.beginPath(); ctx.roundRect(x, y, w, h, r); }
  function drawBackground(song, t) {
    ctx.fillStyle = song.screen; ctx.fillRect(0, 0, SW, SH);
    // slow flowing colour from the artwork (a stand-in for the app's Flowing background)
    song.colors.forEach((c, i) => {
      const x = SW * (0.3 + 0.35 * Math.sin(t * 0.11 + i * 2.1)), y = SH * (0.5 + 0.3 * Math.cos(t * 0.09 + i * 1.7));
      const g = ctx.createRadialGradient(x, y, 0, x, y, SW * 0.45);
      g.addColorStop(0, c + "55"); g.addColorStop(1, c + "00");
      ctx.fillStyle = g; ctx.fillRect(0, 0, SW, SH);
    });
    ctx.fillStyle = "rgba(0,0,0,0.35)"; ctx.fillRect(0, 0, SW, SH);
  }
  function drawClock() {
    const now = new Date();
    const time = now.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
    const date = now.toLocaleDateString("en-GB", { weekday: "long", day: "numeric", month: "long" });
    ctx.textAlign = "center"; ctx.fillStyle = "rgba(255,255,255,0.92)";
    ctx.font = `600 26px ${FONT}`; ctx.fillText(date, SW / 2, SH * 0.07 + 26);
    ctx.font = `700 ${Math.round(SH * 0.12)}px ${FONT}`; ctx.fillText(time, SW / 2, SH * 0.07 + 30 + SH * 0.11);
    ctx.textAlign = "left";
  }
  function drawPanel(song, t, playing) {
    roundRect(panel.x, panel.y, panel.w, panel.h, 26);
    ctx.fillStyle = "rgba(255,255,255,0.13)"; ctx.fill();
    ctx.strokeStyle = "rgba(255,255,255,0.25)"; ctx.lineWidth = 1; ctx.stroke();
    ctx.fillStyle = "#fff"; ctx.font = `600 18px ${FONT}`; ctx.fillText(song.name, panel.x + 22, panel.y + 34);
    ctx.fillStyle = "rgba(255,255,255,0.65)"; ctx.font = `500 15px ${FONT}`; ctx.fillText(song.genre, panel.x + 22, panel.y + 56);
    const bx = panel.x + 22, bw = panel.w - 44, by = panel.y + 74, prog = Math.min(1, t / SONG_SECONDS);
    roundRect(bx, by, bw, 4, 2); ctx.fillStyle = "rgba(255,255,255,0.25)"; ctx.fill();
    roundRect(bx, by, bw * prog, 4, 2); ctx.fillStyle = "#fff"; ctx.fill();
    const cy = panel.y + 106, cx = panel.x + panel.w / 2;
    ctx.fillStyle = "#fff";
    const tri = (x, dir, s) => { ctx.beginPath(); ctx.moveTo(x, cy - s); ctx.lineTo(x + dir * s * 1.5, cy); ctx.lineTo(x, cy + s); ctx.closePath(); ctx.fill(); };
    tri(cx - 52, -1, 7); tri(cx - 63, -1, 7);
    tri(cx + 52, 1, 7); tri(cx + 63, 1, 7);
    if (playing) { ctx.fillRect(cx - 8, cy - 10, 5, 20); ctx.fillRect(cx + 3, cy - 10, 5, 20); }
    else tri(cx - 6, 1, 10);
  }
  function wrap(text, width) {
    const words = text.split(" "), lines = []; let line = "";
    for (const w of words) { const test = line ? line + " " + w : w;
      if (ctx.measureText(test).width > width && line) { lines.push(line); line = w; } else line = test; }
    lines.push(line); return lines;
  }
  function drawLyrics(song, t) {
    ctx.font = `700 ${LYRIC_SIZE}px ${FONT}`;
    const starts = [0.15 * LYRIC_STRETCH, 3.0 * LYRIC_STRETCH], lh = LYRIC_SIZE * 1.3;
    let y = lyr.y + lyr.h * 0.38;
    song.lyrics.forEach((text, li) => {
      const start = starts[li], end = li + 1 < starts.length ? starts[li + 1] : SONG_SECONDS;
      const active = t >= start && t < end, done = t >= end;
      const fill = active ? Math.min(1, (t - start) / ((end - start) * 0.75)) : done ? 1 : 0;
      const lines = wrap(text, lyr.w), total = text.length;
      let used = 0;
      for (const line of lines) {
        ctx.fillStyle = active ? "rgba(255,255,255,0.35)" : "rgba(255,255,255,0.22)";
        ctx.fillText(line, lyr.x, y);
        const shown = Math.max(0, Math.min(line.length, Math.round(fill * total) - used));
        if (shown > 0) { ctx.fillStyle = active ? "#fff" : "rgba(255,255,255,0.22)"; ctx.fillText(line.slice(0, shown), lyr.x, y); }
        used += line.length + 1; y += lh;
      }
      y += lh * 0.5;
    });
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

  function render() {
    const song = SONGS[index];
    const scale = canvas.width / SW;
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    drawBackground(song, clockT);
    drawHalo(artCX, artY + artS / 2, artS, pulse, spin, song.halo);
    drawClock();
    // artwork, with the app's little beat bump; shrinks a bit when paused
    const s = artS * artScale;
    ctx.save(); roundRect(artCX - s / 2, artY + artS / 2 - s / 2, s, s, 18); ctx.clip();
    ctx.drawImage(song.image, artCX - s / 2, artY + artS / 2 - s / 2, s, s); ctx.restore();
    drawPanel(song, songTime, playing);
    drawLyrics(song, songTime);
  }

  function frame(now) {
    raf = 0;
    const dt = last ? Math.min((now - last) / 1000, 0.1) : 1 / 60; last = now;
    const posing = updatePose(dt);
    const open = pose.lid > -40;
    if (open && visible) {
      if (playing) {
        songTime += dt; clockT += dt; spin += dt * 2 * Math.PI / 90;
        if (songTime >= SONG_SECONDS) setSong(index + 1);
        pulse = updateBands(SONGS[index].beat, songTime, dt, true) / 1.4;
        stepHalo(dt);
      }
      artScale += ((playing ? 1 + 0.035 * pulse : 0.9) - artScale) * (1 - Math.exp(-dt / 0.12));
      render();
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
