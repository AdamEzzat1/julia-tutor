# Measurements for the ident project (run in a fresh process by `tutor explain`).
# Usage: julia --project=<pkgdir> measure.jl <out.toml> [--jet]
#
# Measured, not guessed (invariant 8):
# * inferred return types of the hole functions at the argument types the
#   study calls them with (Base.return_types);
# * allocation counts of one call after a warm-up call (first-call
#   compilation excluded), single-threaded. The states are 2-tuples, so the
#   right-hand side and one RK4 step allocate nothing in the reference, and
#   the likelihood only reads its inputs; a version that builds vectors
#   shows a count above zero. expected_cases returns a vector, and the
#   minimizer, the Hessian and the profile build points, so theirs are not
#   zero.
# The benchmark inputs are fixed here, not built by the student's code.
# JET is not used by this project's measurements (`--jet` is accepted and
# ignored), so the report says so instead of running it.

using IdentKit, TOML

const OUT = ARGS[1]
results = Dict{String,Any}()

const V = Vector{Float64}
const T2 = NTuple{2,Float64}
const TH = [log(0.45), log(0.17), logit(0.3)]
const U = (0.9, 0.05)
const Y = [3, 5, 8, 12, 18, 25, 33, 41]
f(u) = sir(u, 0.45, 0.17)
q(x) = (x[1] - 1)^2 + 10 * (x[2] + 2)^2

const INFERENCE_TARGETS = [
    ("sir", sir, (T2, Float64, Float64)),
    ("rk4_step", rk4_step, (typeof(f), T2, Float64)),
    ("expected_cases", expected_cases, (V, Int)),
    ("poisson_nll", poisson_nll, (Vector{Int}, V)),
    ("fd_hessian", fd_hessian, (typeof(q), V)),
    ("profile_interval", profile_interval, (V, V, Float64)),
]
inferred = Dict{String,Any}()
for (id, fn, types) in INFERENCE_TARGETS
    rts = Base.return_types(fn, types)
    inferred[id] = isempty(rts) ? "no method" : replace(string(reduce(Union, rts)), "IdentKit." => "")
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

# Fixed means for poisson_nll (not expected_cases(TH, 8): that is a hole,
# and calling it here would stop the whole script on a starter).
const MU = [2.9, 5.2, 8.1, 11.8, 17.6, 24.9, 32.7, 40.6]
allocs = Dict{String,Any}()
allocs["sir"] = measure_allocs(() -> sir(U, 0.45, 0.17))
allocs["rk4_step(sir)"] = measure_allocs(() -> rk4_step(f, U, 0.125))
allocs["expected_cases(8 days, m = 8)"] = measure_allocs(() -> expected_cases(TH, 8))
allocs["poisson_nll(8 days)"] = measure_allocs(() -> poisson_nll(Y, MU))
results["allocations"] = allocs
results["jet"] = Dict{String,Any}("status" => "not used by this project's measurements")

open(OUT, "w") do io
    TOML.print(io, results; sorted = true)
end
