"""
    IdentKit

Which parameters of an epidemic model can reported case counts determine?
Written from scratch: an SIR model with a reporting fraction, a fixed-step
Runge-Kutta integrator, the Poisson likelihood of daily counts, a
Nelder-Mead minimizer, a finite-difference Hessian, and profile likelihood.

The model, with S and I fractions of a population of N people:

    S' = -beta S I
    I' =  beta S I - gamma I

Each day a fraction `rho` of that day's new infections, N (S(d-1) - S(d)),
is reported. The reported count on day d is Poisson with that mean.

Parameters are fitted on an unconstrained scale,

    theta = (log beta, log gamma, logit rho),

so every theta is a valid model: rates stay positive and rho stays in
(0, 1).

Everything here is plain Float64 arithmetic in loops: no BLAS call and no
`sum` over an array (both let the CPU reorder additions), so a fit gives the
same bits on every x86-64 machine.
"""
module IdentKit

export sir, rk4_step, expected_cases, poisson_nll, nelder_mead, minimize, fd_hessian, profile, profile_interval,
       logistic, logit, to_natural, CHI2_95, POP, I0

"""The population size N."""
const POP = 10_000

"""The initial infected fraction: 10 people of `POP`, known (not fitted)."""
const I0 = 10 / POP

"""
The 0.95 quantile of the chi-square distribution with one degree of freedom,
3.841458820694124. A profile likelihood interval at level 0.95 keeps the
parameter values whose profile is within `CHI2_95 / 2` of the minimum
negative log-likelihood.
"""
const CHI2_95 = 3.841458820694124

"""`logistic(x) = 1 / (1 + exp(-x))`, from the real line to (0, 1)."""
logistic(x) = 1 / (1 + exp(-x))

"""`logit(p) = log(p / (1 - p))`, the inverse of `logistic`."""
logit(p) = log(p / (1 - p))

"""
    to_natural(theta) -> (beta, gamma, rho)

The model's parameters from the fitting scale `(log beta, log gamma, logit rho)`.
"""
to_natural(theta) = (exp(theta[1]), exp(theta[2]), logistic(theta[3]))

# HOLE: sir
"""
    sir(u, beta, gamma) -> NTuple{2,Float64}

The SIR right-hand side for `u = (S, I)`: `(-beta S I, beta S I - gamma I)`.
R = 1 - S - I is not needed and not carried.
"""
function sir(u, beta, gamma)
    inf = beta * u[1] * u[2]
    return (-inf, inf - gamma * u[2])
end

# HOLE: rk4_step
"""
    rk4_step(f, u, h) -> NTuple{2,Float64}

One step of the classical fourth-order Runge-Kutta method for `u' = f(u)`
with step `h`, where `u` and `f(u)` are 2-tuples:

    k1 = f(u), k2 = f(u + h/2 k1), k3 = f(u + h/2 k2), k4 = f(u + h k3)
    u + h/6 (k1 + 2 k2 + 2 k3 + k4)

`f` may be any callable.
"""
function rk4_step(f, u, h)
    k1 = f(u)
    k2 = f((u[1] + h / 2 * k1[1], u[2] + h / 2 * k1[2]))
    k3 = f((u[1] + h / 2 * k2[1], u[2] + h / 2 * k2[2]))
    k4 = f((u[1] + h * k3[1], u[2] + h * k3[2]))
    return (u[1] + h / 6 * (k1[1] + 2 * k2[1] + 2 * k3[1] + k4[1]),
            u[2] + h / 6 * (k1[2] + 2 * k2[2] + 2 * k3[2] + k4[2]))
end

# HOLE: expected_cases
"""
    expected_cases(theta, ndays; m = 8) -> Vector{Float64}

The expected reported cases on days 1 to `ndays` for parameters
`theta = (log beta, log gamma, logit rho)`: starting from
`(S, I) = (1 - I0, I0)` on day 0, take `m` RK4 steps of size `1/m` per day,
and on day d report `rho * POP * (S(d-1) - S(d))`, where S(d) is S after
day d's steps.
"""
function expected_cases(theta, ndays; m = 8)
    beta, gamma, rho = to_natural(theta)
    f(u) = sir(u, beta, gamma)
    u = (1.0 - I0, I0)
    h = 1.0 / m
    mu = Vector{Float64}(undef, ndays)
    for d in 1:ndays
        s0 = u[1]
        for _ in 1:m
            u = rk4_step(f, u, h)
        end
        mu[d] = rho * POP * (s0 - u[1])
    end
    return mu
