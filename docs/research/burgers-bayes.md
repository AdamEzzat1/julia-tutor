# Design notes: the Burgers capstone and the Bayesian case (#7)

Research notes for two planned cases (docs/COURSES_PLAN.md §5), written
before any code. Status: **draft**. Not yet done: the citation reviewer's
check of every reference (CLAUDE.md), the numerical analyst's review, and a
Linux run of the prototype measurements, which come from throwaway scripts
on one Windows machine. Correction to the notes below: they assume a
hand-written SplitMix64 generator because the research brief asked for one;
the project's rule is seeded StableRNGs (as in ude, ident and sindy), and
the cases should use that.

---
# Design research: Burgers capstone (PINN vs finite volume) and case #7 (Bayesian calibration)

Date: 2026-12-06. Research notes for two unbuilt cases (docs/COURSES_PLAN.md section 5: "#7 Bayesian
calibration with posterior predictive checks, science, coverage over a fixed seed set" and
"capstone: PINN vs finite volume on Burgers, sciml, least scaffolding"). No repo file was edited.

How to read this. "Measured" means I ran a throwaway Julia 1.10.13 prototype on this Windows machine
(single thread, plain loops, no BLAS); the scripts are in
(throwaway prototype scripts, not committed)
(ref.jl, fv.jl, cellavg.jl, fvwp.jl, pinn.jl, bayes.jl, cover.jl). They are prototypes, not reference
code: one machine, one or two seeds, no Linux run. "Source" means I fetched or searched the page given.
**UNVERIFIED** marks anything I could not confirm from a source or a measurement.

Two repo facts that bear on both designs:

* The built stochastic cases (ude, ident, sindy) use **StableRNGs**, and COURSES_PLAN.md "Rules for every
  case" says "a documented generator with StableRNGs". The brief for this research says no external RNG
  package, a hand-written generator. The two designs below follow the brief (SplitMix64, hand-written).
  This contradicts the written rule, so the Lead should record the change of rule, or let these cases
  use StableRNGs like the others.
* The sindy reference study takes about 16 s, and the ude case calibrated its milestone-3 bounds over 13
  rounding-level variants because training is chaotic (docs/CASES.md). The PINN half of the Burgers case
  has the same chaos and needs the same calibration treatment.

---------------------------------------------------------------------------------------------------

## Part A. Burgers capstone: PINN vs finite volume

### A1. The standard benchmark

The standard PINN Burgers problem is the one in Raissi, Perdikaris & Karniadakis (2019), section 2.1
(source, fetched via ar5iv):

* u_t + u u_x - (0.01/pi) u_xx = 0, x in [-1, 1], t in [0, 1]
* u(0, x) = -sin(pi x), u(t, -1) = u(t, 1) = 0
* their network: 9 layers x 20 neurons, tanh, 3021 parameters; N_u = 100 initial/boundary points,
  N_f = 10 000 collocation points (Latin hypercube); L-BFGS; relative L2 error 6.7e-4; about 60 s on
  one Titan X GPU. Their Table 1 (error vs N_u, N_f) is far from monotone: errors range from 4.9e-4 to
  1.2 across the grid, which is itself evidence that PINN accuracy depends on the optimizer run.
* Their reference: "the exact solution ... is analytically available", citing Basdevant et al. (1986).
  They do not say how it was evaluated.

Sources:
- Raissi, Perdikaris, Karniadakis, "Physics-informed neural networks...", J. Comput. Phys. 378 (2019)
  686-707, doi:10.1016/j.jcp.2018.10.045. Preprint Part I: https://arxiv.org/abs/1711.10561 (HTML:
  https://ar5iv.labs.arxiv.org/html/1711.10561).
