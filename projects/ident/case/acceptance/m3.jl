# Hidden acceptance tests, milestone 3: the study (study.jl). Its functions
# are tested on their definitions; `study()` is tested for every claim id
# the report may quote, for consistency with its own functions, and for
# answers that do not depend on how the search was written.
#
# Tolerances. The study is deterministic, and its fits stop on the
# likelihood to 1e-10 relative, so a correct implementation that searches
# differently (another Nelder-Mead tie rule, another walk) finds the same
# optima to about 1e-5 in the parameters and the same interval ends to
# about 1e-4 relative (measured: a profile walked without warm starts
# gives the reference's interval ends to 1e-8 relative). Bounds on reported numbers are 1e-3 relative where
# they are recomputed, and wide ranges where they are answers; each says
# which.
#
# The case checker includes the student's study/study.jl before this file,
# in the same module.

using Test
using IdentKit
using StableRNGs

const CLAIM_IDS = ["t_full", "t_early", "level", "factor", "n_pop", "n_reported", "r_true", "r0_true", "s_early",
                   "rk4_diff", "n_params", "beta_hat", "beta_lo", "beta_hi", "gamma_hat", "gamma_lo", "gamma_hi",
                   "rho_hat", "rho_lo", "rho_hi", "n_ident_full", "ident_full", "n_ident_early", "ident_early",
                   "n_open_early", "early_beta_lo", "early_beta_hi", "prof_gap", "truth_in_full",
                   "wald_profile_diff", "pearson_full", "pearson_early", "n_cover", "cover_profile", "cover_wald",
                   "wald_gamma_lo_early", "wald_gamma_hi_early", "robust_k", "robust_pearson", "robust_n_ident",
                   "robust_truth_in", "robust_cover", "robust_ident", "robust_holds", "valid_t_max", "valid_level"]

const OUT = study()
rel(a, b) = abs(a - b) / abs(b)

@testset "helpers-on-their-definitions" begin
    # counts: Poisson around the true means from StableRNG(seed); the
    # first draw by inversion, written out here.
    y = counts(2026, 5)
    mu = expected_cases([log(0.45), log(0.17), logit(0.3)], 5)
    u = rand(StableRNG(2026))
    k, p = 0, exp(-mu[1])
    c = p
    while u > c
        k += 1
        p *= mu[1] / k
        c += p
    end
    @test length(y) == 5 && y[1] == k && eltype(y) <: Integer
    @test counts(77, 30) == counts(77, 30) && counts(77, 30) != counts(78, 30)
    # Overdispersed counts are other draws from the same seed (a Gamma
    # factor is drawn before each Poisson draw).
    @test counts(5, 80; k = 5.0) != counts(5, 80)
    # fit: the minimum of the likelihood, from the stated start.
    yy = counts(2026, 80)
    th, fmin = fit(yy)
    @test isapprox(fmin, poisson_nll(yy, expected_cases(th, 80)); rtol = 1e-14)
    @test fmin <= poisson_nll(yy, expected_cases([log(0.45), log(0.17), logit(0.3)], 80))
    # identified: closed and at most a factor of 2 on the natural scale.
    @test identified(1, log(0.3), log(0.55)) && !identified(1, log(0.2), log(0.5))
    @test !identified(2, -Inf, log(0.3)) && !identified(1, log(0.4), Inf)
    # An interval open above for rho maps to 1 on the natural scale; it is
    # still not identified, even though 1 / 0.6 is below 2.
    @test !identified(3, logit(0.6), Inf)
    @test identified(3, logit(0.3), logit(0.5))
    # wald_intervals: theta_i +- 1.96 sqrt((H^-1)_ii) with H the
    # finite-difference Hessian, here inverted independently (LU; the
    # inverse of a well-conditioned 3 x 3 agrees with cofactors to 1e-12
    # relative). The parameters are correlated, so 1 / H_ii would differ
    # by a factor of several.
    C = inv(fd_hessian(nll_of(yy), th))
    w = wald_intervals(yy, th)
    for i in 1:3
        @test isapprox(w[i][1], th[i] - 1.959963984540054 * sqrt(C[i, i]); rtol = 1e-10, atol = 1e-12)
        @test isapprox(w[i][2], th[i] + 1.959963984540054 * sqrt(C[i, i]); rtol = 1e-10, atol = 1e-12)
    end
    # pearson: (y - mu)^2 / mu summed, over length(y) - 3.
    mu80 = expected_cases(th, 80)
    s = 0.0
    for d in 1:80
        s += (yy[d] - mu80[d])^2 / mu80[d]
    end
    @test isapprox(pearson(yy, th), s / 77; rtol = 1e-12)
    # intervals: lo and hi are profile_interval's on the documented grid.
    r = intervals(yy, th, fmin; params = 2:2, npts = 9, half = log(2.0))[1]
    grid = collect(range(th[2] - log(2.0), th[2] + log(2.0); length = 9))
    v = profile(nll_of(yy), th, 2, grid)
    lo, hi = profile_interval(grid, v, min(fmin, minimum(v)))
    @test r.i == 2 && isapprox(r.lo, lo; atol = 1e-6) && isapprox(r.hi, hi; atol = 1e-6)
