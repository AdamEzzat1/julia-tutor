# Hidden acceptance tests, milestone 2: the study (study.jl). `study()` is
# tested for every claim id the report may quote, and each claim is
# recomputed here by independent code from its definition in study()'s
# docstring: iterations from the package's solvers, operations from this
# file's own copy of the cost model.
#
# Tolerances. Iteration counts are exact: over every solve the study makes,
# the closest stopping decision is 2.9e-3 (relative) from the threshold
# (measured on the reference), while a correct solver that rounds in
# another order moves the residual by about 1e-12 relative. So operation
# counts, crossovers and the words built from them are exact too. Floats
# computed from solutions (errors, ratios) are compared at 1e-6 relative:
# their solver-rounding differences are below 1e-9 relative. The Cholesky
# residual is rounding only, so it is bounded, not compared.
#
# The case checker includes the student's study/study.jl before this file,
# in the same module.

using Test
using PoissonKit

const CLAIM_IDS = ["n_min", "n_max", "n_grids", "unknowns_max", "target", "tol_factor", "n_rhs", "flops_chol_max",
                   "flops_cg_max", "flops_pcg_max", "mem_chol_mb", "mem_pcg_mb", "disc_const", "disc_order",
                   "chol_resid", "ratio_worst", "ratio_loose", "its_sine", "best_min", "best_max", "cross_cg_chol",
                   "its_cg_min", "its_pcg_min", "its_cg_max", "its_pcg_max", "slope_chol", "slope_cg", "slope_pcg",
                   "speedup_max", "its_slope_cg", "its_slope_pcg", "its_gs_max", "robust_flops_chol_max",
                   "robust_flops_pcg_max", "cross_pcg_chol", "robust_cross", "robust_best_max", "robust_holds",
                   "kstar_max", "valid_n_max"]

const OUT = study()

# ---- independent recomputation ------------------------------------------------------------------
const acc_G = [15, 31, 63, 127, 255]
const acc_FG = [63, 127, 255]
const acc_PAIRS = [(a, b) for a in 1:4 for b in 2:6]
acc_hh(N) = 1.0 / (N + 1)
acc_w_opt(N) = 2 / (1 + sin(pi * acc_hh(N)))
function acc_chol_ops(N)                       # sqrt, m divisions, m (m + 1) / 2 updates of 2 ops
    n = N * N
    return sum(1 + min(N, n - k) + min(N, n - k) * (min(N, n - k) + 1) for k in 1:n)
end
acc_solve_ops(N) = sum(2 + 4 * min(N, N * N - k) for k in 1:N*N)
acc_cg_ops(N, its) = N^2 * (11 + 16its)
acc_pcg_ops(N, its) = N^2 * (24 + 29its)
acc_mdiff(a, b) = maximum(abs(a[k] - b[k]) for k in eachindex(a, b))
function acc_slope(xs, ys)
    lx, ly = log.(Float64.(xs)), log.(Float64.(ys))
    mx, my = sum(lx) / length(lx), sum(ly) / length(ly)
    return sum((lx .- mx) .* (ly .- my)) / sum((lx .- mx) .^ 2)
end
acc_cholsol(N, f) = band_solve!(zeros(N * N), band_cholesky!(laplacian_band(N)), f)
function acc_iter(method, N, f; factor = 0.1, w = acc_w_opt(N))
    x = zeros(N * N)
    A!(y, v) = apply_laplacian!(y, v, N)
    M!(z, r) = ssor_apply!(z, r, N, w)
    its = method == :cg ? cg!(x, A!, f; tol = factor * acc_hh(N)^2) : pcg!(x, A!, M!, f; tol = factor * acc_hh(N)^2)
    return x, its
end
function acc_poly_rhs(N, a, b)
    h = acc_hh(N)
    f = zeros(N * N)
    for j in 1:N, i in 1:N
        x, y = i * h, j * h
        gx, gy = x^a * (1 - x), y^b * (1 - y)
        gxx = a * (a - 1) * x^(a - 2) * (1 - x) - 2a * x^(a - 1)
        gyy = b * (b - 1) * y^(b - 2) * (1 - y) - 2b * y^(b - 1)
        f[i+(j-1)*N] = -(gxx * gy + gx * gyy)
    end
    return f
end
const acc_ROWS = map(acc_G) do N
    f = mms_rhs(N)
    ud = acc_cholsol(N, f)
    disc = acc_mdiff(ud, mms_exact(N))
    xc, ic = acc_iter(:cg, N, f)
    xp, ip = acc_iter(:pcg, N, f)
    ops = (chol = acc_chol_ops(N) + acc_solve_ops(N), cg = acc_cg_ops(N, ic), pcg = acc_pcg_ops(N, ip))
    (N = N, disc = disc, ic = ic, ip = ip, rc = acc_mdiff(xc, ud) / disc, rp = acc_mdiff(xp, ud) / disc, ops = ops)
end
const acc_MANY = map(acc_G) do N
    (chol = acc_chol_ops(N) + 20 * acc_solve_ops(N), pcg = sum(acc_pcg_ops(N, acc_iter(:pcg, N, acc_poly_rhs(N, a, b))[2]) for (a, b) in acc_PAIRS))
end
acc_firstN(pred) = (i = findfirst(pred, 1:length(acc_G)); i === nothing ? -1 : acc_G[i])
acc_best(o) = o.chol <= min(o.cg, o.pcg) ? "chol" : o.cg <= o.pcg ? "cg" : "pcg"
acc_close(k, v) = isapprox(OUT[k], v; rtol = 1e-6)

