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

"""
    sir(u, beta, gamma) -> NTuple{2,Float64}

The SIR right-hand side for `u = (S, I)`: `(-beta S I, beta S I - gamma I)`.
R = 1 - S - I is not needed and not carried.
"""
function sir(u, beta, gamma)
    error("TODO(hole:sir)")
end

"""
    rk4_step(f, u, h) -> NTuple{2,Float64}

One step of the classical fourth-order Runge-Kutta method for `u' = f(u)`
with step `h`, where `u` and `f(u)` are 2-tuples:

    k1 = f(u), k2 = f(u + h/2 k1), k3 = f(u + h/2 k2), k4 = f(u + h k3)
    u + h/6 (k1 + 2 k2 + 2 k3 + k4)

`f` may be any callable.
"""
function rk4_step(f, u, h)
    error("TODO(hole:rk4_step)")
end

"""
    expected_cases(theta, ndays; m = 8) -> Vector{Float64}

The expected reported cases on days 1 to `ndays` for parameters
`theta = (log beta, log gamma, logit rho)`: starting from
`(S, I) = (1 - I0, I0)` on day 0, take `m` RK4 steps of size `1/m` per day,
and on day d report `rho * POP * (S(d-1) - S(d))`, where S(d) is S after
day d's steps.
"""
function expected_cases(theta, ndays; m = 8)
    error("TODO(hole:expected_cases)")
end

"""
    poisson_nll(y, mu) -> Float64

The negative log-likelihood of counts `y` under independent Poisson
distributions with means `mu`, without the constant `log(y[k]!)` terms:
the sum over k of `mu[k] - y[k] * log(mu[k])`, added in index order.
`Inf` if any mean is not finite or not positive (no Poisson mean is), so a
minimizer is never handed a NaN.
"""
function poisson_nll(y, mu)
    error("TODO(hole:poisson_nll)")
end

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
    error("TODO(hole:nelder_mead)")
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
    error("TODO(hole:fd_hessian)")
end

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
    error("TODO(hole:profile)")
end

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
    error("TODO(hole:profile_interval)")
end

end # module