- Basdevant, Deville, Haldenwang, Lacroix, Ouazzani, Peyret, Orlandi, Patera, "Spectral and finite
  difference solutions of the Burgers equation", Computers & Fluids 14(1) (1986) 23-41,
  doi:10.1016/0045-7930(86)90036-8 (https://scilit.com/publications/c843757a3ae0b385858ba871e6507548).
  Full text not read (paywalled).
- The same setup is used by DeepXDE's demo (https://deepxde.readthedocs.io/en/latest/demos/pinn_forward/burgers.html)
  and by Wu et al. (2023), below.

Benchmark fact, **measured**: with my Cole-Hopf evaluator the largest |u_x| at x = 0 is 152.005 at
t = 0.51 (t pi = 1.602 on a 0.005 grid in t). The often-quoted Basdevant value is "152.00516 at
t = 1.6037/pi". **UNVERIFIED**: I could not find that sentence in a source I could read. My
measurement agrees with it to the grid resolution, so it is a good hidden test for the reference
hole once the authoring team confirms the number from the paper.

### A2. Known PINN failure modes (with sources)

* **Spectral bias.** Networks fit low frequencies first; high-frequency content (a sharp front) is
  learned last and slowly. Rahaman et al., "On the spectral bias of neural networks", ICML 2019, PMLR 97:
  5301-5310, https://proceedings.mlr.press/v97/rahaman19a.html. The PINN form of the argument, via the
  neural tangent kernel: Wang, Yu, Perdikaris, "When and why PINNs fail to train: A neural tangent
  kernel perspective", J. Comput. Phys. (2022), https://arxiv.org/abs/2007.14527 (journal volume and pages
  **UNVERIFIED**; OSTI record https://www.osti.gov/biblio/1977272).
* **Loss imbalance (stiff gradient flow).** The residual and boundary terms have gradients of very
  different sizes. Wang, Teng, Perdikaris, "Understanding and mitigating gradient pathologies in
  physics-informed neural networks", https://arxiv.org/abs/2001.04536. I could not confirm the
  journal version (SIAM J. Sci. Comput. 43(5), 2021, is what I remember: **UNVERIFIED**).
  Unit 48 already teaches the annealed weight from this paper. The design below sidesteps loss
  balancing on purpose by imposing the initial and boundary conditions exactly (see A5), so that the
  failure the learner sees cannot be blamed on a weight.
* **Causality.** Training fits late times before early ones are right. Wang, Sankaran, Perdikaris,
  "Respecting causality is all you need for training physics-informed neural networks",
  https://arxiv.org/abs/2203.07404; journal version Comput. Methods Appl. Mech. Engrg. 421 (2024)
  (per a library record, page not read). Their benchmarks are Lorenz, Kuramoto-Sivashinsky and
  Navier-Stokes, not Burgers.
* **Optimization, not expressivity.** Krishnapriyan, Gholami, Zhe, Kirby, Mahoney, "Characterizing
  possible failure modes in physics-informed neural networks", NeurIPS 2021,
  https://arxiv.org/abs/2109.01050. They find that PINNs fail on convection/reaction problems as the
  coefficient grows, because the loss landscape is hard, not because the network is too small.
* **Collocation points near the front.** Wu, Zhu, Tan, Kartha, Lu, "A comprehensive study of non-adaptive
  and residual-based adaptive sampling for physics-informed neural networks", CMAME 403 (2023) 115671,
  doi:10.1016/j.cma.2022.115671, https://arxiv.org/abs/2207.10289 (fetched). On this exact Burgers
  problem (nu = 0.01/pi), 4 x 64 tanh network, 2000 residual points, Adam then L-BFGS: L2 relative error
  13.3 +- 8.35% with random points, 13.7% grid, 3.02% Hammersley, 1.69% random resampling, and 0.02%
  with residual-based adaptive sampling (RAD). They note the sharp front at x = 0 near t = 1. This is the
  best published evidence that the uniform-point PINN fails here *because too few points sit in the
  front*, and that it can be fixed at higher cost.
* **Fair comparisons.** Grossmann, Komorowska, Latz, Schoenlieb, "Can physics-informed neural networks
  beat the finite element method?", IMA J. Appl. Math. 89(1) (2024) 143-174, doi:10.1093/imamat/hxae011,
  https://arxiv.org/abs/2302.04107: in their study PINNs did not beat FEM on solution time or accuracy.
  McGreivy & Hakim, "Weak baselines and reporting biases lead to overoptimism in machine learning for
  fluid-related partial differential equations", Nat. Mach. Intell. 6 (2024) 1256-1269,
  doi:10.1038/s42256-024-00897-5, https://arxiv.org/abs/2407.07218: 79% (60/76) of the articles that
  claimed to beat a standard method compared against a weak baseline. Both are already cited by
  docs/SCIML_PLAN.md for unit 37/48.

What a fair comparison measures (from McGreivy & Hakim's recommendations and Grossmann et al.'s
protocol, adapted): (1) the same error norm against the same independent reference, on the same
evaluation set; (2) cost at equal accuracy, or accuracy at equal cost, never one method's best
accuracy against the other's cheapest run; (3) the baseline must be a reasonable one (a second-order
limited FV scheme, not first-order upwind at a coarse grid); (4) training cost counted in full for the
PINN, because a PINN for one initial condition is not reusable for another (a new initial condition
means retraining, as a new FV run does); (5) one fixed cost model, not wall clock (see A7).

### A3. The reference: Cole-Hopf, evaluated stably

Hopf, "The partial differential equation u_t + u u_x = mu u_xx", Comm. Pure Appl. Math. 3 (1950)
201-230, doi:10.1002/cpa.3160030302; Cole, "On a quasi-linear parabolic equation occurring in
aerodynamics", Quart. Appl. Math. 9 (1951) 225-236, doi:10.1090/qam/42889 (both confirmed by search).

For u0 = -sin(pi x) on the whole line, with s = sqrt(4 nu t) and eta = s z:

    u(x, t) = - ∫ sin(pi (x - eta)) w(z) dz / ∫ w(z) dz,
    w(z)    = exp( -cos(pi (x - eta)) / (2 pi nu) - z^2 ).

Derived (not from a source): u0 is odd and 2-periodic, Burgers preserves both symmetries, so the
whole-line solution has u(±1, t) = 0 and equals the Dirichlet problem's solution. The FV solver can
therefore be periodic on [-1, 1].

Stable evaluation, **measured**:
* Subtract the maximum of the exponent before exponentiating (log-sum-exp), then use the trapezoid
  rule in z on [-12, 12]. The integrand is smooth and decays like exp(-z^2), so the trapezoid rule
  converges spectrally: at t = 1, 500 vs 1000 vs 2000 vs 4000 nodes agree to 2e-14 at 401 points.
* Without the shift the cos term alone reaches exp(1/(2 pi nu)) = exp(50) at nu = 0.01/pi, which is
  finite; overflow begins at 1/(2 pi nu) > 709.78, i.e. nu < 2.24e-4 (derived). So the naive form
  works on the benchmark, and a hidden test at nu = 1e-4 is what forces the stable form.
* Cost: 401 points x 2000 nodes is well under 0.1 s. Cell averages for the FV comparison: 4-point
  Gauss-Legendre per cell, 4 evaluations per cell.

### A4. The finite-volume scheme a learner can write

