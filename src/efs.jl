# NREL's Electrification Futures Study (EFS) load profiles: hourly load by state, sector and subsector in 2012 weather,
# for 2018 and the model years 2020, 2024, 2030, 2040 and 2050. There are nine scenarios, one for each pair of an
# electrification level (Reference, Medium, High) and a pace of technology advancement (Slow, Moderate, Rapid). Each
# scenario is a zip of one CSV for all states (about 315 MB zipped, 2.7 GB unzipped), at
# https://data.nlr.gov/submissions/126 (doi:10.7799/1593122). `download_efs` keeps one state's rows.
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
<dir>/efs_<electrification>_<technology>_<state>.csv, and return that file's path. The state file is not rewritten if
it exists.
"""
function download_efs(electrification::AbstractString, technology::AbstractString, dir::AbstractString;
                      state::AbstractString="NY", verbose::Bool=true)
    electrification in EFS_ELECTRIFICATION ||
        throw(ArgumentError("electrification must be one of $EFS_ELECTRIFICATION, not $(repr(electrification))"))
    technology in EFS_TECHNOLOGY ||
        throw(ArgumentError("technology must be one of $EFS_TECHNOLOGY, not $(repr(technology))"))
    out = joinpath(dir, efs_state_name(electrification, technology, state))
    isfile(out) && return out
    name = efs_zip_name(electrification, technology)
    zip = download_first([("$EFS_URL/$name", joinpath(dir, name))]; verbose)
    zip === nothing && error("$EFS_URL/$name: no such file")
    verbose && println("writing $(basename(out)) from $(basename(zip))")
    return extract_efs_state(zip, state, out)
end

"""
    extract_efs_state(zip, state, out)

Write the rows of `state` in an EFS zip's CSV to `out`, keeping the columns Year, LocalHourID, Sector, Subsector and
LoadMW, and return `out`.
"""
function extract_efs_state(zip::AbstractString, state::AbstractString, out::AbstractString)
    z = ZipReader(read(zip))
    names_ = [n for n in zip_names(z) if endswith(lowercase(n), ".csv")]
    length(names_) == 1 || error("$zip: expected one CSV, found $(length(names_))")
    io = zip_openentry(z, only(names_))
    header = split(replace(readline(io), "\"" => ""), ",")
    col(name) = something(findfirst(==(name), header), 0)
    cols = col.(["Year", "LocalHourID", "State", "Sector", "Subsector", "LoadMW"])
    any(==(0), cols) && error("$zip: unexpected columns $header")
    is, keep = cols[3], cols[[1, 2, 4, 5, 6]]
    quoted = "\"$state\""
    n = 0
    mkpath(dirname(abspath(out)))
    open(out * ".part", "w") do f
        println(f, "Year,LocalHourID,Sector,Subsector,LoadMW")
        for line in eachline(io)
            occursin(quoted, line) || continue                 # cheap test before splitting the line
            fields = split(line, ",")
            strip(fields[is], '"') == state || continue
            println(f, join((strip(fields[k], '"') for k in keep), ","))
            n += 1
        end
    end
    close(io)
    n > 0 || (rm(out * ".part"); error("$zip: no rows for state $state"))
    mv(out * ".part", out; force=true)
    return out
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
