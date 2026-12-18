"""
    NYLoadModel

Hourly electricity load for New York's 11 NYISO zones, and for its neighbors, from weather. Its modules, included below,
read historical load, train and apply the baseline and building networks, and write ACORN's load files. It was ported
from the Python package `ny_load_model`. The repository's tag python-final holds that package, the parity checks
(`test/parity/`) and python/scripts/export_networks.py, which converts networks trained in Python to the .network.json
files this package reads.
"""
module NYLoadModel

using ArgParse
using Artifacts
using LazyArtifacts
using CSV
using DataFrames
using Dates
using Downloads
using JSON
using LinearAlgebra
using Parquet2
using Printf
using Random
using Statistics
using TimeZones
import Lux
import Optimisers
import Zygote

include("timefeatures.jl")
include("weather.jl")
include("series.jl")

# load readers, one module per source
include("nyiso.jl")
include("isone.jl")
include("ieso.jl")
include("pjm.jl")
include("ferc714.jl")
include("eia930.jl")

# networks and the load they predict
include("networks.jl")
include("baseline.jl")
include("buildings.jl")
include("models.jl")
include("allocation.jl")
include("efs.jl")
include("levels.jl")
include("ev.jl")
include("sienna.jl")
include("build.jl")
include("training.jl")
include("regions.jl")
include("pjm_split.jl")
include("published.jl")
include("cli.jl")

end
