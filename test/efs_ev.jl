# The neighbors' EV load from EFS: EFS's hours on ACORN's calendar, and each region's increase in light-duty-vehicle
# load from 2018, from synthetic state files.

using CSV

const E = NYLoadModel

"""Write a state's EFS file: light-duty vehicles at `ldv(y, h)` MW and other load at `other` MW in each hour of 2018
and 2040."""
function ev_state_file(dir, state, ldv; other=1_000.0)
    path = joinpath(dir, "efs_$(lowercase(state)).csv")
    open(path, "w") do io
        println(io, "Year,LocalHourID,Sector,Subsector,LoadMW")
        for y in (2018, 2040), h in 1:8760
            println(io, "$y,$h,Transportation,light-duty vehicles,$(ldv(y, h))")
            println(io, "$y,$h,Industrial,other,$other")
        end
    end
    return path
end

@testset "neighbors' EV from EFS" begin
    @testset "EFS's hours on ACORN's calendar, by weekday" begin
        efs_time(e) = DateTime(2012, 1, 1) + Hour(e - 1)        # EFS's hours: 2012, 29 February included
        for offset in (-5, -6)
            idx = E.efs_hours(offset)
            utc = E.standard_hours(2019)
            local_ = [t + Hour(offset) + (year(t + Hour(offset)) < 2019 ? Year(1) : Year(0)) for t in utc]  # wrapped
            @test length(idx) == 8760 && all(in(1:8760), idx)
            @test all(hour.(efs_time.(idx)) .== hour.(local_))
            @test all(dayofweek.(efs_time.(idx)) .== dayofweek.(local_))
            # within a week of the same date, wrapping at the ends of the year
            gap = [abs(dayofyear(efs_time(e)) - dayofyear(t)) for (e, t) in zip(idx, local_)]
            @test maximum(gap) <= 7
        end
        idx = E.efs_hours(-5)
        @test idx[6] == 2 * 24 + 1                 # 1 January 2019, 00:00 EST (Tuesday): 3 January 2012
        @test idx[1] == 359 * 24 + 19 + 1          # 31 December 2018, 19:00 EST: as 31 December 2019, a Tuesday
        @test_throws ArgumentError E.efs_hours(-5; calendar_year=2020)
    end

    dir = mktempdir()
    ramp(h) = (h - 1) % 24                                  # 0 to 23 MW over each local day
    paths = Dict("NY" => ev_state_file(dir, "NY", (y, h) -> y == 2018 ? 10.0 : 10.0 + 2ramp(h)),
                 "NJ" => ev_state_file(dir, "NJ", (y, h) -> y == 2018 ? 5.0 : 5.0 + ramp(h)),
                 "DE" => ev_state_file(dir, "DE", (y, h) -> y == 2018 ? 0.0 : 100.0),
                 "IL" => ev_state_file(dir, "IL", (y, h) -> y == 2018 ? 1.0 : 1.0 + ramp(h)))

    @testset "each state's increase, at its UTC offset" begin
        @test E.efs_ev_increase(E.read_efs(paths["NJ"]), 2040)[1:3] == [0.0, 1.0, 2.0]
        @test_throws ArgumentError E.efs_ev_increase(E.read_efs(paths["NJ"]), 2030)
        ev = E.neighbor_ev(paths, ["East" => ["NJ", "DE"], "West" => ["IL"]], 2040; pinned=["IESO"])
        @test names(ev.mw) == ["datetime", "East", "West"] && nrow(ev.mw) == 8760
        @test ev.mw.datetime == E.standard_hours(2019)
        local_hour(offset) = hour.(ev.mw.datetime .+ Hour(offset))
        @test ev.mw.East == 100.0 .+ local_hour(-5)          # NJ's ramp in Eastern time, plus DE's flat 100 MW
        @test ev.mw.West == Float64.(local_hour(-6))         # Illinois in Central time
        # IESO: New York's increase per MW of New York's mean 2018 load (1,010 MW)
        @test names(ev.per_unit) == ["datetime", "IESO"]
        @test ev.per_unit.IESO ≈ 2 .* local_hour(-5) ./ 1_010
        @test_throws ArgumentError E.neighbor_ev(paths, ["East" => ["PA"]], 2040)            # no profiles
        @test_throws ArgumentError E.neighbor_ev(Dict("TX" => paths["IL"]), ["South" => ["TX"]], 2040)  # no offset
    end

    @testset "neighbor_ev_<year>.csv beside the neighbors' load" begin
        ev = E.neighbor_ev(paths, ["East" => ["NJ", "DE"], "West" => ["IL"]], 2040; pinned=["IESO"])
        load_dir, out = mktempdir(), mktempdir()
        for (y, ieso) in ((2001, 2_000.0), (2002, 3_000.0))
            CSV.write(joinpath(load_dir, "neighbor_load_$y.csv"),
                      DataFrame(datetime=E.standard_hours(2019), West=1.0, IESO=ieso, East=1.0);
                      dateformat="yyyy-mm-dd HH:MM:SS")
        end
        summary = E.write_neighbor_ev(ev, load_dir, [2001, 2002], out; verbose=false)
        f = CSV.read(joinpath(out, "neighbor_ev_2002.csv"), DataFrame)
        @test names(f) == ["datetime", "West", "IESO", "East"]
        @test readline(joinpath(out, "neighbor_ev_2002.csv")) == "datetime,West,IESO,East"
        @test split(readlines(joinpath(out, "neighbor_ev_2002.csv"))[2], ",")[1] == "2019-01-01 00:00:00"
        @test f.East == ev.mw.East && f.West == ev.mw.West                  # the same every year
        @test f.IESO ≈ ev.per_unit.IESO .* 3_000                            # IESO's mean load in 2002
        @test CSV.read(joinpath(out, "neighbor_ev_2001.csv"), DataFrame).IESO ≈ ev.per_unit.IESO .* 2_000
        @test nrow(summary) == 6 && isfile(joinpath(out, "neighbor_ev_summary.csv"))
        @test summary[(summary.year .== 2001) .& (summary.region .== "East"), :twh][1] ≈ sum(ev.mw.East) / 1e6
        CSV.write(joinpath(load_dir, "neighbor_load_2003.csv"), DataFrame(datetime=E.standard_hours(2019), North=1.0))
        @test_throws ArgumentError E.write_neighbor_ev(ev, load_dir, [2003], out; verbose=false)
        @test_throws ArgumentError E.write_neighbor_ev(ev, load_dir, [2004], out; verbose=false)
    end
end
