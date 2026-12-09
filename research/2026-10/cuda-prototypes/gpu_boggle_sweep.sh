#!/usr/bin/env bash
# Test CUDA launch geometry using the existing boggle_gpu binary.
# Run from ~/github/boggle/boggle-cuda (or provide explicit file paths).
set -euo pipefail
GPU=${1:-./boggle_gpu}
DICE=${2:-../Boggle83.cub}
WORDS=${3:-../words.txt}
SIMS=${4:-1000000}
SEED=${5:-42}
SHARDS=${6:-256}
ROUNDS=4096
LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT
printf 'workers,block,shards,rounds,simulations,gpu_seconds,boards_per_sec,solve_launches\n'
for workers in 4096 8192 16384 32768; do
  for block in 32 64 128; do
    if ! "$GPU" "$DICE" "$WORDS" --sims "$SIMS" --seed "$SEED" \
      --workers "$workers" --block "$block" --shards "$SHARDS" \
      --rounds "$ROUNDS" >/dev/null 2>"$LOG"; then
      printf 'ERROR for workers=%s block=%s\n' "$workers" "$block" >&2
      cat "$LOG" >&2
      exit 1
    fi
    python3 - "$workers" "$block" "$SHARDS" "$ROUNDS" "$LOG" <<'PY'
import sys, re
workers, block, shards, rounds, filename = sys.argv[1:]
s = open(filename).read()
m = re.search(r'GPU searched (\d+) boards and reduced counts in ([0-9.eE+-]+) s \(([0-9.eE+-]+) boards/s; (\d+) solve launches', s)
if not m:
    sys.stderr.write(s)
    raise SystemExit('Unrecognized GPU summary')
print(','.join((workers,block,shards,rounds,m.group(1),m.group(2),m.group(3),m.group(4))),flush=True)
PY
  done
done