end

# HOLE: poisson_nll
"""
    poisson_nll(y, mu) -> Float64

The negative log-likelihood of counts `y` under independent Poisson
distributions with means `mu`, without the constant `log(y[k]!)` terms:
the sum over k of `mu[k] - y[k] * log(mu[k])`, added in index order.
`Inf` if any mean is not finite or not positive (no Poisson mean is), so a
minimizer is never handed a NaN.
"""
function poisson_nll(y, mu)
    s = 0.0
    for k in eachindex(y, mu)
        m = mu[k]
        (isfinite(m) && m > 0) || return Inf
        s += m - y[k] * log(m)
    end
    return s
end

# HOLE: nelder_mead
"""
    nelder_mead(f, x0; step = 0.1, iters = 2000, tol = 1e-10) -> (x, fx, its)

Minimize `f` over vectors of length n from `x0` (not modified) by the
Nelder-Mead simplex method:

* The start simplex is `x0` and `x0 + step e_i` for i = 1..n.
* Each iteration first sorts the n + 1 points by `f`, keeping the order of
  equal values (a stable sort). If `f(worst) - f(best) <= tol (|f(best)| +
  tol)` it stops. Otherwise, with c the mean of the n best points and xw
  the worst point:
  - reflect: `xr = c + (c - xw)`;
  - if `f(xr) < f(best)`, expand: `xe = c + 2 (c - xw)`, and replace xw by
    xe if `f(xe) < f(xr)`, else by xr;
  - else if `f(xr) <` the second-worst value, replace xw by xr;
  - else contract: `xc = c + (xr - c) / 2` if `f(xr) < f(xw)` (outside),
    else `xc = c + (xw - c) / 2` (inside); replace xw by xc if `f(xc) <
    min(f(xr), f(xw))`; otherwise shrink every point but the best halfway
    to the best.
* `its` counts the iterations that changed the simplex (at most `iters`).

Returns the best point, its value and `its`.
"""
function nelder_mead(f, x0; step = 0.1, iters = 2000, tol = 1e-10)
    n = length(x0)
    X = [Vector{Float64}(x0) for _ in 1:n+1]
    for i in 1:n
        X[i+1][i] += step
    end
    F = [f(x) for x in X]
    its = 0
    for it in 1:iters
        p = sortperm(F)               # stable for equal values
        X = X[p]
        F = F[p]
        F[end] - F[1] <= tol * (abs(F[1]) + tol) && break
        c = zeros(n)
        for i in 1:n, j in 1:n
            c[j] += X[i][j] / n
        end
        xw = X[end]
        xr = c .+ (c .- xw)
        fr = f(xr)
        if fr < F[1]
            xe = c .+ 2 .* (c .- xw)
            fe = f(xe)
            if fe < fr
                X[end], F[end] = xe, fe
            else
                X[end], F[end] = xr, fr
            end
        elseif fr < F[n]
            X[end], F[end] = xr, fr
        else
            xc = fr < F[end] ? c .+ (xr .- c) ./ 2 : c .+ (xw .- c) ./ 2
            fc = f(xc)
            if fc < min(fr, F[end])
                X[end], F[end] = xc, fc
            else
                for i in 2:n+1
                    X[i] = X[1] .+ (X[i] .- X[1]) ./ 2
                    F[i] = f(X[i])
                end
            end
        end
        its = it
    end
    k = argmin(F)
    return X[k], F[k], its
end

"""
    minimize(f, x0) -> (x, fx)

`nelder_mead` from `x0` with `step = 0.3`, then restarted twice from its
result with `step = 0.05`. A restart rebuilds a simplex that may have
collapsed along a narrow valley, which is where Nelder-Mead stalls.
"""
function minimize(f, x0)
    x, fx, _ = nelder_mead(f, x0; step = 0.3)
    for _ in 1:2
        x, fx, _ = nelder_mead(f, x; step = 0.05)
    end
    return x, fx
end

