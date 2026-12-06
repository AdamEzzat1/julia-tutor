# Visible tests for PoissonKit. Every tolerance says where it comes from
# (an error bound, a condition number, a count of roundings) or is
# labelled "measured". No float `==` (JT006): exact values use isequal.

using Test
using PoissonKit

const EPS = eps(Float64)

# Helpers built only from non-hole code: the dense matrix from the band,
# and plain-loop products.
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
cholesky_solution(N, f) = (B = band_cholesky!(laplacian_band(N)); band_solve!(zeros(N * N), B, f))

@testset "apply_laplacian" begin
    # N = 3, h = 1/4, 1/h^2 = 16: every value below is an exact float.
    N = 3
    e(k) = (u = zeros(9); u[k] = 1.0; u)
    y = apply_laplacian!(zeros(9), e(5), N)        # the centre point
    @test isequal(y, [0.0, -16, 0, -16, 64, -16, 0, -16, 0])
    y = apply_laplacian!(zeros(9), e(1), N)        # a corner: two neighbours
    @test isequal(y, [64.0, -16, 0, -16, 0, 0, 0, 0, 0])
    # The end of a grid row (i = 3, j = 1, k = 3) is not next to the start
    # of the next row (k = 4): no wrap-around.
    y = apply_laplacian!(zeros(9), e(3), N)
    @test isequal(y, [0.0, -16, 64, 0, 0, -16, 0, 0, 0])
    # Exact on u = (x - x^2)(y - y^2), quadratic in each direction:
    # -Δh u = 2 (y - y^2) + 2 (x - x^2) at every point. Each entry is five
    # terms of size at most 4 max|u| / h^2 (= 16 at N = 7), a few roundings
    # each: 16 * 8 eps.
    N = 7
    h = grid_h(N)
    u = [(i * h - (i * h)^2) * (j * h - (j * h)^2) for j in 1:N for i in 1:N]   # row by row: i fastest
    want = [2 * (j * h - (j * h)^2) + 2 * (i * h - (i * h)^2) for j in 1:N for i in 1:N]
    y = apply_laplacian!(zeros(N * N), u, N)
    @test maxabs(y .- want) < 16 * 8EPS
    # The same as the matrix whose band laplacian_band gives (independent
    # construction), on a vector with no structure; same rounding scale.
    v = [sin(1.3k) for k in 1:N*N]
    A = dense_from_band(laplacian_band(N))
    @test maxabs(apply_laplacian!(zeros(N * N), v, N) .- matvec(A, v)) < 8 * 64 * 8EPS
    @test apply_laplacian!(zeros(N * N), v, N) isa Vector{Float64}
end

@testset "band_cholesky" begin
    # A 1 x 2 band (bandwidth 0): a diagonal matrix, factor = square roots.
    @test isequal(band_cholesky!([4.0 9.0]), [2.0 3.0])
    # The five-point matrix at N = 4 (n = 16, p = 4): L L' = A. Backward
    # error of Cholesky: each entry of L L' - A is at most (p + 1) eps times
    # (|L| |L'|)_ij <= A_ii = 4 / h^2 = 100 (Higham, Thm 10.3; a factor 2
    # of slack): 2 * 5 * 100 eps.
    N = 4
    A = dense_from_band(laplacian_band(N))
    L = band_cholesky!(laplacian_band(N))
    p, n = N, N * N
    worst = 0.0
    for i in 1:n, j in 1:i
        s = 0.0
        for k in max(1, i - p):j
            i - k <= p && j - k <= p && (s += L[i-k+1, k] * L[j-k+1, k])
        end
        worst = max(worst, abs(s - A[i, j]))
    end
    @test worst < 2 * (p + 1) * 100 * EPS
    # Fill-in: in full-matrix terms, A[5, 2] = 0 (point 2's neighbours are
    # 1, 3 and 6) but L[5, 2] is not: column 1's update writes into it.
    # Column 1 itself has no fill: L[3, 1] = A[3, 1] / L[1, 1] = 0.
    Lf(i, j) = L[i-j+1, j]
    @test iszero(A[5, 2]) && !iszero(Lf(5, 2))
    @test iszero(Lf(3, 1))
    # Not positive definite: a negative pivot is an ArgumentError.
    @test_throws ArgumentError band_cholesky!([1.0 -1.0; 2.0 0.0])
