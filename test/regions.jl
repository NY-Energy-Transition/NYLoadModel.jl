# The neighbors' networks on synthetic data: total load and temperature by region, training, the series files and the
# train-region and region-series commands. Uses toy_ensemble from networks.jl.
using CSV, DataFrames, Dates, Random, Statistics, Test
using NYLoadModel
const R = NYLoadModel

"""Synthetic temperature for every zone in neighbor_weights.csv, hourly over `years`, each zone offset by its rank."""
function synthetic_zone_temperature(years)
    t = collect(DateTime(first(years), 1, 1):Hour(1):DateTime(last(years), 12, 31, 23))
    rng = Xoshiro(2)
    season = 10 .- 12 .* cos.(2π .* (dayofyear.(t) .- 15) ./ 365)
    out = DataFrame("time" => t)
    for (k, z) in enumerate(unique(R.read_neighbor_weights().zone))
        out[!, z] = Float32.(season .+ 0.1k .+ 2 .* sin.(2π .* hour.(t) ./ 24) .+ randn(rng, length(t)))
    end
    return out
end

"""Synthetic load for each region's zones: a base plus 20 MW per degree from 18 °C of the region's temperature."""
function synthetic_region_loads(zt)
    loads = Dict{String, DataFrame}()
    for (region, r) in R.REGIONS
        t = R.region_temperature_of(zt, region)[!, region]
        df = DataFrame("time" => zt.time)
        for (k, c) in enumerate(r.load)
            df[!, c] = 1000 .* k .+ 20 .* abs.(t .- 18)
        end
        loads[region] = df
    end
    return loads
end

"""A hand-built network for `region`, with that region's calendar."""
function region_toy(region; seed=1)
    r = R.REGIONS[region]
    e = toy_ensemble(R.baseline_feature_names([region]), [region]; seed)
    return R.BaselineModel([region], e, [2014, 2015], r.timezone, r.holidays)
end

