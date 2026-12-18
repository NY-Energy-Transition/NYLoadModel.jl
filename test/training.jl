# Training on small synthetic data, one seed each, as the Python version's tests did: shapes, the year input, zone
# targets and scales, other regions' zones and calendar, reproducibility and the train-baseline command. Uses
# synthetic_temperature from networks.jl.
using CSV, DataFrames, Dates, Statistics, Test
using NYLoadModel
const T = NYLoadModel

"""Synthetic load in every zone: 1000 MW plus 20 MW per degree from 18 °C, plus 50 MW per year after the first."""
function synthetic_load(temp)
    y0 = year(first(temp.time))
    out = DataFrame("time" => temp.time)
    for z in T.ZONES
        out[!, z] = 1000 .+ 20 .* abs.(temp[!, z] .- 18) .+ 50 .* (year.(temp.time) .- y0)
    end
    return out
end

"""Synthetic building increase over the target hours of 2018, and temperature for 2018-2019 with zones D to K 3 degrees
warmer than A to C."""
function sector_data()
    temp = synthetic_temperature(2018:2019)
    for z in "DEFGHIJK"
        temp[!, string(z)] .+= 3.0
    end
    t = T.target_hours()
    at = T.at_times(temp, t)
    inc = DataFrame("time" => t, "increase_MW" => 500 .+ 30 .* max.(18 .- vec(mean(Matrix(at[!, T.ZONES]); dims=2)), 0))
    return inc, temp
end

@testset "Adam steps as scikit-learn's" begin
    # scikit-learn: m, v running means; step t moves by η sqrt(1 - β₂ᵗ) / (1 - β₁ᵗ) m / (sqrt(v) + ϵ)
    o = T.SklearnAdam()
    x, g1, g2 = [1.0, -2.0, 0.5], [0.3, -1e-7, 0.0], [-0.1, 2e-7, 4.0]
    state = T.Optimisers.init(o, x)
    state, d1 = T.Optimisers.apply!(o, state, x, g1)
    m, v = 0.1 .* g1, 0.001 .* g1 .^ 2
    @test d1 ≈ 1e-3 * sqrt(1 - 0.999) / (1 - 0.9) .* m ./ (sqrt.(v) .+ 1e-8)
    _, d2 = T.Optimisers.apply!(o, state, x, g2)
    m, v = 0.9 .* m .+ 0.1 .* g2, 0.999 .* v .+ 0.001 .* g2 .^ 2
    @test d2 ≈ 1e-3 * sqrt(1 - 0.999^2) / (1 - 0.9^2) .* m ./ (sqrt.(v) .+ 1e-8)
end

@testset "training" begin
    temp = synthetic_temperature(2014:2015)
    load = synthetic_load(temp)
    base = T.fit_baseline(load, temp; seeds=(0,), verbose=false)

    @testset "baseline: shapes and the year input" begin
        @test base.train_years == [2014, 2015] && T.default_year(base) == 2015
        p = T.predict(base, temp; times=T.standard_hours(2015))
        @test names(p) == ["time"; T.ZONES] && nrow(p) == 8760 && !any(isnan, Matrix(p[!, T.ZONES]))
        times = T.standard_hours(2014)
        fixed, own = T.predict(base, temp; times), T.predict(base, temp; times, year=:actual)
        @test Matrix(fixed[!, T.ZONES]) != Matrix(own[!, T.ZONES])
        # the network learns the synthetic load: 2015 within 2% of it on average
        e = Matrix(p[!, T.ZONES]) .- Matrix(T.at_times(load, p.time)[!, T.ZONES])
        @test mean(abs.(e)) / mean(Matrix(load[!, T.ZONES])) < 0.02
    end

    @testset "the same seed gives the same networks" begin
        again = T.fit_baseline(load, temp; seeds=(0,), verbose=false)
        @test again.ensemble.networks[1].weights == base.ensemble.networks[1].weights
        other = T.fit_baseline(load, temp; seeds=(1,), verbose=false)
        @test other.ensemble.networks[1].weights != base.ensemble.networks[1].weights
    end

    @testset "baseline: other region's zones and calendar" begin
        zones = ["ME", "NH", "CT"]
        rt = rename(select(temp, "time", T.ZONES[1:3]), (T.ZONES[k] => zones[k] for k in 1:3)...)
        rl = rename(select(load, "time", T.ZONES[1:3]), (T.ZONES[k] => zones[k] for k in 1:3)...)
        m = T.fit_baseline(rl, rt; seeds=(0,), zones, holidays="ON", verbose=false)
        @test m.zones == zones && m.holidays == "ON" && m.timezone == T.NY_TZ
        @test m.ensemble.features[3:5] == ["T2C_ME", "T2C_NH", "T2C_CT"]
        p = T.predict(m, rt; times=T.standard_hours(2015))
        @test names(p) == ["time"; zones] && nrow(p) == 8760
        again = T.load_model(T.save_model(joinpath(mktempdir(), "region.network.json"), m))
        @test again.holidays == "ON" && Matrix(T.predict(again, rt; times=T.standard_hours(2015))[!, zones]) ==
                                        Matrix(p[!, zones])
    end

    for months in (nothing, (1, 2, 12))
        @testset "building model reproduces the zone targets (months $months)" begin
            inc, temp18 = sector_data()
            target = Dict(z => x for (z, x) in zip(T.ZONES, range(1, 2; length=11) .* 1e5))
            m = T.fit_sector("resstock", 1, inc, temp18, target; target_months=months, seeds=(0,), verbose=false)
            total = sum(values(target))
            @test all(m.zone_shares[z] ≈ target[z] / total for z in T.ZONES)
            hours = T.target_hours(months)
            p = T.predict(m, temp18; times=hours)
            @test nrow(p) == length(hours)
            @test all(sum(p[!, z]) ≈ target[z] for z in T.ZONES)   # each zone's total over the period is its target
            same = copy(temp18)
            avg = vec(mean(Matrix(temp18[!, T.ZONES]); dims=2))
            for z in T.ZONES
                same[!, z] = avg                                       # the same weather in every zone
            end
            q = T.predict(m, same; times=hours)
            ratios = Matrix(q[!, T.ZONES]) ./ [m.zone_scale[z] for z in T.ZONES]'
            @test maximum(std(ratios; dims=2)) < 1e-9                  # zones differ only by their scale
            # a warm zone needs a larger scale than a cold one with the same target
            m2 = T.fit_sector("resstock", 1, inc, temp18, Dict(z => 1e5 for z in T.ZONES); target_months=months,
                              seeds=(0,), verbose=false)
            @test m2.zone_scale["J"] > m2.zone_scale["A"]
        end
    end

    @testset "train-baseline command" begin
        dir = mktempdir()
        T.write_table(joinpath(dir, "load.parquet"), load)
        T.write_table(joinpath(dir, "temp.parquet"), temp)
        out = joinpath(dir, "baseline.network.json")
        redirect_stdout(devnull) do
            T.run_command(["train-baseline", "--load", joinpath(dir, "load.parquet"), "--temperature",
                           joinpath(dir, "temp.parquet"), "--years", "2015", "--seeds", "1", "--out", out])
        end
        m = T.load_model(out)
        @test m isa T.BaselineModel && m.train_years == [2015] && length(m.ensemble.networks) == 1
    end
end
