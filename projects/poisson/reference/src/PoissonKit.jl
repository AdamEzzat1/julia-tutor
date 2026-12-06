"""
    PoissonKit

The 2D Poisson problem -Δu = f on the unit square with u = 0 on the
boundary, discretised by the five-point stencil on an N x N grid of
interior points (spacing h = 1 / (N + 1)), and three ways to solve the
linear system A u = f: a banded Cholesky factorisation, conjugate
gradients, and conjugate gradients preconditioned by symmetric successive
over-relaxation (SSOR).

Unknowns are numbered row by row: point (i, j), with i the x index and j
the y index, both 1:N, is unknown `k = i + (j - 1) N`. Then

    (A u)_k = (4 u_k - u_west - u_east - u_south - u_north) / h^2

where a neighbour on the boundary is 0. A is symmetric positive definite
with bandwidth N: no nonzero is more than N places from the diagonal.

Everything here is plain Float64 arithmetic in loops: no BLAS call and no
`sum` over an array, so every solve gives the same bits on every x86-64
machine, and the counts of operations are the same everywhere.
"""
module PoissonKit

export grid_h, apply_laplacian!, laplacian_band, band_cholesky!, band_solve!, cg!, ssor_apply!, pcg!, dot_loop,
       norm_loop, mms_exact, mms_rhs, sine_exact, sine_rhs

"""The grid spacing `1 / (N + 1)` for N interior points per side."""
grid_h(N) = 1.0 / (N + 1)

"""`dot_loop(a, b)`: the sum of `a[k] * b[k]` in index order."""
function dot_loop(a, b)
    s = 0.0
    for k in eachindex(a, b)
        s += a[k] * b[k]
    end
    return s
end

"""`norm_loop(a)`: the Euclidean norm, `sqrt(dot_loop(a, a))`."""
norm_loop(a) = sqrt(dot_loop(a, a))

"""
    mms_exact(N) -> Vector{Float64}

The manufactured solution `u(x, y) = (x - x^2) (y - y^4)` at the interior
grid points, in the row-by-row order. It is zero on the boundary, and its
fourth y-derivative is not zero, so the five-point stencil has an O(h^2)
error on it.
"""
function mms_exact(N)
    h = grid_h(N)
    u = Vector{Float64}(undef, N * N)
    for j in 1:N, i in 1:N
        x, y = i * h, j * h
        u[i+(j-1)*N] = (x - x^2) * (y - y^4)
    end
    return u
end

"""
    mms_rhs(N) -> Vector{Float64}

The right-hand side `f = -Δu = 2 (y - y^4) + 12 y^2 (x - x^2)` of
`mms_exact`, at the interior grid points.
"""
function mms_rhs(N)
    h = grid_h(N)
    f = Vector{Float64}(undef, N * N)
    for j in 1:N, i in 1:N
        x, y = i * h, j * h
        f[i+(j-1)*N] = 2 * (y - y^4) + 12 * y^2 * (x - x^2)
    end
    return f
end

"""
    sine_exact(N) -> Vector{Float64}

`u(x, y) = sin(pi x) sin(2 pi y)` at the interior grid points. It is an
eigenvector of the five-point matrix as well as of -Δ, so it is a weak
test of an iterative solver (see `sine_rhs`).
"""
function sine_exact(N)
    h = grid_h(N)
    u = Vector{Float64}(undef, N * N)
    for j in 1:N, i in 1:N
        u[i+(j-1)*N] = sin(pi * i * h) * sin(2pi * j * h)
    end
    return u
end

"""
    sine_rhs(N) -> Vector{Float64}

`f = -Δu = 5 pi^2 sin(pi x) sin(2 pi y)` at the interior grid points: an
eigenvector of the five-point matrix, so conjugate gradients solves
`A u = f` in one iteration (up to rounding).
"""
function sine_rhs(N)
    u = sine_exact(N)
    for k in eachindex(u)
        u[k] *= 5 * pi^2
    end
    return u
end

