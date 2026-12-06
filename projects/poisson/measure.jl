# Measurements for the poisson project (run in a fresh process by `tutor explain`).
# Usage: julia --project=<pkgdir> measure.jl <out.toml> [--jet]
#
# Measured, not guessed (invariant 8):
# * inferred return types of the hole functions at the argument types the
#   study calls them with (Base.return_types);
# * allocation counts of one call after a warm-up call (first-call
#   compilation excluded), single-threaded. The operator, the factorization,
#   the triangular solves and the SSOR sweeps work in place, so the
#   reference allocates nothing in them; cg! and pcg! allocate their work
#   vectors once per call (counts in measure_baseline.toml). A version that
#   allocates inside the iteration shows a count that grows with the number
#   of iterations.
# The benchmark inputs are fixed here, not built by the student's code (the
# right-hand side and the band come from non-hole functions).
# JET is not used by this project's measurements (`--jet` is accepted and
# ignored), so the report says so instead of running it.

using PoissonKit, TOML

const OUT = ARGS[1]
results = Dict{String,Any}()

const NM = 31
const V = Vector{Float64}
const F = mms_rhs(NM)
const B0 = laplacian_band(NM)
const BW = copy(B0)
const LF = copy(B0)                      # a factor, filled below if band_cholesky! works
const X = zeros(NM * NM)
const Y = zeros(NM * NM)
const Z = zeros(NM * NM)
const OMEGA = 2 / (1 + sin(pi * grid_h(NM)))
opA!(y, v) = apply_laplacian!(y, v, NM)
opM!(z, r) = ssor_apply!(z, r, NM, OMEGA)
# tol is a required keyword: inferred without it, the call always throws
# (Union{}), so the solvers are inferred through calls that pass it.
cg_tol!(x, A, b) = cg!(x, A, b; tol = 1e-6)
pcg_tol!(x, A, M, b) = pcg!(x, A, M, b; tol = 1e-6)

const INFERENCE_TARGETS = [
    ("apply_laplacian", apply_laplacian!, (V, V, Int)),
    ("band_cholesky", band_cholesky!, (Matrix{Float64},)),
    ("band_solve", band_solve!, (V, Matrix{Float64}, V)),
    ("cg", cg_tol!, (V, typeof(opA!), V)),
    ("ssor_apply", ssor_apply!, (V, V, Int, Float64)),
    ("pcg", pcg_tol!, (V, typeof(opA!), typeof(opM!), V)),
]
inferred = Dict{String,Any}()
for (id, fn, types) in INFERENCE_TARGETS
    rts = Base.return_types(fn, types)
    inferred[id] = isempty(rts) ? "no method" : replace(string(reduce(Union, rts)), "PoissonKit." => "")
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

try
    band_cholesky!(LF)
catch
end
allocs = Dict{String,Any}()
allocs["apply_laplacian!(N = 31)"] = measure_allocs(() -> apply_laplacian!(Y, F, NM))
allocs["band_cholesky!(N = 31)"] = measure_allocs(() -> band_cholesky!(copyto!(BW, B0)))
allocs["band_solve!(N = 31)"] = measure_allocs(() -> band_solve!(X, LF, F))
allocs["ssor_apply!(N = 31)"] = measure_allocs(() -> ssor_apply!(Z, F, NM, OMEGA))
allocs["cg!(N = 31, tol 1e-6)"] = measure_allocs(() -> cg!(fill!(X, 0.0), opA!, F; tol = 1e-6))
allocs["pcg!(N = 31, SSOR, tol 1e-6)"] = measure_allocs(() -> pcg!(fill!(X, 0.0), opA!, opM!, F; tol = 1e-6))
results["allocations"] = allocs
results["jet"] = Dict{String,Any}("status" => "not used by this project's measurements")

open(OUT, "w") do io
    TOML.print(io, results; sorted = true)
end