@testset "study-returns-every-claim" begin
    @test OUT isa Dict{String,Any}
    @test [k for k in CLAIM_IDS if !haskey(OUT, k)] == String[]
end

@testset "operating-point-and-cost-model" begin
    # The operating point and the cost model are given: unchanged.
    @test isequal(GRIDS, acc_G) && isequal(FIT_GRIDS, acc_FG) && isequal(TARGET, 0.1) && isequal(TOL_FACTOR, 0.1)
    @test isequal(LOOSE_FACTOR, 1.0) && N_RHS == 20 && isequal(RHS_PAIRS, acc_PAIRS)
    @test (FLOPS_CG_SETUP, FLOPS_CG_ITER, FLOPS_PCG_SETUP, FLOPS_PCG_ITER) == (11, 16, 24, 29)
    @test all(flops_cholesky(N) == acc_chol_ops(N) && flops_band_solve(N) == acc_solve_ops(N) for N in (3, 15, 31))
    @test OUT["n_min"] == 15 && OUT["n_max"] == 255 && OUT["n_grids"] == 5 && OUT["unknowns_max"] == 65025
    @test isequal(OUT["target"], 0.1) && isequal(OUT["tol_factor"], 0.1) && OUT["n_rhs"] == 20
    @test OUT["valid_n_max"] == 255
    # Scales at the finest grid: operations exact, memory from the formula.
    r = acc_ROWS[end]
    @test OUT["flops_chol_max"] == r.ops.chol && OUT["flops_cg_max"] == r.ops.cg && OUT["flops_pcg_max"] == r.ops.pcg
    @test acc_close("mem_chol_mb", 8 * (256 * 255^2 + 2 * 255^2) / 1e6) && acc_close("mem_pcg_mb", 8 * 6 * 255^2 / 1e6)
end

@testset "the-answer" begin
    r1, rN = acc_ROWS[1], acc_ROWS[end]
    @test OUT["its_cg_min"] == r1.ic && OUT["its_pcg_min"] == r1.ip
    @test OUT["its_cg_max"] == rN.ic && OUT["its_pcg_max"] == rN.ip
    @test OUT["best_min"] == acc_best(r1.ops) && OUT["best_max"] == acc_best(rN.ops)
    @test OUT["cross_cg_chol"] == acc_firstN(i -> acc_ROWS[i].ops.cg < acc_ROWS[i].ops.chol)
    fr = filter(r -> r.N in acc_FG, acc_ROWS)
    @test acc_close("slope_chol", acc_slope(acc_FG, [r.ops.chol for r in fr]))
    @test acc_close("slope_cg", acc_slope(acc_FG, [r.ops.cg for r in fr]))
    @test acc_close("slope_pcg", acc_slope(acc_FG, [r.ops.pcg for r in fr]))
    @test acc_close("speedup_max", rN.ops.chol / rN.ops.pcg)
end

@testset "verification-numbers" begin
    @test acc_close("disc_const", acc_ROWS[end].disc / acc_hh(255)^2)
    @test acc_close("disc_order", acc_slope([acc_hh(N) for N in acc_G], [r.disc for r in acc_ROWS]))
    # The Cholesky residual is rounding only. Cholesky is backward stable:
    # the residual is at most about (p + 1) eps |A| |x|, and |A| |x| / |f|
    # is at most cond(A) = cot^2(pi h / 2) = 26 560 at N = 255, so
    # 256 * eps * 26 560 = 1.5e-9 relative. Measured 2.6e-11; bound 1e-8.
    # It must be positive (computed, not assumed).
    @test 0 < OUT["chol_resid"] < 1e-8
    @test acc_close("ratio_worst", maximum(max(r.rc, r.rp) for r in acc_ROWS)) && OUT["ratio_worst"] <= 0.1
    f = mms_rhs(15)
    ud = acc_cholsol(15, f)
    loose = maximum(acc_mdiff(acc_iter(m, 15, f; factor = 1.0)[1], ud) for m in (:cg, :pcg)) / acc_ROWS[1].disc
    @test acc_close("ratio_loose", loose) && OUT["ratio_loose"] > 0.1
    @test OUT["its_sine"] == cg!(zeros(225), (y, v) -> apply_laplacian!(y, v, 15), sine_rhs(15); tol = 1e-8)
end

@testset "validation-iterations" begin
    fr = filter(r -> r.N in acc_FG, acc_ROWS)
    @test acc_close("its_slope_cg", acc_slope(acc_FG, [r.ic for r in fr]))
    @test acc_close("its_slope_pcg", acc_slope(acc_FG, [r.ip for r in fr]))
    @test OUT["its_gs_max"] == acc_iter(:pcg, 255, mms_rhs(255); w = 1.0)[2]
end

@testset "robustness-many-right-hand-sides" begin
    @test OUT["robust_flops_chol_max"] == acc_MANY[end].chol && OUT["robust_flops_pcg_max"] == acc_MANY[end].pcg
    single = acc_firstN(i -> acc_ROWS[i].ops.pcg < acc_ROWS[i].ops.chol)
    many = acc_firstN(i -> acc_MANY[i].pcg < acc_MANY[i].chol)
    @test OUT["cross_pcg_chol"] == single && OUT["robust_cross"] == many
    @test OUT["robust_best_max"] == (acc_MANY[end].pcg < acc_MANY[end].chol ? "pcg" : "chol")
    @test OUT["robust_holds"] == (many == single ? "holds" : "fails")
    @test acc_close("kstar_max", acc_chol_ops(255) / (acc_pcg_ops(255, acc_ROWS[end].ip) - acc_solve_ops(255)))
end
