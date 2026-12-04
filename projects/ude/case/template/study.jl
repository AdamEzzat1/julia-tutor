# The ude case study (milestone 3). Write the functions below; their
# docstrings are the specification the hidden acceptance tests check.
#
# `tutor case check <dir> 3` loads this file into a module where your
# package is `UdeKit`, runs the acceptance tests, and calls `study()`
# twice in fresh processes. Every value `study()` returns can be quoted in
# report.qmd with a `{claim:<id>}` tag; the checker compares the two.
# Nothing here may read a clock, and every random number comes from a
# StableRNG with a seed written below (a clean re-run must give the same
# bits).

using UdeKit
using StableRNGs

# ---- the operating point of the question ------------------------------------------------------

const TRUTH = LV(1.3, 0.9, 0.8, 1.8)   # the system the data come from
const U0 = (3.0, 1.0)                   # its state at t = 0
const H = 0.05                          # the RK4 step for every model
const EVERY = 5                         # an observation every EVERY steps: every 0.25
const T_TRAIN = 3.0                     # the data cover [0, T_TRAIN]
const T_TEST = 6.0                      # predictions are judged on (T_TRAIN, T_TEST]
const NOISE = 5e-3                      # noise sd: this fraction of each variable's mean
const NOISE_SEED = 1111                 # StableRNG seed of the noise
const SEEDS = 1:16                      # StableRNG seeds of the initial weights
const ADAM_ITERS, LR = 1000, 0.05       # training: Adam first ...
const BFGS_ITERS = 500                  # ... then BFGS
const MORE_ITERS = 500                  # the budget check: this many more BFGS iterations
const ALPHA = 0.05                      # the sign test's level for calling a winner
const NOISY = 4.0                       # the perturbed assumption: noise this many times larger
const SHORT_T = 2.0                     # validation: data on [0, SHORT_T] only
const H_REF = 0.001                     # the step of the reference solution

"""The number of observation times in [0, T]: one every H * EVERY."""
nobs(T) = round(Int, T / (H * EVERY)) + 1

"""
    truth_states(T; h = H_REF) -> Matrix

The true states at 0, 0.25, ..., T as a 2 x nobs(T) matrix: RK4 on
`lotka_volterra` with step `h` from U0 (`h` must divide 0.25).
"""
function truth_states(T; h = H_REF)
    stride = round(Int, H * EVERY / h)
    us = trajectory(u -> lotka_volterra(u, TRUTH), U0, h, stride * (nobs(T) - 1))
    X = zeros(2, nobs(T))
    for k in 1:nobs(T)
        X[1, k], X[2, k] = us[(k-1)*stride+1]
    end
    return X
end

"""The mean of each row of X, by a plain loop (2-vector)."""
function rowmeans(X)
    m = zeros(2)
    for k in axes(X, 2)
        m[1] += X[1, k]
        m[2] += X[2, k]
    end
    return m ./ size(X, 2)
end

"""
    noisy_data(X, level) -> Matrix

X plus Gaussian noise of standard deviation `level` times each row's mean,
from `randn(StableRNG(NOISE_SEED), size(X))`.
"""
noisy_data(X, level) = X .+ level .* rowmeans(X) .* randn(StableRNG(NOISE_SEED), size(X))

"""The mean of the squares of A - B over all entries, by a plain loop."""
function msq(A, B)
    s = 0.0
    for i in eachindex(A)
        s += (A[i] - B[i])^2
    end
    return s / length(A)
end

"""The model for :ude (with TRUTH's alpha and gamma known) or :node."""
model(kind::Symbol) = kind === :ude ? UDE(TRUTH.alpha, TRUTH.gamma) : NeuralODE()

"""
    train(m, w0, data; bfgs_iters = BFGS_ITERS) -> (w, L)

ADAM_ITERS Adam steps at LR, then `bfgs_iters` BFGS iterations, on
`loss_and_gradient(m, ., data, H, EVERY)`; the final weights and loss.
"""
function train(m, w0, data; bfgs_iters = BFGS_ITERS)
    error("TODO: train")
end

"""
    predict(m, w, u0, T) -> Matrix

The model's states at 0, 0.25, ..., T (2 x nobs(T)), RK4 with step H from u0.
"""
function predict(m, w, u0, T)
    us = trajectory(u -> rhs(m, w, u), u0, H, EVERY * (nobs(T) - 1))
    P = zeros(2, nobs(T))
    for k in 1:nobs(T)
        P[1, k], P[2, k] = us[(k-1)*EVERY+1]
    end
    return P
