# The Python version and parity checks

The package was first written in Python and then ported to Julia. The Python version, its parity checks and its cluster
scripts are at the tag `python-final`; that tag's `python/README.md` lists the Python dependencies and how to install
them. This page records the checks. That version's scripts in `python/scripts/` also build the tables in `src/data/`,
convert networks trained in Python to `.network.json` files (`export_networks.py`) and compare PJM's two load sources
(`compare_pjm_sources.py`). Its `python/src/ny_load_model/data` is a link to `src/data/`, so both versions read the same
tables.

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
- on TGW's first historical week, `scripts/tgw/extract_tgw_cells.jl` writes the same cells, hours and values as the
  Python version's extraction script (a direct comparison of the two output files, not one of the scripts in
  `test/parity/`);
- from the same raw files (NYISO 2002-2019, ISO-NE 2017-2019, IESO's Ontario and zonal reports and the FERC 714
  table), each reader gives the same hours and missing hours as Python's, and loads that differ by less than 1e-12 MW.
  The PJM reader was checked the same way, inside the lab, on PJM's Data Miner files. The ISO-NE workbook reader has
  since been removed. The FERC 714 reader's handling of ISO-NE's rows was written after these checks and has no Python
  counterpart;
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

The parity checks run from a checkout of the tag `python-final`, with the scripts in its `test/parity/`.
`write_python.py` writes synthetic inputs and the Python package's outputs to a directory. `compare.jl` computes the
same quantities in Julia from those inputs, and stops with an error if a calendar feature or holiday date differs or a
temperature differs by more than 1e-10 °C.

```
uv run --project python test/parity/write_python.py <directory>
julia --project=. test/parity/compare.jl <directory>
```

For the readers, `write_readers_python.py` writes the Python readers' tables from a directory with one folder per
source (`nyiso`, `isone`, `ieso`, `ferc714`, `pjm`), each the folder given to that source's download command as
`--zip-dir` or `--raw-dir`. `compare_readers.jl` reads the same files with the Julia readers, compares each table the
Python script wrote, and stops with an error if the hours or missing hours differ or a load differs by more than
1e-9 MW. To write only some sources' tables, list them after the output directory. The tables made from PJM's Data
Miner files, and the lines the two scripts print for them, must stay in the lab (`docs/data.md`).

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
scores it on that year, as `python/scripts/smoke_baseline.py` does in Python; this repository has a copy,
`scripts/holdout_baseline.jl`.

```
uv run --project python test/parity/write_optimizer_python.py <file>
julia --project=. test/parity/compare_optimizer.jl <file>
uv run --project python test/parity/write_training_replay_python.py <file> [training command and options]
julia --project=. test/parity/compare_training_replay.jl <file>
julia --project=. test/parity/compare_training.jl <temperature> <Python model> <Julia model> [years]
julia --project=. test/parity/holdout_baseline.jl <load> <temperature> [test year] [model file]
```
