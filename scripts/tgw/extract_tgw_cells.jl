# Hourly 2 m air temperature (T2) at chosen TGW grid cells, for one TGW experiment.
#
# Usage, from the repository root, after instantiating this folder's environment once
# (julia --project=scripts/tgw -e 'using Pkg; Pkg.instantiate()'):
#   julia --project=scripts/tgw scripts/tgw/extract_tgw_cells.jl <TGW directory> <experiment> <cell table> \
#       <out .parquet> [--max-files N]
# scripts/slurm/neighbor_temperature.sbatch runs it, then `neighbor-temperature`, for each of TGW's nine experiments.
#
# <TGW directory> holds one folder per experiment (e.g. historical_1980_2019, rcp85hotter_2060_2099), each with weekly
# files hourly/tgw_wrf_<scenario>_hourly_<start>.nc. <cell table> is src/data/neighbor_weights.csv, or any CSV with
# columns x and y holding WRF's 1-based west_east and south_north indices; every distinct (x, y) in it is extracted.
# --max-files reads only the first N files, for a quick test.
#
# Writes a time column (WRF's Times, in UTC, stored without a time zone) and one Float32 column per cell, named
# x<x>_y<y>, in degrees C, with the cells in order of y, then x. TGW's weekly files do not overlap (each runs from 01:00
# on its start date to 00:00 on the next file's start date), but if an hour does appear in two files, the value from
# the file whose name sorts first is kept. The run stops if T2's units are not K or if any value it extracts is
# missing. It prints the number of gaps in the hourly index and the first ten, without stopping. Each file is read
# whole into memory and opened from there, so that a shared file system serves one sequential read per weekly file
# rather than many reads of T2's chunks.

using CSV
using DataFrames
using Dates
using NCDatasets
using Parquet2

const WRF_TIME = dateformat"yyyy-mm-dd_HH:MM:SS"
const TGW_FILE = r"^tgw_wrf_.*_hourly_.*\.nc$"
const USAGE = "usage: extract_tgw_cells.jl <TGW directory> <experiment> <cell table> <out .parquet> [--max-files N]"

"""The distinct cells (x, y) of the table at `path`, in order of y, then x, with their column names x<x>_y<y>."""
function cell_table(path)
    cells = sort!(unique(CSV.read(path, DataFrame; select=[:x, :y])), [:y, :x])
    cells.name = string.("x", cells.x, "_y", cells.y)
    return cells
end

"""Times (UTC) and T2 in degrees C at the cells (`xi`, `yi`) as an (hours, cells) Float32 matrix, NaN where a value is
missing, from one weekly file, read whole into `bytes` (reused from file to file)."""
function read_file(path, xi, yi, bytes)
    resize!(bytes, filesize(path))
    open(io -> read!(io, bytes), path)
    NCDataset(path, "r"; memory=bytes) do ds
        raw = ds["Times"].var[:, :]
        times = [DateTime(String(raw[:, h]), WRF_TIME) for h in axes(raw, 2)]
        t2 = ds["T2"]
        units = get(t2.attrib, "units", nothing)
        units == "K" || error("$path: T2's units are $(repr(units)), not \"K\"")
        (x0, x1), (y0, y1) = extrema(xi), extrema(yi)
        return times, cell_values(t2[x0:x1, y0:y1, :], xi, yi, x0, y0, NCDatasets.fillvalue(eltype(t2.var)))
    end
end

"""The (hours, cells) matrix of T2 in degrees C from its box: NaN where a value is missing (its _FillValue) or equals
`fill`, the netCDF fill value of values never written. A separate function, so that the loop is compiled for the box's
element type."""
function cell_values(box, xi, yi, x0, y0, fill)
    m = Matrix{Float32}(undef, size(box, 3), length(xi))
    for (c, (i, j)) in enumerate(zip(xi, yi)), h in axes(box, 3)
        v = box[i - x0 + 1, j - y0 + 1, h]
        m[h, c] = ismissing(v) || v == fill ? NaN32 : Float32(v) - 273.15f0
    end
    return m
end

function main(args)
    args = copy(args)
    max_files = nothing
    k = findfirst(==("--max-files"), args)
    if k !== nothing
        k < length(args) || error(USAGE)
        max_files = parse(Int, args[k + 1])
        deleteat!(args, k:k + 1)
    end
    length(args) == 4 || error(USAGE)
    tgw, experiment, table, out = args
    folder = joinpath(tgw, experiment, "hourly")
    files = sort(filter(f -> occursin(TGW_FILE, f), readdir(folder)))
    isempty(files) && error("no tgw_wrf_*_hourly_*.nc files in $folder")
    max_files === nothing || (files = first(files, max_files))
    cells = cell_table(table)
    println("$experiment: $(length(files)) files, $(nrow(cells)) cells")

    bytes = UInt8[]
    times = DateTime[]
    blocks = Matrix{Float32}[]
    start = time()
    for (k, f) in enumerate(files)
        t, v = read_file(joinpath(folder, f), cells.x, cells.y, bytes)
        append!(times, t)
        push!(blocks, v)
        if k % 100 == 1 || k == length(files)
            println("  $k/$(length(files)) $f ($(round(Int, time() - start)) s)")
        end
    end
    first_of_each = unique(i -> times[i], eachindex(times))   # the first file's value of an hour in two files
    rows = first_of_each[sortperm(times[first_of_each])]
    values = reduce(vcat, blocks)[rows, :]
    times = times[rows]
    n_missing = count(isnan, values)
    n_missing == 0 || error("$n_missing missing values in T2")

    steps = diff(times)
    gaps = findall(!=(Hour(1)), steps)
    println("$(length(times)) hours, $(first(times)) to $(last(times)) UTC; $(length(gaps)) gaps in the hourly index")
    for g in first(gaps, 10)
        println("  gap of $(Dates.canonicalize(steps[g])) before $(times[g + 1])")
    end

    df = DataFrame(values, cells.name)
    insertcols!(df, 1, "time" => times)
    mkpath(dirname(abspath(out)))
    part = out * ".part"
    Parquet2.writefile(part, df; compression_codec=Dict(c => :zstd for c in names(df)))
    mv(part, out; force=true)
    println("wrote $out")
end

if abspath(PROGRAM_FILE) == @__FILE__
    main(ARGS)
end
