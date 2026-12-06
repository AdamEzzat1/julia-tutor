# Authoring a case project

docs/CASES.md says what a case is and what the tools check. This page is
the order of work and the mistakes the eight built cases made on the way,
so the next case does not repeat them. Each rule says why; most were found
by a failing check, a CI run on another platform, or a reviewer.

Pick the nearest built case as the model before writing anything:
`poisson` for a one-stage capstone with a cost model, `sindy` or `ident`
for noisy data from a seeded generator, `ude` for chaotic training, `heat`
or `robertson` for time stepping.

## 1. Design (before any code)

Write these down first. If one is missing, the case is not ready to build.

* **The question, its quantity of interest and the required accuracy.**
  "Which solver reaches 0.1 x the discretization error with the fewest
  operations, N = 15 to 255?" names all three. "Compare solvers" names none.
* **The trap.** Something that looks right and is wrong, which the hidden
  tests catch: the eigenvector right-hand side that lets CG finish in one
  iteration, a bounded energy error that hides phase drift.
* **The robustness re-check, and its expected verdict.** A verdict of
  "fails" is a result the report must explain (robertson, ude, sindy,
  poisson). Decide it from a measurement, not from what would be neat.
* **The a-priori estimate** the learner commits before running the study,
  and the claim it is compared with.
* **Work by a cost model, never wall-clock time.** Count operations with
  fixed per-operation costs in the given block of study.jl. Timing is not
  reproducible and cannot be checked to the digit.
* **A runtime budget.** study() runs twice in every report check and in
  `case verify` with every study mutant. Keep it under about 10 s
  single-threaded (poisson: 3.5 s).
