#!/bin/bash
# Write sienna_ny's load series for every TGW experiment, from the networks that train_tgw.sbatch trains.
# Submit from the repository root on Hopper, after train_tgw.sbatch:
#   sbatch scripts/hopper/build_tgw.sbatch <zonal temperature directory>
#
# <zonal temperature directory> holds acorn-julia's zonal_T2C_<experiment>.csv files, one per TGW experiment. For
# each file, the script writes every year the file covers completely (build --years all) to OUT/<experiment>/:
#   load_baseline_<year>.csv, load_resstock_<year>.csv, load_comstock_<year>.csv and load_summary.csv.
# From the historical experiment's file (zonal_T2C_historical*.csv) it also writes OUT/config/
# load_{baseline,resstock,comstock}_config.csv, the participation of each bus in its zone's load; the factors are the
# same for every experiment.
# The building series are at full adoption (level 1 in every zone), so a run sets the electrification level with
# sienna_ny's load_scaling.
# Environment: MODELS (the networks, default models/tgw), OUT (default models/tgw/series), and RESSTOCK and COMSTOCK
# (the building networks' files in MODELS, default resstock_up01.pkl and comstock_up32.pkl).
#SBATCH --job-name=ny-load-series
#SBATCH --partition=normal
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=2
#SBATCH --mem=16G
#SBATCH --time=01:00:00
#SBATCH --output=logs/%x_%j.out
set -euo pipefail

TDIR="${1:?usage: sbatch scripts/hopper/build_tgw.sbatch <zonal temperature directory>}"
MODELS="${MODELS:-models/tgw}"
OUT="${OUT:-models/tgw/series}"
RESSTOCK="${RESSTOCK:-resstock_up01.pkl}"
COMSTOCK="${COMSTOCK:-comstock_up32.pkl}"
CLI=python/.venv/bin/ny-load-model

# SLURM counts each physical core as two CPUs on Hopper; the networks need only one thread.
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1
shopt -s nullglob
files=("$TDIR"/zonal_T2C_*.csv)
if (( ${#files[@]} == 0 )); then
    echo "no zonal_T2C_*.csv files in $TDIR" >&2
    exit 1
fi
echo "$(date '+%F %T') ny-load-model $(git rev-parse --short HEAD), ${#files[@]} experiments, networks in $MODELS"

for f in "${files[@]}"; do
    experiment=$(basename "$f" .csv)
    experiment=${experiment#zonal_T2C_}
    config=()
    if [[ $experiment == historical* ]]; then
        config=(--config-dir "$OUT/config")
    fi
    echo "$(date '+%F %T') $experiment"
    "$CLI" build --temperature "$f" --years all --series-dir "$OUT/$experiment" ${config[@]+"${config[@]}"} \
        --baseline-model "$MODELS/baseline.pkl" \
        --resstock-model "$MODELS/$RESSTOCK" --resstock-level 1 \
        --comstock-model "$MODELS/$COMSTOCK" --comstock-level 1
done
echo "$(date '+%F %T') done"
