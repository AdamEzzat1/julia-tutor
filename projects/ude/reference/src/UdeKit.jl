"""
    UdeKit

A universal differential equation (UDE), written from scratch: a small
neural network, a fixed-step Runge-Kutta integrator, the exact gradient of a
fitting loss by a hand-written discrete adjoint, and two optimizers.

The system is Lotka-Volterra predator-prey dynamics, prey x and predators y:

    x' =  alpha x - beta x y
    y' =  delta x y - gamma y

A UDE keeps the terms it trusts (growth `alpha x`, death `-gamma y`) and lets a
network learn the rest:

    u' = known(u) + NN(u; w)        (UDE)
    u' = NN(u; w)                   (neural ODE, for comparison)

The network has 2 inputs, two hidden layers of 5 units with the radial basis
activation `exp(-z^2)`, and 2 outputs: 57 weights (see `network`).

Everything here is plain Float64 arithmetic in loops: no BLAS call and no
`sum` over an array (both let the CPU reorder additions). Training is chaotic
in its last bits, so this is what makes a training run give the same weights
on every x86-64 machine.
"""
module UdeKit

using Random: AbstractRNG

export LV, lotka_volterra, NWEIGHTS, init_weights, network, network_pullback!, Model, UDE, NeuralODE, rhs,
       rhs_pullback!, rk4_step, trajectory, loss_and_gradient, adam, bfgs

"""
    LV(alpha, beta, delta, gamma)

Lotka-Volterra rates: prey growth `alpha`, predation `beta`, predator growth
per prey eaten `delta`, predator death `gamma`.
"""
struct LV
    alpha::Float64
    beta::Float64
    delta::Float64
    gamma::Float64
end

"""
    lotka_volterra(u, p::LV) -> NTuple{2,Float64}

The full right-hand side `(alpha x - beta x y, delta x y - gamma y)` at
`u = (x, y)`.
"""
lotka_volterra(u, p::LV) = (p.alpha * u[1] - p.beta * u[1] * u[2], p.delta * u[1] * u[2] - p.gamma * u[2])

"""The number of network weights: 5*2 + 5 + 5*5 + 5 + 2*5 + 2 = 57."""
const NWEIGHTS = 57

rbf(z) = exp(-z^2)
drbf(z) = -2z * exp(-z^2)

"""
    init_weights(rng::AbstractRNG) -> Vector{Float64}

Initial weights for `network`: each weight matrix uniform on (-a, a) with
a = sqrt(6 / (fan_in + fan_out)) (Glorot), drawn in layout order, and every
bias zero. The same `rng` state gives the same weights.
"""
function init_weights(rng::AbstractRNG)
    w = zeros(NWEIGHTS)
    a1, a2, a3 = sqrt(6 / 7), sqrt(6 / 10), sqrt(6 / 7)
    for i in 1:10
        w[i] = (2 * rand(rng) - 1) * a1
    end
    for i in 16:40
        w[i] = (2 * rand(rng) - 1) * a2
    end
    for i in 46:55
        w[i] = (2 * rand(rng) - 1) * a3
    end
    return w
end

# HOLE: network
"""
    network(w, u) -> NTuple{2,Float64}

The network's output at the state `u = (x, y)` for the weight vector `w`
(length `NWEIGHTS`). The layout of `w`, with matrices stored column by
column:

    w[1:10]   W1 (5x2): W1[i, j] = w[i + 5(j-1)]
    w[11:15]  b1
    w[16:40]  W2 (5x5): W2[i, j] = w[15 + i + 5(j-1)]
    w[41:45]  b2
    w[46:55]  W3 (2x5): W3[i, j] = w[45 + i + 2(j-1)]
    w[56:57]  b3

    h1 = rbf.(W1 u + b1),  h2 = rbf.(W2 h1 + b2),  out = W3 h2 + b3

with `rbf(z) = exp(-z^2)`. The output layer is linear.
"""
function network(w::AbstractVector, u)
    x, y = u[1], u[2]
    h1 = ntuple(i -> rbf(w[i] * x + w[5+i] * y + w[10+i]), 5)
    h2 = ntuple(5) do i
        z = w[40+i]
        for j in 1:5
            z += w[15+i+5*(j-1)] * h1[j]
        end
        rbf(z)
    end
    o1, o2 = w[56], w[57]
    for j in 1:5
        o1 += w[46+2*(j-1)] * h2[j]
        o2 += w[47+2*(j-1)] * h2[j]
    end
    return (o1, o2)
end

