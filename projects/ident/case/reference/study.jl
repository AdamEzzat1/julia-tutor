# The ident case study (milestone 3), reference version.
#
# Loaded by the case checker into a module where your package is `IdentKit`.
# Every value `study()` returns can be quoted in report.qmd with a
# `{claim:<id>}` tag; the checker re-runs this file in a fresh process twice
# and compares. Nothing here may read a clock, and every random number comes
# from a StableRNG with a seed written below.

using IdentKit
using StableRNGs

# ---- the operating point of the question ------------------------------------------------------

const TRUTH = (0.45, 0.17, 0.3)          # beta, gamma, rho the data come from
const THETA_TRUE = [log(TRUTH[1]), log(TRUTH[2]), logit(TRUTH[3])]
const START = [log(0.3), log(0.1), logit(0.5)]   # every fit starts here (not at the truth)
const T_FULL = 80                         # days of data in the full window (the epidemic and its tail)
const T_EARLY = 12                        # days of data in the early window (growth only)
const DATA_SEED = 2026                    # StableRNG seed of the reported counts
const LEVEL = 0.95                        # the intervals' confidence level (CHI2_95 is its quantile)
const FACTOR = 2.0                        # identified: a closed interval with hi / lo <= FACTOR
const HALF = log(8.0)                     # each profile spans the estimate +- HALF on the fitting scale ...
const NGRID = 33                          # ... at NGRID points
const COVER_SEEDS = 1001:1020             # the coverage check: one data set per seed ...
const COVER_NGRID, COVER_HALF = 17, log(3.0)     # ... with a cheaper profile of gamma only
const DISP_K = 5.0                        # the perturbed assumption: gamma-Poisson counts, shape DISP_K
const DISP_SEED_SHIFT = 5000              # overdispersed coverage: seed s + this for data set s
const Z95 = 1.959963984540054             # the standard normal 0.975 quantile (Wald intervals)
const NAMES = ("beta", "gamma", "rho")

"""
    rpois(rng, lam) -> Int

A Poisson draw with mean `lam` (0 <= lam < 700) by inversion: one uniform
`u = rand(rng)`, then the smallest k whose cumulative probability reaches u,
summing the probabilities `exp(-lam) lam^k / k!` in order.
"""
function rpois(rng, lam)
    u = rand(rng)
    p = exp(-lam)
    k, c = 0, p
    while u > c && k < 100_000
        k += 1
        p *= lam / k
        c += p
    end
    return k
end

"""
    rgamma(rng, a) -> Float64

A Gamma(a, 1) draw for shape a >= 1 by Marsaglia and Tsang's method:
`randn(rng)` and `rand(rng)` per try, repeated until accepted.
"""
function rgamma(rng, a)
    d = a - 1 / 3
    c = 1 / sqrt(9d)
    while true
        x = randn(rng)
        v = (1 + c * x)^3
        v <= 0 && continue
        log(rand(rng)) < x^2 / 2 + d - d * v + d * log(v) && return d * v
    end
end

"""
    counts(seed, ndays; k = Inf) -> Vector{Int}

The reported counts on days 1 to `ndays` from the true model: for each day
in order, a Poisson draw with mean `expected_cases(THETA_TRUE, ndays)[d]`
(k = Inf), or with that mean times a Gamma(k, 1/k) factor drawn first
(overdispersed: variance mu + mu^2 / k), all from one `StableRNG(seed)`.
"""
function counts(seed, ndays; k = Inf)
    rng = StableRNG(seed)
    mu = expected_cases(THETA_TRUE, ndays)
    return [rpois(rng, isinf(k) ? m : m * rgamma(rng, k) / k) for m in mu]
end

"""`nll_of(y)`: theta -> the Poisson negative log-likelihood of counts y over their days."""
nll_of(y) = theta -> poisson_nll(y, expected_cases(theta, length(y)))

"""Parameter i on its natural scale from fitting-scale value x (Inf maps to Inf for rates, 1 for rho)."""
natural(i, x) = i == 3 ? logistic(x) : exp(x)

"""
    fit(y) -> (theta, fmin)

The maximum-likelihood estimate for counts `y`: `minimize(nll_of(y), START)`.
"""
function fit(y)
    return minimize(nll_of(y), START)
end

