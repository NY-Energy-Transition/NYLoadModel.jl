# The electrification level: how much of the full-adoption building load a scenario takes, by sector and zone.
#
# A level of 1 means every building in the NYISO region has the upgrade package. The level for a model year is set by
# the scenario: a faster pace of electrification is a higher level reached by that year. Levels can be one number per
# sector or one per zone, and `calibrate_levels` derives them from target annual increments (for example the EFS
# electrification scenarios behind a GenX case, which use 2012 weather, so calibrate in the 2012 weather year).
#
# Levels are a Dict from zone to level; full-adoption load is a table with `time` and one column per zone.

"""The same level in every zone."""
statewide(level::Real, zones=ZONES) = Dict(z => Float64(level) for z in zones)

zone_columns(df) = [c for c in names(df) if c != "time"]

"""
    calibrate_levels(full_adoption, target_twh)

Levels that make the annual increment equal the target. `full_adoption` is hourly load at full adoption (MW) by zone,
for one year of the calibration weather. `target_twh` is a number (statewide TWh: one level for every zone) or a Dict
of TWh by zone (one level per zone; zones not given keep level 0).
"""
function calibrate_levels(full_adoption::AbstractDataFrame, target_twh)
    zones = zone_columns(full_adoption)
    energy = Dict(z => sum(full_adoption[!, z]) / 1e6 for z in zones)     # MWh -> TWh
    if target_twh isa Real
        total = sum(values(energy))
        total > 0 || throw(ArgumentError("full-adoption energy is not positive"))
        return statewide(target_twh / total, zones)
    end
    target = Dict(z => Float64(get(target_twh, z, 0.0)) for z in zones)
    bad = [z for z in zones if target[z] > 0 && energy[z] <= 0]
    isempty(bad) || throw(ArgumentError("zones $bad have a target but no full-adoption energy"))
    return Dict(z => energy[z] > 0 ? target[z] / energy[z] : 0.0 for z in zones)
end

"""Hourly load (MW) at the given levels (zones without a level get 0)."""
function apply_levels(full_adoption::AbstractDataFrame, levels::AbstractDict)
    out = copy(full_adoption)
    for z in zone_columns(out)
        out[!, z] = out[!, z] .* get(levels, z, 0.0)
    end
    return out
end

# ACORN's `load_scaling` levels for its four load components, set three ways:
# - `target_levels`: from a target load series in one weather year, such as a GenX case's demand. The levels make the
#   annual energy equal the target's, with the electrification split by end use as in an EFS scenario.
# - `scenario_levels` with `RelativeToEFS`: a multiple of what an EFS scenario adds by a model year.
# - `scenario_levels` with `Adoption`: a level given directly.
# The keys are ACORN's: base (the baseline network at its level of 1), res, com and ev. At a level of 1, res and com
# are at full adoption and ev is the fleet that its series was built for.

const LEVEL_KEYS = ("base", "res", "com", "ev")

"""A level equal to `factor` times what an EFS scenario adds, from 2018 to its model year, in the component's end
uses (`EFS_END_USES`), with EFS rescaled as `scenario_levels` describes."""
struct RelativeToEFS
    factor::Float64
end

"""A level given directly: for res and com, a fraction of full adoption (between 0 and 1); for ev, a multiple of the
fleet the EV series is for (0 or more)."""
struct Adoption
    fraction::Float64
    function Adoption(fraction::Real)
        fraction >= 0 || throw(ArgumentError("a level given directly must be 0 or more, not $fraction"))
        return new(Float64(fraction))
    end
end

"""The electrification components whose level is a share of full adoption, and so at most 1 (at 1, every building
that can take the upgrade has it). The ev level, a multiple of the fleet the EV series is for, has no upper limit."""
const CAPPED = ("res", "com")