Textbook: LeVeque, *Finite Volume Methods for Hyperbolic Problems*, Cambridge University Press 2002
(https://depts.washington.edu/clawpack/book2/book.html). Its table of contents has section 12.5 "The
Lax-Friedrichs and Local Lax-Friedrichs Methods" and 12.8 "High-Resolution TVD Methods" (source); I did
not read the chapters themselves. The local Lax-Friedrichs flux is also called the Rusanov flux; I did
not find a source that uses both names together (**UNVERIFIED** naming).

Proposed scheme (prototyped):
* Periodic cells on [-1, 1], cell averages of u0 computed exactly
  ((cos(pi(x+dx/2)) - cos(pi(x-dx/2)))/(pi dx)).
* MUSCL: piecewise-linear reconstruction with the minmod limiter; Rusanov flux
  F = (uL^2 + uR^2)/4 - max(|uL|, |uR|)(uR - uL)/2.
* Viscous term: central second difference.
* Time: two-stage SSP Runge-Kutta (Heun), **fixed** step dt = T/ceil(T/dt0) with
  dt0 = min(0.4 dx / 1, 0.4 dx^2 / (2 nu)). A fixed step count keeps the cost an exact integer and
  removes step-size decisions near a threshold.

Measured work-precision, relative L2 over the 4 snapshots t = 0.25, 0.5, 0.75, 1 (vs Cole-Hopf point
values at cell centres; "cell-stage updates" = 2 x steps x N):

| nu | scheme | N=32 | 64 | 128 | 256 | 512 |
|---|---|---|---|---|---|---|
| 0.1/pi | Rusanov 1st | 9.8e-2 | 4.9e-2 | 2.5e-2 | 1.2e-2 | 6.0e-3 |
| 0.1/pi | MUSCL-minmod | 2.9e-2 | 9.4e-3 | 2.6e-3 | 6.9e-4 | 1.8e-4 |
| 0.01/pi | Rusanov 1st | 1.7e-1 | 1.2e-1 | 6.7e-2 | 3.2e-2 | 1.6e-2 |
| 0.01/pi | MUSCL-minmod | 1.1e-1 | 7.7e-2 | 3.8e-2 | 1.2e-2 | 4.3e-3 |

Steps at T = 1: nu = 0.1/pi: 41, 163, 652, 2608, 10431 (the explicit viscous limit, steps ~ N^2, so cost
~ N^3); nu = 0.01/pi: 40, 80, 160, 320, 1044 (advective limit until N = 512). MUSCL at nu = 0.1/pi has
order about 1.9 (error ratios 3.1, 3.6, 3.8); at nu = 0.01/pi it is pre-asymptotic until the front is
resolved.

Two measured subtleties worth a claim each:
* **Rusanov's numerical viscosity.** First-order Rusanov adds roughly a dx/2 of viscosity (a = max|u|
  = 1). It equals the physical nu = 0.01/pi when dx = 2 nu, i.e. N = 1/nu ≈ 314 (derived, standard
  modified-equation argument; I did not fetch a source for the a dx/2 coefficient, **UNVERIFIED** as a
  citation). Below that the first-order scheme is solving a more viscous problem; its smooth-looking
  front is the wrong front.
* **Cell averages vs point values.** At nu = 0.01/pi, t = 1, the MUSCL error against point values is
  1.30e-2 (N=256), 1.34e-3 (1024), 3.59e-4 (2048); against Cole-Hopf cell averages it is 1.04e-2,
  1.17e-3, 3.18e-4. Point vs average differ by 4.0e-3, 2.5e-4, 6.2e-5. So comparing a cell average
  with a point value inflates the FV error by about 15-30% here. Small, but it is a mismatch a careful
  report names.

### A5. A PINN that fits the budget (and what it cannot do)

Prototype (`pinn.jl`), **measured**:
* MLP (x, t) -> 12 -> 12 -> 1, tanh, 205 parameters.
* Initial and boundary conditions imposed exactly by the trial function
  u = -sin(pi x) + t (1 - x^2) N(x, t) (the Lagaris-style hard constraint; unit 47 cites Lagaris et al.).
  The loss is the mean squared residual u_t + u u_x - nu u_xx at the collocation points only, so there
  is no loss weight to tune.
* Forward pass carries four channels per unit (value, d/dx, d/dt, d2/dx2); the reverse mode through those
  channels is written by hand. Checked against central differences on 5 parameters: agreement to 7-9
  digits.
* Adam (lr 5e-3, beta 0.9/0.999), full batch, 400 uniform random collocation points, 2400 iterations,
  plain loops, no BLAS.
* Error: relative L2 over 201 x-points at the same 4 snapshot times.

| nu | seed | loss at it 400 -> 2400 | rel L2 at it 400 -> 2400 |
|---|---|---|---|
| 0.1/pi | A | 0.368 -> 0.0029 | 0.367 -> 0.0128 |
| 0.1/pi | B | 0.046 -> 0.0017 | 0.086 -> 0.0122 |
| 0.01/pi | A | 0.460 -> 0.0182 | 0.471 -> 0.243 (minimum 0.219 at it 1200) |
| 0.01/pi | B | 0.238 -> 0.0222 | 0.323 -> 0.271 (minimum 0.215 at it 800) |

With H = 16, 500 points, 3000 iterations, nu = 0.01/pi: the loss fell 35x (0.217 -> 0.0061) while
the error rose from 0.32 to 0.39. At nu = 1/pi and 0.1/pi the same run reached 0.009 and 0.011.

Runtime (this laptop, Julia 1.10.13, one thread): about 2.2 ms per iteration at H = 12 and 400 points,
so 2400 iterations take about 5.2 s per viscosity. The first ~5 s of each run were compilation plus the
gradient check: **wall clock that includes JIT compilation would have doubled the PINN's apparent
cost**, a concrete reason to count operations.

