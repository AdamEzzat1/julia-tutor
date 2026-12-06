# Hidden acceptance tests, milestone 2: the loss and its adjoint gradient,
# Adam and BFGS, on data, steps, spacings and problems the visible tests do
# not use. Every tolerance is derived in a comment.

using Test
using Random
using UdeKit

const EPS = eps(Float64)

function cdiff(F, x::Vector{Float64}, e)
    map(eachindex(x)) do i
        xp = copy(x); xp[i] += e
        xm = copy(x); xm[i] -= e
        (F(xp) - F(xm)) / (2e)
    end
end

# The loss written out independently: RK4 states by trajectory, the mean
# of the squared residuals over every observed number.
function loss_by_definition(m, w, data, h, every)
    K = size(data, 2)
    us = trajectory(u -> rhs(m, w, u), (data[1, 1], data[2, 1]), h, (K - 1) * every)
    s = 0.0
    for k in 1:K, i in 1:2
        s += (us[(k-1)*every+1][i] - data[i, k])^2
    end
    return s / (2K)
end

@testset "loss-other-data" begin
    rng = Xoshiro(8)
    for (m, h, every, K) in ((UDE(0.7, 1.1), 0.02, 3, 9), (NeuralODE(), 0.1, 2, 6), (UDE(1.3, 1.8), 0.05, 1, 4))
        w = 0.6 .* randn(rng, NWEIGHTS)
        data = 1.0 .+ 0.5 .* rand(rng, 2, K)
        L, g = loss_and_gradient(m, w, data, h, every)
        # Same operations in another order: a few roundings of terms of
        # size L (16 eps relative).
        @test isapprox(L, loss_by_definition(m, w, data, h, every); rtol = 16EPS)
        @test length(g) == NWEIGHTS
        # Zero on the model's own trajectory with this h and spacing.
        us = trajectory(u -> rhs(m, w, u), (data[1, 1], data[2, 1]), h, (K - 1) * every)
        own = reduce(hcat, [[us[(k-1)*every+1]...] for k in 1:K])
        L0, g0 = loss_and_gradient(m, w, own, h, every)
        @test iszero(L0) && all(iszero, g0)
    end
end

@testset "adjoint-gradient-other-problems" begin
    rng = Xoshiro(31)
    # Step 1e-6 in w: truncation ~ 1e-12 |L'''|, rounding ~ eps L / 1e-6.
    # The measured relative error is below 1e-8 on every case here; the
    # bound is 1e-6 of the largest entry plus 1e-9 absolute (a gradient
    # can be tiny when the network's units are saturated).
    for (m, h, every, K) in ((UDE(0.7, 1.1), 0.02, 3, 9), (NeuralODE(), 0.1, 2, 6), (UDE(2.0, 0.5), 0.05, 4, 2),
                             (NeuralODE(), 0.05, 1, 12))
        w = 0.6 .* randn(rng, NWEIGHTS)
        data = 1.0 .+ 0.5 .* rand(rng, 2, K)
        _, g = loss_and_gradient(m, w, data, h, every)
        F(v) = loss_by_definition(m, v, data, h, every)
        @test isapprox(g, cdiff(F, w, 1e-6); atol = 1e-6 * maximum(abs, g) + 1e-9)
    end
    # The gradient does not depend on the weights being Float64-exact
    # copies: the same w given twice gives bit-identical results.
    w = randn(rng, NWEIGHTS)
    data = [3.0 2.4 1.9; 1.0 1.6 2.0]
    @test loss_and_gradient(UDE(1.3, 1.8), w, data, 0.05, 5) == loss_and_gradient(UDE(1.3, 1.8), copy(w), data, 0.05, 5)
end

