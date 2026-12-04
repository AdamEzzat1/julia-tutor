# The sindy case study: does smoothing the derivative move SINDy's noise
# cliff? `study()` returns every number the report quotes, by claim id.
#
# Everything is deterministic: the data come from RK4 on the true Lorenz
# system, the noise from StableRNG seeds by a Box-Muller transform written
# here (so the stream cannot change with a Julia release), and every fit
# from SindyKit's plain-loop QR. Two runs give the same bits.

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
    if method === :fd
        return central_diff(X, H)[ROWS, :]
    elseif method === :sg
        return sg_diff(X, H; w)[TRIM-w+1:NS-TRIM-w, :]
    elseif method === :exact
        D = Matrix{Float64}(undef, length(ROWS), 3)
        for (r, i) in enumerate(ROWS)
            D[r, 1], D[r, 2], D[r, 3] = lorenz((X0[i, 1], X0[i, 2], X0[i, 3]), P_TRUE)
        end
        return D
    end
    throw(ArgumentError("unknown method $method"))
end

"""
    fit(X, method; degree = DEGREE, clean_library = false, w = W) -> Xi

STLSQ with LAMBDA on the derivative of `X` by `method`, against the
library of `X` (or of the clean `X0` when `clean_library`) at `ROWS`.
"""
function fit(X, method; degree = DEGREE, clean_library = false, w = W)
    L = library((clean_library ? X0 : X)[ROWS, :]; degree)
    return stlsq(L, derivative(X, method; w), LAMBDA)
end

"""
    sweep(method; degree = DEGREE, clean_library = false)
        -> Vector of (eta, recovered, tp, fp, fn)

For each level in NOISE, fit every seed in SEEDS and count the seeds whose
support is exactly the true one (no false discovery, no miss), and the
total true discoveries, false discoveries and misses over the seeds.
"""
function sweep(method; degree = DEGREE, clean_library = false)
    truth = true_coefficients(P_TRUE; degree)
    out = NamedTuple{(:eta, :recovered, :tp, :fp, :fn),Tuple{Float64,Int,Int,Int,Int}}[]
    for eta in NOISE
        rec, tp, fp, fn = 0, 0, 0, 0
        for s in SEEDS
            m = support_metrics(fit(noisy(eta, s), method; degree, clean_library), truth)
            rec += (m.fp == 0) & (m.fn == 0)
            tp += m.tp
            fp += m.fp
            fn += m.fn
        end
        push!(out, (eta = eta, recovered = rec, tp = tp, fp = fp, fn = fn))
    end
    return out
end

"""
    cliff(rows) -> Float64

The largest noise level such that every level up to and including it
recovers the true support in at least RECOVER_MIN seeds (the levels in
NOISE order; -1.0 if even the first level fails).
"""
function cliff(rows)
    c = -1.0
    for r in rows
        r.recovered >= RECOVER_MIN || break
        c = r.eta
    end
    return c
end

"""The false-discovery rate fp / (tp + fp) of a sweep row (0 when nothing is found)."""
fdr(r) = r.tp + r.fp == 0 ? 0.0 : r.fp / (r.tp + r.fp)

"""The sweep row at noise level `eta`."""
row_at(rows, eta) = rows[findfirst(r -> isequal(r.eta, eta), rows)]

"""The choice word: which derivative's cliff is at the higher noise level."""
choice(cfd, csg) = cfd > csg ? "fd" : csg > cfd ? "sg" : "tie"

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
    u, v = U0, U0
    for s in 1:NSTEPS
        u = rk4_step(w -> lorenz(w, P_TRUE), u, H)
        v = rk4_step(w -> model_rhs(w, Xi), v, H)
        for j in 1:3
            abs(u[j] - v[j]) > VALID_TOL * SD[j] && return s * H
        end
    end
    return T_END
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

