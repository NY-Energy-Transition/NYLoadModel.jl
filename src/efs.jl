# NREL's Electrification Futures Study (EFS) load profiles: hourly load by state, sector and subsector in 2012 weather,
# for 2018 and the model years 2020, 2024, 2030, 2040 and 2050. There are nine scenarios, one for each pair of an
# electrification level (Reference, Medium, High) and a pace of technology advancement (Slow, Moderate, Rapid). Each
# scenario is a zip of one CSV for all states (about 315 MB zipped, 2.7 GB unzipped), at
# https://data.nlr.gov/submissions/126 (doi:10.7799/1593122). `download_efs` keeps the rows of one state, or of
# several states in one pass through the zip.
#
# `EFS_END_USES` names the subsectors whose growth each of ACORN's electrification components stands for. Every other
# subsector's growth belongs to the baseline component.

using ZipArchives: ZipReader, zip_names, zip_openentry

const EFS_URL = "https://data.nlr.gov/system/files/126"
const EFS_ELECTRIFICATION = ("Reference", "Medium", "High")
const EFS_TECHNOLOGY = ("Slow", "Moderate", "Rapid")
const EFS_WEATHER_YEAR = 2012
const EFS_BASE_YEAR = 2018
const EFS_END_USES = Dict(
    "res" => [("Residential", "space heating and cooling"), ("Residential", "water heating")],
    "com" => [("Commercial", "space heating and cooling"), ("Commercial", "water heating")],
    "ev" => [("Transportation", "light-duty vehicles")])

efs_zip_name(electrification, technology) = "EFSLoadProfile_$(electrification)_$(technology).zip"
efs_state_name(electrification, technology, state) = "efs_$(lowercase(electrification))_$(lowercase(technology))_" *
                                                     "$(lowercase(state)).csv"

"""
    download_efs(electrification, technology, dir; state="NY", verbose=true)

Download one EFS scenario's zip to `dir` (kept if a complete copy is there), write its rows for `state` to
<dir>/efs_<electrification>_<technology>_<state>.csv, and return that file's path. `state` can also be a list of
states: the states whose files are not in `dir` are then written in one pass through the zip, and the result maps each
state to its file. A state's file is not rewritten if it exists, and the zip is not downloaded if every file exists.
"""
function download_efs(electrification::AbstractString, technology::AbstractString, dir::AbstractString;
                      state::Union{AbstractString, AbstractVector{<:AbstractString}}="NY", verbose::Bool=true)
    electrification in EFS_ELECTRIFICATION ||
        throw(ArgumentError("electrification must be one of $EFS_ELECTRIFICATION, not $(repr(electrification))"))
    technology in EFS_TECHNOLOGY ||
        throw(ArgumentError("technology must be one of $EFS_TECHNOLOGY, not $(repr(technology))"))
    states = state isa AbstractString ? [String(state)] : unique(String.(state))
    paths = Dict(s => joinpath(dir, efs_state_name(electrification, technology, s)) for s in states)
    todo = filter(s -> !isfile(paths[s]), states)
    if !isempty(todo)
        name = efs_zip_name(electrification, technology)
        zip = download_first([("$EFS_URL/$name", joinpath(dir, name))]; verbose)
        zip === nothing && error("$EFS_URL/$name: no such file")
        verbose && println("writing the rows of $(join(todo, ", ")) from $(basename(zip))")
        extract_efs_states(zip, Dict(s => paths[s] for s in todo))
    end
    return state isa AbstractString ? paths[only(states)] : paths
end

"""
    extract_efs_state(zip, state, out)

Write the rows of `state` in an EFS zip's CSV to `out`, keeping the columns Year, LocalHourID, Sector, Subsector and
LoadMW, and return `out`.
"""
extract_efs_state(zip::AbstractString, state::AbstractString, out::AbstractString) =
    extract_efs_states(zip, Dict(String(state) => String(out)))[state]