Honest verdict on feasibility:
* A PINN that *works* on the smoother problem (nu = 0.1/pi) fits in about 5 s. Two trainings (main nu and
  the robustness nu) plus FV sweeps and references total about 11-12 s, just over the 10 s budget.
  Options: 2000 iterations instead of 2400 (the error was 0.017 and 0.015 at 2000), or H = 10, or
  300 points. sindy already takes 16 s, so the budget is soft.
* A PINN that *succeeds* on the standard nu = 0.01/pi is **not** feasible in this budget. The published
  successes used about 1000x the work: Raissi et al. 3021 parameters, 10 000 points, L-BFGS, 60 GPU
  seconds; Wu et al. needed adaptive resampling (RAD) to get from 13% to 0.02%. The case must say this
  plainly: its PINN result at nu = 0.01/pi is a result *at this budget*, and the literature shows the
  error falls with much more work. The case does not show that PINNs cannot solve the benchmark.
* Why it fails, as an estimate the learner can make (see A8): the front at t near 1 has width
  about 2 nu / U ≈ 0.01 (U ≈ 0.6 the state next to the front, from the viscous shock profile
  u = -U tanh(U x / (2 nu)); derived), so 400 uniform points over [-1, 1] x [0, 1] put only about
  400 x 0.5 x 0.01/2 ≈ 1-2 points in the front for t > 0.5. The loss cannot see what no point samples.

### A6. Proposed design (one concrete case)

**Title.** PINN or finite volume for viscous Burgers: what does each cost to reach 2% error, and what
happens at the benchmark viscosity?

**Question.** For u_t + u u_x = nu u_xx on [-1, 1], u0 = -sin(pi x), zero boundary values, t in [0, 1]:
at nu = 0.1/pi, which of a MUSCL-Rusanov finite-volume solver and a physics-informed network reaches a
relative L2 error of at most 2e-2 (over t = 0.25, 0.5, 0.75, 1, against the Cole-Hopf solution) with
fewer floating-point operations, and by what factor? Does the answer, and does the PINN's own evidence of
convergence (its loss), survive at the benchmark viscosity nu = 0.01/pi with the same budget?

**QoI.** (1) Operations to reach 2e-2 for each method at nu = 0.1/pi; FV by the smallest N on the grid
32..512 that meets it, PINN by its fixed budget (H = 12, 400 points, 2000-2400 iterations) if it meets
it. (2) The cost ratio PINN/FV, and the FV cost at the PINN's final error (log-log interpolation on the
FV work-precision line, which is smooth). (3) At nu = 0.01/pi: the same quantities, the PINN's error and
loss at checkpoints every 200 iterations, and the loss-reduction factor against the error-reduction
factor.

**Accuracy.** Errors quoted to two digits. Threshold decisions must sit far from 2e-2: measured
nearest values are FV 2.95e-2 / 9.4e-3 (nu = 0.1/pi, N = 32/64) and 3.78e-2 / 1.19e-2 (nu = 0.01/pi,
N = 128/256); PINN 1.2-1.3e-2 (nu = 0.1/pi) and 0.22-0.27 (nu = 0.01/pi). The cost ratio is quoted to
one significant digit (an order of magnitude), because PINN training is chaotic.

**Expected answers (from the prototype; to be re-measured by the reference).**
* FV at nu = 0.1/pi: MUSCL N = 64, 20 864 cell-stage updates, about 0.7 Mflop at ~35 flop per
  cell-stage. PINN: about 4.7 kflop per point per iteration (A7) x 400 x 2400 ≈ 4.5 Gflop. Ratio about
  6e3. At equal cost (4.5 Gflop) the FV grid would be N ≈ 1100 (cost ≈ 2.8 N^3 at this nu), error about
  2e-5 by the fitted order 2. So **FV wins by three to four orders of magnitude** at this accuracy.
* At nu = 0.01/pi: FV needs N = 256 (163 840 cell-stage updates, ~6 Mflop); the PINN does not reach
  2e-2 at all; its loss falls 10-35x while its error stays at 0.2-0.4.

**Holes (6, one stage, capstone scaffolding).**
1. `colehopf(x, t, nu)`: the scaled trapezoid rule with the exponent's maximum subtracted.
   Hidden tests: oddness and u(±1, t) = 0; t -> 0 returns u0; nu = 1e-4 returns finite values; a
   finite-difference PDE residual at a smooth point; the max-slope value (once confirmed).
2. `muscl_rusanov_flux(um, u0, up, upp)`: minmod reconstruction and Rusanov flux. Hidden tests:
   consistency F(u,u,u,u) = u^2/2, the limiter's zero slope at an extremum, TVD on a step.
3. `fv_rhs!` and `ssprk2!` (flux differences, central viscous term, Heun step). Hidden tests: exact
   conservation of the sum on a periodic grid (to rounding), order about 2 at nu = 1/pi on smooth data,
   order 1 if a mutant drops the reconstruction.
4. `forward_channels(p, x, t)`: network value and its x, t, xx derivatives, and the trial function.
   Hidden tests against central differences of the network; the trial function meets the initial and
   boundary conditions exactly.
5. `loss_and_grad!(g, p, X, T, nu)`: hand-written reverse mode through hole 4. Hidden test: central
   differences on random parameters (the prototype agreed to 7-9 digits); a test on a trivial network
   whose residual is known in closed form.
6. `adam!(p, g, m, v, k; lr)`: hidden test on a quadratic with known iterates.

The template study.jl gives only the operating point (nu values, snapshot times, grids, H, points,
iterations, seeds) and the cost model, as poisson's does.

