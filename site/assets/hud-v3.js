// HUD background, draft 3 ("Instruments"): a round scope with a Kepler orbit, a
// panel of its live figures, a small Lorenz scope and a strip chart of r(t).
//
// House rules, same as the tutor's: every number shown is computed here, live,
// from the stated equation, except one recorded value under the strip chart,
// shown with the file it comes from (web/src/hud.test.ts checks it). Nothing is random: the orbit
// is velocity Verlet (as in case-odeint), the Lorenz trace is RK4 (unit 24), and
// the state depends only on the frame count, so a still frame is reproducible.
//
// Legibility: the cluster is placed (and scaled) where it overlaps the least
// content, and it is knocked back to KNOCK_KEEP of its strength behind every
// block of text, figure and table (the same rule as draft 2).
// Colours are the site's tokens (web/src/styles.css) and follow the light/dark toggle.
(() => {
  "use strict";
  if (window.__jtHud) return;
  window.__jtHud = true;

  // ---- settings --------------------------------------------------------------
  const FPS = 30;
  const KNOCK_KEEP = 0.22; // share of the HUD left visible behind text/figures
  const CONTENT = "main h1, main h2, main h3, main h4, main h5, main p, main li, main pre, main table, " +
    "main figure, main img, main svg, main blockquote, main dl, main .callout, main button, main input, " +
    "main select, main textarea, .quarto-title-block, .page-intro, .nav-footer, " +
    "#TOC li, #TOC h2, #quarto-sidebar li, #quarto-sidebar .sidebar-title, #quarto-margin-sidebar li, " +
    "#quarto-margin-sidebar h2, .sidebar .quarto-alternate-formats, .sidebar .toc-actions";
  const PANELS = "main div, main section, main article, main aside, main a, main details";
  const KEPLER_PER_FRAME = 2, LORENZ_PER_FRAME = 3, TRAIL = 700, LTRAIL = 900, STRIP = 560;

  // ---- canvas ----------------------------------------------------------------
  const canvas = document.createElement("canvas");
  canvas.className = "jt-hud";
  canvas.setAttribute("aria-hidden", "true");
  document.body.prepend(canvas);
  const bg = canvas.getContext("2d");
  let ctx = bg; // the drawing target: the background canvas, or the hero slot's canvas
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
  const params = new URLSearchParams(location.search);
  const frozen = params.has("hudt") ? parseFloat(params.get("hudt")) || 0 : null; // test hook: still frame at t seconds
  let W = 0, H = 0, dpr = 1, raf = 0, last = 0, pal = {};

  function hexToRgb(s, fb) {
    const m = /^#?([0-9a-f]{6})$/i.exec((s || "").trim());
    if (!m) return fb;
    const n = parseInt(m[1], 16);
    return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
  }
  function readPalette() {
    const cs = getComputedStyle(document.body);
    const dark = document.body.classList.contains("quarto-dark");
    const tok = (n, d, l) => hexToRgb(cs.getPropertyValue(n), dark ? d : l);
    pal = {
      dark,
      I: tok("--jt-ink", [236, 231, 243], [31, 27, 38]),
      M: tok("--jt-muted", [157, 149, 171], [119, 111, 130]),
      R: tok("--jt-rule-strong", [61, 54, 73], [207, 198, 181]),
      B: tok("--jt-blue", [138, 162, 245], [54, 87, 200]),
      G: tok("--jt-green", [108, 195, 91], [47, 125, 34]),
      P: tok("--jt-purple", [192, 138, 224], [138, 79, 174]),
      k: dark ? 0.9 : 0.75,
    };
  }
  const rgba = (c, a) => `rgba(${c[0]},${c[1]},${c[2]},${Math.max(0, Math.min(1, a * pal.k))})`;
  const MONO = '"JetBrains Mono", ui-monospace, monospace';
  const font = (px, w = 500) => { ctx.font = `${w} ${px}px ${MONO}`; };
  function line(x0, y0, x1, y1) { ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x1, y1); ctx.stroke(); }
  function dot(x, y, r) { ctx.beginPath(); ctx.arc(x, y, r, 0, Math.PI * 2); ctx.fill(); }

  // ---- the two systems ---------------------------------------------------------
  // Kepler: e = 0.5, a = 1, GM = 1, start at perihelion. Velocity Verlet with a
  // step that shrinks near the sun, h = 0.02 r^1.5.
  let K, L, frames = 0;
  function reset() {
    const e = 0.5, x = 1 - e, vy = Math.sqrt((1 + e) / (1 - e));
    K = { x, y: 0, vx: 0, vy, ax: -1 / (x * x), ay: 0, t: 0, n: 0, h: 0, E: 0,
      E0: 0.5 * vy * vy - 1 / x, drift: 0, tr: [], rh: [] };
    L = { u: [1, 0, 0], t: 0, flips: 0, tr: [] };
    frames = 0;
  }
  function keplerStep() {
    const s = K, h = 0.02 * Math.pow(Math.hypot(s.x, s.y), 1.5);
    s.vx += h / 2 * s.ax; s.vy += h / 2 * s.ay; s.x += h * s.vx; s.y += h * s.vy;
    const r3 = Math.pow(s.x * s.x + s.y * s.y, 1.5); s.ax = -s.x / r3; s.ay = -s.y / r3;
    s.vx += h / 2 * s.ax; s.vy += h / 2 * s.ay; s.t += h; s.h = h; s.n++;
    s.E = 0.5 * (s.vx * s.vx + s.vy * s.vy) - 1 / Math.hypot(s.x, s.y);
    s.drift = Math.abs(s.E - s.E0) / Math.abs(s.E0);
    s.tr.push([s.x, s.y]); if (s.tr.length > TRAIL) s.tr.shift();
    s.rh.push(Math.hypot(s.x, s.y)); if (s.rh.length > STRIP) s.rh.shift();
  }
  // Lorenz: sigma 10, rho 28, beta 8/3, RK4 with dt = 0.01.
  const lorenz = ([x, y, z]) => [10 * (y - x), x * (28 - z) - y, x * y - 8 / 3 * z];
  function lorenzStep() {
    const h = 0.01, u = L.u, add = (a, b, k) => a.map((v, i) => v + k * b[i]);
    const k1 = lorenz(u), k2 = lorenz(add(u, k1, h / 2)), k3 = lorenz(add(u, k2, h / 2)), k4 = lorenz(add(u, k3, h));
    const nu = u.map((v, i) => v + h / 6 * (k1[i] + 2 * k2[i] + 2 * k3[i] + k4[i]));
    if (L.t > 1 && Math.sign(nu[0]) !== Math.sign(u[0])) L.flips++;
    L.u = nu; L.t += h; L.tr.push(nu); if (L.tr.length > LTRAIL) L.tr.shift();
  }
  function advance(n) {
    for (let f = 0; f < n; f++) {
      for (let i = 0; i < KEPLER_PER_FRAME; i++) keplerStep();
      for (let i = 0; i < LORENZ_PER_FRAME; i++) lorenzStep();
      frames++;
    }
  }

  // ---- content rects: where the HUD must stay quiet ---------------------------
  let rects = [], rectsDirty = true, lastRectScan = 0;
  function solid(cs) {
    const m = cs.backgroundColor.match(/[\d.]+/g);
    return (m && (m.length < 4 || +m[3] > 0.3)) || cs.backgroundImage !== "none" || parseFloat(cs.borderTopWidth) > 0;
  }
  function scanRects(now) {
    rects = [];
    const add = (b) => {
      if (b.width < 2 || b.height < 2 || b.bottom < 0 || b.top > H || b.right < 0 || b.left > W) return;
      rects.push([b.left - 10, b.top - 6, b.width + 20, b.height + 12]);
    };
    for (const el of document.querySelectorAll(CONTENT)) { add(el.getBoundingClientRect()); if (rects.length > 500) break; }
    for (const el of document.querySelectorAll(PANELS)) {
      const b = el.getBoundingClientRect();
      if (b.width < 60 || b.height < 30 || b.bottom < 0 || b.top > H) continue;
      if (solid(getComputedStyle(el))) add(b);
      if (rects.length > 800) break;
    }
    rectsDirty = false; lastRectScan = now;
    choosePlace(!place);
  }
  function overlap(x, y, w, h) {
    let a = 0;
    for (const [rx, ry, rw, rh] of rects) {
      const ox = Math.min(x + w, rx + rw) - Math.max(x, rx), oy = Math.min(y + h, ry + rh) - Math.max(y, ry);
      if (ox > 0 && oy > 0) a += ox * oy;
    }
    return a;
  }
  function knockout() {
    if (!rects.length) return;
    const p = new Path2D();
    for (const [x, y, w, h] of rects) p.rect(x, y, w, h);
    ctx.save();
    ctx.globalCompositeOperation = "destination-out";
    ctx.filter = "blur(6px)";
    ctx.fillStyle = `rgba(0,0,0,${1 - KNOCK_KEEP})`;
    ctx.fill(p);
    ctx.restore();
  }

  // ---- layout ----------------------------------------------------------------
  // The cluster is laid out once, at natural size, from its own origin: the scope,
  // the figure panel with the Lorenz scope under it, the strip chart below. It is
  // then placed (moved and scaled) where it covers the least content: side by
  // side ("full"), stacked in a side margin ("col"), or, when nothing with text
  // fits, the scope alone ("mini"). Phones get
  // the mini scope in the bottom-right corner.
  const NAT = (() => {
    const CW = 600, R = 175, X = R + 12, Y = R + 12, px = X + R + 34, pw = CW - px, lr = 70, ly = 200 + lr;
    const sy = Math.max(Y + R + 70, ly + lr + 64); // below both captions
    return { CW, CH: sy + 76, X, Y, R, px, pw, pt: 0, lx: px + pw / 2, ly, lr, strip: { x0: 0, x1: CW, y0: sy, y1: sy + 50 } };
  })();
  // a narrow column for side margins: scope, figures, Lorenz scope, stacked
  const COL = (() => {
    const R = NAT.R, X = R + 12, Y = R + 12, pt = 2 * R + 84, lr = 70, ly = pt + 190 + lr;
    return { CW: 2 * R + 24, CH: ly + lr + 56, X, Y, R, px: 12, pw: 2 * R, pt, lx: X, ly, lr, strip: null };
  })();
  const MINI = { CW: 2 * NAT.R + 24, CH: 2 * NAT.R + 24, X: NAT.X, Y: NAT.Y, R: NAT.R };
  const GEOM = { full: NAT, col: COL, mini: MINI };
  let place = null;
  function candidates() {
    if (W < 760) { const s = 0.36; return [{ mode: "mini", s, x: W - 16 - MINI.CW * s, y: H - 20 - MINI.CH * s }]; }
    const out = [];
    // layouts with text stay at 85% or more, so the 11 px figures never drop below ~9 px
    for (const [mode, d, w, scales] of [["full", NAT, 1, [1, 0.85]], ["col", COL, 0.9, [1, 0.85]],
      ["mini", MINI, 0.4, [1, 0.85, 0.7, 0.55, 0.45, 0.36]]]) {
      const sMax = Math.min(1, (H - 112) / d.CH, (W * 0.5) / d.CW);
      for (const s of scales) {
        if (s > sMax + 1e-9) continue;
        const w0 = d.CW * s, h0 = d.CH * s;
        for (const x of [W - 24 - w0, 24]) for (const y of [92, H - 20 - h0]) {
          const frac = overlap(x, y, w0, h0) / (w0 * h0);
          out.push({ mode, s, x, y, frac, score: frac - 0.25 * s * w });
        }
      }
    }
    return out;
  }
  // force: on resize. Otherwise move only when the current place got crowded
  // (content scrolled under it) and a clearly better one exists, so it never jitters.
  function choosePlace(force) {
    const c = candidates(); if (!c.length) return;
    const best = c.reduce((a, b) => (b.score < a.score ? b : a));
    if (force || !place || W < 760) { place = best; return; }
    const cur = c.find((k) => k.mode === place.mode && k.s === place.s && k.x === place.x && k.y === place.y);
    if (!cur || (cur.frac > 0.25 && best.score < cur.score - 0.1)) place = best;
  }

  function resize() {
    dpr = Math.min(window.devicePixelRatio || 1, 2);
    W = window.innerWidth; H = window.innerHeight;
    canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
    canvas.style.width = W + "px"; canvas.style.height = H + "px";
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    rectsDirty = true; place = null;
  }

  // ---- drawing ----------------------------------------------------------------
  function scope(X, Y, R, ticks) {
    ctx.lineWidth = 1;
    ctx.strokeStyle = rgba(pal.M, 0.55); ctx.beginPath(); ctx.arc(X, Y, R, 0, Math.PI * 2); ctx.stroke();
    ctx.strokeStyle = rgba(pal.R, 0.9); ctx.beginPath(); ctx.arc(X, Y, R * 0.5, 0, Math.PI * 2); ctx.stroke();
    line(X - R, Y, X + R, Y); line(X, Y - R, X, Y + R);
    for (let i = 0; i < ticks; i++) {
      const a = i / ticks * Math.PI * 2, big = i % 6 === 0, k = big ? 8 : 4;
      ctx.strokeStyle = rgba(pal.M, big ? 0.75 : 0.35);
      line(X + Math.cos(a) * R, Y + Math.sin(a) * R, X + Math.cos(a) * (R + k), Y + Math.sin(a) * (R + k));
    }
  }
  function caption(x, y, title, sub) {
    ctx.textAlign = "left"; ctx.textBaseline = "alphabetic";
    font(10.5, 600); ctx.fillStyle = rgba(pal.I, 0.8); ctx.fillText(title, x, y);
    font(10, 400); ctx.fillStyle = rgba(pal.M, 0.95); ctx.fillText(sub, x, y + 15);
  }
  function keplerScope(t) {
    const { X, Y, R } = GEOM[place.mode], S = R * 0.9, m = (x, y) => [X + (x + 0.5) * S, Y - y * S];
    const mini = place.mode === "mini";
    scope(X, Y, R, mini ? 36 : 72);
    ctx.save(); ctx.beginPath(); ctx.arc(X, Y, R - 1, 0, Math.PI * 2); ctx.clip();
    // exact ellipse, dashed: x = -0.5 + cos th, y = (sqrt 3 / 2) sin th
    ctx.setLineDash([2, 5]); ctx.strokeStyle = rgba(pal.M, 0.45); ctx.beginPath();
    for (let i = 0; i <= 120; i++) { const th = i / 120 * Math.PI * 2, [x, y] = m(-0.5 + Math.cos(th), 0.8660254 * Math.sin(th)); i ? ctx.lineTo(x, y) : ctx.moveTo(x, y); }
    ctx.stroke(); ctx.setLineDash([]);
    const tr = K.tr; ctx.lineWidth = 1.5;
    for (let i = 1; i < tr.length; i++) {
      const [ax, ay] = m(tr[i - 1][0], tr[i - 1][1]), [bx, by] = m(tr[i][0], tr[i][1]);
      ctx.strokeStyle = rgba(pal.B, 0.08 + 0.8 * i / tr.length); line(ax, ay, bx, by);
    }
    ctx.lineWidth = 1;
    const [sx, sy] = m(0, 0), [px, py] = m(K.x, K.y);
    ctx.fillStyle = rgba(pal.I, 0.85); dot(sx, sy, 3.5);
    ctx.strokeStyle = rgba(pal.I, 0.3); line(sx, sy, px, py);
    ctx.strokeStyle = rgba(pal.B, 0.9); line(px, py, px + K.vx * 0.22 * S, py - K.vy * 0.22 * S);
    ctx.fillStyle = rgba(pal.B, 1); dot(px, py, 4);
    ctx.strokeStyle = rgba(pal.B, 0.45); ctx.beginPath(); ctx.arc(px, py, 9, 0, Math.PI * 2); ctx.stroke();
    if (!mini) {
      const a = (t * 0.36) % (Math.PI * 2);
      ctx.strokeStyle = rgba(pal.I, 0.14); line(X, Y, X + Math.cos(a) * R, Y + Math.sin(a) * R);
    }
    ctx.restore();
    if (!mini) caption(X - R, Y + R + 30, "KEPLER ORBIT · velocity Verlet, e = 0.5, a = 1", "case-odeint · step h = 0.02 r^1.5 · computed in your browser");
  }
  let shown = null, shownAt = -1;
  function panel() {
    const { px, pw, pt: top } = GEOM[place.mode];
    if (frames - shownAt >= 3 || !shown) { // ~10 updates a second, so the digits can be read
      const r = Math.hypot(K.x, K.y), v = Math.hypot(K.vx, K.vy);
      shown = [["t", K.t.toFixed(3)], ["r", r.toFixed(4)], ["|v|", v.toFixed(4)], ["h", K.h.toFixed(5)],
        ["steps", String(K.n)], ["E", K.E.toFixed(6)], ["|ΔE/E₀|", K.drift.toExponential(2)]];
      shownAt = frames;
    }
    font(10.5, 600); ctx.textAlign = "left"; ctx.textBaseline = "alphabetic";
    ctx.fillStyle = rgba(pal.M, 0.95); ctx.fillText("KEPLER · LIVE", px, top + 10);
    shown.forEach(([l, val], i) => {
      const y = top + 36 + i * 21;
      font(11, 400); ctx.textAlign = "left"; ctx.fillStyle = rgba(pal.M, 1); ctx.fillText(l, px, y);
      font(11, 500); ctx.textAlign = "right"; ctx.fillStyle = rgba(i === 6 ? pal.G : pal.I, 0.95); ctx.fillText(val, px + pw, y);
      ctx.strokeStyle = rgba(pal.R, 0.8); line(px, y + 7, px + pw, y + 7);
    });
    ctx.textAlign = "left";
  }
  function lorenzScope() {
    const { lx, ly, lr } = GEOM[place.mode], S = lr / 30, mp = (u) => [lx + u[0] * S, ly - (u[2] - 25) * S];
    scope(lx, ly, lr, 48);
    ctx.save(); ctx.beginPath(); ctx.arc(lx, ly, lr - 1, 0, Math.PI * 2); ctx.clip();
    const tr = L.tr;
    for (let i = 1; i < tr.length; i++) {
      const [ax, ay] = mp(tr[i - 1]), [bx, by] = mp(tr[i]);
      ctx.strokeStyle = rgba(pal.P, 0.04 + 0.85 * Math.pow(i / tr.length, 2)); line(ax, ay, bx, by);
    }
    ctx.restore();
    caption(lx - lr, ly + lr + 26, "LORENZ · RK4, dt = 0.01", `unit 24 · lobe switches ${L.flips}`);
  }
  function strip() {
    const s = GEOM[place.mode].strip; if (!s) return;
    ctx.strokeStyle = rgba(pal.R, 0.9); ctx.lineWidth = 1; ctx.strokeRect(s.x0, s.y0, s.x1 - s.x0, s.y1 - s.y0);
    font(10, 400); ctx.textAlign = "left"; ctx.fillStyle = rgba(pal.M, 0.95);
    ctx.fillText(`r(t) · last ${K.rh.length} steps`, s.x0, s.y0 - 7);
    ctx.strokeStyle = rgba(pal.B, 0.8); ctx.beginPath();
    K.rh.forEach((r, i) => { const x = s.x0 + i / STRIP * (s.x1 - s.x0), y = s.y1 - (r - 0.4) / 1.2 * (s.y1 - s.y0); i ? ctx.lineTo(x, y) : ctx.moveTo(x, y); });
    ctx.stroke();
    font(10, 400); ctx.fillStyle = rgba(pal.M, 0.95); ctx.textAlign = "right";
    ctx.fillText(RECORDED, s.x1, s.y1 + 18); ctx.textAlign = "left";
  }
  // Recorded, not computed: the fitted convergence order from the odeint case's report.
  const RECORDED = "recorded: conv_order 5.18 · odeint/case/report_fixtures.toml";

  // ---- hero slot ---------------------------------------------------------------
  // The homepage hero has a slot (.jt-hud-slot, shown by CSS only when body has
  // jt-hud-v3 and the window is wide). When it is there, the full cluster is drawn
  // into it, beside the headline and at full strength, and the background stays empty.
  let sc = null;
  function slotEl() { const el = document.querySelector(".jt-hud-slot"); return el && el.clientWidth >= 480 ? el : null; }
  function drawSlot(el, t) {
    if (!sc || sc.parentNode !== el) { sc = document.createElement("canvas"); sc.setAttribute("aria-hidden", "true"); el.appendChild(sc); }
    const w = el.clientWidth, h = el.clientHeight, cw = Math.round(w * dpr), ch = Math.round(h * dpr);
    if (sc.width !== cw || sc.height !== ch) { sc.width = cw; sc.height = ch; }
    const s = Math.min(1, w / NAT.CW, h / NAT.CH), saved = place;
    place = { mode: "full", s, x: (w - NAT.CW * s) / 2, y: (h - NAT.CH * s) / 2 };
    ctx = sc.getContext("2d");
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0); ctx.clearRect(0, 0, w, h);
    ctx.save(); ctx.translate(place.x, place.y); ctx.scale(s, s);
    keplerScope(t); panel(); lorenzScope(); strip();
    ctx.restore();
    ctx = bg; place = saved;
  }

  // ---- frame -------------------------------------------------------------------
  function frame(now) {
    if (W !== window.innerWidth || H !== window.innerHeight) resize();
    if (!W || !H) return;
    if (rectsDirty || now - lastRectScan > 1000) scanRects(now);
    ctx.clearRect(0, 0, W, H);
    const t = frames / FPS;
    const el = slotEl();
    if (el) { drawSlot(el, t); return; }
    if (!place) choosePlace(true);
    ctx.save(); ctx.translate(place.x, place.y); ctx.scale(place.s, place.s);
    keplerScope(t);
    if (place.mode !== "mini") { panel(); lorenzScope(); strip(); }
    ctx.restore();
    knockout();
  }
  function loop(now) {
    raf = requestAnimationFrame(loop);
    if (now - last < 1000 / FPS - 1) return;
    last = now; advance(1); frame(now);
  }
  const still = () => frozen != null || reduce.matches;
  function start() {
    cancelAnimationFrame(raf); last = 0;
    if (still()) {
      if (frames === 0) advance(Math.round((frozen != null ? frozen : 12) * FPS)); // reduced motion: 12 s in, a full trail
      frame(performance.now());
    } else raf = requestAnimationFrame(loop);
  }

  window.__jtHudDebug = () => ({ place, frames, rects: rects.length, W, H }); // for tests
  document.body.classList.add("jt-hud-v3"); // shows the hero slot (web/src/styles.css)
  reset(); readPalette(); resize(); start();
  window.addEventListener("resize", () => { resize(); if (still()) start(); });
  window.addEventListener("scroll", () => { rectsDirty = true; if (still()) start(); }, { passive: true });
  document.addEventListener("visibilitychange", () => { if (document.hidden) cancelAnimationFrame(raf); else start(); });
  reduce.addEventListener?.("change", start);
  new MutationObserver(() => { readPalette(); if (still()) start(); })
    .observe(document.body, { attributes: true, attributeFilter: ["class"] });
  let redrawT = 0;
  const redrawSoon = () => { rectsDirty = true; if (!still() && W > 0) return; clearTimeout(redrawT); redrawT = setTimeout(start, 150); };
  new MutationObserver(redrawSoon).observe(document.body, { childList: true, subtree: true });
  if (window.ResizeObserver) new ResizeObserver(redrawSoon).observe(document.body);
})();