"""
    intervals(y, theta, fmin; params = 1:3, npts = NGRID, half = HALF)
        -> Vector of NamedTuples (i, lo, hi, gap)

For each parameter i in `params`: the profile of `nll_of(y)` along i on
`npts` equally spaced points from `theta[i] - half` to `theta[i] + half`,
and the level-LEVEL profile interval from `profile_interval` with the
minimum taken as `min(fmin, minimum(profile))` (a profile point can beat
the fit by a rounding-level amount). `lo` and `hi` are on the fitting
scale (possibly infinite); `gap` is `minimum(profile) - fmin`.
"""
function intervals(y, theta, fmin; params = 1:3, npts = NGRID, half = HALF)
    f = nll_of(y)
    map(params) do i
        grid = collect(range(theta[i] - half, theta[i] + half; length = npts))
        v = profile(f, theta, i, grid)
        m = minimum(v)
        lo, hi = profile_interval(grid, v, min(fmin, m))
        (i = i, lo = lo, hi = hi, gap = m - fmin)
    end
end

"""
    identified(i, lo, hi) -> Bool

Whether parameter i is identified: its interval is closed on both sides
(finite on the fitting scale) and, on the natural scale, hi / lo <= FACTOR.
"""
function identified(i, lo, hi)
    (isfinite(lo) && isfinite(hi)) || return false
    return natural(i, hi) / natural(i, lo) <= FACTOR
end

"""
    contains_truth(r) -> Bool

Whether interval `r` (a NamedTuple from `intervals`) contains the true
value of its parameter, on the fitting scale.
"""
contains_truth(r) = r.lo <= THETA_TRUE[r.i] <= r.hi

"""
    inv_diag3(H) -> NTuple{3,Float64}

The diagonal of the inverse of a 3 x 3 matrix by cofactors (no LAPACK):
entry i is the determinant of H without row and column i, over det(H).
"""
function inv_diag3(H)
    c11 = H[2, 2] * H[3, 3] - H[2, 3] * H[3, 2]
    c22 = H[1, 1] * H[3, 3] - H[1, 3] * H[3, 1]
    c33 = H[1, 1] * H[2, 2] - H[1, 2] * H[2, 1]
    det = H[1, 1] * c11 - H[1, 2] * (H[2, 1] * H[3, 3] - H[2, 3] * H[3, 1]) +
          H[1, 3] * (H[2, 1] * H[3, 2] - H[2, 2] * H[3, 1])
    return (c11 / det, c22 / det, c33 / det)
end

"""
    wald_intervals(y, theta) -> Vector of (lo, hi)

Wald intervals on the fitting scale: `theta[i] +- Z95 * se_i` with se_i the
square root of the i-th diagonal entry of the inverse of
`fd_hessian(nll_of(y), theta)` (the observed information), from
`inv_diag3`.
"""
function wald_intervals(y, theta)
    c = inv_diag3(fd_hessian(nll_of(y), theta))
    return [(theta[i] - Z95 * sqrt(c[i]), theta[i] + Z95 * sqrt(c[i])) for i in 1:3]
end

"""
    pearson(y, theta) -> Float64

The Pearson dispersion statistic of the fit: the sum over days of
(y - mu)^2 / mu with mu = `expected_cases(theta, length(y))`, divided by
the degrees of freedom `length(y) - 3`. Near 1 when the counts are
Poisson around the model; well above 1 when they vary more.
"""
function pearson(y, theta)
    mu = expected_cases(theta, length(y))
    s = 0.0
    for d in eachindex(y)
        s += (y[d] - mu[d])^2 / mu[d]
    end
    return s / (length(y) - 3)
end

"""
    coverage(; k = Inf, shift = 0) -> (profile, wald)

For each seed in COVER_SEEDS: the counts `counts(seed + shift, T_FULL; k)`,
their fit, gamma's profile interval (`params = 2:2`, COVER_NGRID points,
COVER_HALF) and its Wald interval; how many of each contain the true gamma.
"""
function coverage(; k = Inf, shift = 0)
    np, nw = 0, 0
    for s in COVER_SEEDS
        y = counts(s + shift, T_FULL; k)
        th, fmin = fit(y)
        r = intervals(y, th, fmin; params = 2:2, npts = COVER_NGRID, half = COVER_HALF)[1]
        np += contains_truth(r)
        lo, hi = wald_intervals(y, th)[2]
        nw += lo <= THETA_TRUE[2] <= hi
    end
    return np, nw
end

"""The word for how many of the three parameters are identified."""
ident_word(n) = n == 3 ? "all" : n == 0 ? "none" : "some"