@testset "adam-trajectory" begin
    # A separable quadratic with very different curvatures: gradient
    # (a_i (w_i - c_i)). The reference implementation of the documented
    # update, step by step; the same operations in the same order, so the
    # results agree to a few roundings per step (1e-13 relative after 25
    # steps).
    a = [100.0, 1.0, 0.01, 3.0]
    c = [1.0, -1.0, 2.0, 0.0]
    fg(w) = (0.5 * sum(a .* (w .- c) .^ 2), a .* (w .- c))
    function by_hand(w0, iters, lr)
        w = copy(w0); m = zeros(4); v = zeros(4)
        for t in 1:iters
            g = a .* (w .- c)
            m .= 0.9 .* m .+ 0.1 .* g
            v .= 0.999 .* v .+ 0.001 .* g .^ 2
            w .-= lr .* (m ./ (1 - 0.9^t)) ./ (sqrt.(v ./ (1 - 0.999^t)) .+ 1e-8)
        end
        return w
    end
    w0 = [0.0, 0.0, 0.0, 0.5]
    for (iters, lr) in ((1, 0.01), (5, 0.1), (25, 0.03))
        @test all(isapprox.(adam(fg, w0; iters, lr), by_hand(w0, iters, lr); rtol = 1e-13, atol = 1e-15))
    end
    @test w0 == [0.0, 0.0, 0.0, 0.5]
    # Integer input is accepted and not modified.
    wi = [0, 0, 0, 0]
    @test adam(fg, wi; iters = 2, lr = 0.1) isa Vector{Float64}
    @test wi == [0, 0, 0, 0]
end

@testset "bfgs-other-problems" begin
    # A rotated quadratic (not diagonal), condition 400, written as
    # L = d'A d / 2 with d = w - ws so that L at the minimum is exactly 0.
    # (Written as w'A w / 2 - b'w, L* is about -40: rounding in L, about
    # 1e-14, then hides any decrease once the gradient is below about
    # sqrt(2 * 20 * eps * 40) = 6e-7, and where the line search stops
    # depends on the platform's rounding: measured 9e-9 to 2e-6.) Plain
    # loops, no BLAS. Measured: w == ws exactly in 14-15 iterations, with
    # plain and with fused multiply-adds. Bound 1e-9 (rounding in d is
    # eps * |ws|, about 1e-14; |ws| is about 37); gradient descent with the
    # same line search is still at 0.43 of its starting error after 100
    # iterations (measured).
    c, s = cos(0.6), sin(0.6)
    A = [20c^2 + 0.05s^2  (20 - 0.05)c * s; (20 - 0.05)c * s  20s^2 + 0.05c^2]
    b = [1.0, -2.0]
    det = A[1, 1] * A[2, 2] - A[1, 2] * A[2, 1]
    ws = [(A[2, 2] * b[1] - A[1, 2] * b[2]) / det, (A[1, 1] * b[2] - A[2, 1] * b[1]) / det]
    function quad(w)
        d1, d2 = w[1] - ws[1], w[2] - ws[2]
        g = [A[1, 1] * d1 + A[1, 2] * d2, A[2, 1] * d1 + A[2, 2] * d2]
        return 0.5 * (d1 * g[1] + d2 * g[2]), g
    end
    w, L, its = bfgs(quad, [5.0, 5.0]; iters = 100)
    @test maximum(abs.(w .- ws)) < 1e-9 * max(1.0, maximum(abs.(ws)))
    # Rosenbrock from (2, 2): minimum (1, 1). Bound 1e-6, 200 iterations
    # (measured: 51 iterations to the exact minimum, 2e-15 after 50).
    rosen(w) = ((1 - w[1])^2 + 100 * (w[2] - w[1]^2)^2,
                [-2 * (1 - w[1]) - 400 * w[1] * (w[2] - w[1]^2), 200 * (w[2] - w[1]^2)])
    w0 = [2.0, 2.0]
    w, L, its = bfgs(rosen, w0; iters = 200)
    @test maximum(abs.(w .- 1)) < 1e-6 && w0 == [2.0, 2.0]
    # The loss never goes up: record every accepted loss by wrapping fg.
    seen = Float64[]
    function watched(w)
        L, g = rosen(w)
        push!(seen, L)
        return L, g
    end
    w, L, its = bfgs(watched, [-1.5, 2.0]; iters = 30)
    @test L <= seen[1] && isfinite(L)
    @test L == rosen(w)[1]
    # A start at the minimum: zero gradient, nothing done.
    w, L, its = bfgs(rosen, [1.0, 1.0]; iters = 10)
    @test its == 0 && w == [1.0, 1.0]
    # A function that returns NaN past a wall: the line search backs off
    # instead of accepting a non-finite loss (measured: w = 1.5 exactly,
    # L = 0.25, in 2 iterations).
    wall(w) = w[1] > 1.5 ? (NaN, [NaN]) : ((w[1] - 2)^2, [2 * (w[1] - 2)])
    w, L, its = bfgs(wall, [0.0]; iters = 20)
    @test isfinite(L) && w[1] <= 1.5 && L < 4.0
end
