# Visible tests for UdeKit: the specification of every hole.
#
# What is tested, and against what:
# * the network on weights chosen so its output is exact, and against a
#   matrix form of the same layers;
# * every pullback against central differences, and that it adds;
# * the right-hand sides of both models, by dispatch;
# * RK4's local order and the Lotka-Volterra invariant;
# * the loss at zero on its own trajectory, and its gradient against
#   central differences for both models;
# * Adam's first step in closed form, and BFGS on Rosenbrock and a quadratic.
# Random weights come from Xoshiro with a fixed seed (Julia is pinned, so
# the stream is fixed).

using Test
using Random
using UdeKit

const EPS = eps(Float64)
const LVP = LV(1.3, 0.9, 0.8, 1.8)

# Central differences of a scalar function of a vector, step e. For a smooth
# function the truncation error is about e^2/6 |third derivative| and the
# rounding error about eps |f| / e; each test states its bound.
function cdiff(F, x::Vector{Float64}, e)
    map(eachindex(x)) do i
        xp = copy(x); xp[i] += e
        xm = copy(x); xm[i] -= e
        (F(xp) - F(xm)) / (2e)
    end
end

@testset "network: the documented weight layout" begin
    w = zeros(NWEIGHTS)
    # All weights zero: every hidden unit is rbf(0) = 1 and the output is
    # the output bias, which is zero (exact).
    @test network(w, (0.3, -2.0)) == (0.0, 0.0)
    # Output biases only (exact).
    w[56], w[57] = 0.25, -0.75
    @test network(w, (0.3, -2.0)) == (0.25, -0.75)
    # W3 all ones, biases zero: five hidden units of 1 each (exact).
    w = zeros(NWEIGHTS); w[46:55] .= 1.0
    @test network(w, (1.7, 0.2)) == (5.0, 5.0)
    # One path through the layers: W1[1,1] = w[1], W2[1,1] = w[16],
    # W3[1,1] = w[46], W3[2,1] = w[47]. h1[1] = exp(-0.25), h2[1] =
    # exp(-exp(-0.25)^2), the other h2 = 1 and carry no weight: a few
    # roundings, 8 eps relative.
    w = zeros(NWEIGHTS); w[1] = 1.0; w[16] = 1.0; w[46] = 2.0; w[47] = -3.0
    h21 = exp(-exp(-0.25)^2)
    o = network(w, (0.5, 9.0))
    @test isapprox(o[1], 2h21; rtol = 8EPS) && isapprox(o[2], -3h21; rtol = 8EPS)
    # The second input goes through W1[:, 2] = w[6:10].
    w = zeros(NWEIGHTS); w[6] = 1.0; w[16] = 1.0; w[46] = 1.0
    @test isapprox(network(w, (9.0, 0.5))[1], exp(-exp(-0.25)^2); rtol = 8EPS)
    # Random weights against the same layers written with matrices: the
    # sums are in another order (and through BLAS), so they agree to a few
    # roundings of terms of size 1: 1e-13.
    rng = Xoshiro(41)
    for _ in 1:5
        w = randn(rng, NWEIGHTS); u = (randn(rng), randn(rng))
        W1 = reshape(w[1:10], 5, 2); W2 = reshape(w[16:40], 5, 5); W3 = reshape(w[46:55], 2, 5)
        h1 = exp.(-(W1 * [u...] .+ w[11:15]) .^ 2)
        h2 = exp.(-(W2 * h1 .+ w[41:45]) .^ 2)
        out = W3 * h2 .+ w[56:57]
        @test isapprox(collect(network(w, u)), out; atol = 1e-13)
    end
end

@testset "network_pullback!: central differences, and it adds" begin
    rng = Xoshiro(7)
    for _ in 1:4
        w = randn(rng, NWEIGHTS); u = (randn(rng), randn(rng)); ob = (randn(rng), randn(rng))
        F(v) = (o = network(v, u); ob[1] * o[1] + ob[2] * o[2])
        gw = zeros(NWEIGHTS)
        ub = network_pullback!(gw, w, u, ob)
        # Step 1e-5: truncation ~ 1e-10 |F'''| (rbf's derivatives and the
        # weights are O(1), so F''' is O(10)), rounding ~ eps * 10 / 1e-5 =
        # 2e-10. Both are far below 1e-7.
        @test isapprox(gw, cdiff(F, w, 1e-5); atol = 1e-7)
        Fu(v) = (o = network(w, (v[1], v[2])); ob[1] * o[1] + ob[2] * o[2])
        @test isapprox(collect(ub), cdiff(Fu, [u...], 1e-5); atol = 1e-7)
        # It adds to gw instead of overwriting it: a second call doubles
        # every entry (v + v = 2v is exact).
        g1 = copy(gw)
        network_pullback!(gw, w, u, ob)
        @test gw == 2 .* g1
    end
end

