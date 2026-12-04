# Hidden acceptance tests, milestone 3: the study (study.jl). Its functions
# are tested on their definitions; `study()` is tested for every claim id
# the report may quote, for consistency with its own functions, and for
# answers that do not depend on how the training was written.
#
# Calibrated bounds. Training is chaotic: a correct implementation that
# rounds differently (a matrix network, another summation order) ends in
# other minima for some starts. The bounds on counts and medians below were
# calibrated on the reference with its initial weights moved by -4 to +8
# units in the last place (13 runs, each the full study's comparisons);
# each bound states the range seen and its margin. Every bound on a count
# is at least 2 beyond the range seen. 13 variants are not a failure rate:
# the chance that a correct study lands outside a bound is unmeasured.
#
# The case checker includes the student's study/study.jl before this file,
# in the same module.

using Test
using UdeKit
using StableRNGs

const CLAIM_IDS = ["n_seeds", "t_train", "t_test", "noise_level", "noise_floor", "n_weights", "n_obs", "ref_diff",
                   "rk4_err", "wins", "med_ude", "med_node", "err_ratio", "choice", "p_ude", "grad_err", "lf_ude_min",
                   "lf_ude_max", "lf_node_min", "lf_node_max", "more_iters", "wins_more", "term_err", "short_t",
                   "short_wins", "short_med_ude", "short_med_node", "short_term_err", "wins_jitter", "choice_jitter",
                   "robust_factor", "robust_wins", "robust_ratio", "robust_p_ude", "robust_choice", "robust_holds",
                   "valid_t_max", "valid_noise"]

const OUT = study()

@testset "helpers-on-their-definitions" begin
    # The data generator: RK4 on the true system with H_REF, every 0.25.
    X = truth_states(1.0)
    us = trajectory(u -> lotka_volterra(u, LV(1.3, 0.9, 0.8, 1.8)), (3.0, 1.0), 0.001, 1000)
    @test size(X) == (2, 5) && X[:, 1] == [3.0, 1.0]
    @test isapprox(X[:, 5], [us[1001]...]; rtol = 1e-14)
    # The models: the UDE knows the true alpha and gamma.
    m = model(:ude)
    @test m isa UDE && m.alpha == 1.3 && m.gamma == 1.8
    @test model(:node) isa NeuralODE
    # test_error is the relative RMS over the test window only: an error
    # put on the training columns does not count; a constant error d on
    # every test entry gives d / mean (rounding: 1e-14).
    Xt = truth_states(T_TEST)
    P = copy(Xt)
    P[:, 1:nobs(T_TRAIN)] .+= 100.0
    @test iszero(test_error(P, Xt))
    P = copy(Xt)
    cols = (nobs(T_TRAIN)+1):nobs(T_TEST)
    P[:, cols] .+= 0.1
    @test isapprox(test_error(P, Xt), 0.1 / (sum(Xt[:, cols]) / length(Xt[:, cols])); rtol = 1e-14)
    # The sign test, exactly: P(X >= 13) for Binomial(16, 1/2) is
    # (560 + 120 + 16 + 1) / 65536; the two tails overlap at the count.
    pu, pn = sign_test(13, 16)
    @test isapprox(pu, 697 / 65536; rtol = 1e-14)
    @test isapprox(pn, 1 - (697 - 560) / 65536; rtol = 1e-14)
    @test isapprox(sum(sign_test(8, 16)), 1 + binomial(16, 8) / 65536; rtol = 1e-14)
    # The verdict at level 0.05: 12 of 16 is enough (p = 0.038), 11 is not
    # (p = 0.105); symmetric for the neural ODE.
    @test verdict(16, 16) == "ude" && verdict(12, 16) == "ude" && verdict(11, 16) == "neither"
    @test verdict(8, 16) == "neither" && verdict(5, 16) == "neither" && verdict(4, 16) == "node"
    @test verdict(0, 16) == "node"
    # term_error: a zero network misses the whole term (ratio 1, exact up
    # to a division of equal numbers); the exact term would need a network
    # that computes x y, so instead check scaling: it is relative.
    Xs = truth_states(1.0)
    @test isapprox(term_error(zeros(NWEIGHTS), Xs), 1.0; rtol = 1e-15)
    # gradient_check on a model at random weights: small (it is the
    # learner's own gradient against central differences; the reference
    # gives 1e-9).
    w = 0.3 .* randn(StableRNG(3), NWEIGHTS)
    @test gradient_check(model(:node), w, X) < 1e-6
    # train: Adam then BFGS from a start; its loss is the loss of its weights.
    data = noisy_data(truth_states(T_TRAIN), NOISE)
    wt, Lt = train(model(:node), init_weights(StableRNG(1)), data)
    @test Lt == loss_and_gradient(model(:node), wt, data, H, EVERY)[1]
    @test Lt < loss_and_gradient(model(:node), init_weights(StableRNG(1)), data, H, EVERY)[1] / 100
end

@testset "study-returns-every-claim" begin
    @test OUT isa AbstractDict
    @test all(id -> haskey(OUT, id), CLAIM_IDS)
end

