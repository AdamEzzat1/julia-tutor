# Hidden acceptance tests, milestone 1: the four stage-1 holes, on states,
# parameters, sizes and functions the visible tests do not use. Every
# tolerance is derived in a comment or labelled "measured".

using Test
using Random
using SindyKit

const EPS = eps(Float64)

# A callable struct, for rk4_step on something that is not a function.
struct Rotation
    w::Float64
end
(r::Rotation)(u) = (-r.w * u[2], r.w * u[1], 0.0)

@testset "lorenz-other-states" begin
    rng = Xoshiro(46)
    for _ in 1:6
        x, y, z = 40 .* rand(rng, 3) .- 20
        s, r, b = 20 * rand(rng), 50 * rand(rng), 5 * rand(rng)
        d = lorenz((x, y, z), (s, r, b))
        # One to three roundings of terms below 2500 in size (8 eps relative,
        # with an absolute floor for differences of nearly equal terms).
        @test isapprox(d[1], s * (y - x); rtol = 8EPS, atol = 8EPS * s * (abs(x) + abs(y)))
        @test isapprox(d[2], x * (r - z) - y; rtol = 8EPS, atol = 8EPS * (abs(x) * (r + abs(z)) + abs(y)))
        @test isapprox(d[3], x * y - b * z; rtol = 8EPS, atol = 8EPS * (abs(x * y) + b * abs(z)))
    end
    # The divergence of the field is -(sigma + 1 + beta) everywhere: a
    # central difference of a field linear-or-quadratic in each variable is
    # exact up to rounding of values near 100 over 2e-3 (1e-10).
    p = (7.0, 15.0, 2.0)
    u = (1.5, -3.0, 12.0)
    e = 1e-3
    dv = 0.0
    for k in 1:3
        up = ntuple(i -> i == k ? u[i] + e : u[i], 3)
        um = ntuple(i -> i == k ? u[i] - e : u[i], 3)
        dv += (lorenz(up, p)[k] - lorenz(um, p)[k]) / (2e)
    end
    @test isapprox(dv, -(7.0 + 1 + 2.0); atol = 1e-9)
end

@testset "rk4-other-problems" begin
    # A rotation by angle w h per step: RK4's amplification on the
    # imaginary axis is 1 - (wh)^2/2 + (wh)^4/24 in the real part and
    # wh - (wh)^3/6 in the imaginary part, exactly (a few roundings: 8 eps).
    w, h = 2.0, 0.1
    s = rk4_step(Rotation(w), (1.0, 0.0, 5.0), h)
    z = w * h
    @test isapprox(s[1], 1 - z^2 / 2 + z^4 / 24; rtol = 8EPS)
    @test isapprox(s[2], z - z^3 / 6; rtol = 8EPS)
    @test isapprox(s[3], 5.0; rtol = 8EPS)
    # Order 4 on the Lorenz system from another state with other parameters,
    # to t = 0.3, against 16384 steps. Coarser runs are not yet asymptotic
    # here (measured 4.52 and 4.31 at 32 and 64 steps); measured 4.087 and
    # 4.049 at 256 and 512. The window 3.8 to 4.2 excludes orders 3 and 5.
    p = (16.0, 45.0, 4.0)
    function run(n)
        u = (5.0, -5.0, 30.0)
        for _ in 1:n
            u = rk4_step(v -> lorenz(v, p), u, 0.3 / n)
        end
        return u
    end
    ref = run(16384)
    err(n) = (u = run(n); sqrt((u[1] - ref[1])^2 + (u[2] - ref[2])^2 + (u[3] - ref[3])^2))
    for n in (256, 512)
        @test 3.8 < log2(err(n) / err(2n)) < 4.2
    end
    # Four-tuples work too: RK4 is generic in the length.
    @test length(rk4_step(u -> map(v -> -v, u), (1.0, 2.0, 3.0, 4.0), 0.1)) == 4
end

@testset "library-other-data" begin
    rng = Xoshiro(3)
    X = 4 .* rand(rng, 17, 3) .- 2
    for degree in 1:3
        T = library(X; degree)
        terms = monomials(degree)
        @test size(T) == (17, length(terms))
        # Each column by definition: the product of its factors (at most
        # three roundings: 4 eps relative).
        for (j, m) in enumerate(terms), i in 1:17
            v = 1.0
            for k in m
                v *= X[i, k]
            end
            @test isapprox(T[i, j], v; rtol = 4EPS)
        end
    end
    # An integer matrix is accepted; a one-row matrix gives one row.
    @test library([1 2 3]) isa Matrix{Float64} && size(library([1 2 3])) == (1, 10)
    # The input is not modified.
    X0 = copy(X)
    library(X; degree = 3)
    @test isequal(X, X0)
end

@testset "central-diff-other-functions" begin
    # On a cubic the interior error is exactly dt^2 / 6 times the third
    # derivative (6 for t^3): dt^2. The one-sided end formulas' error is
    # -dt^2 / 3 times the third derivative, -2 dt^2, at both ends (worked
    # out on t^3 about the end point: (4 dt^3 - 8 dt^3) / (2 dt)).
    # Rounding: values near 30 over 2 dt, 1e-11 absolute at dt = 0.05.
    dt = 0.05
    t = collect(0.0:dt:3.0)
    D = central_diff(reshape(t .^ 3, :, 1), dt)
    @test all(abs.(D[2:end-1, 1] .- (3 .* t[2:end-1] .^ 2 .+ dt^2)) .< 1e-11)
    @test abs(D[1, 1] - (3 * t[1]^2 - 2dt^2)) < 1e-11
    @test abs(D[end, 1] - (3 * t[end]^2 - 2dt^2)) < 1e-11
    # Columns are independent, and three samples are enough.
    X = hcat(t .^ 2, -t, fill(4.0, length(t)))
    D2 = central_diff(X, dt)
    @test size(D2) == size(X) && all(abs.(D2[:, 2] .+ 1) .< 1e-12) && all(abs.(D2[:, 3]) .< 1e-12)
    @test size(central_diff([0.0 1.0; 1.0 2.0; 4.0 3.0], 1.0)) == (3, 2)
end
