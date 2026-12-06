# Visible tests for SindyKit. Every tolerance says where it comes from
# (an error bound, an order, a count of roundings) or is labelled
# "measured". No float `==` (JT006): exact values use isequal/iszero.

using Test
using SindyKit

const EPS = eps(Float64)
const P = (10.0, 28.0, 8 / 3)

@testset "lorenz" begin
    d = lorenz((1.0, 2.0, 3.0), P)
    # sigma (y - x) = 10; x (rho - z) - y = 25 - 2 = 23; x y - beta z = 2 - 8 = -6.
    @test isapprox(d[1], 10.0; rtol = 4EPS) && isapprox(d[2], 23.0; rtol = 4EPS) && isapprox(d[3], -6.0; rtol = 4EPS)
    # The origin is a fixed point for every parameter set.
    @test all(iszero, lorenz((0.0, 0.0, 0.0), (3.0, 5.0, 1.0)))
    # So are (+-sqrt(beta (rho - 1)), same, rho - 1): rounding of terms near
    # 70 (a few eps times 70: 1e-13).
    c = sqrt(P[3] * (P[2] - 1))
    for s in (1, -1)
        @test all(abs.(lorenz((s * c, s * c, P[2] - 1), P)) .< 1e-13)
    end
    @test length(lorenz((1.0, 1.0, 1.0), P)) == 3
end

@testset "rk4_step" begin
    # Linear decay u' = -u from (1, 2, 3), one step h = 0.1: each component
    # times 1 - h + h^2/2 - h^3/6 + h^4/24 (a few roundings: 8 eps).
    f(u) = map(v -> -v, u)
    r = 1 - 0.1 + 0.01 / 2 - 0.001 / 6 + 0.0001 / 24
    s = rk4_step(f, (1.0, 2.0, 3.0), 0.1)
    @test isapprox(s[1], r; rtol = 8EPS) && isapprox(s[2], 2r; rtol = 8EPS) && isapprox(s[3], 3r; rtol = 8EPS)
    # Global order 4 on Lorenz to t = 0.5 (before the trajectory's errors
    # grow chaotically), against 4096 steps. Measured slopes 4.004 and 4.003
    # (64 and 128 steps);
    # the window 3.8 to 4.2 excludes orders 3 and 5.
    function run(nsteps)
        u = (1.0, 1.0, 20.0)
        for _ in 1:nsteps
            u = rk4_step(v -> lorenz(v, P), u, 0.5 / nsteps)
        end
        return u
    end
    ref = run(4096)
    err(k) = (u = run(k); sqrt((u[1] - ref[1])^2 + (u[2] - ref[2])^2 + (u[3] - ref[3])^2))
    for k in (64, 128)
        @test 3.8 < log2(err(k) / err(2k)) < 4.2
    end
    # Works on 2-tuples too.
    @test length(rk4_step(u -> (u[2], -u[1]), (1.0, 0.0), 0.01)) == 2
end

@testset "library" begin
    X = [1.0 2.0 3.0; -1.0 0.5 2.0]
    T = library(X)
    # 1, x, y, z, xx, xy, xz, yy, yz, zz at (1, 2, 3).
    @test size(T) == (2, 10)
    @test isapprox(T[1, :], [1, 1, 2, 3, 1, 2, 3, 4, 6, 9]; rtol = 2EPS)
    @test isapprox(T[2, :], [1, -1, 0.5, 2, 1, -0.5, -2, 0.25, 1, 4]; rtol = 2EPS)
    T3 = library(X; degree = 3)
    @test size(T3) == (2, 20) && isapprox(T3[1, 11:20], [1, 2, 3, 4, 6, 9, 8, 12, 18, 27]; rtol = 4EPS)
    @test size(library(X; degree = 1)) == (2, 4)
    # The names line up with the columns.
    @test term_names(2) == ["1", "x", "y", "z", "x^2", "x y", "x z", "y^2", "y z", "z^2"]
    # The true Lorenz coefficients reproduce the vector field exactly (up to
    # roundings of terms near 1000: 1e-12 absolute).
    Xs = [1.5 -2.0 20.0; -7.0 3.0 30.0; 0.1 0.2 0.3]
    D = predict(library(Xs), true_coefficients(P))
    for i in 1:3
        d = lorenz((Xs[i, 1], Xs[i, 2], Xs[i, 3]), P)
        @test all(abs.(D[i, :] .- collect(d)) .< 1e-12)
    end
end

@testset "central_diff" begin
    # Second order everywhere: exact for quadratics, ends included (a few
    # roundings of values near 100 over dt: 1e-9 absolute at dt = 0.1).
    t = collect(0.0:0.1:2.0)
    X = hcat(t .^ 2, 3 .* t .- 1, 5 .- t .^ 2 ./ 2)
    D = central_diff(X, 0.1)
    @test size(D) == size(X)
    @test all(abs.(D[:, 1] .- 2 .* t) .< 1e-9) && all(abs.(D[:, 2] .- 3) .< 1e-9) && all(abs.(D[:, 3] .+ t) .< 1e-9)
    # On sin the error falls by 4 when dt halves (order 2): measured
    # 3.9996; window 3.6 to 4.4.
    e(dt) = (s = collect(0.0:dt:1.0); maximum(abs.(central_diff(reshape(sin.(s), :, 1), dt)[:, 1] .- cos.(s))))
    @test 3.6 < e(0.02) / e(0.01) < 4.4
