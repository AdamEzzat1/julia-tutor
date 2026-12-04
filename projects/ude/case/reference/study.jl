# The ude case study (milestone 3), reference version.
#
# Loaded by the case checker into a module where your package is `UdeKit`.
# Every value `study()` returns can be quoted in report.qmd with a
# `{claim:<id>}` tag; the checker re-runs this file in a fresh process twice
# and compares. Nothing here may read a clock, and every random number comes
# from a StableRNG with a seed written below.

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
    fg(w) = loss_and_gradient(m, w, data, H, EVERY)
    wa = adam(fg, w0; iters = ADAM_ITERS, lr = LR)
    w, L, _ = bfgs(fg, wa; iters = bfgs_iters)
    return w, L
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
    cols = (nobs(T_TRAIN)+1):nobs(T_TEST)
    s, a, n = 0.0, 0.0, 0
    for k in cols, i in 1:2
        s += (P[i, k] - X[i, k])^2
        a += X[i, k]
        n += 1
    end
    return sqrt(s / n) / (a / n)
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
    u0 = (data[1, 1], data[2, 1])
    map(SEEDS) do s
        w0 = init_weights(StableRNG(s)) .* (1 + jitter * eps())
        wu, Lu = train(model(:ude), w0, data)
        wn, Ln = train(model(:node), w0, data)
        (seed = s, Lu = Lu, Ln = Ln, eu = test_error(predict(model(:ude), wu, u0, T_TEST), X),
         en = test_error(predict(model(:node), wn, u0, T_TEST), X), wu = wu, wn = wn)
    end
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
    pmf(k) = binomial(n, k) / 2.0^n
    return sum(pmf(k) for k in wins:n), sum(pmf(k) for k in 0:wins)
end

"""The verdict for `wins` out of `n`: "ude" or "node" if that side's p < ALPHA, else "neither"."""
function verdict(wins, n)
    pu, pn = sign_test(wins, n)
    return pu < ALPHA ? "ude" : pn < ALPHA ? "node" : "neither"
end

"""
    term_error(w, X) -> Float64

How well the UDE's network learned the missing term (-beta x y, delta x y)
on the states X: the largest absolute difference over X's columns and both
components, divided by the largest absolute value of the true term there.
"""
function term_error(w, X)
    d, s = 0.0, 0.0
    for k in axes(X, 2)
        x, y = X[1, k], X[2, k]
        t = (-TRUTH.beta * x * y, TRUTH.delta * x * y)
        n = network(w, (x, y))
        d = max(d, abs(n[1] - t[1]), abs(n[2] - t[2]))
        s = max(s, abs(t[1]), abs(t[2]))
    end
    return d / s
end

"""
    gradient_check(m, w, data) -> Float64

The largest difference between `loss_and_gradient`'s gradient and central
differences with step 1e-6, divided by the largest gradient entry.
"""
function gradient_check(m, w, data)
    _, g = loss_and_gradient(m, w, data, H, EVERY)
    d = 0.0
    for i in eachindex(w)
        wp = copy(w); wp[i] += 1e-6
        wm = copy(w); wm[i] -= 1e-6
        c = (loss_and_gradient(m, wp, data, H, EVERY)[1] - loss_and_gradient(m, wm, data, H, EVERY)[1]) / 2e-6
        d = max(d, abs(g[i] - c))
    end
    return d / maximum(abs, g)
end

