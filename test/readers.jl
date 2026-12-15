# Load readers on small synthetic files laid out like the published ones, and the PJM downloader against a fake API.
using CSV, DataFrames, Dates, Parquet2, Test, XLSX
using NYLoadModel
using NYLoadModel: NYISO, ISONE, IESO, PJM, FERC714, EIA930

@testset "ISO-NE" begin
    @testset "to_utc on DST days" begin
        days = Date.(["2019-03-10", "2019-11-03", "2019-07-01"])
        long = DataFrame([(date=d, hour_ending=h, zone="ME", load=1.0) for d in days for h in 1:24])
        out = ISONE.to_utc(long)
        t = Dict((Dates.format(r.date, "mm-dd"), r.hour_ending) => r.time for r in eachrow(out))
        @test !haskey(t, ("03-10", 2)) && !haskey(t, ("11-03", 2))        # hour ending 2 dropped on both DST days
        @test t[("03-10", 1)] == DateTime(2019, 3, 10, 5)                  # began 00:00 EST
        @test t[("03-10", 3)] == DateTime(2019, 3, 10, 6)                  # ended 03:00 EDT, began 01:00 EST
        @test t[("03-10", 24)] == DateTime(2019, 3, 11, 3)                 # began 23:00 EDT
        @test t[("11-03", 1)] == DateTime(2019, 11, 3, 4)                  # began 00:00 EDT
        @test t[("11-03", 3)] == DateTime(2019, 11, 3, 7)                  # began 02:00 EST, after the repeated hour
        @test t[("07-01", 1)] == DateTime(2019, 7, 1, 4)
        @test sort([count(==(d), out.date) for d in days]) == [23, 23, 24]
    end

    function write_isone(path, days; old_names=true, drop_zone=nothing)
        rows = [(Date=DateTime(d), Hour=h, DA_DEMD=1.0, DEMAND=1000.0 + 10h) for d in days for h in 1:24]
        df = DataFrame(rows)
        zones = ["ME", "NH", "VT", "CT", "RI"]
        append!(zones, old_names ? ["SEMASS", "WCMASS", "NEMASSBOST"] : ["SEMA", "WCMA", "NEMA"])
        sheets = Pair{String, Any}["Notes" => DataFrame(note=["synthetic"]),
                                   "ISONE CA" => transform(df, :DEMAND => (x -> 8x) => :DEMAND)]
        for z in zones
            z == drop_zone || push!(sheets, z => df)
        end
        push!(sheets, "Verification" => DataFrame(check=[1]))
        XLSX.writetable(path, sheets; overwrite=true)
    end

    @testset "prepare" begin
        dir = mktempdir()
        days = Date(2007, 11, 3):Day(1):Date(2007, 11, 5)          # 4 November 2007 is the fall DST day
        write_isone(joinpath(dir, ISONE.file_name(2007)), days)  # an .xlsx workbook under the 2007 .xls name
        load = ISONE.prepare(dir, 2007, 2007)
        @test names(load) == ["time"; ISONE.ZONES]                    # old sheet names mapped; system sheet ignored
        @test first(load.time) == DateTime(2007, 11, 3, 4) && issorted(load.time)
        @test nrow(load) == 24 + 25 + 24 && !any(isnan, Matrix(load[!, ISONE.ZONES]))
        # the two hours the merged hour ending 2 stood for are interpolated between hour endings 1 and 3
        me = Dict(zip(load.time, load.ME))
        @test me[DateTime(2007, 11, 4, 4)] == 1010 && me[DateTime(2007, 11, 4, 7)] == 1030
        @test me[DateTime(2007, 11, 4, 5)] ≈ 1010 + 20 / 3
        @test me[DateTime(2007, 11, 3, 4)] == 1010 && me[DateTime(2007, 11, 5, 5)] == 1010
    end

    @testset "missing zone, file names and years" begin
        dir = mktempdir()
        path = joinpath(dir, "2019_smd_hourly.xlsx")
        write_isone(path, [Date(2019, 7, 1)]; old_names=false, drop_zone="RI")
        @test_throws r"RI" ISONE.read_year(path)
        @test ISONE.file_name(2015) == "2015_smd_hourly.xls" && ISONE.file_name(2019) == "2019_smd_hourly.xlsx"
        @test_throws r"2020" ISONE.download(2019, 2020, "/nonexistent")
    end
end

function write_ieso(path, kind, days; zero_hour=nothing)
    lines = ["\\\\Hourly Demand Report,,,", "\\\\Created at 2020-01-31 08:00:00,,,", "\\\\For 2019,,,"]
    push!(lines, kind == "ontario" ? "Date,Hour,Market Demand,Ontario Demand" :
                 "Date,Hour,Ontario Demand," * join(IESO.ZONES, ",") * ",Zone Total,Diff")
    for d in days, h in 1:24
        if kind == "ontario"
            push!(lines, "$d,$h,$(15000 + h),$(14000 + h)")
        else
            z = (d, h) == zero_hour ? zeros(Int, 10) : [1000 + h + k for k in 0:9]
            push!(lines, "$d,$h,$(14000 + h)," * join(z, ",") * ",$(sum(z)),$(sum(z) - 14000 - h)")
        end
    end
    write(path, join(lines, "\n") * "\n")
