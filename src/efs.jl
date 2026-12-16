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
