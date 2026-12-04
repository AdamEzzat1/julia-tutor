"""
    SindyKit

Sparse identification of nonlinear dynamics (SINDy), written from scratch:
the Lorenz system, a fixed-step Runge-Kutta integrator, a library of
candidate polynomial terms, two ways to estimate derivatives from samples
(central differences and a Savitzky-Golay smoothing derivative), least
squares by Householder QR, sequential thresholded least squares (STLSQ),
and the counts that say how many of the terms it found are real.

The model to discover is

    dX/dt = Theta(X) Xi

where each row of `X` is one sample of the state (x, y, z), each column
of `Theta(X)` is one candidate term evaluated at every sample (1, x, y,
z, x^2, x y, ...), and each column of `Xi` holds one equation's
coefficients. The true Lorenz system uses 7 of the 30 coefficients of the
degree-2 library; the rest are zero.

Everything here is plain Float64 arithmetic in loops: no BLAS or LAPACK
call and no `sum` over an array (both let the CPU reorder additions), so
a fit gives the same bits on every x86-64 machine.
"""
module SindyKit

export lorenz, rk4_step, trajectory, monomials, term_names, library, central_diff, sg_diff, qr_lstsq, stlsq,
       support_metrics, true_coefficients, predict

"""
    monomials(degree) -> Vector{Vector{Int}}

The candidate terms of the polynomial library up to `degree` (1, 2 or 3),
each a sorted list of state indices (1 = x, 2 = y, 3 = z) to multiply:
`[]` is the constant 1, `[1]` is x, `[1, 3]` is x z, `[2, 2, 3]` is y^2 z.
Order: by degree, and within a degree lexicographically:

    1, x, y, z, xx, xy, xz, yy, yz, zz, xxx, xxy, xxz, xyy, xyz, xzz, yyy, yyz, yzz, zzz

so degree 1 has 4 terms, degree 2 has 10 and degree 3 has 20.
"""
function monomials(degree)
    1 <= degree <= 3 || throw(ArgumentError("degree must be 1, 2 or 3, got $degree"))
    out = Vector{Vector{Int}}([Int[]])
    for d in 1:degree
        _grow!(out, Int[], 1, d)
    end
    return out
end

function _grow!(out, prefix, from, left)
    if left == 0
        push!(out, copy(prefix))
        return out
    end
    for i in from:3
        push!(prefix, i)
        _grow!(out, prefix, i, left - 1)
        pop!(prefix)
    end
    return out
end

"""
    term_names(degree) -> Vector{String}

Readable names of `monomials(degree)`: "1", "x", "y", "z", "x^2", "x y", ...
"""
function term_names(degree)
    letters = ("x", "y", "z")
    names = String[]
    for m in monomials(degree)
        if isempty(m)
            push!(names, "1")
            continue
        end
        parts = String[]
        i = 1
        while i <= length(m)
            j = i
            while j < length(m) && m[j+1] == m[i]
                j += 1
            end
            k = j - i + 1
            push!(parts, k == 1 ? letters[m[i]] : letters[m[i]] * "^" * string(k))
            i = j + 1
        end
        push!(names, join(parts, " "))
    end
    return names
end

# HOLE: lorenz
"""
    lorenz(u, p) -> NTuple{3,Float64}

The Lorenz right-hand side for `u = (x, y, z)` and `p = (sigma, rho, beta)`:

    x' = sigma (y - x)
    y' = x (rho - z) - y
    z' = x y - beta z
"""
function lorenz(u, p)
    x, y, z = u[1], u[2], u[3]
    sigma, rho, beta = p[1], p[2], p[3]
    return (sigma * (y - x), x * (rho - z) - y, x * y - beta * z)
end

# HOLE: rk4_step
"""
    rk4_step(f, u, h) -> NTuple

One step of the classical fourth-order Runge-Kutta method for `u' = f(u)`
with step `h`, where `u` and `f(u)` are tuples of the same length:

    k1 = f(u), k2 = f(u + h/2 k1), k3 = f(u + h/2 k2), k4 = f(u + h k3)
    u + h/6 (k1 + 2 k2 + 2 k3 + k4)

`f` may be any callable.
"""
function rk4_step(f, u, h)
    k1 = f(u)
    k2 = f(map((a, k) -> a + h / 2 * k, u, k1))
    k3 = f(map((a, k) -> a + h / 2 * k, u, k2))
    k4 = f(map((a, k) -> a + h * k, u, k3))
    return map((a, b, c, d, e) -> a + h / 6 * (b + 2 * c + 2 * d + e), u, k1, k2, k3, k4)
end