end

@testset "band_solve" begin
    # A diagonal factor (bandwidth 0): L L' x = b is x = b / 4.
    @test isequal(band_solve!(zeros(3), [2.0 2.0 2.0], [4.0, 8.0, 12.0]), [1.0, 2.0, 3.0])
    # The five-point matrix at N = 5: x from b = A u recovers u. Forward
    # error <= cond(A) * (backward error ~ (p + 1) eps): cond = cot^2(pi h / 2)
    # = 13.9 at h = 1/6; 14 * 6 * eps times a factor 10 of slack.
    N = 5
    A = dense_from_band(laplacian_band(N))
    L = band_cholesky!(laplacian_band(N))
    u = [sin(0.7k) + 0.1k for k in 1:N*N]
    b = matvec(A, u)
    x = band_solve!(zeros(N * N), L, b)
    @test relerr(x, u) < 10 * 14 * 6 * EPS
    # x may be b itself.
    b2 = copy(b)
    band_solve!(b2, L, b2)
    @test relerr(b2, u) < 10 * 14 * 6 * EPS
    @test isequal(b, matvec(A, u))                     # b untouched when x is not b
end

@testset "cg" begin
    # A diagonal operator with 4 distinct eigenvalues: CG is exact in at most
    # 4 iterations (in exact arithmetic); with tol 1e-12 it stops by then,
    # and x = b ./ d up to cond (4) times the tolerance.
    d = [1.0, 2.0, 3.0, 4.0]
    Ad!(y, v) = (y .= d .* v; y)
    b = [1.0, 1.0, 1.0, 1.0]
    x = zeros(4)
    it = cg!(x, Ad!, b; tol = 1e-12)
    @test it <= 4 && relerr(x, b ./ d) < 4 * 1e-12 * 10
    # The model problem at N = 15: the relative error is at most
    # cond(A) * tol (cond = cot^2(pi / 32) = 103) against the Cholesky
    # solution (itself 1e-13 accurate).
    N = 15
    f = mms_rhs(N)
    ud = cholesky_solution(N, f)
    A!(y, v) = apply_laplacian!(y, v, N)
    x = zeros(N * N)
    it = cg!(x, A!, f; tol = 1e-8)
    @test relerr(x, ud) < 103 * 1e-8
    # The stopping rule: the true residual meets the tolerance (the
    # recursive residual drifts from it by rounding: 1% of slack), and one
    # iteration fewer does not.
    r = f .- (y = zeros(N * N); A!(y, x); y)
    @test norm_loop(r) <= 1.01 * 1e-8 * norm_loop(f)
    x1 = zeros(N * N)
    it1 = cg!(x1, A!, f; tol = 1e-8, maxit = it - 1)
    r1 = f .- (y = zeros(N * N); A!(y, x1); y)
    @test it1 == it - 1 && norm_loop(r1) > 1e-8 * norm_loop(f)
    # Starting at the solution: the residual is already below the tolerance
    # (Cholesky's is ~1e-14 relative), so no iteration is done.
    x0 = copy(ud)
    @test cg!(x0, A!, f; tol = 1e-8) == 0
    # The eigenvector trap: sin(pi x) sin(2 pi y) is an eigenvector of the
    # five-point matrix, so CG converges in one iteration.
    @test cg!(zeros(N * N), A!, sine_rhs(N); tol = 1e-8) == 1
end