"""
    full_adoption_series(temp, weather_year; baseline=nothing, resstock=nothing, comstock=nothing, ev=nothing,
                         calendar_year=SIENNA_YEAR)

New York's hourly load (MW, summed over zones) of each component at a level of 1 in one weather year, as a Dict keyed
by `LEVEL_KEYS`. The models are those `build` takes, predicted on the same calendar; `ev` is an hourly series (a
vector, or a table whose zone columns are summed), used as given.
"""
function full_adoption_series(temp::AbstractDataFrame, weather_year::Integer; baseline=nothing, resstock=nothing,
                              comstock=nothing, ev=nothing, calendar_year=SIENNA_YEAR)
    has_full_year(temp, weather_year) ||
        throw(ArgumentError("the temperature record does not cover all of $weather_year"))
    times = standard_hours(weather_year)
    statewide(load) = vec(sum(Matrix{Float64}(load[!, ZONES]); dims=2))
    out = Dict{String, Vector{Float64}}()
    baseline === nothing || (out["base"] = statewide(predict(baseline, temp; times, calendar_year)))
    resstock === nothing || (out["res"] = statewide(predict(resstock, temp; times, calendar_year)))
    comstock === nothing || (out["com"] = statewide(predict(comstock, temp; times, calendar_year)))
    ev === nothing || (out["ev"] = ev isa AbstractVector ? Float64.(ev) :
                                   vec(sum(Matrix{Float64}(ev[!, [c for c in ZONES if c in names(ev)]]); dims=2)))
    return out
end

"""Annual energy (TWh) of an hourly series, scaled to 8,760 hours so that a leap year's 8,784 compare evenly."""
annual_twh(x::AbstractVector) = sum(x) / length(x) * 8760 / 1e6

function need(full, keys...)
    missing_ = [k for k in keys if !haskey(full, k)]
    isempty(missing_) || throw(ArgumentError("no full-adoption series for $(join(missing_, ", "))"))
end

"""The level at which a component has energy `twh`, given its energy `full_twh` at a level of 1, and the energy
above `full_twh`, which goes to the baseline. With `cap=true` (the default) the level is at most 1; with `cap=false` it
has no upper limit and the excess is 0."""
function capped_level(twh, full_twh; cap::Bool=true)
    full_twh > 0 || throw(ArgumentError("full-adoption energy is not positive"))
    level = max(twh, 0.0) / full_twh
    return !cap || level <= 1 ? (level, 0.0) : (1.0, twh - full_twh)
end

"""
    target_levels(target, full, growth; fixed_twh=Dict())

Levels that make ACORN's New York load add up to the annual energy of `target`, an hourly series (MW) in the same
weather year as `full` (from `full_adoption_series`, with all four components). `growth` is `efs_growth` for the EFS
scenario and model year behind the target. EFS's New York load is rescaled so that its model-year total equals the
target's energy (the factor `scale`). Each electrification component's level is then the rescaled EFS increase in its
end uses divided by its energy at a level of 1. The res and com levels are at most 1 (`CAPPED`), and their energy
above full adoption goes to the baseline; the ev level has no upper limit. The baseline's level then makes the total
equal the target.

`fixed_twh` gives the annual energy (TWh, in `full`'s weather year) of any of res, com and ev, for a target whose load
in those end uses does not come from EFS. Each such component takes that energy instead of its rescaled EFS increase.
The factor `scale` is then the target less the fixed energies, divided by EFS's total less the fixed components'
increases, so the other components keep EFS's split of what remains. A fixed res or com energy above full adoption
gives a level of 1, with the excess going to the baseline.

Returns `levels` (a Dict keyed by `LEVEL_KEYS`) and `table`: each component's level, energy (TWh) and peak (MW), the
EFS increase it stands for, and the total against the target.
"""
function target_levels(target::AbstractVector, full::AbstractDict, growth;
                       fixed_twh::AbstractDict=Dict{String, Float64}())
    need(full, LEVEL_KEYS...)
    bad = setdiff(keys(fixed_twh), ("res", "com", "ev"))
    isempty(bad) || throw(ArgumentError("only res, com and ev can have a fixed energy, not $(join(bad, ", "))"))
    all(>=(0), values(fixed_twh)) || throw(ArgumentError("a fixed energy must be 0 or more"))
    target_twh = annual_twh(target)
    fixed_total = sum(values(fixed_twh); init=0.0)
    fixed_total < target_twh ||
        throw(ArgumentError("the fixed energies ($(round(fixed_total; digits=2)) TWh) are not below the target's"))
    scale = (target_twh - fixed_total) / (growth.total - sum((growth.increase[c] for c in keys(fixed_twh)); init=0.0))
    levels, excess = Dict{String, Float64}(), 0.0
    for c in ("res", "com", "ev")
        twh = haskey(fixed_twh, c) ? Float64(fixed_twh[c]) : scale * growth.increase[c]
        levels[c], extra = capped_level(twh, annual_twh(full[c]); cap=c in CAPPED)
        excess += extra
    end
    rest = target_twh - sum(levels[c] * annual_twh(full[c]) for c in ("res", "com", "ev"))
    levels["base"] = rest / annual_twh(full["base"])
    table = level_table(levels, full, growth, scale; fixed=keys(fixed_twh))
    push!(table, ("target", missing, target_twh, maximum(target), missing))
    return (levels=levels, table=table, scale=scale, excess_twh=excess)