end

"""
    test_error(P, X) -> Float64

The prediction error on the test window: the root mean square of P - X over
the columns after T_TRAIN (times 3.25, ..., T_TEST), divided by the mean of
X over the same entries.
"""
function test_error(P, X)
    error("TODO: test_error")
end

"""
    compare(data, X; jitter = 0) -> Vector of NamedTuples

For each seed in SEEDS: the initial weights `init_weights(StableRNG(seed))`
times `1 + jitter * eps()` (so `jitter = 1` moves each weight by about one
unit in the last place), the same for both models; each model trained on
`data` and its test error against the true states X (to T_TEST), with its
final loss and weights.
"""
function compare(data, X; jitter = 0)
    error("TODO: compare")
end

"""The median of a vector (the mean of the two middle values for an even length)."""
function median_of(v)
    s = sort(v)
    n = length(s)
    return isodd(n) ? s[(n+1)÷2] : (s[n÷2] + s[n÷2+1]) / 2
end

"""
    sign_test(wins, n) -> (p_ude, p_node)

One-sided sign-test p-values for `wins` UDE wins out of `n` starts, if each
start were a fair coin: P(X >= wins) and P(X <= wins), X ~ Binomial(n, 1/2).
"""
function sign_test(wins, n)
    error("TODO: sign_test")
end

"""The verdict for `wins` out of `n`: "ude" or "node" if that side's p < ALPHA, else "neither"."""
function verdict(wins, n)
    error("TODO: verdict")
end

"""
    term_error(w, X) -> Float64

How well the UDE's network learned the missing term (-beta x y, delta x y)
on the states X: the largest absolute difference over X's columns and both
components, divided by the largest absolute value of the true term there.
"""
function term_error(w, X)
    error("TODO: term_error")
end

"""
    gradient_check(m, w, data) -> Float64

The largest difference between `loss_and_gradient`'s gradient and central
differences with step 1e-6, divided by the largest gradient entry.
"""
function gradient_check(m, w, data)
    error("TODO: gradient_check")
end

"""
    study() -> Dict{String,Any}

Every number your report quotes, by claim id (`tutor case show ude` lists
them with what each one is). The ids:

    n_seeds t_train t_test noise_level noise_floor n_weights n_obs ref_diff rk4_err
    wins med_ude med_node err_ratio choice p_ude
    grad_err lf_ude_min lf_ude_max lf_node_min lf_node_max more_iters wins_more
    term_err short_t short_wins short_med_ude short_med_node short_term_err
    wins_jitter choice_jitter
    robust_factor robust_wins robust_ratio robust_p_ude robust_choice robust_holds
    valid_t_max valid_noise

The data: `truth_states(T_TEST)`, its first nobs(T_TRAIN) columns with
`noisy_data(., NOISE)`; `noise_floor` is msq of the data against the true
states. `ref_diff`: the largest difference between truth_states with steps
H_REF and H_REF / 2; `rk4_err`: the same against step H. The comparison
is `compare(data, X)` over SEEDS; a win is a start where the UDE's test
error is the smaller; `err_ratio` is the median of NODE's error over the
UDE's; `choice` is `verdict(wins, n)` and `p_ude` the first value of
`sign_test`. `grad_err`: gradient_check at init_weights(StableRNG(1)), the
larger of the two models. The `lf_*` are final losses over the noise
floor. `wins_more`: MORE_ITERS more BFGS iterations from each run's final
weights. `term_err`: the median over starts of term_error(UDE weights,
training states). The short claims repeat the comparison with data on
[0, SHORT_T] (same noise level and seed), and short_term_err measures the
UDE's term on the test window's states. `wins_jitter` and `choice_jitter`
repeat the comparison with `jitter = 1`. The robust claims repeat it with
noise NOISY times larger; `robust_holds` is "holds" or "fails". `choice`,
`choice_jitter` and `robust_choice` are "ude", "node" or "neither".
"""
function study()
    out = Dict{String,Any}()
    out["n_seeds"], out["t_train"], out["t_test"], out["noise_level"] = length(SEEDS), T_TRAIN, T_TEST, NOISE
    error("TODO: study")
    return out
end