"""
    trajectory(f, u0, h, nsteps, every) -> Matrix{Float64}

Integrate `u' = f(u)` from the 3-tuple `u0` with `nsteps` RK4 steps of
size `h`, keeping the state at the start and after every `every` steps:
a `(nsteps ÷ every + 1) x 3` matrix, one sample per row.
"""
function trajectory(f, u0, h, nsteps, every)
    n = nsteps ÷ every + 1
    X = Matrix{Float64}(undef, n, 3)
    u = (Float64(u0[1]), Float64(u0[2]), Float64(u0[3]))
    X[1, 1], X[1, 2], X[1, 3] = u
    r = 1
    for s in 1:nsteps
        u = rk4_step(f, u, h)
        if s % every == 0
            r += 1
            X[r, 1], X[r, 2], X[r, 3] = u
        end
    end
    return X
end

# HOLE: library
"""
    library(X; degree = 2) -> Matrix{Float64}

The candidate-term matrix Theta(X): one row per row (sample) of `X`, one
column per entry of `monomials(degree)` in that order, holding the product
of the listed state columns at that sample (the constant term is a column
of ones). For degree 2 that is `n x 10`; for degree 3, `n x 20`.
"""
function library(X; degree = 2)
    terms = monomials(degree)
    n = size(X, 1)
    T = Matrix{Float64}(undef, n, length(terms))
    for (j, m) in enumerate(terms)
        for i in 1:n
            v = 1.0
            for k in m
                v *= X[i, k]
            end
            T[i, j] = v
        end
    end
    return T
end

# HOLE: central_diff
"""
    central_diff(X, dt) -> Matrix{Float64}

The time derivative of each column of `X`, sampled every `dt`, by
second-order finite differences, the same size as `X`:

    interior rows:  (X[i+1] - X[i-1]) / (2 dt)
    first row:      (-3 X[1] + 4 X[2] - X[3]) / (2 dt)
    last row:       (3 X[n] - 4 X[n-1] + X[n-2]) / (2 dt)

Every row's error is O(dt^2). `X` needs at least 3 rows.
"""
function central_diff(X, dt)
    n, q = size(X)
    n >= 3 || throw(ArgumentError("central_diff needs at least 3 samples"))
    D = Matrix{Float64}(undef, n, q)
    for j in 1:q
        D[1, j] = (-3 * X[1, j] + 4 * X[2, j] - X[3, j]) / (2 * dt)
        for i in 2:n-1
            D[i, j] = (X[i+1, j] - X[i-1, j]) / (2 * dt)
        end
        D[n, j] = (3 * X[n, j] - 4 * X[n-1, j] + X[n-2, j]) / (2 * dt)
    end
    return D
end

# HOLE: sg_diff
"""
    sg_diff(X, dt; w = 5) -> Matrix{Float64}

The Savitzky-Golay derivative: at each sample with `w` samples on both
sides, the slope at the centre of the least-squares quadratic through the
`2w + 1` samples of the window,

    D[i] = sum(k * X[i+k] for k in -w:w) / (dt * sum(k^2 for k in -w:w))

(the quadratic's curvature term is even in k, so it drops out of the
slope). Only rows `w+1 : n-w` have a full window, so the result has
`n - 2w` rows: row `r` is the derivative at sample `r + w`. Averaging over
the window cuts the noise in the derivative by about `w^(3/2)` against a
central difference, at the price of an O((w dt)^2) bias.
"""
function sg_diff(X, dt; w = 5)
    n, q = size(X)
    n >= 2w + 1 || throw(ArgumentError("sg_diff needs at least 2w + 1 samples"))
    den = 0.0
    for k in -w:w
        den += k^2
    end
    D = Matrix{Float64}(undef, n - 2w, q)
    for j in 1:q, i in w+1:n-w
        s = 0.0
        for k in -w:w
            s += k * X[i+k, j]
        end
        D[i-w, j] = s / (dt * den)
    end
    return D
end