# HOLE: fd_hessian
"""
    fd_hessian(f, x; h = 1e-3) -> Matrix{Float64}

The Hessian of `f` at `x` by central differences with step `h`, symmetric
by construction:

    H[i, i] = (f(x + h e_i) - 2 f(x) + f(x - h e_i)) / h^2
    H[i, j] = (f(x + h e_i + h e_j) - f(x + h e_i - h e_j)
               - f(x - h e_i + h e_j) + f(x - h e_i - h e_j)) / (4 h^2)

`x` is not modified.
"""
function fd_hessian(f, x; h = 1e-3)
    n = length(x)
    H = zeros(n, n)
    f0 = f(x)
    xx = Vector{Float64}(x)
    for i in 1:n
        e = zeros(n)
        e[i] = h
        H[i, i] = (f(xx .+ e) - 2 * f0 + f(xx .- e)) / h^2
        for j in 1:i-1
            d = zeros(n)
            d[j] = h
            v = (f(xx .+ e .+ d) - f(xx .+ e .- d) - f(xx .- e .+ d) + f(xx .- e .- d)) / (4 * h^2)
            H[i, j] = v
            H[j, i] = v
        end
    end
    return H
end

# HOLE: profile
"""
    profile(f, xhat, i, grid) -> Vector{Float64}

The profile of `f` along coordinate `i`: for each value `grid[k]` (sorted
ascending), the minimum of `f` over the other coordinates with coordinate
`i` held at `grid[k]`, found by `minimize`.

Start at the grid point k0 nearest `xhat[i]` (the first, if two are
equally near), with the other coordinates from `xhat`. Then walk outward,
k0+1 to the end and then k0-1 down to 1. At each later point minimize
twice, once from the other coordinates' optimum at the previous point on
the walk (a warm start, which follows a curved valley) and once from
`xhat`'s, and keep the lower value (the warm one if equal); the walk goes
on from the kept optimum.
"""
function profile(f, xhat, i, grid)
    n = length(xhat)
    others = [j for j in 1:n if j != i]
    vals = Vector{Float64}(undef, length(grid))
    function at(k, start)
        g(z) = (x = zeros(n); x[i] = grid[k]; x[others] = z; f(x))
        return minimize(g, start)
    end
    k0 = argmin(abs.(grid .- xhat[i]))
    s = xhat[others]
    z0, v0 = at(k0, s)
    vals[k0] = v0
    for ks in (k0+1:length(grid), k0-1:-1:1)
        z = z0
        for k in ks
            zw, vw = at(k, z)
            zs, vs = at(k, s)
            if vs < vw
                z, vals[k] = zs, vs
            else
                z, vals[k] = zw, vw
            end
        end
    end
    return vals
end

# HOLE: profile_interval
"""
    profile_interval(grid, vals, fmin; threshold = CHI2_95 / 2) -> (lo, hi)

The interval of grid values where the profile is within `threshold` of
`fmin`. From the grid point with the smallest profile value (the first, if
tied), walk left until the first point whose `vals - fmin` exceeds
`threshold`. Interpolate on the signed-root scale: with
`r(k) = sqrt(max(vals[k] - fmin, 0))`, `lo` is where the straight line
through (grid[k], r(k)) and its right neighbour's point reaches
`sqrt(threshold)`. (A profile that is quadratic near its minimum has a root
that is linear there, so the line is accurate even on a coarse grid; the
values themselves would be badly interpolated.) Likewise to the right for
`hi`. A side that never exceeds `threshold` inside the grid gives `-Inf`
(left) or `Inf` (right): the data do not bound the parameter on that side.
"""
function profile_interval(grid, vals, fmin; threshold = CHI2_95 / 2)
    k0 = argmin(vals)
    t = sqrt(threshold)
    r(k) = sqrt(max(vals[k] - fmin, 0.0))
    lo, hi = -Inf, Inf
    for k in k0:-1:2
        if vals[k-1] - fmin > threshold
            a, b = r(k), r(k - 1)
            lo = grid[k] + (t - a) / (b - a) * (grid[k-1] - grid[k])
            break
        end
    end
    for k in k0:length(grid)-1
        if vals[k+1] - fmin > threshold
            a, b = r(k), r(k + 1)
            hi = grid[k] + (t - a) / (b - a) * (grid[k+1] - grid[k])
            break
        end
    end
    return lo, hi
end

end # module
