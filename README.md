# ny-load-model

ny-load-model builds hourly electricity load for New York's 11 NYISO zones (A to K), and for its neighbors ISO-NE, PJM
and Ontario, from weather, for [ACORN](https://github.com/NY-Energy-Transition/ACORN.jl), a production-cost model of
the New York grid.

## Purpose

For each weather year, ny-load-model writes ACORN's load series (`load_<component>_<year>.csv`). For a run, it
also writes the zone shares and bus participation factors that spread each zone's load over buses
(`config/load/load_<component>_config.csv`).

ACORN's load has four components, and this package writes all four:
- baseline: electricity use at the level of the last training year (2019 with the commands below), from neural
  networks trained on NYISO's historical zonal load and zonal temperature;
- residential and commercial: the electricity that an NREL upgrade adds, from networks trained on NREL's ResStock
  and ComStock load profiles, times an electrification level for each zone. An upgrade is a set of measures that
  NREL applies to each modeled building that can take it; the defaults are ResStock upgrade 1 and ComStock upgrades 1
  and 8 together;
- EV: the charging load of light-duty electric vehicles, from NREL's EVI-Pro Lite charging profiles at each zone's
  temperature, times the number of vehicles in each zone (by default acorn-julia's fleet, 3,000,000 vehicles in all).
  `build --ev` writes it; a run keeps its own bus participation factors for it (`load_ev_config.csv`).

An electrification level of 1 is full adoption: every building in the NYISO region takes the upgrades that apply to
it. The level is set in one of two places:
- in the series: `build` multiplies each zone's full-adoption load by the zone's level. The levels are given
  directly, or calibrated so that the upgrade adds a target annual energy (TWh) in one weather year, such as the
  energy that building electrification adds in an Electrification Futures Study (EFS) scenario. Levels can differ by
  zone. The run's `simulation.json` then sets `load_scaling` to 1.0 for `res` and `com`;
- in `load_scaling`: `build --resstock-level 1 --comstock-level 1` writes the series at full adoption, and the `res`
  and `com` entries of `load_scaling` are the levels, the same in every zone. One set of series can then be used at
  every level, as in a search for the levels at which a portfolio still meets a reliability standard.

The baseline series is at the load level of the network's last training year (2019 with the commands below), so a
`load_scaling` of 1.0 for `base` keeps that load level and 1.1 raises every hour by 10%.

The `levels` command writes ACORN's `load_scaling` (base, res, com and ev) for series at a level of 1 (full adoption for
res and com, the series' fleet for ev). A component's EFS increase is EFS's increase from 2018 to a model year
(`--efs-year`) in that component's end uses: space heating and cooling, and water heating, for res and com, and
light-duty vehicles for ev. The levels are set in one of two ways:
- from a target load series in one weather year, such as the demand of the GenX case behind a portfolio. Each of
  res, com and ev takes the same share of the target's annual energy as its EFS increase is of EFS's total in the
  model year, and the baseline takes the rest, so New York's annual energy equals the target's. `--ev-twh` fixes the
  EV component's energy (TWh in the weather year) instead, for a target whose EV load does not come from EFS, and res
  and com then take EFS's split of the rest of the target;
- component by component: each of res, com and ev is a percentage (of full adoption for res and com, `--res 40%`; of the
  series' fleet for ev, `--ev 240%`) or a multiple of its EFS increase (`efs`, or `efs:2` for twice it). With `--efs`, a
  component not given is `efs`. Levels relative to EFS are computed in 2012 weather, EFS's weather year.

The ev level scales the run's `load_ev` series and has no upper limit: the series that `build --ev` writes is for the
fleet it is given, and an ev level of x stands for x times that fleet (`docs/design.md`, "EV level and number of
vehicles"). A target, or an ev level relative to EFS, needs that series as `--ev-series`. In the second way, `--base`
sets the baseline's level. By default it is 1 without `--efs`; with `--efs`, the baseline takes EFS's increase in every
other end use. With a target, the baseline takes the rest, and `--base` has no effect.

EFS's energy is multiplied by a factor before it is divided by a component's full-adoption energy. With a target, the
factor makes EFS's total in the model year equal the target's energy. Otherwise it makes EFS's 2018 total equal the
baseline's energy in 2012 weather, so that each EFS increase is the same fraction of the baseline's energy as it is of
EFS's 2018 total; `--scale` sets another factor. A res or com level is at most 1, since at a level of 1 every building
that can take the upgrade has it: a percentage above 100% is an error, and a level from EFS or a target is capped at 1.
The energy beyond full adoption goes to the baseline and takes the baseline's hourly shape; with `--base` set to a
number, it is dropped.

For New York's neighbors in ACORN (ISO-NE, PJM and Ontario's IESO), ny-load-model writes one file per weather year
with each region's total hourly load (`neighbor_load_<year>.csv`), from one network per region ("Neighboring regions"
below).
The PJM column is PJM's total. `region-series --pjm-share` writes the GenX case's PJM_East and PJM_Rest in its place
("PJM_East and PJM_Rest" below), as in the series of release `data-2026-12-14`, whose columns are ISONE, PJM_East,
PJM_Rest and IESO.

## Differences from acorn-julia's load model

The model follows acorn-julia's (`src/python/load_model_multizone.py` and `building_elec_model.py`). The differences
are listed here; `docs/design.md` gives the evidence, and marks the choices that have not yet been reviewed.
- The baseline network takes no lagged load. In its place are each zone's mean temperature over the previous 24
  hours, the day of week in New York time (one-hot), a US federal holiday flag and the calendar year. When series are
  built, the year is fixed at the last training year (`--baseline-year` sets another). acorn-julia's network feeds
  its own daily means back as the next day's lagged inputs. In a 2016 test, that feedback gave a weekday-minus-weekend
  load of -76 MW (1,520 MW observed), and two of six networks trained with day of week diverged.
- Predictions are the mean of networks trained from three random seeds by default (`--seeds`).
- NYISO's local timestamps are converted to UTC with the file's EST/EDT column. acorn-julia averages the two 01:00
  hours of the November change into one.
- There is one building network per sector, trained on the load summed over building types; acorn-julia trains one
  per building type.
- The building networks are trained on a load-weighted New York temperature (each zone weighted by its share of the
  sector's added load) and applied to each zone with that zone's own temperature. Each zone's output is multiplied by
  a scale, set so that the zone's 2018 total equals NREL's for the counties in it (for ComStock, the total for
  January, February and December). acorn-julia trains and applies the networks with the unweighted mean of zonal
  temperature and multiplies the output by each zone's share. The networks' inputs also include day of week and
  holidays.
- A county's weight in the building load is the electricity the upgrade adds there, from NREL's per-building annual
  results for New York. acorn-julia splits each building type's statewide load over counties by their number of NREL
  sample buildings of that type. `docs/design.md` compares the resulting zone shares with those of ACORN's
  `test_run` configs.
- NREL's 15-minute timestamps are read as standard time, each marking the end of its step. acorn-julia reads them as
  New York clock time, which switches to daylight saving time from March to November, and assigns each step to the
  hour it starts in. Its hours therefore run 15 minutes early all year, and another hour early from March to
  November.
- The default commercial upgrades are ComStock 1 and 8 together (heat pump rooftop units and heat pump boilers, with
  no other measures) instead of acorn-julia's 31, which also includes lighting and envelope measures whose savings
  offset part of its heat pumps' added load.
- The electrification level is a multiplier for each sector, built into the series (where it can differ by zone) or
  set as ACORN's `load_scaling` on series written at full adoption. acorn-julia's runs
  scale ResStock to half of a GenX case's peak load and apply the same factor to ComStock
  (`runs/low_RE_high_elec_iter0/construct_inputs.ipynb`, commit 5276057).
- Day of week and holidays come from one calendar for every weather year: 2019 by default, because ACORN labels
  every weather year's series with 2019 dates.
- The EV model is acorn-julia's `04_EV_v2.ipynb`: EVI-Pro Lite's hourly profile, a natural cubic spline through its
  seven temperatures for each hour and day type, extended linearly beyond -20 and 40 °C, times each zone's fleet. Here
  the curves are evaluated at New York standard-time hours and days of week on the 2019 calendar. The notebook takes
  them from TGW's UTC timestamps, and ACORN's shipped series was made by reading that output as New York clock time, so
  its charging follows clock time, with daylight saving time, but each hour takes the temperature of five hours earlier
  (four in summer), and its weekdays are the weather year's (`docs/design.md`, "Time conventions"). Each hour's
  temperature is by default the mean of that hour and the 23 before it, since EVI-Pro Lite's temperature is the day's;
  the notebook uses the hour's own (`--ev-basis hourly`). The series are zonal, and a run's EV config spreads them over
  buses; the notebook spreads them itself, with acorn-julia's bus ratios.
- The county tables behind the zone shares and bus participation factors are shipped (`src/data/`), so the package
  needs no geopandas or shapefiles. The `county-increase` command adds or replaces one upgrade's rows of the county
  increase table (`county_increase.csv`), and `python/scripts/make_county_buses.py` rebuilds the bus table.

## Journal reference

There is no journal article on the model yet.

## Data reference

The New York model uses three datasets that are not stored in this repository: NYISO's zonal load, which
`download-nyiso` downloads; NREL's building load profiles, whose aggregates `train-buildings` downloads; and zonal
temperature from acorn-julia. The EV model uses a fourth, NREL's EVI-Pro Lite charging profiles, of which the
repository holds an hourly summary (below).

NYISO publishes its integrated real-time actual load (palIntegrated) by zone and hour, one zip of daily CSV files per
month. `download-nyiso` downloads each month from
`https://mis.nyiso.com/public/csv/palIntegrated/<YYYYMM01>palIntegrated_csv.zip`.

The building networks are trained on NREL's End-Use Load Profiles for the U.S. Building Stock in 2018 weather, from
the Open Energy Data Initiative (OEDI). The residential network uses ResStock 2024 release 2
(`2024/resstock_amy2018_release_2`), upgrade 1 (ENERGY STAR air-source heat pump with electric backup). The
commercial network uses ComStock 2024 release 1 (`2024/comstock_amy2018_release_1`), by default upgrades 1 and 8
together: variable-speed heat pump rooftop units with electric backup (upgrade 1) and heat pump boilers with electric
backup (upgrade 8). The two apply to different buildings, so the network trains on the sum of their increases.
`--upgrade` takes another upgrade, such as 31 or 32, or several joined by commas, whose increases are summed (right
only when no building takes more than one). The package reads two kinds of files from each release:

```
https://oedi-data-lake.s3.amazonaws.com/nrel-pds-building-stock/end-use-load-profiles-for-us-building-stock/<release>/
    timeseries_aggregates/by_iso_rto_region/upgrade%3D<n>/iso_rto_region%3DNYISO/up<n>-nyiso-<building type>.csv
    metadata_and_annual_results/by_state/state%3DNY/parquet/NY_upgrade<n>_metadata_and_annual_results.parquet
```

The aggregates are 15-minute load profiles summed over the NYISO region for each building type, which
`train-buildings` trains on. The annual results are New York's per-building results, from which the `county-increase`
command builds one upgrade's rows of the shipped county table, `county_increase.csv`. The rows of ResStock upgrade 1
and ComStock upgrades 31 and 32 were built by `python/scripts/make_county_increase.py` from files downloaded on
2026-12-09. Those of ComStock upgrades 1 and 8 were built by `county-increase` from upgrade files downloaded on
2026-12-13 and the baseline file of 2026-12-09; `county-increase` gives the same rows for upgrade 32 as the script.
For ComStock, the script and the command also read the baseline file
(`NY_baseline_metadata_and_annual_results.parquet`), because the table's January, February and December increase is the
upgrade's monthly consumption minus the baseline's. The OEDI READMEs of both releases give the DOI of the dataset:

Wilson, E., et al. (2021). End-Use Load Profiles for the U.S. Building Stock [Data set]. DOE Open Energy Data
Initiative (OEDI); National Renewable Energy Laboratory (NREL). https://doi.org/10.25984/1876417

As of 2026-12-09, OEDI marks both releases superseded, by `2025/resstock_amy2018_release_1` and
`2024/comstock_amy2018_release_2`; whether to retrain on them is an open item in `docs/design.md`.

Zonal temperatures come from [acorn-julia](https://github.com/srikrishnan-lab/acorn-julia). It averages the 2 m
temperature of the Thermodynamic Global Warming (TGW) simulations, from the IM3 project (Integrated Multisector
Multiscale Modeling), over each NYISO zone (`climate_utils.tgw_to_zones`) and writes `zonal_T2C_<experiment>.csv`.
The commands below use the historical experiment's file, `zonal_T2C_historical_1980_2019.csv`, which acorn-julia's
01_baseline notebook writes. The TGW simulations are cited as:

Jones, A. D., Rastogi, D., Vahmani, P., Stansfield, A., Reed, K., Thurber, T., Ullrich, P., & Rice, J. S. (2022).
IM3/HyperFACETS Thermodynamic Global Warming (TGW) Simulation Datasets [Data set]. Pacific Northwest National
Laboratory. https://doi.org/10.57931/1885756

Jones et al. (2023, Scientific Data 10, 664, https://doi.org/10.1038/s41597-023-02485-5) describe how the
simulations were made.

The EV charging curves come from NREL's EVI-Pro Lite API
(https://developer.nlr.gov/docs/transportation/evi-pro-lite-v1/; Wood, E., Evi-Pro Lite API,
https://doi.org/10.15483/1855180), which gives a fleet's charging load in 15-minute steps for one weekday and one
weekend day, by charging type (home L1 and L2, work L1 and L2, public L2 and public DC fast), at a daily temperature of
-20, -10, 0, 10, 20, 30 or 40 °C. acorn-julia saved its output for a fleet of 100,000 vehicles that drive 25 miles a day
on average as `data/load/EV/load_profiles/100000_25_<temperature>_.csv`. The files do not record the API's other
settings, such as the mix of vehicles and of charging access. `src/data/ev_profiles.csv` is their hourly summary, which
the `ev-profiles` command writes from the files: the six charging types summed at each step and each hour's four steps
averaged, 336 rows of kW per 100,000 vehicles by hour, day type and temperature. The API's terms (the NLR Developer
Network's, https://developer.nlr.gov/terms/, read 2026-12-14) say its data "may be used for any purpose whatsoever" and
that the names of DOE, NLR (NREL until December 2025) and the Alliance for Energy Innovation may not be used to endorse
or promote anyone who uses them. The zonal fleet, `src/data/ev_fleet.csv`, is that of acorn-julia's EV model
(`compute_zonal_fleet` in its `src/python/ev_model.py`, which is not in the public repository), as its notebook prints
it.

For the neighboring regions, `download-isone`, `download-ieso`, `download-ferc714`, `download-eia930` and
`download-pjm` download historical load:

- ISO New England's SMD hourly data, one workbook a year for 2003-2019, by load zone, from the paths listed in
  `isone.py` under `https://www.iso-ne.com/static-assets/documents/`;
- IESO's hourly demand reports, `https://reports-public.ieso.ca/public/Demand/PUB_Demand_<YYYY>.csv` (Ontario
  Demand, from 2002) and `https://reports-public.ieso.ca/public/DemandZonal/PUB_DemandZonal_<YYYY>.csv` (ten zones,
  from 2003). IESO's website terms of use (read 2026-12-09) license them for use and reproduction if each copy
  carries IESO's copyright notice and a reference to those terms;
- PJM's hourly total load from FERC Form 714, as the Public Utility Data Liberation project (PUDL, Catalyst
  Cooperative) publishes it: the table `out_ferc714__hourly_planning_area_demand` of PUDL release v2026.12.0,
  `https://s3.us-west-2.amazonaws.com/pudl.catalyst.coop/v2026.12.0/out_ferc714__hourly_planning_area_demand.parquet`
  (161 MB), licensed under Creative Commons Attribution 4.0, which requires attribution. The PJM network is trained
  on this series;
- PJM's hourly demand by transmission zone from EIA's Form EIA-930 subregion files,
  `https://www.eia.gov/electricity/gridmonitor/sixMonthFiles/EIA930_SUBREGION_<year>_<Jan_Jun|Jul_Dec>.csv`, one file
  per half-year from July 2018 (downloaded 2026-12-14). EIA's data are in the public domain; cite them as "Source:
  U.S. Energy Information Administration, Form EIA-930" with the date of access. PJM_East's share of PJM's load is
  fitted on them, and the PJM_East and PJM_Rest networks are trained on them;
- for checks inside the lab only, PJM's hourly metered load by load area (`hrl_load_metered`) from its Data Miner API,
  `https://api.pjm.com/api/v1/hrl_load_metered`, which needs a subscription key from `https://apiportal.pjm.com`;
  `download-pjm` reads it from the environment variable `PJM_DATAMINER_KEY`. PJM's terms allow internal use only and
  forbid redistributing the data, or anything derived from it, without a PJM membership (`docs/design.md`,
  "Neighboring regions' load data"). Without PJM's permission or a membership, the downloaded files, the networks
  trained on them and the series those networks predict therefore stay out of this repository and any archive.

`python/scripts/hopper/extract_tgw_cells.py` reads the TGW simulations' own hourly files
(`tgw_wrf_<scenario>_hourly_*.nc`) on Hopper. The table of grid cells it reads, `neighbor_weights.csv`, also holds the
population weights with which `weather.zone_temperature` averages the cells into zone temperatures. It is built from the
Census Bureau's 2010 centers of population by county (https://www2.census.gov/geo/docs/reference/cenpop2010/county/),
EIA-861's 2019 service territories (https://www.eia.gov/electricity/data/eia861/), GeoNames' `cities15000` table
(https://download.geonames.org/export/dump/, CC BY 4.0) and the TGW grid's coordinates.

The tables shipped in `src/data/` are listed with their sources in `src/data/PROVENANCE.md`.

## Installation

### Dependencies

The package needs Julia 1.12 or later. The versions below are those in `Manifest.toml`.

| Package | Version | Repository Link | DOI |
|---|---|---|---|
| ArgParse.jl | 1.2.0 | [carlobaldassi/ArgParse.jl](https://github.com/carlobaldassi/ArgParse.jl) | -- |
| CSV.jl | 1.3.0 | [JuliaData/CSV.jl](https://github.com/JuliaData/CSV.jl) | -- |
| DataFrames.jl | 1.8.3 | [JuliaData/DataFrames.jl](https://github.com/JuliaData/DataFrames.jl) | [10.18637/jss.v107.i04](https://doi.org/10.18637/jss.v107.i04) |
| JSON.jl | 1.13.4 | [JuliaIO/JSON.jl](https://github.com/JuliaIO/JSON.jl) | -- |
| Lux.jl | 1.33.0 | [LuxDL/Lux.jl](https://github.com/LuxDL/Lux.jl) | -- |
| Optimisers.jl | 0.4.13 | [FluxML/Optimisers.jl](https://github.com/FluxML/Optimisers.jl) | -- |
| Parquet2.jl | 0.2.37 | [ExpandingMan/Parquet2.jl](https://gitlab.com/ExpandingMan/Parquet2.jl) | -- |
| TimeZones.jl | 1.23.0 | [JuliaTime/TimeZones.jl](https://github.com/JuliaTime/TimeZones.jl) | -- |
| URIs.jl | 1.7.3 | [JuliaWeb/URIs.jl](https://github.com/JuliaWeb/URIs.jl) | -- |
| XLSX.jl | 0.13.5 | [JuliaData/XLSX.jl](https://github.com/JuliaData/XLSX.jl) | -- |
| ZipArchives.jl | 2.6.1 | [JuliaIO/ZipArchives.jl](https://github.com/JuliaIO/ZipArchives.jl) | -- |
| Zygote.jl | 0.7.22 | [FluxML/Zygote.jl](https://github.com/FluxML/Zygote.jl) | [10.48550/arXiv.1810.07951](https://doi.org/10.48550/arXiv.1810.07951) |

ArgParse.jl reads the command line. JSON.jl reads and writes the `.network.json` files and parses the Data Miner API's
responses, URIs.jl encodes the API's queries, XLSX.jl reads ISO-NE's `.xlsx` workbooks, and ZipArchives.jl reads
NYISO's monthly zips. Lux.jl defines the networks, Zygote.jl computes the gradients, and Optimisers.jl applies
`SklearnAdam` (`src/training.jl`), a rule that updates the weights as scikit-learn's Adam does.

By default, TimeZones.jl computes time zone transitions only through 2037. For a later hour, `local_time` takes the UTC
offset at the same date and time in the latest year before 2038 with the same calendar (1 January on the same weekday,
and a leap year exactly when the hour's year is one). Python's zoneinfo instead applies each zone's latest daylight
saving rule to every year after 2037. For New York, Toronto and Chicago the two give the same offset for every hour
from 2038 to 2100.

### Instructions

From the repository root, install the packages locked in `Manifest.toml` and run the tests:

```
julia --project=. -e 'using Pkg; Pkg.instantiate(); Pkg.test()'
```

ACORN.jl's branch `derating-genx-ties` includes this repository as the submodule `ny-load-model/`. Clone it with

```
git clone --recurse-submodules -b derating-genx-ties https://github.com/NY-Energy-Transition/ACORN.jl.git
```

or run `git submodule update --init ny-load-model` in an existing clone, then install this package from ACORN.jl's
root with `julia --project=ny-load-model -e 'using Pkg; Pkg.instantiate()'`.

### Python version

The package was first written in Python and then ported to Julia. The Python version, in `python/`, is kept as the
reference for the parity checks below and gets no new features; `python/README.md` lists its dependencies and how to
install it. Its scripts in `python/scripts/` also build the tables in `src/data/`, convert networks trained in Python
to `.network.json` files (`export_networks.py`) and compare PJM's two load sources (`compare_pjm_sources.py`).
`python/src/ny_load_model/data` is a link to `src/data/`, so both versions read the same tables.

The Julia version trains the networks as scikit-learn's `MLPRegressor` (scikit-learn 1.9.1) does in the Python package.
The networks have two hidden layers of 100 ReLU units and starting weights drawn as scikit-learn draws them. They are
trained with Adam as scikit-learn writes it (the bias correction in the step size, and ε added to the uncorrected √v),
on batches of 200 hours reshuffled every epoch, with an L2 penalty of 1e-4. Early stopping uses the R² of a random 10%
of the hours, held out from training, and keeps the weights from the epoch with the best R². The random numbers come
from Julia's `Xoshiro`, so a network trained in Julia differs from the Python network of the same seed.
`python/scripts/export_networks.py` writes a Python model's networks to a `.network.json` file, which the Julia version
loads. The Julia modules are checked against the Python package. In the parity checks below:
- the calendar features are identical for every hour from 1980 to 2100 in New York, Toronto and Chicago time;
- holiday dates are identical from 1950 to 2150;
- on synthetic temperature series, gap filling, previous-24-hour means and zone and region temperatures differ from
  Python's by less than 1e-14 °C;
- from the same raw files (NYISO 2002-2019, ISO-NE 2017-2019, IESO's Ontario and zonal reports and the FERC 714
  table), each reader gives the same hours and missing hours as Python's, and loads that differ by less than 1e-12 MW.
  The PJM reader was checked the same way, inside the lab, on PJM's Data Miner files;
- from NREL's files for ResStock upgrade 1 and ComStock upgrades 31 and 32, the hourly increases differ from Python's
  by less than 1e-10 MW and the county tables by less than 1e-8 MWh;
- with the exported networks of the baseline, ResStock upgrade 1 and ComStock upgrade 32 models, the build writes
  files with the same rows, columns and labels as Python's; series differ by less than 1e-11 MW and config values by
  less than 1e-8 MWh. This holds both for the models trained on airport temperatures, built for weather years 2012
  and 2016, and for those trained on TGW temperatures, built for 1983 and 2019;
- on synthetic data, from the same starting weights and batches, ten epochs of the Julia training give scikit-learn's
  weights to within 1e-15;
- with the random draws that scikit-learn made while it trained (starting weights, validation hours and each epoch's
  order of the training hours), the Julia training runs the same number of epochs, reaches the same best validation R²
  and ends with the same weights to within 6e-13. This holds for four networks on synthetic data (one output and three,
  two seeds each) and for three ComStock upgrade 31 networks on their training data from TGW temperatures (seeds 0, 1
  and 2);
- a Julia model trained on the same data with its own random numbers was compared with the Python model on New York's
  annual energy and peak load, by Welch's t over seeds (Julia minus Python). On TGW's historical temperatures (weather
  years 1981-2019), with three seeds in each language and each seed of a building model calibrated on its own, t for
  the mean annual energy is -0.11 for the baseline, -0.08 for ResStock upgrade 1, -0.20 for ComStock upgrade 32 and
  -1.07 for ComStock upgrade 31, and for the mean annual peak 1.10, 1.01, 0.13 and 1.58. With three seeds, t reaches
  its 5% critical value (2.78) only for a difference of about 2.3 seed standard deviations. ComStock upgrade 31, which
  had the largest t, was also compared with 30 seeds in each language: its mean annual energy (a net decrease) is
  -1.703 ± 0.12 TWh in Python and -1.738 ± 0.12 TWh in Julia (mean ± standard deviation over the seeds; t = -1.11),
  and its mean annual peak is 6,126 ± 220 MW in Python and 6,140 ± 200 MW in Julia (t = 0.26);
- the Julia baseline trained on TGW temperatures without 2016 and scored on 2016's observed load has a mean absolute
  percentage error of 2.19% for New York and a bias of +0.43%, against 2.22% and +0.28% for the Python baseline.

The scripts in `test/parity/` run the parity check. `write_python.py` writes synthetic inputs and the Python package's
outputs to a directory. `compare.jl` computes the same quantities in Julia from those inputs, and stops with an error
if a calendar feature or holiday date differs or a temperature differs by more than 1e-10 °C.

```
uv run --project python test/parity/write_python.py <directory>
julia --project=. test/parity/compare.jl <directory>
```

For the readers, `write_readers_python.py` writes the Python readers' tables from a directory with one folder per
source (`nyiso`, `isone`, `ieso`, `ferc714`, `pjm`), each the folder given to that source's download command as
`--zip-dir` or `--raw-dir`. `compare_readers.jl` reads the same files with the Julia readers, compares each table the
Python script wrote, and stops with an error if the hours or missing hours differ or a load differs by more than
1e-9 MW. To write only some sources' tables, list them after the output directory. The tables made from PJM's Data
Miner files, and the lines the two scripts print for them, must stay in the lab (see Data reference).

```
uv run --project python test/parity/write_readers_python.py data <directory> [nyiso isone ieso ferc714 pjm]
julia --project=. test/parity/compare_readers.jl data <directory>
```

For the NREL readers, `write_nrel_python.py` writes the hourly increases and county tables from the directory given to
`python/scripts/make_county_increase.py`, and `compare_nrel.jl` stops with an error if a Julia table has different hours
or counties or a value differs by more than 1e-6. For the build, `write_build_python.py` runs the Python build for the
given weather years with a directory of models (`baseline.pkl` or `baseline_airport.pkl`, `resstock_up01.pkl` and
`comstock_up32.pkl`, with the `.network.json` files that `python/scripts/export_networks.py` writes beside them), at
residential level 0.5 and commercial level 0.25. `compare_build.jl` runs the same build in Julia with the exported
networks, and stops with an error if a file has different rows, columns or labels or a value differs by more than 1e-6.

```
uv run --project python test/parity/write_nrel_python.py <NREL cache directory> <directory>
julia --project=. test/parity/compare_nrel.jl <NREL cache directory> <directory>
uv run --project python test/parity/write_build_python.py <temperature> <model directory> 2012,2016 <directory>
julia --project=. test/parity/compare_build.jl <temperature> <model directory> 2012,2016 <directory>
```

For training, `write_optimizer_python.py` trains scikit-learn's network for ten epochs from set starting weights on
batches in a set order, and `compare_optimizer.jl` stops with an error if a Julia weight after the first or last
epoch differs from scikit-learn's by more than 1e-9 times the largest change of any of scikit-learn's weights from its
starting value. `write_training_replay_python.py` trains scikit-learn's network with early stopping on synthetic data
and records its random draws. Given instead the arguments of a training command (such as `train-buildings --stock
comstock --upgrade 31 ...`), it runs that command and records the draws of every network the command trains.
`compare_training_replay.jl` trains with the same draws and stops with an error if the
number of epochs differs, the best validation R² differs by more than 1e-9 or a weight by more than 1e-8.

`compare_training.jl` compares a model trained in Julia with one of the same kind trained in Python and exported. For
each weather year that the temperature file covers in full, each seed's network gives New York's annual energy and peak
(each seed of a building model calibrated on its own). The script prints each seed's means over the years, the number of
years in which the two models' means over seeds differ by less than the range of the Python seeds, and Welch's t for the
difference between the languages in the seeds' means. `holdout_baseline.jl` trains the baseline without one year and
scores it on that year, as `python/scripts/smoke_baseline.py` does in Python.

```
uv run --project python test/parity/write_optimizer_python.py <file>
julia --project=. test/parity/compare_optimizer.jl <file>
uv run --project python test/parity/write_training_replay_python.py <file> [training command and options]
julia --project=. test/parity/compare_training_replay.jl <file>
julia --project=. test/parity/compare_training.jl <temperature> <Python model> <Julia model> [years]
julia --project=. test/parity/holdout_baseline.jl <load> <temperature> [test year] [model file]
```

## Getting Started

Each command has `--help` (`julia --project=. -m NYLoadModel <command> --help`). These commands build ACORN's files from
acorn-julia's historical TGW temperatures:

```
# NYISO load, 2002-2019, in UTC
julia --project=. -m NYLoadModel download-nyiso --years 2002-2019 --zip-dir data/nyiso/zips \
    --out data/nyiso/load.parquet

# baseline network (trains on the years with both load and temperature: 2002-2019)
julia --project=. -m NYLoadModel train-baseline --load data/nyiso/load.parquet \
    --temperature zonal_T2C_historical_1980_2019.csv --out models/baseline.network.json

# building networks (NREL NYISO aggregates, 2018 weather; downloads to the cache on first use). Each zone's 2018
# total comes from the shipped county table, which holds ResStock upgrade 1 and ComStock upgrades 1, 8, 31 and 32
julia --project=. -m NYLoadModel train-buildings --stock resstock --cache-dir data/nrel \
    --temperature zonal_T2C_historical_1980_2019.csv --out models/resstock_up01.network.json
julia --project=. -m NYLoadModel train-buildings --stock comstock --cache-dir data/nrel \
    --temperature zonal_T2C_historical_1980_2019.csv --out models/comstock_up01_08.network.json

# another upgrade: before training it, add its rows to the county table (downloads New York's annual results)
julia --project=. -m NYLoadModel county-increase --stock comstock --upgrade <n> --cache-dir data/nrel \
    --table src/data/county_increase.csv

# levels that make the upgrade add a target energy in one weather year
# (TWh: one statewide number, or a CSV with columns zone and twh)
julia --project=. -m NYLoadModel calibrate --model models/resstock_up01.network.json \
    --temperature zonal_T2C_historical_1980_2019.csv --year 2012 --target-twh targets_res.csv --out levels_res.csv

# ACORN's files for every weather year the temperature file covers completely (1981-2019 here, since the file
# starts an hour into 1980); --years also takes a list such as 1981-2000,2005
julia --project=. -m NYLoadModel build --temperature zonal_T2C_historical_1980_2019.csv --years all \
    --series-dir time_series/historical --config-dir runs/<run>/config/load \
    --baseline-model models/baseline.network.json \
    --resstock-model models/resstock_up01.network.json --resstock-level levels_res.csv \
    --comstock-model models/comstock_up01_08.network.json --comstock-level 0.1 --ev
```

`--ev` adds the EV series, `load_ev_<year>.csv`, from the packaged curves and fleet, and takes these options:
- `--ev-fleet`: the number of vehicles, split over zones as in the packaged fleet, or a CSV file with columns zone and
  vehicles (default: 3,000,000 vehicles);
- `--ev-basis`: the temperature of each hour's curve, `trailing24` (the default: the mean of the hour and the 23
  before it), `hourly` (the hour's own, as in acorn-julia's notebook) or `local_day` (the mean of the local
  standard-time day, which makes the load step at midnight);
- `--ev-extrapolation`: beyond -20 and 40 °C, `linear` (the default) or `clamp` (the curves' end values);
- `--ev-profiles`: an hourly profile in kW per 100,000 vehicles in place of the packaged one, such as the output of
  `julia --project=. -m NYLoadModel ev-profiles --dir <folder of EVI-Pro Lite files> --mean-dvmt 35 --out <file>`.

For series at full adoption (`--resstock-level 1 --comstock-level 1`), `levels` writes the run's `load_scaling`.
Levels from a target or relative to EFS need one EFS scenario's New York profiles. `download-efs` saves the
scenario's zip (about 300 MB) in `--dir` and writes New York's rows beside it, as `efs_high_moderate_ny.csv` for
the command below. `--state` takes other states' postal codes as well, separated by commas (`--state NY,NJ,PA`), and
writes each state's file in one pass through the zip; EFS covers the 48 contiguous states, without the District of
Columbia:

```
julia --project=. -m NYLoadModel download-efs --electrification High --technology Moderate --dir data/efs

# from a GenX case's demand in 2012 weather, model year 2040: levels that match its annual energy. New York's zones
# are z2 to z9 in the v15 Current Policy case.
julia --project=. -m NYLoadModel levels --target Demand_data.csv --weather-year 2012 \
    --target-columns Demand_MW_z2,Demand_MW_z3,Demand_MW_z4,Demand_MW_z5,Demand_MW_z6,Demand_MW_z7,Demand_MW_z8,Demand_MW_z9 \
    --efs data/efs/efs_high_moderate_ny.csv --efs-year 2040 \
    --temperature zonal_T2C_historical_1980_2019.csv --baseline-model models/baseline.network.json \
    --resstock-model models/resstock_up01.network.json --comstock-model models/comstock_up01_08.network.json \
    --ev-series load_ev_2012.csv --out levels.json

# EFS's increase to 2030, with residential at twice its EFS increase
julia --project=. -m NYLoadModel levels --efs data/efs/efs_high_moderate_ny.csv --efs-year 2030 --res efs:2 \
    --temperature zonal_T2C_historical_1980_2019.csv --baseline-model models/baseline.network.json \
    --resstock-model models/resstock_up01.network.json --comstock-model models/comstock_up01_08.network.json \
    --ev-series load_ev_2012.csv --out levels.json

# percentages: of full adoption for res and com, of the EV series' fleet for ev; the baseline at its 2019 level
julia --project=. -m NYLoadModel levels --res 40% --com 25% --ev 60% --out levels.json
```

With `--target` or `--efs`, `levels` also prints each component's level, annual energy and peak, and its EFS increase
times the factor. With percentages alone it prints only the levels.

`build` also writes `load_summary.csv` (annual energy and peak by year and component) to the series directory.
Saved models are `.network.json` files, which hold each seed's weights, the inputs and their standardization, the
training years, and the date and Julia version. To build with models trained in Python, convert them first:
`uv run --project python python/scripts/export_networks.py models/baseline.pkl models/resstock_up01.pkl
models/comstock_up32.pkl`.

On Hopper, the lab's computing cluster, the scripts in `scripts/hopper/` run the Python version, in the environment
that `prepare.sh` installs in `python/.venv`, and their networks are pickles. Two of them train the networks on
acorn-julia's `zonal_T2C_historical_1980_2019.csv`. Both run from the repository root and take the temperature file as
their first argument:

```
bash scripts/hopper/prepare.sh <zonal temperature CSV>
sbatch scripts/hopper/train_tgw.sbatch <zonal temperature CSV>
```

`prepare.sh` runs once on the login node. It installs the Python environment and downloads NYISO's load for 2002-2019
and NREL's NYISO aggregates for ResStock upgrade 1 and ComStock upgrades 32 and 31 (about 1.1 GB), skipping files
already downloaded. `train_tgw.sbatch` trains the baseline network and the three building networks, and tests a baseline
trained without one year (2016 by default) against that year's observed load. It then writes the statewide annual
energy and peak load that each network predicts in each weather year of the temperature file after the first
(1981-2019 for the historical file), with `python/scripts/hopper/check_tgw.py`. All outputs go to `models/tgw/`. The
comments at the top of `train_tgw.sbatch` list its outputs and the environment variables that change its defaults.

After `train_tgw.sbatch`, `scripts/hopper/build_tgw.sbatch` writes ACORN's load series for every TGW
experiment from those networks. It takes the folder that holds acorn-julia's `zonal_T2C_<experiment>.csv` files, one
per experiment:

```
sbatch scripts/hopper/build_tgw.sbatch <zonal temperature directory>
```

For each experiment it writes every year the file covers completely (`build --years all`) to
`models/tgw/series/<experiment>/`. The residential and commercial series are at full adoption, so a run sets the
electrification level with ACORN's `load_scaling`. From the historical file the script also writes the bus
participation files to `models/tgw/series/config/`. Each experiment takes about 40 seconds on a laptop. The comments
at the top of the script list the environment variables that change its defaults.

`scripts/hopper/extract_tgw_cells.sbatch` reads hourly 2 m temperature from each of the nine TGW experiments at the
grid cells in `src/data/neighbor_weights.csv`: those nearest the centers of population of the counties in ISO-NE's
load zones and PJM's transmission zones, and Ontario's places of more than 15,000 people.
`weather.zone_temperature` averages them, weighted by population, into each zone's temperature. These temperatures
are averaged over each region's zones for the neighboring regions' networks (`train-region`, below). The script runs
one array task per experiment, from the repository root, after `prepare.sh`, and takes the folder that holds the
experiments' folders as its argument:

```
sbatch scripts/hopper/extract_tgw_cells.sbatch <TGW directory>
```

Each task writes two Parquet files to `data/neighbors/tgw/`: the cells' temperatures, `T2_cells_<experiment>.parquet`,
and the 29 zones' temperatures, `T2_zones_<experiment>.parquet` (the `neighbor-temperature` command). The zone files
are the ones to copy back for training.

### Neighboring regions

`train-region` trains the network of one of New York's neighbors: ISO-NE (`ISONE`), Ontario (`IESO`) or PJM (`PJM`).
The network is the baseline network with a single zone, the region. It predicts the region's total load from one
temperature, the population-weighted mean of the temperatures of the region's zones (ISO-NE's eight load zones,
Ontario, or PJM's 20 transmission zones) in a `T2_zones_<experiment>.parquet` file. Day of week and holidays are taken
in Eastern time, with the US federal holidays for ISO-NE and PJM and Ontario's holidays for IESO. The load file is the
output of `download-isone` for ISO-NE (its eight load zones, which `train-region` sums), `download-ieso --kind
ontario` for IESO (Ontario Demand) or `download-ferc714` for PJM (PJM's total from FERC Form 714). The Julia
`download-isone` skips the `.xls` workbooks of 2003-2016, so ISO-NE's file for 2003-2019 comes from the Python version
(the first command below). By default ISO-NE's network trains on 2004-2019 and IESO's on 2003-2019, the full
calendar years in which all of the region's zones have load. PJM's trains on 2014 and 2016-2019, FERC Form 714's full
years after EKPC joined PJM in June 2013 without 2015, whose monthly totals are too low (`docs/design.md`,
"Neighboring regions' load data" and open item 8).

```
# historical load: ISO-NE's from the Python version, IESO's and PJM's from the Julia one
uv run --project python ny-load-model download-isone --years 2003-2019 --raw-dir data/isone \
    --out data/isone/load_2003_2019.parquet
julia --project=. -m NYLoadModel download-ieso --years 2002-2019 --raw-dir data/ieso \
    --out data/ieso/ontario_2002_2019.parquet
julia --project=. -m NYLoadModel download-ferc714 --years 2006-2019 --raw-dir data/ferc714 \
    --out data/ferc714/pjm_2006_2019.parquet

# one network per region, trained on TGW's historical temperatures
julia --project=. -m NYLoadModel train-region --region ISONE --load data/isone/load_2003_2019.parquet \
    --temperature data/neighbors/tgw/T2_zones_historical_1980_2019.parquet --out models/isone.network.json
julia --project=. -m NYLoadModel train-region --region IESO --load data/ieso/ontario_2002_2019.parquet \
    --temperature data/neighbors/tgw/T2_zones_historical_1980_2019.parquet --out models/ieso.network.json
julia --project=. -m NYLoadModel train-region --region PJM --load data/ferc714/pjm_2006_2019.parquet \
    --temperature data/neighbors/tgw/T2_zones_historical_1980_2019.parquet --out models/pjm.network.json

# the regions' load for each weather year, one column per network in the order given
julia --project=. -m NYLoadModel region-series \
    --temperature data/neighbors/tgw/T2_zones_historical_1980_2019.parquet --years all \
    --model models/isone.network.json models/pjm.network.json models/ieso.network.json \
    --out-dir time_series/neighbors/historical
```

`region-series` writes `neighbor_load_<year>.csv` for each weather year: a `datetime` column on ACORN's 2019 calendar,
then one column per network, named by its region, in MW. As `build` does for New York, it predicts the year's 8,760
UTC hours without 29 February and takes day of week and holidays from the same hours of 2019. The year input is each
network's last training year (2019 with the commands above), so every weather year is at that year's load level;
`--network-year` sets another year. With `--years all`, the historical file gives weather years 1981-2019. The command
also writes `neighbor_load_summary.csv`, with each year's annual energy (TWh) and peak (MW) by region.

The networks hold no growth in EV charging. `neighbor_ev` gives each region's increase in EFS's light-duty-vehicle
load from 2018 to a model year, summed over its states, hourly on ACORN's 2019 calendar; a region outside EFS (IESO)
takes New York's increase per unit of load. `write_neighbor_ev` writes it as `neighbor_ev_<year>.csv` beside each
`neighbor_load_<year>.csv`, with the same columns, and `neighbor_ev_summary.csv` (docs/design.md, "Neighbors' EV load
from EFS").

`python/scripts/compare_pjm_sources.py` trains PJM's network three ways, on the sum of Data Miner's 20 zones (2014-2019,
and 2014 and 2016-2019) and on FERC Form 714's PJM total (2014 and 2016-2019), and writes each network's hourly
predictions for every TGW experiment, with annual energy and peaks, to the folder it is given. Because it uses Data
Miner's data, its outputs are for use inside the lab only and go under `data/`:

```
python/.venv/bin/python python/scripts/compare_pjm_sources.py data/neighbors/tgw \
    data/pjm/load_2002_2019.parquet data/ferc714/pjm_2006_2019.parquet data/pjm/compare
```

### PJM_East and PJM_Rest

The GenX case divides PJM into PJM_East (transmission zones AECO, BGE, DPL, JCPL, PECO, PEPCO, PSEG and RECO) and
PJM_Rest (the other 12). EIA-930's subregion files give PJM's hourly load by transmission zone from 18 September 2018,
and TGW's historical temperatures end in 2019, so the two overlap for 15.5 months. The package gives each region its
load in two ways, compared in `docs/design.md` ("Splitting PJM between PJM_East and PJM_Rest"), of which Vivek chose
the first, with the cooling term, on 2026-12-14:
- `pjm-share` fits PJM_East's share of PJM's load on the subregion files, with a value for each month, Eastern hour
  and day type and, with `--temperature`, a temperature term: `--term cooling` (the default) for PJM_East's and
  PJM_Rest's cooling degrees above `--cooling-base` (default 18 °C), with one coefficient each for the whole year, or
  `--term season` for PJM_East's temperature minus PJM_Rest's, with a coefficient for each season. Then
  `region-series --pjm-share` writes PJM_East (the PJM network's total times the share) and PJM_Rest (the rest) in
  place of the PJM column;
- `train-region --region PJM_East` and `--region PJM_Rest` train a network for each region on the sum of its zones,
  like the other neighbors' networks, on the overlap only.

```
# PJM's load by transmission zone (the files for July 2018 to June 2026 are complete half-years)
julia --project=. -m NYLoadModel download-eia930 --years 2018-2026 --raw-dir data/eia930 \
    --out data/eia930/pjm_zones_2018_2026.parquet

# PJM_East's share (cooling term), fitted on the complete half-years, at 2019's level (the PJM network's year input)
julia --project=. -m NYLoadModel pjm-share --load data/eia930/pjm_zones_2018_2026.parquet --until 2026-07-01 \
    --temperature data/neighbors/tgw/T2_zones_historical_1980_2019.parquet --out models/pjm_share.json
julia --project=. -m NYLoadModel region-series \
    --temperature data/neighbors/tgw/T2_zones_historical_1980_2019.parquet --years all \
    --model models/isone.network.json models/pjm.network.json models/ieso.network.json \
    --pjm-share models/pjm_share.json --out-dir time_series/neighbors/historical

# or a network for each region
julia --project=. -m NYLoadModel train-region --region PJM_East --load data/eia930/pjm_zones_2018_2026.parquet \
    --temperature data/neighbors/tgw/T2_zones_historical_1980_2019.parquet --out models/pjm_east.network.json
```

The share's level is that of one year (`--year`, by default 2019, the PJM network's last training year), because
PJM_Rest's load has grown faster than PJM_East's since 2019. `scripts/compare_pjm_split.jl` trains the networks of
the comparison (`train <fold>`, one fold per process) and compares the two approaches on held-out months of 2019, on
TGW's historical weather years and on its future experiments (`compare`); its header gives the arguments.

### Published networks and series

The trained networks, PJM_East's share and the load series are files of the GitHub release `data-2026-12-14`, which
`Artifacts.toml` records with their checksums. `published_path(name)` downloads one on first use and returns its
folder:

```julia
using NYLoadModel
dir = NYLoadModel.published_path("ny_networks")
model = NYLoadModel.load_model(joinpath(dir, "baseline.network.json"))
```

To pass the folder to a command's option, print it:

```
julia --project=. -e 'using NYLoadModel; print(NYLoadModel.published_path("ny_networks"))'
```

| Name | Contents |
|---|---|
| `ny_networks` | New York's networks: baseline, ResStock upgrade 1, and ComStock upgrades 1 and 8 |
| `neighbor_networks` | the networks of ISO-NE, PJM (trained on FERC Form 714) and IESO, and PJM_East's share of PJM's load (`pjm_share.json`, fitted on EIA-930's load by PJM transmission zone) |
| `ny_load_historical` | New York's baseline, residential and commercial series at full adoption, for TGW's historical weather years 1982-2019 |
| `neighbor_load_<experiment>` | the neighbors' series for one TGW experiment: `historical` (1982-2019) or one of the eight futures (weather years 2021-2059 in the `_2020_2059` experiments and 2061-2099 in the `_2060_2099` experiments), for example `neighbor_load_rcp85hotter_2060_2099`; columns ISONE, PJM_East, PJM_Rest and IESO |

Each folder's NOTICE.md gives the sources of its files and their terms, and the commit and settings that produced them.
The networks trained on load from PJM's Data Miner are not published, because PJM's terms prohibit redistributing data
derived from Data Miner 2 without a PJM redistribution license
(https://apiportal.pjm.com/content/html_widgets/dhb6u.html).

Release `data-2026-12-13`, which the ACORN runs of 13 December 2026 used, holds the same networks and the
neighbors' series with PJM's total in one column, and no share. `data-2026-12-14` adds `pjm_share.json` to
`neighbor_networks` and splits PJM in each `neighbor_load_<experiment>`; in every hour PJM_East and PJM_Rest sum to
the PJM column of `data-2026-12-13`, and ISONE and IESO are unchanged. Its `ny_networks` and `ny_load_historical` are
copies of `data-2026-12-13`'s tarballs, so that one release holds every artifact. Neither release has New York series
for the future experiments, because New York's zone temperatures for those experiments had not been extracted.

To publish a new set, put each artifact's files and a NOTICE.md in a folder and run

```
julia --project=. scripts/publish_artifacts.jl <release tag> <tarball dir> <name>=<folder> [<name>=<folder> ...]
```

It writes `<name>.tar.gz` for each folder and points `<name>` in `Artifacts.toml` at the release `<release tag>`.
Create that release, upload the tarballs, and commit `Artifacts.toml` with a new package version, so that each version
of NYLoadModel loads one set.

## Contribution Guidelines

Please report bugs and ask questions in the repository's
[GitHub issues](https://github.com/NY-Energy-Transition/ny-load-model/issues), and propose changes as pull requests.

## API Reference

There is no separate API documentation. The comment or docstring at the top of each file describes what it does,
and `julia --project=. -m NYLoadModel <command> --help` lists each command's options. The modules in `src/` are:

| Module | Contents |
|---|---|
| `nyiso` | download NYISO's integrated real-time actual load (palIntegrated) and convert it to hourly UTC load by zone |
| `isone` | download ISO-NE's SMD hourly workbooks and convert them to hourly UTC load by zone |
| `ieso` | download IESO's hourly demand reports (Ontario Demand or the ten zones) and convert them to hourly UTC load |
| `ferc714` | download PUDL's FERC Form 714 hourly demand table and convert PJM's rows to hourly UTC total load |
| `pjm` | download PJM's hourly metered load from Data Miner (needs a key) and convert it to hourly UTC load by transmission zone |
| `series` | helpers for hourly tables, shared by the load readers |
| `weather` | read zonal temperature; previous-24-hour means; gap filling for station records; the neighbors' zone temperatures from TGW cells |
| `timefeatures` | time conventions, day of week and holidays in local time (US federal or Ontario calendar), ACORN's 2019 calendar |
| `networks` | perceptrons trained from several seeds and averaged |
| `training` | training the networks with Lux.jl, as scikit-learn's `MLPRegressor` trains them |
| `models` | reading and writing models as `.network.json` files |
| `baseline` | the baseline network, for NYISO's zones by default or another region's |
| `buildings` | NREL downloads and the residential and commercial networks |
| `efs` | download NREL's Electrification Futures Study profiles for one state; annual energy and increase by end use |
| `levels` | electrification levels: by zone for the series, and ACORN's `load_scaling` from a target, EFS or adoption percentages |
| `ev` | EVI-Pro Lite's charging curves and the EV series by zone |
| `allocation` | zone shares and bus participation factors |
| `sienna` | writers for ACORN's series and configs |
| `build` | weather years in, ACORN files out |
| `regions` | the neighboring regions' networks (ISO-NE, IESO and PJM) and their load series |
| `published` | the networks and load series published with the GitHub releases (`Artifacts.toml`) |
| `cli` | the command line, `julia --project=. -m NYLoadModel` |

`docs/design.md` records the decisions behind the model, its tests against observed load, and the open items.
`experiments/day_of_week/` holds the code and results of those tests.