"""The `k`th comma-separated field of `line`."""
function nth_field(line::AbstractString, k::Integer)
    start = firstindex(line)
    for _ in 1:(k - 1)
        i = findnext(',', line, start)
        i === nothing && return SubString(line, 1, 0)
        start = nextind(line, i)
    end
    stop = findnext(',', line, start)
    return SubString(line, start, stop === nothing ? lastindex(line) : prevind(line, stop))
end

"""
    extract_efs_states(zip, outs)

Write the rows of each state in an EFS zip's CSV to its file, in one pass through the zip: `outs` maps a state's
postal code to its file. Each file keeps the columns Year, LocalHourID, Sector, Subsector and LoadMW. Returns `outs`.
A state with no rows is an error, and then no file is written.
"""
function extract_efs_states(zip::AbstractString, outs::AbstractDict{<:AbstractString, <:AbstractString})
    z = ZipReader(read(zip))
    names_ = [n for n in zip_names(z) if endswith(lowercase(n), ".csv")]
    length(names_) == 1 || error("$zip: expected one CSV, found $(length(names_))")
    io = zip_openentry(z, only(names_))
    header = split(replace(readline(io), "\"" => ""), ",")
    col(name) = something(findfirst(==(name), header), 0)
    cols = col.(["Year", "LocalHourID", "State", "Sector", "Subsector", "LoadMW"])
    any(==(0), cols) && error("$zip: unexpected columns $header")
    is, keep = cols[3], cols[[1, 2, 4, 5, 6]]
    files = Dict{String, IO}()
    counts = Dict{String, Int}(s => 0 for s in keys(outs))
    try
        for (s, out) in outs
            mkpath(dirname(abspath(out)))
            files[s] = open(out * ".part", "w")
            println(files[s], "Year,LocalHourID,Sector,Subsector,LoadMW")
        end
        for line in eachline(io)
            s = strip(nth_field(line, is), '"')          # cheap test before splitting the line
            haskey(files, s) || continue
            fields = split(line, ",")
            println(files[s], join((strip(fields[k], '"') for k in keep), ","))
            counts[s] += 1
        end
    finally
        foreach(close, values(files))
        close(io)
    end
    none = sort([s for (s, n) in counts if n == 0])
    if !isempty(none)
        foreach(out -> rm(out * ".part"; force=true), values(outs))
        error("$zip: no rows for state$(length(none) > 1 ? "s" : "") $(join(none, ", "))")
    end
    for out in values(outs)
        mv(out * ".part", out; force=true)
    end
    return outs
end

"""
    read_efs(path)

One state's EFS profiles (from `download_efs`): Year, LocalHourID (1-8760, local standard time), Sector, Subsector
and LoadMW.
"""
function read_efs(path::AbstractString)
    t = CSV.read(path, DataFrame; types=Dict(:Sector => String, :Subsector => String))
    for (y, g) in pairs(groupby(t, "Year"))
        n = length(unique(g.LocalHourID))
        n == 8760 || throw(ArgumentError("$path: $(y.Year) has $n hours, not 8760"))
    end
    return t
end

"""Annual EFS energy (TWh) in `year`, over all subsectors or over the given (sector, subsector) pairs."""
function efs_energy(efs::AbstractDataFrame, year::Integer, pairs=nothing)
    rows = efs[efs.Year .== year, :]
    nrow(rows) > 0 || throw(ArgumentError("EFS has no year $year; it has $(sort(unique(efs.Year)))"))
    pairs === nothing && return sum(rows.LoadMW) / 1e6
    keep = Set(pairs)
    return sum(r.LoadMW for r in eachrow(rows) if (r.Sector, r.Subsector) in keep; init=0.0) / 1e6
end

"""
    efs_growth(efs, year; base_year=EFS_BASE_YEAR)

EFS's New York energy (TWh, 2012 weather): `total` in `year`, `base_total` in `base_year`, and the increase from
`base_year` to `year` in the end uses of each electrification component (`EFS_END_USES`: res, com, ev).
"""
function efs_growth(efs::AbstractDataFrame, year::Integer; base_year::Integer=EFS_BASE_YEAR)
    increase = Dict(c => efs_energy(efs, year, p) - efs_energy(efs, base_year, p) for (c, p) in EFS_END_USES)
    return (total=efs_energy(efs, year), base_total=efs_energy(efs, base_year), increase=increase, year=year,
            base_year=base_year)
