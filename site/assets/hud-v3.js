// HUD, draft 3 ("Instruments"): a round scope, a panel of live figures, a small
// Lorenz scope and a strip chart. On the homepage it is an experiment beside the
// headline: one Kepler orbit integrated by velocity Verlet, RK4 and forward
// Euler at the same fixed step, each with its energy error, under real HTML
// controls (methods, step h, eccentricity e, pause, speed, restart). On a unit or
// case page the scope shows that page's system instead (systemFor below), and
// every caption is a link to the page where the learner writes that code.
//
// House rules, same as the tutor's: every number shown is computed here, live,
// from the stated equation, except one recorded value under the strip chart,
// shown with the file it comes from (web/src/hud.test.ts checks it). Nothing is
// random, and the state follows the frame count, so a still frame is reproducible.
//
// Legibility: away from the homepage hero, the cluster is placed (and scaled)
// where it overlaps the least content and is knocked back to KNOCK_KEEP of its
// strength behind text, figures and tables (the same rule as draft 2).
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
  const REPO = "https://github.com/AdamEzzat1/julia-tutor/blob/main/";
  // Recorded, not computed: the fitted convergence order from the odeint case's report.
  const RECORDED = "recorded: conv_order 5.18 · odeint/case/report_fixtures.toml";
  const RECORDED_HREF = REPO + "projects/odeint/case/report_fixtures.toml";
  const unitHref = (id) => `course.html?unit=${id}`;
  const H_STEPS = [0.002, 0.005, 0.01, 0.02, 0.05];
  const SPEEDS = [0.5, 1, 2, 4];
  const SIM_PER_FRAME = 0.05; // orbit time per frame at speed 1 (one orbit, 2π, in about 4 s)
  const METHODS = [
    // evals: force evaluations per step, the cost the odeint case compares
    { id: "verlet", label: "Verlet", col: "B", dash: [], evals: 1 },
    { id: "rk4", label: "RK4", col: "I", dash: [7, 4], evals: 4 },
    { id: "euler", label: "Euler", col: "Rd", dash: [2, 3], evals: 1 },
  ];
  const TRAIL = 600, STRIP = 560;

  // Settings the reader chose, kept per browser.
  const KEY = "jt-hud-v3";
  const settings = { on: { verlet: true, rk4: true, euler: true }, hi: 2, e: 0.5, speed: 1, paused: null };
  try { Object.assign(settings, JSON.parse(localStorage.getItem(KEY) || "{}")); } catch { /* storage blocked */ }
  if (!(settings.hi >= 0 && settings.hi < H_STEPS.length)) settings.hi = 2;
  if (!(settings.e >= 0 && settings.e <= 0.9)) settings.e = 0.5;
  if (!SPEEDS.includes(settings.speed)) settings.speed = 1;
  const save = () => { try { localStorage.setItem(KEY, JSON.stringify(settings)); } catch { /* session only */ } };
  // A link can set the experiment, e.g. ?hud=v3&h=0.05&e=0.9 (a teacher's "watch Euler spiral out").
  // These win over the stored settings for this visit; they are saved only once the reader changes something.
  const linkParams = new URLSearchParams(location.search);
  if (linkParams.has("h")) { const i = H_STEPS.indexOf(parseFloat(linkParams.get("h"))); if (i >= 0) settings.hi = i; }
  if (linkParams.has("e")) { const e = Math.round(parseFloat(linkParams.get("e")) * 10) / 10; if (e >= 0 && e <= 0.9) settings.e = e; }
  if (linkParams.has("speed")) { const v = parseFloat(linkParams.get("speed")); if (SPEEDS.includes(v)) settings.speed = v; }
  // Predict first: one question before the first run, answered after ten orbits. The guess stays in this browser.
  const TEN_ORBITS = 10 * 2 * Math.PI; // period 2π·sqrt(a³/GM) with a = 1, GM = 1 (Kepler's third law)
  if (!["verlet", "rk4", "euler", "skip"].includes(settings.guess)) settings.guess = null;

  // ---- canvas ----------------------------------------------------------------
  const canvas = document.createElement("canvas");
  canvas.className = "jt-hud";
  canvas.setAttribute("aria-hidden", "true");
  document.body.prepend(canvas);
  const bg = canvas.getContext("2d");
  let ctx = bg; // the drawing target: the background canvas, or the hero stage's canvas
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
  const params = new URLSearchParams(location.search);
  const frozen = params.has("hudt") ? parseFloat(params.get("hudt")) || 0 : null; // test hook: still frame at t seconds
  let paused = settings.paused == null ? reduce.matches : settings.paused;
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
      Rd: tok("--jt-red", [236, 116, 104], [184, 53, 45]),
      k: dark ? 0.9 : 0.75,
    };
  }
  const rgba = (c, a) => `rgba(${c[0]},${c[1]},${c[2]},${Math.max(0, Math.min(1, a * pal.k))})`;
  const MONO = '"JetBrains Mono", ui-monospace, monospace';
  const font = (px, w = 500) => { ctx.font = `${w} ${px}px ${MONO}`; };
  function line(x0, y0, x1, y1) { ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x1, y1); ctx.stroke(); }
  function dot(x, y, r) { ctx.beginPath(); ctx.arc(x, y, r, 0, Math.PI * 2); ctx.fill(); }
  const sup = (k) => "₀₁₂₃₄₅₆₇₈₉"[k];

  // ---- Kepler experiment: GM = 1, a = 1, start at perihelion ---------------------
  // Fixed step h for every method, so they are compared at equal h.
  const acc = (x, y) => { const r3 = Math.pow(x * x + y * y, 1.5); return [-x / r3, -y / r3]; };
  let KX;
  function keplerReset() {
    const e = settings.e, h = H_STEPS[settings.hi], x = 1 - e, vy = Math.sqrt((1 + e) / (1 - e));
    KX = { e, h, t: 0, acc: 0, E0: 0.5 * vy * vy - 1 / x, sims: {} };
    for (const m of METHODS) {
      const [ax, ay] = acc(x, 0);
      KX.sims[m.id] = { x, y: 0, vx: 0, vy, ax, ay, drift: 0, status: "", tr: [], dh: [] };
    }
  }
  const STEP = {
    verlet(s, h) { // kick-drift-kick, one force evaluation
      s.vx += h / 2 * s.ax; s.vy += h / 2 * s.ay; s.x += h * s.vx; s.y += h * s.vy;
      [s.ax, s.ay] = acc(s.x, s.y); s.vx += h / 2 * s.ax; s.vy += h / 2 * s.ay;
    },
    rk4(s, h) { // classical RK4 on (x, y, vx, vy)
      const f = (u) => { const [ax, ay] = acc(u[0], u[1]); return [u[2], u[3], ax, ay]; };
      const add = (u, k, c) => u.map((v, i) => v + c * k[i]);
      const u = [s.x, s.y, s.vx, s.vy];
      const k1 = f(u), k2 = f(add(u, k1, h / 2)), k3 = f(add(u, k2, h / 2)), k4 = f(add(u, k3, h));
      [s.x, s.y, s.vx, s.vy] = u.map((v, i) => v + h / 6 * (k1[i] + 2 * k2[i] + 2 * k3[i] + k4[i]));
    },
    euler(s, h) { // forward Euler: position and velocity from the old state
      const [ax, ay] = acc(s.x, s.y);
      s.x += h * s.vx; s.y += h * s.vy; s.vx += h * ax; s.vy += h * ay;
    },
  };
  function keplerFrame(speed) {
    KX.acc += SIM_PER_FRAME * speed;
    for (let n = 0; KX.acc >= KX.h && n < 400; n++) {
      KX.acc -= KX.h; KX.t += KX.h;
      for (const m of METHODS) {
        const s = KX.sims[m.id]; if (s.status) continue;
        STEP[m.id](s, KX.h);
        const r = Math.hypot(s.x, s.y), E = 0.5 * (s.vx * s.vx + s.vy * s.vy) - 1 / r;
        s.drift = Math.abs(E - KX.E0) / Math.abs(KX.E0);
        if (!Number.isFinite(E) || r < 1e-3) s.status = "diverged";
        else if (E >= 0) s.status = "escaped (E ≥ 0)";
        if (s.status) s.failT = KX.t;
      }
    }
    for (const m of METHODS) {
      const s = KX.sims[m.id];
      if (!s.status) { s.tr.push([s.x, s.y]); if (s.tr.length > TRAIL) s.tr.shift(); }
      s.dh.push(Math.log10(Math.max(s.drift, 1e-16))); if (s.dh.length > STRIP) s.dh.shift();
    }
  }

  // ---- Lorenz: sigma 10, rho 28, beta 8/3, RK4 with dt = 0.01 ----------------------
  const lorenz = ([x, y, z]) => [10 * (y - x), x * (28 - z) - y, x * y - 8 / 3 * z];
  let L;
  function lorenzReset() { L = { u: [1, 0, 0], t: 0, flips: 0, tr: [], xs: [], acc: 0 }; }
  function lorenzStep() {
    const h = 0.01, u = L.u, add = (a, b, k) => a.map((v, i) => v + k * b[i]);
    const k1 = lorenz(u), k2 = lorenz(add(u, k1, h / 2)), k3 = lorenz(add(u, k2, h / 2)), k4 = lorenz(add(u, k3, h));
    const nu = u.map((v, i) => v + h / 6 * (k1[i] + 2 * k2[i] + 2 * k3[i] + k4[i]));
    if (L.t > 1 && Math.sign(nu[0]) !== Math.sign(u[0])) L.flips++;
    L.u = nu; L.t += h; L.tr.push(nu); if (L.tr.length > 900) L.tr.shift();
  }
  function lorenzFrame(speed) {
    L.acc += 3 * speed;
    while (L.acc >= 1) { lorenzStep(); L.acc -= 1; }
    L.xs.push(L.u[0]); if (L.xs.length > STRIP) L.xs.shift();
  }

  // ---- the page's system ---------------------------------------------------------
  // Newton on f(x) = x² − 2 from x₀ = 1 (unit 25).
  const NEWTON = [1]; for (let i = 0; i < 5; i++) { const x = NEWTON[i]; NEWTON.push(x - (x * x - 2) / (2 * x)); }
  // RK4 on y' = y over [0, 1], error at h = 1/4 … 1/128, least-squares slope (unit 31).
  const CONV = (() => {
    const pts = [];
    for (let k = 2; k <= 7; k++) {
      const n = 1 << k, h = 1 / n; let y = 1;
      for (let i = 0; i < n; i++) { const k1 = y, k2 = y + h / 2 * k1, k3 = y + h / 2 * k2, k4 = y + h * k3; y += h / 6 * (k1 + 2 * k2 + 2 * k3 + k4); }
      pts.push([Math.log10(h), Math.log10(Math.abs(y - Math.E))]);
    }
    const mx = pts.reduce((a, p) => a + p[0], 0) / pts.length, my = pts.reduce((a, p) => a + p[1], 0) / pts.length;
    const slope = pts.reduce((a, p) => a + (p[0] - mx) * (p[1] - my), 0) / pts.reduce((a, p) => a + (p[0] - mx) ** 2, 0);
    return { pts, mx, my, slope };
  })();
  // 2-D Poisson, 5-point stencil, n = 8: the sparsity pattern of the 64 × 64 matrix (unit 33).
  const SPY = (() => {
    const n = 8, N = n * n, nz = [];
    for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) {
      const r = i * n + j; nz.push([r, r]);
      if (j > 0) nz.push([r, r - 1]); if (j < n - 1) nz.push([r, r + 1]);
      if (i > 0) nz.push([r, r - n]); if (i < n - 1) nz.push([r, r + n]);
    }
    return { n, N, nz };
  })();
  let tPage = 0; // seconds of animation for the page systems (advances with speed)

  function systemFor() {
    const page = location.pathname.split("/").pop() || "index.html", u = new URLSearchParams(location.search).get("unit") || "";
    if (page === "course.html") {
      if (u.startsWith("24-")) return "lorenz";
      if (u.startsWith("25-")) return "newton";
      if (u.startsWith("31-")) return "convergence";
      if (u.startsWith("33-")) return "stencil";
      if (u.startsWith("35-")) return "stability";
    }
    if (page === "case-poisson.html") return "stencil";
    if (page === "case-robertson.html") return "stability";
    return "kepler";
  }
  // Fit a box of side B into the scope.
  const box = (X, Y, R) => { const B = R * 1.3; return { x0: X - B / 2, y0: Y - B / 2, B }; };
  const fmtE = (v) => (v === 0 ? "0" : v.toExponential(2));

  const SYSTEMS = {
    kepler: {
      caption: () => ({ title: `KEPLER ORBIT · h = ${KX.h}, e = ${KX.e.toFixed(1)}, a = 1`,
        text: "you write verlet_step! in", link: "the odeint case", href: "case-odeint.html" }),
      draw(X, Y, R) {
        const e = KX.e, S = R * 0.88, m = (x, y) => [X + (x + e) * S, Y - y * S];
        ctx.setLineDash([2, 5]); ctx.strokeStyle = rgba(pal.M, 0.45); ctx.beginPath();
        const b = Math.sqrt(1 - e * e);
        for (let i = 0; i <= 120; i++) { const th = i / 120 * Math.PI * 2, [x, y] = m(-e + Math.cos(th), b * Math.sin(th)); i ? ctx.lineTo(x, y) : ctx.moveTo(x, y); }
        ctx.stroke(); ctx.setLineDash([]);
        const [sx, sy] = m(0, 0); ctx.fillStyle = rgba(pal.I, 0.85); dot(sx, sy, 3.5);
        for (const md of METHODS) {
          if (!settings.on[md.id]) continue;
          const s = KX.sims[md.id], tr = s.tr; if (tr.length < 2) continue;
          ctx.setLineDash(md.dash); ctx.lineWidth = 1.5;
          const half = Math.floor(tr.length / 2);
          for (const [from, to, a] of [[0, half + 1, 0.3], [half, tr.length, 0.9]]) {
            ctx.strokeStyle = rgba(pal[md.col], a); ctx.beginPath();
            for (let i = from; i < to; i++) { const [x, y] = m(tr[i][0], tr[i][1]); i > from ? ctx.lineTo(x, y) : ctx.moveTo(x, y); }
            ctx.stroke();
          }
          ctx.setLineDash([]); ctx.lineWidth = 1;
          if (!s.status) { const [px, py] = m(s.x, s.y); ctx.fillStyle = rgba(pal[md.col], 1); dot(px, py, 4); }
        }
      },
      rows() {
        const out = [["t", KX.t.toFixed(2)], ["step h", String(KX.h)]];
        for (const md of METHODS) {
          if (!settings.on[md.id]) continue;
          const s = KX.sims[md.id];
          out.push([`${md.label} (${md.evals} f/step)`, s.status || fmtE(s.drift), md.col, md.dash]);
        }
        return out;
      },
      panelTitle: "LIVE · ENERGY ERROR |ΔE/E₀|",
      strip: () => ({ label: "log₁₀ |ΔE/E₀| per method", lo: -12, hi: 1,
        series: METHODS.filter((md) => settings.on[md.id]).map((md) => ({ vals: KX.sims[md.id].dh, col: md.col, dash: md.dash })) }),
      recorded: true,
    },
    lorenz: {
      caption: () => ({ title: "LORENZ ATTRACTOR · RK4, dt = 0.01, x–z plane", text: "you write lorenz!(du, u, p, t) in",
        link: "unit 24", href: unitHref("24-differential-equations") }),
      draw(X, Y, R) {
        const S = R / 30, mp = (u) => [X + u[0] * S, Y - (u[2] - 25) * S], tr = L.tr;
        for (let i = 1; i < tr.length; i++) {
          const [ax, ay] = mp(tr[i - 1]), [bx, by] = mp(tr[i]);
          ctx.strokeStyle = rgba(pal.P, 0.04 + 0.85 * Math.pow(i / tr.length, 2)); line(ax, ay, bx, by);
        }
        const [hx, hy] = mp(L.u); ctx.fillStyle = rgba(pal.P, 1); dot(hx, hy, 3.5);
      },
      rows: () => [["t", L.t.toFixed(2)], ["x", L.u[0].toFixed(3)], ["y", L.u[1].toFixed(3)], ["z", L.u[2].toFixed(3)],
        ["σ, ρ, β", "10, 28, 8/3"], ["lobe switches", String(L.flips)]],
      strip: () => ({ label: "x(t)", lo: -22, hi: 22, series: [{ vals: L.xs, col: "P", dash: [] }] }),
    },
    newton: {
      caption: () => ({ title: "NEWTON'S METHOD · f(x) = x² − 2, x₀ = 1", text: "roots and Newton's method in", link: "unit 25", href: unitHref("25-optimization") }),
      k: () => Math.min(5, Math.floor((tPage % 9) / 1.3)),
      draw(X, Y, R) {
        const { x0, y0, B } = box(X, Y, R), m = (x, y) => [x0 + (x - 0.6) / 1.6 * B, y0 + B - (y + 1.8) / 4.8 * B];
        ctx.strokeStyle = rgba(pal.M, 0.5); line(...m(0.6, 0), ...m(2.2, 0));
        ctx.strokeStyle = rgba(pal.B, 0.85); ctx.lineWidth = 1.4; ctx.beginPath();
        for (let x = 0.6, i = 0; x <= 2.2001; x += 0.02, i++) { const [px, py] = m(x, x * x - 2); i ? ctx.lineTo(px, py) : ctx.moveTo(px, py); }
        ctx.stroke(); ctx.lineWidth = 1;
        const k = this.k();
        ctx.strokeStyle = rgba(pal.G, 0.8);
        for (let i = 0; i < k; i++) {
          const x = NEWTON[i], y = x * x - 2;
          ctx.setLineDash([3, 3]); line(...m(x, 0), ...m(x, y)); ctx.setLineDash([]);
          line(...m(x, y), ...m(NEWTON[i + 1], 0));
        }
        ctx.fillStyle = rgba(pal.G, 1); dot(...m(NEWTON[k], 0), 3.5);
      },
      rows() {
        const k = this.k(), x = NEWTON[k];
        return [["k", String(k)], ["x" + sup(k), x.toFixed(12)], ["f(x" + sup(k) + ")", fmtE(x * x - 2)], ["|x" + sup(k) + " − √2|", fmtE(Math.abs(x - Math.SQRT2))]];
      },
    },
    convergence: {
      caption: () => ({ title: "CONVERGENCE ORDER · RK4 on y′ = y over [0, 1]", text: "fitting the order in", link: "unit 31", href: unitHref("31-convergence") }),
      n: () => Math.min(6, 1 + Math.floor((tPage % 10) / 1.2)),
      draw(X, Y, R) {
        const { x0, y0, B } = box(X, Y, R), P = CONV.pts;
        const xs = P.map((p) => p[0]), ys = P.map((p) => p[1]);
        const [xl, xh, yl, yh] = [Math.min(...xs) - 0.2, Math.max(...xs) + 0.2, Math.min(...ys) - 0.8, Math.max(...ys) + 0.8];
        const m = (x, y) => [x0 + (x - xl) / (xh - xl) * B, y0 + B - (y - yl) / (yh - yl) * B];
        ctx.strokeStyle = rgba(pal.M, 0.5); line(x0, y0 + B, x0 + B, y0 + B); line(x0, y0, x0, y0 + B);
        const n = this.n(); ctx.fillStyle = rgba(pal.B, 0.95);
        for (let i = 0; i < n; i++) dot(...m(P[i][0], P[i][1]), 3.2);
        if (n === 6) {
          ctx.strokeStyle = rgba(pal.P, 0.85); ctx.lineWidth = 1.4;
          const f = (x) => CONV.my + CONV.slope * (x - CONV.mx);
          line(...m(xs[0], f(xs[0])), ...m(xs[5], f(xs[5]))); ctx.lineWidth = 1;
        }
      },
      rows() {
        const n = this.n(), P = CONV.pts;
        return [["points", `${n} of 6`], ["h = 1/4 · error", fmtE(10 ** P[0][1])], ["h = 1/128 · error", n === 6 ? fmtE(10 ** P[5][1]) : "…"],
          ["fitted order p", n === 6 ? CONV.slope.toFixed(2) : "…"]];
      },
    },
    stability: {
      caption: () => ({ title: "STABILITY REGION · forward Euler on y′ = λy", text: "stiffness and stability in", link: "unit 35", href: unitHref("35-stiffness") }),
      z: () => -3 + 3.5 * (0.5 - 0.5 * Math.cos(tPage * 0.5)),
      draw(X, Y, R) {
        const { x0, y0, B } = box(X, Y, R), m = (re, im) => [x0 + (re + 3.2) / 3.8 * B, y0 + B / 2 - im / 3.8 * B];
        ctx.strokeStyle = rgba(pal.M, 0.5); line(...m(-3.2, 0), ...m(0.6, 0)); line(...m(0, -1.8), ...m(0, 1.8));
        const [cx, cy] = m(-1, 0), rr = B / 3.8;
        ctx.fillStyle = rgba(pal.G, 0.1); dot(cx, cy, rr); ctx.strokeStyle = rgba(pal.G, 0.8); ctx.beginPath(); ctx.arc(cx, cy, rr, 0, Math.PI * 2); ctx.stroke();
        const z = this.z(), inside = Math.abs(1 + z) <= 1;
        ctx.fillStyle = rgba(inside ? pal.G : pal.Rd, 1); dot(...m(z, 0), 4.5);
      },
      rows() {
        const z = this.z(), g = 1 + z, inside = Math.abs(g) <= 1;
        return [["hλ", z.toFixed(3)], ["|1 + hλ|", Math.abs(g).toFixed(3)], ["y₅ / y₀", fmtE(g ** 5)], ["yₙ", inside ? "decays" : "grows", inside ? "G" : "Rd"]];
      },
    },
    stencil: {
      caption: () => ({ title: "SPARSE PATTERN · 2-D Poisson, 5-point stencil, n = 8", text: "sparse matrices and solvers in", link: "unit 33", href: unitHref("33-sparse-iterative") }),
      draw(X, Y, R) {
        const { x0, y0, B } = box(X, Y, R), c = B / SPY.N, k = Math.floor(SPY.nz.length * Math.min(1, (tPage % 8) / 5));
        ctx.strokeStyle = rgba(pal.M, 0.45); ctx.strokeRect(x0, y0, B, B);
        for (let i = 0; i < k; i++) {
          const [r, col] = SPY.nz[i];
          ctx.fillStyle = rgba(r === col ? pal.P : pal.B, r === col ? 0.95 : 0.75);
          ctx.fillRect(x0 + col * c, y0 + r * c, Math.max(1.5, c * 0.9), Math.max(1.5, c * 0.9));
        }
      },
      rows: () => [["matrix", `${SPY.N} × ${SPY.N}`], ["nonzeros", String(SPY.nz.length)],
        ["filled", (100 * SPY.nz.length / SPY.N / SPY.N).toFixed(1) + " %"], ["bands", `0, ±1, ±${SPY.n}`]],
    },
  };
  let sysId = systemFor();

  function reset() { keplerReset(); lorenzReset(); tPage = 0; frames = 0; }
  let frames = 0;
  function advance(n) {
    for (let f = 0; f < n; f++) {
      keplerFrame(settings.speed); lorenzFrame(settings.speed);
      tPage += settings.speed / FPS; frames++;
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
    const id = systemFor(); if (id !== sysId) { sysId = id; } // the course page can change unit without a reload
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
  // fits, the scope alone ("mini"). Phones get the mini scope in a corner.
  const NAT = (() => {
    const CW = 600, R = 175, X = R + 12, Y = R + 12, px = X + R + 34, pw = CW - px, lr = 70, ly = 200 + lr;
    const sy = Math.max(Y + R + 70, ly + lr + 64); // below both captions
    return { CW, CH: sy + 76, X, Y, R, px, pw, pt: 0, lx: px + pw / 2, ly, lr, strip: { x0: 0, x1: CW, y0: sy, y1: sy + 50 } };
  })();
  const COL = (() => {
    const R = NAT.R, X = R + 12, Y = R + 12, pt = 2 * R + 84, lr = 70, ly = pt + 190 + lr;
    return { CW: 2 * R + 24, CH: ly + lr + 56, X, Y, R, px: 12, pw: 2 * R, pt, lx: X, ly, lr, strip: null };
  })();
  const MINI = { CW: 2 * NAT.R + 24, CH: 2 * NAT.R + 24, X: NAT.X, Y: NAT.Y, R: NAT.R };
  // The hero on a narrow window: scope, panel (up to 5 rows) and strip chart in one column, no Lorenz scope.
  const STACK = (() => {
    // a smaller scope than NAT's, so on a ~280 px phone slot the figures scale to ~0.95 (about 10.5 px)
    const R = 135, X = R + 12, Y = R + 12, pt = 2 * R + 84, sy = pt + 36 + 5 * 21 + 30;
    return { CW: 2 * R + 24, CH: sy + 50 + 56, X, Y, R, px: 12, pw: 2 * R, pt, strip: { x0: 12, x1: 2 * R + 12, y0: sy, y1: sy + 50 } };
  })();
  const GEOM = { full: NAT, col: COL, mini: MINI, stack: STACK };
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
    bg.setTransform(dpr, 0, 0, dpr, 0, 0);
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
  function mainScope(g, mini) {
    const { X, Y, R } = g;
    scope(X, Y, R, mini ? 36 : 72);
    ctx.save(); ctx.beginPath(); ctx.arc(X, Y, R - 1, 0, Math.PI * 2); ctx.clip();
    SYSTEMS[sysId].draw(X, Y, R);
    if (!mini && !paused) {
      const a = (frames / FPS * 0.36) % (Math.PI * 2);
      ctx.strokeStyle = rgba(pal.I, 0.12); line(X, Y, X + Math.cos(a) * R, Y + Math.sin(a) * R);
    }
    ctx.restore();
  }
  let shown = null, shownAt = -1, shownSys = "";
  function panel(g) {
    const { px, pw, pt: top } = g;
    if (frames - shownAt >= 3 || !shown || shownSys !== sysId || paused) { // ~10 updates a second, so digits can be read
      shown = SYSTEMS[sysId].rows(); shownAt = frames; shownSys = sysId;
    }
    font(10.5, 600); ctx.textAlign = "left"; ctx.textBaseline = "alphabetic";
    ctx.fillStyle = rgba(pal.M, 0.95); ctx.fillText((SYSTEMS[sysId].panelTitle || "LIVE") + (paused ? " · PAUSED" : ""), px, top + 10);
    shown.forEach(([l, val, col, dash], i) => {
      const y = top + 36 + i * 21;
      let lx = px;
      if (dash) { ctx.strokeStyle = rgba(pal[col], 1); ctx.lineWidth = 1.5; ctx.setLineDash(dash); line(px, y - 4, px + 16, y - 4); ctx.setLineDash([]); ctx.lineWidth = 1; lx = px + 22; }
      font(11, 400); ctx.textAlign = "left"; ctx.fillStyle = rgba(pal.M, 1); ctx.fillText(l, lx, y);
      font(11, 500); ctx.textAlign = "right"; ctx.fillStyle = rgba(col && !dash ? pal[col] : pal.I, 0.95); ctx.fillText(val, px + pw, y);
      ctx.strokeStyle = rgba(pal.R, 0.8); line(px, y + 7, px + pw, y + 7);
    });
    ctx.textAlign = "left";
  }
  function lorenzScope(g) {
    const { lx, ly, lr } = g, S = lr / 30, mp = (u) => [lx + u[0] * S, ly - (u[2] - 25) * S];
    scope(lx, ly, lr, 48);
    ctx.save(); ctx.beginPath(); ctx.arc(lx, ly, lr - 1, 0, Math.PI * 2); ctx.clip();
    const tr = L.tr;
    for (let i = 1; i < tr.length; i++) {
      const [ax, ay] = mp(tr[i - 1]), [bx, by] = mp(tr[i]);
      ctx.strokeStyle = rgba(pal.P, 0.04 + 0.85 * Math.pow(i / tr.length, 2)); line(ax, ay, bx, by);
    }
    ctx.restore();
  }
  function strip(g) {
    const s = g.strip, sys = SYSTEMS[sysId]; if (!s || !sys.strip) return;
    const d = sys.strip();
    ctx.strokeStyle = rgba(pal.R, 0.9); ctx.lineWidth = 1; ctx.strokeRect(s.x0, s.y0, s.x1 - s.x0, s.y1 - s.y0);
    font(10, 400); ctx.textAlign = "left"; ctx.fillStyle = rgba(pal.M, 0.95); ctx.fillText(d.label, s.x0, s.y0 - 7);
    ctx.textAlign = "right"; ctx.fillText(`${d.hi} … ${d.lo}`, s.x1, s.y0 - 7); ctx.textAlign = "left";
    for (const sr of d.series) {
      ctx.strokeStyle = rgba(pal[sr.col], 0.85); ctx.setLineDash(sr.dash); ctx.beginPath();
      sr.vals.forEach((v, i) => {
        const x = s.x0 + i / STRIP * (s.x1 - s.x0), y = s.y1 - (Math.max(d.lo, Math.min(d.hi, v)) - d.lo) / (d.hi - d.lo) * (s.y1 - s.y0);
        i ? ctx.lineTo(x, y) : ctx.moveTo(x, y);
      });
      ctx.stroke(); ctx.setLineDash([]);
    }
  }
  function cluster(mode) {
    const g = GEOM[mode];
    mainScope(g, mode === "mini");
    if (mode === "mini") return;
    panel(g);
    if (sysId !== "lorenz" && g.lr) lorenzScope(g);
    strip(g);
  }

  // ---- captions: HTML, so each names its source with a real link -------------------
  // In the hero they sit over the stage canvas; elsewhere in a fixed layer over the
  // background cluster (hidden in "mini"). Positions are natural layout × scale.
  function makeCaps(cls) { const d = document.createElement("div"); d.className = "jt-hud-caps " + cls; return d; }
  const bgCaps = makeCaps("fixed");
  document.body.appendChild(bgCaps);
  function capsFor(mode) {
    const g = GEOM[mode], sys = SYSTEMS[sysId], out = [];
    if (mode === "mini") return out;
    const c = sys.caption();
    out.push({ key: "main", x: g.X - g.R, y: g.Y + g.R + 16, w: 2 * g.R + 40, ...c });
    if (sysId !== "lorenz" && g.lr) out.push({ key: "small", x: g.lx - g.lr, y: g.ly + g.lr + 12, w: 2 * g.lr + 90,
      title: "LORENZ · RK4, dt = 0.01", text: "you write lorenz! in", link: "unit 24", href: unitHref("24-differential-equations") });
    if (g.strip && sys.recorded) out.push({ key: "rec", x: g.strip.x1, y: g.strip.y1 + 6, right: true,
      text: "", link: RECORDED, href: RECORDED_HREF });
    return out;
  }
  function renderCaps(host, list, ox, oy, s) {
    const seen = new Set();
    for (const c of list) {
      seen.add(c.key);
      let el = host.querySelector(`[data-k="${c.key}"]`);
      if (!el) {
        el = document.createElement("div"); el.className = "jt-hud-cap"; el.dataset.k = c.key;
        el.innerHTML = "<b></b><span></span> <a></a>"; host.appendChild(el);
      }
      const [b, sp, a] = el.children;
      if (b.textContent !== (c.title || "")) b.textContent = c.title || "";
      b.hidden = !c.title;
      if (sp.textContent !== c.text) sp.textContent = c.text;
      if (a.textContent !== c.link) a.textContent = c.link;
      if (a.getAttribute("href") !== c.href) a.setAttribute("href", c.href);
      const x = ox + c.x * s, y = oy + c.y * s;
      el.style.top = y + "px";
      if (c.right) { el.style.left = ""; el.style.right = (host.clientWidth - x) + "px"; } else { el.style.left = x + "px"; el.style.right = ""; }
      el.style.maxWidth = c.w ? c.w * s + "px" : "";
    }
    for (const el of [...host.children]) if (!seen.has(el.dataset.k)) el.remove();
  }

  // ---- the homepage hero: stage, captions and controls ------------------------------
  // The hero has a slot (.jt-hud-slot, shown by CSS only when body has jt-hud-v3 and
  // the window is wide). There the experiment runs at full strength beside the
  // headline, with its controls, and the background stays empty.
  let hero = null;
  function slotEl() { const el = document.querySelector(".jt-hud-slot"); return el && el.clientWidth >= 240 ? el : null; }
  // Wide slot: the side-by-side cluster, at most 460 px tall. Narrow (phones, tablets in portrait): the
  // stacked column, as wide as the slot (on a 375 px phone the slot is ~280 px: scale ~0.95).
  function heroLayout(w) {
    if (w >= NAT.CW * 0.85) { const s = Math.min(1, w / NAT.CW, 460 / NAT.CH); return { mode: "full", s, h: Math.round(NAT.CH * s) }; }
    const s = Math.min(1, w / STACK.CW); return { mode: "stack", s, h: Math.round(STACK.CH * s) };
  }
  function buildHero(slot) {
    slot.textContent = "";
    const stage = document.createElement("div"); stage.className = "jt-hud-stage";
    const sc = document.createElement("canvas"); sc.setAttribute("aria-hidden", "true");
    const caps = makeCaps("");
    stage.append(sc, caps);
    const ctl = document.createElement("div"); ctl.className = "jt-hud-controls"; ctl.setAttribute("role", "group");
    ctl.setAttribute("aria-label", "Orbit experiment: the same orbit by three methods");
    const swatch = (md) => `<svg width="18" height="8" aria-hidden="true"><line x1="0" y1="4" x2="18" y2="4" stroke="currentColor" stroke-width="2" stroke-dasharray="${md.dash.join(" ")}"/></svg>`;
    ctl.innerHTML = `
      <p class="note">One orbit, three integrators, the same step h. Each line is that method's orbit; the panel shows its energy error.
        RK4 evaluates the force 4 times per step, Verlet and Euler once.</p>
      <div class="predict" data-out="predict" aria-live="polite"></div>
      <div class="row"><span class="lbl">Methods</span>
        ${METHODS.map((md) => `<button type="button" class="m-${md.id}" data-m="${md.id}" aria-pressed="false">${swatch(md)}${md.label}</button>`).join("")}
        <button type="button" data-act="pause" aria-pressed="false">Pause</button></div>
      <div class="row">
        <label>Step h <input type="range" data-in="h" aria-label="Step h" min="0" max="${H_STEPS.length - 1}" step="1"> <output data-out="h"></output></label>
        <label>Eccentricity e <input type="range" data-in="e" aria-label="Eccentricity e" min="0" max="0.9" step="0.1"> <output data-out="e"></output></label></div>
      <div class="row">
        <label>Speed <select data-in="speed">${SPEEDS.map((v) => `<option value="${v}">${v}×</option>`).join("")}</select></label>
        <button type="button" data-act="restart">Restart</button>
        <a data-out="link" href="?hud=v3">Link to this setup</a>
        <a href="case-odeint.html">Measure it properly: the odeint case project</a></div>
      <p class="jt-hud-sr" data-out="summary"></p>`;
    slot.append(stage, ctl);
    const q = (s) => ctl.querySelector(s);
    ctl.querySelectorAll("[data-m]").forEach((b) => b.addEventListener("click", () => {
      settings.on[b.dataset.m] = !settings.on[b.dataset.m]; save(); syncControls(); redraw();
    }));
    q('[data-act="pause"]').addEventListener("click", () => setPaused(!paused));
    q('[data-act="restart"]').addEventListener("click", () => { keplerReset(); redraw(); });
    q('[data-in="h"]').addEventListener("input", (ev) => { settings.hi = +ev.target.value; save(); keplerReset(); syncControls(); redraw(); });
    q('[data-in="e"]').addEventListener("input", (ev) => { settings.e = +ev.target.value; save(); keplerReset(); syncControls(); redraw(); });
    q('[data-in="speed"]').addEventListener("change", (ev) => { settings.speed = +ev.target.value; save(); });
    q('[data-out="predict"]').addEventListener("click", (ev) => {
      const b = ev.target.closest("button"); if (!b) return;
      if (b.dataset.guess) answer(b.dataset.guess);
      else if (b.dataset.act === "ask") { settings.guess = null; save(); ask(); }
    });
    hero = { slot, stage, sc, caps, ctl, predictKey: "" };
    syncControls();
    if (!settings.guess) ask(); else renderPredict();
  }

  // ---- predict first ---------------------------------------------------------------
  // Before the first run: "whose energy error will be largest after ten orbits?" The run waits at t = 0 for
  // the answer (or "just run it"); at ten orbits the measured errors are shown next to the guess. Choosing
  // restarts the run, so every guess is made before seeing that run.
  let heroMode = "full";
  function ask() { keplerReset(); paused = true; syncControls(); renderPredict(); setTimeout(start, 0); }
  function answer(g) {
    settings.guess = g; save(); keplerReset();
    if (g !== "skip" && reduce.matches) { // reduced motion: no animation, jump straight to ten orbits
      while (KX.t < TEN_ORBITS) keplerFrame(4);
      paused = true; syncControls(); renderPredict(); start(); return;
    }
    renderPredict(); setPaused(false);
  }
  function checkVerdict() {
    if (KX.verdict || !settings.guess || settings.guess === "skip" || KX.t < TEN_ORBITS) return;
    // A method that escaped or diverged is worse than any finite error; of those, the one that failed first.
    const err = (md) => { const s = KX.sims[md.id]; return s.status ? Infinity : s.drift; };
    const worse = (b, a) => err(b) > err(a) || (err(b) === Infinity && err(a) === Infinity && KX.sims[b.id].failT < KX.sims[a.id].failT);
    const worst = METHODS.reduce((a, b) => (worse(b, a) ? b : a));
    // methods that failed on the same step as the worst one share the place (e.g. h = 0.02, e = 0.9)
    const ids = METHODS.filter((md) => md === worst || (!worse(md, worst) && !worse(worst, md) && err(md) === Infinity)).map((md) => md.id);
    KX.verdict = { worst: ids.join("+"), ids, at: { h: KX.h, e: KX.e } };
    renderPredict();
  }
  function renderPredict() {
    if (!hero) return;
    const box = hero.ctl.querySelector('[data-out="predict"]'), g = settings.guess;
    const state = !g ? "ask" : g === "skip" ? "skip" : KX.verdict ? "done" : "wait";
    const key = state + "|" + g + "|" + (KX.verdict ? KX.verdict.worst : "");
    if (key !== hero.predictKey) {
      hero.predictKey = key;
      box.hidden = false;
      const again = '<button type="button" data-act="ask">Ask me again</button>';
      if (state === "ask") {
        box.innerHTML = `<p class="q">Before you run it: at the same step h, whose energy error will be largest after ten orbits?</p>
          <div class="row">${METHODS.map((md) => `<button type="button" data-guess="${md.id}">${md.label}</button>`).join("")}
          <button type="button" data-guess="skip">Just run it</button></div>`;
      } else if (state === "skip") {
        box.innerHTML = `<div class="row">${again.replace("Ask me again", "Ask me the question")}</div>`;
      } else if (state === "wait") {
        box.innerHTML = `<p>Your guess: <b>${label(g)}</b>. The answer appears at ten orbits (t = ${TEN_ORBITS.toFixed(1)}); now t = <span data-out="t"></span>. Speed 4× gets there in about 10 s.</p>`;
      } else {
        const v = KX.verdict, ok = v.ids.includes(g), names = v.ids.map(label).join(" and ");
        const errs = METHODS.map((md) => { const s = KX.sims[md.id]; return `${md.label} ${s.status ? `${s.status} on step ${Math.round(s.failT / v.at.h)}` : fmtE(s.drift)}`; }).join(" · ");
        const failed = METHODS.filter((md) => KX.sims[md.id].status).length;
        const head = failed > 1 ? `${failed} methods failed; <b>${names}</b> failed first` + (v.ids.length > 1 ? ", on the same step" : "")
          : `the largest energy error is <b>${names}</b>'s`;
        box.innerHTML = `<p>After ten orbits at h = ${v.at.h}, e = ${v.at.e.toFixed(1)}, ${head}.
          You guessed ${label(g)}: <span class="${ok ? "right" : "wrong"}">${ok ? "right" : "not this time"}</span>.</p>
          <p>Measured |ΔE/E₀|: ${errs}.</p><div class="row">${again}</div>`;
      }
    }
    const t = box.querySelector('[data-out="t"]'); if (t) t.textContent = KX.t.toFixed(1);
  }
  const label = (id) => METHODS.find((md) => md.id === id).label;
  function syncControls() {
    for (const b of document.querySelectorAll(".jt-hud-controls [data-m]")) b.setAttribute("aria-pressed", String(!!settings.on[b.dataset.m]));
    for (const b of document.querySelectorAll('[data-act="pause"]')) {
      b.setAttribute("aria-pressed", String(paused)); b.textContent = paused ? "Play" : "Pause";
    }
    if (navPause) { navPause.textContent = paused ? "▶ Play" : "❚❚ Pause"; navPause.setAttribute("aria-label", (paused ? "Play" : "Pause") + " background animation"); }
    if (!hero) return;
    const c = hero.ctl, h = c.querySelector('[data-in="h"]'), e = c.querySelector('[data-in="e"]');
    h.value = String(settings.hi); h.setAttribute("aria-valuetext", String(H_STEPS[settings.hi]));
    c.querySelector('[data-out="h"]').textContent = String(H_STEPS[settings.hi]);
    e.value = String(settings.e); c.querySelector('[data-out="e"]').textContent = settings.e.toFixed(1);
    c.querySelector('[data-in="speed"]').value = String(settings.speed);
    c.querySelector('[data-out="link"]').setAttribute("href", `?hud=v3&h=${H_STEPS[settings.hi]}&e=${settings.e.toFixed(1)}` +
      (settings.speed !== 1 ? `&speed=${settings.speed}` : ""));
  }
  function summary() {
    if (!hero) return;
    const parts = METHODS.filter((md) => settings.on[md.id]).map((md) => {
      const s = KX.sims[md.id]; return `${md.label} (${md.evals} force evaluation${md.evals === 1 ? "" : "s"} per step) ${s.status || "energy error " + fmtE(s.drift)}`;
    });
    hero.ctl.querySelector('[data-out="summary"]').textContent = `At t = ${KX.t.toFixed(1)}, step h = ${KX.h}, e = ${KX.e}: ${parts.join("; ")}.`;
  }
  function drawHero(slot) {
    if (!hero || hero.slot !== slot || !slot.contains(hero.stage)) buildHero(slot);
    const { stage, sc, caps } = hero, w = stage.clientWidth, lay = heroLayout(w), h = lay.h, g = GEOM[lay.mode], s = lay.s;
    if (stage.style.height !== h + "px") stage.style.height = h + "px";
    const cw = Math.round(w * dpr), ch = Math.round(h * dpr);
    if (sc.width !== cw || sc.height !== ch) { sc.width = cw; sc.height = ch; }
    const x = (w - g.CW * s) / 2, y = (h - g.CH * s) / 2;
    ctx = sc.getContext("2d");
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0); ctx.clearRect(0, 0, w, h);
    ctx.save(); ctx.translate(x, y); ctx.scale(s, s); cluster(lay.mode); ctx.restore();
    ctx = bg;
    renderCaps(caps, capsFor(lay.mode), x, y, s);
    heroMode = lay.mode;
    checkVerdict();
    if (frames % 30 === 0 || paused) { summary(); renderPredict(); }
  }

  // ---- pause button in the navbar, next to the HUD switch --------------------------
  let navPause = null;
  function addNavPause(tries = 0) {
    const sw = document.querySelector(".jt-hud-switch");
    if (!sw) { if (tries < 25) setTimeout(() => addNavPause(tries + 1), 200); return; }
    navPause = document.createElement("button");
    navPause.type = "button"; navPause.className = "jt-hud-switch jt-hud-pause";
    navPause.addEventListener("click", () => setPaused(!paused));
    sw.after(navPause); syncControls();
  }
  function setPaused(v) { paused = v; settings.paused = v; save(); syncControls(); start(); }

  // ---- frame -------------------------------------------------------------------
  function frame(now) {
    if (W !== window.innerWidth || H !== window.innerHeight) resize();
    if (!W || !H) return;
    if (rectsDirty || now - lastRectScan > 1000) scanRects(now);
    bg.clearRect(0, 0, W, H);
    const slot = slotEl();
    if (slot) { bgCaps.hidden = true; drawHero(slot); return; }
    if (!place) choosePlace(true);
    ctx.save(); ctx.translate(place.x, place.y); ctx.scale(place.s, place.s); cluster(place.mode); ctx.restore();
    knockout();
    bgCaps.hidden = place.mode === "mini";
    renderCaps(bgCaps, capsFor(place.mode), place.x, place.y, place.s);
  }
  function loop(now) {
    raf = requestAnimationFrame(loop);
    if (now - last < 1000 / FPS - 1) return;
    last = now; advance(1); frame(now);
  }
  const still = () => frozen != null || paused;
  function redraw() { if (still()) frame(performance.now()); }
  function start() {
    cancelAnimationFrame(raf); last = 0;
    if (still()) {
      if (frames === 0) advance(Math.round((frozen != null ? frozen : 12) * FPS)); // a still frame 12 s in: a full trail
      frame(performance.now());
    } else raf = requestAnimationFrame(loop);
  }

  window.__jtHudDebug = () => ({ place, frames, sys: sysId, paused, settings, rects: rects.length, W, H,
    hero: hero ? { mode: heroMode, t: KX.t, verdict: KX.verdict || null } : null }); // for tests
  document.body.classList.add("jt-hud-v3"); // shows the hero slot (web/src/styles.css)
  reset(); readPalette(); resize(); start(); addNavPause();
  window.addEventListener("resize", () => { resize(); if (still()) start(); });
  window.addEventListener("scroll", () => { rectsDirty = true; if (still()) start(); }, { passive: true });
  window.addEventListener("popstate", () => { sysId = systemFor(); redraw(); });
  document.addEventListener("visibilitychange", () => { if (document.hidden) cancelAnimationFrame(raf); else start(); });
  new MutationObserver(() => { readPalette(); if (still()) start(); })
    .observe(document.body, { attributes: true, attributeFilter: ["class"] });
  let redrawT = 0;
  const redrawSoon = () => { rectsDirty = true; if (!still() && W > 0) return; clearTimeout(redrawT); redrawT = setTimeout(start, 150); };
  // our own caption and control updates are not page changes
  new MutationObserver((recs) => { if (recs.some((r) => !r.target.closest?.(".jt-hud-caps, .jt-hud-slot"))) redrawSoon(); })
    .observe(document.body, { childList: true, subtree: true });
  if (window.ResizeObserver) new ResizeObserver(redrawSoon).observe(document.body);
})();
