# Hidden acceptance tests, milestone 2: Nelder-Mead, the finite-difference
# Hessian, the profile and its interval, on functions, dimensions, grids and
# shapes the visible tests do not use. Every tolerance is derived in a
# comment or labelled "measured".

using Test
using Random
using IdentKit

const EPS = eps(Float64)

@testset "nelder-mead-other-problems" begin
    # A rotated quadratic in 4 dimensions, condition 50: the stopping rule
    # on f gives x to about sqrt(tol / smallest curvature) = 1e-5 (measured
    # 3.5e-6 in 176 iterations). Bound 1e-4.
    c = [1.0, -1.0, 0.5, 2.0]
    function q4(x)
        d = x .- c
        return d[1]^2 + 50 * d[2]^2 + (d[3] + d[4])^2 + 5 * (d[3] - d[4])^2 + 1.0
    end
    x0 = zeros(4)
    x, fx, its = nelder_mead(q4, x0; iters = 5000)
    @test maximum(abs.(x .- c)) < 1e-4 && isapprox(fx, 1.0; atol = 1e-8) && iszero(x0)
    # One dimension: the simplex is an interval. Minimum of (x - 3)^2 + 2.
    x, fx, its = nelder_mead(v -> (v[1] - 3)^2 + 2, [0.0]; step = 1.0)
    @test isapprox(x[1], 3.0; atol = 1e-4) && its > 0
    # The first iteration of the documented moves, by hand: f = sum of
    # squares from (1, 1) with step 1. Simplex (1,1), (2,1), (1,2) with f
    # 2, 5, 5; sorted stably: (1,1), (2,1), (1,2). Centroid (1.5, 1);
    # reflect the worst (1,2) to (2, 0): f 4, not below the best 2 but
    # below the second-worst 5, so it replaces the worst. After one iteration the best
    # point is still (1, 1) with f 2.
    x, fx, its = nelder_mead(v -> v[1]^2 + v[2]^2, [1.0, 1.0]; step = 1.0, iters = 1)
    @test its == 1 && isequal(x, [1.0, 1.0]) && isequal(fx, 2.0)
    # Integer input is accepted and not modified.
    xi = [2, 2]
    x, fx, its = nelder_mead(v -> (v[1] - 1)^2 + (v[2] + 1)^2, xi)
    @test x isa Vector{Float64} && xi == [2, 2] && maximum(abs.(x .- [1.0, -1.0])) < 1e-4
    # Already converged: a constant function stops before any move.
    x, fx, its = nelder_mead(v -> 7.0, [0.3, 0.4])
    @test its == 0 && isequal(fx, 7.0)
end

@testset "fd-hessian-other-functions" begin
    # f = sin(x1) x2^2 + exp(x2 x3): exact Hessian below. Central
    # differences err by h^2 / 12 f'''' on the diagonal and h^2 / 6 times
    # third-order mixed terms off it: with h = 1e-3 and derivatives below
    # 10 that is under 2e-5. Measured 2.2e-7. Bound 1e-4.
    f(x) = sin(x[1]) * x[2]^2 + exp(x[2] * x[3])
    x = [0.4, 0.7, -0.3]
    s, c, e = sin(x[1]), cos(x[1]), exp(x[2] * x[3])
    H = [-s*x[2]^2 2c*x[2] 0.0;
         2c*x[2] 2s+x[3]^2*e e*(1+x[2]*x[3]);
         0.0 e*(1+x[2]*x[3]) x[2]^2*e]
    Hfd = fd_hessian(f, x)
    @test isapprox(Hfd, H; atol = 1e-4) && isequal(Hfd, permutedims(Hfd))
    # The step is a keyword: a smaller step on a quadratic is still exact
    # up to rounding (terms of size 1 / h^2 * eps: 2e-8 at h = 1e-4).
    q(v) = 3 * v[1]^2 - v[1] * v[2] + 0.5 * v[2]^2
    @test isapprox(fd_hessian(q, [1.0, 2.0]; h = 1e-4), [6.0 -1.0; -1.0 1.0]; atol = 1e-6)
    @test isequal(x, [0.4, 0.7, -0.3])