end

# The neighbors' EV load from EFS: the increase in each state's light-duty-vehicle load from 2018 to a model year,
# summed over a region's states, as an hourly series on ACORN's calendar. EFS's hours are each state's local standard
# time in 2012: 8,760 hours from Sunday 1 January to 30 December, 29 February included (the weekday pattern of its
# commercial load runs through February without a break).

"""Hours from UTC of each state's local standard time, in which EFS's LocalHourID counts: the states of New York's
neighbor regions and New York itself. Illinois is on Central time, the others on Eastern."""
const EFS_UTC_OFFSET = merge(Dict(s => -5 for s in ("NY", "CT", "MA", "ME", "NH", "RI", "VT", "NJ", "DE", "MD", "DC",
                                                   "PA", "OH", "WV", "VA")), Dict("IL" => -6))

"""
    efs_hours(offset; calendar_year=SIENNA_YEAR)

For each of `calendar_year`'s standard hours (UTC), the EFS hour (LocalHourID) of the same local standard time, for a
state `offset` hours from UTC, on an EFS day of the same weekday. Day d of the calendar year (counting from 0) takes
EFS's day d + s, where s (0 to 6) is the number of days from 1 January 2012 to the first day of 2012 with the weekday
of the calendar year's 1 January; past 30 December 2012, it takes the day a week earlier. The local hours before 1
January and after 31 December wrap around the year, as the other series do.
"""
function efs_hours(offset::Integer; calendar_year::Integer=SIENNA_YEAR)
    isleapyear(calendar_year) &&
        throw(ArgumentError("$calendar_year is a leap year, whose standard hours skip a day of the week"))
    shift = mod(dayofweek(Date(calendar_year, 1, 1)) - dayofweek(Date(EFS_WEATHER_YEAR, 1, 1)), 7)
    hours = Vector{Int}(undef, 8760)
    for k in 1:8760
        d, h = divrem(mod(k - 1 + offset, 8760), 24)        # the local hour's day and hour in the calendar year
        e = d + shift
        e >= 365 && (e -= 7)                                # EFS ends on 30 December 2012, day 364
        hours[k] = 24e + h + 1
    end
    return hours
end

"""
    efs_ev_increase(efs, year; base_year=EFS_BASE_YEAR)

One state's EFS light-duty-vehicle load (`EFS_END_USES`' ev) in `year` less that in `base_year`, in MW, by EFS hour
(LocalHourID 1 to 8,760). `efs` is the state's profiles (`read_efs`).
"""
function efs_ev_increase(efs::AbstractDataFrame, year::Integer; base_year::Integer=EFS_BASE_YEAR)
    for y in (year, base_year)
        any(==(y), efs.Year) || throw(ArgumentError("EFS has no year $y; it has $(sort(unique(efs.Year)))"))
    end
    ev = Set(EFS_END_USES["ev"])
    out = zeros(8760)
    for r in eachrow(efs)
        (r.Sector, r.Subsector) in ev || continue
        r.Year == year && (out[r.LocalHourID] += r.LoadMW)
        r.Year == base_year && (out[r.LocalHourID] -= r.LoadMW)
    end
    return out
end

