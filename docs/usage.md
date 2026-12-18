# Using NYLoadModel

Each command runs as `julia --project=. -m NYLoadModel <command>`, and its `--help` lists its options.

## Electrification levels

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

## New York's series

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

## On a cluster

On a SLURM cluster, the scripts in `scripts/hopper/` run the Python version, in the environment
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

## Neighboring regions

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
load in two ways, compared in `docs/design.md` ("Splitting PJM between PJM_East and PJM_Rest"); the first, with the
cooling term, was chosen on 2026-12-14:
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

## Releases of the networks and series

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

## Time zones after 2037

By default, TimeZones.jl computes time zone transitions only through 2037. For a later hour, `local_time` takes the UTC
offset at the same date and time in the latest year before 2038 with the same calendar (1 January on the same weekday,
and a leap year exactly when the hour's year is one). Python's zoneinfo instead applies each zone's latest daylight
saving rule to every year after 2037. For New York, Toronto and Chicago the two give the same offset for every hour
from 2038 to 2100.

## Code layout

The comment or docstring at the top of each file describes what it does. The modules in `src/` are:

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
