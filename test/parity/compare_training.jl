# Compares networks trained in Julia with networks trained in Python on the same data. Training uses different random
# numbers in the two languages, so the networks differ; the check is whether the Julia seeds differ from the Python
# seeds by about as much as the Python seeds differ from one another.
#
# Usage, from the repository root:
#     julia --project=. test/parity/compare_training.jl <temperature> <Python model> <Julia model> [years]
# The models are .network.json files of the same kind (the Python one from python/scripts/export_networks.py). Years
# default to every year the temperature covers in full. For each weather year (on sienna_ny's 2019 calendar, as the
# build uses), each seed's network gives New York's annual energy and peak. The script prints, for each seed and for the
# mean over seeds, the mean of these over the years and the largest peak, then the number of years in which the two
# ensemble means differ by less than the range of the Python seeds. With more than one seed in each model, it also
# summarizes each seed's means over the years, over seeds, and gives Welch's t for the difference between the languages.
# A building model's zone scales are calibrated on the mean over its seeds, which would tie its seeds together, so each
# seed's network is recalibrated on its own, on <temperature> (which should be the temperature the models were trained
# on); the ensemble means use the models' own scales.
using DataFrames, Dates, Printf, Statistics, NYLoadModel
const N = NYLoadModel

temperature, py_path, jl_path = ARGS[1:3]
temp = N.read_zonal_temperature(temperature)
years = length(ARGS) > 3 ? N.years_arg(ARGS[4]) :
        [y for y in unique(year.(temp.time)) if N.has_full_year(temp, y)]

"""The model with only network `k` (a building model recalibrated for that network)."""
function single(m::N.BaselineModel, k)
    e = m.ensemble
    return N.BaselineModel(m.zones, N.Ensemble(e.features, e.targets, e.mean, e.scale, [e.networks[k]]),
                           m.train_years, m.timezone, m.holidays)
end
function single(m::N.SectorModel, k)
    e = m.ensemble
    s = N.SectorModel(m.stock, m.upgrade, m.zone_shares, copy(m.zone_scale),
                      N.Ensemble(e.features, e.targets, e.mean, e.scale, [e.networks[k]]), m.info)
    N.calibrate_scale!(s, temp, N.zone_target(m.stock, m.upgrade); target_months=N.target_months(m.stock))
    return s
end
zones(m::N.BaselineModel) = m.zones
zones(m::N.SectorModel) = N.ZONES

"""Annual energy (TWh) and peak (MW) of the total over zones, one row per year and one column per network."""
function annual(m)
    singles = [single(m, k) for k in eachindex(m.ensemble.networks)]
    twh, peak = zeros(length(years), length(singles)), zeros(length(years), length(singles))
    for (i, y) in enumerate(years), (k, s) in enumerate(singles)
        p = N.predict(s, temp; times=N.standard_hours(y), calendar_year=N.SIENNA_YEAR)
        total = vec(sum(Matrix(p[!, zones(m)]); dims=2))
        twh[i, k], peak[i, k] = sum(total) / 1e6, maximum(total)
    end
    return twh, peak
end

py, jl = N.load_model(py_path), N.load_model(jl_path)
typeof(py) == typeof(jl) || error("the two models are not of the same kind")
results = Dict("Python" => annual(py), "Julia" => annual(jl))
println("$(length(years)) weather years, $(first(years))-$(last(years))")
@printf("%-16s %18s %18s %14s\n", "", "mean annual TWh", "mean peak MW", "largest peak")
for lang in ("Python", "Julia")
    twh, peak = results[lang]
    for k in axes(twh, 2)
        @printf("%-16s %18.3f %18.0f %14.0f\n", "$lang seed $(k - 1)", mean(twh[:, k]), mean(peak[:, k]),
                maximum(peak[:, k]))
    end
end
# the ensemble's annual values come from the mean over seeds of each hour, not from the seeds' annual values
ens = Dict{String, Tuple{Vector{Float64}, Vector{Float64}}}()
for (lang, m) in (("Python", py), ("Julia", jl))
    twh, peak = zeros(length(years)), zeros(length(years))
    for (i, y) in enumerate(years)
        p = N.predict(m, temp; times=N.standard_hours(y), calendar_year=N.SIENNA_YEAR)
        total = vec(sum(Matrix(p[!, zones(m)]); dims=2))
        twh[i], peak[i] = sum(total) / 1e6, maximum(total)
    end
    @printf("%-16s %18.3f %18.0f %14.0f\n", "$lang mean", mean(twh), mean(peak), maximum(peak))
    ens[lang] = (twh, peak)
end
for (j, what) in ((1, "annual energy"), (2, "peak"))
    d = abs.(ens["Julia"][j] .- ens["Python"][j])
    spread = vec(maximum(results["Python"][j]; dims=2) .- minimum(results["Python"][j]; dims=2))
    @printf("%s: the ensemble means differ by less than the Python seeds' range in %d of %d years \
             (median difference %.3g, median range %.3g)\n", what, count(d .< spread), length(years), median(d),
            median(spread))
end
# each seed's mean over the years, summarized over seeds: with several seeds per language, Welch's t compares the two
for (j, what, unit) in ((1, "annual energy", "TWh"), (2, "peak", "MW"))
    a, b = vec(mean(results["Python"][j]; dims=1)), vec(mean(results["Julia"][j]; dims=1))
    (length(a) > 1 && length(b) > 1) || continue
    t = (mean(b) - mean(a)) / sqrt(var(a) / length(a) + var(b) / length(b))
    @printf("%s, each seed's mean over the years: Python %.4g ± %.2g %s (mean ± sd over %d seeds), \
             Julia %.4g ± %.2g %s (%d seeds); Welch's t %.2f\n", what, mean(a), std(a), unit, length(a), mean(b),
            std(b), unit, length(b), t)
end
