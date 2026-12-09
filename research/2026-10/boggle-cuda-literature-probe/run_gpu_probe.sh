#!/usr/bin/env bash
# Run from the CPU repository directory (containing boggle.cpp).
# Usage: bash /path/to/run_gpu_probe.sh [CPU_EXE [DICE [WORDS [BENCH_SIMS]]]]
set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_dir=$PWD
cpu=${1:-./boggle}
dice=${2:-Boggle83.cub}
words=${3:-words.txt}
sims=${4:-10000000}
[[ -f "$repo_dir/boggle.cpp" ]] || { echo 'Run this script from the repository directory containing boggle.cpp.' >&2; exit 2; }
[[ -x "$cpu" && -f "$dice" && -f "$words" ]] || { echo 'CPU executable, dice or dictionary is missing.' >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
for leaf in 0 1; do
  nvcc -O3 -std=c++17 -arch=sm_86 -Xcompiler=-pthread -Xptxas=-v \
    -I"$repo_dir" -DBOGGLE_SKIP_LEAVES="$leaf" -DBOGGLE_BLOCK_SIZE=128 \
    "$script_dir/boggle_cuda_probe.cu" -o "$work/probe_$leaf"
done
# Count equivalence and the full human-readable report are both checked.
"$cpu" "$dice" "$words" --sims 3000 --threads 4 --seed 42 \
  --csv "$work/cpu.csv" > "$work/cpu.txt"
for leaf in 0 1; do
  "$work/probe_$leaf" "$dice" "$words" --sims 3000 --seed 42 \
    --csv "$work/gpu.csv" > "$work/gpu.txt"
  cmp "$work/cpu.csv" "$work/gpu.csv"
  cmp "$work/cpu.txt" "$work/gpu.txt"
done
echo 'PASS: both GPU variants match the CPU CSV and ranking.'
# Alternate order to reduce simple warm-up/order bias.
for trial in 1 2 3; do
  if (( trial % 2 )); then order='0 1'; else order='1 0'; fi
  for leaf in $order; do
    echo "=== trial=$trial skip_leaves=$leaf boards=$sims ==="
    "$work/probe_$leaf" "$dice" "$words" --sims "$sims" --seed 42 > /dev/null
  done
done
