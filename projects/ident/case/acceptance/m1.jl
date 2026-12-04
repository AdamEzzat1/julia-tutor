# Hidden acceptance tests, milestone 1: the model's four stage-1 holes, on
# states, rates, days and counts the visible tests do not use. Every
# tolerance is derived in a comment or labelled "measured".

using Test
using Random
using IdentKit

const EPS = eps(Float64)

# A callable struct, for rk4_step on something that is not a function.
struct Decay
    k::Float64
end
(d::Decay)(u) = (-d.k * u[1], -d.k * u[2])

@testset "sir-other-states" begin
    rng = Xoshiro(41)
    for _ in 1:6
        S, I = rand(rng), rand(rng)
        b, g = 2 * rand(rng), rand(rng)
        d = sir((S, I), b, g)
        # Two or three roundings of terms below 2 (8 eps relative, with an
        # absolute floor for a difference of nearly equal terms).
        @test isapprox(d[1], -b * S * I; rtol = 8EPS)
        @test isapprox(d[2], b * S * I - g * I; rtol = 8EPS, atol = 8EPS * (b * S * I + g * I))
        @test isapprox(d[1] + d[2], -g * I; atol = 8EPS * (b * S * I + g * I))
    end
    # Everyone susceptible but nobody infectious: nothing happens.
    @test all(iszero, sir((1.0, 0.0), 0.9, 0.3))
end

@testset "rk4-nonlinear-order" begin
    # The SIR system itself from (0.9, 0.1), to t = 2, against 2048 steps
    # (whose own error is 2048^-4 / 32^-4 = 6e-8 of the coarsest run's,
    # negligible). Global error of an order-4 method: slope 4. Measured
    # 3.992 to 4.000 for 32 .. 256 steps; the window 4 +- 0.2 excludes 3 and 5.
    f(u) = sir(u, 1.7, 0.6)
    function run(n)
        u = (0.9, 0.1)
        for _ in 1:n
            u = rk4_step(f, u, 2 / n)
        end
        return u
    end
    ref = run(2048)
    err(n) = (u = run(n); hypot(u[1] - ref[1], u[2] - ref[2]))
    for n in (32, 64)
        @test 3.8 < log2(err(n) / err(2n)) < 4.2
    end
    # Any callable works; on linear decay one step is the RK4 factor
    # 1 - z + z^2/2 - z^3/6 + z^4/24 at z = 0.2 (a few roundings: 8 eps).
    s = rk4_step(Decay(2.0), (1.0, 3.0), 0.1)
    r = 1 - 0.2 + 0.04 / 2 - 0.008 / 6 + 0.0016 / 24
    @test isapprox(s[1], r; rtol = 8EPS) && isapprox(s[2], 3r; rtol = 8EPS)
end

@testset "expected-cases-other-parameters" begin
    # The daily drop in S, written out independently.
    function by_definition(b, g, rho, ndays, m)
        u = (1 - I0, I0)
        out = Float64[]
        for _ in 1:ndays
            s0 = u[1]
            for _ in 1:m
                u = rk4_step(v -> sir(v, b, g), u, 1 / m)
            end
            push!(out, rho * POP * (s0 - u[1]))
        end
        return out
    end
    for (b, g, rho, ndays, m) in ((0.6, 0.25, 0.5, 30, 4), (0.3, 0.1, 0.05, 50, 8), (1.1, 0.9, 0.9, 10, 16))
        mu = expected_cases([log(b), log(g), logit(rho)], ndays; m)
        # The same operations; the rates go through exp(log(.)) and rho
        # through logistic(logit(.)), each a rounding or two of the input
        # (4 eps relative), which moves S by a few eps per step: the
        # largest relative difference measured is 4e-15; bound 1e-11.
        @test length(mu) == ndays
        @test all(isapprox.(mu, by_definition(b, g, rho, ndays, m); rtol = 1e-11))
    end
    # A dying epidemic (beta < gamma): cases fall from day 1.
    mu = expected_cases([log(0.1), log(0.4), logit(0.5)], 20)
    @test all(mu[k+1] < mu[k] for k in 1:19)
    # The default is 8 steps a day.
    th = [log(0.5), log(0.2), logit(0.4)]
    @test isequal(expected_cases(th, 15), expected_cases(th, 15; m = 8))
end

@testset "poisson-nll-other-counts" begin
    rng = Xoshiro(7)
    y = rand(rng, 0:40, 25)
    mu = 1 .+ 30 .* rand(rng, 25)
    s = 0.0
    for k in 1:25
        s += mu[k] - y[k] * log(mu[k])
    end
    # Same terms, same order: a few roundings (1e-14 relative of the
    # largest partial sum).
    @test isapprox(poisson_nll(y, mu), s; rtol = 1e-13)
    # For fixed counts the minimum over each mean is at the count itself
    # (d/dmu (mu - y log mu) = 1 - y / mu): moving any mean away raises it.
    yy = [3, 8, 1]
    base = poisson_nll(yy, Float64.(yy))
    for k in 1:3, dm in (-0.1, 0.1)
        m = Float64.(yy)
        m[k] += dm
        @test poisson_nll(yy, m) > base
    end
    # A zero count with a positive mean is fine; impossible means are Inf.
    @test isapprox(poisson_nll([0, 0], [2.0, 3.0]), 5.0; rtol = 4EPS)
    for bad in ([1.0, 0.0], [1.0, -1e-300], [Inf, 1.0], [1.0, NaN])
        v = poisson_nll([1, 1], bad)
        @test isinf(v) && v > 0
    end
end
