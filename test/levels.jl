using CSV
using JSON
using ZipArchives: ZipWriter, zip_writefile

const L = NYLoadModel

# Constant hourly series (MW) whose annual energy is known: 1,000 MW for 8,760 hours is 8.76 TWh.
flat(mw, n=8760) = fill(Float64(mw), n)
full_series() = Dict("base" => flat(20_000), "res" => flat(5_000), "com" => flat(1_000), "ev" => flat(2_000))
growth(; total=200.0, base_total=180.0, res=10.0, com=2.0, ev=8.0) =
    (total=total, base_total=base_total, increase=Dict("res" => res, "com" => com, "ev" => ev), year=2030,
     base_year=2018)

@testset "electrification levels" begin
    @testset "annual energy and capped levels" begin
        @test L.annual_twh(flat(1_000)) ≈ 8.76
        @test L.annual_twh(flat(1_000, 8784)) ≈ 8.76            # a leap year compares evenly
        @test L.capped_level(5.0, 10.0) == (0.5, 0.0)
        @test L.capped_level(15.0, 10.0) == (1.0, 5.0)          # energy above full adoption goes to the baseline
        @test L.capped_level(-1.0, 10.0) == (0.0, 0.0)
        @test L.capped_level(15.0, 10.0; cap=false) == (1.5, 0.0)  # cap=false, as for ev: no upper limit, no excess
        @test_throws ArgumentError L.capped_level(1.0, 0.0)
    end

    @testset "adoption fractions" begin
        @test L.Adoption(0.3).fraction == 0.3
        @test L.Adoption(2.4).fraction == 2.4      # allowed for ev; scenario_levels rejects it for res and com
        @test_throws ArgumentError L.Adoption(-0.1)
    end

    @testset "target_levels match the target's energy" begin
        full, g = full_series(), growth()
        target = flat(200e6 / 8760)                           # 200 TWh, EFS's model-year total, so scale = 1
        r = L.target_levels(target, full, g)
        @test r.scale ≈ 1.0
        @test r.levels["res"] ≈ 10 / 43.8
        @test r.levels["com"] ≈ 2 / 8.76
        @test r.levels["ev"] ≈ 8 / 17.52
        @test r.levels["base"] ≈ (200 - 20) / 175.2
        total = sum(r.levels[c] .* full[c] for c in L.LEVEL_KEYS)
        @test L.annual_twh(total) ≈ 200
        @test r.excess_twh == 0
        @test r.table.component == ["base", "res", "com", "ev", "total", "target"]
        @test r.table.twh[end - 1] ≈ r.table.twh[end]

        # an increase larger than full adoption caps the res level at 1; the baseline takes the rest
        r = L.target_levels(target, full, growth(res=50.0))
        @test r.levels["res"] == 1.0
        @test r.excess_twh ≈ 50 - 43.8
        @test r.levels["base"] ≈ (200 - 43.8 - 2 - 8) / 175.2
        @test L.annual_twh(sum(r.levels[c] .* full[c] for c in L.LEVEL_KEYS)) ≈ 200

        # the ev level is not capped: an EV increase larger than the series' energy stands for a larger fleet
        r = L.target_levels(target, full, growth(ev=30.0))
        @test r.levels["ev"] ≈ 30 / 17.52
        @test r.excess_twh == 0
        @test r.levels["base"] ≈ (200 - 10 - 2 - 30) / 175.2
        @test L.annual_twh(sum(r.levels[c] .* full[c] for c in L.LEVEL_KEYS)) ≈ 200

        # a target below EFS's total scales the EFS increases down with it
        r = L.target_levels(flat(100e6 / 8760), full, g)
        @test r.scale ≈ 0.5
        @test r.levels["res"] ≈ 5 / 43.8

        @test_throws ArgumentError L.target_levels(target, delete!(full_series(), "ev"), g)

        # a fixed EV energy: EFS without its EV increase is rescaled to the target less the EV energy
        r = L.target_levels(target, full, g; fixed_twh=Dict("ev" => 4.0))
        s = (200 - 4) / (200 - 8)
        @test r.scale ≈ s
        @test r.levels["ev"] ≈ 4 / 17.52
        @test r.levels["res"] ≈ s * 10 / 43.8
        @test r.levels["com"] ≈ s * 2 / 8.76
        @test L.annual_twh(sum(r.levels[c] .* full[c] for c in L.LEVEL_KEYS)) ≈ 200
        @test ismissing(r.table.efs_increase_twh[r.table.component .== "ev"][1])
        @test r.table.efs_increase_twh[r.table.component .== "res"][1] ≈ s * 10
        # a fixed res energy above full adoption is capped, with the excess in the baseline
        r = L.target_levels(target, full, g; fixed_twh=Dict("res" => 50.0))
        @test r.levels["res"] == 1.0
        @test r.excess_twh ≈ 50 - 43.8
        @test L.annual_twh(sum(r.levels[c] .* full[c] for c in L.LEVEL_KEYS)) ≈ 200
        @test_throws ArgumentError L.target_levels(target, full, g; fixed_twh=Dict("base" => 1.0))
        @test_throws ArgumentError L.target_levels(target, full, g; fixed_twh=Dict("ev" => -1.0))
        @test_throws ArgumentError L.target_levels(target, full, g; fixed_twh=Dict("ev" => 250.0))
    end

    @testset "scenario_levels" begin
        full, g = full_series(), growth()
        r = L.scenario_levels(res=L.Adoption(0.5), com=L.Adoption(0.25), ev=L.Adoption(1.0))
        @test r.levels == Dict("res" => 0.5, "com" => 0.25, "ev" => 1.0, "base" => 1.0)
        @test r.table === nothing
        @test L.scenario_levels(res=L.Adoption(0), com=L.Adoption(0), ev=L.Adoption(0), base=1.1).levels["base"] == 1.1

        # relative to EFS: the default scale is the baseline's energy over EFS's 2018 total
        r = L.scenario_levels(res=L.RelativeToEFS(1.0), com=L.RelativeToEFS(2.0), ev=L.Adoption(0.5);
                              full=full, growth=g)
        s = 175.2 / 180
        @test r.scale ≈ s
        @test r.levels["res"] ≈ s * 10 / 43.8
        @test r.levels["com"] ≈ s * 2 * 2 / 8.76
        @test r.levels["ev"] == 0.5
        @test r.levels["base"] ≈ s * (200 - 20) / 175.2           # EFS's growth in every other end use
        @test r.table.component[end] == "total"

        r = L.scenario_levels(res=L.RelativeToEFS(1.0), com=L.Adoption(0), ev=L.Adoption(0);
                              full=full, growth=g, scale=1.0)
        @test r.levels["res"] ≈ 10 / 43.8

        @test_throws ArgumentError L.scenario_levels(res=L.RelativeToEFS(1.0), com=L.Adoption(0), ev=L.Adoption(0))

        # an ev level above 1, given or from EFS; res and com stay at most 1
        @test L.scenario_levels(res=L.Adoption(0), com=L.Adoption(0), ev=L.Adoption(2.4)).levels["ev"] == 2.4
        @test_throws ArgumentError L.scenario_levels(res=L.Adoption(1.2), com=L.Adoption(0), ev=L.Adoption(0))
        r = L.scenario_levels(res=L.Adoption(0), com=L.Adoption(0), ev=L.RelativeToEFS(1.0);
                              full=full, growth=growth(ev=30.0), scale=1.0)
        @test r.levels["ev"] ≈ 30 / 17.52
        @test r.excess_twh == 0
        @test_throws ArgumentError L.scenario_levels(res=L.RelativeToEFS(1.0), com=L.Adoption(0), ev=L.Adoption(0);
                                                     growth=g)
        @test_throws ArgumentError L.scenario_levels(res=0.5, com=L.Adoption(0), ev=L.Adoption(0))
    end

    @testset "EFS energy and growth" begin
        dir = mktempdir()
        rows = DataFrame(Year=Int[], LocalHourID=Int[], Sector=String[], Subsector=String[], LoadMW=Float64[])
        for (y, heat, other) in ((2018, 100.0, 1_000.0), (2030, 300.0, 1_100.0)), h in 1:8760
            push!(rows, (y, h, "Residential", "space heating and cooling", heat))
            push!(rows, (y, h, "Industrial", "other", other))
        end
        path = joinpath(dir, "efs_ny.csv")
        CSV.write(path, rows)
        efs = L.read_efs(path)
        @test L.efs_energy(efs, 2018) ≈ 1_100 * 8760 / 1e6
        @test L.efs_energy(efs, 2030, [("Residential", "space heating and cooling")]) ≈ 300 * 8760 / 1e6
        @test_throws ArgumentError L.efs_energy(efs, 2050)
        g = L.efs_growth(efs, 2030)
        @test g.total ≈ 1_400 * 8760 / 1e6 && g.base_total ≈ 1_100 * 8760 / 1e6
        @test g.increase["res"] ≈ 200 * 8760 / 1e6
        @test g.increase["com"] == 0 && g.increase["ev"] == 0

        CSV.write(path, rows[rows.LocalHourID .!= 5, :])
        @test_throws ArgumentError L.read_efs(path)
    end

    @testset "EFS rows of several states in one pass" begin
        dir = mktempdir()
        zip = joinpath(dir, L.efs_zip_name("High", "Moderate"))
        header = "\"Electrification\",\"TechnologyAdvancement\",\"Year\",\"LocalHourID\",\"State\",\"Sector\"," *
                 "\"Subsector\",\"LoadMW\"\n"
        line(st, h, mw) = "\"High\",\"Moderate\",2018,$h,\"$st\",\"Commercial\",\"water heating\",$mw\n"
        body = join(line(st, h, 10h + k) for h in 1:2 for (k, st) in enumerate(("NY", "NJ", "DC", "PA")))
        ZipWriter(w -> zip_writefile(w, "EFSLoadProfile_High_Moderate.csv", Vector{UInt8}(header * body)), zip)
        outs = Dict(s => joinpath(dir, "out", "$s.csv") for s in ("NJ", "DC"))
        @test L.extract_efs_states(zip, outs) == outs
        @test read(outs["NJ"], String) == "Year,LocalHourID,Sector,Subsector,LoadMW\n" *
              "2018,1,Commercial,water heating,12\n2018,2,Commercial,water heating,22\n"
        @test readlines(outs["DC"])[2:end] ==
              ["2018,1,Commercial,water heating,13", "2018,2,Commercial,water heating,23"]
        ny = L.extract_efs_state(zip, "NY", joinpath(dir, "ny.csv"))
        @test ny == joinpath(dir, "ny.csv") && readlines(ny)[3] == "2018,2,Commercial,water heating,21"
        # a state with no rows: an error, and no file
        bad = Dict("PA" => joinpath(dir, "pa.csv"), "VT" => joinpath(dir, "vt.csv"))
        @test_throws ErrorException L.extract_efs_states(zip, bad)
        @test !any(isfile, values(bad)) && !any(p -> isfile(p * ".part"), values(bad))
        # download_efs returns the states' files, and downloads nothing when every file exists
        paths = Dict(s => joinpath(dir, L.efs_state_name("High", "Moderate", s)) for s in ("NY", "PA"))
        L.extract_efs_states(zip, paths)
        rm(zip)
        @test L.download_efs("High", "Moderate", dir; state=["NY", "PA"], verbose=false) == paths
        @test readlines(paths["PA"])[2] == "2018,1,Commercial,water heating,14"
        @test L.download_efs("High", "Moderate", dir; state="PA", verbose=false) == paths["PA"]
        @test L.download_efs("High", "Moderate", dir; state=["PA", "NY"], verbose=false) == paths
    end

    @testset "levels as load_scaling JSON" begin
        path = joinpath(mktempdir(), "sub", "levels.json")
        L.write_levels_json(path, Dict("base" => 1.023812, "res" => 0.20194, "com" => 1.0, "ev" => 0.549349))
        @test JSON.parsefile(path) == Dict("base" => 1.0238, "res" => 0.2019, "com" => 1.0, "ev" => 0.5493)
    end