function study()
    out = Dict{String,Any}()
    truth = true_coefficients(P_TRUE)

    # ---- the operating point ------------------------------------------------------------------
    out["n_samples"], out["dt"], out["t_end"], out["lambda"] = length(ROWS), H, T_END, LAMBDA
    out["w"], out["n_seeds"], out["recover_min"] = W, length(SEEDS), RECOVER_MIN
    out["n_candidates"], out["n_terms_true"] = length(truth), count(!iszero, truth)

    # ---- scales: how big the derivative's noise is ---------------------------------------------
    De = derivative(X0, :exact)
    Xn = noisy(0.01, 1)
    out["fd_noise_x"] = deriv_noise_x(derivative(Xn, :fd), De)
    out["sg_noise_x"] = deriv_noise_x(derivative(Xn, :sg), De)
    out["sd_dx"] = colstd(De[:, 1])

    # ---- model: the data's integrator, and the fit on exact derivatives -------------------------
    Xh2 = trajectory(u -> lorenz(u, P_TRUE), U0, H / 2, 2NSTEPS, 2)
    d = 0.0
    for i in eachindex(X0, Xh2)
        d = max(d, abs(X0[i] - Xh2[i]))
    end
    out["rk4_diff"] = d
    L0 = library(X0[ROWS, :])
    out["exact_coef_err"] = coef_err(stlsq(L0, De, LAMBDA), truth)

    # ---- the answer: both sweeps ----------------------------------------------------------------
    fd, sg = sweep(:fd), sweep(:sg)
    out["cliff_fd"], out["cliff_sg"] = cliff(fd), cliff(sg)
    out["choice"] = choice(out["cliff_fd"], out["cliff_sg"])
    out["rec_fd_next"] = row_at(fd, 0.03).recovered
    out["rec_sg_next"] = row_at(sg, 0.03).recovered
    out["fdr_fd_mid"], out["fdr_sg_mid"] = fdr(row_at(fd, 0.1)), fdr(row_at(sg, 0.1))
    out["fdr_fd_hi"], out["fdr_sg_hi"] = fdr(row_at(fd, 0.3)), fdr(row_at(sg, 0.3))

    # ---- verification: no noise -----------------------------------------------------------------
    Xi0 = fit(X0, :fd)
    out["fd_coef_err"] = coef_err(Xi0, truth)
    out["y_coef_fd"] = Xi0[3, 2]

    # ---- validation: the mechanism, the wide window, and the recovered model in time ----------
    out["cliff_clean"] = cliff(sweep(:fd; clean_library = true))
    out["y_coef_mid"] = fit(X0, :sg; w = W_MID)[3, 2]
    out["wide_fn"] = support_metrics(fit(X0, :sg; w = W_WIDE), truth).fn
    out["w_wide"], out["w_mid"] = W_WIDE, W_MID
    Xiv = fit(noisy(VALID_ETA, VALID_SEED), :fd)
    out["valid_coef_err"] = coef_err(Xiv, truth)
    out["valid_time"] = valid_time(Xiv)

    # ---- robustness: a degree-3 library ---------------------------------------------------------
    fd3, sg3 = sweep(:fd; degree = ROBUST_DEGREE), sweep(:sg; degree = ROBUST_DEGREE)
    out["robust_degree"] = ROBUST_DEGREE
    out["robust_candidates"] = 3 * length(monomials(ROBUST_DEGREE))
    out["robust_cliff_fd"], out["robust_cliff_sg"] = cliff(fd3), cliff(sg3)
    out["robust_choice"] = choice(out["robust_cliff_fd"], out["robust_cliff_sg"])
    out["robust_fdr_fd"] = fdr(row_at(fd3, 0.03))
    out["robust_holds"] = out["robust_choice"] == out["choice"] ? "holds" : "fails"

    # ---- the validity range ---------------------------------------------------------------------
    out["valid_noise_max"], out["valid_dt"] = NOISE[end], H
    return out
end
