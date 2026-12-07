# The poisson case study (reference). Which solver reaches the
# discretization error's accuracy with the fewest floating-point
# operations, as the grid is refined: banded Cholesky, conjugate gradients,
# or CG preconditioned by SSOR?
#
# `tutor case check <dir> 2` loads this file into a module where the
# package is `PoissonKit`, runs the acceptance tests, and calls `study()`
# twice in fresh processes. Nothing here reads a clock: work is counted in
# floating-point operations by the cost model below, so the answer is the
# same on every machine. Every array operation is a plain loop.

using PoissonKit

# ---- the operating point (given) ----------------------------------------------------------------
const GRIDS = [15, 31, 63, 127, 255]      # interior points per side; h = 1 / (N + 1)
const TARGET = 0.1                        # algebraic error at most TARGET x the discretization error
const TOL_FACTOR = 0.1                    # iterative solvers stop at relative residual TOL_FACTOR h^2
const LOOSE_FACTOR = 1.0                  # ... the looser stop the verification shows is not enough
const FIT_GRIDS = [63, 127, 255]          # the growth exponents are fitted on these grids
const N_RHS = 20                          # right-hand sides sharing one matrix (the robustness check)
omega_sor(N) = 2 / (1 + sin(pi * grid_h(N)))   # SSOR's relaxation: the SOR optimum for this matrix

# ---- the cost model (given): floating-point operations, a multiply or an add or a divide or a
# square root counting one each; loop control and indexing are free. ----------------------------
const FLOPS_APPLY = 6                     # per unknown: 4u, four neighbours, times 1/h^2
const FLOPS_SSOR = 11                     # per unknown: two sweeps of five, and the scaling
const FLOPS_CG_SETUP = 11                 # per unknown: A x, r = b - A x, r . r, norm(b)
const FLOPS_CG_ITER = 16                  # per unknown: A p, p . q, two axpys, r . r, the new p
const FLOPS_PCG_SETUP = 24                # per unknown: as CG without r . r, plus M^-1 r, r . z and norm(r)
const FLOPS_PCG_ITER = 29                 # per unknown: as CG without r . r, plus M^-1 r, r . z and norm(r)

"""
    flops_cholesky(N) -> Int

Operations of `band_cholesky!` on the N^2 x N^2 five-point matrix with
bandwidth p = N: for column k, with m = min(p, n - k) entries below the
diagonal, one square root, m divisions and m (m + 1) / 2 updates of two
operations each.
"""
function flops_cholesky(N)
    n, p = N * N, N
    s = 0
    for k in 1:n
        m = min(p, n - k)
        s += 1 + m + m * (m + 1)
    end
    return s
end

"""
    flops_band_solve(N) -> Int

Operations of `band_solve!` with that factor: per column, one division
and 2m operations forward, 2m operations and one division back.
"""
function flops_band_solve(N)
    n, p = N * N, N
    s = 0
    for k in 1:n
        s += 2 + 4 * min(p, n - k)
    end
    return s
end

"""`flops_cg(N, its)`: operations of `cg!` doing `its` iterations."""
flops_cg(N, its) = N * N * (FLOPS_CG_SETUP + FLOPS_CG_ITER * its)

"""`flops_pcg(N, its)`: operations of `pcg!` with SSOR doing `its` iterations."""
flops_pcg(N, its) = N * N * (FLOPS_PCG_SETUP + FLOPS_PCG_ITER * its)

"""
    memory_floats(method, N) -> Int

Float64 values each solver keeps: Cholesky the band of the factor,
(N + 1) N^2, plus b and x; CG the vectors b, x, r, q, p; PCG those and z.
"""
memory_floats(method, N) = method == :chol ? (N + 1) * N^2 + 2N^2 : method == :cg ? 5N^2 : 6N^2

