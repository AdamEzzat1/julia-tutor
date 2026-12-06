# Hidden acceptance tests, milestone 2: the Savitzky-Golay derivative,
# Householder least squares, STLSQ and the support counts, on data, sizes
# and problems the visible tests do not use. Every tolerance is derived in
# a comment or labelled "measured".

using Test
using Random
using SindyKit

const EPS = eps(Float64)

@testset "sg-diff-bias-and-definition" begin
    # On a cubic the window's slope is biased by exactly
    # dt^2 sum(k^4) / sum(k^2) (the k^3 term of (t + k dt)^3, weighted by k):
    # for w = 4, sum k^4 = 708 and sum k^2 = 60. Rounding: values near 30,
    # sums of 9 terms over dt * 60: 1e-10 absolute.
    dt, w = 0.05, 4
    t = collect(0.0:dt:3.0)
    D = sg_diff(reshape(t .^ 3, :, 1), dt; w)
    tt = t[w+1:end-w]
    @test all(abs.(D[:, 1] .- (3 .* tt .^ 2 .+ dt^2 * 708 / 60)) .< 1e-10)
    # On random data, the formula itself (the same sums: 1e-12 relative of
    # the window's absolute sum).
    rng = Xoshiro(9)
    X = randn(rng, 40, 2)
    for w in (2, 7)
        Dr = sg_diff(X, 0.3; w)
        den = 0.0
        for k in -w:w
            den += k^2
        end
        for j in 1:2, r in axes(Dr, 1)
            s, a = 0.0, 0.0
            for k in -w:w
                s += k * X[r+w+k, j]
                a += abs(k * X[r+w+k, j])
            end
            @test abs(Dr[r, j] - s / (0.3 * den)) <= 1e-12 * a / (0.3 * den)
        end
    end
    # Exactly 2w + 1 samples give one row; the input is not modified.
    X0 = copy(X)
    @test size(sg_diff(X[1:15, :], 1.0; w = 7)) == (1, 2) && isequal(X, X0)
end

@testset "qr-lstsq-other-problems" begin
    # A random tall system with a known exact solution: condition about 10,
    # so 1e-13 relative.
    rng = Xoshiro(12)
    A = randn(rng, 30, 6)
    x = randn(rng, 6)
    @test maximum(abs.(qr_lstsq(A, A * x) .- x)) < 1e-12 * maximum(abs.(x))
    # The normal equations of an inconsistent system hold: A'(b - A x) = 0
    # to rounding of terms of size |A| |b| (1e-12 relative).
    b = randn(rng, 30)
    xs = qr_lstsq(A, b)
    r = b .- A * xs
    @test maximum(abs.(A' * r)) < 1e-12 * 30 * maximum(abs.(A)) * maximum(abs.(b))
    # An ill-conditioned polynomial fit (monomials 1 .. t^7 on [0, 1],
    # condition 1.1e5, measured): backward-stable QR keeps the error near
    # cond * eps = 2.5e-11 (measured 1.5e-11). The normal equations square
    # the condition and measured 1.1e-8 here. Bound 1e-9: 40 times QR's
    # scale, and a tenth of the normal equations' error, so this test is
    # what tells them apart.
    t = collect(range(0, 1; length = 50))
    V = [ti^k for ti in t, k in 0:7]
    c = collect(1.0:8.0)
    @test maximum(abs.(qr_lstsq(V, V * c) .- c)) < 1e-9
    # Integer input; the inputs untouched; a square system solved.
    @test isapprox(qr_lstsq([1 1; 1 -1; 2 0], [2, 0, 2]), [1.0, 1.0]; atol = 1e-14)
    B, bb = copy(A), copy(b)
    qr_lstsq(A, b)
    @test isequal(A, B) && isequal(b, bb)
end

@testset "stlsq-other-problems" begin
    # A sparse random problem with a little noise: 5 of 15 columns, all
    # coefficients at least 1 in size, noise 1e-3 over 200 rows: least
    # squares moves each coefficient by about 1e-3 / sqrt(200), far below a
    # threshold of 0.3. The support is exact and the values within 1e-3.
    rng = Xoshiro(21)
    T = randn(rng, 200, 15)
    xi = zeros(15, 2)
    xi[[2, 5, 9], 1] .= [1.5, -2.0, 1.0]
    xi[[1, 13], 2] .= [-1.0, 3.0]
    dX = T * xi .+ 1e-3 .* randn(rng, 200, 2)
    Xi = stlsq(T, dX, 0.3)
    @test all(iszero(Xi[i]) == iszero(xi[i]) for i in eachindex(xi))
    @test maximum(abs.(Xi .- xi)) < 1e-3
    # Columns are fitted independently: one column's answer does not depend
    # on the other.
    @test isequal(stlsq(T, dX[:, 2:2], 0.3)[:, 1], Xi[:, 2])
    # iters = 0: the first least-squares fit, unthresholded.
    X0 = stlsq(T, dX, 0.3; iters = 0)
    @test count(!iszero, X0) == 30
    # A negative coefficient survives by its size.
    A = [1.0 0.0; 0.0 1.0; 1.0 1.0; 2.0 -1.0]
    b = A * [-0.9, 0.05]
    @test iszero(stlsq(A, reshape(b, :, 1), 0.5)[2, 1]) && !iszero(stlsq(A, reshape(b, :, 1), 0.5)[1, 1])
end

@testset "support-metrics-other-matrices" begin
    rng = Xoshiro(5)
    for _ in 1:5
        Xi = [rand(rng) < 0.4 ? randn(rng) : 0.0 for _ in 1:12, _ in 1:4]
        Xt = [rand(rng) < 0.4 ? randn(rng) : 0.0 for _ in 1:12, _ in 1:4]
        tp = count(i -> !iszero(Xi[i]) && !iszero(Xt[i]), eachindex(Xi))
        fp = count(i -> !iszero(Xi[i]) && iszero(Xt[i]), eachindex(Xi))
        fn = count(i -> iszero(Xi[i]) && !iszero(Xt[i]), eachindex(Xi))
        @test support_metrics(Xi, Xt) == (tp = tp, fp = fp, fn = fn)
    end
    # Negative zero is zero.
    @test support_metrics([-0.0 1.0], [0.0 1.0]) == (tp = 1, fp = 0, fn = 0)
end