* **Determinism.** No clock. Randomness only from StableRNGs with fixed
  seeds (Julia's default stream changes between minor releases). Plain
  loops instead of BLAS calls whose summation order can differ by machine.

## 2. Reference kit and its visible tests

* **Every tolerance is derived or labelled measured.** Write the derivation
  in a comment (an error bound, (p+1) eps kappa, a Gershgorin bound on the
  condition number), or write "measured x on the reference; bound y" with
  the margin. Check the derivation numerically: two of poisson's first
  condition-number comments were wrong and only measuring found it.
* **Exact counts need a measured margin.** An iteration count or a
  thresholding decision can be tested with `==` only if the closest
  stopping decision over every solve is far from its threshold compared
  with rounding drift. Measure that distance and write it next to the test
  (poisson: 2.9e-3 relative against ~1e-12; sindy degree 2: 2.4e-4). When
  a decision sits near its threshold (sindy degree 3: 3.2e-7), test a range.
* **Linux rounds differently from Windows.** CI runs Linux; we author on
  Windows. Anything that depends on the last bits fails there first. The
  BFGS check in ude passed on Windows and failed on CI because an Armijo
  line search cannot resolve the gradient below about sqrt(2 lambda eps
  |L*|): write test losses so that their minimum is 0 (shift the
  quadratic), and the check becomes exact on both.
* **Test what the outer algorithm cannot see.** PCG gives the same iterates
  for any scaling of the preconditioner M, so a docstring that is off by a
  factor omega passes every PCG test. Test M z = r directly against a dense
  M. In general, test a component on its own whenever its caller is
  invariant to some error in it.
* Do not reassign a variable a closure captures (use N31, N63, not N);
  do not index a banded matrix when you mean the full one in a fill-in test.

## 3. Holes

* Each hole is a long-form `function ... end` whose docstring is the whole
  spec, with trivial bodies in holes.toml (at least one; the built cases use
  three), and every one must fail a visible test (`tutor holemap <p> --check`).
* Put holes on the concept being taught, not on boilerplate.
* The capstone has one stage and the least scaffolding; earlier cases fade
  over two stages.

## 4. measure.jl

* **Never call a hole at top level.** measure.jl must finish on the stage-1
  starter, where every hole is `error("TODO")`. Build fixtures from
  constructors and given functions, or hard-code measured constants
  (ident's `MU`). The test "measure.jl finishes on every stage-1 starter"
  in test/runtests.jl guards this.
* **Required keyword arguments break inference queries.**
  `Base.return_types(f, (T,))` returns `Union{}` when `f` has a required
  keyword. Infer through a small wrapper that passes the keyword, and name
  the wrapper with `!` if it mutates (`cg_tol!`), or JT003 flags it.

## 5. Explain fixtures

Each fixture breaks one hole, and its "Start here" line must name that hole.
Regenerate the goldens with `tutor fixtures <p>` and read every one.

## 6. case.toml

* Check the unit numbers against `course/courses/<course>.toml` (poisson's
  first draft named the wrong four units).
* **Claims.** An integer written without a decimal point must match
  exactly; otherwise the tolerance is half a unit in the last written digit.
  Set `min_digits` where a coarse answer would be wrong. A nonzero `rtol` or
  `atol` needs its derivation in `why`.
* **Evidence groups with `same_paragraph` stay inside one section.** A
  paragraph cannot span two `##` sections, so a group that mixes sections
  can never be satisfied.
* **Study mutants.** Each `find` snippet must occur exactly once in the
  reference study. Before adding one, check that the claim it changes is
  pinned by an acceptance test; otherwise it survives and verify fails.
  Two poisson mutants were untestable for a real reason (PCG wins at both
  ends whatever the mutant does) and were replaced, not forced.
* **Prose.** No filler words (`FILLER` in src/course.jl: robust, crucial,
  notably, simply, note that, moreover, ...) and no em dashes; verify
  rejects them. Every acceptance testset needs its prose in `[behaviours]`.

## 7. Acceptance tests

* The checker includes the learner's study.jl and then the acceptance file
  **in the same module**. Prefix every helper with `acc_` so a learner's
  own function names cannot collide, and never shadow Base (`close`,
  `first`, `last` all did).
* Every claim id must appear in the report milestone's acceptance file:
  that is what pins down what each claimed quantity means.
* Recompute key values independently with the `acc_` helpers rather than
  comparing the study with itself.

## 8. study.jl and the report

* `study()` returns a `Dict{String,Any}` keyed by claim id (not a
  NamedTuple), with unrounded values. Rounding is the report's job; a
  rounded value makes the claim tolerance meaningless.
* Its docstring defines every claim. The template is the given block, that
  docstring and `error("TODO: write study")`.
* Do not name locals after Base functions (`first`, `last`).
* The reference report claims only what the study measured. Poisson's first
  draft explained a result by memory traffic that nothing measured; it was
  rewritten. State the conclusion's scope (these algorithms as written, this
  cost model, exponents fitted on three grids).
* report_fixtures.toml: each fixture is an edit of the reference report
  with the exact findings the checker must give. Cover every finding code
  the case can produce.

## 9. Wiring

* `course/courses/<course>.toml`: the project in `projects`, and
  `project:<p>` in the outcomes it assesses (`assessed_by`); remove the
  item from `planned`.
* `web/src/views/Cases.tsx`: the `BUILT_CASES` entry (site.test.ts checks
  it against the generated pages).
* `tutor case site` (generates site/case-<p>.qmd) and `tutor site-data`.
* docs/CASES.md table row, docs/COURSES_PLAN.md status, the CLAUDE.md
  milestone note.

## 10. Verification, in this order

```
tutor check <every new .jl>                 # zero WARN in reference, measure.jl, study, acceptance
tutor scaffold <p> --check; tutor holemap <p> --check; tutor baseline <p> --check; tutor fixtures <p> --check
tutor case verify <p> --sandbox=docker      # --sandbox=none only if Docker is unavailable; say so in the PR
tutor case site --check; tutor site-data --check
TUTOR_FAST=1 julia_pinned --project=. test/runtests.jl
npm --prefix web test && npm --prefix web run build
```

Run one Julia process at a time on an author machine: concurrent runs share
one depot and its precompile cache. On Windows, run `.\tutor.ps1` from the
repo root.

## 11. Review and the PR

Before calling it done, give each role in CLAUDE.md's table a pass over the
case, at least the numerical analyst, test engineer, skeptic and
plain-language editor, and record objections and resolutions in the
session report. Say plainly what was not verified (container verify,
pilot, human review of hints and rubric).