# HOLE: apply_laplacian
"""
    apply_laplacian!(y, u, N) -> y

`y = A u` for the five-point matrix, without forming A:
`y_k = (4 u_k - u_west - u_east - u_south - u_north) / h^2` with
`h = grid_h(N)`, a neighbour outside the grid counting as 0. `u` and `y`
have length N^2 and must not be the same array.
"""
function apply_laplacian!(y, u, N)
    s = 1.0 / grid_h(N)^2
    for j in 1:N, i in 1:N
        k = i + (j - 1) * N
        v = 4 * u[k]
        i > 1 && (v -= u[k-1])
        i < N && (v -= u[k+1])
        j > 1 && (v -= u[k-N])
        j < N && (v -= u[k+N])
        y[k] = s * v
    end
    return y
end

"""
    laplacian_band(N) -> Matrix{Float64}

The lower band of A, column by column: `B[d + 1, k] = A[k + d, k]` for
d = 0:N (zero where k + d > N^2). Column k holds the diagonal 4 / h^2, the
east neighbour at d = 1 (unless k is at the end of a grid row) and the
north neighbour at d = N; everything between is zero but will fill in.
"""
function laplacian_band(N)
    n = N * N
    s = 1.0 / grid_h(N)^2
    B = zeros(N + 1, n)
    for k in 1:n
        B[1, k] = 4s
        if k % N != 0 && k + 1 <= n
            B[2, k] = -s
        end
        if k + N <= n
            B[N+1, k] = -s
        end
    end
    return B
end

# HOLE: band_cholesky
"""
    band_cholesky!(B) -> B

Overwrite the lower band `B` (as from `laplacian_band`: `B[d + 1, k] =
A[k + d, k]`, bandwidth `p = size(B, 1) - 1`) with the band of the
Cholesky factor L (A = L L'), column by column: for k = 1:n,

    L[k, k]     = sqrt(A[k, k])                       (B[1, k])
    L[k + d, k] = A[k + d, k] / L[k, k]   for d = 1:p  (B[d + 1, k])
    then, for every pair k < j <= i <= k + p (within the matrix),
    A[i, j] -= L[i, k] * L[j, k]                      (B[i - j + 1, j])

The factor has the same band as A (no fill outside it), but inside the
band the zeros of A fill in. Throws an `ArgumentError` if a pivot is not
positive (A not positive definite).
"""
function band_cholesky!(B)
    p = size(B, 1) - 1
    n = size(B, 2)
    for k in 1:n
        B[1, k] > 0 || throw(ArgumentError("band_cholesky!: pivot $k is not positive"))
        lkk = sqrt(B[1, k])
        B[1, k] = lkk
        m = min(p, n - k)
        for d in 1:m
            B[d+1, k] /= lkk
        end
        for dj in 1:m
            j = k + dj
            ljk = B[dj+1, k]
            for di in dj:m
                B[di-dj+1, j] -= B[di+1, k] * ljk
            end
        end
    end
    return B
end

# HOLE: band_solve
"""
    band_solve!(x, L, b) -> x

Solve `L L' x = b` with the banded Cholesky factor from `band_cholesky!`
(`L[d + 1, k]` is the factor's entry in row k + d, column k): first
`L y = b` by forward substitution, column by column (divide y_k by the
diagonal, then subtract `L[k + d, k] y_k` from the entries below), then
`L' x = y` by back substitution from the last row
(`x_k = (y_k - sum over d of L[k + d, k] x_{k + d}) / L[k, k]`). `x` may
be `b` itself.
"""
function band_solve!(x, L, b)
    p = size(L, 1) - 1
    n = size(L, 2)
    if x !== b
        for k in 1:n
            x[k] = b[k]
        end
    end
    for k in 1:n
        x[k] /= L[1, k]
        xk = x[k]
        for d in 1:min(p, n - k)
            x[k+d] -= L[d+1, k] * xk
        end
    end
    for k in n:-1:1
        s = x[k]
        for d in 1:min(p, n - k)
            s -= L[d+1, k] * x[k+d]
        end
        x[k] = s / L[1, k]
    end
    return x
end

