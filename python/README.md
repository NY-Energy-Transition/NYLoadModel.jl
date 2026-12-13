# ny-load-model (Python)

This folder holds the Python version of ny-load-model, kept as the reference for the Julia package `NYLoadModel` in
the repository root. New work goes into the Julia package. The parity checks in `../test/parity/` and the scripts in
`scripts/` use this package: the scripts build the tables in `../src/data/` (`src/ny_load_model/data` is a link to that
folder), convert networks trained here to the `.network.json` files the Julia package reads (`export_networks.py`),
compare PJM's two load sources (`compare_pjm_sources.py`), and, on Hopper, extract TGW temperatures and check the
trained networks' annual energy and peaks (`hopper/`). The scripts in
`../scripts/hopper/` run this version.

## Dependencies

The package needs Python 3.12 or later. `pyproject.toml` sets only lower bounds on the dependencies, because
acorn-julia locks pandas 2.2 and ACORN.jl requires pandas 3, and both should be able to install this package. The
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

## Installation

With [uv](https://github.com/astral-sh/uv), from the repository root:

```
uv sync --project python
uv run --project python pytest python/tests
```

The commands are those of the Julia package, run as `python/.venv/bin/ny-load-model <command>`, except that models are
pickles (`.pkl`) with a `.json` file beside them that lists the inputs, training years and library versions. Load only
model files you made, since unpickling a file runs code in it.