# HOLE: network_pullback
"""
    network_pullback!(gw, w, u, ob) -> NTuple{2,Float64}

Reverse mode through `network` at `(w, u)` for the output cotangent
`ob = (ob1, ob2)`: **adds** d(ob1 out1 + ob2 out2)/dw to `gw` (it does not
reset `gw`), and returns d(ob1 out1 + ob2 out2)/du as `(xb, yb)`.

It recomputes the forward pass (nothing is stored between calls).
`rbf'(z) = -2z exp(-z^2)`.
"""
function network_pullback!(gw::AbstractVector, w::AbstractVector, u, ob)
    x, y = u[1], u[2]
    z1 = ntuple(i -> w[i] * x + w[5+i] * y + w[10+i], 5)
    h1 = map(rbf, z1)
    z2 = ntuple(5) do i
        z = w[40+i]
        for j in 1:5
            z += w[15+i+5*(j-1)] * h1[j]
        end
        z
    end
    h2 = map(rbf, z2)
    ob1, ob2 = ob[1], ob[2]
    for j in 1:5
        gw[46+2*(j-1)] += ob1 * h2[j]
        gw[47+2*(j-1)] += ob2 * h2[j]
    end
    gw[56] += ob1
    gw[57] += ob2
    zb2 = ntuple(j -> (w[46+2*(j-1)] * ob1 + w[47+2*(j-1)] * ob2) * drbf(z2[j]), 5)
    for i in 1:5
        gw[40+i] += zb2[i]
        for j in 1:5
            gw[15+i+5*(j-1)] += zb2[i] * h1[j]
        end
    end
    zb1 = ntuple(5) do j
        s = 0.0
        for i in 1:5
            s += w[15+i+5*(j-1)] * zb2[i]
        end
        s * drbf(z1[j])
    end
    xb, yb = 0.0, 0.0
    for i in 1:5
        gw[i] += zb1[i] * x
        gw[5+i] += zb1[i] * y
        gw[10+i] += zb1[i]
        xb += zb1[i] * w[i]
        yb += zb1[i] * w[5+i]
    end
    return (xb, yb)
end

"""A right-hand side made of a network and, for a UDE, known terms."""
abstract type Model end

"""
    UDE(alpha, gamma)

`u' = (alpha x, -gamma y) + network(w, u)`: the growth and death terms are
known, the network supplies the rest.
"""
struct UDE <: Model
    alpha::Float64
    gamma::Float64
end

"""
    NeuralODE()

`u' = network(w, u)`: the network supplies the whole right-hand side.
"""
struct NeuralODE <: Model end

"""
    rhs(m::Model, w, u) -> NTuple{2,Float64}

The model's right-hand side at `u`. For `NeuralODE()` it is `network(w, u)`.
"""
rhs(::NeuralODE, w::AbstractVector, u) = network(w, u)

# HOLE: rhs
"""
    rhs(m::UDE, w, u) -> NTuple{2,Float64}

The UDE's right-hand side at `u = (x, y)`: `(alpha x + n1, -gamma y + n2)`
with `(n1, n2) = network(w, u)` and `alpha`, `gamma` taken from `m`.
"""
function rhs(m::UDE, w::AbstractVector, u)
    n = network(w, u)
    return (m.alpha * u[1] + n[1], -m.gamma * u[2] + n[2])
end

"""
    rhs_pullback!(gw, m::Model, w, u, kb) -> NTuple{2,Float64}

Reverse mode through `rhs(m, w, u)` for the cotangent `kb`: adds the weight
gradient to `gw` and returns the gradient with respect to `u`. For
`NeuralODE()` this is `network_pullback!`.
"""
rhs_pullback!(gw::AbstractVector, ::NeuralODE, w::AbstractVector, u, kb) = network_pullback!(gw, w, u, kb)

# HOLE: rhs_pullback
"""
    rhs_pullback!(gw, m::UDE, w, u, kb) -> NTuple{2,Float64}

Reverse mode through `rhs(m, w, u)` for a `UDE` and the cotangent
`kb = (kb1, kb2)`: adds the weights' part to `gw` (through
`network_pullback!`) and returns d(kb1 rhs1 + kb2 rhs2)/du, which includes
the known terms' part `(alpha kb1, -gamma kb2)`.
"""
function rhs_pullback!(gw::AbstractVector, m::UDE, w::AbstractVector, u, kb)
    b = network_pullback!(gw, w, u, kb)
    return (b[1] + m.alpha * kb[1], b[2] - m.gamma * kb[2])
end