"""
    neighbor_ev(efs, states, year; base_year=EFS_BASE_YEAR, pinned=String[], calendar_year=SIENNA_YEAR)

The neighbor regions' EV load from EFS, hourly in MW on `calendar_year`'s standard hours (UTC). For each region of
`states` (pairs of a region and its states' postal codes), the increase in EFS's light-duty-vehicle load from
`base_year` to `year` (`efs_ev_increase`), summed over its states, each state's hours placed by its UTC offset
(`EFS_UTC_OFFSET`) and EFS's days matched by weekday (`efs_hours`). `efs` maps each state, New York included, to its
profiles: a table from `read_efs`, or the path of a file from `download_efs`.

Each region in `pinned` (such as IESO, which EFS does not cover) takes New York's EV load per unit of New York's load:
New York's increase in each hour divided by New York's mean EFS load in `base_year`, which `write_neighbor_ev`
multiplies by the region's mean load.

Returns `mw` (a table: `datetime`, then one column per region of `states`) and `per_unit` (`datetime`, then one
column per region of `pinned`).
"""
function neighbor_ev(efs::AbstractDict, states, year::Integer; base_year::Integer=EFS_BASE_YEAR,
                     pinned=String[], calendar_year::Integer=SIENNA_YEAR)
    profiles(s) = (haskey(efs, s) || throw(ArgumentError("no EFS profiles for state $s"));
                   efs[s] isa AbstractString ? read_efs(efs[s]) : efs[s])
    function utc_increase(s, p)
        haskey(EFS_UTC_OFFSET, s) || throw(ArgumentError("no UTC offset for state $s (EFS_UTC_OFFSET)"))
        return efs_ev_increase(p, year; base_year)[efs_hours(EFS_UTC_OFFSET[s]; calendar_year)]
    end
    times = standard_hours(calendar_year)
    mw = DataFrame("datetime" => times)
    for (region, sts) in states
        mw[!, region] = sum(utc_increase(s, profiles(s)) for s in sts)
    end
    per_unit = DataFrame("datetime" => times)
    if !isempty(pinned)
        ny = profiles("NY")
        base_mean = efs_energy(ny, base_year) * 1e6 / 8760               # MW
        unit = utc_increase("NY", ny) ./ base_mean
        for region in pinned
            per_unit[!, region] = copy(unit)
        end
    end
    return (mw=mw, per_unit=per_unit)
end

"""
    write_neighbor_ev(ev, load_dir, years, out_dir; verbose=true)

Write <out_dir>/neighbor_ev_<y>.csv for each weather year `y` in `years`: `datetime` (the 2019 calendar, as in
neighbor_load_<y>.csv), then each column of <load_dir>/neighbor_load_<y>.csv, in its order, with the region's EV load
in MW. `ev` is from `neighbor_ev`: a region of `ev.mw` takes that column, the same in every year; a region of
`ev.per_unit` takes that column times the region's mean load in neighbor_load_<y>.csv. Also writes
<out_dir>/neighbor_ev_summary.csv with each year's and region's annual energy (TWh) and peak (MW), which it returns.
"""
function write_neighbor_ev(ev, load_dir::AbstractString, years, out_dir::AbstractString; verbose::Bool=true)
    rows = DataFrame(year=Int[], region=String[], twh=Float64[], peak_mw=Float64[])
    mkpath(out_dir)
    for y in years
        path = joinpath(load_dir, "neighbor_load_$y.csv")
        isfile(path) || throw(ArgumentError("no $path: write the neighbors' load first"))
        load = CSV.read(path, DataFrame)
        nrow(load) == 8760 || throw(ArgumentError("$path has $(nrow(load)) rows, not 8760"))
        df = DataFrame("datetime" => ev.mw.datetime)
        for r in names(load)
            r == "datetime" && continue
            if r in names(ev.mw)
                df[!, r] = ev.mw[!, r]
            elseif r in names(ev.per_unit)
                df[!, r] = ev.per_unit[!, r] .* (sum(load[!, r]) / nrow(load))
            else
                throw(ArgumentError("$path: no EV load for $r (neither from EFS nor pinned to New York's)"))
            end
            push!(rows, (y, r, sum(df[!, r]) / 1e6, maximum(df[!, r])))
        end
        CSV.write(joinpath(out_dir, "neighbor_ev_$y.csv"), df; dateformat="yyyy-mm-dd HH:MM:SS")
        verbose && println("$y: EV " * join(["$(r.region) $(round(r.twh; digits=1)) TWh"
                                             for r in eachrow(rows) if r.year == y], ", "))
    end
    CSV.write(joinpath(out_dir, "neighbor_ev_summary.csv"), rows)
    return rows
end