@testset "regions" begin
    zt = synthetic_zone_temperature(2015:2016)
    loads = synthetic_region_loads(zt)

    @testset "total load and temperature" begin
        east = loads["PJM_East"]
        total = R.region_load(east, "PJM_East")
        @test names(total) == ["time", "PJM_East"]
        @test total.PJM_East ≈ vec(sum(Matrix(east[!, R.REGIONS["PJM_East"].load]); dims=2))
        gap = copy(east)
        gap.BGE[3] = NaN
        @test isnan(R.region_load(gap, "PJM_East").PJM_East[3]) && !isnan(R.region_load(gap, "PJM_East").PJM_East[4])
        @test_throws ArgumentError R.region_load(select(east, Not("RECO")), "PJM_East")
        @test_throws ArgumentError R.region_load(east, "NYISO")
        @test R.region_load(loads["ISONE"], "ISONE").ISONE == loads["ISONE"].ISONE    # FERC Form 714's total
        @test R.region_load(loads["PJM"], "PJM").PJM == loads["PJM"].PJM
        t = R.region_temperature_of(zt, "ISONE")
        @test names(t) == ["time", "ISONE"]
        @test t.ISONE ≈ R.region_temperature(zt, "NENG_Rest").NENG_Rest
        @test R.region_temperature_of(zt, "IESO").IESO ≈ Float64.(zt.ON)
    end

    @testset "fit_region: one zone, the region's calendar and years" begin
        stopped = (:warn, r"stopped at 3 epochs")      # max_iter=3 keeps the test short
        m = @test_logs stopped R.fit_region(loads["IESO"], zt, "IESO"; years=[2015], seeds=(0,), verbose=false,
                                            max_iter=3)
        @test m.zones == ["IESO"] && m.train_years == [2015] && R.default_year(m) == 2015
        @test m.timezone == "America/Toronto" && m.holidays == "ON"
        @test m.ensemble.features == R.baseline_feature_names(["IESO"])
        @test m.ensemble.features[3:4] == ["T2C_IESO", "T24_IESO"]
        p = @test_logs stopped R.fit_region(loads["PJM"], zt, "PJM"; seeds=(0,), verbose=false, max_iter=3)
        @test p.train_years == [2016]                   # the default years that the data cover: 2014, 2016-2019
        @test p.timezone == R.NY_TZ && p.holidays == "US"
        @test R.model_region(p) == "PJM"
        @test_throws ArgumentError R.model_region(baseline_toy())
    end

    @testset "series: 2019 calendar, one column per region, 29 February dropped" begin
        models = [region_toy("ISONE"; seed=1), region_toy("PJM"; seed=2), region_toy("IESO"; seed=3)]
        dir = mktempdir()
        summary = redirect_stdout(devnull) do
            R.write_region_series(models, zt, [2016], dir)
        end
        path = joinpath(dir, "neighbor_load_2016.csv")
        @test isfile(path) && isfile(joinpath(dir, "neighbor_load_summary.csv"))
        lines = readlines(path)
        @test lines[1] == "datetime,ISONE,PJM,IESO"
        @test startswith(lines[2], "2019-01-01 00:00:00,") && startswith(lines[end], "2019-12-31 23:00:00,")
        s = CSV.read(path, DataFrame)
        @test nrow(s) == 8760
        times = R.standard_hours(2016)
        for m in models
            region = only(m.zones)
            expected = R.predict(m, R.region_temperature_of(zt, region); times, calendar_year=2019)[!, region]
            @test s[!, region] ≈ expected
            # the network's last training year is its year input, and day of week comes from 2019, not 2016
            @test expected == R.predict(m, R.region_temperature_of(zt, region); times, year=2015,
                                        calendar_year=2019)[!, region]
            @test expected != R.predict(m, R.region_temperature_of(zt, region); times)[!, region]
            row = summary[(summary.year .== 2016) .& (summary.region .== region), :]
            @test only(row.twh) ≈ sum(expected) / 1e6 && only(row.peak_mw) ≈ maximum(expected)
        end
        @test_throws ArgumentError R.write_region_series([models[1], models[1]], zt, [2016], dir)
        @test_throws ArgumentError R.region_series(models, zt, 2017)          # no temperature for 2017
    end

    @testset "train-region and region-series commands" begin
        dir = mktempdir()
        R.write_table(joinpath(dir, "zones.parquet"), zt)
        R.write_table(joinpath(dir, "isone.parquet"), loads["ISONE"])
        out = joinpath(dir, "isone.network.json")
        redirect_stdout(devnull) do
            R.run_command(["train-region", "--region", "ISONE", "--load", joinpath(dir, "isone.parquet"),
                           "--temperature", joinpath(dir, "zones.parquet"), "--years", "2015", "--seeds", "1",
                           "--out", out])
        end
        m = R.load_model(out)
        @test m isa R.BaselineModel && m.zones == ["ISONE"] && m.train_years == [2015]
        @test length(m.ensemble.networks) == 1
        pjm = R.save_model(joinpath(dir, "pjm.network.json"), region_toy("PJM"))
        redirect_stdout(devnull) do
            R.run_command(["region-series", "--temperature", joinpath(dir, "zones.parquet"), "--model", out, pjm,
                           "--years", "all", "--out-dir", joinpath(dir, "series")])
        end
        @test sort(readdir(joinpath(dir, "series"))) ==
              ["neighbor_load_2015.csv", "neighbor_load_2016.csv", "neighbor_load_summary.csv"]
        @test readline(joinpath(dir, "series", "neighbor_load_2015.csv")) == "datetime,ISONE,PJM"
        @test_throws R.ArgParse.ArgParseError R.run_command(["train-region", "--region", "NYISO", "--load", "x",
                                                             "--temperature", "y", "--out", "z"]; testing=true)
    end
end

"""Synthetic load for PJM's 20 transmission zones in which PJM_East's share of the total is `share`."""
function synthetic_pjm_zones(times, share)
    total = 80_000 .+ 10_000 .* sin.(2π .* hour.(times) ./ 24)
    load = DataFrame("time" => times)
    foreach(z -> load[!, z] = share .* total ./ length(R.PJM_EAST_ZONES), R.PJM_EAST_ZONES)
    foreach(z -> load[!, z] = (1 .- share) .* total ./ length(R.PJM_REST_ZONES), R.PJM_REST_ZONES)
    return load