# HOLE: rk4_step
"""
    rk4_step(f, u, h) -> NTuple{2,Float64}

One step of the classical fourth-order Runge-Kutta method for `u' = f(u)`
from the state `u` (a 2-tuple) with step `h`:

    k1 = f(u), k2 = f(u + h/2 k1), k3 = f(u + h/2 k2), k4 = f(u + h k3)
    u + h/6 (k1 + 2 k2 + 2 k3 + k4)
"""
function rk4_step(f, u, h::Real)
    k1 = f(u)
    k2 = f((u[1] + h / 2 * k1[1], u[2] + h / 2 * k1[2]))
    k3 = f((u[1] + h / 2 * k2[1], u[2] + h / 2 * k2[2]))
    k4 = f((u[1] + h * k3[1], u[2] + h * k3[2]))
    return (u[1] + h / 6 * (k1[1] + 2 * k2[1] + 2 * k3[1] + k4[1]),
            u[2] + h / 6 * (k1[2] + 2 * k2[2] + 2 * k3[2] + k4[2]))
end

"""
    trajectory(f, u0, h, nsteps) -> Vector{NTuple{2,Float64}}

The states after 0, 1, ..., `nsteps` RK4 steps of size `h` from `u0`
(`nsteps + 1` entries; entry `n + 1` is at time `n h`).
"""
function trajectory(f, u0, h::Real, nsteps::Integer)
    us = Vector{NTuple{2,Float64}}(undef, nsteps + 1)
    us[1] = (Float64(u0[1]), Float64(u0[2]))
    for n in 1:nsteps
        us[n+1] = rk4_step(f, us[n], h)
    end
    return us
end

# HOLE: loss_and_gradient
"""
    loss_and_gradient(m::Model, w, data, h, every) -> (L, g)

The fitting loss and its exact gradient with respect to the weights.

`data` is a 2 x K matrix of observations at times 0, h every, 2 h every, ...
(column k at time (k-1) h every). The model is integrated with `rk4_step`
from the first observation, `u0 = (data[1, 1], data[2, 1])`, for
(K-1) every steps of size `h`, and

    L = (1 / 2K) * sum over k = 1..K of (x_k - data[1, k])^2 + (y_k - data[2, k])^2

with (x_k, y_k) the integrated state at the time of column k.

`g` is dL/dw of this discrete computation (the RK4 steps as computed, not
the ODE's exact solution), found by one forward pass that stores the states
and one backward pass through the steps in reverse order (a discrete
adjoint), using `rhs_pullback!`. Its cost does not grow with the number of
weights.
"""
function loss_and_gradient(m::Model, w::AbstractVector, data::AbstractMatrix, h::Real, every::Integer)
    K = size(data, 2)
    nsteps = (K - 1) * every
    f = u -> rhs(m, w, u)
    us = trajectory(f, (data[1, 1], data[2, 1]), h, nsteps)
    N = 2K
    L = 0.0
    for k in 1:K
        u = us[(k-1)*every+1]
        L += (u[1] - data[1, k])^2 + (u[2] - data[2, k])^2
    end
    L /= N
    g = zeros(length(w))
    ub = (0.0, 0.0)
    for n in nsteps:-1:0
        if n % every == 0
            k = n ÷ every + 1
            u = us[n+1]
            ub = (ub[1] + 2 * (u[1] - data[1, k]) / N, ub[2] + 2 * (u[2] - data[2, k]) / N)
        end
        n == 0 && break
        # back through the step us[n] -> us[n+1]
        u = us[n]
        k1 = f(u)
        a2 = (u[1] + h / 2 * k1[1], u[2] + h / 2 * k1[2])
        k2 = f(a2)
        a3 = (u[1] + h / 2 * k2[1], u[2] + h / 2 * k2[2])
        k3 = f(a3)
        a4 = (u[1] + h * k3[1], u[2] + h * k3[2])
        b4 = rhs_pullback!(g, m, w, a4, (h / 6 * ub[1], h / 6 * ub[2]))
        kb3 = (h / 3 * ub[1] + h * b4[1], h / 3 * ub[2] + h * b4[2])
        b3 = rhs_pullback!(g, m, w, a3, kb3)
        kb2 = (h / 3 * ub[1] + h / 2 * b3[1], h / 3 * ub[2] + h / 2 * b3[2])
        b2 = rhs_pullback!(g, m, w, a2, kb2)
        kb1 = (h / 6 * ub[1] + h / 2 * b2[1], h / 6 * ub[2] + h / 2 * b2[2])
        b1 = rhs_pullback!(g, m, w, u, kb1)
        ub = (ub[1] + b4[1] + b3[1] + b2[1] + b1[1], ub[2] + b4[2] + b3[2] + b2[2] + b1[2])
    end
    return L, g