end

@testset "levels command" begin
    @test L.parse_level_spec("40%") isa L.Adoption && L.parse_level_spec("40%").fraction ≈ 0.4
    @test L.parse_level_spec("efs").factor == 1.0
    @test L.parse_level_spec(" efs:1.5 ").factor == 1.5
    @test_throws ArgumentError L.parse_level_spec("0.4")

    out = joinpath(mktempdir(), "levels.json")
    redirect_stdout(devnull) do
        L.run_command(["levels", "--res", "40%", "--com", "25%", "--ev", "100%", "--out", out]; testing=true)
    end
    @test JSON.parsefile(out) == Dict("base" => 1.0, "res" => 0.4, "com" => 0.25, "ev" => 1.0)
    redirect_stdout(devnull) do
        L.run_command(["levels", "--res", "0%", "--com", "0%", "--ev", "50%", "--base", "1.05", "--out", out];
                      testing=true)
    end
    @test JSON.parsefile(out)["base"] == 1.05

    # a level relative to EFS needs EFS; --target sets every level and needs EFS to split it
    @test_throws ArgumentError L.run_command(["levels", "--res", "efs", "--com", "0%", "--ev", "0%", "--out", out];
                                             testing=true)
    @test_throws ArgumentError L.run_command(["levels", "--com", "0%", "--ev", "0%", "--out", out]; testing=true)
    @test_throws ArgumentError L.run_command(["levels", "--target", "t.csv", "--res", "40%", "--out", out];
                                             testing=true)
    # an ev level above 1 given directly; --ev-twh only with --target
    redirect_stdout(devnull) do
        L.run_command(["levels", "--res", "0%", "--com", "0%", "--ev", "240%", "--out", out]; testing=true)
    end
    @test JSON.parsefile(out)["ev"] == 2.4
    @test_throws ArgumentError L.run_command(["levels", "--res", "120%", "--com", "0%", "--ev", "0%", "--out", out];
                                             testing=true)
    @test_throws ArgumentError L.run_command(["levels", "--res", "0%", "--com", "0%", "--ev", "0%", "--ev-twh", "8",
                                              "--out", out]; testing=true)
end
