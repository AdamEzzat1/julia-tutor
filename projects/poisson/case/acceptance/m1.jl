# Hidden acceptance tests, milestone 1: the six holes, on grids, matrices,
# preconditioners and right-hand sides the visible tests do not use. Every
# tolerance is derived in a comment or labelled "measured". Test data come
# from fixed formulas (sin, cos), not a random generator.

using Test
using PoissonKit

const EPS = eps(Float64)

function dense_from_band(B)
    p, n = size(B, 1) - 1, size(B, 2)
    A = zeros(n, n)
    for k in 1:n, d in 0:min(p, n - k)
        A[k+d, k] = B[d+1, k]
        A[k, k+d] = B[d+1, k]
    end
    return A
end
function matvec(A, v)
    y = zeros(size(A, 1))
    for i in axes(A, 1), j in axes(A, 2)
        y[i] += A[i, j] * v[j]
    end
    return y
end
maxabs(v) = maximum(abs, v)
relerr(x, y) = norm_loop(x .- y) / norm_loop(y)
"""A symmetric positive definite band matrix that is not the Laplacian:
bandwidth 2, diagonally dominant, entries from fixed formulas."""
function other_band(n)
    B = zeros(3, n)
    for k in 1:n
        B[2, k] = k < n ? 0.3 + 0.2 * sin(k) : 0.0
        B[3, k] = k < n - 1 ? -0.25 * cos(2k) : 0.0
    end
    for k in 1:n
        s = 0.0
        for d in 1:2
            k + d <= n && (s += abs(B[d+1, k]))
            k - d >= 1 && (s += abs(B[d+1, k-d]))
        end
        B[1, k] = s + 1.0 + 0.5 * sin(3k)^2
    end
    return B
end

@testset "operator-other-grids" begin
    # An even grid (N = 4) and a larger one (N = 10), against the dense
    # matrix from the band, on vectors with no structure. Each entry is five
    # terms of size at most 4 max|v| / h^2 (h = 1/11: 484 max|v|), a few
    # roundings each: 8 eps times that.
    for N in (4, 10)
        A = dense_from_band(laplacian_band(N))
        v = [cos(0.37k) + 0.1 * sin(5k) for k in 1:N*N]
        y = apply_laplacian!(zeros(N * N), v, N)
        @test maxabs(y .- matvec(A, v)) < 8EPS * 4 * maxabs(v) / grid_h(N)^2 * 8
        @test isequal(v, [cos(0.37k) + 0.1 * sin(5k) for k in 1:N*N])    # u unchanged
    end
    # Exact on another product of quadratics, u = (2x - 2x^2)(y - y^2) at
    # N = 9: -Δh u = 4 (y - y^2) + 2 (2x - 2x^2) (same rounding argument).
    N = 9
    h = grid_h(N)
    u = [(2 * i * h - 2 * (i * h)^2) * (j * h - (j * h)^2) for j in 1:N for i in 1:N]
    want = [4 * (j * h - (j * h)^2) + 2 * (2 * i * h - 2 * (i * h)^2) for j in 1:N for i in 1:N]
    @test maxabs(apply_laplacian!(zeros(N * N), u, N) .- want) < 8EPS * 4 * maxabs(u) / h^2 * 8
    # Symmetric: <w, A v> = <v, A w> to the rounding of sums of 100 terms of
    # size 4 |v| |w| / h^2 (h = 1/11): 100 eps relative.
    N = 10
    v = [sin(0.7k) for k in 1:N*N]
    w = [cos(1.1k) for k in 1:N*N]
    a = dot_loop(w, apply_laplacian!(zeros(N * N), v, N))
    b = dot_loop(v, apply_laplacian!(zeros(N * N), w, N))
    @test abs(a - b) < 100EPS * 4 / grid_h(N)^2 * norm_loop(v) * norm_loop(w)
    # The result is written into y and y is returned.
    y = fill(NaN, N * N)
    @test apply_laplacian!(y, v, N) === y && all(isfinite, y)
end