**The planted trap.** The PINN's training loss is the obvious convergence evidence, and it keeps
falling. At nu = 0.1/pi loss and error fall together, which teaches the learner to trust the loss. At
nu = 0.01/pi the loss falls 10-35x while the error against Cole-Hopf stays near 0.2-0.4 and even rises
(measured, 2 seeds and 2 sizes). A report that judges the PINN by its loss, or by its residual at the
training points, is wrong. Second, smaller trap: first-order Rusanov looks smooth and converges, but
below N ≈ 314 its numerical viscosity exceeds nu = 0.01/pi, so it is solving a different PDE; only the
comparison with Cole-Hopf shows it. Both match unit 48's "small loss, large error" section.

**A-priori estimate (before any PINN code).** "How many of the 400 uniformly placed collocation points
fall inside the front |x| < 2 nu / U for t > 0.5, at nu = 0.01/pi, with U ≈ 0.6?" Expected about 1 to 2
(derived above). The measured value is a count on the student's actual points, so it is an exact claim.
Alternative estimate: the N at which Rusanov's numerical viscosity a dx / 2 equals nu (≈ 314).

**Robustness check (expected to fail).** Re-run both methods unchanged at the benchmark nu = 0.01/pi.
The FV verdict holds (N = 256 reaches 1.2e-2). What fails is the PINN's claim to reach 2e-2 in this
budget, and the PINN's loss as evidence: loss down 10-35x, error 0.2-0.4. The report must say what would
fix it and at what cost, citing Wu et al. (adaptive sampling, 0.02% error) and Raissi et al. (6.7e-4 at
about 1000x this work), not claim that PINNs cannot solve the problem.

**Cost model (operations, never time).** Stated in study.jl and fixed:
* FV: a fixed number of flops per cell per Runge-Kutta stage (about 35: two minmods, two reconstructed
  states, the flux, the viscous stencil, the stage update). The number of cells times stages times steps
  is an exact integer.
* PINN: flops per collocation point per iteration from the network size. For 2 hidden layers of width H,
  with tanh counted as a fixed c_tanh (say 20) flops: forward with 4 channels about 8 H^2 + 30 H +
  H c_tanh... and reverse about 16 H^2 + 30 H, so about 24 H^2 + 60 H + 2 H c_tanh + 40 per point
  (H = 12: about 4.7 kflop). The derivation goes in study.jl; the counts must be integers derived from
  H, never measured. **UNVERIFIED**: the exact per-unit constants; the reference should count them from
  its own loops.
* Adam: about 10 flops per parameter per iteration (negligible).
* Reference: Cole-Hopf evaluations are verification, not counted.

**Claims (sketch, 30-40).** nu values, grids, snapshot times, H, number of parameters, collocation
points, iterations; Cole-Hopf quadrature agreement between node counts; max |u_x| and its time; FV
conservation error; MUSCL fitted order at nu = 0.1/pi (N = 64..256) and at nu = 1/pi; Rusanov fitted
order; the smallest N meeting 2e-2 per scheme and nu; FV operations there; the point-vs-average
difference at N = 256; the Rusanov crossover N (estimate) and measured; PINN gradient-check relative
error; PINN error and loss at the last checkpoint, per nu; PINN operations; cost ratio; FV cost at the
PINN's error; FV error at the PINN's cost; at nu = 0.01/pi: loss-reduction and error-change factors,
minimum error and its iteration; the number of collocation points in the front; choice words
(`fv`, `pinn`, `holds`, `fails`).

**Runtime estimate.** Measured pieces: two PINN trainings ~5.2 s each at 2400 iterations (~4.4 s at
2000); FV sweeps over N = 32..512 at both nu with snapshots in one run: ~0.6 s (dominated by N = 512 at
nu = 0.1/pi, 10 431 steps); Cole-Hopf references for FV cell averages and PINN evaluation: < 0.5 s.
Total about 10-12 s plus compilation. If more seeds are wanted for the PINN (to report a spread rather
than one run), each costs ~5 s more.

**Main risks.**
1. **Chaotic training.** As in ude, a correct implementation that sums in another order ends at a
   different error. Acceptance bounds on PINN errors need calibration over rounding-level variants, with
   the range stated. Margins look large (0.012 vs 0.02; 0.2-0.4 vs 0.02), but the 0.1/pi margin is less
   than a factor 2, and I measured only two seeds. Could fall back to a looser target (5e-2) if the
   calibration shows outliers.
2. **Cross-platform bits.** tanh, exp, sin, cos, log come from Julia's own Base.Math implementations,
   which I believe are pure Julia and OS-independent (**UNVERIFIED**). Some use `muladd`, which LLVM may
   fuse into an FMA on CPUs that have one, so a CPU without FMA could give different bits
   (**UNVERIFIED**). Windows and Linux on the same x86-64 CPU should agree. Use plain loops with a fixed
   order, never BLAS (OpenBLAS picks kernels per CPU and their summation order can differ).
3. **Runtime** at the edge of the budget (above).
4. **Scope honesty.** The PINN is 1000x smaller in work than the published ones, so its failure at
   nu = 0.01/pi says "at this budget". The rubric must reward saying so and penalize "PINNs fail on
   Burgers".
5. **The hand-written reverse mode** through second derivatives is the hardest hole in the course
   (the prototype took about 80 lines). Consider giving the forward channels and asking only for the
   reverse sweep, or splitting hole 5 into the output/ansatz part and the layer part.
6. **Reuse of the scicomp FV program.** COURSES_PLAN.md says the capstone's FV reference is the scicomp
   program's solver "verified once". That program does not exist yet; this design has the learner write
   the FV solver as holes 2-3. If the program is built first, holes 2-3 could become "bring your
   verified solver".

---------------------------------------------------------------------------------------------------

## Part B. Case #7: Bayesian calibration with a learner-written sampler