end

@testset "study-returns-every-claim" begin
    @test OUT isa AbstractDict
    @test all(id -> haskey(OUT, id), CLAIM_IDS)
end

@testset "operating-point-and-data" begin
    @test OUT["t_full"] == 80 && OUT["t_early"] == 12 && OUT["n_pop"] == 10_000 && OUT["n_params"] == 3
    @test isapprox(OUT["level"], 0.95; rtol = 1e-15) && isapprox(OUT["factor"], 2.0; rtol = 1e-15)
    @test OUT["valid_t_max"] == 80 && isapprox(OUT["valid_level"], 0.95; rtol = 1e-15)
    @test isapprox(OUT["robust_k"], 5.0; rtol = 1e-15) && OUT["n_cover"] == 20
    # The data: the total of the stated counts (an integer sum).
    @test OUT["n_reported"] == sum(counts(2026, 80))
    # The scales from the true rates (two roundings).
    @test isapprox(OUT["r_true"], 0.28; rtol = 1e-14) && isapprox(OUT["r0_true"], 0.45 / 0.17; rtol = 1e-14)
    # S at day 12 of the true model, RK4 with 8 steps a day (measured
    # 0.95674; the same operations, so 1e-12).
    let u = (1 - I0, I0)
        for _ in 1:96
            u = rk4_step(w -> sir(w, 0.45, 0.17), u, 1 / 8)
        end
        @test isapprox(OUT["s_early"], u[1]; rtol = 1e-12)
    end
    # The integrator check: 8 against 64 steps a day differ by about
    # 3e-6 cases (RK4: the error falls by 8^4 = 4096 from 8 to 64 steps).
    @test 1e-7 < OUT["rk4_diff"] < 1e-4
end

@testset "the-answer" begin
    # Full window: all three identified, and the estimates within the
    # intervals. The reference's intervals: beta 0.443 to 0.540, gamma
    # 0.159 to 0.273, rho 0.294 to 0.350; the ends are recomputed by the
    # helpers test above, so here only the answer.
    @test OUT["n_ident_full"] == 3 && OUT["ident_full"] == "all"
    for nm in ("beta", "gamma", "rho")
        @test OUT[nm*"_lo"] < OUT[nm*"_hat"] < OUT[nm*"_hi"]
        @test OUT[nm*"_hi"] / OUT[nm*"_lo"] <= 2
    end
    # The estimates near the truth: the 95% intervals are within a factor
    # of 1.7 (gamma) and 1.2 (beta, rho) wide; bounds of a factor 1.5 on
    # each estimate leave room for the noise in this data set.
    @test 0.3 < OUT["beta_hat"] < 0.68 && 0.11 < OUT["gamma_hat"] < 0.26 && 0.2 < OUT["rho_hat"] < 0.45
    # Early window: nothing identified, with open ends (the reference has
    # gamma open below and rho open above: 2).
    @test OUT["n_ident_early"] == 0 && OUT["ident_early"] == "none"
    @test OUT["n_open_early"] >= 1
    @test OUT["early_beta_hi"] / OUT["early_beta_lo"] > 2