end

@testset "PJM_East's share" begin
    w = R.read_neighbor_weights()
    @test Set(R.PJM_EAST_ZONES) == Set(w.zone[w.genx_zone .== "PJM_East"])
    @test Set(R.PJM_REST_ZONES) == Set(w.zone[w.genx_zone .== "PJM_Rest"])
    # hours from 00:00 Eastern on 1 January 2018, so that every hour's local year is 2018-2020
    times = collect(DateTime(2018, 1, 1, 5):Hour(1):DateTime(2020, 12, 31, 23))
    mo, h, d, y = R.share_cells(times)
    @test (mo[1], h[1], d[1], y[1]) == (1, 1, 3, 2018)          # New Year's Day 2018, 00:00 EST
    @test d[findfirst(==(DateTime(2018, 1, 6, 17)), times)] == 2   # Saturday 6 January, 12:00 EST
    level = Dict(2018 => 0.0, 2019 => -0.01, 2020 => -0.02)
    share = 0.25 .+ 0.002 .* mo .+ 0.001 .* h .+ 0.01 .* (d .== 3) .+ [level[v] for v in y]
    load = synthetic_pjm_zones(times, share)

    @testset "cells and levels" begin
        m = R.fit_share(load; year=2019)
        @test R.predict_share(m, times) ≈ share .- [level[v] for v in y] .+ level[2019]
        @test R.predict_share(m, times; year=2020) ≈ share .- [level[v] for v in y] .+ level[2020]
        es = R.east_share(load)
        @test m.info["annual_share"]["2019"] ≈ sum(es.PJM_East[y .== 2019]) / sum(es.total[y .== 2019])
        @test m.info["rms_error"] < 1e-10
        gap = copy(load)
        gap.RECO[1:100] .= NaN                                   # hours without every zone are left out
        @test R.fit_share(gap).info["hours"] == length(times) - 100
        @test_throws r"2021" R.fit_share(load; year=2021)
        @test_throws r"cells have no hours" R.fit_share(load[month.(load.time) .!= 5, :])
        # the split keeps the total; the calendar can come from another year's positions
        total = DataFrame(time=times[1:48], PJM=fill(1000.0, 48))
        s = R.split_pjm(total, m)
        @test s.PJM_East .+ s.PJM_Rest ≈ total.PJM && s.PJM_East ≈ 1000 .* R.predict_share(m, times[1:48])
        @test R.predict_share(m, R.standard_hours(2016); calendar_year=2019) ==
              R.predict_share(m, R.standard_hours(2019))
        back = R.load_share(R.save_share(joinpath(mktempdir(), "share.json"), m))
        @test R.predict_share(back, times) == R.predict_share(m, times) && back.year == 2019
    end

    @testset "temperature terms" begin
        zt = synthetic_zone_temperature(2018:2020)
        # season: ΔT's anomaly, with a coefficient for each season
        clim = R.variable_climatology(zt, "season", R.COOLING_BASE)
        @test size(clim) == (12, 24, 1)
        anom = R.variable_anomaly(zt, clim, "season", R.COOLING_BASE, times)
        season_coef = [-0.002, 0.0, 0.004]
        with_t = share .+ [season_coef[R.SEASON_OF_MONTH[month(t)]] for t in times] .* anom[:, 1]
        m = R.fit_share(synthetic_pjm_zones(times, with_t); zone_temp=zt, term="season")
        @test m.term == "season" && isapprox(m.coefficients, season_coef; atol=2e-4)
        @test m.info["temperature_hours"] == length(times)
        @test_throws r"needs zone temperatures" R.predict_share(m, times)
        back = R.load_share(R.save_share(joinpath(mktempdir(), "share.json"), m))
        @test R.predict_share(back, times; zone_temp=zt) ≈ R.predict_share(m, times; zone_temp=zt)
        # cooling: PJM_East's and PJM_Rest's cooling degrees, with one coefficient each in every month
        _, x = R.temperature_variables(zt, "cooling", 15)
        @test size(x, 2) == 2 && all(x .>= 0) && any(x .> 0)
        clim = R.variable_climatology(zt, "cooling", 15)
        anom = R.variable_anomaly(zt, clim, "cooling", 15, times)
        coef = [0.005, -0.004]
        m = R.fit_share(synthetic_pjm_zones(times, share .+ anom * coef); zone_temp=zt, term="cooling",
                        cooling_base=15)
        @test m.term == "cooling" && m.cooling_base == 15 && size(m.climatology) == (12, 24, 2)
        @test isapprox(m.coefficients, coef; atol=5e-4)
        back = R.load_share(R.save_share(joinpath(mktempdir(), "share.json"), m))
        @test back.term == "cooling" && back.cooling_base == 15
        @test R.predict_share(back, times; zone_temp=zt) ≈ R.predict_share(m, times; zone_temp=zt)
        @test R.fit_share(load; zone_temp=zt, term="none").term == "none"
        @test R.fit_share(load; zone_temp=zt).term == "cooling"   # the default with temperatures
        @test R.fit_share(load).term == "none"
        @test_throws r"one of" R.fit_share(load; zone_temp=zt, term="heating")
    end

    @testset "series and commands" begin
        zt = synthetic_zone_temperature(2015:2016)
        dir = mktempdir()
        R.write_table(joinpath(dir, "zones.parquet"), zt)
        R.write_table(joinpath(dir, "eia930.parquet"), load)
        share_path = joinpath(dir, "share.json")
        redirect_stdout(devnull) do
            R.run_command(["pjm-share", "--load", joinpath(dir, "eia930.parquet"), "--until", "2020-01-01",
                           "--out", share_path])
        end
        m = R.load_share(share_path)
        @test sort(collect(keys(m.levels))) == [2018, 2019] && m.year == 2019
        R.write_table(joinpath(dir, "zones_2018_2020.parquet"), synthetic_zone_temperature(2018:2020))
        cooling_path = joinpath(dir, "cooling.json")
        redirect_stdout(devnull) do
            R.run_command(["pjm-share", "--load", joinpath(dir, "eia930.parquet"), "--temperature",
                           joinpath(dir, "zones_2018_2020.parquet"), "--cooling-base", "15", "--out", cooling_path])
        end
        c = R.load_share(cooling_path)
        @test c.term == "cooling" && c.cooling_base == 15 && length(c.coefficients) == 2
        models = [region_toy("ISONE"; seed=1), region_toy("PJM"; seed=2)]
        summary = redirect_stdout(devnull) do
            R.write_region_series(models, zt, [2016], joinpath(dir, "series"); share=m)
        end
        s = CSV.read(joinpath(dir, "series", "neighbor_load_2016.csv"), DataFrame)
        @test names(s) == ["datetime", "ISONE", "PJM_East", "PJM_Rest"]
        times16 = R.standard_hours(2016)
        pjm = R.predict(models[2], R.region_temperature_of(zt, "PJM"); times=times16, calendar_year=2019).PJM
        @test s.PJM_East .+ s.PJM_Rest ≈ pjm
        @test s.PJM_East ≈ pjm .* R.predict_share(m, times16; calendar_year=2019)
        @test sort(unique(summary.region)) == ["ISONE", "PJM_East", "PJM_Rest"]
        paths = [R.save_model(joinpath(dir, "$(only(x.zones)).network.json"), x) for x in models]
        redirect_stdout(devnull) do
            R.run_command(["region-series", "--temperature", joinpath(dir, "zones.parquet"), "--model", paths...,
                           "--years", "2016", "--out-dir", joinpath(dir, "cli"), "--pjm-share", share_path])
        end
        @test CSV.read(joinpath(dir, "cli", "neighbor_load_2016.csv"), DataFrame) == s
        @test_throws ArgumentError R.write_region_series(models[1:1], zt, [2016], dir; share=m)
    end
end
