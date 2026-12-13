# The command line: julia --project=. -m NYLoadModel <command> --help for each command's options.

"""Years from "1980-2019", "1983" or "1983,1999"."""
function years_arg(s::AbstractString)
    out = Int[]
    for part in split(s, ",")
        a, b = occursin("-", part) ? split(part, "-"; limit=2) : (part, part)
        append!(out, parse(Int, a):parse(Int, b))
    end
    return out
end

"""Hourly load by zone from a .parquet or .csv file. The times (UTC, or with an offset) are the column named `time` or
else the only column that is not numeric, as in pandas' files, which keep the index's name (such as `utc`)."""
function read_load(path::AbstractString)
    df = read_table(path)
    tcols = "time" in names(df) ? ["time"] : [c for c in names(df) if !(eltype(df[!, c]) <: Union{Missing, Real})]
    length(tcols) == 1 || throw(ArgumentError("$path: expected one column of times, found $tcols"))
    rename!(df, only(tcols) => "time")
    df.time = utc.(df.time)
    return select(df, "time", Not("time"))
end

"""Levels from a number (one level in every zone) or a CSV file with columns zone and level."""
function read_levels(value::AbstractString)
    x = tryparse(Float64, value)
    x === nothing || return statewide(x)
    t = CSV.read(value, DataFrame; types=Dict(:zone => String))
    return Dict(zip(t.zone, Float64.(t.level)))
end