# HOLE: qr_lstsq
"""
    qr_lstsq(A, b) -> Vector{Float64}

The `x` minimising `||A x - b||` for a tall `A` (m >= n) of full column
rank, by Householder QR: for each column k, reflect rows k:m so that the
column's entries below the diagonal become zero (choosing the reflection's
sign to avoid cancellation), applying the same reflection to `b`; then
solve the upper-triangular system R x = (Q'b)[1:n] by back substitution.
Throws an `ArgumentError` if m < n, or if a column is dependent on the
earlier ones: its pivot (the norm of what is left of it in rows k:m) is
at most `1e-12` times its own original norm. Neither `A` nor `b` is
modified.

Unlike the normal equations `A'A x = A'b`, this does not square the
condition number of `A`.
"""
function qr_lstsq(A, b)
    m, n = size(A)
    m >= n || throw(ArgumentError("qr_lstsq needs at least as many rows as columns"))
    R = Matrix{Float64}(A)
    y = Vector{Float64}(b)
    v = Vector{Float64}(undef, m)
    orig = Vector{Float64}(undef, n)
    for k in 1:n
        s = 0.0
        for i in 1:m
            s += R[i, k]^2
        end
        orig[k] = sqrt(s)
    end
    for k in 1:n
        s = 0.0
        for i in k:m
            s += R[i, k]^2
        end
        nrm = sqrt(s)
        nrm <= 1e-12 * orig[k] && throw(ArgumentError("qr_lstsq: column $k is dependent on the earlier ones"))
        alpha = R[k, k] > 0 ? -nrm : nrm
        vv = 0.0
        for i in k:m
            v[i] = R[i, k]
        end
        v[k] -= alpha
        for i in k:m
            vv += v[i]^2
        end
        for j in k:n
            d = 0.0
            for i in k:m
                d += v[i] * R[i, j]
            end
            f = 2 * d / vv
            for i in k:m
                R[i, j] -= f * v[i]
            end
        end
        d = 0.0
        for i in k:m
            d += v[i] * y[i]
        end
        f = 2 * d / vv
        for i in k:m
            y[i] -= f * v[i]
        end
    end
    x = Vector{Float64}(undef, n)
    for i in n:-1:1
        s = y[i]
        for j in i+1:n
            s -= R[i, j] * x[j]
        end
        x[i] = s / R[i, i]
    end
    return x
end

# HOLE: stlsq
"""
    stlsq(Theta, dX, lambda; iters = 10) -> Matrix{Float64}

Sequential thresholded least squares, one equation (column of `dX`) at a
time. Start with every term active and fit the active columns of `Theta`
to the column of `dX` by `qr_lstsq`. Then repeat up to `iters` times:
drop every active term whose coefficient has `|xi| < lambda`; if nothing
was dropped, stop; if nothing is left, stop with all zeros; otherwise refit
on the active columns alone. The result `Xi` has one row per column of
`Theta` and one column per column of `dX`, zero for every dropped term and
the last fit's value for every active one.
"""
function stlsq(Theta, dX, lambda; iters = 10)
    p, q = size(Theta, 2), size(dX, 2)
    Xi = zeros(p, q)
    for j in 1:q
        b = dX[:, j]
        active = collect(1:p)
        xi = qr_lstsq(Theta[:, active], b)
        for _ in 1:iters
            keep = Int[]
            for (k, t) in enumerate(active)
                abs(xi[k]) >= lambda && push!(keep, t)
            end
            length(keep) == length(active) && break
            active = keep
            if isempty(active)
                xi = Float64[]
                break
            end
            xi = qr_lstsq(Theta[:, active], b)
        end
        for (k, t) in enumerate(active)
            Xi[t, j] = xi[k]
        end
    end
    return Xi
end

# HOLE: support_metrics
"""
    support_metrics(Xi, Xi_true) -> (tp, fp, fn)

Compare which coefficients are nonzero. `tp`: nonzero in both (a real term
found); `fp`: nonzero in `Xi` but zero in `Xi_true` (a false discovery);
`fn`: zero in `Xi` but nonzero in `Xi_true` (a real term missed). The
coefficients' values do not matter, only whether they are exactly zero.
The two matrices must have the same size.
"""
function support_metrics(Xi, Xi_true)
    size(Xi) == size(Xi_true) || throw(DimensionMismatch("Xi and Xi_true differ in size"))
    tp, fp, fn = 0, 0, 0
    for i in eachindex(Xi, Xi_true)
        a, t = !iszero(Xi[i]), !iszero(Xi_true[i])
        tp += a & t
        fp += a & !t
        fn += !a & t
    end
    return (tp = tp, fp = fp, fn = fn)
end

"""
    true_coefficients(p; degree = 2) -> Matrix{Float64}

The Lorenz system with `p = (sigma, rho, beta)` written in the library of
`degree`: 7 nonzero coefficients (x' = -sigma x + sigma y; y' = rho x - y -
x z; z' = x y - beta z), all others zero.
"""
function true_coefficients(p; degree = 2)
    terms = monomials(degree)
    idx(m) = findfirst(==(m), terms)
    Xi = zeros(length(terms), 3)
    Xi[idx([1]), 1], Xi[idx([2]), 1] = -p[1], p[1]
    Xi[idx([1]), 2], Xi[idx([2]), 2], Xi[idx([1, 3]), 2] = p[2], -1.0, -1.0
    Xi[idx([1, 2]), 3], Xi[idx([3]), 3] = 1.0, -p[3]
    return Xi
end

"""
    predict(Theta, Xi) -> Matrix{Float64}

`Theta * Xi` in plain loops (in order of the terms), so it is the same on
every machine.
"""
function predict(Theta, Xi)
    n, p = size(Theta)
    q = size(Xi, 2)
    out = zeros(n, q)
    for j in 1:q, i in 1:n
        s = 0.0
        for k in 1:p
            s += Theta[i, k] * Xi[k, j]
        end
        out[i, j] = s
    end
    return out
end

end # module