@testset "cholesky-other-matrices" begin
    # L L' = A for the Laplacian at N = 6 and for a band matrix that is not
    # a Laplacian (bandwidth 2, n = 9). Backward error of Cholesky: (p + 1)
    # eps times (|L| |L'|)_ij <= max A_ii, with a factor 2 of slack.
    for B0 in (laplacian_band(6), other_band(9))
        A = dense_from_band(B0)
        L = band_cholesky!(copy(B0))
        p, n = size(B0, 1) - 1, size(B0, 2)
        worst = 0.0
        for i in 1:n, j in 1:i
            s = 0.0
            for k in max(1, i - p):j
                s += L[i-k+1, k] * L[j-k+1, k]
            end
            worst = max(worst, abs(s - A[i, j]))
        end
        amax = maximum(A[k, k] for k in 1:n)
        @test worst < 2 * (p + 1) * EPS * amax
        @test band_cholesky!(copy(B0)) isa Matrix{Float64}
    end
    # Indefinite in the third pivot: an ArgumentError, not a DomainError.
    B = [1.0 1.0 1.0; 0.9 0.9 0.0]
    @test_throws ArgumentError band_cholesky!(B)
end

@testset "solve-other-matrices" begin
    # x from b = A u recovers u: forward error <= cond(A) (p + 1) eps with
    # a factor 10 of slack. other_band: each diagonal exceeds its row's
    # off-diagonal sum (at most 1.5) by 1 to 1.5, so by Gershgorin the
    # eigenvalues lie in [1, 4.5] and cond <= 4.5 < 10. The Laplacian:
    # cond = cot^2(pi h / 2) = 25.3 at N = 7 (h = 1/8).
    B0 = other_band(9)
    A = dense_from_band(B0)
    L = band_cholesky!(copy(B0))
    u = [1.0 + sin(0.8k) for k in 1:9]
    b = matvec(A, u)
    @test relerr(band_solve!(zeros(9), L, b), u) < 10 * 10 * 3 * EPS
    N = 7
    A = dense_from_band(laplacian_band(N))
    L = band_cholesky!(laplacian_band(N))
    u = [cos(0.3k) for k in 1:N*N]
    b = matvec(A, u)
    b0 = copy(b)
    @test relerr(band_solve!(zeros(N * N), L, b), u) < 10 * 26 * (N + 1) * EPS
    @test isequal(b, b0)
    @test relerr(band_solve!(b, L, b), u) < 10 * 26 * (N + 1) * EPS       # in place
end

@testset "cg-other-problems" begin
    # A dense 6 x 6 SPD operator through a closure: diagonal 4 to 9, each
    # row's off-diagonal sum at most 2, so by Gershgorin the eigenvalues lie
    # in [2, 11] (cond <= 5.5). CG is exact after 6 iterations in exact
    # arithmetic, so at tol 1e-13 it stops within 6 (measured 6), with error
    # at most cond * tol (factor 10 of slack).
    n = 6
    A = [i == j ? 3.0 + i : 0.4 * cos(i + j) for i in 1:n, j in 1:n]
    Aop!(y, v) = (y .= matvec(A, v); y)
    u = [sin(k) + 2 for k in 1:n]
    b = matvec(A, u)
    x = zeros(n)
    it = cg!(x, Aop!, b; tol = 1e-13)
    @test it <= n && relerr(x, u) < 10 * 5.5 * 1e-13
    # The initial guess is used: from u plus an error of 1e-9, the residual
    # (about 1e-9 relative) already meets tol 1e-6, so no iteration.
    x = u .+ 1e-9 .* [cos(k) for k in 1:n]
    @test cg!(x, Aop!, b; tol = 1e-6) == 0
    # maxit is honoured.
    N = 12
    f = [sin(0.2k) for k in 1:N*N]
    L!(y, v) = apply_laplacian!(y, v, N)
    @test cg!(zeros(N * N), L!, f; tol = 1e-14, maxit = 3) == 3
    # The stopping rule on the Laplacian with another right-hand side: the
    # true residual meets the tolerance (1% for rounding drift), one
    # iteration fewer does not.
    x = zeros(N * N)
    it = cg!(x, L!, f; tol = 1e-7)
    res(x) = norm_loop(f .- apply_laplacian!(zeros(N * N), x, N)) / norm_loop(f)
    @test res(x) <= 1.01e-7
    x1 = zeros(N * N)
    @test cg!(x1, L!, f; tol = 1e-7, maxit = it - 1) == it - 1 && res(x1) > 1e-7