"""The settings for the command line. With `testing`, a parse error throws rather than exiting."""
function cli_settings(; testing::Bool=false)
    kw = testing ? (; exc_handler=ArgParse.debug_handler, exit_after_help=false) : (;)
    s = ArgParseSettings(; prog="julia --project=. -m NYLoadModel",
                         description="Hourly load for New York's 11 NYISO zones from weather.", kw...)
    @add_arg_table! s begin
        "download-nyiso"
            help = "download NYISO palIntegrated zips and write hourly UTC zonal load"
            action = :command
        "download-isone"
            help = "download ISO-NE SMD hourly workbooks and write hourly UTC zonal load (reads the .xlsx " *
                   "workbooks of 2017-2019, not the .xls ones of 2003-2016)"
            action = :command
        "download-ieso"
            help = "download IESO demand reports and write hourly UTC load"
            action = :command
        "download-pjm"
            help = "download PJM's metered load from Data Miner and write hourly UTC load by transmission zone " *
                   "(needs PJM_DATAMINER_KEY; PJM's terms allow internal use only)"
            action = :command
        "download-ferc714"
            help = "download PUDL's FERC Form 714 hourly demand table and write PJM's hourly UTC total load " *
                   "(public data)"
            action = :command
        "neighbor-temperature"
            help = "average a file of TGW cell temperatures (python/scripts/hopper/extract_tgw_cells.py) into the " *
                   "temperature of every zone in neighbor_weights.csv"
            action = :command
        "download-stock"
            help = "download NREL NYISO aggregates for one or more upgrades"
            action = :command
        "county-increase"
            help = "add or replace one upgrade's rows in a county table (such as src/data/county_increase.csv), " *
                   "computed from NREL's New York annual results"
            action = :command
        "train-baseline"
            help = "train the baseline network"
            action = :command
        "train-buildings"
            help = "train the residential or commercial network"
            action = :command
        "calibrate"
            help = "electrification levels that meet target annual increments"
            action = :command
        "build"
            help = "write sienna_ny load series and configs for weather years"
            action = :command
        "train-region"
            help = "train a neighboring region's network (ISONE, IESO or PJM) on its total load and the " *
                   "population-weighted temperature of its zones"
            action = :command
        "region-series"
            help = "write the neighboring regions' load series for weather years, one file a year"
            action = :command
    end
    for (cmd, dir, years_help) in [("download-nyiso", "--zip-dir", "e.g. 2002-2019"),
                                   ("download-isone", "--raw-dir", "e.g. 2017-2019"),
                                   ("download-ieso", "--raw-dir", "e.g. 2002-2019"),
                                   ("download-pjm", "--raw-dir", "e.g. 2002-2019"),
                                   ("download-ferc714", "--raw-dir",
                                    "e.g. 2006-2019; the PJM network is to be trained on 2014 and 2016-2019")]
        add_arg_table!(s[cmd],
                       "--years", Dict(:required => true, :help => years_help),
                       dir, Dict(:required => true),
                       "--out", Dict(:required => true, :help => "hourly load, .parquet or .csv"))
    end
    add_arg_table!(s["download-ieso"], "--kind",
                   Dict(:default => "ontario", :range_tester => in(keys(IESO.URLS)),
                        :help => "ontario: Ontario Demand (from 2002); zonal: the ten zones (from 2003)"))
    add_arg_table!(s["download-pjm"], "--pause",
                   Dict(:arg_type => Float64, :default => 10.0, :help => "seconds between requests to PJM"))
    @add_arg_table! s["neighbor-temperature"] begin
        "--cells"
            required = true
            help = "cell temperatures, .parquet"
        "--out"
            required = true
            help = "zone temperatures, .parquet"
    end
    @add_arg_table! s["download-stock"] begin
        "--stock"
            required = true
            range_tester = in(keys(RELEASES))
            help = "resstock or comstock"
        "--upgrade"
            help = "an upgrade, or several joined by commas, such as 1,8, whose increases are summed; list only " *
                   "upgrades that apply to different buildings (default: resstock 1, comstock 1,8)"
        "--cache-dir"
            required = true
    end
    @add_arg_table! s["county-increase"] begin
        "--stock"
            required = true
            range_tester = in(keys(RELEASES))
            help = "resstock or comstock"
        "--upgrade"
            arg_type = Int
            required = true
        "--cache-dir"
            required = true
            help = "where the annual results are downloaded (<cache-dir>/<stock>/annual/)"
        "--table"
            required = true
            help = "the county table to update"
    end
    @add_arg_table! s["train-baseline"] begin
        "--load"
            required = true
            help = "hourly load by zone, from download-nyiso"
        "--temperature"
            required = true
            help = "zonal temperature (acorn-julia's zonal_T2C_*.csv)"
        "--years"
            help = "training years (default: all with both load and temperature)"
        "--seeds"
            arg_type = Int
            default = length(SEEDS)
            help = "number of networks, trained from seeds 0, 1, ..."
        "--out"
            required = true
            help = "model file (.network.json)"
    end
    @add_arg_table! s["train-buildings"] begin
        "--stock"
            required = true
            range_tester = in(keys(RELEASES))
            help = "resstock or comstock"
        "--upgrade"
            help = "an upgrade, or several joined by commas, such as 1,8, whose increases are summed; list only " *
                   "upgrades that apply to different buildings (default: resstock 1, comstock 1,8)"
        "--cache-dir"
            required = true
            help = "where download-stock put the aggregates"
        "--temperature"
            required = true
            help = "zonal temperature covering 2018"
        "--seeds"
            arg_type = Int
            default = length(SEEDS)
            help = "number of networks, trained from seeds 0, 1, ..."
        "--out"
            required = true
            help = "model file (.network.json)"
    end
    @add_arg_table! s["calibrate"] begin
        "--model"
            required = true
            help = "a building model (.network.json)"
        "--temperature"
            required = true
        "--year"
            arg_type = Int
            required = true
            help = "weather year of the targets (EFS: 2012)"
        "--target-twh"
            required = true
            help = "statewide TWh, or a CSV file with columns zone and twh"
        "--out"
            required = true
            help = "CSV file of zone and level"
    end
    @add_arg_table! s["build"] begin
        "--temperature"
            required = true
        "--years"
            required = true
            help = "e.g. 1981-2019, or all: every year the temperature file covers completely"
        "--series-dir"
            required = true
            help = "sienna_ny TIMESERIES_DIR"
        "--config-dir"
            help = "sienna_ny <run>/config/load (configs are written only if given)"
        "--baseline-model"
            help = "a baseline model (.network.json)"
        "--resstock-model"
            help = "a ResStock model (.network.json)"
        "--comstock-model"
            help = "a ComStock model (.network.json)"
        "--resstock-level"
            default = "0"
            help = "a number, or a CSV file with columns zone and level"
        "--comstock-level"
            default = "0"
        "--calendar-year"
            default = string(SIENNA_YEAR)
            help = "year whose days of week and holidays are used; 'own' for each weather year's own"
        "--baseline-year"
            arg_type = Int
            help = "baseline network's year input (default: last training year)"
    end
    @add_arg_table! s["train-region"] begin
        "--region"
            required = true
            range_tester = in(keys(REGIONS))
            help = "ISONE, IESO or PJM"
        "--load"
            required = true
            help = "hourly load from download-isone (ISONE), download-ieso --kind ontario (IESO) or " *
                   "download-ferc714 (PJM)"
        "--temperature"
            required = true
            help = "zone temperatures from neighbor-temperature (T2_zones_<experiment>.parquet)"
        "--years"
            help = "training years (default: ISONE 2004-2019, IESO 2003-2019, PJM 2014,2016-2019)"
        "--seeds"
            arg_type = Int
            default = length(SEEDS)
            help = "number of networks, trained from seeds 0, 1, ..."
        "--out"
            required = true
            help = "model file (.network.json)"
    end
    @add_arg_table! s["region-series"] begin
        "--temperature"
            required = true
            help = "zone temperatures from neighbor-temperature (T2_zones_<experiment>.parquet)"
        "--model"
            nargs = '+'
            required = true
            help = "one or more region networks (.network.json), whose columns are written in this order"
        "--years"
            required = true
            help = "e.g. 1982-2019, or all: every year the temperature file covers completely"
        "--out-dir"
            required = true
            help = "folder for neighbor_load_<year>.csv"
        "--calendar-year"
            default = string(SIENNA_YEAR)
            help = "year whose days of week and holidays are used; 'own' for each weather year's own"
        "--network-year"
            arg_type = Int
            help = "the networks' year input (default: each network's last training year)"
    end
    return s
