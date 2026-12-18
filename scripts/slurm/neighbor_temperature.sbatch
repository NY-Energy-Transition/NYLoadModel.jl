#!/bin/bash
# The neighbors' zone temperatures from TGW, one array task per TGW experiment. Each task extracts the hourly
# temperature at the grid cells in src/data/neighbor_weights.csv (scripts/tgw/extract_tgw_cells.jl), then averages
# them into each zone's population-weighted mean (neighbor-temperature).
# Instantiate both environments once, from the repository root:
#   julia +1.12 --project=. -e 'using Pkg; Pkg.instantiate()'
#   julia +1.12 --project=scripts/tgw -e 'using Pkg; Pkg.instantiate()'
# Then submit from the repository root, adding the partition and any other options the cluster needs:
#   mkdir -p logs
#   sbatch scripts/slurm/neighbor_temperature.sbatch <TGW directory>               all nine experiments
#   sbatch --array=0 scripts/slurm/neighbor_temperature.sbatch <TGW directory>     historical only
# <TGW directory> holds one folder per experiment (historical_1980_2019, rcp45cooler_2020_2059, ...). JULIA sets the
# Julia command (default julia +1.12, juliaup's Julia 1.12, which both environments' Manifests need); where a loaded
# environment module puts an old libgfortran on LD_LIBRARY_PATH, which the netCDF library cannot use, set
# JULIA="env -u LD_LIBRARY_PATH julia +1.12".
#
# Writes data/neighbors/tgw/T2_cells_<experiment>.parquet, with one column per distinct cell of the table (degrees C,
# UTC hours), and data/neighbors/tgw/T2_zones_<experiment>.parquet, with one column per zone of the table, which the
# neighbors' networks train on. At most four tasks run at once (%4), to limit simultaneous reads of the TGW files.
#SBATCH --job-name=tgw-cells
#SBATCH --array=0-8%4
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=12G
#SBATCH --time=08:00:00
#SBATCH --output=logs/%x_%A_%a.out
set -euo pipefail
TGW="${1:?usage: sbatch scripts/slurm/neighbor_temperature.sbatch <TGW directory>}"
read -r -a JL <<< "${JULIA:-julia +1.12}"
EXPERIMENTS=(
    historical_1980_2019
    rcp45cooler_2020_2059 rcp45cooler_2060_2099 rcp45hotter_2020_2059 rcp45hotter_2060_2099
    rcp85cooler_2020_2059 rcp85cooler_2060_2099 rcp85hotter_2020_2059 rcp85hotter_2060_2099
)
EXPERIMENT="${EXPERIMENTS[${SLURM_ARRAY_TASK_ID:-0}]}"
OUT=data/neighbors/tgw

"${JL[@]}" --project=scripts/tgw scripts/tgw/extract_tgw_cells.jl \
    "$TGW" "$EXPERIMENT" src/data/neighbor_weights.csv "$OUT/T2_cells_${EXPERIMENT}.parquet"
"${JL[@]}" --project=. -m NYLoadModel neighbor-temperature \
    --cells "$OUT/T2_cells_${EXPERIMENT}.parquet" --out "$OUT/T2_zones_${EXPERIMENT}.parquet"
