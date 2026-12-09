# One billion Boggle simulations per minute: exploratory CPU experiment

This is an experimental standalone harness, **not an update to octonion/boggle**.
It extracts the current implicit-child, neighborhood-mask DFS strategy into a
common 4x4 benchmark harness and compares it with a different algorithm.
Neither the absolute throughput nor the relative results are a Ryzen 5950X measurement.

## Alternative tested

For each trie prefix, propagate the set of possible final squares in one
16-bit set rather than enumerating each complete path. This relaxes the
no-reused-square rule. Words with all distinct tile letters need no further
check; a terminal word with repeated tile letters receives a separate exact
self-avoiding-path existence test. A board-wide multiplicity filter prunes
prefixes requiring more copies of a letter than occur on the board.
This relaxation has no false negatives, and exact terminal checks remove
its false positives.

## Environment and workload

- Virtualized Intel Xeon Platinum 8370C; GCC 14.2.
- `-std=c++17 -O3 -pthread -march=znver3` on both modes; executed on Intel,
  not a Zen 3 CPU.
- One worker, 100,000 4x4 Boggle83 boards per trial, seed 42.
- CMU-derived test dictionary: 117,389 input strings, **117,087 accepted
  words**, 278,244 trie nodes. This is **not the repository's TWL06 file**.
- Three interleaved trials, raw timings in `measurements.json`.

| Mode | Median seconds |
|---|---:|
| Current-style DFS kernel | 1.569870 |
| Endpoint relaxation plus exact terminal validation | 2.382200 |
| Board generation/preprocessing only, with checksum | 0.0152821 |

The endpoint-relaxation prototype was about 1.52 times as slow.
One trial experienced substantial host variation; this is a screening
experiment, not a controlled workstation performance claim. Full word-count
outputs matched in every search-mode comparison, plus 10,000 seed-42 boards
and 20,000 boards with seed 12345.

Generation-only timing is an isolated loop, not additive wall-time profiling:
the optimizer, caches, and instruction scheduling differ when search is
removed. Its small cost in this harness suggests that RNG tuning is not a
credible source of a 4.5-fold end-to-end gain, but does not establish its exact
fraction in the production 5950X run.

## Reproduce

Provide a lowercase dictionary, then:

```sh
g++ -std=c++17 -O3 -pthread -march=znver3 kernels.cpp -o kernels
./kernels DICTIONARY dfs 100000 42 > reference.csv
./kernels DICTIONARY relaxed 100000 42 > alternative.csv
cmp reference.csv alternative.csv
```

`bench.py` expects the locally created `cmu_words.txt`; that third-party word
list is not included in the source archive. The prototype supports only the
4x4 Boggle83 dice set and is intended for algorithm screening, not production.
No GPU benchmark was possible in this container; no CUDA speed claim is made.
