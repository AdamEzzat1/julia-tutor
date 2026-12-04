# The sindy case study (milestone 3). Write the functions below marked
# TODO; their docstrings are the specification the hidden acceptance tests
# check. The other functions are given.
#
# `tutor case check <dir> 3` loads this file into a module where your
# package is `SindyKit`, runs the acceptance tests, and calls `study()`
# twice in fresh processes. Every value `study()` returns can be quoted in
# report.qmd with a `{claim:<id>}` tag; the checker compares the two.
# Nothing here may read a clock, and every random number comes from a
# StableRNG with a seed written below (a clean re-run must give the same
# bits).

using SindyKit
using StableRNGs

const P_TRUE = (10.0, 28.0, 8 / 3)        # sigma, rho, beta of the data
const U0 = (-8.0, 8.0, 27.0)              # the initial state
const H = 0.001                           # RK4 step of the data, and the sampling interval
const T_END = 10.0                        # time span of the data
const NSTEPS = 10_000                     # T_END / H
const TRIM = 50                           # rows dropped at each end, so every derivative uses the same samples
const NOISE = [0.0, 0.01, 0.02, 0.03, 0.05, 0.1, 0.3]   # noise levels, as fractions of each state's std
const SEEDS = 1:10                        # one noise pattern per seed, the same pattern at every level
const LAMBDA = 0.5                        # STLSQ threshold (half the smallest true coefficient)
const W = 10                              # Savitzky-Golay half-width (a window of 0.02 time units)
const W_WIDE = 40                         # a window too wide for the dynamics (0.08 time units)
const W_MID = 30                          # the widest window that keeps every term without noise
const DEGREE = 2                          # the library's degree
const ROBUST_DEGREE = 3                   # the perturbed assumption: a bigger library
const RECOVER_MIN = 9                     # exact recovery in at least this many of the 10 seeds
const VALID_ETA, VALID_SEED = 0.01, 1     # the recovered model simulated for validation
const VALID_TOL = 0.1                     # ... until its error is this fraction of a state's std

"""
    gauss!(Z, rng) -> Z

Fill `Z` (in memory order) with standard normal draws by the Box-Muller
transform: each pair of uniforms (u1, u2) from `rand(rng)` gives
`r cos(2 pi u2)` and `r sin(2 pi u2)` with `r = sqrt(-2 log(1 - u1))`.
"""
function gauss!(Z, rng)
    n = length(Z)
    i = 1
    while i <= n
        u1, u2 = rand(rng), rand(rng)
        r = sqrt(-2 * log(1 - u1))
        Z[i] = r * cos(2pi * u2)
        i + 1 <= n && (Z[i+1] = r * sin(2pi * u2))
        i += 2
    end
    return Z
end

"""The sample standard deviation of `x` (n - 1), in plain loops."""
function colstd(x)
    m = 0.0
    for v in x
        m += v
    end
    m /= length(x)
    s = 0.0
    for v in x
        s += (v - m)^2
    end
    return sqrt(s / (length(x) - 1))
end

"""The clean samples: `trajectory` of the true system, one row per H."""
clean() = trajectory(u -> lorenz(u, P_TRUE), U0, H, NSTEPS, 1)

const X0 = clean()
const NS = size(X0, 1)
const SD = [colstd(X0[:, j]) for j in 1:3]
const ROWS = TRIM+1:NS-TRIM
const TERMS = monomials(DEGREE)

"""
    noisy(eta, seed) -> Matrix

`X0` plus `eta * SD[j]` times standard normal noise in column j, the noise
from `gauss!(Matrix{Float64}(undef, NS, 3), StableRNG(seed))`. The same
seed gives the same pattern at every level.
"""
function noisy(eta, seed)
    Z = gauss!(Matrix{Float64}(undef, NS, 3), StableRNG(seed))
    X = similar(X0)
    for j in 1:3, i in 1:NS
        X[i, j] = X0[i, j] + eta * SD[j] * Z[i, j]
    end
    return X
end

"""
    derivative(X, method; w = W) -> Matrix

The derivative at the samples `ROWS`: `:fd` central differences, `:sg`
Savitzky-Golay with half-width `w` (at most TRIM), `:exact` the true
vector field at the clean samples (for verification).
"""
function derivative(X, method; w = W)
    error("TODO: write derivative")
end

"""
    fit(X, method; degree = DEGREE, clean_library = false, w = W) -> Xi

STLSQ with LAMBDA on the derivative of `X` by `method`, against the
library of `X` (or of the clean `X0` when `clean_library`) at `ROWS`.
"""
function fit(X, method; degree = DEGREE, clean_library = false, w = W)
    error("TODO: write fit")
end

