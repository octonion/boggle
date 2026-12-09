#!/usr/bin/env bash
# Compare exact per-word CSV and ranked stdout with the official CPU simulator.
set -euo pipefail
CPU=${1:-./boggle}
GPU=${2:-./boggle_gpu}
DICE=${3:-./Boggle83.cub}
WORDS=${4:-./words.txt}
SIMS=${5:-3000}
SEED=${6:-42}
MIN=${7:-3}
WORKERS=${8:-2048}
SHARDS=${9:-128}
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
printf 'CPU reference: sims=%s seed=%s min-length=%s\n' "$SIMS" "$SEED" "$MIN"
"$CPU" "$DICE" "$WORDS" --sims "$SIMS" --seed "$SEED" --min-length "$MIN" --threads 4 --csv "$DIR/cpu.csv" >"$DIR/cpu.out"
printf 'CUDA candidate: workers=%s shards=%s\n' "$WORKERS" "$SHARDS"
"$GPU" "$DICE" "$WORDS" --sims "$SIMS" --seed "$SEED" --min-length "$MIN" --workers "$WORKERS" --shards "$SHARDS" --csv "$DIR/gpu.csv" >"$DIR/gpu.out"
diff -u "$DIR/cpu.csv" "$DIR/gpu.csv"
diff -u "$DIR/cpu.out" "$DIR/gpu.out"
printf 'PASS: full word-frequency CSV and top-N reports match byte-for-byte.\n'