end

@testset "profile-on-known-cases" begin
    # A correlated quadratic f = 0.5 (x - c)' A (x - c): its profile along i
    # is 0.5 (a - c_i)^2 / (A^-1)_ii exactly. A and its inverse by hand.
    A = [2.0 0.8 0.3; 0.8 1.0 -0.2; 0.3 -0.2 0.5]
    c = [0.5, -1.0, 2.0]
    f(x) = (d = x .- c; 0.5 * (d' * A * d))
    Ainv = inv(A)
    for i in 1:3
        grid = collect(range(c[i] - 2, c[i] + 2; length = 11))
        v = profile(f, c, i, grid)
        # The inner minimizations stop on f to tol 1e-10 relative to
        # |f| + tol: errors of 1e-10 absolute at the larger values
        # (measured 4e-11). Bound 1e-8.
        @test all(isapprox.(v, 0.5 .* (grid .- c[i]) .^ 2 ./ Ainv[i, i]; atol = 1e-8))
    end
    # A curved valley (a banana): the profile along x1 of
    # (x2 - x1^2)^2 + 0.1 (x1 - 1)^2 is 0.1 (x1 - 1)^2, reached only by
    # following x2 = x1^2. The start xhat is at the minimum. Nelder-Mead
    # stalls on the steep walls of this valley far from the start even
    # after its restarts: measured 1.6e-4 at the worst grid point (the
    # valley's floor itself is 0.4 there). Bound 1e-3, still far below the
    # slice, which is off by up to 64 at x1 = 3.
    g(x) = (x[2] - x[1]^2)^2 + 0.1 * (x[1] - 1)^2
    grid = collect(range(-1.0, 3.0; length = 17))
    v = profile(g, [1.0, 1.0], 1, grid)
    @test all(isapprox.(v, 0.1 .* (grid .- 1) .^ 2; atol = 1e-3))
    # The grid point nearest xhat need not be the first, last or middle one.
    v = profile(f, c, 2, collect(range(-1.6, 3.0; length = 7)))
    @test length(v) == 7 && all(isfinite, v)
end

@testset "profile-interval-shapes" begin
    # An asymmetric profile: 2 x^2 for x < 0 and 0.5 x^2 for x >= 0, on an
    # uneven grid. Each side's root is linear, so the crossings are exact
    # up to rounding: -sqrt(t / 2) and sqrt(2 t) with t = CHI2_95 / 2.
    grid = [-3.0, -2.0, -1.5, -0.7, -0.1, 0.0, 0.4, 1.3, 2.2, 3.5]
    vals = [x < 0 ? 2x^2 : 0.5x^2 for x in grid]
    t = CHI2_95 / 2
    lo, hi = profile_interval(grid, vals, 0.0)
    @test isapprox(lo, -sqrt(t / 2); atol = 1e-13) && isapprox(hi, sqrt(2t); atol = 1e-13)
    # Another threshold, and fmin below the grid's minimum value (the
    # profile was beaten elsewhere): the roots use vals - fmin.
    lo, hi = profile_interval(grid, vals .+ 0.5, 0.0; threshold = 2.0)
    @test -3.0 < lo < 0.0 && 0.0 < hi < 3.5
    # Open on the right only, closed on the left; and open on both.
    vals2 = [x < 0 ? x^2 : 0.0 for x in grid]
    lo, hi = profile_interval(grid, vals2, 0.0)
    @test isapprox(lo, -sqrt(t); atol = 1e-13) && isinf(hi) && hi > 0
    lo, hi = profile_interval(grid, fill(0.3, 10), 0.3)
    @test isinf(lo) && lo < 0 && isinf(hi) && hi > 0
    # The minimum at the edge of the grid: that side is open.
    g2 = collect(0.0:0.5:4.0)
    lo, hi = profile_interval(g2, g2 .^ 2, 0.0)
    @test isinf(lo) && lo < 0 && isapprox(hi, sqrt(t); atol = 1e-13)
end