end

@testset "IESO" begin
    @testset "hours are Eastern Standard Time" begin
        dir = mktempdir()
        write_ieso(joinpath(dir, IESO.file_name("ontario", 2019)), "ontario", ["2019-07-01", "2019-07-02"])
        load = IESO.prepare(dir, 2019, 2019)
        @test names(load) == ["time", "ON"] && nrow(load) == 48
        @test first(load.time) == DateTime(2019, 7, 1, 5)          # hour ending 1 EST began 00:00 EST, even in July
        @test first(load.ON) == 14001 && last(load.ON) == 14024
    end

    @testset "zonal hours that read 0 are missing" begin
        dir = mktempdir()
        write_ieso(joinpath(dir, IESO.file_name("zonal", 2019)), "zonal", ["2019-07-01"];
                   zero_hour=("2019-07-01", 10))
        raw = IESO.read_year(joinpath(dir, IESO.file_name("zonal", 2019)))
        @test all(==(0), raw[raw.time .== DateTime(2019, 7, 1, 14), IESO.ZONES][1, :])
        load = IESO.prepare(dir, 2019, 2019; kind="zonal", max_interp_hours=0)
        @test names(load) == ["time"; IESO.ZONES]
        row = findfirst(==(DateTime(2019, 7, 1, 14)), load.time)
        @test all(isnan, Vector(load[row, IESO.ZONES])) && count(isnan, Matrix(load[!, IESO.ZONES])) == 10
        filled = IESO.prepare(dir, 2019, 2019; kind="zonal")
        @test filled.Northwest[row] == 1010                         # between hours ending 9 and 11
    end

    @testset "download checks" begin
        @test_throws r"kind" IESO.download("hourly", 2003, 2004, "/nonexistent")
        @test_throws r"starts in 2003" IESO.download("zonal", 2002, 2004, "/nonexistent")
    end
end

@testset "FERC 714" begin
    @testset "to_utc reads 2016 on as prevailing time" begin
        t = DateTime.(["2015-07-01T05:00", "2016-01-15T05:00", "2016-07-01T05:00", "2016-03-13T07:00"])
        out = FERC714.to_utc(t)
        @test out[1] == DateTime(2015, 7, 1, 5)                     # through 2015: PUDL's time
        @test out[2] == DateTime(2016, 1, 15, 5)                    # standard time: unchanged
        @test out[3] == DateTime(2016, 7, 1, 4)                     # daylight saving time: one hour earlier
        @test ismissing(out[4])                                     # 02:00 on 13 March 2016 did not exist
    end

    function write_table(dir, rows)
        df = DataFrame(respondent_id_ferc714_csv=[r[1] for r in rows], datetime_utc=[r[2] for r in rows],
                       demand_reported_mwh=[r[3] for r in rows])
        Parquet2.writefile(joinpath(dir, FERC714.file_name()), df)
    end

    @testset "prepare" begin
        dir = mktempdir()
        july = DateTime(2016, 7, 1, 5) .+ Hour.(0:5)
        rows = [(FERC714.PJM_RESPONDENT, t, v) for (t, v) in zip(july, [1.0, 2.0, 0.0, 4.0, 5.0, 6.0])]
        append!(rows, [(999, t, 100.0) for t in july])               # another planning area
        write_table(dir, rows)
        load = FERC714.prepare(dir, 2016, 2016)
        @test names(load) == ["time", "PJM"]
        @test first(load.time) == DateTime(2016, 7, 1, 4)
        @test load.PJM == [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]              # the 0 MW hour is interpolated
        dir2 = mktempdir()
        write_table(dir2, [(999, DateTime(2016, 7, 1, 5), 1.0)])
        @test_throws r"PJM" FERC714.prepare(dir2, 2016, 2016)
    end
end

