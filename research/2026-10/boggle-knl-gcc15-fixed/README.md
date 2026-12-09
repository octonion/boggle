# Xeon Phi / Knights Landing Boggle CPU experiment

**Experimental build only.** This package does not modify the GitHub repository.
It measures whether the current scalar implementation benefits from a KNL
compiler target and from smaller per-worker arrays. It does **not** attempt
explicit 512-bit SIMD trie traversal.

## Run

Extract the `boggle-knl` folder into the root of your current
`octonion/boggle` checkout and execute:

```sh
bash boggle-knl/knl_benchmark.sh boggle.cpp Boggle83.cub words.txt 10000000 42 \
  | tee knl-results.csv
```

It builds three variants in `./knl-benchmark/`:

1. `boggle_generic`: generic GCC -O3 code
2. `boggle_knl`: `-march=knl` when accepted, else `-march=broadwell`
3. `boggle_knl_compact`: the same selected KNL/Broadwell target plus 32-bit worker counts
   and 16-bit word-visit stamps, instead of 64-bit and 32-bit respectively.

The benchmark derives worker counts from the actual core and thread topology.
On a Xeon Phi **7250**, the worker counts are **68, 136, 204, 256, 272**. It runs the existing
independent Python regression suite on the compact variant, then checks
byte-for-byte frequency and report parity across a 65,540-board one-worker
run (including the 16-bit stamp-epoch wraparound). The script halts on any
failure. All benchmark run timings are simulation-only, excluding loading.

At 256 workers with 178,548 words, count+stamp payloads shrink from
548,499,456 bytes (523 MiB) to 274,249,728 bytes (262 MiB). The reduction
may help cache locality, but any throughput improvement must be measured.

The compact variant is permitted only when every worker processes at most
UINT32_MAX boards, since one word cannot occur more than once per board.
The input has a checked runtime limit, so overflowing 32-bit counters fails
before simulation rather than silently corrupting results.

## Additional hardware checks

```sh
lscpu | grep -E 'Model name|CPU\(s\)|Thread\(s\) per core|Core\(s\) per socket|NUMA'
numactl --hardware
cat /sys/devices/system/node/online
```

Your machine reports a **Xeon Phi 7250** with 68 cores, 272 hardware
threads, approximately **386,676 MB DDR4 on node 0** and **8,049 MB
addressable high-bandwidth memory on node 1**. The 7250 contains 16 GB
of MCDRAM in total; roughly 8 GB exposed as a NUMA node is consistent with
**hybrid mode** (typically the other 8 GB is used as a memory-side cache),
although that BIOS configuration should be verified independently.

KNL may run MCDRAM in cache, flat, or hybrid mode. `numactl --hardware` on your system already identifies an addressable
8 GB memory-only NUMA node (node 1). Compare, for example,

```sh
numactl --membind=1 ./knl-benchmark/boggle_knl_compact \
  Boggle83.cub words.txt --sims 10000000 --threads 256 --seed 42 >/dev/null
```

NUMA node 1 is strongly indicated to be the directly addressable MCDRAM portion
on this particular system: it has about 8 GB of memory and no CPUs. Check BIOS
for the exact MCDRAM configuration before making definitive mode claims.
MCDRAM placement can improve bandwidth but might hurt latency-sensitive random
access. Test both DDR4 and MCDRAM placements.

GCC <=14 supports `-march=knl` (GCC 14 warns about deprecation). GCC 15
removed explicit `knl` support. **On KNL, GCC 15 also rejects
`-march=native`**, so the fallback must be `-march=broadwell`. It is a
non-KNL fallback and does not enable KNL's distinctive AVX-512 instructions.

The script **automatically prefers `g++-14` when installed** (unless `CXX`
is supplied); otherwise it uses the default `g++` and the
`-march=broadwell` fallback. For true KNL code generation on Ubuntu:

```sh
sudo apt update && sudo apt install g++-14
CXX=g++-14 bash boggle-knl/knl_benchmark.sh \
    boggle.cpp Boggle83.cub words.txt 10000000 42 \
    | tee knl-results.csv
```

If GCC 14 cannot be installed, the fixed script can run with GCC 15:

```sh
CXX=g++-15 bash boggle-knl/knl_benchmark.sh \
    boggle.cpp Boggle83.cub words.txt 10000000 42 \
    | tee knl-results.csv
```

The script prints diagnostics to stderr so `knl-results.csv` contains only
CSV. It never falls back to `-march=native` on a KNL machine. The `knl`
instruction target provides AVX-512F/CD/ER/PF but not AVX-512BW/DQ/VL.
This workload's scalar DFS may not auto-vectorize, so direct target selection
alone can yield only modest changes.
