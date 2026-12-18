# Design

Terms used below:
- NYISO zones A to K; NYCA (New York Control Area) is the sum of the 11 zones.
- TGW: the Thermodynamic Global Warming simulations of the IM3 project, the source of acorn-julia's zonal temperature.
- EFS: NREL's Electrification Futures Study. GenX: the capacity-expansion model whose New York cases are built with
  PowerGenome, which takes demand from the EFS scenarios.
- IPM regions: the regions of EPA's Integrated Planning Model, from which PowerGenome builds its model regions.
- OEDI: NREL's Open Energy Data Initiative, which hosts the ResStock and ComStock data. NOAA ISD-Lite: hourly
  weather-station observations.
- HDD and CDD: heating and cooling degree days, a day's mean temperature below or above 18 °C.

## Differences from acorn-julia's load model

The model follows acorn-julia's (`src/python/load_model_multizone.py` and `building_elec_model.py`). The differences are
listed below; later sections of this page give the evidence and mark the choices not yet reviewed.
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
  sample buildings of that type. A later section compares the resulting zone shares with those of ACORN's `test_run`
  configs.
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
  (four in summer), and its weekdays are the weather year's ("Time conventions" below). Each hour's temperature is by
  default the mean of that hour and the 23 before it, since EVI-Pro Lite's temperature is the day's; the notebook uses
  the hour's own (`--ev-basis hourly`). The series are zonal, and a run's EV config spreads them over buses; the
  notebook spreads them itself, with acorn-julia's bus ratios.
- The county tables behind the zone shares and bus participation factors are shipped (`src/data/`), so the package
  needs no geopandas or shapefiles. The `county-increase` command adds or replaces one upgrade's rows of the county
  increase table (`county_increase.csv`), and the Python version's `python/scripts/make_county_buses.py` (tag
  `python-final`) rebuilds the bus table.

## Decisions

This section uses ACORN.jl's former name, sienna_ny. The decisions behind the model are:
- Day of week in the baseline network. acorn-julia's baseline network computes the day of week but does
  not use it. The network of Doering, Anderson and Steinschneider (2023, Oxford Open Energy 2, oiad003,
  doi:10.1093/ooenergy/oiad003), which Liu et al. (2025) also used, takes day of week as an input.
- Zonal temperature in the building networks, instead of the statewide mean. Temperature at each bus
  would need bus coordinates; zonal temperature does not, and sienna_ny's load series are zonal.
- Electrification scenarios vary the level and pace of electrification, not the technology, for now: the specific
  technologies are not critical, and the scenarios can be coarse. One representative upgrade per sector supplies the
  hourly shape and temperature response, and the level supplies the size; a faster pace is a higher level reached by the
  model year. The choice of upgrade remains as a coarse second setting. Liu et al. (2025, Energy 335, 137937,
  doi:10.1016/j.energy.2025.137937, section 2.3) also chose their building and EV electrification rates coarsely, from
  0.7 (slower than expected) to 1.05 (slight over-electrification): "The chosen range is somewhat arbitrary, as the
  primary aim is to understand the sensitivity of the overall system reliability to the electrification rate."
