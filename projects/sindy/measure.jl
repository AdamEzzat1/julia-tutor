# Measurements for the sindy project (run in a fresh process by `tutor explain`).
# Usage: julia --project=<pkgdir> measure.jl <out.toml> [--jet]
#
# Measured, not guessed (invariant 8):
# * inferred return types of the hole functions at the argument types the
#   study calls them with (Base.return_types);
# * allocation counts of one call after a warm-up call (first-call
#   compilation excluded), single-threaded. The states are 3-tuples, so the
#   right-hand side and one RK4 step allocate nothing in the reference; a
#   version that builds vectors shows a count above zero. central_diff
#   returns one matrix; library also builds the term list (its count is in
#   measure_baseline.toml). A version that builds each column or row as
#   its own array shows a count that grows with the size.
# The benchmark inputs are fixed here, not built by the student's code.
# JET is not used by this project's measurements (`--jet` is accepted and
# ignored), so the report says so instead of running it.

using SindyKit, TOML

const OUT = ARGS[1]
results = Dict{String,Any}()

const P = (10.0, 28.0, 8 / 3)
const T3 = NTuple{3,Float64}
const M = Matrix{Float64}
const U = (1.0, 2.0, 20.0)
f(u) = lorenz(u, P)
const X = [sin(0.1 * i + j) for i in 1:50, j in 1:3]

const INFERENCE_TARGETS = [
    ("lorenz", lorenz, (T3, typeof(P))),
    ("rk4_step", rk4_step, (typeof(f), T3, Float64)),
    ("library", library, (M,)),
    ("central_diff", central_diff, (M, Float64)),
    ("sg_diff", sg_diff, (M, Float64)),
    ("qr_lstsq", qr_lstsq, (M, Vector{Float64})),
    ("stlsq", stlsq, (M, M, Float64)),
    ("support_metrics", support_metrics, (M, M)),
]
inferred = Dict{String,Any}()
for (id, fn, types) in INFERENCE_TARGETS
    rts = Base.return_types(fn, types)
    inferred[id] = isempty(rts) ? "no method" : replace(string(reduce(Union, rts)), "SindyKit." => "")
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

allocs = Dict{String,Any}()
allocs["lorenz"] = measure_allocs(() -> lorenz(U, P))
allocs["rk4_step(lorenz)"] = measure_allocs(() -> rk4_step(f, U, 0.001))
allocs["library(50 x 3, degree 2)"] = measure_allocs(() -> library(X))
allocs["central_diff(50 x 3)"] = measure_allocs(() -> central_diff(X, 0.1))
results["allocations"] = allocs
results["jet"] = Dict{String,Any}("status" => "not used by this project's measurements")

open(OUT, "w") do io
    TOML.print(io, results; sorted = true)
end
