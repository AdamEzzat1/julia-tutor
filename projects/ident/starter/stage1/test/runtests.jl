# Visible tests for IdentKit. Every tolerance is derived in a comment or
# labelled "measured" with the value seen.

using Test
using Random
using IdentKit

const EPS = eps(Float64)

@testset "IdentKit" begin

@testset "sir right-hand side" begin
    # Two multiplies and one subtraction: exact up to 3 roundings (4 eps).
    d = sir((0.6, 0.3), 0.5, 0.2)
    @test isapprox(d[1], -0.09; rtol = 4EPS) && isapprox(d[2], 0.09 - 0.06; rtol = 8EPS)
    # S + I + R is conserved, so dS + dI = -gamma I exactly in exact
    # arithmetic (the infection term cancels): 2 roundings.
    for (u, b, g) in (((0.9, 0.05), 0.4, 0.1), ((0.2, 0.7), 1.3, 0.9))
        d = sir(u, b, g)
        @test isapprox(d[1] + d[2], -g * u[2]; atol = 4EPS * (b * u[1] * u[2] + g * u[2]))
    end
    # No infection without infectious people.
    @test all(iszero, sir((0.99, 0.0), 0.5, 0.2))
end

@testset "rk4 order" begin
    # u' = (-u1, u1 - 2 u2) from (1, 0): u1 = e^-t, u2 = e^-t - e^-2t.
    # Global error after integrating to t = 1 scales like h^4; halving h
    # divides it by 16 (log2 = 4). Measured slopes 4.13, 4.06, 4.03 for
    # h = 1/10, 1/20, 1/40 (approaching 4 from above as the h^5 term fades;
    # 4.25 at h = 1/5, left out); the window 4 +- 0.2 excludes order 3 and 5.
    f(u) = (-u[1], u[1] - 2 * u[2])
    function err(n)
        u = (1.0, 0.0)
        for _ in 1:n
            u = rk4_step(f, u, 1 / n)
        end
        return hypot(u[1] - exp(-1), u[2] - (exp(-1) - exp(-2)))
    end
    for n in (10, 20, 40)
        @test 3.8 < log2(err(n) / err(2n)) < 4.2
    end
    # A constant right-hand side is integrated exactly (2 roundings).
    s = rk4_step(u -> (2.0, -1.0), (1.0, 1.0), 0.25)
    @test isapprox(s[1], 1.5; rtol = 4EPS) && isapprox(s[2], 0.75; rtol = 4EPS)
end

@testset "expected cases" begin
    th = [log(0.45), log(0.17), logit(0.3)]
    mu = expected_cases(th, 80)
    @test length(mu) == 80 && all(>(0), mu)
    # The reported total is rho N (S(0) - S(80)): the daily differences
    # telescope (80 roundings of terms below POP: 1e-10 relative).
    S80 = let u = (1 - I0, I0)
        for _ in 1:640
            u = rk4_step(v -> sir(v, 0.45, 0.17), u, 1 / 8)
        end
        u[1]
    end
    tot = 0.0
    for m in mu
        tot += m
    end
    @test isapprox(tot, 0.3 * POP * (1 - I0 - S80); rtol = 1e-10)
    # m = 8 steps a day against m = 64: RK4's error scales like (1/m)^4, so
    # the m = 8 error is about 4100 times the m = 64 one. Measured 3.0e-6
    # cases at the largest; bound 1e-4 (cases are counted in units).
    mu64 = expected_cases(th, 80; m = 64)
    @test maximum(abs.(mu .- mu64)) < 1e-4
    # Early growth: with S near 1, I grows like exp((beta - gamma) t), and so
    # do the cases. Over days 2 to 6 the rate is within 3% of beta - gamma
    # = 0.28 (measured 0.277; S has fallen by 0.8% by day 6, which slows
    # the growth by about beta * 0.008 = 0.004).
    r = log(mu[6] / mu[2]) / 4
    @test isapprox(r, 0.28; rtol = 0.03)
    # rho only scales the cases (exactly: the same S path, one more multiply).
    mu2 = expected_cases([log(0.45), log(0.17), logit(0.6)], 80)
    @test all(isapprox.(mu2 ./ mu, 0.6 / 0.3; rtol = 8EPS))
end

@testset "poisson likelihood" begin
    # By hand: mu - y log mu, summed.
    @test isapprox(poisson_nll([3, 0, 5], [2.0, 1.5, 5.0]), 2 - 3log(2) + 1.5 + 5 - 5log(5); rtol = 8EPS)
    # The minimum over a constant mean is at the sample mean.
    y = [4, 7, 2, 9, 3]
    nll(m) = poisson_nll(y, fill(m, 5))
    @test nll(5.0) < nll(4.99) && nll(5.0) < nll(5.01)
    # A non-positive or non-finite mean is impossible: Inf, never NaN.
    isposinf(x) = isinf(x) && x > 0
    @test isposinf(poisson_nll([1, 2], [1.0, 0.0]))
    @test isposinf(poisson_nll([1, 2], [1.0, -2.0]))
    @test isposinf(poisson_nll([1, 2], [NaN, 1.0]))