- The changes to the baseline network below, and this repository, which sienna_ny includes as a submodule.
- Zone shares of the building load from NREL's county results, replacing those of sienna_ny's `test_run` configs.
- Zonal load from NYISO's measurements rather than GenX's, whose zonal demand follows population (see "Comparison with
  the GenX case's demand").
- Commercial electrification by heat pumps alone, ComStock upgrades 1 and 8 together, in place of upgrade 32 (see
  "Commercial heat pumps").
- Levels set to match GenX's energy rather than its peak: some differences in peak are acceptable, and may be the
  difference between a planning series and a "real" one.
- The EV model: acorn-julia's `04_EV_v2.ipynb`, evaluated by default at the mean temperature of each hour and the 23
  before it, with linear extrapolation beyond -20 and 40 °C; the notebook's hourly temperature and a clamp at the end
  values are options (see "EV charging load").

The baseline network built from those decisions has:
- inputs: hour and day of year (UTC); each zone's temperature and its mean over the previous 24 hours; day of week
  in New York time (one-hot); a US federal holiday flag; the calendar year;
- no lagged load, so a weather year is predicted without recursion and without starting values;
- a year input fixed at the last training year when series are built, so every weather year is predicted at that
  year's load level;
- one multilayer perceptron with an output for each of the 11 zones (two hidden layers of 100 units, as in
  acorn-julia). Three are trained from different random seeds and their predictions averaged.

The building networks have:
- default upgrades ResStock 2024 release 2 upgrade 1 (ENERGY STAR air-source heat pump with electric backup) and
  ComStock 2024 release 1 upgrades 1 and 8 together (variable-speed heat pump rooftop units with electric backup, and
  heat pump boilers with electric backup; "Commercial heat pumps" below). Before version 0.1.0, the ComStock default was
  upgrade 32 (NREL's Package 5: the same heat pumps with economizer, demand-controlled ventilation and energy recovery);
- a target equal to the electricity increase of the sector's upgrades over the baseline stock, summed over building
  types and upgrades: the load added at full adoption;
- an electrification level for each sector, either built into the series, where it can differ by zone and
  sienna_ny's `load_scaling` is 1.0 for these components, or set as sienna_ny's `load_scaling`, one level for all
  zones, with the series written at full adoption.

Upgrade 32 replaced acorn-julia's default, upgrade 31 (NREL's Package 4: wall and roof insulation, new windows, LED
lighting, and the same heat pump rooftop units or boilers, without economizer, demand-controlled ventilation or energy
recovery). sienna_ny's shipped 1983 residential series (`time_series/historical/load_resstock_1983.csv`) adds 52.4 TWh
before `load_scaling`, close to the 56.3 TWh that ResStock upgrade 1 adds at full adoption in the same weather year,
so the shipped building series are probably at or near full adoption. The shipped commercial series
(`load_comstock_1983.csv`) adds 2.76 TWh, is at or above zero in every zone and hour, and adds 0.007 TWh from June to
August. The networks trained on TGW temperatures give, for 1983 at full adoption on the 2019 calendar, 2.28 TWh for
upgrade 32 (-1.09 TWh from June to August) and -1.89 TWh for upgrade 31 (-2.48 TWh from June to August). Both
upgrades save electricity in summer, through cooling and fan savings and, in upgrade 31, lighting savings; the
shipped series has no summer savings, so its summer load matches neither upgrade.

The levels' targets can be the EFS scenario's added annual energy for residential and commercial space heating and
cooling. In the GenX case used with sienna_ny so far (NY_EnergyMasterPlan_v15, Current Policy, `Inputs_p3`, model
year 2040), PowerGenome resolves the scenario to "High electrification, moderate technology advancement" and builds
demand from 2012 load profiles, so the levels are calibrated in the 2012 weather year. In that case each GenX zone's
share of New York's demand is close to its population share (see "Comparison with the GenX case's demand"), so
zonal targets taken from it would split the added load by population rather than by where NREL's buildings add it.

Choices made while building version 0.1 that have not been reviewed:
- one network per sector, trained on the load summed over building types (acorn-julia has one per type), since all
  types in a sector share the same zone shares here;
- the building networks are trained on a temperature weighted by each zone's share of the sector's added load, and
  applied to each zone with that zone's own temperature; each zone's output is multiplied by a scale that makes the
  zone's 2018 total equal NREL's (for ComStock, its total for January, February and December);
- day of week and holidays come from the 2019 calendar for every weather year, so that weekdays match the dates
  sienna_ny gives its series (`--calendar-year own` uses each weather year's calendar instead);
- each county's weight in the building load is the electricity the upgrade adds there over the target period (all of
  2018 for ResStock; January, February and December for ComStock), and its load is spread over buses as acorn-julia's
  `assign_loads_to_bus` spreads it;
- the levels' targets are for New York as a whole, and this model is compared with GenX's demand only for New York as
  a whole;
- NREL's timestamps are read as local standard time, each marking the end of its 15-minute step. In the 2018 ComStock
  upgrade 32 warehouse aggregate, the first step ends at 00:15 on 1 January, 02:15 exists on 11 March, and 01:15
  occurs once on 4 November. No ResStock file has been checked;
- zonal temperature from TGW is made by acorn-julia's `tgw_to_zones` (which needs salem and geopandas); this package
  reads its output and does not repeat the extraction.

Choices in the EV model that have not been reviewed:
- the charging curves are evaluated at New York standard time (UTC-5) all year, not at clock time, which moves to
  daylight saving time from March to November;
- weekdays come from the 2019 calendar, as for the other components, and holidays count as the weekdays they fall on,
  as in the notebook;
- the zonal fleet is acorn-julia's, 3,000,000 vehicles, whose source is not public (`src/data/PROVENANCE.md`).

## Tests of the baseline network against observed load

The results are in `experiments/day_of_week/`: `results_2016/` and `results_2019/` hold the tables (`metrics.csv` and
others) from 2026-12-08. The Python scripts that ran the tests are at the tag `python-final`: `dow_prep.py` builds the
inputs and `dow_experiment.py` trains and scores the networks. Both tests used NOAA ISD-Lite temperature at one airport
per zone (the stations are listed in `dow_prep.py`) instead of TGW, NYISO load for 2004-2019 (two of the stations start
in 2004), and three training seeds.

Errors are the mean absolute percentage error of hourly NYCA load. Bias is the mean error as a percentage of mean
observed load, positive when the network predicts too much. Each cell gives the range over the three single-seed
networks, the mean in parentheses, and the mean bias. "In simulation" means acorn-julia's network was run as it runs
for a weather year, with its own daily means fed back as the lagged inputs.

| Test | This network | This network without the year input | acorn-julia's network, in simulation |
|---|---|---|---|
| 2016 held out (year input 2016) | 1.93-2.01% (1.98%), bias +0.20% | 2.61-2.82% (2.71%), bias +1.80% | 4.59-5.47% (5.00%), bias +1.25% |
| 2019 held out, trained on 2004-2018 (year input 2018) | 2.26-2.44% (2.34%), bias +0.89% | 4.29-4.60% (4.43%), bias +3.73% | 4.27-5.65% (4.97%), bias +2.86% |

The 2016 test also gave:
- weekday minus weekend load (means over non-holiday days): 1,508 MW against 1,520 MW observed; acorn-julia's network
  in simulation gives -76 MW;
- in the 100 hours of highest observed load, a mean error of -0.7% (acorn-julia's network in simulation: -4.6%);
- a bias by day type within 0.4%, except holidays (1.1%);
- the largest error in zone D: 6.5% (3.3% to 11.6% over seeds), against 15.9% (5.8% to 34.6%) for acorn-julia's
  network in simulation.

Day of week was also added to acorn-julia's recursive network, as the integer that acorn-julia computes from UTC time
or as New York day of week with holidays, three seeds each. In simulation, four of the six networks scored 2.2-2.7%,
but the other two diverged. Their daily mean load first exceeded 1.5 times the observed on 25 May and on 2 September
2016, and was still rising on 31 December, at about 1.9 million and 62 times the observed.

In the 2019 test, the weekly profile (mean load for each of the 168 hours of the week) had a root-mean-square error of
214 MW, and weekday minus weekend load was 1,398 MW against 1,356 MW observed.

The Python version's smoke test (`python/scripts/smoke_baseline.py`, tag `python-final`; the same data, 2016 held out,
run 2026-12-08) scores the mean of the three networks rather than each one: NYCA 1.85% (bias +0.14%), zone D 5.1%. Its
previous-24-hour mean uses whatever previous hours exist (the first hour of the record uses its own temperature), where
the experiment required 18 of the 24; this changes only the first day of the record. With the networks trained on TGW
temperatures instead of airport temperatures, and on NYISO load for 2002-2019 instead of 2004-2019 (the Python version's
cluster scripts, tag `python-final`, run 2026-12-09), the same test gives NYCA 2.22% (bias +0.28%) and zone D 5.6%
(bias +5.0%).

## Comparison with ACORN.jl's shipped baseline

The table compares the baseline series for the 1983 TGW weather year on the 2019 calendar, built 2026-12-09 from the
baseline network trained on TGW, with ACORN's `time_series/historical/load_baseline_1983.csv` and with NYISO's
measured load in 2019:

| | This network | Shipped | Shipped x 1.1014 (`test_run`'s `load_scaling` until 2026-12-09) | NYISO 2019 |
|---|---|---|---|---|
| Annual TWh | 156.0 | 166.9 | 183.8 | 155.8 |
| Peak MW | 31,789 (16 July) | 30,636 (16 July) | 33,743 | 30,397 (20 July) |
| Peak MW, December-February | 25,174 | 25,676 | 28,280 | 24,728 |
| Zone D TWh | 4.73 | 6.06 | 6.68 | 4.82 |

- The shipped series has almost no weekly cycle: its mean load on each day of the week is within 1.2% of its mean over
  all days, on the 2019 calendar or on 1983's. This network's Saturdays are 4.5% and its Sundays 7.5% below its mean.
- The shipped series' annual energy is above NYISO's in every year from 2009 to 2019 (155.8-163.5 TWh); in NYISO's
  record from 2004, only 2005, 2007 and 2008 (165.6-167.3 TWh) come near it. Its zone D energy, 6.06 TWh, is above
  NYISO's zone D energy in every year from 2014 to 2019 (4.32-4.84 TWh). This network is within 2.1% of NYISO's 2019
  energy in every zone.
- Hour by hour on the 2019 calendar, the two 1983 series have a correlation of 0.90 statewide and 0.44 in zone D.
- On the 2019 calendar, 16 July 1983, the hottest day, is a Tuesday instead of a Saturday. This network gives
  31,789 MW on that day on the 2019 calendar, its 1983 peak, and 28,748 MW on 1983's calendar, where its 1983 peak is
  30,001 MW, on 6 September.

## Zone shares of the building load

The building load is spread over zones and buses by the electricity each upgrade adds in each New York county at full
adoption in 2018 weather, summed over NREL's sample buildings with their weights (`county_increase.csv`, from NREL's
per-building annual results). Its annual New York totals equal those of the NYISO hourly aggregates the networks are
trained on, and its January, February and December totals are within 0.5% of theirs. Each county's load is assigned
to buses as in acorn-julia's `assign_loads_to_bus` (`county_buses.csv`). Westchester is the only county split between
zones, half to H and half to I.

acorn-julia instead splits each building type's statewide load over counties by their number of NREL sample
buildings of that type. A county's share then does not depend on how much its buildings add compared with buildings
of the same type elsewhere. The table gives each zone's share in percent, with the shares in ACORN's `test_run`
configs:

| Zone | A | B | C | D | E | F | G | H | I | J | K |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Residential, `test_run` | 11.7 | 7.9 | 11.5 | 1.7 | 5.9 | 8.2 | 11.8 | 2.3 | 2.3 | 15.3 | 21.4 |
| Residential, ResStock upgrade 1, 2018 | 14.6 | 7.8 | 11.7 | 1.4 | 5.9 | 7.6 | 8.9 | 2.7 | 2.7 | 19.1 | 17.7 |
| Commercial, `test_run` | 8.6 | 5.0 | 9.1 | 1.6 | 6.0 | 8.1 | 7.0 | 7.0 | 11.4 | 31.9 | 4.4 |
| Commercial, ComStock upgrade 32, Jan, Feb and Dec 2018 | 11.3 | 8.2 | 10.2 | 0.3 | 6.1 | 8.7 | 6.5 | 2.3 | 2.3 | 30.8 | 13.3 |
| Commercial, ComStock upgrades 1 and 8, Jan, Feb and Dec 2018 | 10.5 | 7.7 | 10.3 | 0.5 | 5.9 | 8.6 | 6.5 | 2.2 | 2.2 | 33.1 | 12.4 |

Zone J has 42% of New York's dwellings, 61% of them in buildings with five or more units. A dwelling there adds
3,120 kWh on average, against 7,700-11,850 kWh in the other zones, so J has 19.1% of the residential increase.
acorn-julia's method applied to the same files gives J 18.9% of the residential increase and K 14.9% of the
commercial. `test_run`'s configs were therefore not made from these files with acorn-julia's current method; which
inputs they came from has not been identified.

The commercial target period is January, February and December. ComStock's annual increase is the heat pumps' added
heating load minus their cooling and fan savings (and, in upgrade 31, lighting savings). Upgrade 32 adds 4.54 TWh for
heating and 2.39 TWh in all. Upgrade 31 adds 4.51 TWh for heating and -1.52 TWh in all, and its zone shares of the
annual increase range from -8.3% (A) to 67.5% (J). The winter increase is the upgrade's monthly consumption minus the
baseline's; ComStock's annual files have monthly totals, and ResStock's do not.

A zone's load is a scale times the network's output for the zone's own temperature. Using the zone's share as its
scale would count the zone's climate twice: the share already reflects the zone's 2018 weather, and the network
responds to the zone's temperature again. In 2018, the residential network's output summed over the year at zone J's
temperature is 0.64 of its mean over zones (zone D: 1.45). With shares as scales, J would get 13.1% of the increase
instead of 19.1%. The scales are therefore set after training, so that each zone's total over the target period (all
of 2018 for ResStock; January, February and December for ComStock) equals NREL's. With these scales, and the networks
trained on airport temperatures:
- by construction, ResStock upgrade 1 adds NREL's 58.43 TWh in 2018 (the network trained with `test_run`'s shares
  and no scales gave 60.95 TWh). Its 2018 peak at full adoption is 63,958 MW, against 69,727 MW in the aggregates;
- ComStock upgrade 32 matches NREL's winter totals in every zone by construction. Over 2018 it adds 2.18 TWh against
  NREL's 2.39, and J gets 12.5% of the annual increase against NREL's 24.6%. All zones share one network, so the
  network's savings from March to November, relative to its winter heating load, depend only on a zone's
  temperature, not on its buildings. J's scale, set by its winter heating, gives J 0.49 TWh of net savings from March
  to November, against 0.17 TWh in NREL's data (open item 4). Upgrade 31 adds -2.11 TWh over 2018 against NREL's
  -1.52.

With the networks trained on TGW temperatures (2026-12-09), the same checks give:
- ResStock upgrade 1: a 2018 peak of 69,399 MW against NREL's 69,727 MW;
- ComStock upgrade 32: 2.22 TWh over 2018 against NREL's 2.39, with 19.1% of the annual increase in J against NREL's
  24.6%;
- ComStock upgrade 31: -2.00 TWh over 2018 against NREL's -1.52.

## Commercial heat pumps

Commercial electrification is by heat pumps alone, without the ventilation measures of upgrade 32. ComStock 2024 release
1 has no one upgrade that puts heat pumps, and nothing else, in both rooftop units and boiler systems, so the default is
upgrades 1 and 8 together. Shares are by NREL's sample weights, with shares of floor area in parentheses:
- upgrade 1, variable-speed heat pump rooftop units with electric backup, applies to buildings with packaged
  single-zone air conditioners and a gas or electric heating coil: 10,273 of the 19,566 NYISO sample buildings, 43%
  of the stock (28%);
- upgrade 8, heat pump boilers with electric backup, applies to buildings heated by natural gas boilers (packaged and
  central VAV, packaged single-zone units, PTACs and fan coils): 4,001 buildings, 26% of the stock (35%).

No sample building takes both, so their increases can be summed. The other 31% of the stock (37%) takes neither. By
heating fuel, these buildings use electricity (11.7%, including packaged VAV with gas heat and electric reheat, which
ComStock classes as electrically heated), natural gas in furnaces, PTACs and unit heaters (8.9%), fuel oil (7.0%,
mostly in boilers), district heat (2.9%) and propane (0.4%). Upgrade 32 applies to 16,813 buildings, 2,540 of which
take neither upgrade 1 nor upgrade 8.

