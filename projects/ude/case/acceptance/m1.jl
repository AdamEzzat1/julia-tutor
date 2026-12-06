# Hidden acceptance tests, milestone 1: the model's five stage-1 holes, on
# weights, states, rates and problems the visible tests do not use. Every
# tolerance is derived in a comment.

using Test
using Random
using UdeKit

const EPS = eps(Float64)

# Central differences (see the visible tests for the error model).
function cdiff(F, x::Vector{Float64}, e)
    map(eachindex(x)) do i
        xp = copy(x); xp[i] += e
        xm = copy(x); xm[i] -= e
        (F(xp) - F(xm)) / (2e)
    end
end

# A callable struct, for rk4_step on something that is not a function.
struct Decay
    k::Float64
end
(d::Decay)(u) = (-d.k * u[1], -d.k * u[2])

# The same network written with matrices, independently of the layout loop.
function matrix_network(w, u)
    W1 = reshape(w[1:10], 5, 2); W2 = reshape(w[16:40], 5, 5); W3 = reshape(w[46:55], 2, 5)
    h1 = exp.(-(W1 * [u[1], u[2]] .+ w[11:15]) .^ 2)
    h2 = exp.(-(W2 * h1 .+ w[41:45]) .^ 2)
    return W3 * h2 .+ w[56:57]
end

@testset "network-layout-other-weights" begin
    rng = Xoshiro(2024)
    # Random weights and states, including large and negative inputs where
    # the rbf units are nearly zero: agreement to a few roundings of terms
    # of size up to |w| ~ 3 (1e-13 absolute).
    for scale in (0.3, 1.0, 3.0), _ in 1:4
        w = scale .* randn(rng, NWEIGHTS)
        u = (8 * randn(rng), 8 * randn(rng))
        @test isapprox(collect(network(w, u)), matrix_network(w, u); atol = 1e-13 * max(1, scale^2))
    end
    # Each W2 entry reaches the output only through its own row: W2[3, 4]
    # = w[15 + 3 + 5*3] = w[33]. With W1 = 0 every h1 is 1, so h2[3] =
    # rbf(W2[3, 4]) and the rest rbf(0) = 1; W3[2, 3] = w[45 + 2 + 2*2] =
    # w[51] picks h2[3] alone (exact up to two roundings: 4 eps).
    w = zeros(NWEIGHTS); w[33] = 0.7; w[51] = 1.0
    o = network(w, (1.0, 1.0))
    @test iszero(o[1]) && isapprox(o[2], exp(-0.49); rtol = 4EPS)
    # The output is a pure function: no state between calls.
    w = randn(rng, NWEIGHTS)
    @test network(w, (0.5, 0.5)) === network(w, (0.5, 0.5))
end

@testset "network-pullback-dot-test" begin
    rng = Xoshiro(99)
    for _ in 1:6
        w = 1.5 .* randn(rng, NWEIGHTS)
        u = (2 * randn(rng), 2 * randn(rng))
        ob = (randn(rng), randn(rng))
        w_before = copy(w)
        gw = fill(0.25, NWEIGHTS)            # it must add to what is there
        ub = network_pullback!(gw, w, u, ob)
        @test w == w_before
        F(v) = (o = network(v, u); ob[1] * o[1] + ob[2] * o[2])
        # Step 1e-5, weights up to ~4: F''' up to ~1e3, truncation 1e-7,
        # rounding ~ eps * 10 / 1e-5 = 2e-10. Bound 1e-6.
        @test isapprox(gw .- 0.25, cdiff(F, w, 1e-5); atol = 1e-6)
        # The dot-product test: for a direction d, <gw, d> is the
        # directional derivative of F, computed here by a central
        # difference along d (same error model, one evaluation pair).
        d = randn(rng, NWEIGHTS)
        dd = (F(w .+ 1e-5 .* d) - F(w .- 1e-5 .* d)) / 2e-5
        g = gw .- 0.25
        @test isapprox(sum(g .* d), dd; atol = 1e-6 * (1 + abs(dd)))
        Fu(v) = (o = network(w, (v[1], v[2])); ob[1] * o[1] + ob[2] * o[2])
        @test isapprox(collect(ub), cdiff(Fu, [u...], 1e-5); atol = 1e-6)
    end