"""
    fit_slope(xs, ys) -> Float64

The least-squares slope of log(ys) against log(xs), in plain loops.
"""
function fit_slope(xs, ys)
    n = length(xs)
    lx, ly = [log(Float64(x)) for x in xs], [log(Float64(y)) for y in ys]
    mx, my = 0.0, 0.0
    for i in 1:n
        mx += lx[i] / n
        my += ly[i] / n
    end
    sxy, sxx = 0.0, 0.0
    for i in 1:n
        sxy += (lx[i] - mx) * (ly[i] - my)
        sxx += (lx[i] - mx)^2
    end
    return sxy / sxx
end

"""
    poly_problem(N, a, b) -> (u, f)

The manufactured solution u = x^a (1 - x) y^b (1 - y) (zero on the
boundary) and f = -Δu at the interior points, row by row.
"""
function poly_problem(N, a, b)
    h = grid_h(N)
    u, f = zeros(N * N), zeros(N * N)
    for j in 1:N, i in 1:N
        x, y = i * h, j * h
        gx, gy = x^a * (1 - x), y^b * (1 - y)
        gxx = a * (a - 1) * x^(a - 2) * (1 - x) - 2a * x^(a - 1)
        gyy = b * (b - 1) * y^(b - 2) * (1 - y) - 2b * y^(b - 1)
        u[i+(j-1)*N] = gx * gy
        f[i+(j-1)*N] = -(gxx * gy + gx * gyy)
    end
    return u, f
end

"""The N_RHS exponent pairs (a, b) of the robustness check's right-hand sides."""
const RHS_PAIRS = [(a, b) for a in 1:4 for b in 2:6]

# ---- the study (milestone 2: everything below is yours to write) -------------------------------

"""The largest absolute difference between two vectors, in a plain loop."""
function maxdiff(a, b)
    m = 0.0
    for k in eachindex(a, b)
        m = max(m, abs(a[k] - b[k]))
    end
    return m
end

"""`solve_chol(N, f)`: the banded Cholesky solution of A x = f."""
solve_chol(N, f) = band_solve!(zeros(N * N), band_cholesky!(laplacian_band(N)), f)

"""
    solve_iter(method, N, f; factor = TOL_FACTOR, omega = omega_sor(N)) -> (x, its)

CG (`:cg`) or SSOR-preconditioned CG (`:pcg`) from x = 0, stopped at
relative residual `factor * h^2`.
"""
function solve_iter(method, N, f; factor = TOL_FACTOR, omega = omega_sor(N))
    tol = factor * grid_h(N)^2
    x = zeros(N * N)
    A!(y, v) = apply_laplacian!(y, v, N)
    if method == :cg
        its = cg!(x, A!, f; tol)
    else
        M!(z, r) = ssor_apply!(z, r, N, omega)
        its = pcg!(x, A!, M!, f; tol)
    end
    return x, its
end

"""
    grid_row(N) -> NamedTuple

Everything measured at one grid on the case's problem (`mms_rhs`): the
discretization error, the Cholesky residual, each iterative solver's
iterations and algebraic error over the discretization error, and the
operations and memory of all three.
"""
function grid_row(N)
    f, ue = mms_rhs(N), mms_exact(N)
    ud = solve_chol(N, f)
    disc = maxdiff(ud, ue)
    r = zeros(N * N)
    apply_laplacian!(r, ud, N)
    chol_resid = maxdiff(r, f) / maxdiff(f, zeros(N * N))
    xc, its_cg = solve_iter(:cg, N, f)
    xp, its_pcg = solve_iter(:pcg, N, f)
    fl = (chol = flops_cholesky(N) + flops_band_solve(N), cg = flops_cg(N, its_cg), pcg = flops_pcg(N, its_pcg))
    best = fl.chol <= min(fl.cg, fl.pcg) ? "chol" : fl.cg <= fl.pcg ? "cg" : "pcg"
    return (N = N, disc = disc, chol_resid = chol_resid, its_cg = its_cg, its_pcg = its_pcg,
            ratio_cg = maxdiff(xc, ud) / disc, ratio_pcg = maxdiff(xp, ud) / disc, flops = fl, best = best)
end