end

@testset "sg_diff" begin
    # The slope of a quadratic fit is exact for quadratics (rounding: 1e-10
    # absolute at these sizes), and the result has n - 2w rows.
    t = collect(0.0:0.05:3.0)
    X = hcat(t .^ 2, 4 .- 2 .* t, t .^ 2 .- t)
    for w in (1, 3, 6)
        D = sg_diff(X, 0.05; w)
        @test size(D) == (length(t) - 2w, 3)
        tt = t[w+1:end-w]
        @test all(abs.(D[:, 1] .- 2 .* tt) .< 1e-10) && all(abs.(D[:, 2] .+ 2) .< 1e-10)
        @test all(abs.(D[:, 3] .- (2 .* tt .- 1)) .< 1e-10)
    end
    # w = 1 is the central difference.
    Y = reshape(sin.(t), :, 1)
    @test isapprox(sg_diff(Y, 0.05; w = 1)[:, 1], central_diff(Y, 0.05)[2:end-1, 1]; rtol = 1e-13)
    # The impulse response is the stencil itself: a single 1 at sample m
    # gives (m - i) / (dt sum k^2) at every sample i within w of it, and 0
    # elsewhere. Its weights' squares sum to 1 / sum k^2 (110 for w = 5),
    # so white noise in the derivative has 1/110 of the variance it has
    # under sg_diff with w = 1 (1/2): the w^(3/2) smoothing.
    w, m = 5, 20
    Z = zeros(41, 1)
    Z[m] = 1.0
    D = sg_diff(Z, 0.5; w)
    for r in axes(D, 1)
        i = r + w
        want = abs(m - i) <= w ? (m - i) / (0.5 * 110) : 0.0
        @test isapprox(D[r, 1], want; atol = 4EPS)
    end
end

@testset "qr_lstsq" begin
    # An exactly consistent system: the solution to rounding (condition about
    # 30, so 1e-12).
    A = [1.0 2.0; 3.0 -1.0; 0.5 4.0; -2.0 1.0]
    x = [0.7, -1.3]
    b = A * x
    @test all(abs.(qr_lstsq(A, b) .- x) .< 1e-12)
    # An inconsistent one: the residual is orthogonal to the columns (the
    # normal equations hold) to rounding.
    b2 = [1.0, 2.0, 3.0, 4.0]
    xs = qr_lstsq(A, b2)
    r = b2 .- A * xs
    @test all(abs.(A' * r) .< 1e-12)
    # Square: the solution of the linear system.
    @test all(abs.(qr_lstsq([2.0 1.0; 1.0 3.0], [3.0, 5.0]) .- [0.8, 1.4]) .< 1e-14)
    # Inputs untouched; wide or dependent systems refused.
    A0 = copy(A)
    qr_lstsq(A, b)
    @test isequal(A, A0)
    @test_throws ArgumentError qr_lstsq(A', [1.0, 2.0])
    @test_throws ArgumentError qr_lstsq([1.0 2.0; 2.0 4.0; 3.0 6.0], [1.0, 2.0, 3.0])
end

@testset "stlsq" begin
    # Exact derivatives of Lorenz samples: the true 7 terms, the rest zero.
    # The coefficients to the least-squares rounding (measured 6e-14;
    # bound 1e-9).
    X = trajectory(u -> lorenz(u, P), (-8.0, 8.0, 27.0), 0.01, 300, 1)
    D = similar(X)
    for i in axes(X, 1)
        D[i, :] .= lorenz((X[i, 1], X[i, 2], X[i, 3]), P)
    end
    Xi = stlsq(library(X), D, 0.5)
    T = true_coefficients(P)
    @test all(iszero(Xi[i]) == iszero(T[i]) for i in eachindex(T))
    @test maximum(abs.(Xi .- T)) < 1e-9
    # By hand: b = 2 a1 + 0.3 a2 exactly; lambda 1 drops a2 and refits on a1
    # alone, which then cannot reproduce b exactly.
    A = [1.0 0.0; 0.0 1.0; 1.0 1.0]
    b = 2 .* A[:, 1] .+ 0.3 .* A[:, 2]
    Xi2 = stlsq(A, reshape(b, :, 1), 1.0)
    @test iszero(Xi2[2, 1]) && isapprox(Xi2[1, 1], (2 + 2.3) / 2; rtol = 4EPS)
    # A threshold above everything leaves all zeros.
    @test all(iszero, stlsq(A, reshape(b, :, 1), 10.0))
end

@testset "support_metrics" begin
    T = [1.0 0.0; 0.0 2.0; 0.0 0.0]
    @test support_metrics(T, T) == (tp = 2, fp = 0, fn = 0)
    @test support_metrics([1.0 0.5; 0.0 0.0; 0.0 0.0], T) == (tp = 1, fp = 1, fn = 1)
    # Values do not matter, only which entries are zero.
    @test support_metrics([-3.0 0.0; 0.0 1e-12; 7.0 0.0], T) == (tp = 2, fp = 1, fn = 0)
    @test_throws DimensionMismatch support_metrics(zeros(2, 2), T)
end
