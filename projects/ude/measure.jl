# Measurements for the ude project (run in a fresh process by `tutor explain`).
# Usage: julia --project=<pkgdir> measure.jl <out.toml> [--jet]
#
# Measured, not guessed (invariant 8):
# * inferred return types of the hole functions at the argument types the
#   training loop calls them with (Base.return_types);
# * allocation counts of one call after a warm-up call (first-call
#   compilation excluded), single-threaded. The states are 2-tuples, so the
#   network, both pullbacks, the right-hand side and one RK4 step allocate
#   nothing in the reference; a version that builds vectors shows a count
#   above zero. The loss stores the trajectory and returns a gradient
#   vector, and the optimizers copy weights, so theirs are not zero.
# The benchmark inputs are fixed here, not built by the student's code.
# JET is not used by this project's measurements (`--jet` is accepted and
# ignored), so the report says so instead of running it.

using UdeKit, TOML

const OUT = ARGS[1]
results = Dict{String,Any}()

const V = Vector{Float64}
const T2 = NTuple{2,Float64}
const W = [0.1 * sin(i) for i in 1:NWEIGHTS]
const U = (3.0, 1.0)
const M = UDE(1.3, 1.8)
const DATA = [3.0 2.5 2.0 1.6 1.3; 1.0 1.4 1.9 2.2 2.3]
f(u) = rhs(M, W, u)
quad(w) = (0.5 * sum(abs2, w), copy(w))

const INFERENCE_TARGETS = [
    ("network", network, (V, T2)),
    ("network_pullback", network_pullback!, (V, V, T2, T2)),
    ("rhs", rhs, (UDE, V, T2)),
    ("rhs_pullback", rhs_pullback!, (V, UDE, V, T2, T2)),
    ("rk4_step", rk4_step, (typeof(f), T2, Float64)),
    ("loss_and_gradient", loss_and_gradient, (UDE, V, Matrix{Float64}, Float64, Int)),
]
inferred = Dict{String,Any}()
for (id, fn, types) in INFERENCE_TARGETS
    rts = Base.return_types(fn, types)
    inferred[id] = isempty(rts) ? "no method" : replace(string(reduce(Union, rts)), "UdeKit." => "")
end
results["inferred"] = inferred

function measure_allocs(g)
    try
        g()                                   # warm-up: compile outside the measurement
        return Base.@allocations g()
    catch err
        msg = sprint(showerror, err)
        m = match(r"TODO\(hole:([a-z0-9_]+)\)", msg)
        return m === nothing ? "error: " * first(split(msg, '\n')) : "hole not implemented: " * m[1]
    end
end

const GW = zeros(NWEIGHTS)
allocs = Dict{String,Any}()
allocs["network(57 weights)"] = measure_allocs(() -> network(W, U))
allocs["network_pullback!(57 weights)"] = measure_allocs(() -> network_pullback!(GW, W, U, (1.0, -1.0)))
allocs["rhs(UDE)"] = measure_allocs(() -> rhs(M, W, U))
allocs["rhs_pullback!(UDE)"] = measure_allocs(() -> rhs_pullback!(GW, M, W, U, (1.0, -1.0)))
allocs["rk4_step(UDE)"] = measure_allocs(() -> rk4_step(f, U, 0.05))
allocs["loss_and_gradient(UDE, 5 observations, every 5)"] = measure_allocs(() -> loss_and_gradient(M, W, DATA, 0.05, 5))
allocs["adam(quadratic, 10 steps)"] = measure_allocs(() -> adam(quad, [1.0, 2.0]; iters = 10, lr = 0.1))
results["allocations"] = allocs
results["jet"] = Dict{String,Any}("status" => "not used by this project's measurements")

open(OUT, "w") do io
    TOML.print(io, results; sorted = true)
end