"""
    sweep(method; degree = DEGREE, clean_library = false)
        -> Vector of (eta, recovered, tp, fp, fn)

For each level in NOISE, fit every seed in SEEDS and count the seeds whose
support is exactly the true one (no false discovery, no miss), and the
total true discoveries, false discoveries and misses over the seeds.
"""
function sweep(method; degree = DEGREE, clean_library = false)
    error("TODO: write sweep")
end

"""
    cliff(rows) -> Float64

The largest noise level such that every level up to and including it
recovers the true support in at least RECOVER_MIN seeds (the levels in
NOISE order; -1.0 if even the first level fails).
"""
function cliff(rows)
    error("TODO: write cliff")
end

"""The false-discovery rate fp / (tp + fp) of a sweep row (0 when nothing is found)."""
function fdr(r)
    error("TODO: write fdr")
end

"""The sweep row at noise level `eta`."""
row_at(rows, eta) = rows[findfirst(r -> isequal(r.eta, eta), rows)]

"""The choice word: which derivative's cliff is at the higher noise level."""
function choice(cfd, csg)
    error("TODO: write choice")
end

"""
    model_rhs(u, Xi) -> NTuple{3,Float64}

The recovered model's right-hand side at one state: the degree-DEGREE
library of `u` (one row) times `Xi`, in plain loops.
"""
function model_rhs(u, Xi)
    out = zeros(3)
    for (k, m) in enumerate(TERMS)
        v = 1.0
        for i in m
            v *= u[i]
        end
        for j in 1:3
            out[j] += v * Xi[k, j]
        end
    end
    return (out[1], out[2], out[3])
end

"""
    valid_time(Xi) -> Float64

Simulate the recovered model and the true system from U0 with RK4 at
step H; return the first time at which some state's error exceeds
VALID_TOL times its standard deviation SD[j] (T_END if none does).
"""
function valid_time(Xi)
    error("TODO: write valid_time")
end

"""The largest |Xi - Xi_true| over all coefficients."""
function coef_err(Xi, truth)
    e = 0.0
    for i in eachindex(Xi, truth)
        e = max(e, abs(Xi[i] - truth[i]))
    end
    return e
end

"""The standard deviation of the x column of `D - D_exact` (the derivative's error)."""
function deriv_noise_x(D, De)
    d = Vector{Float64}(undef, size(D, 1))
    for i in eachindex(d)
        d[i] = D[i, 1] - De[i, 1]
    end
    return colstd(d)
end

"""
    study() -> Dict{String,Any}

Every number the report quotes, by claim id (`tutor case show sindy` lists
each claim's meaning and section):

* the operating point: "n_samples" (the samples every fit uses, length of
  ROWS), "dt" (H), "t_end", "lambda", "w", "n_seeds", "recover_min",
  "n_candidates" (coefficients in the degree-2 library, 3 equations),
  "n_terms_true" (nonzero true coefficients);
* scales, at 1% noise with pattern 1, against the exact derivative at the
  clean samples: "fd_noise_x" and "sg_noise_x" (`deriv_noise_x` of each
  derivative), and "sd_dx" (the standard deviation of the exact dx/dt);
* the data's integrator: "rk4_diff", the largest |difference| between
  X0 and the trajectory with step H/2 sampled at the same times;
* "exact_coef_err": `coef_err` of STLSQ (LAMBDA) on the exact derivatives
  against the clean library at ROWS;
* the answer from `sweep(:fd)` and `sweep(:sg)`: "cliff_fd", "cliff_sg",
  "choice"; "rec_fd_next" and "rec_sg_next" (recovered counts at 0.03);
  "fdr_fd_mid", "fdr_sg_mid" (at 0.1) and "fdr_fd_hi", "fdr_sg_hi" (at 0.3);
* without noise, `fit(X0, :fd)`: "fd_coef_err" and "y_coef_fd" (the
  coefficient of y in dy/dt, row 3 column 2);
* "cliff_clean": the cliff of `sweep(:fd; clean_library = true)`;
* "w_mid", "w_wide" (W_MID, W_WIDE); "y_coef_mid": the coefficient of y in
  dy/dt from `fit(X0, :sg; w = W_MID)`; "wide_fn": the misses of
  `fit(X0, :sg; w = W_WIDE)`;
* "valid_coef_err" and "valid_time" of `fit(noisy(VALID_ETA, VALID_SEED), :fd)`;
* robustness with degree ROBUST_DEGREE: "robust_degree",
  "robust_candidates" (3 equations), "robust_cliff_fd", "robust_cliff_sg",
  "robust_choice", "robust_fdr_fd" (central differences at 0.03), and
  "robust_holds": "holds" if robust_choice equals choice, else "fails";
* "valid_noise_max" (the largest level in NOISE) and "valid_dt" (H).
"""
function study()
    error("TODO: write study")
end
