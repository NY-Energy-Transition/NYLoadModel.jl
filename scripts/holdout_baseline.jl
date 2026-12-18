# Trains the baseline network without one year and scores it on that year's observed load.
#
# Usage, from the repository root:
#     julia --project=. scripts/holdout_baseline.jl <load> <temperature> [test year] [model file]
# The load file is NYISO's hourly load by zone, as download-nyiso writes it; the temperature file is acorn-julia's
# zonal temperature, such as zonal_T2C_historical_1980_2019.csv, or a wide hourly UTC table (zones A-K).
# The test year defaults to 2016. Gaps in the temperature are filled (fill_gaps), the networks are trained on every year
# of the load except the test year, and the test year is scored with its own year as the year input. The script prints
# the error of each seed's network and of their mean for New York (NYCA), then the mean's error in each zone, and writes
# the model if a model file is given.
using DataFrames, Dates, Printf, Statistics, NYLoadModel
const N = NYLoadModel

load = N.read_load(ARGS[1])
temp = N.fill_gaps(N.read_zonal_temperature(ARGS[2]))
test = length(ARGS) > 2 ? parse(Int, ARGS[3]) : 2016
years = [y for y in sort(unique(year.(load.time))) if y != test]
t0 = time()
m = N.fit_baseline(load, temp; years)
@printf("trained in %.1f min\n", (time() - t0) / 60)
length(ARGS) > 3 && N.save_model(ARGS[4], m)

obs = load[year.(load.time) .== test, :]
obs = obs[[!any(isnan, r) for r in eachrow(Matrix(obs[!, N.ZONES]))], :]
function line(name, y, f)
    e = f .- y
    @printf("%-8s MAPE %5.2f%%  RMSE %7.1f MW  bias %+.2f%%\n", name, 100 * mean(abs.(e) ./ y), sqrt(mean(e .^ 2)),
            100 * mean(e) / mean(y))
end
nyca(df) = vec(sum(Matrix(df[!, N.ZONES]); dims=2))
e = m.ensemble
for (k, net) in enumerate(e.networks)
    one = N.BaselineModel(m.zones, N.Ensemble(e.features, e.targets, e.mean, e.scale, [net]), m.train_years,
                          m.timezone, m.holidays)
    line("seed $(k - 1)", nyca(obs), nyca(N.predict(one, temp; times=obs.time, year=:actual)))
end
pred = N.predict(m, temp; times=obs.time, year=:actual)
line("NYCA", nyca(obs), nyca(pred))
for z in N.ZONES
    line(z, obs[!, z], pred[!, z])
end
