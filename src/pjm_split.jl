# Splitting PJM's total load between GenX's PJM_East and PJM_Rest by PJM_East's share of the total.
#
# PJM's network predicts PJM's total (regions.jl). EIA-930's subregion files give PJM's load by transmission zone from
# 18 September 2018 (eia930.jl), from which PJM_East's share of the total, East / (East + Rest), is modeled as
#
#     share = cell(month, hour, day type) + level(year) + slope(season) × (ΔT - climatology of ΔT)
#
# with month, hour and day type (weekday, Saturday, or Sunday or holiday) in Eastern time. The cells and each year's
# level are fitted together by least squares weighted by PJM's total load, so that the split keeps each cell's energy,
# on every hour with both regions' load; no temperature is needed for them, so they use every year of the files. The
# level is that of one year, by default the PJM network's last training year, since PJM_Rest's load has grown faster
# than PJM_East's since 2020 and the network's total is at that year's load level. The optional last term takes ΔT,
# PJM_East's temperature minus PJM_Rest's (`region_temperature`), as its departure from the mean of the same month and
# UTC hour over the temperature record's complete years; one slope per season (December to March, April and May with
# October and November, June to September) is fitted to the cells' residuals on the hours with both load and
# temperature (from 18 September 2018 to the end of TGW's historical run in 2019). PJM_Rest is the total minus
# PJM_East.

const DAY_TYPES = ("weekday", "Saturday", "Sunday or holiday")
const SEASON_OF_MONTH = (1, 1, 1, 2, 2, 3, 3, 3, 3, 2, 2, 1)       # 1 Dec-Mar, 2 Apr-May and Oct-Nov, 3 Jun-Sep
const SHARE_REGIONS = ("PJM_East", "PJM_Rest")

"""PJM_East's share of PJM's load by calendar cell and year, and optionally by temperature (see above)."""
struct ShareModel
    cells::Array{Float64, 3}         # month × hour (0-23, as 1-24) × day type, in the reference year
    levels::Dict{Int, Float64}       # each fitted year's level, relative to the reference (first) year
    year::Int                        # the year whose level the split uses
    timezone::String
    holidays::String
    slopes::Vector{Float64}          # share per K of ΔT's anomaly, by season; empty for no temperature term
    climatology::Matrix{Float64}     # month × UTC hour: mean ΔT (K), from which the anomaly is taken
    info::Dict{String, Any}
end

"""Month, hour (1-24) and day type (1-3) of each UTC time in `timezone`, with holidays from `holidays`."""
function share_cells(times::AbstractVector{DateTime}; timezone::AbstractString=NY_TZ, holidays::AbstractString="US")
    tz = TimeZone(timezone)
    lt = [local_time(t, tz) for t in times]
    dates = Date.(lt)
    hol = isempty(times) ? Set{Date}() : Set(holiday_dates(holidays, minimum(dates), maximum(dates)))
    dtype = map(dates) do d
        (d in hol || dayofweek(d) == Sunday) ? 3 : dayofweek(d) == Saturday ? 2 : 1
    end
    return month.(lt), hour.(lt) .+ 1, dtype, year.(lt)
end

"""
    east_share(load)

PJM_East's and PJM_Rest's load and PJM_East's share of their total, in the hours where every one of their transmission
zones has load: `time`, `PJM_East`, `PJM_Rest`, `total` and `share`. `load` is a table of transmission zones, such as
`EIA930.prepare`'s.
"""
function east_share(load::AbstractDataFrame)
    east = region_load(load, "PJM_East").PJM_East
    rest = region_load(load, "PJM_Rest").PJM_Rest
    out = DataFrame("time" => load.time, "PJM_East" => east, "PJM_Rest" => rest, "total" => east .+ rest)
    out = out[.!isnan.(out.total), :]
    out.share = out.PJM_East ./ out.total
    return out
end

"""ΔT, PJM_East's temperature minus PJM_Rest's (K), from zone temperatures: `time` and `dT`."""
function east_minus_rest(zone_temp::AbstractDataFrame)
    e = region_temperature(zone_temp, "PJM_East")
    r = region_temperature(zone_temp, "PJM_Rest")
    return DataFrame("time" => e.time, "dT" => e.PJM_East .- r.PJM_Rest)