The table gives each upgrade's increase in 2018 weather, in TWh: the annual and January, February and December totals
from NREL's NYISO aggregates, and the end uses from New York's annual results. The other end uses are pumps and, in
upgrade 32, heat recovery.

| Upgrade | Annual | Jan, Feb and Dec | Heating | Cooling | Fans | Other |
|---|---|---|---|---|---|---|
| 1 | 0.11 | 1.07 | 1.89 | -0.77 | -1.02 | 0.00 |
| 8 | 4.62 | 2.60 | 4.51 | 0.00 | 0.01 | 0.11 |
| 1 and 8 | 4.73 | 3.67 | 6.39 | -0.77 | -1.01 | 0.12 |
| 32 | 2.39 | 2.48 | 4.54 | -1.68 | -1.07 | 0.59 |

Upgrade 1's heat pumps, which NREL models with variable-speed compressors and fans, replace rooftop air conditioners
and use less electricity than those air conditioners for cooling and for fans; over the year these savings nearly
cancel the upgrade's added heating. Upgrade 32's ventilation measures cut heating and cooling loads: it adds 1.85 TWh
less heating than upgrades 1 and 8 and saves 0.92 TWh more in cooling. An electrification level multiplies the
network's output, so with upgrade 32 it also scaled the savings of the ventilation measures.

The network for upgrades 1 and 8, trained on TGW temperatures on 2026-12-13 (three seeds, validation R² 0.959 to
0.965), adds 4.69 TWh over 2018 at full adoption against NREL's 4.73, and gives zone J 29.4% of the annual increase
against NREL's 33.2%. The table compares it with the upgrade 32 network trained on TGW on 2026-12-09, statewide at
full adoption in TGW's historical weather.

| Network | Year | Annual, TWh | Jan, Feb and Dec, TWh | Jun-Aug, TWh | Peak, GW |
|---|---|---|---|---|---|
| Upgrades 1 and 8 | 2012 | 3.12 | 2.83 | -0.74 | 6.99 |
| Upgrades 1 and 8 | 1983 | 4.53 | 3.93 | -0.72 | 8.99 |
| Upgrade 32 | 2012 | 1.24 | 1.89 | -1.13 | 4.82 |
| Upgrade 32 | 1983 | 2.29 | 2.67 | -1.08 | 6.41 |

In NREL's Electrification Futures Study profiles (High electrification, Moderate technology advancement, 2012 weather;
DOI 10.7799/1593122), New York's commercial space heating and cooling load rises by 4.97 TWh from 2018 to 2040. It
rises by 3.45 TWh in January, February and December and falls by 0.65 TWh from June to August, and its hourly
increase peaks at 5.98 GW. Commercial water heating, which neither network models (open item 3), rises by 0.65 TWh.
EFS's annual increase in space heating and cooling is 1.6 times the full-adoption increase of upgrades 1 and 8 in 2012
and 4.0 times that of upgrade 32. In 2012, the daily energy of each network has a correlation of 0.91 with EFS's
increase in space heating and cooling.

## Comparison with the GenX case's demand

In the GenX case, each GenX zone's share of New York's 2040 energy is within 2.2 percentage points of its share of
New York's population. NYISO's measured load gives zone J 33.1%, against GenX's 43.8%. The table merges NYISO zones
as GenX does:

| Zone | A | B | C&E | D | F | G-I | J | K |
|---|---|---|---|---|---|---|---|---|
| GenX 2040 energy, % | 7.0 | 5.3 | 10.5 | 1.2 | 6.5 | 11.7 | 43.8 | 14.0 |
| Population (ResStock occupants), % | 8.4 | 5.5 | 10.8 | 0.8 | 6.0 | 12.5 | 41.6 | 14.3 |
| NYISO load, 2004-2019, % | 9.8 | 6.2 | 15.0 | 3.4 | 7.3 | 11.8 | 33.1 | 13.6 |

PowerGenome's `state_demand_to_region` (in `load_construction.py`, commit 3d3ce24 of 24 November 2026) allocates
each state's EFS electrification profiles to IPM regions by population share. The base load comes from a separate
table of EFS load by region (`load_curves_nrel_efs`), whose regional split was not read. The GenX case was built with
an older PowerGenome than that commit (the line numbers in the case's `log.txt` differ). The population split of all
of GenX's demand is therefore inferred from the table; the code shows it only for the electrification profiles.

For New York as a whole in 2012 weather, GenX's demand exceeds the baseline network's prediction by 38.74 TWh. A
regression of the daily mean excess on HDD, CDD and a weekend indicator gives a heating slope of 240.2 MW per HDD. In
the same regression, the residential and commercial (upgrade 32) networks at full adoption add 45.06 TWh and 929.1 MW
per HDD. A level of 0.259 therefore matches GenX's heating slope and adds 11.65 TWh. The other 27.09 TWh of GenX's
added demand has no HDD slope in this regression (open item 2). All the networks here were trained on airport
temperatures. The building networks add 45.06 TWh in 2012 against 60.61 TWh in 2018, and 2012 had 2,480 HDD against
2,935 (New York's zone temperatures weighted by GenX's zonal energy).

## Neighboring regions' load data

The GenX case's neighbor zones are NENG_Rest (all of ISO-NE), PJM_East (IPM regions PJM_EMAC and PJM_SMAC), PJM_Rest
(PJM_PENE, PJM_WMAC, PJM_ATSI, PJM_AP, PJM_COMD, PJM_Dom and PJM_West) and IESO, as the case's
`pg_settings/model_definition.yml` aggregates them. Hydro-Québec is a zone with no demand in the case.

- ISO-NE: `ferc714.jl` reads ISO-NE's hourly total for 2006-2025 from FERC Form 714 as PUDL publishes it (respondent
  185, ISO New England Inc.; release v2026.12.0, Creative Commons Attribution 4.0, which requires attribution).
  ISO-NE's own hourly data by load zone train no network, since ISO-NE's website terms warn that non-personal use may
  violate copyright (`docs/data.md`). The sum of its eight load zones from those data, the eight-zone sum below, was
  used only to check the series.
  - Hours. ISO-NE gives its hours in prevailing Eastern time, but PUDL converts them to UTC as Eastern Standard Time,
    so in daylight saving time PUDL's hours are one hour late. Through 2020 each row's time is the start of its hour;
    from 2021, the first year PUDL reads from FERC's XBRL filings, it is the end. On the day the clocks go forward, one
    row holds no hour of its own (a filler row), and `prepare` drops it. On the day they go back, `prepare` drops the
    row for 01:00, which prevailing time has twice, and fills the hours it could belong to by interpolation. The
    docstring of `src/ferc714.jl` gives the evidence. Read this way, the series has an hourly correlation of at least
    0.9997 with the eight-zone sum in every year from 2006 to 2019. Over the 14 years together the correlation is
    0.9999, against 0.978 for PUDL's hours as they are and 0.988 for all of them moved one hour earlier.
  - Level. Its annual energy is 1.4% to 1.7% above the eight-zone sum in every year from 2006 to 2019, and its energy
    in each month 1.3% to 2.0% above. The difference averages 1.6% both before and after June 2018, when the eight-zone
    sum begins to include ISO-NE's grossed-up demand response, so that change does not show in monthly energy.
    EIA-930's ISO-NE demand, which starts in July 2015, drifts against both: the series moves from 1.2% below it in
    July to December 2015 to 0.7% above it in 2019, and the eight-zone sum from 2.6% to 0.9% below it. Annual energy
    is highest in 2007, at 134.5 TWh, and falls to 119.2 TWh in 2019.
  - Quality. Apart from the rows that `prepare` drops on the days the clocks change, no year from 2006 to 2019 has
    missing rows, zero or negative loads, or a break in level like PJM's in 2015. PUDL flags six of ISO-NE's rows from
    2006 to 2025 for imputation, its mark for missing or anomalous values, and `prepare` reads them as missing; five of
    them fall on days the clocks change. `prepare` does not apply PUDL's flags to PJM's rows, as when PJM's network was
    trained. The hours of 28 November 2006, 21:00 UTC,
    and 10 December 2007, 04:00 UTC, are the only ones more than 5% below the eight-zone sum, which the series
    otherwise exceeds. PUDL does not flag them, so they are kept.
  - Training years. 2006-2019: PUDL's FERC Form 714 table starts in 2006, and TGW's historical run ends in 2019.
    ISO-NE's network of 2026-12-13 was trained on the eight-zone sum for 2004-2019.
- IESO: `ieso.py` reads Ontario Demand from 1 May 2002 and the ten zones from 1 May 2003, both in Eastern Standard
  Time all year. Ontario Demand has no missing hours from May 2002 to 2019 and is 135.1 TWh in 2019. In 35 hours, all
  in 2016, every zone reads 0; 29 of them stay missing after interpolation. The zones' levels shift between Ottawa
  and East in 2013 and 2018, likely as load is reassigned between them.