end

thousands(n::Integer) = replace(string(n), r"(?<=\d)(?=(\d{3})+$)" => ",")

"""Run one command from the arguments `args` (as in `ARGS`)."""
function run_command(args::AbstractVector{<:AbstractString}; testing::Bool=false)
    parsed = parse_args(args, cli_settings(; testing))
    parsed === nothing && return 0                   # --help, when testing
    cmd = parsed["%COMMAND%"]
    a = parsed[cmd]
    if startswith(cmd, "download-") && cmd != "download-stock"
        first_year, last_year = extrema(years_arg(a["years"]))
        if cmd == "download-nyiso"
            NYISO.download(first_year, last_year, a["zip-dir"])
            load = NYISO.prepare(a["zip-dir"], first_year, last_year)
        elseif cmd == "download-isone"
            ISONE.download(first_year, last_year, a["raw-dir"])
            load = ISONE.prepare(a["raw-dir"], first_year, last_year)
        elseif cmd == "download-ieso"
            IESO.download(a["kind"], first_year, last_year, a["raw-dir"])
            load = IESO.prepare(a["raw-dir"], first_year, last_year; kind=a["kind"])
        elseif cmd == "download-ferc714"
            FERC714.download(a["raw-dir"])
            load = FERC714.prepare(a["raw-dir"], first_year, last_year)
        else
            PJM.download(first_year, last_year, a["raw-dir"]; pause=a["pause"])
            load = PJM.prepare(a["raw-dir"], first_year, last_year)
        end
        write_table(a["out"], load)
        nan_hours = join(["$c $(count(isnan, load[!, c]))" for c in names(load) if c != "time"], ", ")
        println("$(a["out"]): $(thousands(nrow(load))) hours; missing hours by zone: $nan_hours")
    elseif cmd == "neighbor-temperature"
        zones = zone_temperature(read_table(a["cells"]), read_neighbor_weights())
        for c in names(zones)
            c == "time" || (zones[!, c] = Float32.(zones[!, c]))
        end
        write_table(a["out"], zones)
        println("$(a["out"]): $(thousands(nrow(zones))) hours, $(ncol(zones) - 1) zones")
    elseif cmd == "download-stock"
        upgrade = upgrade_list(a["stock"], a["upgrade"])
        paths = download_aggregates(a["stock"], upgrade, a["cache-dir"])
        println("$(length(paths)) files in $(join(unique(dirname.(paths)), ", "))")
    elseif cmd == "county-increase"
        stock, upgrade = a["stock"], a["upgrade"]
        baseline = stock == "comstock" ? download_annual(stock, 0, a["cache-dir"]) : nothing
        t = county_increase(stock, download_annual(stock, upgrade, a["cache-dir"]); baseline_file=baseline)
        update_county_table(a["table"], stock, upgrade, t)
        twh = round(sum(t.annual_mwh) / 1e6; digits=3)
        println("$(a["table"]): $(nrow(t)) counties for $stock upgrade $upgrade, $twh TWh a year")
    elseif cmd == "train-baseline"
        m = fit_baseline(read_load(a["load"]), read_zonal_temperature(a["temperature"]);
                         years=a["years"] === nothing ? nothing : years_arg(a["years"]), seeds=0:(a["seeds"] - 1))
        save_model(a["out"], m)
        println("wrote $(a["out"])")
    elseif cmd == "train-buildings"
        upgrade = upgrade_list(a["stock"], a["upgrade"])
        paths = download_aggregates(a["stock"], upgrade, a["cache-dir"])
        m = fit_sector(a["stock"], upgrade, read_increase(paths), read_zonal_temperature(a["temperature"]),
                       zone_target(a["stock"], upgrade); target_months=target_months(a["stock"]),
                       seeds=0:(a["seeds"] - 1))
        save_model(a["out"], m)
        println("wrote $(a["out"])")
    elseif cmd == "calibrate"
        full = predict(load_model(a["model"]), read_zonal_temperature(a["temperature"]);
                       times=standard_hours(a["year"]))
        x = tryparse(Float64, a["target-twh"])
        target = x !== nothing ? x : let t = CSV.read(a["target-twh"], DataFrame; types=Dict(:zone => String))
            Dict(zip(t.zone, Float64.(t.twh)))
        end
        lev = calibrate_levels(full, target)
        table = DataFrame(zone=ZONES, level=[lev[z] for z in ZONES])
        write_table(a["out"], table)
        show(stdout, MIME("text/plain"), transform(table, "level" => (l -> round.(l; digits=4)) => "level");
             summary=false, eltypes=false)
        println()
    elseif cmd == "build"
        sectors, sector_levels = Dict{String, SectorModel}(), Dict{String, Any}()
        for name in ("resstock", "comstock")
            path = a["$name-model"]
            if path !== nothing
                sectors[name] = load_model(path)
                sector_levels[name] = read_levels(a["$name-level"])
            end
        end
        summary = build(a["temperature"], a["years"] == "all" ? nothing : years_arg(a["years"]), a["series-dir"]; config_dir=a["config-dir"],
                        baseline=a["baseline-model"] === nothing ? nothing : load_model(a["baseline-model"]),
                        sectors, sector_levels,
                        calendar_year=a["calendar-year"] == "own" ? nothing : parse(Int, a["calendar-year"]),
                        baseline_year=a["baseline-year"])
        stats = combine(groupby(summary, "component"; sort=false), nrow => "years",
                        "twh" => (x -> round(mean(x); digits=1)) => "twh_mean",
                        "twh" => (x -> round(minimum(x); digits=1)) => "twh_min",
                        "twh" => (x -> round(maximum(x); digits=1)) => "twh_max",
                        "peak_mw" => (x -> round(mean(x); digits=0)) => "peak_mw_mean",
                        "peak_mw" => (x -> round(maximum(x); digits=0)) => "peak_mw_max")
        show(stdout, MIME("text/plain"), stats; summary=false, eltypes=false)
        println()
    elseif cmd == "train-region"
        m = fit_region(read_load(a["load"]), read_zone_temperatures(a["temperature"]), a["region"];
                       years=a["years"] === nothing ? nothing : years_arg(a["years"]), seeds=0:(a["seeds"] - 1))
        save_model(a["out"], m)
        println("wrote $(a["out"])")
    elseif cmd == "region-series"
        models = BaselineModel[load_model(p) for p in a["model"]]
        summary = write_region_series(models, read_zone_temperatures(a["temperature"]),
                                      a["years"] == "all" ? nothing : years_arg(a["years"]), a["out-dir"];
                                      calendar_year=a["calendar-year"] == "own" ? nothing :
                                                    parse(Int, a["calendar-year"]),
                                      year=a["network-year"])
        stats = combine(groupby(summary, "region"; sort=false), nrow => "years",
                        "twh" => (x -> round(mean(x); digits=1)) => "twh_mean",
                        "twh" => (x -> round(minimum(x); digits=1)) => "twh_min",
                        "twh" => (x -> round(maximum(x); digits=1)) => "twh_max",
                        "peak_mw" => (x -> round(mean(x); digits=0)) => "peak_mw_mean",
                        "peak_mw" => (x -> round(maximum(x); digits=0)) => "peak_mw_max")
        show(stdout, MIME("text/plain"), stats; summary=false, eltypes=false)
        println()
    end
    return 0
end

(@main)(args) = run_command(args)