end

"""Mean ΔT by month and UTC hour over the complete years of `zone_temp`."""
function dT_climatology(zone_temp::AbstractDataFrame)
    d = east_minus_rest(zone_temp)
    d = d[in(Set(complete_years(zone_temp))).(year.(d.time)), :]
    nrow(d) > 0 || throw(ArgumentError("the temperature record has no complete year"))
    c = zeros(12, 24)
    n = zeros(Int, 12, 24)
    for (t, x) in zip(d.time, d.dT)
        c[month(t), hour(t) + 1] += x
        n[month(t), hour(t) + 1] += 1
    end
    return c ./ n
end

"""ΔT's departure from `clim` at each of `times`, NaN where `zone_temp` has no temperature."""
function dT_anomaly(zone_temp::AbstractDataFrame, clim::AbstractMatrix, times::AbstractVector{DateTime})
    d = at_times(east_minus_rest(zone_temp), times).dT
    return [x - clim[month(t), hour(t) + 1] for (t, x) in zip(times, d)]
end

"""
    fit_share(load; zone_temp=nothing, year=maximum(REGIONS["PJM"].years), timezone=NY_TZ, holidays="US")

Fit PJM_East's share of PJM's load (see the top of this file) on the hours of `load` (a table of transmission zones,
such as `EIA930.prepare`'s; pass only the hours to fit on) in which both regions have load. `year` is the year whose
level the split uses; it must be one of the years fitted. With `zone_temp` (zone temperatures from
`neighbor-temperature`), the share also follows ΔT, fitted on the hours that have temperature too.
"""
function fit_share(load::AbstractDataFrame; zone_temp=nothing, year::Integer=maximum(REGIONS["PJM"].years),
                   timezone::AbstractString=NY_TZ, holidays::AbstractString="US")
    s = east_share(load)
    nrow(s) > 0 || throw(ArgumentError("no hours with load in every transmission zone"))
    m, h, d, y = share_cells(s.time; timezone, holidays)
    years = sort(unique(y))
    year in years || throw(ArgumentError("no hours in $year, whose level the split would use; fitted: $years"))
    # weighted least squares for 864 cells and a level for each year after the first
    ncell = 12 * 24 * 3
    cell = LinearIndices((12, 24, 3))[CartesianIndex.(m, h, d)]
    ypos = Dict(v => k for (k, v) in enumerate(years))
    p = ncell + length(years) - 1
    A, b = zeros(p, p), zeros(p)
    for (c, yy, w, x) in zip(cell, y, s.total, s.share)
        A[c, c] += w
        b[c] += w * x
        k = ypos[yy]
        k == 1 && continue
        j = ncell + k - 1
        A[c, j] += w; A[j, c] += w; A[j, j] += w
        b[j] += w * x
    end
    empty = findall(iszero, diag(A)[1:ncell])
    isempty(empty) || throw(ArgumentError("$(length(empty)) of the month, hour and day-type cells have no hours"))
    beta = Symmetric(A) \ b
    cells = reshape(beta[1:ncell], 12, 24, 3)
    levels = Dict(v => k == 1 ? 0.0 : beta[ncell + k - 1] for (k, v) in enumerate(years))
    fitted = beta[cell] .+ [levels[v] for v in y]
    info = Dict{String, Any}("hours" => nrow(s), "first_hour" => string(first(s.time)),
                             "last_hour" => string(last(s.time)),
                             "annual_share" => Dict(string(v) => sum(s.PJM_East[y .== v]) / sum(s.total[y .== v])
                                                    for v in years),
                             "rms_error" => sqrt(sum(s.total .* (s.share .- fitted) .^ 2) / sum(s.total)))
    slopes, clim = Float64[], zeros(12, 24)
    if zone_temp !== nothing
        clim = dT_climatology(zone_temp)
        anom = dT_anomaly(zone_temp, clim, s.time)
        ok = .!isnan.(anom)
        count(ok) > 0 || throw(ArgumentError("no hours with both load and temperature"))
        season = [SEASON_OF_MONTH[x] for x in month.(s.time)]
        r = s.share .- fitted
        slopes = map(1:3) do k
            sel = ok .& (season .== k)
            any(sel) || throw(ArgumentError("no hours with load and temperature in season $k"))
            sum(s.total[sel] .* anom[sel] .* r[sel]) / sum(s.total[sel] .* anom[sel] .^ 2)
        end
        info["temperature_hours"] = count(ok)
    end
    return ShareModel(cells, levels, year, timezone, holidays, slopes, clim, info)
