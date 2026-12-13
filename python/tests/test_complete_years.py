"""Which weather years a temperature record covers, and build's --years all."""
import numpy as np
import pandas as pd

from ny_load_model.cli import build_years_arg
from ny_load_model.weather import complete_years


def record():
    # starts an hour into 1980, as acorn-julia's TGW files do, and ends at 1982's first hour
    t = pd.date_range("1980-01-01 01:00", "1982-01-01 00:00", freq="h")
    return pd.DataFrame({"A": np.ones(len(t))}, index=t)


def test_complete_years():
    temp = record()
    assert complete_years(temp) == [1981]
    temp.loc["1981-07-01 00:00", "A"] = np.nan
    assert complete_years(temp) == []


def test_build_years_arg():
    assert build_years_arg("all") is None
    assert build_years_arg("1981-1983,1999") == [1981, 1982, 1983, 1999]
