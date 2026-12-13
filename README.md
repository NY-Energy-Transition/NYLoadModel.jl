# ny-load-model

ny-load-model builds hourly electricity load for New York's 11 NYISO zones (A to K) from weather, for
[sienna_ny](https://github.com/vsrikrish/sienna_ny), a production-cost model of the New York grid.

## Purpose

For each weather year, ny-load-model writes sienna_ny's load series (`load_<component>_<year>.csv`). For a run, it
also writes the zone shares and bus participation factors that spread each zone's load over buses
(`config/load/load_<component>_config.csv`).

sienna_ny's load has four components, and this package writes three of them:
- baseline: electricity use at the level of the last training year (2019 with the commands below), from neural
  networks trained on NYISO's historical zonal load and zonal temperature;
- residential and commercial: the electricity that an NREL upgrade adds, from networks trained on NREL's ResStock
  and ComStock load profiles, times an electrification level for each zone. An upgrade is a set of measures applied
  to every modeled building; the defaults are ResStock upgrade 1 and ComStock upgrade 32;
- EV: not yet included. A sienna_ny run keeps its own `load_ev` files.

An electrification level of 1 is full adoption: every building in the NYISO region takes the upgrade. The level is
set in one of two places:
- in the series: `build` multiplies each zone's full-adoption load by the zone's level. The levels are given
  directly, or calibrated so that the upgrade adds a target annual energy (TWh) in one weather year, such as the
  energy that building electrification adds in an Electrification Futures Study (EFS) scenario. Levels can differ by
  zone. The run's `simulation.json` then sets `load_scaling` to 1.0 for `res` and `com`;
- in `load_scaling`: `build --resstock-level 1 --comstock-level 1` writes the series at full adoption, and the `res`
  and `com` entries of `load_scaling` are the levels, the same in every zone. One set of series can then be used at
  every level, as in a search for the levels at which a portfolio still meets a reliability standard.

The baseline series is at the load level of the network's last training year (2019 with the commands below), so a
`load_scaling` of 1.0 for `base` keeps that load level and 1.1 raises every hour by 10%.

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
  sample buildings of that type. `docs/design.md` compares the resulting zone shares with those of sienna_ny's
  `test_run` configs.
- NREL's 15-minute timestamps are read as standard time, each marking the end of its step. acorn-julia reads them as
  New York clock time, which switches to daylight saving time from March to November, and assigns each step to the
  hour it starts in. Its hours therefore run 15 minutes early all year, and another hour early from March to
  November.
- The default commercial upgrade is ComStock 32 (heat pumps with ventilation measures) instead of acorn-julia's 31,
  which also includes lighting and envelope measures whose savings offset part of its heat pumps' added load.
- The electrification level is a multiplier for each sector, built into the series (where it can differ by zone) or
  set as sienna_ny's `load_scaling` on series written at full adoption. acorn-julia's runs
  scale ResStock to half of a GenX case's peak load and apply the same factor to ComStock
  (`runs/low_RE_high_elec_iter0/construct_inputs.ipynb`, commit 5276057).
- Day of week and holidays come from one calendar for every weather year: 2019 by default, because sienna_ny labels
  every weather year's series with 2019 dates.
- The county tables behind the zone shares and bus participation factors are shipped (`src/ny_load_model/data/`), so
  the package needs no geopandas or shapefiles. `scripts/make_county_increase.py` and `scripts/make_county_buses.py`
  rebuild them.

## Journal reference

There is no journal article on the model yet.

## Data reference

The New York model uses three datasets that are not stored in this repository: NYISO's zonal load, which `download-nyiso`
downloads; NREL's building load profiles, whose aggregates `train-buildings` downloads; and zonal temperature from
acorn-julia.

NYISO publishes its integrated real-time actual load (palIntegrated) by zone and hour, one zip of daily CSV files per
month. `download-nyiso` downloads each month from
`https://mis.nyiso.com/public/csv/palIntegrated/<YYYYMM01>palIntegrated_csv.zip`.

The building networks are trained on NREL's End-Use Load Profiles for the U.S. Building Stock in 2018 weather, from
the Open Energy Data Initiative (OEDI). The residential network uses ResStock 2024 release 2
(`2024/resstock_amy2018_release_2`), upgrade 1 (ENERGY STAR air-source heat pump with electric backup). The
commercial network uses ComStock 2024 release 1 (`2024/comstock_amy2018_release_1`), upgrade 32 by default or upgrade
31. The package reads two kinds of files from each release:

```
https://oedi-data-lake.s3.amazonaws.com/nrel-pds-building-stock/end-use-load-profiles-for-us-building-stock/<release>/
    timeseries_aggregates/by_iso_rto_region/upgrade%3D<n>/iso_rto_region%3DNYISO/up<n>-nyiso-<building type>.csv
    metadata_and_annual_results/by_state/state%3DNY/parquet/NY_upgrade<n>_metadata_and_annual_results.parquet
```

The aggregates are 15-minute load profiles summed over the NYISO region for each building type, which
`train-buildings` trains on. The annual results are New York's per-building results, from which
`scripts/make_county_increase.py` builds the shipped county table, `county_increase.csv` (from files downloaded on
2026-12-09). For ComStock, the script also reads the baseline file (`NY_baseline_metadata_and_annual_results.parquet`),
because the table's January, February and December increase is the upgrade's monthly consumption minus the
baseline's. The OEDI READMEs of both releases give the DOI of the dataset:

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

For the neighboring regions, `download-isone`, `download-ieso`, `download-ferc714` and `download-pjm` download
historical load:

- ISO New England's SMD hourly data, one workbook a year for 2003-2019, by load zone, from the paths listed in
  `isone.py` under `https://www.iso-ne.com/static-assets/documents/`;
- IESO's hourly demand reports, `https://reports-public.ieso.ca/public/Demand/PUB_Demand_<YYYY>.csv` (Ontario
  Demand, from 2002) and `https://reports-public.ieso.ca/public/DemandZonal/PUB_DemandZonal_<YYYY>.csv` (ten zones,
  from 2003). IESO's website terms of use (read 2026-12-09) license them for use and reproduction if each copy
  carries IESO's copyright notice and a reference to those terms;