### B1. Sources

* Metropolis-Hastings with asymmetric proposals: Hastings, "Monte Carlo sampling methods using Markov
  chains and their applications", Biometrika 57(1) (1970) 97-109, JSTOR 2334940
  (https://www.jstor.org/stable/2334940; DOI 10.1093/biomet/57.1.97 is **UNVERIFIED**).
* HMC: Neal, "MCMC using Hamiltonian dynamics", in *Handbook of Markov Chain Monte Carlo* (Brooks,
  Gelman, Jones, Meng, eds.), CRC, doi:10.1201/b10905, https://arxiv.org/abs/1206.1901 (sources disagree
  on 2010 vs 2011 for the handbook).
* Split-R-hat and its failure modes: Vehtari, Gelman, Simpson, Carpenter, Buerkner, "Rank-normalization,
  folding, and localization: An improved R-hat for assessing convergence of MCMC", Bayesian Analysis
  16(2) (2021) 667-718, doi:10.1214/20-BA1221, https://arxiv.org/abs/1903.08008. Their "R-hat" is
  always split-R-hat (from Gelman et al., BDA3, 2013). Rank normalization needs the inverse normal CDF,
  which is not in Julia's stdlib (SpecialFunctions' erfinv), so the case uses classic split-R-hat and
  says so.
* ESS by autocorrelation: Geyer, "Practical Markov chain Monte Carlo", Statistical Science 7(4) (1992)
  473-483, doi:10.1214/ss/1177011137: the initial positive and initial monotone sequence estimators
  (pairs Gamma_k = gamma_2k + gamma_2k+1, truncated at the first non-positive pair; monotone version
  takes running minima). Secondary sources only (R `mcmc::initseq` docs,
  https://search.r-project.org/CRAN/refmans/mcmc/html/initseq.html); full paper not read.
* Optimal RWM scaling: Roberts & Rosenthal, "Optimal scaling for various Metropolis-Hastings
  algorithms", Statistical Science 16(4) (2001) 351-367, doi:10.1214/ss/1015346320: proposal scale
  2.38/sqrt(d) posterior sd, acceptance 0.234 in high dimension, 0.2-0.3 near optimal for d >= 6 (via
  secondary sources). The low-dimension figures (acceptance about 0.44 for d = 1; efficiency about
  0.3/d) are what I remember from the same literature: **UNVERIFIED**.
* Validating a sampler by coverage over simulated data sets: Talts, Betancourt, Simpson, Vehtari,
  Gelman, "Validating Bayesian inference algorithms with simulation-based calibration",
  https://arxiv.org/abs/1804.06788. (The case's coverage-over-seeds is the simpler interval-coverage
  version of this idea, with a fixed true parameter instead of draws from the prior; that difference
  must be stated: frequentist coverage at one parameter value is not guaranteed to be 90% for a Bayesian
  interval. With the weak prior below it came out 37-38 of 40.)
* Posterior predictive checks: Gelman, Meng, Stern, "Posterior predictive assessment of model fitness
  via realized discrepancies", Statistica Sinica 6 (1996) 733-807 (**UNVERIFIED**: not searched; from
  memory), and BDA3 chapter 6.
* Deterministic RNG: SplitMix64 from Steele, Lea, Flood, "Fast splittable pseudorandom number
  generators", OOPSLA 2014 (**UNVERIFIED**: search found no record of the paper; the constants I used
  are the ones in Vigna's public splitmix64.c, https://prng.di.unimi.it/splitmix64.c, not fetched).
  xoshiro256**: Blackman & Vigna, "Scrambled linear pseudorandom number generators", ACM TOMS 47(4)
  (2021), doi:10.1145/3460772, https://arxiv.org/abs/1805.01407. Box-Muller: Box & Muller, Ann. Math.
  Stat. 29 (1958) 610-611 (**UNVERIFIED**, from memory).

### B2. Recommended RNG

SplitMix64: one UInt64 state, `s += 0x9e3779b97f4a7c15`, then two xor-shift-multiply rounds. It is
five lines, uses only wrapping 64-bit integer arithmetic (identical on every platform), and is good
enough for a teaching MCMC. Uniform in [0, 1): `(x >> 11) * 2^-53`. Normal: Box-Muller from two
uniforms, `sqrt(-2 log(1 - u1)) * cos(2 pi u2)` (1 - u1 avoids log(0)). Each chain and each data set
gets its own seed (e.g. data seed s, chain seed 1000 s + c), written in the brief. xoshiro256** is the
stronger alternative (Julia's own default `Xoshiro` is xoshiro256++, but its seeding and stream are not
promised stable across Julia versions, which is why CLAUDE.md forbids the default stream). The hole's
hidden test pins the first outputs for a fixed seed; the authoring team must take the reference values
from Vigna's C file, not from my prototype (**UNVERIFIED** values).

Floating-point caveat: Box-Muller and the accept test use log, cos, exp. Same caveat as A6 risk 2.
Integers from the generator are exact everywhere; only the transformations carry the libm risk.

### B3. Proposed design

**Title.** How long is the half-life? Calibrating a decay model by MCMC, and checking the sampler
against the exact posterior.

**Model and data.** A tracer decays as y_i = A exp(-k t_i) + e_i, e_i ~ N(0, sigma^2), sigma = 1 known,
t_i = 0, 1, ..., 15 (16 observations; prototype also used 8). True A = 10, k = 0.3 (half-life
ln 2/0.3 = 2.31). Priors: A ~ N(10, 5^2) (untruncated, so A can be integrated analytically), k ~
Exponential(mean 1). QoI: the half-life t_half = ln 2 / k.