@testset "operating-point-and-data" begin
    @test OUT["n_seeds"] == 16 && OUT["t_train"] == 3.0 && OUT["t_test"] == 6.0 && OUT["noise_level"] == 0.005
    @test OUT["n_weights"] == 57 && OUT["n_obs"] == 26
    @test OUT["valid_t_max"] == 6.0 && OUT["valid_noise"] == 0.005
    @test OUT["more_iters"] == 500 && OUT["short_t"] == 2.0 && OUT["robust_factor"] == 4.0
    # The noise floor by its definition, written independently: the mean
    # squared noise actually drawn (same draws, other summation order:
    # 1e-12 relative).
    Xtr = truth_states(T_TRAIN)
    m = [sum(Xtr[1, :]), sum(Xtr[2, :])] ./ size(Xtr, 2)
    noise = 0.005 .* m .* randn(StableRNG(1111), size(Xtr))
    @test isapprox(OUT["noise_floor"], sum(abs2, noise) / length(noise); rtol = 1e-12)
    # And it is near its expectation 0.005^2 (m1^2 + m2^2) / 2: 26 squared
    # normals have a relative standard deviation of sqrt(2/26) = 0.28, so
    # a factor of 3 either way is a 4-sd margin.
    expect = 0.005^2 * (m[1]^2 + m[2]^2) / 2
    @test expect / 3 < OUT["noise_floor"] < 3 * expect
    # The reference is converged far below the noise (measured 4.1e-13),
    # and the models' integrator error is far below it too (measured 2.8e-6
    # against noise of about 1e-2).
    @test OUT["ref_diff"] < 1e-9
    @test 1e-7 < OUT["rk4_err"] < 1e-4
end

@testset "the-comparison-recomputed" begin
    # The reported numbers follow from compare's rows (the same function,
    # the same inputs: exactly equal).
    X = truth_states(T_TEST)
    Xtr = X[:, 1:nobs(T_TRAIN)]
    rows = compare(noisy_data(Xtr, NOISE), X)
    @test length(rows) == 16
    w = count(r -> r.eu < r.en, rows)
    @test OUT["wins"] == w
    @test OUT["med_ude"] == median_of([r.eu for r in rows])
    @test OUT["med_node"] == median_of([r.en for r in rows])
    @test OUT["err_ratio"] == median_of([r.en / r.eu for r in rows])
    @test OUT["choice"] == verdict(w, 16)
    @test OUT["p_ude"] == sign_test(w, 16)[1]
    # Moved starts: the jitter is applied, and the verdict follows the count.
    jit = compare(noisy_data(Xtr, NOISE), X; jitter = 1)
    @test OUT["wins_jitter"] == count(r -> r.eu < r.en, jit)
    @test OUT["choice_jitter"] == verdict(OUT["wins_jitter"], 16)
    @test any(i -> jit[i].eu != rows[i].eu, 1:16)
end

@testset "the-answer" begin
    # Calibrated (see the top): wins 12 to 14 over 13 rounding-level
    # variants; bound >= 10. The median ratio 2.9 to 5.0; bound > 1.5. The
    # UDE's largest loss over the floor 0.47 to 0.56; bound < 1. The
    # neural ODE's smallest 0.09 to 0.11; bound < 1.
    @test OUT["wins"] >= 10
    @test OUT["err_ratio"] > 1.5
    @test OUT["med_ude"] < OUT["med_node"]
    @test OUT["lf_ude_max"] < 1 && OUT["lf_node_min"] < 1
    @test OUT["lf_ude_min"] <= OUT["lf_ude_max"] && OUT["lf_node_min"] <= OUT["lf_node_max"]
end

@testset "verification-numbers" begin
    # The adjoint against central differences (measured 1.6e-9; the error
    # model gives about 1e-9): bound 1e-6.
    @test OUT["grad_err"] < 1e-6
    # More BFGS iterations: measured 13 on the reference (the same as
    # before; not calibrated over the variants, so the bound is as wide as
    # the wins' own): still at least 10 and within 3 of the count before.
    @test OUT["wins_more"] >= 10 && abs(OUT["wins_more"] - OUT["wins"]) <= 3
    # The missing term is learned where the data are (calibrated: 1.56% to
    # 1.86% over the variants; bound 5%).
    @test OUT["term_err"] < 0.05
end

@testset "validation-short-window" begin
    # Calibrated: on [0, 2] the UDE wins 2 to 6 and its median test error
    # is 1.9 to 4.9 (against 0.05 to 0.06 on [0, 3]); bounds: at most 8
    # wins, a median above 1 and above ten times the full window's. Its
    # learned term is far off on the test states (measured 0.54 on the
    # reference; bound above 0.2).
    @test OUT["short_wins"] <= 8
    @test OUT["short_med_ude"] > 1 && OUT["short_med_ude"] > 10 * OUT["med_ude"]
    @test OUT["short_term_err"] > 0.2
    @test OUT["short_med_node"] < OUT["short_med_ude"]
end

@testset "robustness-more-noise" begin
    # Calibrated: with four times the noise the UDE wins 8 to 11 and the
    # median ratio is 0.98 to 1.52, against 2.9 to 5.0 with the stated
    # noise. The count cannot be required to stay below the sign test's 12:
    # once the advantage is gone each start is close to a coin flip, and if
    # it were a fair one a correct implementation would reach 12 or more
    # with probability 2517/65536 = 3.8% (a model, not a measurement).
    # What every variant shows is the ratio collapsing; bounds: below 2.5
    # and below the stated-noise ratio, wins at most 13 (11 seen, +2). The
    # verdict and the comparison follow the count.
    @test OUT["robust_wins"] <= 13
    @test OUT["robust_ratio"] < 2.5 && OUT["robust_ratio"] < OUT["err_ratio"]
    @test OUT["robust_choice"] == verdict(OUT["robust_wins"], 16)
    @test OUT["robust_p_ude"] == sign_test(OUT["robust_wins"], 16)[1]
    @test OUT["robust_holds"] == (OUT["robust_choice"] == OUT["choice"] ? "holds" : "fails")
end
