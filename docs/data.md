# Data sources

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
and ComStock upgrades 31 and 32 were built by the Python version's `python/scripts/make_county_increase.py` (tag
`python-final`) from files downloaded on 2026-12-09. Those of ComStock upgrades 1 and 8 were built by
`county-increase` from upgrade files downloaded on 2026-12-13 and the baseline file of 2026-12-09; `county-increase`
gives the same rows for upgrade 32 as the script.
For ComStock, the script and the command also read the baseline file
(`NY_baseline_metadata_and_annual_results.parquet`), because the table's January, February and December increase is the
upgrade's monthly consumption minus the baseline's. The OEDI READMEs of both releases give the DOI of the dataset:

Wilson, E., et al. (2021). End-Use Load Profiles for the U.S. Building Stock [Data set]. DOE Open Energy Data
Initiative (OEDI); National Renewable Energy Laboratory (NREL). https://doi.org/10.25984/1876417

As of 2026-12-09, OEDI marks both releases superseded, by `2025/resstock_amy2018_release_1` and
`2024/comstock_amy2018_release_2`; whether to retrain on them is an open item in `docs/design.md`.

Zonal temperatures come from [acorn-julia](https://github.com/srikrishnan-lab/acorn-julia). It averages the 2 m
temperature of the Thermodynamic Global Warming (TGW) simulations, from the IM3 project (Integrated Multisector
Multiscale Modeling), over each NYISO zone (`climate_utils.tgw_to_zones`) and writes `zonal_T2C_<experiment>.csv`. The
examples in the README and in `docs/usage.md` use the historical experiment's file,
`zonal_T2C_historical_1980_2019.csv`, which acorn-julia's 01_baseline notebook writes. The TGW simulations are cited as:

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

For the neighboring regions, `download-ieso`, `download-ferc714`, `download-eia930` and `download-pjm` download
historical load:

- IESO's hourly demand reports, `https://reports-public.ieso.ca/public/Demand/PUB_Demand_<YYYY>.csv` (Ontario
  Demand, from 2002) and `https://reports-public.ieso.ca/public/DemandZonal/PUB_DemandZonal_<YYYY>.csv` (ten zones,
  from 2003). IESO's website terms of use (read 2026-12-09) license them for use and reproduction if each copy
  carries IESO's copyright notice and a reference to those terms;
- PJM's and ISO-NE's hourly total load from FERC Form 714, as the Public Utility Data Liberation project (PUDL,
  Catalyst Cooperative) publishes it: the table `out_ferc714__hourly_planning_area_demand` of PUDL release v2026.12.0,
  `https://s3.us-west-2.amazonaws.com/pudl.catalyst.coop/v2026.12.0/out_ferc714__hourly_planning_area_demand.parquet`
  (161 MB), licensed under Creative Commons Attribution 4.0, which requires attribution. The PJM and ISO-NE networks
  are trained on these series;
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

ISO New England's own hourly data by load zone train no network and go into no series. ISO-NE's website terms
(`https://www.iso-ne.com/legal-privacy`, read 2026-12-18) say that the site's content "is protected by copyright under
United States laws" and that "Any duplication of the Content or non-personal use may violate copyright, trademark, and
other laws." The sum of the eight zones was used only to check the hours and level of ISO-NE's FERC Form 714 series,
and the docs give only summary figures from that check, such as correlations and percentage differences.

`scripts/tgw/extract_tgw_cells.jl` reads the TGW simulations' own hourly files (`tgw_wrf_<scenario>_hourly_*.nc`). The
table of grid cells it reads, `neighbor_weights.csv`, also holds the population weights with which
`weather.zone_temperature` averages the cells into zone temperatures. The Python version's
`python/scripts/make_neighbor_weights.py` (tag `python-final`) built the table from the Census Bureau's 2010 centers of
population by county (https://www2.census.gov/geo/docs/reference/cenpop2010/county/), EIA-861's 2019 service
territories (https://www.eia.gov/electricity/data/eia861/), GeoNames' `cities15000` table
(https://download.geonames.org/export/dump/, CC BY 4.0) and the TGW grid's coordinates.

The tables shipped in `src/data/` are listed with their sources in `src/data/PROVENANCE.md`.