- PJM's hourly total load from FERC Form 714, as the Public Utility Data Liberation project (PUDL, Catalyst
  Cooperative) publishes it: the table `out_ferc714__hourly_planning_area_demand` of PUDL release v2026.12.0,
  `https://s3.us-west-2.amazonaws.com/pudl.catalyst.coop/v2026.12.0/out_ferc714__hourly_planning_area_demand.parquet`
  (161 MB), licensed under Creative Commons Attribution 4.0, which requires attribution. The PJM network is to be
  trained on this series;
- for checks inside the lab only, PJM's hourly metered load by load area (`hrl_load_metered`) from its Data Miner API,
  `https://api.pjm.com/api/v1/hrl_load_metered`, which needs a subscription key from `https://apiportal.pjm.com`;
  `download-pjm` reads it from the environment variable `PJM_DATAMINER_KEY`. PJM's terms allow internal use only and
  forbid redistributing the data, or anything derived from it, without a PJM membership (`docs/design.md`,
  "Neighboring regions' load data"). Without PJM's permission or a membership, the downloaded files, the networks
  trained on them and the series those networks predict therefore stay out of this repository and any archive.

`scripts/hopper/extract_tgw_cells.py` reads the TGW simulations' own hourly files (`tgw_wrf_<scenario>_hourly_*.nc`)
on Hopper. The table of grid cells it reads, `neighbor_weights.csv`, also holds the population weights with which
`weather.zone_temperature` averages the cells into zone temperatures. It is built from the Census Bureau's 2010
centers of population by county (https://www2.census.gov/geo/docs/reference/cenpop2010/county/), EIA-861's 2019
service territories (https://www.eia.gov/electricity/data/eia861/), GeoNames' `cities15000` table
(https://download.geonames.org/export/dump/, CC BY 4.0) and the TGW grid's coordinates.

The tables shipped in `src/ny_load_model/data/` are listed with their sources in
`src/ny_load_model/data/PROVENANCE.md`.

## Installation

### Dependencies

The package needs Python 3.12 or later. `pyproject.toml` sets only lower bounds on the dependencies, because
acorn-julia locks pandas 2.2 and sienna_ny requires pandas 3, and both should be able to install this package. The
versions below are those in `uv.lock`.

| Package | Version | Repository Link | DOI |
|---|---|---|---|
| numpy | 2.5.5 | [numpy/numpy](https://github.com/numpy/numpy) | -- |
| pandas | 3.1.2 | [pandas-dev/pandas](https://github.com/pandas-dev/pandas) | [10.5281/zenodo.24692789](https://doi.org/10.5281/zenodo.24692789) |
| scikit-learn | 1.9.1 | [scikit-learn/scikit-learn](https://github.com/scikit-learn/scikit-learn) | -- |
| pyarrow | 26.0.1 | [apache/arrow](https://github.com/apache/arrow) | -- |
| netCDF4 | 1.7.5.1.post1 | [Unidata/netcdf4-python](https://github.com/Unidata/netcdf4-python) | -- |
| openpyxl | 3.1.5 | [openpyxl/openpyxl](https://foss.heptapod.net/openpyxl/openpyxl) | -- |
| xlrd | 2.0.2 | [python-excel/xlrd](https://github.com/python-excel/xlrd) | -- |
| pytest | 9.2.0 | [pytest-dev/pytest](https://github.com/pytest-dev/pytest) | -- |

pyarrow reads and writes `.parquet` files and is installed by the optional `parquet` extra. netCDF4 reads TGW's WRF
files for `scripts/hopper/extract_tgw_cells.py` and is installed by the optional `tgw` extra. openpyxl and xlrd read
ISO-NE's `.xlsx` and `.xls` workbooks and are installed by the optional `neighbors` extra. pytest runs the tests. All
of them are in the `dev` dependency group. `scripts/make_county_buses.py` also needs geopandas, which
`uv run --with geopandas` supplies.

### Instructions

Installation uses [uv](https://github.com/astral-sh/uv). sienna_ny's branch `derating-genx-ties` includes this package
as the submodule `ny-load-model/` and lists it in its `pyproject.toml` as an editable source, so cloning that branch
with its submodules and running `uv sync` in its root installs it:

```
git clone --recurse-submodules -b derating-genx-ties https://github.com/vsrikrish/sienna_ny.git
cd sienna_ny
uv sync
```

In an existing clone of sienna_ny, `git submodule update --init ny-load-model` fetches it. To add the package to
another uv project the same way, run `git submodule add https://github.com/vsrikrish/ny-load-model.git
ny-load-model` and `uv add --editable --no-workspace ./ny-load-model` in that project's root.

On its own, from this repository's root: `uv sync`, then `uv run pytest` to run the tests.

### Julia version

The package is being ported to Julia as `NYLoadModel` (`Project.toml`, `src/*.jl`, and its tests in `test/`; the
Python tests are in `tests/`), one module at a time. The Julia version has:
- the calendar inputs (`src/timefeatures.jl`) and the temperature functions (`src/weather.jl`);
- the downloads and readers of historical load (`src/nyiso.jl`, `src/isone.jl`, `src/ieso.jl`, `src/pjm.jl` and
  `src/ferc714.jl`, one module each). They read ISO-NE's `.xlsx` workbooks (2017-2019) but not the legacy `.xls` ones
  (2003-2016);
- prediction with the baseline and building networks (`src/networks.jl`, `src/baseline.jl`, `src/buildings.jl`,
  `src/models.jl`), and the NREL downloads and readers (`src/buildings.jl`);
- the allocation to buses, the electrification levels, the sienna_ny files and the build (`src/allocation.jl`,
  `src/levels.jl`, `src/sienna.jl`, `src/build.jl`);
- the training of the baseline and building networks (`src/training.jl`);
- every `ny-load-model` command (`src/cli.jl`).

The Julia version trains the networks as scikit-learn's `MLPRegressor` (scikit-learn 1.9.1) does in the Python package.
The networks have two hidden layers of 100 ReLU units and starting weights drawn as scikit-learn draws them. They are
trained with Adam as scikit-learn writes it (the bias correction in the step size, and ε added to the uncorrected √v),
on batches of 200 hours reshuffled every epoch, with an L2 penalty of 1e-4. Early stopping uses the R² of a random 10%
of the hours, held out from training, and keeps the weights from the epoch with the best R². The random numbers come
from Julia's `Xoshiro`, so a network trained in Julia differs from the Python network of the same seed.
`scripts/export_networks.py` writes a Python model's networks to a `.network.json` file, which the Julia version loads.
The Julia modules are checked against the Python package. In the parity checks below:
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

The Julia version needs Julia 1.12 or later. The versions below are those in `Manifest.toml`.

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

To install the Julia version and run its tests, from the repository root:

```
julia --project=. -e 'using Pkg; Pkg.instantiate(); Pkg.test()'
```

The commands take the same options as in Python, except that models are `.network.json` files: the training commands
write them, and `calibrate` and `build` read them. `julia --project=. -m NYLoadModel <command> --help` lists the
options. For example, to train the models of Getting Started in Julia, with `--years 2002-2019` so that the baseline's
last training year is 2019, and build with them:

```
julia --project=. -m NYLoadModel train-baseline --load data/nyiso/load.parquet \
    --temperature zonal_T2C_historical_1980_2019.csv --years 2002-2019 --out models/baseline.network.json
julia --project=. -m NYLoadModel train-buildings --stock resstock --cache-dir data/nrel \
    --temperature zonal_T2C_historical_1980_2019.csv --out models/resstock_up01.network.json
julia --project=. -m NYLoadModel train-buildings --stock comstock --cache-dir data/nrel \
    --temperature zonal_T2C_historical_1980_2019.csv --out models/comstock_up32.network.json
julia --project=. -m NYLoadModel build --temperature zonal_T2C_historical_1980_2019.csv --years 1980-2019 \
    --series-dir <TIMESERIES_DIR> --config-dir <run>/config/load --baseline-model models/baseline.network.json \
    --resstock-model models/resstock_up01.network.json --resstock-level 0.5 \
    --comstock-model models/comstock_up32.network.json --comstock-level 0.25
```

To build with models trained in Python instead, export them first:
`uv run python scripts/export_networks.py models/baseline.pkl models/resstock_up01.pkl models/comstock_up32.pkl`.

The scripts in `test/parity/` run the parity check. `write_python.py` writes synthetic inputs and the Python package's
outputs to a directory. `compare.jl` computes the same quantities in Julia from those inputs, and stops with an error
if a calendar feature or holiday date differs or a temperature differs by more than 1e-10 °C.

```
uv run python test/parity/write_python.py <directory>
julia --project=. test/parity/compare.jl <directory>
```

For the readers, `write_readers_python.py` writes the Python readers' tables from a directory with one folder per
source (`nyiso`, `isone`, `ieso`, `ferc714`, `pjm`), each the folder given to that source's download command as
`--zip-dir` or `--raw-dir`. `compare_readers.jl` reads the same files with the Julia readers, compares each table the
Python script wrote, and stops with an error if the hours or missing hours differ or a load differs by more than
1e-9 MW. To write only some sources' tables, list them after the output directory. The tables made from PJM's Data
Miner files, and the lines the two scripts print for them, must stay in the lab (see Data reference).

```
uv run python test/parity/write_readers_python.py data <directory> [nyiso isone ieso ferc714 pjm]
julia --project=. test/parity/compare_readers.jl data <directory>
```

For the NREL readers, `write_nrel_python.py` writes the hourly increases and county tables from the directory given to
`scripts/make_county_increase.py`, and `compare_nrel.jl` stops with an error if a Julia table has different hours or
counties or a value differs by more than 1e-6. For the build, `write_build_python.py` runs the Python build for the
given weather years with a directory of models (`baseline.pkl` or `baseline_airport.pkl`, `resstock_up01.pkl` and
`comstock_up32.pkl`, with the `.network.json` files that `scripts/export_networks.py` writes beside them), at
residential level 0.5 and commercial level 0.25. `compare_build.jl` runs the same build in Julia with the exported
networks, and stops with an error if a file has different rows, columns or labels or a value differs by more than 1e-6.

```
uv run python test/parity/write_nrel_python.py <NREL cache directory> <directory>
julia --project=. test/parity/compare_nrel.jl <NREL cache directory> <directory>
uv run python test/parity/write_build_python.py <temperature> <model directory> 2012,2016 <directory>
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
scores it on that year, as `scripts/smoke_baseline.py` does in Python.

```
uv run python test/parity/write_optimizer_python.py <file>
julia --project=. test/parity/compare_optimizer.jl <file>
uv run python test/parity/write_training_replay_python.py <file> [training command and options]
julia --project=. test/parity/compare_training_replay.jl <file>
julia --project=. test/parity/compare_training.jl <temperature> <Python model> <Julia model> [years]
julia --project=. test/parity/holdout_baseline.jl <load> <temperature> [test year] [model file]
```

## Getting Started

Each command has `--help`. These commands build sienna_ny's files from acorn-julia's historical TGW temperatures:

```
# NYISO load, 2002-2019, in UTC
ny-load-model download-nyiso --years 2002-2019 --zip-dir data/nyiso/zips --out data/nyiso/load.parquet

# baseline network (trains on the years with both load and temperature: 2002-2019)
ny-load-model train-baseline --load data/nyiso/load.parquet \
    --temperature zonal_T2C_historical_1980_2019.csv --out models/baseline.pkl

# building networks (NREL NYISO aggregates, 2018 weather; downloads to the cache on first use). Each zone's 2018
# total comes from the shipped county table, which holds ResStock upgrade 1 and ComStock upgrades 31 and 32. For
# another upgrade, rerun scripts/make_county_increase.py with every upgrade the table should keep, since it rewrites
# the table with only those given
ny-load-model train-buildings --stock resstock --cache-dir data/nrel \
    --temperature zonal_T2C_historical_1980_2019.csv --out models/resstock_up01.pkl
ny-load-model train-buildings --stock comstock --cache-dir data/nrel \
    --temperature zonal_T2C_historical_1980_2019.csv --out models/comstock_up32.pkl

# levels that make the upgrade add a target energy in one weather year
# (TWh: one statewide number, or a CSV with columns zone and twh)
ny-load-model calibrate --model models/resstock_up01.pkl --temperature zonal_T2C_historical_1980_2019.csv \
    --year 2012 --target-twh targets_res.csv --out levels_res.csv

# sienna_ny files for every weather year the temperature file covers completely (1981-2019 here, since the file
# starts an hour into 1980); --years also takes a list such as 1981-2000,2005
ny-load-model build --temperature zonal_T2C_historical_1980_2019.csv --years all \
    --series-dir time_series/historical --config-dir runs/<run>/config/load \
    --baseline-model models/baseline.pkl \
    --resstock-model models/resstock_up01.pkl --resstock-level levels_res.csv \
    --comstock-model models/comstock_up32.pkl --comstock-level 0.1
```

`build` also writes `load_summary.csv` (annual energy and peak by year and component) to the series directory.
Saved models are pickles with a `.json` file beside them that lists the inputs, training years and library
versions. Load only model files you made, since unpickling a file runs code in it.

On Hopper, the lab's computing cluster, two scripts in `scripts/hopper/` train the networks on acorn-julia's
`zonal_T2C_historical_1980_2019.csv`. Both run from the repository root and take the temperature file as their first
argument:

```
bash scripts/hopper/prepare.sh <zonal temperature CSV>
sbatch scripts/hopper/train_tgw.sbatch <zonal temperature CSV>
```

`prepare.sh` runs once on the login node. It installs the environment and downloads NYISO's load for 2002-2019 and
NREL's NYISO aggregates for ResStock upgrade 1 and ComStock upgrades 32 and 31 (about 1.1 GB), skipping files already
downloaded. `train_tgw.sbatch` trains the baseline network and the three building networks, and tests a baseline
trained without one year (2016 by default) against that year's observed load. It then writes the statewide annual
energy and peak load that each network predicts in each weather year of the temperature file after the first
(1981-2019 for the historical file), with `scripts/hopper/check_tgw.py`. All outputs go to `models/tgw/`. The
comments at the top of `train_tgw.sbatch` list its outputs and the environment variables that change its defaults.

After `train_tgw.sbatch`, `scripts/hopper/build_tgw.sbatch` writes sienna_ny's load series for every TGW
experiment from those networks. It takes the folder that holds acorn-julia's `zonal_T2C_<experiment>.csv` files, one
per experiment:

```
sbatch scripts/hopper/build_tgw.sbatch <zonal temperature directory>
```

For each experiment it writes every year the file covers completely (`build --years all`) to
`models/tgw/series/<experiment>/`. The residential and commercial series are at full adoption, so a run sets the
electrification level with sienna_ny's `load_scaling`. From the historical file the script also writes the bus
participation files to `models/tgw/series/config/`. Each experiment takes about 40 seconds on a laptop. The comments
at the top of the script list the environment variables that change its defaults.

`scripts/hopper/extract_tgw_cells.sbatch` reads hourly 2 m temperature from each of the nine TGW experiments at the
grid cells in `src/ny_load_model/data/neighbor_weights.csv`: those nearest the centers of population of the
counties in ISO-NE's load zones and PJM's transmission zones, and Ontario's places of more than 15,000 people.
`weather.zone_temperature` averages them, weighted by population, into each zone's temperature. These temperatures
are for load models of the neighboring regions, which the package does not train as of 2026-12-11. The script runs
one array task per experiment, from the repository root, after `prepare.sh`, and takes the folder that holds the
experiments' folders as its argument:

```
sbatch scripts/hopper/extract_tgw_cells.sbatch <TGW directory>
```

Each task writes two Parquet files to `data/neighbors/tgw/`: the cells' temperatures, `T2_cells_<experiment>.parquet`,
and the 29 zones' temperatures, `T2_zones_<experiment>.parquet` (`ny-load-model neighbor-temperature`). The zone files
are the ones to copy back for training.

`scripts/compare_pjm_sources.py` trains PJM's network three ways, on the sum of Data Miner's 20 zones (2014-2019, and
2014 and 2016-2019) and on FERC Form 714's PJM total (2014 and 2016-2019), and writes each network's hourly
predictions for every TGW experiment, with annual energy and peaks, to the folder it is given. Because it uses Data
Miner's data, its outputs are for use inside the lab only and go under `data/`:

```
python scripts/compare_pjm_sources.py data/neighbors/tgw data/pjm/load_2002_2019.parquet \
    data/ferc714/pjm_2006_2019.parquet data/pjm/compare
```

## Contribution Guidelines

Please report bugs and ask questions in the repository's
[GitHub issues](https://github.com/vsrikrish/ny-load-model/issues), and propose changes as pull requests.

## API Reference

There is no separate API documentation. Each module's docstring describes what it does, and
`ny-load-model <command> --help` lists each command's options. The modules in `src/ny_load_model/` are:

| Module | Contents |
|---|---|
| `nyiso` | download NYISO's integrated real-time actual load (palIntegrated) and convert it to hourly UTC load by zone |
| `isone` | download ISO-NE's SMD hourly workbooks and convert them to hourly UTC load by zone |
| `ieso` | download IESO's hourly demand reports (Ontario Demand or the ten zones) and convert them to hourly UTC load |
| `ferc714` | download PUDL's FERC Form 714 hourly demand table and convert PJM's rows to hourly UTC total load |
| `pjm` | download PJM's hourly metered load from Data Miner (needs a key) and convert it to hourly UTC load by transmission zone |
| `weather` | read zonal temperature; previous-24-hour means; gap filling for station records; the neighbors' zone temperatures from TGW cells |
| `timefeatures` | time conventions, day of week and holidays in local time (US federal or Ontario calendar), sienna_ny's 2019 calendar |
| `networks` | perceptrons trained from several seeds and averaged; saving and loading models |
| `baseline` | the baseline network, for NYISO's zones by default or another region's |
| `buildings` | NREL downloads and the residential and commercial networks |
| `levels` | electrification levels and their calibration |
| `allocation` | zone shares and bus participation factors |
| `sienna` | writers for sienna_ny's series and configs |
| `build` | weather years in, sienna_ny files out |
| `ev` | placeholder for the EV model |
| `cli` | the `ny-load-model` command |

`docs/design.md` records the decisions behind the model, its tests against observed load, and the open items.
`experiments/day_of_week/` holds the code and results of those tests.