function study()
    out = Dict{String,Any}()
    out["n_seeds"], out["t_train"], out["t_test"], out["noise_level"] = length(SEEDS), T_TRAIN, T_TEST, NOISE

    # ---- the data and its scales -------------------------------------------------------------------
    X = truth_states(T_TEST)
    Xtr = X[:, 1:nobs(T_TRAIN)]
    data = noisy_data(Xtr, NOISE)
    floor_ = msq(data, Xtr)                 # the loss the true model scores on these data
    out["noise_floor"] = floor_
    out["n_weights"] = NWEIGHTS
    out["n_obs"] = length(data)

    # ---- the model: how good are the reference and the integrator? ----------------------------------------
    X2 = truth_states(T_TEST; h = H_REF / 2)
    out["ref_diff"] = maximum(abs.(X .- X2))
    Xh = truth_states(T_TEST; h = H)
    out["rk4_err"] = maximum(abs.(Xh .- X))

    # ---- the question: UDE against neural ODE over the seeds ------------------------------------------
    rows = compare(data, X)
    n = length(rows)
    wins = count(r -> r.eu < r.en, rows)
    out["wins"] = wins
    out["med_ude"] = median_of([r.eu for r in rows])
    out["med_node"] = median_of([r.en for r in rows])
    out["err_ratio"] = median_of([r.en / r.eu for r in rows])
    out["p_ude"] = sign_test(wins, n)[1]
    out["choice"] = verdict(wins, n)

    # ---- verification: the gradient, the fit, the training budget -------------------------------------
    w0 = init_weights(StableRNG(first(SEEDS)))
    out["grad_err"] = max(gradient_check(model(:ude), w0, data), gradient_check(model(:node), w0, data))
    out["lf_ude_min"] = minimum(r.Lu for r in rows) / floor_
    out["lf_ude_max"] = maximum(r.Lu for r in rows) / floor_
    out["lf_node_min"] = minimum(r.Ln for r in rows) / floor_
    out["lf_node_max"] = maximum(r.Ln for r in rows) / floor_
    # MORE_ITERS more BFGS iterations from where each run stopped: does the answer move?
    u0 = (data[1, 1], data[2, 1])
    more = map(rows) do r
        fu(w) = loss_and_gradient(model(:ude), w, data, H, EVERY)
        fn(w) = loss_and_gradient(model(:node), w, data, H, EVERY)
        wu = bfgs(fu, r.wu; iters = MORE_ITERS)[1]
        wn = bfgs(fn, r.wn; iters = MORE_ITERS)[1]
        (test_error(predict(model(:ude), wu, u0, T_TEST), X), test_error(predict(model(:node), wn, u0, T_TEST), X))
    end
    out["more_iters"] = MORE_ITERS
    out["wins_more"] = count(e -> e[1] < e[2], more)

    # ---- validation: did the network learn the missing term, and where can it be trusted? ---------------
    out["term_err"] = median_of([term_error(r.wu, Xtr) for r in rows])
    Xs = X[:, 1:nobs(SHORT_T)]
    short = compare(noisy_data(Xs, NOISE), X)
    out["short_t"] = SHORT_T
    out["short_wins"] = count(r -> r.eu < r.en, short)
    out["short_med_ude"] = median_of([r.eu for r in short])
    out["short_med_node"] = median_of([r.en for r in short])
    out["short_term_err"] = median_of([term_error(r.wu, X[:, (nobs(SHORT_T)+1):nobs(T_TEST)]) for r in short])

    # ---- uncertainty: the same starts moved by one unit in the last place -------------------------------
    # Training is chaotic: a change far below anything physical can send a
    # start to another minimum. The count may move; the verdict should not.
    jit = compare(data, X; jitter = 1)
    out["wins_jitter"] = count(r -> r.eu < r.en, jit)
    out["choice_jitter"] = verdict(out["wins_jitter"], n)

    # ---- uncertainty: noise four times larger ------------------------------------------------------------
    noisy = compare(noisy_data(Xtr, NOISY * NOISE), X)
    rw = count(r -> r.eu < r.en, noisy)
    out["robust_factor"] = NOISY
    out["robust_wins"] = rw
    out["robust_ratio"] = median_of([r.en / r.eu for r in noisy])
    out["robust_p_ude"] = sign_test(rw, n)[1]
    out["robust_choice"] = verdict(rw, n)
    out["robust_holds"] = out["robust_choice"] == out["choice"] ? "holds" : "fails"

    # ---- where the conclusion was tested --------------------------------------------------------------
    out["valid_t_max"] = T_TEST
    out["valid_noise"] = NOISE
    return out
end
