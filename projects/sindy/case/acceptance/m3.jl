# Hidden acceptance tests, milestone 3: the study (study.jl). Its functions
# are tested on their definitions; `study()` is tested for every claim id
# the report may quote, for consistency with its own functions, and for
# answers that do not depend on how the regression was written.
#
# Tolerances. The answers are counts of supports, decided by comparing
# coefficients with the threshold 0.5. A correct implementation whose QR
# rounds differently moves coefficients by about cond * eps (1e-11 to 1e-9
# here), so a count can change only if a decision lies that close to the
# threshold. Measured on the reference, over every thresholding decision of
# every fit: degree 2 at least 2.4e-4 from it (central differences), 3.6e-3
# (Savitzky-Golay) and 4.9e-3 (clean library), so the degree-2 counts and
# cliffs are tested exactly. Degree 3 with central differences has a
# decision 3.2e-7 from the threshold, so its counts are not pinned: the
# robustness numbers are tested for range and consistency only.
#
# The case checker includes the student's study/study.jl before this file,
# in the same module.

using Test
using SindyKit
using StableRNGs

const CLAIM_IDS = ["n_samples", "dt", "t_end", "lambda", "w", "n_seeds", "recover_min", "n_candidates", "n_terms_true",
                   "sd_dx", "fd_noise_x", "sg_noise_x", "rk4_diff", "cliff_fd", "cliff_sg", "choice", "fdr_fd_mid",
                   "fdr_sg_mid", "fdr_fd_hi", "fdr_sg_hi", "exact_coef_err", "fd_coef_err", "y_coef_fd", "cliff_clean",
                   "w_mid", "y_coef_mid", "w_wide", "wide_fn", "valid_coef_err", "valid_time", "rec_fd_next",
                   "rec_sg_next", "robust_degree", "robust_candidates", "robust_cliff_fd", "robust_cliff_sg",
                   "robust_choice", "robust_fdr_fd", "robust_holds", "valid_noise_max", "valid_dt"]

const OUT = study()

@testset "helpers-on-their-definitions" begin
    X = noisy(0.02, 4)
    # derivative: central differences at ROWS; the Savitzky-Golay slope at
    # the same samples, written out for three rows (the same sums: 1e-12
    # relative of the window's absolute sum).
    @test isequal(derivative(X, :fd), central_diff(X, H)[ROWS, :])
    Dsg = derivative(X, :sg)
    @test size(Dsg) == (length(ROWS), 3)
    den = 0.0
    for k in -W:W
        den += k^2
    end
    for (r, j) in ((1, 1), (500, 2), (length(ROWS), 3))
        i = ROWS[r]
        s, a = 0.0, 0.0
        for k in -W:W
            s += k * X[i+k, j]
            a += abs(k * X[i+k, j])
        end
        @test abs(Dsg[r, j] - s / (H * den)) <= 1e-12 * a / (H * den)
    end
    # fit: STLSQ on the noisy library, or the clean one when asked.
    @test isequal(fit(X, :fd), stlsq(library(X[ROWS, :]), derivative(X, :fd), LAMBDA))
    @test isequal(fit(X, :sg; clean_library = true), stlsq(library(X0[ROWS, :]), derivative(X, :sg), LAMBDA))
    # cliff: the levels in order, stopping at the first that fails.
    mk(e, r) = (eta = e, recovered = r, tp = 0, fp = 0, fn = 0)
    @test isequal(cliff([mk(0.0, 10), mk(0.01, 9), mk(0.02, 3), mk(0.03, 10)]), 0.01)
    @test isequal(cliff([mk(0.0, 8), mk(0.01, 10)]), -1.0)
    @test isequal(cliff([mk(0.0, 10), mk(0.1, 10)]), 0.1)
    # fdr: false over all reported terms; nothing reported is 0.
    @test isapprox(fdr((eta = 0.0, recovered = 0, tp = 60, fp = 20, fn = 10)), 0.25; rtol = 1e-15)
    @test iszero(fdr((eta = 0.0, recovered = 0, tp = 0, fp = 0, fn = 70)))
    # choice: the higher cliff, or a tie.
    @test choice(0.02, 0.01) == "fd" && choice(0.01, 0.02) == "sg" && choice(0.02, 0.02) == "tie"
    # valid_time: the true coefficients follow the truth over the whole span
    # (model_rhs and lorenz differ by roundings of size 1e-13, grown by
    # chaos at about exp(0.9 t), still below 1e-8 at t = 10, far from 0.1
    # times a standard deviation of 7); a perturbed model leaves it at the
    # first step where some state is off by VALID_TOL * SD[j], written out.
    T = true_coefficients(P_TRUE)
    @test isequal(valid_time(T), T_END)
    Tp = copy(T)
    Tp[2, 1] += 0.05
    let u = U0, v = U0, t = T_END
        for s in 1:NSTEPS
            u = rk4_step(w -> lorenz(w, P_TRUE), u, H)
            v = rk4_step(w -> model_rhs(w, Tp), v, H)
            if any(abs(u[j] - v[j]) > VALID_TOL * SD[j] for j in 1:3)
                t = s * H
                break
            end
        end
        @test isapprox(valid_time(Tp), t; rtol = 1e-12) && t < T_END
    end
end

@testset "study-returns-every-claim" begin
    @test OUT isa AbstractDict
    @test all(id -> haskey(OUT, id), CLAIM_IDS)
end