function study()
    out = Dict{String,Any}()
    out["t_full"], out["t_early"], out["level"], out["factor"], out["n_pop"] = T_FULL, T_EARLY, LEVEL, FACTOR, POP

    # ---- the data and its scales ------------------------------------------------------------------------
    y = counts(DATA_SEED, T_FULL)
    tot = 0
    for c in y
        tot += c
    end
    out["n_reported"] = tot
    out["r_true"] = TRUTH[1] - TRUTH[2]
    out["r0_true"] = TRUTH[1] / TRUTH[2]
    let u = (1 - I0, I0)
        for _ in 1:8T_EARLY
            u = rk4_step(v -> sir(v, TRUTH[1], TRUTH[2]), u, 1 / 8)
        end
        out["s_early"] = u[1]                # S at the end of the early window
    end

    # ---- the model: the integrator against a finer one ---------------------------------------------------
    mu8 = expected_cases(THETA_TRUE, T_FULL)
    mu64 = expected_cases(THETA_TRUE, T_FULL; m = 64)
    out["rk4_diff"] = maximum(abs.(mu8 .- mu64))
    out["n_params"] = 3

    # ---- the question: the full window -------------------------------------------------------------------
    th, fmin = fit(y)
    full = intervals(y, th, fmin)
    for (k, nm) in enumerate(NAMES)
        out[nm*"_hat"] = natural(k, th[k])
        out[nm*"_lo"] = natural(k, full[k].lo)
        out[nm*"_hi"] = natural(k, full[k].hi)
    end
    nf = count(r -> identified(r.i, r.lo, r.hi), full)
    out["n_ident_full"] = nf
    out["ident_full"] = ident_word(nf)

    # ---- the question: the early window ------------------------------------------------------------------
    ye = y[1:T_EARLY]
    the, fmine = fit(ye)
    early = intervals(ye, the, fmine)
    ne = count(r -> identified(r.i, r.lo, r.hi), early)
    out["n_ident_early"] = ne
    out["ident_early"] = ident_word(ne)
    out["n_open_early"] = count(r -> !isfinite(r.lo), early) + count(r -> !isfinite(r.hi), early)
    out["early_beta_lo"] = natural(1, early[1].lo)
    out["early_beta_hi"] = natural(1, early[1].hi)

    # ---- verification: do the profiles reach the fit, do the intervals hold the truth ------------------------
    out["prof_gap"] = maximum(abs(r.gap) for r in full)
    out["truth_in_full"] = count(contains_truth, full)
    # Where the log-likelihood is close to quadratic, the Wald interval from
    # the Hessian and the profile interval must nearly agree: the largest
    # relative difference of their six endpoints on the natural scale.
    wf = wald_intervals(y, th)
    d = 0.0
    for r in full, (w, p) in ((wf[r.i][1], r.lo), (wf[r.i][2], r.hi))
        d = max(d, abs(natural(r.i, w) - natural(r.i, p)) / natural(r.i, p))
    end
    out["wald_profile_diff"] = d

    # ---- validation: are the counts as variable as the model says? -----------------------------------------
    out["pearson_full"] = pearson(y, th)
    out["pearson_early"] = pearson(ye, the)

    # ---- uncertainty: coverage over data sets, and the Wald interval in the early window ---------------------
    cp, cw = coverage()
    out["n_cover"] = length(COVER_SEEDS)
    out["cover_profile"] = cp
    out["cover_wald"] = cw
    we = wald_intervals(ye, the)[2]
    out["wald_gamma_lo_early"] = natural(2, we[1])
    out["wald_gamma_hi_early"] = natural(2, we[2])

    # ---- uncertainty: overdispersed counts, fitted as Poisson ---------------------------------------------------
    yr = counts(DATA_SEED, T_FULL; k = DISP_K)
    thr, fminr = fit(yr)
    rob = intervals(yr, thr, fminr)
    out["robust_k"] = DISP_K
    out["robust_pearson"] = pearson(yr, thr)
    out["robust_n_ident"] = count(r -> identified(r.i, r.lo, r.hi), rob)
    out["robust_truth_in"] = count(contains_truth, rob)
    # The conclusion is the identifiability verdict; whether the intervals
    # still cover the truth is measured beside it, not folded into it.
    out["robust_ident"] = ident_word(out["robust_n_ident"])
    out["robust_holds"] = out["robust_ident"] == out["ident_full"] ? "holds" : "fails"
    out["robust_cover"] = coverage(; k = DISP_K, shift = DISP_SEED_SHIFT)[1]

    # ---- where the conclusion was tested ----------------------------------------------------------------
    out["valid_t_max"] = T_FULL
    out["valid_level"] = LEVEL
    return out
end