# HOLE: cg
"""
    cg!(x, applyA!, b; tol, maxit = length(b)) -> iterations

Conjugate gradients for the symmetric positive definite system `A x = b`,
from the initial guess in `x` (overwritten with the result). `applyA!(y,
v)` sets `y = A v`. With r = b - A x, p = r:

    repeat: q = A p; alpha = (r . r) / (p . q); x += alpha p;
            r -= alpha q; beta = (r_new . r_new) / (r_old . r_old);
            p = r + beta p

Stop as soon as `norm(r) <= tol * norm(b)` (checked before the first
iteration too) or after `maxit` iterations; return the number of
iterations done. Dot products and norms in index order (`dot_loop`).
"""
function cg!(x, applyA!, b; tol, maxit = length(b))
    n = length(b)
    r = Vector{Float64}(undef, n)
    q = Vector{Float64}(undef, n)
    applyA!(q, x)
    for k in 1:n
        r[k] = b[k] - q[k]
    end
    p = copy(r)
    rr = dot_loop(r, r)
    stop = tol * norm_loop(b)
    it = 0
    while sqrt(rr) > stop && it < maxit
        applyA!(q, p)
        alpha = rr / dot_loop(p, q)
        for k in 1:n
            x[k] += alpha * p[k]
            r[k] -= alpha * q[k]
        end
        rr_new = dot_loop(r, r)
        beta = rr_new / rr
        rr = rr_new
        for k in 1:n
            p[k] = r[k] + beta * p[k]
        end
        it += 1
    end
    return it
end

# HOLE: ssor_apply
"""
    ssor_apply!(z, r, N, omega) -> z

Apply the SSOR preconditioner of the five-point matrix: `z = M^-1 r` with

    M = (D / omega + L) (D / omega)^-1 (D / omega + L') / (2 - omega)

(the usual (D + omega L) D^-1 (D + omega L') / (omega (2 - omega)), with
omega taken out of each bracket), where A = L + D + L' (L strictly lower:
the west and south neighbours, each -1 / h^2; D = 4 / h^2). So
M^-1 = (2 - omega) (D / omega + L')^-1 (D / omega) (D / omega + L)^-1.
In practice: a forward sweep in the
row-by-row order solves (D / omega + L) w = r (using the west and south
entries of w already computed), then w is scaled by
`(2 - omega) / omega * D`, then a backward sweep in reverse order solves
(D / omega + L') z = that (using the east and north entries of z already
computed). `0 < omega < 2`; omega = 1 is symmetric Gauss-Seidel.
"""
function ssor_apply!(z, r, N, omega)
    s = 1.0 / grid_h(N)^2
    d = 4s / omega
    for j in 1:N, i in 1:N
        k = i + (j - 1) * N
        v = r[k]
        i > 1 && (v += s * z[k-1])
        j > 1 && (v += s * z[k-N])
        z[k] = v / d
    end
    c = (2 - omega) / omega * 4s
    for k in 1:N*N
        z[k] *= c
    end
    for j in N:-1:1, i in N:-1:1
        k = i + (j - 1) * N
        v = z[k]
        i < N && (v += s * z[k+1])
        j < N && (v += s * z[k+N])
        z[k] = v / d
    end
    return z
end

# HOLE: pcg
"""
    pcg!(x, applyA!, applyM!, b; tol, maxit = length(b)) -> iterations

Preconditioned conjugate gradients: as `cg!`, with `applyM!(z, r)`
setting `z = M^-1 r` for a symmetric positive definite preconditioner M.
With r = b - A x, z = M^-1 r, p = z:

    repeat: q = A p; alpha = (r . z) / (p . q); x += alpha p;
            r -= alpha q; z = M^-1 r; beta = (r . z)_new / (r . z)_old;
            p = z + beta p

The stopping test is on the unpreconditioned residual,
`norm(r) <= tol * norm(b)`, so the two solvers stop at the same accuracy.
Return the number of iterations done.
"""
function pcg!(x, applyA!, applyM!, b; tol, maxit = length(b))
    n = length(b)
    r = Vector{Float64}(undef, n)
    q = Vector{Float64}(undef, n)
    z = Vector{Float64}(undef, n)
    applyA!(q, x)
    for k in 1:n
        r[k] = b[k] - q[k]
    end
    applyM!(z, r)
    p = copy(z)
    rz = dot_loop(r, z)
    stop = tol * norm_loop(b)
    it = 0
    while norm_loop(r) > stop && it < maxit
        applyA!(q, p)
        alpha = rz / dot_loop(p, q)
        for k in 1:n
            x[k] += alpha * p[k]
            r[k] -= alpha * q[k]
        end
        applyM!(z, r)
        rz_new = dot_loop(r, z)
        beta = rz_new / rz
        rz = rz_new
        for k in 1:n
            p[k] = z[k] + beta * p[k]
        end
        it += 1
    end
    return it
end

end # module