@testset "operating-point-and-scales" begin
    @test OUT["n_samples"] == 9901 && OUT["n_seeds"] == 10 && OUT["recover_min"] == 9 && OUT["w"] == 10
    @test OUT["n_candidates"] == 30 && OUT["n_terms_true"] == 7
    @test isapprox(OUT["dt"], 0.001; rtol = 1e-15) && isapprox(OUT["t_end"], 10.0; rtol = 1e-15)
    @test isapprox(OUT["lambda"], 0.5; rtol = 1e-15)
    @test isapprox(OUT["valid_noise_max"], 0.3; rtol = 1e-15) && isapprox(OUT["valid_dt"], 0.001; rtol = 1e-15)
    # The central difference's noise: independent noise of standard
    # deviation 0.01 SD[1] at two samples, over 2 H, gives 0.01 SD[1] /
    # (sqrt(2) H) = 52.4. The sample standard deviation over 9901 samples is
    # within about 1 / sqrt(2 * 9901) = 0.7% of it, and the stencil's
    # truncation error (H^2 / 6 times x''' of order 1e4: 2e-3) is
    # negligible. Measured 52.02. Bound 3%.
    pred = 0.01 * SD[1] / (sqrt(2) * H)
    @test abs(OUT["fd_noise_x"] / pred - 1) < 0.03
    # Savitzky-Golay's noise is sqrt(2 / sum k^2) = sqrt(2 / 770) of that
    # (0.051), plus a small bias from the window. Measured ratio 0.0512.
    # Bound 10%.
    @test abs(OUT["sg_noise_x"] / OUT["fd_noise_x"] / sqrt(2 / 770) - 1) < 0.1
    # sd_dx recomputed: the same loops (1e-12 relative).
    @test isapprox(OUT["sd_dx"], colstd(derivative(X0, :exact)[:, 1]); rtol = 1e-12)
    # The data's integrator: halving the step changes the states by much
    # less than the smallest noise (1% of a standard deviation, 0.07).
    # Measured 9.8e-5 (chaos amplifies RK4's local error over t = 10).
    @test 0 < OUT["rk4_diff"] < 1e-3
end

@testset "the-answer" begin
    # The cliffs and the choice: tested exactly (see the header for why the
    # counts cannot move with rounding). The reference: 0.02 and 0.02, tie.
    @test isequal(OUT["cliff_fd"], 0.02) && isequal(OUT["cliff_sg"], 0.02) && OUT["choice"] == "tie"
    # Just past the cliff, 3 of 10 each (exact, as above).
    @test OUT["rec_fd_next"] == 3 && OUT["rec_sg_next"] == 3
    # The count at 0.03 recomputed here over the ten documented patterns with
    # the student's own fit and support_metrics: a sweep that reused one
    # pattern would give 0 or 10.
    let rec = 0
        for s in SEEDS
            m = support_metrics(fit(noisy(0.03, s), :fd), true_coefficients(P_TRUE))
            rec += (m.fp == 0) & (m.fn == 0)
        end
        @test OUT["rec_fd_next"] == rec
    end
    # The false-discovery rates past the cliff: ratios of the exact counts
    # (measured 0.21 and 0.15 at 10%, 0.55 and 0.29 at 30%). Smoothing
    # lowers them at 30%.
    @test isapprox(OUT["fdr_fd_mid"], 32 / 150; rtol = 1e-12) && isapprox(OUT["fdr_sg_mid"], 11 / 71; rtol = 1e-12)
    @test isapprox(OUT["fdr_fd_hi"], 70 / 127; rtol = 1e-12) && isapprox(OUT["fdr_sg_hi"], 29 / 99; rtol = 1e-12)
end

@testset "verification-numbers" begin
    # Exact derivatives: the true coefficients to least-squares rounding
    # (condition of the degree-2 library about 1e4: 1e-11; measured 1.7e-13).
    # Bound 1e-9.
    @test OUT["exact_coef_err"] < 1e-9
    # Central differences without noise: the stencil's O(H^2) error biases
    # every coefficient a little (measured 2.0e-3; y's coefficient -0.9996).
    @test 1e-5 < OUT["fd_coef_err"] < 1e-2 && -1.01 < OUT["y_coef_fd"] < -0.99
end

@testset "validation-mechanism-and-window" begin
    # A clean library moves the cliff (measured 0.05 against 0.02); exact,
    # as above.
    @test isequal(OUT["cliff_clean"], 0.05) && OUT["cliff_clean"] > OUT["cliff_fd"]
    # The window erodes the smallest coefficient: -0.79 at w = 30 (measured)
    # and lost at w = 40. Bounds: shrunk by more than 10% but kept.
    @test OUT["w_mid"] == 30 && OUT["w_wide"] == 40 && OUT["wide_fn"] == 1
    @test -0.9 < OUT["y_coef_mid"] < -0.5
    # The model recovered at 1%: coefficient error measured 0.050, and its
    # simulation stays within 10% of a standard deviation for 1.844 time
    # units. Chaos (largest Lyapunov exponent about 0.9) makes that horizon
    # logarithmic in the error: bounds 0.5 to 10.
    @test 0.01 < OUT["valid_coef_err"] < 0.2 && 0.5 < OUT["valid_time"] < 10
end

@testset "robustness-degree-three" begin
    # Range and consistency only (see the header): the reference has 0.0 and
    # 0.01, so sg, which fails the degree-2 tie.
    @test OUT["robust_degree"] == 3 && OUT["robust_candidates"] == 60
    @test OUT["robust_cliff_fd"] in (-1.0, 0.0, 0.01, 0.02) && OUT["robust_cliff_sg"] in (-1.0, 0.0, 0.01, 0.02)
    @test OUT["robust_choice"] == choice(OUT["robust_cliff_fd"], OUT["robust_cliff_sg"])
    @test OUT["robust_holds"] == (OUT["robust_choice"] == OUT["choice"] ? "holds" : "fails")
    # More candidates, more false discoveries at 3%: measured 0.10 against
    # 0.0 with degree 2.
    @test 0 < OUT["robust_fdr_fd"] < 0.5
end