end

@testset "rhs-other-rates" begin
    rng = Xoshiro(5)
    w = randn(rng, NWEIGHTS)
    for (a, c) in ((0.4, 2.5), (-1.0, 0.0), (3.0, -0.5))
        u = (randn(rng), randn(rng))
        n = network(w, u)
        r = rhs(UDE(a, c), w, u)
        # One multiply and one add per component: 2 roundings, 4 eps of
        # the largest term.
        @test isapprox(r[1], a * u[1] + n[1]; atol = 4EPS * (abs(a * u[1]) + abs(n[1])))
        @test isapprox(r[2], -c * u[2] + n[2]; atol = 4EPS * (abs(c * u[2]) + abs(n[2])))
    end
    @test rhs(NeuralODE(), w, (0.1, 0.2)) === network(w, (0.1, 0.2))
end

@testset "rhs-pullback-known-part" begin
    rng = Xoshiro(17)
    for (a, c) in ((0.4, 2.5), (2.0, 0.3))
        w = randn(rng, NWEIGHTS)
        u = (randn(rng), randn(rng))
        kb = (randn(rng), randn(rng))
        g1 = zeros(NWEIGHTS)
        b = network_pullback!(g1, w, u, kb)
        g2 = zeros(NWEIGHTS)
        r = rhs_pullback!(g2, UDE(a, c), w, u, kb)
        # The weight gradient is the network's, exactly (same operations).
        @test g2 == g1
        # The state gradient adds (a kb1, -c kb2): one add each.
        @test isapprox(collect(r), [b[1] + a * kb[1], b[2] - c * kb[2]]; rtol = 4EPS, atol = 4EPS)
        @test rhs_pullback!(zeros(NWEIGHTS), NeuralODE(), w, u, kb) == b
    end
end

@testset "rk4-nonlinear-order" begin
    # u' = (u2, -sin u1), the pendulum, from (1, 0): no closed form, so the
    # local error is measured against 64 RK4 steps of h/64 (whose own error
    # is 64^-4 = 6e-8 of a single step's, negligible). Slopes of an order-4
    # method's local error: 5. Measured 5.00 to 5.02 for h = 0.4 .. 0.1;
    # the window 5 +- 0.15 excludes order 3 (slope 4).
    pend(u) = (u[2], -sin(u[1]))
    function fine(u, h)
        for _ in 1:64
            u = rk4_step(pend, u, h / 64)
        end
        return u
    end
    lerr(h) = (s = rk4_step(pend, (1.0, 0.0), h); f = fine((1.0, 0.0), h); hypot(s[1] - f[1], s[2] - f[2]))
    for h in (0.4, 0.2)
        @test 4.85 < log2(lerr(h) / lerr(h / 2)) < 5.15
    end
    # A linear right-hand side u' = A u: RK4 is exp(hA) to fourth order.
    # For A = [0 1; 0 0] (nilpotent), exp(hA) = I + hA exactly, and so is
    # RK4: (1, 2) -> (1 + 2h, 2) (2 roundings).
    s = rk4_step(u -> (u[2], 0.0), (1.0, 2.0), 0.3)
    @test isapprox(s[1], 1.6; rtol = 4EPS) && s[2] == 2.0
    # Any callable works, including a struct with a call method.
    s = rk4_step(Decay(1.0), (1.0, 1.0), 0.1)
    # The RK4 factor 1 - z + z^2/2 - z^3/6 + z^4/24 at z = 0.1 (a few
    # roundings: 8 eps).
    r = 1 - 0.1 + 0.01 / 2 - 0.001 / 6 + 0.0001 / 24
    @test isapprox(s[1], r; rtol = 8EPS) && isapprox(s[2], r; rtol = 8EPS)
end
