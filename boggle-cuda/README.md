# Experimental CUDA Boggle frequency simulator

The October CUDA prototype performs exact once-per-board word counting with persistent GPU workers. During recovery, the host oracle passed all six test groups. On an RTX 3090, the full per-word CSV and ranked output matched the CPU implementation for 3,000 Boggle83 boards and 1,000 Big boards, with seed 42 and minimum lengths 3 and 4 respectively. These runs check correctness. The following throughput commands describe separate experiments.

## Build on your RTX 3090 machine

From this directory, with the NVIDIA CUDA Toolkit installed:

```bash
nvcc --version
make                     # defaults to -arch=sm_86 for RTX 3090
```

Equivalent direct build:

```bash
nvcc -O3 -std=c++17 -arch=sm_86 -o boggle_gpu boggle_gpu.cu
```

The machine's NVIDIA driver alone does not include `nvcc`; the CUDA Toolkit
provides it. No Boost library is needed.

## First check exact correctness

With the regular CPU binary, dictionary and dice in your `~/github/boggle`
repository (adjust paths if necessary):

```bash
./compare_gpu.sh ../boggle ./boggle_gpu ../Boggle83.cub ../words.txt 3000 42 3
./compare_gpu.sh ../boggle ./boggle_gpu ../Big.cub ../words.txt 1000 42 4
```

If you copy this directory *inside* the Boggle repository, `../boggle` points
to the existing CPU executable. The script runs both executables with identical
seeds, compares the **entire CSV**, and compares the ranked stdout. It fails on
any mismatch. Start with small runs before attempting a speed benchmark.

## First throughput experiment

```bash
./boggle_gpu ../Boggle83.cub ../words.txt --sims 100000 \
    --workers 2048 --shards 128 --rounds 16 --seed 42 > /dev/null

./boggle_gpu ../Boggle83.cub ../words.txt --sims 1000000 \
    --workers 8192 --shards 256 --rounds 32 --seed 42 > /dev/null
```

Compare the second run with approximately **3.7 million boards/s** from the
current 5950X CPU version. To reach **one billion per minute with CPU + GPU**,
the GPU needs approximately **13 million additional boards/s**, assuming CPU
throughput is unaffected when both run simultaneously. That is a goal, **not an
estimate of this prototype's actual speed**.

If the prototype works correctly, benchmark 2048, 4096, 8192 and 16384
persistent GPU workers, and 64, 128, 256 counter shards. Try `--rounds 8`
if the display GPU reports a kernel timeout.  `--workers` controls the number
of GPU threads owning independent epoch arrays, not the number of simulated
boards. A worker processes indices `worker + round * workers`.

The program prints the GPU's name, an estimated device-memory allocation,
and **GPU-event time for searching plus counter reduction**, which excludes
host loading, GPU allocation and initialization, and output. Use `/usr/bin/time`
to measure elapsed program time including those costs. Each reported board is
fully searched; no length cutoff or sample multiplication is used.

## Implementation

- One persistent CUDA thread processes a series of boards. CUDA threads are
  free to finish at different times. Global board indices and exact PCG32
  generation match the CPU simulator, independent of GPU worker count.
- The same 12-byte, breadth-first, implicit-edge trie and two-letter prefix
  table are copied to device memory.
- The device DFS uses an **explicit fixed stack**, not recursive CUDA calls.
- Each GPU thread owns a dense array of 16-bit word-visit stamps; these
  suppress duplicate paths exactly. On wraparound the thread clears its own
  stamp array before proceeding.
- Word counts use 64-bit atomic additions into configurable independent
  **shards**, followed by a GPU reduction. This avoids a single heavily
  contended global count array, but is still a potential performance bottleneck.
- Both 4x4 and 5x5 layouts and written `--min-length` are supported, as well as
  `--csv FILE` and `--top N` in the same format as the CPU program.

This initial implementation intentionally prioritizes **testable exactness**
over speed. The main concerns are local-memory traffic from the explicit DFS
stack, irregular GPU branch divergence, and random-access memory for the
worker's per-word visit stamps. Any of these could make it slower than the CPU.
The next algorithmic experiment, if needed, is assigning one warp to a board
with a cooperative compact per-board deduplication table, or batching searches
by prefix.

## Host-only validation (no GPU required)

```bash
make check-host
./boggle_hostcheck ../Boggle83.cub ../words.txt \
    --seed 42 --dump-board 0
```

The host validation runs the **same C++ DFS used by the GPU kernel**, but on
CPU, and compares results against a separate Python path-existence oracle.
This does not establish that CUDA compilation or GPU execution works; those
remain part of the first workstation tests.
