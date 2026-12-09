#!/usr/bin/env bash
# Run from root of a current octonion/boggle checkout on Xeon Phi (KNL).
# Does not modify the checked-in source or default executable.
set -euo pipefail
SRC=${1:-boggle.cpp}
DICE=${2:-Boggle83.cub}
DICT=${3:-words.txt}
SIMS=${4:-10000000}
SEED=${5:-42}
BASE=$(cd "$(dirname "$0")" && pwd)
OUT_DIR=${KNL_BENCH_DIR:-./knl-benchmark}
mkdir -p "$OUT_DIR"
# Prefer GCC 14 on KNL: GCC 15 removes both -march=knl and native detection.
# An explicit CXX assignment always takes precedence.
if [[ -z "${CXX:-}" ]]; then
    if command -v g++-14 >/dev/null 2>&1; then CXX=g++-14
    else CXX=g++
    fi
else
    CXX=$CXX
fi
COMMON=(-O3 -std=c++17 -pthread -Wall -Wextra -Wpedantic)

{
    printf 'Processor and compiler:\n'
    grep -m1 '^model name' /proc/cpuinfo || true
    "$CXX" --version | head -1
    printf 'CPU topology:\n'
    lscpu | grep -E 'CPU\(s\):|Thread\(s\) per core:|Core\(s\) per socket:|NUMA node\(s\):' || true
    if command -v numactl >/dev/null; then
        numactl --hardware | grep -E '^node [0-9]+ (size|free):' || true
    else
        echo 'numactl not installed'
    fi
} >&2

python3 "$BASE/knl_compact_patch.py" "$SRC" "$OUT_DIR/boggle_compact.cpp" >&2
echo 'Compiling generic baseline...' >&2
"$CXX" "${COMMON[@]}" -o "$OUT_DIR/boggle_generic" "$SRC"
# GCC 15 recognizes KNL at runtime but no longer accepts -march=knl.
# Crucially, GCC 15's -march=native ALSO FAILS when executed on KNL.
# Probe target options directly and never use native as a fallback.
if printf 'int main() {}\n' | "$CXX" -x c++ -march=knl -o "$OUT_DIR/knl_feature_probe" - >/dev/null 2>"$OUT_DIR/knl_feature_probe.log"; then
    TARGET=(-march=knl)
    echo 'Using -march=knl (KNL-specific ISA).' >&2
elif printf 'int main() {}\n' | "$CXX" -x c++ -march=broadwell -o "$OUT_DIR/knl_feature_probe" - >/dev/null 2>"$OUT_DIR/broadwell_feature_probe.log"; then
    TARGET=(-march=broadwell)
    echo 'KNL removed from this compiler; using -march=broadwell (no KNL AVX-512).' >&2
else
    echo 'ERROR: compiler accepts neither -march=knl nor -march=broadwell.' >&2
    exit 1
fi
printf 'Build compiler: %s; targeted flags: %s\n' "$CXX" "${TARGET[*]}" >&2
"$CXX" "${COMMON[@]}" "${TARGET[@]}" -o "$OUT_DIR/boggle_knl" "$SRC"
"$CXX" "${COMMON[@]}" "${TARGET[@]}" -DBOGGLE_COMPACT_WORKERS -o "$OUT_DIR/boggle_knl_compact" "$OUT_DIR/boggle_compact.cpp"

printf '\nTesting compact mode with existing independent reference suite...\n' >&2
python3 tests/test_boggle.py "$OUT_DIR/boggle_knl_compact" >&2

# Wrap test covers 65,536 boards in a single worker; the stamp must reset.
printf '\nTesting 16-bit epoch rollover and exact-output equality...\n' >&2
"$OUT_DIR/boggle_knl" "$DICE" "$DICT" --sims 65540 --threads 1 --seed "$SEED" --csv "$OUT_DIR/correct.csv" > "$OUT_DIR/correct.txt" 2>/dev/null
"$OUT_DIR/boggle_knl_compact" "$DICE" "$DICT" --sims 65540 --threads 1 --seed "$SEED" --csv "$OUT_DIR/compact.csv" > "$OUT_DIR/compact.txt" 2>/dev/null
cmp "$OUT_DIR/correct.csv" "$OUT_DIR/compact.csv"
cmp "$OUT_DIR/correct.txt" "$OUT_DIR/compact.txt"
echo 'PASS: epoch rollover and outputs are identical.' >&2

printf '\nBenchmark data (one run per configuration; repeat to assess variability):\n' >&2
printf 'variant,threads,seconds,boards_per_second\n'
# Test 1, 2, 3 and 4 hardware threads per core plus the prior 256-thread
# configuration. On a 68-core KNL 7250 this is 68/136/204/272 threads.
PHYSICAL_CORES=$(lscpu -p=core,socket 2>/dev/null | awk -F, '!/^#/ {print $1 ":" $2}' | sort -u | wc -l)
LOGICAL_CPUS=$(getconf _NPROCESSORS_ONLN)
if [[ -z "$PHYSICAL_CORES" || "$PHYSICAL_CORES" -lt 1 ]]; then PHYSICAL_CORES=68; fi
mapfile -t THREAD_COUNTS < <(printf '%s\n' "$PHYSICAL_CORES" "$((2*PHYSICAL_CORES))" "$((3*PHYSICAL_CORES))" 256 "$LOGICAL_CPUS" | awk -v max="$LOGICAL_CPUS" '$1>0 && $1<=max' | sort -nu)
printf 'Benchmarking worker counts: %s\n' "${THREAD_COUNTS[*]}" >&2
for nt in "${THREAD_COUNTS[@]}"; do
    for v in generic knl knl_compact; do
        BINARY="$OUT_DIR/boggle_$v"
        LOG="$OUT_DIR/${v}_${nt}.log"
        "$BINARY" "$DICE" "$DICT" --sims "$SIMS" --threads "$nt" --seed "$SEED" > /dev/null 2> "$LOG"
        python3 - "$v" "$nt" "$LOG" <<'PY'
import re, sys
v, n, path = sys.argv[1:]
s = open(path).read()
m = re.search(r'Simulated \d+ boards on \d+ worker\(s\) in ([0-9.eE+-]+) s \(([0-9.eE+-]+) boards/s\)', s)
if not m:
    raise SystemExit('Missing performance summary: ' + s)
print(f'{v},{n},{m[1]},{m[2]}', flush=True)
PY
    done
done
printf 'Benchmark logs in %s\n' "$OUT_DIR" >&2