- PJM: `pjm.py` reads PJM's hourly metered load (`hrl_load_metered`) from the Data Miner API, with a subscription key.
  PJM's Data Miner API guide (version 15, 10 February 2026) says that "information and data contained in Data Miner is
  for internal use only and redistribution of information and or data contained in or derived from Data Miner is
  strictly prohibited without a PJM membership". Networks trained on PJM's load, the series they predict and figures
  computed from it are derived from it. Data Miner is therefore used only inside the lab, to check the public series
  below, and this repository, which is public, gives no figures computed from it. Zones joined PJM at different times
  (ComEd 1 May 2004; AEP and Dayton 1 October 2004; Duquesne 1 January 2005; Dominion 1 May 2005; ATSI 1 June 2011; DEOK
  1 January 2012; EKPC 1 June 2013, per the Independent Market Monitor's 2019 State of the Market report, Appendix A).
- PJM, Data Miner's data: `pjm.prepare` assigns rows to zones by load area, not by the feed's zone labels, and treats
  as missing the hours before APS and RECO joined PJM (1 April and 1 March 2002, per PJM's Load Forecast Report of
  January 2019) and ATSI's first hour.
- PJM, public total: `ferc714.py` reads PJM's hourly demand from FERC Form 714 as PUDL publishes it (release
  v2026.12.0, Creative Commons Attribution 4.0, which requires attribution). PUDL converts the hours to UTC as
  Eastern Standard Time, but from 2016 PJM's hours are in prevailing Eastern time: in July 2016 and July 2017
  PUDL's hours match EIA-930's PJM demand best when moved one hour earlier, and in January 2017 as they are.
  `prepare` reads them that way. The series was also checked against Data Miner's zones inside the lab. In January to
  May 2015 the monthly totals are 6% to 21% below the same months of 2014 and 2016, and October 2015 is also low, so
  2015 is not used. PJM's total grows from 694.6 TWh in 2006 to 791.1 TWh in 2013 as zones join, and is 787.2 TWh in
  2019. EIA-930's PJM demand, public from July 2015, has the right hours, but in 2016-2019 it is on average 1.6 GW
  (1.8%) higher than FERC's series, and the difference ranges from about 0.2 to 5 GW (1st to 99th percentile). From
  2021, the first year PUDL reads from FERC's XBRL filings, PJM's hours match EIA-930's PJM demand best when moved
  one hour earlier than `prepare` reads them, in November to February and April to September of every year from 2021
  to 2025. `prepare` does not correct this, so PJM's hours from 2021 are one hour late; the PJM network trains only
  on years up to 2019.
- PJM, by transmission zone: `eia930.jl` reads PJM's rows of EIA-930's half-year subregion files (public domain;
  "Source: U.S. Energy Information Administration, Form EIA-930", downloaded 2026-12-14). PJM's 20 subregion codes are
  its transmission zones, one to one: AE is AECO, BC BGE, JC JCPL, PE PECO, PEP PEPCO, PS PSEG, AP APS, CE COMED, ME
  METED, PN PENELEC and PL PPL, and DPL, RECO, AEP, ATSI, DAY, DEOK, DOM, DUQ and EKPC keep their names. OVEC has no
  subregion. The files' UTC times at the end of each hour are unique, including the hour that local time repeats in
  November. Problems found in the files from July 2018 to 13 December 2026:
  - The first file starts on 1 July 2018, but 1-8 July 2018 (Eastern time) are not PJM's load: PSEG's 24 values on 2
    July repeat those of 1 July, and the sum of the 20 subregions peaks around 15:00 UTC, six hours before FERC's PJM
    total. Every subregion is then blank until 18 September 2018, when the reader starts (the address of a January-June
    2018 file returns a web page).
  - Every subregion is blank on the local day of the fall clock change in 2018, 2019 and 2023-2026 (25 hours each).
  - RECO, about 0.7% of PJM_East's load, reads 0 MW for about a week at a time, every one to two weeks, from March
    2021 to May 2023, and is constant for long stretches, such as 148 MW for 4,926 hours from 11 April 2019. The zeros
    are read as missing; the constant values are kept. From 18 September 2018, 9,217 of RECO's hours are blank or 0 MW,
    against 342 in each other zone; after `prepare` fills the first three hours of each gap by linear interpolation,
    9,050 stay missing, against 298 or 299. Other zones have shorter constant runs, the longest PSEG's 214 hours at
    3,965 MW from 9 May 2023.
  - 25 values in 10 zones are implausible: two hours of DOM's load on 19 October 2021 are about 10⁹ MW, COMED reads
    142,142 MW for one hour on 3 September 2020, and the others are one-hour spikes or dips. `EIA930.screen`
    reads them as missing.

  From 18 September 2018 to December 2019 the 20 subregions sum to 0.47% more than FERC Form 714's PJM total (0.07% to
  0.75% by month) and 1.18% less than EIA-930's PJM demand. Their hours match FERC's: moving them one hour either way
  raises the root-mean-square difference from FERC's total (after removing the mean difference) from 0.23 GW to 4.4 or
  4.5 GW in June to August 2019, and from 0.54 GW to 3.0 GW in December to February. PJM_Rest's load has grown faster
  than PJM_East's: its mean was 67.6 GW in 2019 and 72.9 GW in 2025 (DOM's 11.7 and 15.4 GW, AEP's 14.7 and 16.1 GW),
  while PJM_East's stayed between 21.4 and 22.7 GW from 2019 to 2025. PJM_East's share of the two regions' energy, over
  the hours both have load, was 25.10% in 2019, 23.27% in 2025 and 22.81% in January to June 2026.
- Temperature: each zone's temperature is the population-weighted mean of TGW's hourly 2 m temperature at the cells in
  `neighbor_weights.csv` (`weather.zone_temperature`). In the US, the weights are county populations. Each US county's
  temperature is taken at the TGW cell nearest its 2010 center of population. ISO-NE defines its three Massachusetts
  zones by town, and no county list for them was found, so each Massachusetts county is assigned whole to one zone by
  the zones' names. PJM's transmission zones take the counties EIA-861 lists for their distribution utilities; a county
  listed by two to four zones is assumed to have its people split evenly among them. Ontario takes GeoNames' places of
  more than 15,000 people, since Statistics Canada's site returned a security-check page to scripted downloads. The
  Python version's `python/scripts/make_neighbor_weights.py` (tag `python-final`) gives the rules.
- IESO is one zone, so its load is Ontario Demand. PJM_Rest takes day of week and holidays in Eastern time, like the
  other neighbors, although ComEd is in Central time.

## Neighboring regions' networks

`src/regions.jl` gives each neighbor one network (open item 8). Each is the baseline network with a single zone, the
region, as the Python version's `python/scripts/compare_pjm_sources.py` (tag `python-final`) built PJM's:
- target: the region's total load (FERC Form 714's ISO-NE or PJM total, or Ontario Demand);
- temperature: the population-weighted mean over the region's zones (`weather.region_temperature` of NENG_Rest, IESO
  and PJM), and its mean over the previous 24 hours;