@testset "ssor_apply" begin
    # Against the matrix M = (D/w + L)(D/w)^-1(D/w + L') / (2 - w), built
    # densely from the band (N = 3): M z = r. Measured: residual 1.3e-16 of
    # max|r| (w = 1) and 5.0e-16 (w = 1.5); bound 1e-13.
    N = 3
    n = N * N
    A = dense_from_band(laplacian_band(N))
    r = [sin(2.1k) for k in 1:n]
    for w in (1.0, 1.5)
        Dw = A[1, 1] / w
        Lo = [i > j ? A[i, j] : 0.0 for i in 1:n, j in 1:n]
        P1 = [Lo[i, j] + (i == j ? Dw : 0.0) for i in 1:n, j in 1:n]          # D/w + L
        M = [sum(P1[i, k] * P1[j, k] for k in 1:n) / Dw / (2 - w) for i in 1:n, j in 1:n]
        z = ssor_apply!(fill(NaN, n), r, N, w)          # z's old contents must not matter
        @test maxabs(matvec(M, z) .- r) < 1e-13 * maxabs(r)
    end
    # M^-1 is symmetric: <v, M^-1 u> = <u, M^-1 v> (a forward sweep alone is
    # not). Products of size ~ |u| |v| / s summed over 9 terms: 1e-12
    # relative is generous.
    N = 5
    n = N * N
    u = [sin(0.9k) for k in 1:n]
    v = [cos(1.7k) for k in 1:n]
    a = dot_loop(v, ssor_apply!(zeros(n), u, N, 1.7))
    c = dot_loop(u, ssor_apply!(zeros(n), v, N, 1.7))
    @test abs(a - c) < 1e-12 * abs(a)
    # Positive definite: <u, M^-1 u> > 0.
    @test dot_loop(u, ssor_apply!(zeros(n), u, N, 1.7)) > 0
end

@testset "pcg" begin
    N = 15
    f = mms_rhs(N)
    ud = cholesky_solution(N, f)
    A!(y, v) = apply_laplacian!(y, v, N)
    # The identity preconditioner gives CG: same iterations, same answer to
    # rounding (measured: identical bits with the reference order).
    I!(z, r) = (z .= r; z)
    x1, x2 = zeros(N * N), zeros(N * N)
    @test pcg!(x1, A!, I!, f; tol = 1e-8) == cg!(x2, A!, f; tol = 1e-8)
    @test relerr(x1, x2) < 1e-12
    # SSOR at the SOR optimum omega = 2 / (1 + sin(pi h)): the error bound
    # of cg, and far fewer iterations (measured at N = 31, tol 0.1 h^2:
    # 14 against 53; the test asks for half).
    w = 2 / (1 + sin(pi * grid_h(N)))
    M!(z, r) = ssor_apply!(z, r, N, w)
    x = zeros(N * N)
    it = pcg!(x, A!, M!, f; tol = 1e-8)
    @test relerr(x, ud) < 103 * 1e-8
    h31 = grid_h(31)
    f31 = mms_rhs(31)
    B!(y, v) = apply_laplacian!(y, v, 31)
    w31 = 2 / (1 + sin(pi * h31))
    M31!(z, r) = ssor_apply!(z, r, 31, w31)
    @test 2 * pcg!(zeros(31^2), B!, M31!, f31; tol = 0.1h31^2) < cg!(zeros(31^2), B!, f31; tol = 0.1h31^2)
    # The stopping test is on the unpreconditioned residual: met at the
    # end, not met one iteration earlier.
    r = f .- (y = zeros(N * N); A!(y, x); y)
    @test norm_loop(r) <= 1.01 * 1e-8 * norm_loop(f)
    x0 = zeros(N * N)
    pcg!(x0, A!, M!, f; tol = 1e-8, maxit = it - 1)
    r0 = f .- (y = zeros(N * N); A!(y, x0); y)
    @test norm_loop(r0) > 1e-8 * norm_loop(f)
end