@testset "EIA-930" begin
    utc_end(t) = Dates.format(t + Hour(1), "mm/dd/yyyy I:MM:SS p")
    """A subregion file with PJM's 20 subregions in the UTC hours beginning at `times` (zone k: 1000 + 10k + hour
    index), changed by `edits` (code, hour index) => value string, and a row of another balancing authority."""
    function write_eia930(path, times; edits=Dict())
        lines = ["\"Balancing Authority\",\"Data Date\",\"Hour Number\",\"Sub-Region\",\"Demand (MW)\"," *
                 "\"Local Time at End of Hour\",\"UTC Time at End of Hour\""]
        codes = sort(collect(keys(EIA930.SUBREGIONS)))
        for (i, t) in enumerate(times), (k, c) in enumerate(codes)
            v = get(edits, (c, i), string(1000 + 10k + i))
            push!(lines, "PJM,01/01/2000,1,$c,$v,01/01/2000 1:00:00 AM,$(utc_end(t))")
        end
        push!(lines, "CISO,01/01/2000,1,PGAE,5,01/01/2000 1:00:00 AM,$(utc_end(first(times)))")
        write(path, join(lines, "\n") * "\n")
    end

    @testset "half-years and file names" begin
        @test EIA930.halves(2018, 2019) == [(2018, 2), (2019, 1), (2019, 2)]
        @test EIA930.file_name(2019, 1) == "EIA930_SUBREGION_2019_Jan_Jun.csv"
        @test_throws r"July 2018" EIA930.download(2017, 2017, "/nonexistent")
        @test sort(collect(values(EIA930.SUBREGIONS))) == sort(EIA930.ZONES)
        w = NYLoadModel.read_neighbor_weights()
        @test Set(EIA930.ZONES) == Set(w.zone[startswith.(w.genx_zone, "PJM")])
    end

    @testset "screen" begin
        x = [100.0, 101, 300, 102, 103, 1e9, 100, NaN, 1, 99, 98]
        y = EIA930.screen(x)
        @test isnan(y[3])                                   # 25% above both neighbors
        @test isnan(y[6]) && isnan(y[9])                    # above 3 times, or below a third of, the median
        @test y[[1, 2, 4, 5, 7, 10, 11]] == x[[1, 2, 4, 5, 7, 10, 11]] && isnan(y[8])
        @test !any(isnan, EIA930.screen([100.0, 130, 160, 130, 100]))       # a rise over hours is kept
    end

    @testset "prepare: UTC hour beginning, the fall DST day, gaps and spikes" begin
        dir = mktempdir()
        # 4 November 2018: 05:00 and 06:00 UTC both end at 01:00 local time; 1 July 2018 comes before FIRST_HOUR
        fall = DateTime(2018, 11, 4, 3) .+ Hour.(0:5)
        write_eia930(joinpath(dir, EIA930.file_name(2018, 2)), [DateTime(2018, 7, 1, 4); fall];
                     edits=Dict(("PS", 3) => "", ("AE", 4) => "0", ("CE", 5) => "1600"))
        write_eia930(joinpath(dir, EIA930.file_name(2019, 1)), [DateTime(2019, 1, 15, 12)])
        write_eia930(joinpath(dir, EIA930.file_name(2019, 2)), [DateTime(2019, 7, 15, 12)])
        raw = EIA930.read_file(joinpath(dir, EIA930.file_name(2018, 2)))
        @test nrow(raw) == 7 * 20 && Set(raw.zone) == Set(EIA930.ZONES)
        @test raw.time[1] == DateTime(2018, 7, 1, 4)        # the hour ending at 05:00 UTC began at 04:00 UTC
        load = EIA930.prepare(dir, 2018, 2019)
        @test names(load) == ["time"; EIA930.ZONES]
        @test first(load.time) == DateTime(2018, 11, 4, 3) && last(load.time) == DateTime(2019, 7, 15, 12)
        k(c) = findfirst(==(c), sort(collect(keys(EIA930.SUBREGIONS))))
        row(t) = findfirst(==(t), load.time)
        r = row(DateTime(2018, 11, 4, 4))                   # the file's third hour
        @test load.PSEG[r] ≈ 1000 + 10k("PS") + 3            # a blank, interpolated
        @test load.AECO[r + 1] ≈ 1000 + 10k("AE") + 4        # 0 MW, interpolated
        @test load.COMED[r + 2] ≈ 1000 + 10k("CE") + 5       # a one-hour spike, interpolated
        @test load.DOM[r] == 1000 + 10k("DOM") + 3
        @test count(isnan, Matrix(load[1:6, EIA930.ZONES])) == 0
        @test load.DOM[row(DateTime(2019, 1, 15, 12))] == 1000 + 10k("DOM") + 1
        @test all(isnan, Vector(load[end - 1, EIA930.ZONES]))   # hours between the files have no rows
        bad = joinpath(dir, "bad.csv")
        write(bad, "<!doctype html>\n<html></html>\n")
        @test_throws r"not an EIA-930 data file" EIA930.read_file(bad)
        write_eia930(bad, fall[1:1]; edits=Dict())
        write(bad, read(bad, String) * "PJM,01/01/2000,1,OVEC,7,01/01/2000 1:00:00 AM,$(utc_end(fall[1]))\n")
        @test_throws r"OVEC" EIA930.read_file(bad)
    end
end