end

"""
    predict_share(m, times; zone_temp=nothing, calendar_year=nothing, year=m.year)

PJM_East's share at the UTC hours `times`, at the level of `year`. With `calendar_year`, the calendar cells come from
the same positions in that year (`same_position`, as the series do), and `times` must be one standard year. A model
with a temperature term needs `zone_temp`, whose ΔT at `times` it uses.
"""
function predict_share(m::ShareModel, times::AbstractVector{DateTime}; zone_temp=nothing, calendar_year=nothing,
                       year::Integer=m.year)
    haskey(m.levels, year) || throw(ArgumentError("no level for $year; fitted: $(sort(collect(keys(m.levels))))"))
    cal = calendar_year === nothing ? times : same_position(times, calendar_year)
    mo, h, d, _ = share_cells(cal; timezone=m.timezone, holidays=m.holidays)
    share = [m.cells[a, b, c] for (a, b, c) in zip(mo, h, d)] .+ m.levels[year]
    if !isempty(m.slopes)
        zone_temp === nothing && throw(ArgumentError("this share model needs zone temperatures"))
        anom = dT_anomaly(zone_temp, m.climatology, times)
        any(isnan, anom) && throw(ArgumentError("missing temperature for some of the requested hours"))
        share .+= [m.slopes[SEASON_OF_MONTH[month(t)]] for t in times] .* anom
    end
    return share
end

"""
    split_pjm(total, m; zone_temp=nothing, calendar_year=nothing)

PJM_East's and PJM_Rest's load from PJM's total: `total` has `time` and a `PJM` column (MW); returns `time`,
`PJM_East` (the total times `predict_share`) and `PJM_Rest` (the rest).
"""
function split_pjm(total::AbstractDataFrame, m::ShareModel; zone_temp=nothing, calendar_year=nothing)
    s = predict_share(m, total.time; zone_temp, calendar_year)
    east = total.PJM .* s
    return DataFrame("time" => total.time, "PJM_East" => east, "PJM_Rest" => total.PJM .- east)
end

"""Write a share model to `path` (JSON), with the date and the Julia version."""
function save_share(path::AbstractString, m::ShareModel)
    d = Dict("kind" => "pjm_share", "cells" => [[collect(m.cells[a, :, c]) for a in 1:12] for c in 1:3],
             "levels" => Dict(string(k) => v for (k, v) in m.levels), "year" => m.year, "timezone" => m.timezone,
             "holidays" => m.holidays, "slopes" => m.slopes,
             "climatology" => [collect(m.climatology[a, :]) for a in 1:12], "info" => m.info,
             "day_types" => collect(DAY_TYPES), "saved" => string(today()), "julia_version" => string(VERSION))
    mkpath(dirname(abspath(path)))
    open(io -> JSON.json(io, d), path, "w")
    return path
end

"""Read a share model written by `save_share`."""
function load_share(path::AbstractString)
    d = JSON.parsefile(path)
    get(d, "kind", nothing) == "pjm_share" || throw(ArgumentError("$path is not a PJM share model"))
    cells = zeros(12, 24, 3)
    for c in 1:3, a in 1:12
        cells[a, :, c] = Float64.(d["cells"][c][a])
    end
    clim = permutedims(reduce(hcat, [Float64.(r) for r in d["climatology"]]))
    return ShareModel(cells, Dict(parse(Int, String(k)) => Float64(v) for (k, v) in d["levels"]), Int(d["year"]),
                      d["timezone"], d["holidays"], Float64.(d["slopes"]), clim,
                      Dict{String, Any}(String(k) => v for (k, v) in d["info"]))
end