"""
    many_rhs(N) -> (chol, pcg)

Operations for the N_RHS right-hand sides of `poly_problem` sharing the
matrix: Cholesky factors once and solves each; PCG solves each from zero.
"""
function many_rhs(N)
    chol = flops_cholesky(N) + N_RHS * flops_band_solve(N)
    pcg = 0
    for (a, b) in RHS_PAIRS
        _, f = poly_problem(N, a, b)
        _, its = solve_iter(:pcg, N, f)
        pcg += flops_pcg(N, its)
    end
    return (chol = chol, pcg = pcg)
end

"""The smallest grid where `pred(row)` holds, or -1 if none does."""
first_grid(pred, rows) = (i = findfirst(pred, rows); i === nothing ? -1 : rows[i].N)

"""
    study() -> Dict{String,Any}

Every number the report may quote, by claim id. "The problem" is
`mms_rhs(N)`; "the iterative solvers" are CG and SSOR-PCG from x = 0,
stopped at relative residual `TOL_FACTOR h^2`, with omega = `omega_sor(N)`;
"operations" are the cost model's: banded Cholesky = `flops_cholesky(N) +
flops_band_solve(N)`, CG = `flops_cg(N, its)`, PCG = `flops_pcg(N, its)`.
"First grid where" means the smallest N in GRIDS, or -1 if there is none.

* question: `n_min`, `n_max`, `n_grids` (GRIDS), `unknowns_max` (N^2 at
  the finest grid), `target` (TARGET), `tol_factor` (TOL_FACTOR), `n_rhs`.
* scales: `flops_chol_max`, `flops_cg_max`, `flops_pcg_max` (operations at
  the finest grid); `mem_chol_mb`, `mem_pcg_mb` (8 `memory_floats` / 1e6
  there).
* model: `disc_const`, the discretization error (max over the points of
  |Cholesky solution - mms_exact|) at the finest grid over h^2.
* verification: `disc_order`, the `fit_slope` of the discretization error
  against h over all GRIDS; `chol_resid`, the largest over GRIDS of
  max|A x - f| / max|f| for the Cholesky solution x; `ratio_worst`, the
  largest over GRIDS and both iterative solvers of the algebraic error
  (max|x - Cholesky solution|) over the discretization error;
  `ratio_loose`, the same at the coarsest grid with the stop at
  LOOSE_FACTOR h^2; `its_sine`, CG's iterations at the coarsest grid on
  `sine_rhs` with tol 1e-8.
* method: `best_min`, `best_max`, the solver ("chol", "cg" or "pcg") with
  the fewest operations at the coarsest and the finest grid (ties to the
  earlier in that order); `cross_cg_chol`, the first grid where CG needs
  fewer operations than Cholesky; `its_cg_min`, `its_pcg_min`,
  `its_cg_max`, `its_pcg_max`, iterations at the coarsest and finest grid;
  `slope_chol`, `slope_cg`, `slope_pcg`, the `fit_slope` of each solver's
  operations against N over FIT_GRIDS; `speedup_max`, Cholesky's
  operations over PCG's at the finest grid.
* validation: `its_slope_cg`, `its_slope_pcg`, the `fit_slope` of the
  iterations against N over FIT_GRIDS; `its_gs_max`, PCG's iterations at
  the finest grid with omega = 1.
* uncertainty (robustness): with the N_RHS right-hand sides of
  `poly_problem(N, a, b)`, (a, b) in RHS_PAIRS, Cholesky factors once and
  solves each (`flops_cholesky(N) + N_RHS flops_band_solve(N)`) and PCG
  solves each from zero (the sum of `flops_pcg`). `robust_flops_chol_max`,
  `robust_flops_pcg_max` at the finest grid; `cross_pcg_chol`, the first
  grid where PCG needs fewer operations than Cholesky for the one
  problem; `robust_cross`, the same for the N_RHS right-hand sides;
  `robust_best_max`, "pcg" if PCG needs fewer for them at the finest grid,
  else "chol"; `robust_holds`, "holds" if `robust_cross ==
  cross_pcg_chol`, else "fails"; `kstar_max`, the number of right-hand
  sides at which the two would cost the same at the finest grid if every
  PCG solve took as many iterations as the problem's:
  flops_cholesky / (flops_pcg(N, its) - flops_band_solve).
* report: `valid_n_max`, the finest grid the conclusion was tested on.
"""
function study()
    rows = [grid_row(N) for N in GRIDS]
    row1, rowN = rows[1], rows[end]
    Nmin, Nmax = GRIDS[1], GRIDS[end]
    fitrows = filter(r -> r.N in FIT_GRIDS, rows)
    fitN = [r.N for r in fitrows]
    # verification: the trap (an eigenvector right-hand side) and the looser stop
    its_sine = cg!(zeros(Nmin^2), (y, v) -> apply_laplacian!(y, v, Nmin), sine_rhs(Nmin); tol = 1e-8)
    fmin = mms_rhs(Nmin)
    udmin = solve_chol(Nmin, fmin)
    loose = 0.0
    for m in (:cg, :pcg)
        x, _ = solve_iter(m, Nmin, fmin; factor = LOOSE_FACTOR)
        loose = max(loose, maxdiff(x, udmin) / row1.disc)
    end
    # validation: omega = 1 (symmetric Gauss-Seidel) at the finest grid
    _, its_gs = solve_iter(:pcg, Nmax, mms_rhs(Nmax); omega = 1.0)
    # robustness: many right-hand sides sharing the matrix
    many = [many_rhs(N) for N in GRIDS]
    i = findfirst(m -> m.pcg < m.chol, many)
    robust_cross = i === nothing ? -1 : GRIDS[i]
    single_cross = first_grid(r -> r.flops.pcg < r.flops.chol, rows)
    return Dict{String,Any}(
        "n_min" => Nmin, "n_max" => Nmax, "n_grids" => length(GRIDS), "unknowns_max" => Nmax^2,
        "target" => TARGET, "tol_factor" => TOL_FACTOR, "n_rhs" => N_RHS,
        "flops_chol_max" => rowN.flops.chol, "flops_cg_max" => rowN.flops.cg, "flops_pcg_max" => rowN.flops.pcg,
        "mem_chol_mb" => 8 * memory_floats(:chol, Nmax) / 1e6, "mem_pcg_mb" => 8 * memory_floats(:pcg, Nmax) / 1e6,
        "disc_const" => rowN.disc / grid_h(Nmax)^2,
        "disc_order" => fit_slope([grid_h(r.N) for r in rows], [r.disc for r in rows]),
        "chol_resid" => maximum(r.chol_resid for r in rows),
        "ratio_worst" => maximum(max(r.ratio_cg, r.ratio_pcg) for r in rows),
        "ratio_loose" => loose, "its_sine" => its_sine,
        "best_min" => row1.best, "best_max" => rowN.best,
        "cross_cg_chol" => first_grid(r -> r.flops.cg < r.flops.chol, rows),
        "its_cg_min" => row1.its_cg, "its_pcg_min" => row1.its_pcg,
        "its_cg_max" => rowN.its_cg, "its_pcg_max" => rowN.its_pcg,
        "slope_chol" => fit_slope(fitN, [r.flops.chol for r in fitrows]),
        "slope_cg" => fit_slope(fitN, [r.flops.cg for r in fitrows]),
        "slope_pcg" => fit_slope(fitN, [r.flops.pcg for r in fitrows]),
        "speedup_max" => rowN.flops.chol / rowN.flops.pcg,
        "its_slope_cg" => fit_slope(fitN, [r.its_cg for r in fitrows]),
        "its_slope_pcg" => fit_slope(fitN, [r.its_pcg for r in fitrows]),
        "its_gs_max" => its_gs,
        "robust_flops_chol_max" => many[end].chol, "robust_flops_pcg_max" => many[end].pcg,
        "cross_pcg_chol" => single_cross, "robust_cross" => robust_cross,
        "robust_best_max" => many[end].pcg < many[end].chol ? "pcg" : "chol",
        "robust_holds" => robust_cross == single_cross ? "holds" : "fails",
        "kstar_max" => flops_cholesky(Nmax) / (flops_pcg(Nmax, rowN.its_pcg) - flops_band_solve(Nmax)),
        "valid_n_max" => Nmax,
    )
end