@testset "PJM" begin
    pjm_rows(times, zone, area, mw) = [Dict("datetime_beginning_utc" => t, "zone" => zone, "load_area" => area,
                                            "mw" => m, "is_verified" => true) for (t, m) in zip(times, mw)]
    function fake_api(items, calls)
        return function (params, key)
            push!(calls, copy(params))
            start = params["startRow"]
            return Dict("items" => items[start:min(end, start + params["rowCount"] - 1)], "totalRows" => length(items))
        end
    end

    @testset "api key required" begin
        withenv(PJM.KEY_VARIABLE => nothing) do
            @test_throws Regex(PJM.KEY_VARIABLE) PJM.api_key()
        end
    end

    @testset "fetch_year pages" begin
        items = pjm_rows(["2019-01-01T0$h:00:00" for h in 0:6], "PS", "PS", 0:6)
        calls = []
        df = PJM.fetch_year(2019, "k"; pause=0, fetch=fake_api(items, calls), log=_ -> nothing, rows_per_page=3)
        @test nrow(df) == 7 && names(df) == PJM.FIELDS
        @test [c["startRow"] for c in calls] == [1, 4, 7]
        @test calls[1]["datetime_beginning_utc"] == "2019-01-01 00:00 to 2019-12-31 23:59"
        short = (params, key) -> Dict("items" => [], "totalRows" => 5)
        @test_throws r"got 0 rows" PJM.fetch_year(2019, "k"; pause=0, fetch=short, log=_ -> nothing)
    end

    @testset "download and prepare" begin
        dir = mktempdir()
        hours = ["2019-01-01T$(lpad(h, 2, '0')):00:00" for h in 0:5]
        items = [pjm_rows(hours, "PL", "PLCO", [100.0, 101, 102, 103, 104, 105]);
                 pjm_rows(hours, "PL", "UGI", fill(10.0, 6));                    # a second load area in the zone
                 pjm_rows(hours[1:1], "CNCT", "AE", [50.0]);                     # an old zone label for AECO's AE
                 pjm_rows([hours[2]; hours[5:6]], "AE", "AECO", [51.0, 54, 55]);  # two hours missing
                 pjm_rows(hours, "EKPC", "EKPC", [0.0, 0, 0, 7, 7, 7]);           # 0 MW until it starts
                 pjm_rows(hours, "RTO", "RTO", fill(999.0, 6));                   # PJM's total, not a zone
                 pjm_rows(hours, "OVEC", "OVEC", fill(60.0, 6))]                  # left out
        calls = []
        withenv(PJM.KEY_VARIABLE => "k") do
            paths = PJM.download(2019, 2019, dir; pause=0, fetch=fake_api(items, calls), verbose=false)
            @test paths == [joinpath(dir, "hrl_load_metered_2019.csv")] && length(calls) == 1
            PJM.download(2019, 2019, dir; pause=0, fetch=fake_api(items, calls), verbose=false)
            @test length(calls) == 1                                    # the file is not downloaded again
        end
        load = PJM.prepare(dir, 2019, 2019)
        @test names(load) == ["time", "AECO", "PPL", "EKPC"]              # in ZONES' order
        @test first(load.time) == DateTime(2019, 1, 1) && nrow(load) == 6
        @test load.PPL ≈ [110, 111, 112, 113, 114, 115]
        @test load.AECO ≈ [50, 51, 52, 53, 54, 55]                        # gap interpolated
        @test all(isnan, load.EKPC[1:3]) && all(==(7), load.EKPC[4:6])
    end

    @testset "unknown and repeated load areas" begin
        dir = mktempdir()
        path = joinpath(dir, PJM.file_name(2019))
        hours = ["2019-01-01T00:00:00", "2019-01-01T01:00:00"]
        tbl(rows) = DataFrame([f => [r[f] for r in rows] for f in PJM.FIELDS])
        CSV.write(path, tbl(pjm_rows(hours, "XX", "NEWAREA", [1.0, 2.0])))
        @test_throws r"NEWAREA" PJM.prepare(dir, 2019, 2019)
        CSV.write(path, tbl([pjm_rows(hours, "AE", "AECO", [1.0, 2.0]); pjm_rows(hours[1:1], "CNCT", "AECO", [1.0])]))
        @test_throws r"twice" PJM.prepare(dir, 2019, 2019)
    end

    @testset "retry_seconds" begin
        @test PJM.retry_seconds("12", 0) == 12
        @test PJM.retry_seconds(nothing, 1) == 60
        @test PJM.retry_seconds("Wed, 21 Oct 2015 07:28:00 GMT", 0) == 30     # an HTTP date, not seconds
    end
end

@testset "NYISO" begin
    @test NYISO.month_stamps(2019, 2019)[[1, 12]] == ["20190101", "20191201"]
    @test NYISO.url("20190101") == "https://mis.nyiso.com/public/csv/palIntegrated/20190101palIntegrated_csv.zip"
end