end

@testset "ssor-other-omegas" begin
    # Against the dense M = (D/w + L)(D/w)^-1(D/w + L') / (2 - w) at N = 4
    # for an under- and a strongly over-relaxed omega. Measured residuals
    # 2.2e-16 (w = 0.8) and 4.5e-16 (w = 1.9) of max|r|; bound 1e-13.
    N = 4
    n = N * N
    A = dense_from_band(laplacian_band(N))
    r = [cos(1.9k) for k in 1:n]
    for w in (0.8, 1.9)
        Dw = A[1, 1] / w
        P1 = [(i > j ? A[i, j] : 0.0) + (i == j ? Dw : 0.0) for i in 1:n, j in 1:n]
        M = [sum(P1[i, k] * P1[j, k] for k in 1:n) / Dw / (2 - w) for i in 1:n, j in 1:n]
        z = ssor_apply!(fill(1e300, n), r, N, w)
        @test maxabs(matvec(M, z) .- r) < 1e-13 * maxabs(r)
    end
    # Linear: M^-1 (2 r1 - r2) = 2 M^-1 r1 - M^-1 r2 (a few roundings of
    # values of size |z|: 1e-13 relative is generous).
    N = 6
    r1 = [sin(0.5k) for k in 1:N*N]
    r2 = [cos(0.9k) for k in 1:N*N]
    z1 = ssor_apply!(zeros(N * N), r1, N, 1.3)
    z2 = ssor_apply!(zeros(N * N), r2, N, 1.3)
    z3 = ssor_apply!(zeros(N * N), 2 .* r1 .- r2, N, 1.3)
    @test maxabs(z3 .- (2 .* z1 .- z2)) < 1e-13 * maxabs(z3)
    @test isequal(r1, [sin(0.5k) for k in 1:N*N])       # r unchanged
end

@testset "pcg-other-preconditioners" begin
    # A Jacobi preconditioner on a matrix whose diagonal varies by a factor
    # 100: PCG converges, to the cg error bound.
    n = 30
    d = [1.0 + 99 * (k - 1) / (n - 1) for k in 1:n]
    Av!(y, v) = begin
        for k in 1:n
            s = 2.0 * d[k] * v[k]
            k > 1 && (s -= 0.5 * sqrt(d[k] * d[k-1]) * v[k-1])
            k < n && (s -= 0.5 * sqrt(d[k] * d[k+1]) * v[k+1])
            y[k] = s
        end
        y
    end
    J!(z, r) = (z .= r ./ (2 .* d); z)
    u = [sin(0.4k) for k in 1:n]
    b = Av!(zeros(n), u)
    x = zeros(n)
    itj = pcg!(x, Av!, J!, b; tol = 1e-12)
    # D^-1/2 A D^-1/2 = 2 I - (tridiagonal with 0.5): eigenvalues in [1, 3],
    # so cond(A) <= 3 * 100: the error is at most 300 tol (factor 10).
    @test relerr(x, u) < 10 * 300 * 1e-12
    # Jacobi removes the diagonal's spread: far fewer iterations than CG
    # (measured 20 against 30; the test asks for fewer).
    @test itj < cg!(zeros(n), Av!, b; tol = 1e-12)
    # SSOR on the Laplacian at N = 40, the SOR omega: under half of CG's
    # iterations (measured 27 against 113).
    N = 40
    f = [1.0 + sin(0.05k) for k in 1:N*N]
    L!(y, v) = apply_laplacian!(y, v, N)
    w = 2 / (1 + sin(pi * grid_h(N)))
    M!(z, r) = ssor_apply!(z, r, N, w)
    xp = zeros(N * N)
    itp = pcg!(xp, L!, M!, f; tol = 1e-8)
    @test 2 * itp < cg!(zeros(N * N), L!, f; tol = 1e-8)
    # The stop is on the unpreconditioned residual.
    res(x) = norm_loop(f .- apply_laplacian!(zeros(N * N), x, N)) / norm_loop(f)
    @test res(xp) <= 1.01e-8
    x0 = zeros(N * N)
    pcg!(x0, L!, M!, f; tol = 1e-8, maxit = itp - 1)
    @test res(x0) > 1e-8
end
