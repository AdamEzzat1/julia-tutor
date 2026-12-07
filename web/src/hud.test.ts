// The HUD backgrounds (site/assets/hud*.js) follow the site's rule that a shown
// number is real: draft 2's course ring must match the course manifests, and its
// recorded readouts must still be in the files they name.
import { describe, expect, it } from "vitest";
import hud from "../../site/assets/hud-v2.js?raw";
import hud3 from "../../site/assets/hud-v3.js?raw";
import hudSwitch from "../../site/assets/hud-switch.js?raw";
import symdiffBaseline from "../../projects/symdiff/measure_baseline.toml?raw";
import quarto from "../../site/_quarto.yml?raw";
import odeintBaseline from "../../projects/odeint/measure_baseline.toml?raw";
import odeintReport from "../../projects/odeint/case/report_fixtures.toml?raw";
import julia from "../../JULIA_VERSION?raw";
import { course } from "./course";

const casePages = import.meta.glob("../../site/case-*.qmd");

describe("HUD backgrounds", () => {
  it("draft 2's course ring matches the course manifests", () => {
    const m = /const COURSES = (\[.*?\]);\n/s.exec(hud);
    expect(m).not.toBeNull();
    const ring = JSON.parse(m![1]) as [string, number, string][];
    expect(ring).toEqual(course.courses.map((c) => [c.id.toUpperCase(), c.units.length, c.status]));
  });

  it("recorded readouts are still in the files they name", () => {
    expect(hud).toContain(`julia ${julia.trim()}`);
    expect(odeintReport).toMatch(/5\.18/);
    expect(odeintReport).toMatch(/1\.03/);
    expect(odeintBaseline).toMatch(/"dp54_step!\(kepler, h = 0\.01\)" = 0\n/);
    expect(odeintBaseline).toMatch(/"solve_adaptive\([^"]*\)" = 18\n/);
    expect(symdiffBaseline).toContain("JET 0.9.14");
    expect(symdiffBaseline).toMatch(/rewrite_innermost = "Any"/);
  });

  it("every HUD script is published and the switch loads them", () => {
    for (const f of ["assets/hud-v2.js", "assets/hud-v3.js", "assets/hud-switch.js"]) expect(quarto).toContain(`- ${f}`);
    expect(quarto).toContain('src="assets/hud-switch.js"');
    // every file the switch can load is one of the published ones
    const files = [...hudSwitch.matchAll(/^\s*\{ id: .*file: "([^"]+)"/gm)].map((m) => m[1]);
    expect(files).toEqual(["hud-v2.js", "hud-v3.js"]);
    for (const f of files) expect(quarto).toContain(`- assets/${f}`);
  });

  it("draft 3 computes what it shows (one recorded value, with its file); no randomness", () => {
    expect(hud3).toContain('"recorded: conv_order 5.18 · odeint/case/report_fixtures.toml"');
    expect(odeintReport).toContain("5.18{claim:conv_order}");
    expect(hud3).not.toMatch(/Math\.random/);
    expect(hud3).not.toMatch(/performance\.now\(\)\s*[-/]/); // state follows the frame count, not the clock
    // the systems it names in its captions are the ones it integrates
    expect(hud3).toContain("Math.sqrt((1 + e) / (1 - e))");
    expect(hud3).toContain("NEWTON.push(x - (x * x - 2) / (2 * x))");
    expect(hud3).toContain("10 * (y - x), x * (28 - z) - y, x * y - 8 / 3 * z");
    expect(hud3).toContain("RK4, dt = 0.01");
    expect(hud3).toContain("const h = 0.01");
  });

  it("draft 3's source links point at pages that exist, and never at a hole's reference solution", () => {
    const units = new Set(course.units.map((u) => u.id));
    const linked = [...hud3.matchAll(/unitHref\("([^"]+)"\)/g)].map((m) => m[1]);
    expect(linked.length).toBeGreaterThan(0);
    for (const id of linked) expect(units).toContain(id);
    const cases = Object.keys(casePages).map((p) => p.replace(/^.*\/(case-[a-z]+)\.qmd$/, "$1.html"));
    for (const [, page] of hud3.matchAll(/"(case-[a-z]+\.html)"/g)) expect(cases).toContain(page);
    expect(hud3).not.toMatch(/reference\/src/);
  });

  it("draft 3's prediction is answered by measurement, and its share link round-trips", () => {
    // ten orbits of a = 1, GM = 1 (period 2π); the answer is the largest measured error, never a constant
    expect(hud3).toContain("const TEN_ORBITS = 10 * 2 * Math.PI");
    expect(hud3).toContain("const worst = METHODS.reduce((a, b) => (worse(b, a) ? b : a))");
    expect(hud3).toContain("KX.sims[b.id].failT < KX.sims[a.id].failT"); // ties among failed methods: the first to fail
    expect(hud3).not.toMatch(/worst:\s*"/);
    // the link it writes uses the parameters it reads
    expect(hud3).toMatch(/\?hud=v3&h=\$\{H_STEPS\[settings\.hi\]\}&e=/);
    for (const p of ['linkParams.has("h")', 'linkParams.has("e")', 'linkParams.has("speed")']) expect(hud3).toContain(p);
  });
});