- calendar: hour and day of year in UTC; day of week and holidays in Eastern time (`America/Toronto` for IESO, whose
  offsets equal New York's), with the US federal calendar for ISO-NE and PJM and Ontario's holidays for IESO;
- year: the calendar year. In the series it is fixed at the last training year, 2019 for all three.

All three networks were trained on TGW's historical zone temperatures with three seeds. ISO-NE's network was trained
on 2026-12-18 in Julia with `train-region`, on 2006-2019 (122,707 hours; the first five hours of 2006 in UTC precede
FERC's first row), and ran for 131 to 157 epochs. PJM's and IESO's networks were trained on 2026-12-13: IESO on
2003-2019 (149,016 hours) and PJM on 2014 and 2016-2019 (43,824 hours). They were trained with the Python version
(`BaselineModel.fit`, with the target, temperature, calendar, years and seeds of `src/regions.jl`) and converted with
`python/scripts/export_networks.py` (tag `python-final`); they ran for 175 to 289 epochs. PJM's network has the same
weights as the `ferc` network of `compare_pjm_sources.py`. `train-region` trains networks with the same inputs, years
and seeds in Julia; since Julia's random numbers differ from scikit-learn's, its networks differ from these
(`docs/parity.md`). On 2026-12-13 `train-region` also trained PJM's and IESO's networks in Julia. Over weather years
1982-2019, with the year input at 2019, Welch's t for the difference between the languages' seed means (Julia minus
Python, three seeds each) is -0.52 for PJM and 0.75 for IESO for the mean annual energy, and -0.91 and -0.18 for the
mean annual peak.

Each network was also trained without 2016, and without 2019, and scored on the year left out against observed hourly
load. For 2016 the year input is 2016; for 2019 it is 2018, the last training year, as in the series. R² is that of
the hourly load, and bias is the mean error as a percentage of mean observed load, positive when the network predicts
too much. Each cell gives R², mean absolute percentage error and bias of the mean of the three seeds' predictions.

| Region | 2016 held out | 2019 held out (year input 2018) |
|---|---|---|
| ISO-NE | 0.968, 2.71%, +0.57% | 0.944, 3.38%, +1.77% |
| PJM | 0.964, 2.87%, +0.46% | 0.956, 3.02%, +1.46% |
| IESO | 0.941, 2.88%, +0.78% | 0.939, 2.75%, -0.37% |

ISO-NE's network in releases data-2026-12-13 and data-2026-12-14, the eight-zone network below, was trained on the sum
of ISO-NE's eight load zones for 2004-2019. Trained and scored on that sum in the same tests, it gave 0.969, 2.65%,
+0.44% for 2016 and 0.944, 3.38%, +1.63% for 2019.

In the same 2019 test, New York's baseline, trained on airport temperatures, had a bias of +0.89% ("Tests of the
baseline network against observed load"); in the 2016 test on TGW temperatures its error was 2.22% and its bias
+0.28%. With the year predicted as the year input, the final networks' R² in their training years is 0.96 to 0.98
for ISO-NE, 0.965 to 0.969 for PJM and 0.94 to 0.96 for IESO, except for IESO in 2003 (0.89). Without 14-22 August
2003, the blackout and the days after it, IESO's 2003 R² is 0.96; on 14 and 15 August the network's prediction is on
average about 6 GW above Ontario's observed load. Those 200 hours are in IESO's training data.

The table below compares the series for weather years 2017-2019 with the observed load of the same years, both over the
8,760 hours without 29 February. The series are at 2019's load level in every weather year, so in 2017 and 2018 they
differ from the observed load by the change in load level between that year and 2019 as well as by the network's
error. In 2019, a training year, the series are within 0.7% of the observed energy and 1% of the observed peak:

| Region | Year | Observed TWh | Series TWh | Observed peak GW | Series peak GW |
|---|---|---|---|---|---|
| ISO-NE | 2017 | 121.2 | 118.8 | 24.0 | 23.4 |
| ISO-NE | 2018 | 123.5 | 121.0 | 26.0 | 25.6 |
| ISO-NE | 2019 | 119.2 | 119.2 | 24.3 | 24.5 |
| PJM | 2017 | 773.5 | 777.1 | 145.6 | 142.2 |
| PJM | 2018 | 806.7 | 800.2 | 150.7 | 153.7 |
| PJM | 2019 | 787.2 | 791.4 | 151.6 | 150.8 |
| IESO | 2017 | 132.1 | 132.7 | 21.8 | 22.7 |
| IESO | 2018 | 137.5 | 136.2 | 23.2 | 22.7 |
| IESO | 2019 | 135.1 | 134.2 | 21.8 | 21.7 |

In earlier years the series are well below the observed load of ISO-NE and IESO, whose loads have fallen. Over the
same 8,760 hours, ISO-NE's observed load in 2006-2008 is 131.3 to 134.5 TWh against 117.1 to 119.5 TWh in the series,
and IESO's in 2004-2008 is 148.2 to 157.0 TWh against 132.3 to 136.2 TWh. With the year predicted as the year input,
the networks give every training year's energy within 2% of the observed. Over weather years 1982-2019, the series
average 118.6 TWh for ISO-NE, 784.5 TWh for PJM and 133.8 TWh for IESO, with mean annual peaks of 24.2, 151.8 and
22.9 GW.

The observed series were also checked for clock errors. For each training year, moving the observed load one hour
earlier or later raised the root-mean-square difference from the networks' in-sample predictions, both in June to
August and in December to February, in all three regions. A year whose summer hours were off by one, as when daylight
saving time is read wrongly, would fit best when shifted in summer. The check cannot find an error that every training
year shares, because the network would learn it.

The table compares the series of ISO-NE's network trained on FERC Form 714's total (the FERC network) with those of
the eight-zone network. Each cell is the FERC network's series minus the eight-zone network's, as a percentage of the
eight-zone network's, for the mean over the experiment's weather years (1982-2019 for the historical run). Winter is
December to February. Every year's annual peak falls in June to August in both series, so the summer peak's difference
is the annual peak's. The FERC network's mean annual energy is 1.45% to 1.48% higher, within the 1.4% to 1.7% by which
FERC's observed series exceeds the eight-zone sum. Its winter peaks differ by less than its energy, and in the
projections its summer peaks differ by more.

| Experiment | Mean annual energy | Mean annual peak | Mean winter peak |
|---|---|---|---|
| historical_1980_2019 | +1.46% | +1.46% | +1.03% |
| rcp45cooler_2020_2059 | +1.45% | +1.58% | +1.09% |
| rcp45cooler_2060_2099 | +1.45% | +1.60% | +1.27% |
| rcp45hotter_2020_2059 | +1.45% | +1.62% | +1.19% |
| rcp45hotter_2060_2099 | +1.45% | +1.68% | +1.37% |
| rcp85cooler_2020_2059 | +1.45% | +1.53% | +1.17% |
| rcp85cooler_2060_2099 | +1.45% | +1.67% | +1.42% |
| rcp85hotter_2020_2059 | +1.45% | +1.60% | +1.27% |
| rcp85hotter_2060_2099 | +1.48% | +1.86% | +1.49% |

The two networks' series change almost equally from the historical run to each projection: mean annual energy by
the same percentage to within 0.02 percentage points, mean annual peak to within 0.51 (+28.2% for the FERC network's
series and +27.7% for the eight-zone network's in rcp85hotter_2060_2099), and mean winter peak to within 0.42. Their
hourly correlation is at least 0.998 in every weather year. The PJM_East, PJM_Rest and IESO columns of the two sets of
series are identical.

## Splitting PJM between PJM_East and PJM_Rest

The GenX case's PJM_East and PJM_Rest ("Neighboring regions' load data") each need hourly load. EIA-930's subregion
files give PJM's load by transmission zone from 18 September 2018, and TGW's historical run ends in 2019, so load and
temperature overlap from 18 September 2018 to 31 December 2019: 11,231 hours with every zone's load.
`scripts/compare_pjm_split.jl` compares two ways of giving each region its load:
- A: a network for each region (`train-region --region PJM_East` or `PJM_Rest`). Each has the inputs of the other
  neighbors' networks ("Neighboring regions' networks") and is trained with three seeds on the overlap, on the sum of
  the region's transmission zones and the population-weighted temperature of its zones (`region_temperature` of the GenX
  zone), with day of week and holidays in Eastern time. Its year input in the series is 2019, as the PJM network's is.
- B: the PJM network's total times PJM_East's share (`src/pjm_split.jl`); PJM_Rest takes the rest. The share has a cell
  for each month, hour and day type (weekday, Saturday, or Sunday or holiday) in Eastern time and a level for each year.
  It is fitted by least squares, weighted by PJM's load, on the 59,223 hours of the subregion files from 18 September
  2018 to June 2026 with every zone's load, and taken at 2019's level. B0 has no temperature term. B1 and B2 add one,
  fitted by the same least squares to the cells' residuals on the overlap, with each temperature variable taken as its
  departure from its mean in the same month and UTC hour of TGW's historical run. B1 (`pjm-share --term season`) takes
  PJM_East's temperature minus PJM_Rest's, with a coefficient for each season: -0.0015 per K in December to March,
  +0.0004 in April, May, October and November, and +0.0041 in June to September. B2 (`pjm-share --term cooling`, the
  default) takes PJM_East's and PJM_Rest's cooling degrees (each hour's temperature above 18 °C, or zero), with one
  coefficient each, the same in every month: +0.0053 per K for PJM_East's and -0.0041 for PJM_Rest's. Heat above 18 °C
  thus raises PJM_East's share in any month: by 0.0012 per K when both regions warm alike, and by more when PJM_East
  warms more than PJM_Rest.

The level matters because PJM_Rest's load has grown faster than PJM_East's since 2019 ("Neighboring regions' load
data"). Over all 59,223 hours, PJM_East's share of the energy is 24.25%, against 25.10% in 2019, the load level of the
PJM network's series; a share fitted without a level for each year would put PJM_East's energy 3.4% too low.

Both were tested on July to December 2019, against the observed sums of the subregions, in two ways:
- trained on the overlap to June 2019 (6,838 hours for PJM_East, 6,837 for PJM_Rest) and tested on July to December
  2019. Since the subregion files have no usable PJM load before 18 September 2018, A's networks in this test have seen
  no July or August;
- for each month of July to December 2019, trained on the overlap without that month and tested on it (blocked
  cross-validation by month), so that A's training includes the rest of summer 2019.

For B, each test retrains the PJM network on FERC Form 714's total without the test months (2014, 2016-2018 and the rest
of 2019) and fits the share without them; the year input is 2019 for every network. "Share only" splits the observed
total by B1's or B2's share, which separates the share's error from the PJM network's. Each cell gives the hourly mean
absolute percentage error, the bias (mean error as a percentage of mean observed load), and the mean absolute percentage
errors of daily peaks (Eastern days) and of the six monthly peaks (UTC months):

| Region | Approach | Trained to June 2019 | One month left out |
|---|---|---|---|
| PJM_East | A | 8.26%, +0.74%, 7.78%, 6.12% | 4.88%, -0.30%, 5.35%, 4.68% |
| PJM_East | B0 | 4.64%, +0.96%, 5.00%, 4.55% | 4.50%, +0.27%, 4.79%, 4.86% |
| PJM_East | B1 | 4.22%, +1.23%, 4.52%, 4.22% | 4.06%, +0.51%, 4.25%, 4.35% |
| PJM_East | B2 | 4.15%, +1.57%, 4.24%, 2.81% | 4.00%, +0.84%, 4.01%, 2.49% |
| PJM_East | B1, share only | 2.92%, +0.36%, 2.93%, 3.76% | 2.95%, +0.29%, 2.92%, 3.93% |
| PJM_East | B2, share only | 2.90%, +0.70%, 2.89%, 1.64% | 2.92%, +0.62%, 2.89%, 1.54% |
| PJM_Rest | A | 4.76%, -0.58%, 4.49%, 3.22% | 3.29%, -0.22%, 3.32%, 1.47% |
| PJM_Rest | B0 | 3.16%, +0.89%, 3.32%, 1.67% | 3.06%, +0.26%, 3.23%, 1.59% |
| PJM_Rest | B1 | 2.98%, +0.80%, 3.14%, 1.69% | 2.90%, +0.17%, 3.08%, 1.69% |
| PJM_Rest | B2 | 2.97%, +0.69%, 3.14%, 1.14% | 2.89%, +0.06%, 3.08%, 1.45% |
| PJM_Rest | B1, share only | 0.99%, -0.12%, 1.04%, 0.67% | 1.00%, -0.10%, 1.04%, 0.62% |
| PJM_Rest | B2, share only | 0.98%, -0.24%, 1.01%, 1.11% | 0.99%, -0.21%, 1.01%, 1.03% |
| PJM | A, the sum | 5.33%, -0.24%, 5.12%, 3.75% | 3.32%, -0.24%, 3.51%, 1.90% |
| PJM | PJM network | 2.84%, +0.91%, 3.00%, 1.45% | 2.71%, +0.26%, 2.88%, 1.27% |

The next table gives the error of each monthly peak, July to December (%); the mean error of the daily peaks on the 10
days with the highest observed peaks, with its range (%); and the highest load predicted in the six months, against
43.95 GW observed for PJM_East and 109.32 GW for PJM_Rest:

| Test | Region | Approach | Monthly peaks, July to December | 10 highest days | Highest load (GW) |
|---|---|---|---|---|---|
| Trained to June 2019 | PJM_East | A | -8.5, +0.8, +2.7, +12.2, +4.4, -8.2 | -7.1 (-14.1 to +2.0) | 40.8 |
| Trained to June 2019 | PJM_East | B1 | -2.9, -3.2, -0.6, -10.4, +5.5, +2.8 | -3.8 (-14.3 to +0.3) | 42.7 |
| Trained to June 2019 | PJM_East | B2 | +0.2, -0.6, +4.5, +5.1, +5.8, +0.7 | -1.8 (-15.1 to +3.5) | 44.0 |
| Trained to June 2019 | PJM_Rest | A | -3.7, -2.7, -2.1, +1.5, -2.4, -6.9 | -4.4 (-7.0 to -1.5) | 105.2 |
| Trained to June 2019 | PJM_Rest | B1 | -1.1, +2.4, +1.7, +2.7, +0.1, -2.1 | -0.7 (-3.7 to +1.8) | 108.1 |
| Trained to June 2019 | PJM_Rest | B2 | -2.4, +1.7, -0.1, +1.0, +0.1, -1.4 | -1.5 (-4.2 to +1.3) | 106.7 |
| One month left out | PJM_East | A | -6.1, -2.0, +4.4, +9.5, +5.6, -0.5 | -6.3 (-13.9 to -0.9) | 41.3 |
| One month left out | PJM_East | B1 | -2.8, -3.7, -1.5, -11.0, +5.5, +1.6 | -4.1 (-14.5 to +0.4) | 42.7 |
| One month left out | PJM_East | B2 | +0.1, -1.7, +2.5, +4.4, +5.8, -0.4 | -2.0 (-15.1 to +3.4) | 44.0 |
| One month left out | PJM_Rest | A | -1.9, -0.3, +1.5, +2.4, +1.6, -1.0 | -1.6 (-3.8 to +1.5) | 107.2 |
| One month left out | PJM_Rest | B1 | -1.3, +2.2, +0.7, +2.7, +0.2, -3.0 | -1.0 (-4.1 to +1.9) | 107.9 |
| One month left out | PJM_Rest | B2 | -2.5, +1.8, -0.7, +1.3, +0.1, -2.4 | -1.7 (-4.3 to +1.5) | 106.6 |

With a summer in its training data, A does much better: PJM_East's hourly error falls from 8.26% to 4.88%. B1 and B2
still have lower hourly and daily-peak errors than A in both regions and both tests, although A's bias in PJM_East is
smaller than either's. Most of B's error in PJM_Rest is the PJM network's; in PJM_East the share's error and the
network's are of similar size. PJM_East's October peak came at 20:00 UTC on 2 October 2019, when its share was 0.289.
B1's share at that hour is 0.252 and 0.249 in the two tests, and B2's 0.295 and 0.294. B2's hourly errors in PJM_East
are 0.07 and 0.06 points smaller than B1's, and within 0.01 points of B1's in PJM_Rest. B2 removes B1's October
shortfall (+5.1% and +4.4% against -10.4% and -11.0%), so its monthly-peak errors in PJM_East are 2.81% and 2.49%
against B1's 4.22% and 4.35%. But its September to November peaks are 2.5% to 5.8% high, and its bias in PJM_East,
+1.57% and +0.84%, is the largest of the four approaches. In PJM_Rest its cost is the summer peak, because PJM_East
takes more of the PJM network's total on hot days. B2 puts PJM_Rest's July peak 2.4% and 2.5% low (B1 1.1% and 1.3%),
its mean error on PJM_Rest's 10 highest days is about 0.8 points lower than B1's, and its highest load is 1.4 and 1.3 GW
lower. Its PJM_Rest monthly-peak errors are still smaller than B1's (1.14% and 1.45% against 1.69%). On 22 July 2019,
one of PJM_East's 10 highest days, every approach put PJM_East's peak too low: A, B1 and B2 by 14% to 15% and B0 by 17%.
That day the PJM network's peak is 4.6% and 5.0% low, and PJM_East's share reached 0.321, its highest from September
2018 to June 2026. For PJM's total, the PJM network has lower hourly and daily-peak errors than the sum of A's two
networks in both tests (2.84% against 5.33% and 2.71% against 3.32% hourly), though the sum's bias is smaller.

B2's term was added because B1 put PJM_East's October 2019 peak 11.0% low with one month left out. B1's term depends
only on PJM_East's temperature minus PJM_Rest's, and its coefficient for April, May, October and November is +0.0004 per
K, so B1's share hardly rises on a hot October day. B2's form was picked from 13 forms on these held-out errors; the
forms had two to four coefficients and bases of 15, 18 or 21 °C. They took PJM_East's cooling and heating degrees alone,
with PJM_East's temperature minus PJM_Rest's, or (at 18 °C only) with that difference and PJM_East's cooling degrees
above 24 °C; or both regions' cooling degrees, with or without their heating degrees. The forms with both regions'
cooling degrees above 21 °C had the smallest mean errors on PJM_East's 10 highest days, but larger hourly errors than
B1's. Four forms had hourly errors no larger than B1's in both regions and both tests, all with both regions' cooling
degrees. Of these, the two with a base of 18 °C had the smallest daily-peak errors in PJM_East and the smallest mean
errors on its 10 highest days; the two with a base of 15 °C had similar or smaller monthly-peak errors but were 1.0 to
1.3 points further off on the 10 highest days. With and without heating degrees, the two 18 °C forms were within 0.2
points of each other on PJM_East's hourly, daily-peak, monthly-peak and 10-highest-day errors (their individual monthly
peaks differed by up to 1.0 point), and the one with fewer coefficients was kept. Since B2's form was picked on the test
months, its held-out errors are optimistic by an amount these tests cannot measure.

B's two regions sum to the PJM network's total in every hour. A's two networks are trained separately: over TGW's
historical weather years 1981-2019, predicted as `region-series` predicts them, their sum is within 0.24% of the PJM
network's annual energy in every year, but its annual peak differs from the network's by -1.7% to +4.8%, and the
root-mean-square difference of their hourly load is 1.1 to 1.4 GW. Over those years PJM_East averages 195.3 TWh with A,
196.8 TWh with B1 and 196.9 TWh with B2, with mean annual peaks of 43.16, 42.75 and 43.94 GW; PJM_Rest averages 589.5,
587.7 and 587.5 TWh, with peaks of 112.20, 110.76 and 109.65 GW. In weather year 2019, a training year of every network,
PJM_East's series peaks at 43.55 GW with A, 42.53 GW with B1 and 43.56 GW with B2, against 43.95 GW observed. PJM_Rest's
observed peak, 109.32 GW, came in July, and with A its series peaks in July at 109.27 GW. With B1 and B2 it peaks on 31
January, at 108.98 and 107.85 GW against 103.84 GW observed that day; their highest loads from May to September are
108.73 and 107.62 GW. B0's cells give each hour the mean share of its month, hour and day type, which is too low in
PJM_East's peak hours: in the 1% of 2019's hours with PJM_East's highest load, PJM_East's share was 29.3%, against 27.5%
from B0's cells, 28.5% with B1's term and 29.0% with B2's.

On TGW's future experiments, A's sum changes PJM's total 0.1 to 0.4 points less than the PJM network in energy and 0.5
to 1.2 points less in peak; the network's total rises 1.4% to 9.0% in energy and 5.2% to 25.4% in peak. Each cell gives
the change in mean annual energy and in mean annual peak (%) from the historical experiment's weather years 1981-2019
(East is PJM_East and Rest PJM_Rest):

| Experiment | East A | East B1 | East B2 | Rest A | Rest B1 | Rest B2 |
|---|---|---|---|---|---|---|
| rcp45cooler_2020_2059 | +1.9, +6.4 | +1.5, +6.1 | +1.7, +6.8 | +1.2, +3.0 | +1.4, +4.5 | +1.3, +4.1 |
| rcp45cooler_2060_2099 | +3.4, +10.2 | +2.8, +10.3 | +3.2, +11.4 | +2.2, +7.0 | +2.6, +9.0 | +2.4, +8.5 |
| rcp45hotter_2020_2059 | +2.9, +9.2 | +2.4, +9.2 | +2.8, +10.2 | +2.0, +6.0 | +2.3, +7.6 | +2.2, +7.2 |
| rcp45hotter_2060_2099 | +5.6, +15.8 | +4.6, +16.1 | +5.4, +18.0 | +3.8, +12.3 | +4.4, +14.7 | +4.1, +14.0 |
| rcp85cooler_2020_2059 | +2.0, +7.3 | +1.7, +7.3 | +2.0, +8.1 | +1.3, +4.1 | +1.6, +5.7 | +1.5, +5.4 |
| rcp85cooler_2060_2099 | +6.5, +17.0 | +5.4, +17.0 | +6.2, +19.2 | +4.4, +13.8 | +5.1, +16.3 | +4.8, +15.5 |
| rcp85hotter_2020_2059 | +3.5, +10.6 | +2.9, +10.9 | +3.4, +12.1 | +2.4, +7.2 | +2.8, +9.0 | +2.6, +8.5 |
| rcp85hotter_2060_2099 | +11.0, +25.9 | +9.2, +25.7 | +10.7, +29.3 | +7.8, +21.8 | +8.9, +25.3 | +8.4, +23.9 |

A and B2 raise PJM_East's energy more than B1 does. In the table's rounded cells, B2 raises it 0.2 to 1.5 points more
than B1 and up to 0.3 points less than A, and PJM_East's peak 0.7 to 3.6 points more than B1 and 0.4 to 3.4 more than A;
A's and B1's peak changes are within 0.3 points of each other. PJM_Rest's peak rises 0.3 to 1.4 points less with B2 than
with B1, and 1.1 to 2.1 points more than with A. A's response to temperature comes from one summer (2019) and one winter
(2018-2019), and the PJM network's from five years; B1's and B2's temperature terms, like A's networks, come from the
overlap. B2's coefficients were fitted on PJM_East temperatures up to 35.5 °C. In rcp85hotter_2060_2099, whose hottest
PJM_East hour is 47.5 °C (PJM_Rest 40.4 °C), the largest share B2 gives is 0.327, against the highest observed share,
0.321 (19:00 UTC on 22 July 2019), and 0.311 from B1. Over the historical run and the eight future experiments, B2's
largest share is 0.333, in rcp85cooler_2060_2099.

The package uses B with B2's share, fitted on the complete half-years to June 2026 and taken at 2019's level. In the
comparison above, B2 has the smallest hourly and daily-peak errors in PJM_East of the four approaches, and in PJM_Rest
they are within 0.01 points of B1's. It removes B1's October shortfall in PJM_East's peaks, and its highest held-out
load in PJM_East is 44.0 GW against B1's 42.7 GW, with 43.95 GW observed. Its two regions sum to the PJM network's
total, so PJM's energy and peaks stay those of the published PJM series, and the total's response to temperature is the
PJM network's, learned from five years. Its weak points are PJM_East's bias (+1.57% and +0.84%, the largest of the four)
and autumn monthly peaks (up to 5.8% high); PJM_Rest's summer peak, which it puts further below the observed peak than
B1 does (highest held-out load 106.7 and 106.6 GW against 108.1 and 107.9 GW, with 109.32 GW observed); a temperature
term fitted on 15.5 months; and held-out errors measured on the months its form was picked on, so they are optimistic
(its hourly lead over B1 in PJM_East is 0.07 and 0.06 points). The share's level also changes the split: at 2025's level
(`pjm-share --year 2025`) PJM_East's share is 23.3% rather than 25.1%, about 7% less energy for PJM_East. If the series
are later scaled to GenX's demand region by region, the level changes only how each region's energy is spread over the
hours.

## EV charging load

`src/ev.jl` ports acorn-julia's EV model, the notebook `04_EV_v2.ipynb`, which corrected two errors of the earlier
`04_EV.ipynb` (the notebook calls them bugs): summing each hour's four 15-minute steps instead of averaging them, and
holding the load constant beyond -20 and 40 °C. Its inputs are EVI-Pro Lite's charging profiles for a fleet of
100,000 vehicles that drive 25 miles a day on average (`docs/data.md`) and the zonal fleet of acorn-julia's
model, 3,000,000 vehicles (`src/data/ev_fleet.csv`). The model:
- sums the six charging types at each 15-minute step and averages each hour's four steps. Summing the four steps made
  04_EV's loads four times too large: for hour 19 of a weekday at -20 °C, the sum is 460,446 kW per 100,000 vehicles
  and the mean 115,111 kW;
- fits one curve for each local hour and day type (weekday, weekend), 48 in all: a natural cubic spline through the
  seven temperatures, extended beyond -20 and 40 °C along the line through the two end points on that side. 04_EV's
  constant load beyond them is an option (`--ev-extrapolation clamp`);
- gives each zone's load as its curve at the zone's temperature, times the zone's fleet over 100,000, in MW.

### Temperature of each hour's curve

EVI-Pro Lite's API specification defines `temp_c` as "Degrees in Celsius for the day on which load profile shape is
desired", so each profile is a day's charging at one daily temperature. The notebook evaluates each hour's curve at
that hour's own temperature, so the load at night follows the overnight low, and the coldest overnight hours fall
below -20 °C, where the curves are extrapolated.

By default the model instead takes the mean of the hour and the 23 before it (`trailing24`). The model assumes that
overnight charging replaces the energy used in the previous day's driving, so the day that sets an hour's charging is
the 24 hours ending at it. The trailing mean also changes smoothly: by at most 1.41 °C from one hour to the next, in
any zone over 1982-2019. Where the record has fewer than 23 earlier hours (its first day), the mean is over the hours
it has. TGW's historical file starts at 01:00 UTC on 1 January 1980, so its first complete year is 1981, and every
year built from it has a full day before it.

The mean of the local calendar day (`local_day`) is also offered, but it changes the load in a step at local
midnight. From one day to the next, a zone's mean temperature for the day changes by 7.6 °C at the 95th percentile
(up to 24.6 °C) over 1982-2019, and hour 0's load changes by up to 2.9% per °C between -20 and 40 °C.

Over 1982-2019, TGW's hourly zonal temperature falls to -38.0 °C (zone D) and is below -20 °C in 0.87% of zone-hours;
the trailing 24-hour mean falls to -34.6 °C and is below -20 °C in 0.52%. Neither exceeds 40 °C.

### Time conventions

- TGW's times are UTC: averaged over January of 2000-2019, the zones' mean temperature is lowest at 12:00 UTC (07:00
  EST) and highest at 19:00 UTC (14:00 EST).
- EVI-Pro Lite's profiles are in local time: "The first element of the load profile covers 12:00 AM - 12:15 AM", and
  the files' steps run from 00:00 to 23:45.
- The model evaluates the curves at New York standard-time hours and days of week of ACORN's 2019 calendar, the
  calendar the other components use, and writes them at the weather year's UTC hours. Averaged by hour of day over
  the year, the series then peaks at 23:00 UTC (18:00 EST), as EVI-Pro Lite's profiles peak at 18:00 or 19:00.
- ACORN's shipped series (`time_series/historical/load_ev_1983.csv`) also peaks at 23:00 UTC averaged by hour of day,
  but at 22:00 UTC in July. Its construction was reproduced: 04_EV's method (summed steps, clamp) on TGW's 1983, with
  hour, day of week and temperature all taken from TGW's UTC timestamps as in the notebook, then the timestamps read
  as New York clock time and converted to UTC. This rebuild is within 1 MW of the shipped series in 8,758 of its
  8,760 hours, with an hourly correlation of 0.99999; the other two hours are the two UTC hours of the clock hour
  repeated on 30 October 1983, when daylight saving time ended. The shipped series therefore follows New York clock
  time, with daylight saving time, but each hour takes the temperature of five hours earlier (four in summer), and
  its weekdays are 1983's.
- With standard time all year, the evening peak in summer falls at 23:00 UTC, 19:00 EDT on the clock, an hour later
  than in the shipped series (open item 9).

### Comparison with ACORN's shipped series and between options

The first table compares the series built for weather year 1983 under each option with ACORN's shipped series,
statewide (A-K); the new series use the 2019 calendar. "Peak h" is the UTC hour at which the series, averaged by hour
of day, is largest; r is the hourly correlation with the shipped series:

| Series | TWh | Peak MW | Mean MW | Peak h | July peak h | r |
|---|---|---|---|---|---|---|
| shipped `load_ev_1983.csv` | 44.30 | 13,306 | 5,058 | 23 | 22 | |
| trailing24, linear (default) | 11.06 | 3,424 | 1,262 | 23 | 23 | 0.9378 |
| trailing24, clamp | 11.06 | 3,400 | 1,262 | 23 | 23 | 0.9378 |
| hourly, linear (the notebook's temperature and extrapolation) | 11.09 | 3,427 | 1,266 | 23 | 23 | 0.9372 |
| hourly, clamp | 11.09 | 3,398 | 1,266 | 23 | 23 | 0.9372 |
| local_day, linear | 11.06 | 3,430 | 1,263 | 23 | 23 | 0.9379 |
| local_day, clamp | 11.06 | 3,405 | 1,262 | 23 | 23 | 0.9379 |

Since both use the same fleet, the default series has 0.249-0.250 of the shipped series' energy in every zone (A 1.378
TWh against 5.512, J 2.147 against 8.617, K 2.304 against 9.229). Its peaks are 426 MW against 1,674 (A), 663 against
2,589 (J) and 707 against 2,796 (K), and its hourly correlations by zone are 0.935-0.940. In the shipped series, the
zones' shares of the energy differ from their shares of the fleet by at most 2.8% of the share (zone D), because of the
zones' 1983 temperatures. The next table goes step by step from the shipped series' method to the default (statewide,
1983):

| Step | TWh | Peak MW | r |
|---|---|---|---|
| the shipped series' method, rebuilt | 44.31 | 13,306 | 0.99999 |
| the four steps averaged, not summed | 11.08 | 3,326 | 0.99999 |
| weekdays of the 2019 calendar | 11.08 | 3,352 | 0.960 |
| the temperature of the hour itself, not of five hours earlier | 11.09 | 3,398 | 0.958 |
| standard time all year (hourly, clamp) | 11.09 | 3,398 | 0.937 |
| linear extrapolation (hourly, linear: the notebook's temperature and extrapolation) | 11.09 | 3,427 | 0.937 |
| trailing 24-hour temperature (the default) | 11.06 | 3,424 | 0.938 |

Averaging the steps divides the energy by four. The correlation then drops with the change of calendar (1983's
weekdays against 2019's) and of clock (summer hours an hour later); the extrapolation changes only the coldest hours.

The next table gives statewide energy and annual peak over the ACORN study's weather years, 1982-2019 (38 years). It
also ranks 1994 and 2015 by annual peak, as the notebook does: its introduction blames 04_EV's clamp for the EV load
failing "to peak during the coldest hours of the coldest known NY winters (Jan 1994, Feb 2015)".

| Option | TWh mean | TWh range | Peak mean (MW) | Peak max (MW) | Year of max | 1994's rank | 2015's rank |
|---|---|---|---|---|---|---|---|
| trailing24, linear (default) | 11.05 | 10.89-11.14 | 3,397 | 3,509 | 1994 | 1 | 3 |
| trailing24, clamp | 11.05 | 10.89-11.14 | 3,379 | 3,445 | 1985 | 3 | 8 |
| hourly, linear | 11.07 | 10.91-11.16 | 3,417 | 3,548 | 1982 | 4 | 3 |
| hourly, clamp | 11.07 | 10.91-11.16 | 3,386 | 3,453 | 1984 | 4 | 3 |
| local_day, linear | 11.05 | 10.89-11.14 | 3,399 | 3,499 | 1994 | 1 | 3 |
| local_day, clamp | 11.05 | 10.89-11.14 | 3,379 | 3,445 | 1985 | 2 | 5 |

The lowest hour of any year under any option is 257 MW. Annual energy changes by 2.3% from the lowest year to the
highest: the curves' daily energy is about 50% higher at -20 or 40 °C than at 20 °C, but a year's mix of temperatures
changes little from one year to the next.

The last table compares the coldest week of 1994 (from 00:00 EST on 15 January: fleet-weighted mean -18.1 °C, lowest
hour -27.4 °C) with a mild week (from 00:00 EST on 7 June: mean 18.1 °C, the week whose mean is nearest 18 °C); both
weeks have five weekdays on the 2019 calendar:

| Option | Cold week GWh | Cold peak MW | Mild week GWh | Mild peak MW | Energy ratio | Peak ratio |
|---|---|---|---|---|---|---|
| trailing24, linear (default) | 269.2 | 3,509 | 187.3 | 2,577 | 1.437 | 1.362 |
| trailing24, clamp | 266.4 | 3,439 | 187.3 | 2,577 | 1.422 | 1.334 |
| hourly, linear | 268.7 | 3,504 | 189.4 | 2,619 | 1.419 | 1.338 |
| hourly, clamp | 265.3 | 3,440 | 189.4 | 2,619 | 1.401 | 1.313 |
| local_day, linear | 270.0 | 3,499 | 187.5 | 2,583 | 1.440 | 1.355 |
| local_day, clamp | 267.2 | 3,441 | 187.5 | 2,583 | 1.425 | 1.332 |

In the cold week, the trailing mean lowers the load overnight, when the hour's own temperature is lowest (435 MW at
05:00 EST on average, against 450 MW with the hour's temperature), and raises it in the afternoon and evening, when
the hour is warmer than the day before it (2,774 MW at 17:00 EST, against 2,749 MW).

### EV level and number of vehicles

At an ev level of 1, the default series is for 3,000,000 vehicles: over 1982-2019 it has 10.89-11.14 TWh a year (3,680
kWh per vehicle on average), a mean load of 1,260 MW and annual peaks of 3,277-3,509 MW. The ev level is a multiple of
the series' fleet, so a level above 1 stands for a larger fleet; it has no upper limit. The res and
com levels are shares of full adoption and at most 1 (`docs/usage.md`, "Electrification levels"). In the ACORN study of
ny-energy-transition, the target is the New York demand of GenX's Current Policy case, and the split is EFS's High
electrification, Moderate technology scenario in 2040. EFS's light-duty vehicles add 25.0 TWh in 2012 weather, or 24.3
TWh once EFS is rescaled to the target's energy (a factor of 0.974). The 2012 series has 10.9 TWh, so the ev level from
EFS is about 2.2, the energy of about 6.7 million vehicles at 25 miles a day on average. Capping the ev level at 1 would
move the other 13.4 TWh to the baseline, with the baseline's hourly shape (a baseline level of 1.111), and lower New
York's coincident peak in 2012 weather by 2.1 GW (41,691 against 43,768 MW).

### Neighbors' EV load from EFS

The neighbors' networks predict each region's load at its 2019 level, without the growth in EV charging that New
York's EV component adds. `neighbor_ev` and `write_neighbor_ev` write that growth as a series of its own,
`neighbor_ev_<year>.csv`, beside `neighbor_load_<year>.csv`. Kept apart, the EV load is not
multiplied by the monthly load factors that ACORN applies to the neighbors' load, which stand for the growth of the
buildings' load.
- A region's EV load is EFS's increase in light-duty-vehicle load from 2018 to the model year, summed over the
  region's states, in MW, the same in every weather year. The states are genx-tools' `EFS_STATES`; EFS has no rows for
  the District of Columbia.
- EFS's hours are each state's local standard time in 2012 weather: 8,760 hours from Sunday 1 January to 30 December
  2012, with 29 February. Its commercial load keeps its weekly pattern through February without a break. Each state's
  hours are moved to UTC by its offset (Illinois Central, the other states Eastern), and each day of ACORN's 2019
  calendar takes an EFS day of the same weekday within a week of it (`efs_hours`), since EFS's charging differs
  between weekdays and weekends.
- IESO, outside EFS, takes New York's EV load per unit of load: New York's increase in each hour divided by New
  York's mean EFS load in 2018 (0.178 of it in a year, in High electrification, Moderate technology, 2040), times
  IESO's mean load in the weather year. This is an assumption, as is New York's hourly shape for Ontario.

In that scenario and the 2012 weather year, the series add 26.7 TWh to ISONE (23% of its network's load), 32.0 TWh to
PJM_East (16%), 101.5 TWh to PJM_Rest (17%) and 23.8 TWh to IESO (18%).

## Open items

1. EV load. The Julia package has acorn-julia's EV model ("EV charging load"); the Python version's `ev.py` was
   only a placeholder. Still open: whether the curves should follow clock time, with daylight saving time (item 9).
2. Levels. As of 2026-12-09, the `calibrate` command has not been run, and no level has been chosen for a run. There are
   two ways to set them. The current one varies the EV and HVAC levels, set in `load_scaling`, until a portfolio just
   meets the reliability standard. The other matches GenX's electrification, which needs targets: the EFS added energy
   for residential and commercial heating and cooling in New York as a whole (not by zone, since GenX's zonal demand
   follows population), from the PowerGenome inputs of the v15 Current Policy case, calibrated in the 2012 weather year.
   The EFS subsector data would also show which end uses make up the 27 TWh of GenX's added demand that has no heating
   slope. When levels match GenX's electrification, they match energy rather than peak ("Decisions"); the commercial
   comparison with EFS is in "Commercial heat pumps".
3. Water heating is not modeled. ResStock upgrade 11 (heat pump with electric backup, light-touch envelope and full
   appliance electrification with efficiency) reports the hot-water electricity change as its own column, and could
   supply a third component with its own level.
4. One network for every zone. All zones of a sector share one network and differ only by their scale and temperature,
   so zone J's buildings respond to temperature like New York's building stock as a whole. The ComStock upgrade 32
   network gives zone J 12.5% of the annual increase in 2018 when trained on airport temperatures and 19.1% when trained
   on TGW, against NREL's 24.6%; the upgrades 1 and 8 network, trained on TGW, gives 29.4% against 33.2%. NREL publishes
   each sample building's 15-minute series (`timeseries_individual_buildings/by_state/upgrade=<n>/state=NY/`, about 3 MB
   a building), from which a target for each zone could be built and the zone added to the networks' inputs.
5. Releasing the networks trained on TGW. All four networks were trained on 2026-12-09 with the Python version's cluster
   scripts (tag `python-final`), on acorn-julia's `zonal_T2C_historical_1980_2019.csv`. The network for ComStock
   upgrades 1 and 8 was trained locally on 2026-12-13 with the Julia `train-buildings` command on the same file. The
   model files are not committed, and where to archive them has not been decided.
6. NREL releases. OEDI's READMEs mark both training releases superseded: ResStock 2024 release 2 by
   `2025/resstock_amy2018_release_1` and ComStock 2024 release 1 by `2024/comstock_amy2018_release_2` (read
   2026-12-08). Whether to retrain on them is open.
7. Distributed solar. NYISO's historical load is metered at the transmission level, so it is likely net of
   behind-the-meter solar installed by 2019 (not yet checked against a NYISO source). ACORN also subtracts its
   distributed solar from load (`FULL_SIMULATION.jl`), so some of that solar may be counted twice.
8. Neighbor load models:
   - One baseline network each for NENG_Rest, IESO and PJM, trained on the region's total load in years up to 2019,
     the last year of TGW's historical run: NENG_Rest on 2006-2019, every year of PUDL's FERC Form 714 table, and IESO
     on 2003-2019, the full calendar years of Ontario Demand, which starts on 1 May 2002.
   - ISO-NE's own hourly data by load zone are not used: ISO-NE's website terms warn that non-personal use may violate
     copyright (`docs/data.md`).
   - PJM's network models PJM's total load with one temperature, the population-weighted mean over all 20
     transmission zones (`weather.read_neighbor_weights("PJM")`), and day of week and holidays in Eastern time. It
     needs only to be a reasonable constraint on what happens in New York.
   - Gap filling stays as it is.
   - No PJM membership, which the Data Miner API guide (p. 5) requires "for commercial purposes, including publishing
     and making derivatives of the Data": it is too expensive, since its fee recurs every year.

   The PJM network in this repository is trained on FERC Form 714's public series (`src/ferc714.jl`) for 2014 and
   2016-2019, the full years after EKPC joined in June 2013 except 2015. Neither the network nor the total it predicts
   is derived from Data Miner, so PJM's terms do not restrict sharing them; PUDL's license requires attribution. The
   choice rests on a comparison, inside the lab, of networks trained on both series over the historical period and TGW's
   projections (`python/scripts/compare_pjm_sources.py`, at the tag `python-final`). Its outputs, like Data Miner's
   data, stay in the lab. Two other public sources of PJM's load are shorter. EIA-930's PJM subregions are the same 20
   transmission zones (codes AE, AEP, AP, ATSI, BC, CE, DAY, DEOK, DOM, DPL, DUQ, EKPC, JC, ME, PE, PEP, PL, PN, PS and
   RECO in EIA930_Reference_Tables.xlsx), but start on 1 July 2018, 18 months before TGW's historical run ends, and have
   usable load only from 18 September 2018, 15.5 months before it. EIA-930's PJM total starts in July 2015 and is about
   2% higher than FERC's ("Neighboring regions' load data").

   PJM's and IESO's networks were trained on 2026-12-13 and ISO-NE's on 2026-12-18 ("Neighboring regions' networks").
   PJM is split by B2, one of the splits compared in "Splitting PJM between PJM_East and PJM_Rest": the PJM network's
   total times PJM_East's share with the cooling term. It uses only EIA-930's subregion files, TGW's temperatures and
   the PJM network, and no Data Miner data, so its PJM_East and PJM_Rest series can be shared; release data-2026-12-14
   holds the share and the series. Its ISO-NE series come from the eight-zone network ("Neighboring regions'
   networks"). Still open: publishing the FERC network of ISO-NE and its series, and the scaling to GenX's demand.
9. EV clock time. EVI-Pro Lite's profiles are in local time, and drivers' schedules follow clock time, which moves to
   daylight saving time from March to November. The model uses standard time all year, just as the building networks
   read NREL's timestamps as standard time, so from March to November its charging runs an hour late on the clock.
   ACORN's shipped EV series follows clock time.