@testset "rhs: known terms plus the network, by model" begin
    w = zeros(NWEIGHTS); w[56], w[57] = 0.5, -0.25
    # UDE: (alpha x + 0.5, -gamma y - 0.25) at (2, 3) with alpha = 1.3,
    # gamma = 1.8: (3.1, -5.65); two roundings each, 4 eps relative.
    r = rhs(UDE(1.3, 1.8), w, (2.0, 3.0))
    @test isapprox(r[1], 3.1; rtol = 4EPS) && isapprox(r[2], -5.65; rtol = 4EPS)
    # The neural ODE is the network alone (exact).
    @test rhs(NeuralODE(), w, (2.0, 3.0)) == (0.5, -0.25)
    # Other known rates are used, not fixed ones.
    @test rhs(UDE(0.0, 0.0), w, (2.0, 3.0)) == (0.5, -0.25)
    # Known part plus the exact missing term is Lotka-Volterra; the
    # network here is zero, so the UDE is the linear part only (exact).
    @test rhs(UDE(LVP.alpha, LVP.gamma), zeros(NWEIGHTS), (2.0, 3.0)) == (LVP.alpha * 2.0, -LVP.gamma * 3.0)
end

@testset "rhs_pullback!: both models against central differences" begin
    rng = Xoshiro(11)
    for m in (UDE(1.3, 1.8), NeuralODE())
        w = randn(rng, NWEIGHTS); u = (1.5 + randn(rng), 0.8 + randn(rng)); kb = (randn(rng), randn(rng))
        Fu(v) = (r = rhs(m, w, (v[1], v[2])); kb[1] * r[1] + kb[2] * r[2])
        Fw(v) = (r = rhs(m, v, u); kb[1] * r[1] + kb[2] * r[2])
        gw = zeros(NWEIGHTS)
        ub = rhs_pullback!(gw, m, w, u, kb)
        # The same bounds as for the network (the known part is linear: it
        # adds no truncation error).
        @test isapprox(collect(ub), cdiff(Fu, [u...], 1e-5); atol = 1e-7)
        @test isapprox(gw, cdiff(Fw, w, 1e-5); atol = 1e-7)
    end
    # The known part's derivative alone: the network's output is constant
    # in u when W1 = 0, so du is (alpha kb1, -gamma kb2) exactly.
    w = zeros(NWEIGHTS); w[56] = 1.0
    @test rhs_pullback!(zeros(NWEIGHTS), UDE(1.3, 1.8), w, (2.0, 3.0), (1.0, 1.0)) == (1.3, -1.8)
end

@testset "rk4_step: fourth order, and the Lotka-Volterra invariant" begin
    # u' = (-y, x) rotates; the exact step is a rotation by h. The local
    # error of an order-4 method is C h^5: halving h divides it by 32. The
    # measured slopes are 4.998 to 5.000 over h = 0.4 .. 0.05 (where
    # rounding, 1e-16, is far below the error, >= 2.6e-9); the window
    # 5 +- 0.1 excludes order 3 (slope 4).
    rot(u) = (-u[2], u[1])
    err(h) = (s = rk4_step(rot, (1.0, 0.0), h); hypot(s[1] - cos(h), s[2] - sin(h)))
    for h in (0.4, 0.2, 0.1)
        slope = log2(err(h) / err(h / 2))
        @test 4.9 < slope < 5.1
    end
    # A constant f is integrated exactly (h * c, one rounding each way).
    @test isapprox(collect(rk4_step(u -> (2.0, -1.0), (1.0, 1.0), 0.1)), [1.2, 0.9]; rtol = 4EPS)
    # V = delta x - gamma ln x + beta y - alpha ln y is constant along
    # Lotka-Volterra orbits. Over one period-ish (t = 6, 120 steps of
    # 0.05) RK4's global error is O(h^4); measured drift 1.7e-7, bound 1e-5.
    V(u) = LVP.delta * u[1] - LVP.gamma * log(u[1]) + LVP.beta * u[2] - LVP.alpha * log(u[2])
    us = trajectory(u -> lotka_volterra(u, LVP), (3.0, 1.0), 0.05, 120)
    @test length(us) == 121 && us[1] == (3.0, 1.0)
    @test maximum(abs(V(u) - V(us[1])) for u in us) < 1e-5
end

