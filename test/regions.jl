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
        isone = loads["ISONE"]
        total = R.region_load(isone, "ISONE")
        @test names(total) == ["time", "ISONE"]
        @test total.ISONE ≈ vec(sum(Matrix(isone[!, R.REGIONS["ISONE"].load]); dims=2))
        gap = copy(isone)
        gap.CT[3] = NaN
        @test isnan(R.region_load(gap, "ISONE").ISONE[3]) && !isnan(R.region_load(gap, "ISONE").ISONE[4])
        @test_throws ArgumentError R.region_load(select(isone, Not("NEMA")), "ISONE")
        @test_throws ArgumentError R.region_load(isone, "NYISO")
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