Why this model: given k the model is linear in A with a Gaussian prior, so A integrates out in closed
form and the **exact** marginal posterior of k (hence of t_half) is a 1D integral. A trapezoid rule in
log k with log-sum-exp gives the posterior mean, sd and quantiles of t_half to 1e-10 or better, which is
the verification oracle for the samplers. (In the prototype I used a 2D grid on (A, k): the mean
changed by 5e-12 between 400^2 and 800^2 points; the 1D analytic version is cheaper and is what the
case should use.) A and k are strongly correlated in the posterior, so an isotropic random walk mixes
slowly, which gives HMC something real to win.

**Question.** For one fixed data set: what are the posterior mean of t_half and its 90% credible
interval, with Monte Carlo standard error at most 1% of the mean, and which of random-walk Metropolis
and HMC gets there with fewer model evaluations? Then, over 40 synthetic data sets (seeds 1..40) from
the true parameters: how many of the 90% intervals contain the true half-life? Does that survive a
detector with a constant background?

**Accuracy target.** MCSE(mean t_half) <= 0.01 x mean, with MCSE = posterior sd / sqrt(ESS); the
sampler's mean must agree with the quadrature mean within 3 MCSE. Coverage is a count out of 40;
binomial sd at p = 0.9 is about 1.9, so 33-40 are consistent with 90% and the brief should say that a
difference of one or two is not evidence.

**Holes (7, two stages).**
Stage 1 (model and oracle):
1. `splitmix!`, `uniform`, `normal` (the RNG). Hidden tests: pinned first outputs, mean and variance of
   10^5 normals within derived bounds (4 sd of the sampling error).
2. `logpost(theta, y)` in unconstrained coordinates theta = (A, log k), **including the Jacobian
   term log k**, and `grad_logpost`. Hidden tests: gradient vs central differences; logpost
   differences against a hand-computed value; the Jacobian (a mutant without it must fail).
3. `posterior_t_half(y)`: the exact marginal by analytic A-integration and the trapezoid rule in log k
   (mean, sd, 5% and 95% quantiles by interpolating the cumulative integral). Hidden tests: a conjugate
   special case with a closed form; convergence in the number of nodes.
Stage 2 (samplers and diagnostics):
4. `mh_step(rng, x, logp, propose, logq)`: general Metropolis-Hastings with the proposal-density
   correction. Hidden tests on 1D targets with asymmetric proposals (e.g. an exponential target with a
   multiplicative proposal), checked against exact moments over a long chain with derived tolerances.
5. `hmc_step(rng, theta, logp, grad, eps, L)`: momentum draw, leapfrog, accept by the Hamiltonian
   change. Hidden tests: leapfrog reversibility to rounding, energy error O(eps^2) on a Gaussian
   (slope 2 +- 0.1), exact moments of a 2D correlated Gaussian.
6. `split_rhat(chains)`: BDA3 split-R-hat. Hidden tests: identical chains give a known value; chains
   with shifted means give > 1.1.
7. `ess(chains)` and `mcse`: autocorrelations summed with Geyer's initial monotone sequence, pooled over
   chains. Hidden tests: an AR(1) series with known integrated autocorrelation time
   (ESS = n (1 - rho)/(1 + rho)), within a derived tolerance.

**The planted trap (measured).** k must stay positive, so the natural proposal is multiplicative,
k' = k exp(s z). That proposal is asymmetric in k: the acceptance ratio needs the Hastings factor
k'/k (equivalently, sampling log k needs the Jacobian). The textbook ratio pi(x')/pi(x) without it
samples pi(k)/k instead. In the prototype (8 observations, 4 chains x 20 000, multiplicative proposals
on both A and k, scale 0.15):

| | acceptance | ESS (4 chains) | mean t_half | error / MCSE |
|---|---|---|---|---|
| with Hastings factor | 0.418 | 3616 | 1.8904 | -0.47 |
| without it | 0.419 | 3525 | 1.9805 | +15.0 |

Quadrature: mean 1.89309, sd 0.3467. The wrong chain has the same acceptance rate and the same ESS, and
R-hat would be 1.00: every diagnostic the learner wrote says "converged". It is wrong by 4.6% of the
mean (0.26 posterior sd, 15 MCSE), which breaks the 1% target. Only the comparison with the exact
posterior catches it. That is the case's lesson: convergence diagnostics test mixing, not correctness.
Second trap: reporting the Monte Carlo error as sd / sqrt(number of draws) instead of sd / sqrt(ESS)
(here 80 000 draws vs ESS about 3600, a factor of about 4.7 too optimistic).

**A-priori estimate.** "Before running a sampler: from a Laplace (quadratic) approximation at the mode,
the posterior sd of t_half is about X. How many effective draws does MCSE <= 1% of the mean need, and,
with a random-walk efficiency of about 0.3/d in d = 2 dimensions (**UNVERIFIED** constant), how many
iterations?" With sd/mean ≈ 0.18 (8 obs; smaller with 16) ESS ≈ (0.18/0.01)^2 ≈ 330 and iterations
≈ 330 / 0.15 ≈ 2200. The measured ESS per iteration was about 3616/72 000 ≈ 0.05, three times worse
than the estimate, because the posterior of (A, k) is correlated and the proposal is isotropic. The gap
is the point of the estimate.

**Robustness check (expected to fail), measured with the quadrature oracle.** Add a constant detector
background b to the data (the fitted model has none). Coverage of the 90% interval of t_half over 40
data sets:

| background b | 8 observations (t = 0..7) | 16 observations (t = 0..15) |
|---|---|---|
| 0 | 37/40 | 38/40 |
| 0.5 (5% of A) | 35/40 | 32/40 |
| 1.0 (10% of A) | 28/40 | 8/40 |
| 2.0 | not run | 0/40 |