end

"""
    scenario_levels(; res, com, ev, base=nothing, full=nothing, growth=nothing, scale=nothing)

Levels set component by component: each of `res`, `com` and `ev` is an `Adoption` (a fraction of full adoption, or
for ev a multiple of the EV series' fleet) or a `RelativeToEFS` (a multiple of what EFS adds). `base` is a number, or
`nothing` for EFS's growth in every other end use, which needs `growth`; with no `growth`, `nothing` means 1.

EFS is in 2012 weather and its New York totals are below NYISO's measured load, so EFS's energy is rescaled by
`scale`: by default the baseline's energy in 2012 weather divided by EFS's 2018 total, which applies EFS's growth from
2018 in proportion to the baseline. A `RelativeToEFS` level is `factor` times the rescaled increase divided by the
component's energy at a level of 1. For res and com it is at most 1, with the energy above full adoption going to the
baseline. The baseline's EFS level is the rescaled EFS total of the model year, less its three electrification
increases, divided by the baseline's energy. `full` (from `full_adoption_series`, in 2012 weather) is needed for any
EFS-based level.

Returns `levels` and, when `full` is given, `table` as in `target_levels`.
"""
function scenario_levels(; res, com, ev, base=nothing, full=nothing, growth=nothing, scale=nothing)
    specs = Dict("res" => res, "com" => com, "ev" => ev)
    uses_efs = any(s -> s isa RelativeToEFS, values(specs)) || (base === nothing && growth !== nothing)
    if uses_efs
        growth === nothing && throw(ArgumentError("a level relative to EFS needs EFS's growth (`growth`)"))
        full === nothing && throw(ArgumentError("a level relative to EFS needs the full-adoption series (`full`)"))
        need(full, "base", [c for (c, s) in specs if s isa RelativeToEFS]...)
        scale === nothing && (scale = annual_twh(full["base"]) / growth.base_total)
    end
    levels, excess = Dict{String, Float64}(), 0.0
    for (c, s) in specs
        if s isa Adoption
            c in CAPPED && s.fraction > 1 &&
                throw(ArgumentError("$c: a level given directly must be at most 1 (100%), not $(s.fraction)"))
            levels[c] = s.fraction
        elseif s isa RelativeToEFS
            levels[c], extra = capped_level(s.factor * scale * growth.increase[c], annual_twh(full[c]);
                                            cap=c in CAPPED)
            excess += extra
        else
            throw(ArgumentError("$c: give an Adoption or a RelativeToEFS, not $(repr(s))"))
        end
    end
    levels["base"] = if base !== nothing
        Float64(base)
    elseif growth === nothing
        1.0
    else
        (scale * (growth.total - sum(values(growth.increase))) + excess) / annual_twh(full["base"])
    end
    full === nothing && return (levels=levels, table=nothing, scale=scale, excess_twh=excess)
    return (levels=levels, table=level_table(levels, full, growth, scale), scale=scale, excess_twh=excess)
end

"""Each component's level, energy (TWh) and peak (MW) at that level, and the EFS increase (TWh, rescaled) it stands
for (missing for a component whose energy is fixed); then the total."""
function level_table(levels, full, growth, scale; fixed=())
    t = DataFrame(component=String[], level=Union{Missing, Float64}[], twh=Float64[], peak_mw=Float64[],
                  efs_increase_twh=Union{Missing, Float64}[])
    total = zeros(length(first(values(full))))
    for c in LEVEL_KEYS
        haskey(full, c) || continue
        x = levels[c] .* full[c]
        total .+= x
        inc = growth === nothing || c == "base" || c in fixed ? missing : scale * growth.increase[c]
        push!(t, (c, levels[c], annual_twh(x), maximum(x), inc))
    end
    push!(t, ("total", missing, annual_twh(total), maximum(total), missing))
    return t
end

"""Write levels as ACORN's `load_scaling` (a JSON object with keys base, res, com and ev), rounded to 4 digits."""
function write_levels_json(path::AbstractString, levels::AbstractDict)
    mkpath(dirname(abspath(path)))
    open(path, "w") do f
        JSON.json(f, Dict(k => round(levels[k]; digits=4) for k in LEVEL_KEYS if haskey(levels, k)); pretty=true)
        println(f)
    end
    return path
end