end

# HOLE: adam
"""
    adam(fg, w0; iters, lr) -> Vector{Float64}

`iters` steps of Adam (Kingma and Ba 2015) on the function `fg(w) -> (L, g)`
from `w0` (not modified), with beta1 = 0.9, beta2 = 0.999, epsilon = 1e-8
and step size `lr`. At step t = 1, 2, ...:

    m = beta1 m + (1 - beta1) g,      v = beta2 v + (1 - beta2) g.^2
    w = w - lr (m / (1 - beta1^t)) ./ (sqrt.(v / (1 - beta2^t)) .+ epsilon)

with m and v starting at zero. Returns the final weights.
"""
function adam(fg, w0::AbstractVector; iters::Integer, lr::Real)
    w = Vector{Float64}(w0)
    n = length(w)
    m = zeros(n)
    v = zeros(n)
    b1, b2, eps_ = 0.9, 0.999, 1e-8
    for t in 1:iters
        _, g = fg(w)
        for i in 1:n
            m[i] = b1 * m[i] + (1 - b1) * g[i]
            v[i] = b2 * v[i] + (1 - b2) * g[i]^2
            w[i] -= lr * (m[i] / (1 - b1^t)) / (sqrt(v[i] / (1 - b2^t)) + eps_)
        end
    end
    return w
end

function _dot(a, b)
    s = 0.0
    for i in eachindex(a)
        s += a[i] * b[i]
    end
    return s
end

# HOLE: bfgs
"""
    bfgs(fg, w0; iters) -> (w, L, its)

Minimize `fg(w) -> (L, g)` from `w0` (not modified) by BFGS with an
inverse-Hessian approximation `Hinv` and a backtracking line search.
Each iteration:

0. If every entry of g is zero, stop (w is a stationary point).
1. p = -Hinv g. If p is not a descent direction (p'g >= 0), reset Hinv to
   the identity and use p = -g.
2. Try a = 1, 1/2, 1/4, ... (at most 40 tries) until
   `fg(w + a p)` is finite and L(w + a p) <= L + 1e-4 a p'g (Armijo).
   If no try meets that condition, stop without taking the step.
3. With s = (new w) - w, y = (new g) - g and s'y > 1e-12: on the first
   iteration scale Hinv by s'y / y'y, then update
       Hinv = (I - r s y') Hinv (I - r y s') + r s s',   r = 1 / s'y
   (skip the update when s'y <= 1e-12).

Hinv starts as the identity. Stops after `iters` iterations. Returns the
final weights, their loss and the number of iterations done.
"""
function bfgs(fg, w0::AbstractVector; iters::Integer)
    w = Vector{Float64}(w0)
    n = length(w)
    L, g = fg(w)
    Hinv = zeros(n, n)
    for i in 1:n
        Hinv[i, i] = 1.0
    end
    its = 0
    p = zeros(n)
    Hy = zeros(n)
    for k in 1:iters
        all(iszero, g) && break
        for i in 1:n
            s = 0.0
            for j in 1:n
                s -= Hinv[i, j] * g[j]
            end
            p[i] = s
        end
        if _dot(p, g) >= 0
            fill!(Hinv, 0.0)
            for i in 1:n
                Hinv[i, i] = 1.0
                p[i] = -g[i]
            end
        end
        pg = _dot(p, g)
        a = 1.0
        wnew, Lnew, gnew = w, Inf, g
        accepted = false
        for _ in 1:40
            wnew = w .+ a .* p
            Lnew, gnew = fg(wnew)
            if isfinite(Lnew) && Lnew <= L + 1e-4 * a * pg
                accepted = true
                break
            end
            a /= 2
        end
        accepted || break
        its = k
        s = wnew .- w
        y = gnew .- g
        sy = _dot(s, y)
        if sy > 1e-12
            if k == 1
                c = sy / _dot(y, y)
                for i in eachindex(Hinv)
                    Hinv[i] *= c
                end
            end
            r = 1 / sy
            for i in 1:n
                t = 0.0
                for j in 1:n
                    t += Hinv[i, j] * y[j]
                end
                Hy[i] = t
            end
            yHy = _dot(y, Hy)
            for j in 1:n, i in 1:n
                Hinv[i, j] += (r^2 * yHy + r) * s[i] * s[j] - r * (Hy[i] * s[j] + s[i] * Hy[j])
            end
        end
        w, L, g = wnew, Lnew, gnew
    end
    return w, L, its
end

end # module