Recommended check: b = 1.0 with 16 observations, coverage 38 -> 8 of 40. Instructive detail: more data
make the misspecified model *more confidently wrong* (8 observations: 28/40; 16: 8/40). The posterior
predictive check is what should flag it: a statistic such as the mean of the last quarter of the
observations, with its posterior predictive p-value. **UNVERIFIED**: I did not prototype the p-values;
the reference must confirm the check detects b = 1.0 in most data sets and not b = 0.

**Cost model (operations, never time).** One unit = one evaluation of the model at all n observation
times (n exponentials). RWM: 1 unit per iteration. HMC: one gradient-with-value per leapfrog step,
counted as 2 units (the exponentials are shared, and the gradient adds two inner products; the
convention is stated, **UNVERIFIED** as a general rule: Griewank & Walther's cheap-gradient bound
allows up to about 4-5x, so state it as a choice). Work to target = units to reach ESS needed for
MCSE <= 1%. Quadrature: counted separately (n x nodes) and reported, since it is the cheaper exact
method in 1D: a third, honest answer to "which method", and the reason MCMC is only needed in more
dimensions.

**Claims (sketch, 30-40).** n, t grid, sigma, priors, true A and k, true t_half; quadrature mean, sd,
5%/95% quantiles and node-convergence difference; for RWM and HMC: step size, acceptance, split-R-hat,
ESS, ESS per unit, MCSE, mean, |mean - exact|/MCSE, units to target; the wrong-ratio chain's mean,
acceptance, ESS and error in MCSE; draws/ESS ratio; coverage at b = 0 and b = 1 (40 data sets, from the
quadrature oracle, with the closest interval endpoint to the true value as a margin claim); PPC p-values
(median over data sets) at b = 0 and b = 1; estimate vs measured iterations; choice words.

**Runtime estimate (measured pieces).** 80 000 RWM iterations with 8 observations: about 0.09 s after
compilation. One study: RWM and HMC on the main data set (4 chains each, 20 000 iterations, HMC with
L about 10): about 0.5-1 s; the wrong-ratio run: 0.1 s; coverage at two backgrounds over 40 data sets
from the 1D quadrature: well under 1 s if done in 1D (my 2D-grid prototype was slow, about 3 minutes,
because it used a 300 x 600 grid with an untyped closure: do not do coverage by 2D grid or by MCMC on
all 40 sets unless timed). If coverage must use the student's MCMC (the plan says "coverage over a
fixed seed set"), 40 x 4 chains x 10 000 RWM iterations x 16 observations ≈ 1-2 s. Total 2-4 s.

**Main risks.**
1. **Decisions near a threshold.** Coverage counts are "true value inside an interval" decisions. With
   the quadrature oracle the interval endpoints are smooth deterministic functions of the data, so the
   study should report the smallest |endpoint - true| over the 40 sets as a margin (as poisson does
   for its stopping decisions). If coverage uses MCMC intervals, endpoints carry Monte Carlo error and
   a near-miss can flip between correct implementations that consume random numbers in another order;
   then acceptance bounds must be ranges, not exact counts.
2. **Geyer truncation** is a threshold decision (first non-positive pair sum). ESS should be claimed to
   two digits at most, and acceptance tests bound it by ranges.
3. **RNG-order dependence.** A correct sampler that draws the proposal and the accept uniform in another
   order gives different chains. The hole spec must fix the order of draws (proposal coordinates first,
   then the accept uniform; momentum before leapfrog), or acceptance tests must be statistical with
   derived bounds.
4. **libm and FMA** (same as A6 risk 2).
5. **HMC advantage is not measured.** I did not prototype HMC. In 2D with strong correlation, HMC with
   a fixed eps and L may win by a few times per unit, or lose if eps is poorly chosen. The question asks
   which wins, so either answer is acceptable, but the reference must measure it before the brief is
   written.
6. **Coverage is not a Bayesian guarantee** at a fixed true parameter (see B1); the brief must say what
   coverage over seeds does and does not test (it tests the computation plus the prior's influence; SBC
   with parameters drawn from the prior is the exact test).

---------------------------------------------------------------------------------------------------

## Summary of what is verified, measured and unverified

* Verified from sources: the Raissi benchmark setup and numbers; Wu et al.'s Burgers sampling results;
  the bibliographic details of Krishnapriyan, Wang-Sankaran-Perdikaris, Rahaman, Grossmann, McGreivy &
  Hakim, Hopf, Cole, Basdevant (bibliographic only), Vehtari et al., Roberts & Rosenthal
  (bibliographic + 0.234/2.38 via secondary sources), Neal, Geyer (via secondary sources), Talts et al.,
  Blackman & Vigna.
* Measured (prototype, one machine, Julia 1.10.13): Cole-Hopf quadrature convergence and the 152.005
  max slope; FV work-precision tables; cell-average vs point mismatch; PINN gradient check, errors,
  losses and timings at three viscosities and two seeds; Hastings-trap bias; coverage under background.
* UNVERIFIED: the "152.00516 at 1.6037/pi" Basdevant sentence; journal versions of the Wang-Teng-
  Perdikaris and Wang-Yu-Perdikaris papers; the Rusanov naming in LeVeque; the a dx/2 numerical-viscosity
  citation; low-dimension RWM efficiency constants; Hastings DOI; Gelman-Meng-Stern; Box-Muller and
  SplitMix64 citations and test vectors; that Julia's tanh/exp/log/sin/cos are OS-independent and how
  FMA affects them; the per-unit flop constants of the PINN cost model; PPC p-values; HMC's advantage.
