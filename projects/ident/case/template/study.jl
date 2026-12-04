# The ident case study (milestone 3). Write the functions below; their
# docstrings are the specification the hidden acceptance tests check.
#
# `tutor case check <dir> 3` loads this file into a module where your
# package is `IdentKit`, runs the acceptance tests, and calls `study()`
# twice in fresh processes. Every value `study()` returns can be quoted in
# report.qmd with a `{claim:<id>}` tag; the checker compares the two.
# Nothing here may read a clock, and every random number comes from a
# StableRNG with a seed written below (a clean re-run must give the same
# bits).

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
    error("TODO: fit")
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
    error("TODO: intervals")
end

"""
    identified(i, lo, hi) -> Bool

Whether parameter i is identified: its interval is closed on both sides
(finite on the fitting scale) and, on the natural scale, hi / lo <= FACTOR.
"""
function identified(i, lo, hi)
    error("TODO: identified")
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
    error("TODO: wald_intervals")
end

"""
    pearson(y, theta) -> Float64

The Pearson dispersion statistic of the fit: the sum over days of
(y - mu)^2 / mu with mu = `expected_cases(theta, length(y))`, divided by
the degrees of freedom `length(y) - 3`. Near 1 when the counts are
Poisson around the model; well above 1 when they vary more.
"""
function pearson(y, theta)
    error("TODO: pearson")
end

"""
    coverage(; k = Inf, shift = 0) -> (profile, wald)

For each seed in COVER_SEEDS: the counts `counts(seed + shift, T_FULL; k)`,
their fit, gamma's profile interval (`params = 2:2`, COVER_NGRID points,
COVER_HALF) and its Wald interval; how many of each contain the true gamma.
"""
function coverage(; k = Inf, shift = 0)
    error("TODO: coverage")
end

"""The word for how many of the three parameters are identified."""
ident_word(n) = n == 3 ? "all" : n == 0 ? "none" : "some"

"""
    study() -> Dict{String,Any}

Every number your report quotes, by claim id (`tutor case show ident`
lists them with what each one is). The ids:

    t_full t_early level factor n_pop
    n_reported r_true r0_true s_early rk4_diff n_params
    beta_hat beta_lo beta_hi gamma_hat gamma_lo gamma_hi rho_hat rho_lo rho_hi
    n_ident_full ident_full n_ident_early ident_early n_open_early early_beta_lo early_beta_hi
    prof_gap truth_in_full wald_profile_diff pearson_full pearson_early
    n_cover cover_profile cover_wald wald_gamma_lo_early wald_gamma_hi_early
    robust_k robust_pearson robust_n_ident robust_truth_in robust_cover robust_ident robust_holds
    valid_t_max valid_level

The data are `counts(DATA_SEED, T_FULL)`; the early window is their first
T_EARLY days. `n_reported` is their total; `r_true` is beta - gamma and
`r0_true` beta / gamma of TRUTH; `s_early` is S after T_EARLY days of the
true model (8 RK4 steps a day). `rk4_diff`: the largest difference between
`expected_cases(THETA_TRUE, T_FULL)` with 8 and with 64 steps a day.

For each window: `fit`, then `intervals` for all three parameters. The
`*_hat`, `*_lo`, `*_hi` claims are the full window's, on the natural scale
(`natural`); `n_ident_*` counts `identified` parameters and `ident_*` is
`ident_word` of that count; `n_open_early` counts the infinite ends of the
early window's three intervals; `early_beta_lo` and `early_beta_hi` are
beta's early interval on the natural scale.

`prof_gap` is the largest |gap| of the full window's intervals;
`truth_in_full` counts those that `contains_truth`. `wald_profile_diff` is
the largest relative difference, on the natural scale, between an end of a
full-window Wald interval and the same end of the profile interval (six
ends). `pearson_full` and `pearson_early` are `pearson` of each window's
fit. `n_cover`, `cover_profile`, `cover_wald` come from `coverage()`;
`wald_gamma_lo_early` and `wald_gamma_hi_early` are gamma's early Wald
interval on the natural scale.

The robust claims repeat the full-window analysis on
`counts(DATA_SEED, T_FULL; k = DISP_K)`: `robust_k` is DISP_K,
`robust_pearson` the fit's Pearson statistic, `robust_n_ident` and
`robust_ident` the verdict, `robust_truth_in` how many intervals hold the
truth, `robust_cover` the profile count of
`coverage(; k = DISP_K, shift = DISP_SEED_SHIFT)`, and `robust_holds` is
"holds" if `robust_ident` equals `ident_full`, else "fails".
`valid_t_max` is T_FULL and `valid_level` is LEVEL.
"""
function study()
    out = Dict{String,Any}()
    out["t_full"], out["t_early"], out["level"], out["factor"], out["n_pop"] = T_FULL, T_EARLY, LEVEL, FACTOR, POP
    error("TODO: study")
    return out
end