end

@testset "verification-numbers" begin
    # The profile through the fit's own optimum reaches the fit's minimum
    # (to the search's tolerance, about 1e-6 absolute at |f| = 9500;
    # measured 0 on the reference). Bound 1e-4.
    @test OUT["prof_gap"] < 1e-4
    # The intervals hold the truth on this data set (3 of 3 on the
    # reference; a correct implementation matches its interval ends to
    # 1e-4 relative, and the closest end, beta's lower, is 1.6% from the
    # truth, so the count cannot move).
    @test OUT["truth_in_full"] == 3
    # Wald against profile in the full window: measured 0.019 on the
    # reference. Bound 10%: far above that, far below the early window's
    # disagreement (a closed Wald interval against an open profile).
    @test 0 <= OUT["wald_profile_diff"] < 0.1
end

@testset "validation-dispersion" begin
    # A Poisson fit to Poisson counts: the Pearson statistic has mean 1 and
    # standard deviation about sqrt(2 / dof) = 0.16 (full) and 0.47 (early).
    # Measured 0.77 and 0.95. Bounds: within 4 sd.
    @test 0.36 < OUT["pearson_full"] < 1.64
    @test OUT["pearson_early"] < 2.9
end

@testset "uncertainty-coverage-and-ridge" begin
    # Twenty independent data sets, each with a 95% interval: the count of
    # intervals holding the truth is Binomial(20, 0.95) if the intervals are
    # calibrated; P(count <= 15) = 0.016. Measured 19 for both kinds.
    # Bound: at least 16.
    @test 16 <= OUT["cover_profile"] <= 20 && 16 <= OUT["cover_wald"] <= 20
    # The bound alone passes one data set fitted twenty times (a count of 0
    # or 20, and on DATA_SEED gamma's interval holds the truth: 20). So the
    # counts are recomputed here over the documented seeds, written out
    # with the student's own fit, intervals and wald_intervals: the same
    # deterministic operations, so the integer counts must match exactly.
    @test sum(counts(1001, 80)) != sum(counts(1002, 80))
    let np = 0, nw = 0
        for s in COVER_SEEDS
            yc = counts(s, T_FULL)
            thc, fc = fit(yc)
            rc = intervals(yc, thc, fc; params = 2:2, npts = COVER_NGRID, half = COVER_HALF)[1]
            np += rc.lo <= log(0.17) <= rc.hi
            wl, wh = wald_intervals(yc, thc)[2]
            nw += wl <= log(0.17) <= wh
        end
        @test OUT["cover_profile"] == np && OUT["cover_wald"] == nw
    end
    # The early-window Wald interval for gamma is finite (the Hessian
    # exists at the fit) while the profile is open: measured 0.55 to
    # 1.58, excluding the true 0.17. Bound: finite and positive, upper end above the lower.
    @test 0 < OUT["wald_gamma_lo_early"] < OUT["wald_gamma_hi_early"] < Inf
end

@testset "robustness-overdispersion" begin
    # Gamma-Poisson counts with shape 5: variance mu + mu^2 / 5, which at
    # the peak (mu about 170) is 35 times the Poisson variance. The Pearson
    # statistic of the Poisson fit is far above 1 (measured 6.0; bound 3).
    @test OUT["robust_pearson"] > 3
    # The intervals are too narrow for this noise: they lose coverage.
    # Measured 7 of 20 against 19 with Poisson counts. Bound: at least 5
    # fewer than with Poisson counts.
    @test OUT["robust_cover"] <= OUT["cover_profile"] - 5
    @test OUT["robust_truth_in"] < 3
    # The verdict and holds/fails follow from the counts.
    words = Dict(3 => "all", 0 => "none")
    @test OUT["robust_ident"] == get(words, OUT["robust_n_ident"], "some")
    @test OUT["robust_holds"] == (OUT["robust_ident"] == OUT["ident_full"] ? "holds" : "fails")
end