@testset "loss_and_gradient: zero on its own trajectory, exact gradient" begin
    rng = Xoshiro(3)
    w = 0.5 .* randn(rng, NWEIGHTS)
    h, every = 0.05, 5
    for m in (UDE(1.3, 1.8), NeuralODE())
        # Data that are the model's own RK4 states (same h, same start):
        # every residual is exactly zero, and so is the gradient.
        us = trajectory(u -> rhs(m, w, u), (3.0, 1.0), h, 60)
        data = reduce(hcat, [[us[5k+1]...] for k in 0:12])
        L, g = loss_and_gradient(m, w, data, h, every)
        @test iszero(L) && all(iszero, g)
    end
    # Data from the true model: L > 0, and the gradient matches central
    # differences. Step 1e-6: truncation ~ 1e-12 |L'''| and rounding ~
    # eps |L| / 1e-6 ~ 1e-10 |L|; the relative error measured is 2e-9
    # (UDE) and 4e-10 (neural ODE). Bound 1e-6 of the largest entry.
    us = trajectory(u -> lotka_volterra(u, LVP), (3.0, 1.0), h, 60)
    data = reduce(hcat, [[us[5k+1]...] for k in 0:12])
    for m in (UDE(1.3, 1.8), NeuralODE())
        L, g = loss_and_gradient(m, w, data, h, every)
        @test L > 0
        F(v) = loss_and_gradient(m, v, data, h, every)[1]
        @test isapprox(g, cdiff(F, w, 1e-6); atol = 1e-6 * maximum(abs, g))
    end
    # The loss is the mean over all 2K numbers: one data point moved by d
    # from the model's own trajectory gives L = d^2 / 2K. Adding d = 0.1 to
    # a value below 8 rounds it by at most half an ulp of 8 (8.9e-16), which
    # is 8.9e-15 relative to d; squaring doubles it. Bound 3e-14.
    m = NeuralODE()
    us = trajectory(u -> rhs(m, w, u), (3.0, 1.0), h, 60)
    data = reduce(hcat, [[us[5k+1]...] for k in 0:12])
    @test maximum(abs, data) < 8
    data[2, 7] += 0.1
    @test isapprox(loss_and_gradient(m, w, data, h, every)[1], 0.1^2 / 26; rtol = 3e-14)
    # every = 1 (an observation every step) is allowed.
    us = trajectory(u -> rhs(m, w, u), (3.0, 1.0), h, 4)
    @test iszero(loss_and_gradient(m, w, reduce(hcat, [[u...] for u in us]), h, 1)[1])
end

@testset "adam: the first step in closed form" begin
    # fg is a quadratic with gradient w - c. After one step the bias
    # corrections make m = g and v = g^2, so each weight moves by
    # lr * g / (|g| + 1e-8): almost lr * sign(g), whatever the size of g.
    # The formula is evaluated the same way: a few roundings, 8 eps each.
    c = [1.0, -2.0, 0.5]
    fg(w) = (0.5 * sum(abs2, w .- c), w .- c)
    w0 = [0.0, 0.0, 0.0]
    w1 = adam(fg, w0; iters = 1, lr = 0.1)
    g0 = w0 .- c
    @test all(isapprox.(w1, w0 .- 0.1 .* g0 ./ (abs.(g0) .+ 1e-8); rtol = 8EPS))
    @test all(abs.(w1 .- w0) .> 0.1 * (1 - 1e-7))     # each step is lr, not lr |g|
    @test w0 == [0.0, 0.0, 0.0]          # w0 is not modified
    # Zero steps return a copy of w0.
    @test adam(fg, w0; iters = 0, lr = 0.1) == w0
    # Second step: g2 = w1 - c, m = 0.9*0.1 g1 + 0.1 g2 over 1 - 0.81, v
    # likewise over 1 - 0.999^2. Computed from the formula (same
    # operations): 4 eps relative.
    g1 = w0 .- c; g2 = w1 .- c
    m = (0.09 .* g1 .+ 0.1 .* g2) ./ (1 - 0.9^2)
    v = (0.999 * 0.001 .* g1 .^ 2 .+ 0.001 .* g2 .^ 2) ./ (1 - 0.999^2)
    @test all(isapprox.(adam(fg, w0; iters = 2, lr = 0.1), w1 .- 0.1 .* m ./ (sqrt.(v) .+ 1e-8); rtol = 1e-14))
end

@testset "bfgs: Rosenbrock and a quadratic" begin
    rosen(w) = ((1 - w[1])^2 + 100 * (w[2] - w[1]^2)^2,
                [-2 * (1 - w[1]) - 400 * w[1] * (w[2] - w[1]^2), 200 * (w[2] - w[1]^2)])
    w0 = [-1.2, 1.0]
    w, L, its = bfgs(rosen, w0; iters = 200)
    # The minimum is (1, 1) with value 0. Measured: reached exactly (the
    # gradient becomes zero) after 43 iterations; the bound is 1e-8 in w,
    # at most 100 iterations.
    @test maximum(abs.(w .- 1)) < 1e-8 && its <= 100
    @test L == rosen(w)[1] && w0 == [-1.2, 1.0]
    # An ill-conditioned quadratic in 6 variables (condition 1e4): the
    # gradient falls below 1e-10 within 100 iterations (measured: 1.9e-12
    # after 50, 1.3e-30 after 60, superlinear once the inverse Hessian is
    # learned; at 40 it is still 0.98, so the margin is about 50 iterations).
    A = [10.0^((i - 1) * 4 / 5) for i in 1:6]
    quad(w) = (0.5 * sum(A .* w .^ 2), A .* w)
    w, L, its = bfgs(quad, ones(6); iters = 100)
    @test maximum(abs.(A .* w)) < 1e-10
    # It stops when no step lowers the loss: at the minimum it does
    # nothing (0 iterations).
    w, L, its = bfgs(quad, zeros(6); iters = 10)
    @test its == 0 && w == zeros(6)
    # The iteration limit is respected.
    @test bfgs(rosen, w0; iters = 3)[3] == 3
end