end

@testset "nelder-mead" begin
    # A quadratic with condition 100: the stopping rule is on f, and near a
    # minimum f - fmin ~ |x - xmin|^2, so x is found to about sqrt(tol) =
    # 1e-5 or better (measured 7e-11 in 93 iterations). Bound 1e-4.
    q(x) = (x[1] - 1)^2 + 100 * (x[2] + 2)^2
    x0 = [0.0, 0.0]
    x, fx, its = nelder_mead(q, x0)
    @test maximum(abs.(x .- [1.0, -2.0])) < 1e-4 && fx < 1e-8 && x0 == [0.0, 0.0]
    @test 0 < its < 2000
    # Rosenbrock from (-1.2, 1), a curved valley: measured to reach (1, 1)
    # within 2e-11 in 140 iterations. Bound 1e-4, as above.
    rb(x) = (1 - x[1])^2 + 100 * (x[2] - x[1]^2)^2
    x, fx = minimize(rb, [-1.2, 1.0])
    @test maximum(abs.(x .- 1)) < 1e-4
    # Iterations are capped.
    x, fx, its = nelder_mead(rb, [-1.2, 1.0]; iters = 7)
    @test its == 7
end

@testset "finite-difference hessian" begin
    # A quadratic's central differences are exact up to rounding: terms of
    # size ~ f / h^2 with f ~ 10 and h = 1e-3 lose about 10 eps / 1e-6 =
    # 2e-9 relative to the entries (measured 1.6e-10). Bound 1e-6.
    A = [4.0 1.0 0.5; 1.0 3.0 -1.0; 0.5 -1.0 2.0]
    q(x) = 0.5 * (x' * A * x) + x[1]
    H = fd_hessian(q, [0.3, -0.2, 1.0])
    @test isapprox(H, A; atol = 1e-6) && isequal(H, permutedims(H))
    # On a non-quadratic the error is h^2 / 12 f'''' (diagonal): for
    # exp(2 x1) at 0 that is 16 * 1e-6 / 12 = 1.3e-6 (measured 1.33e-6);
    # bound 1e-5. The mixed term x1 x2 is exact up to rounding (3e-11).
    H = fd_hessian(x -> exp(2 * x[1]) + x[1] * x[2], [0.0, 0.0])
    @test isapprox(H[1, 1], 4.0; atol = 1e-5) && isapprox(H[1, 2], 1.0; atol = 1e-6)
end

@testset "profile" begin
    # f = (x1 - x2)^2 + 0.1 x2^2: holding x1 = a, the best x2 is a / 1.1,
    # so the profile is 0.1 a^2 / 1.1 exactly. The minimizer finds it to
    # about its stopping tolerance (measured 4e-12); bound 1e-8.
    f(x) = (x[1] - x[2])^2 + 0.1 * x[2]^2
    grid = collect(range(-2, 2; length = 9))
    v = profile(f, [0.0, 0.0], 1, grid)
    @test all(isapprox.(v, 0.1 .* grid .^ 2 ./ 1.1; atol = 1e-8))
    # Along a coordinate f does not depend on, the profile is flat.
    g(x) = (x[2] - 1)^2
    @test all(<(1e-8), profile(g, [0.0, 1.0], 1, grid))
end

@testset "profile interval" begin
    # A parabola 0.5 x^2: the 95% interval is +-sqrt(CHI2_95) = +-1.96.
    # Its signed root |x| / sqrt(2) is linear, so the interpolation is exact
    # up to a few roundings even on a grid 0.5 apart (1e-14). Interpolating
    # the values instead would miss by up to 0.016.
    grid = collect(range(-4, 4; length = 17))
    lo, hi = profile_interval(grid, 0.5 .* grid .^ 2, 0.0)
    @test isapprox(lo, -sqrt(CHI2_95); atol = 1e-14) && isapprox(hi, sqrt(CHI2_95); atol = 1e-14)
    # A shifted minimum: fmin is the profile's own minimum, wherever it is.
    lo, hi = profile_interval(grid, 2.0 .* (grid .- 0.5) .^ 2 .+ 7, 7.0)
    @test isapprox(lo, 0.5 - sqrt(CHI2_95 / 4); atol = 1e-14) && isapprox(hi, 0.5 + sqrt(CHI2_95 / 4); atol = 1e-14)
    # Open sides.
    lo, hi = profile_interval(grid, max.(0.0, grid) .^ 2, 0.0)
    @test isinf(lo) && lo < 0 && isapprox(hi, sqrt(CHI2_95 / 2); atol = 1e-14)
    lo, hi = profile_interval(grid, zeros(17), 0.0)
    @test isinf(lo) && lo < 0 && isinf(hi) && hi > 0
end

end
