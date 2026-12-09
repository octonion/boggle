# Exact leaf-pruning experiment and GPU resource diagnostics

This is based on the attached `boggle_cuda(2).cu`, not the older
one-thread-per-board prototype. No repository files are changed by the script.
The experiment preserves the dice sampling, seed/index mapping, per-board
word deduplication, output ordering, and 64-bit word counts.

## Changes

1. `BOGGLE_SKIP_LEAVES=1`: report a terminal, then avoid pushing a child with
   an empty outgoing-letter mask. Prefix words with children still extend.
2. `BOGGLE_SKIP_LEAVES=0`: control variant using the original traversal policy.
3. `BOGGLE_BLOCK_SIZE`: compile-time thread count (default 128).
4. Diagnostics: registers/thread, compiler local bytes/thread, static/dynamic
   shared bytes/block, and predicted resident blocks/warps per SM from CUDA's
   occupancy API. These are resource limits, NOT measured achieved occupancy.

No improvement in throughput is claimed. The added branch and child-mask load
could cost more than the skipped work. Measure the variants independently.
The control has the same algorithm as the attachment; it is not asserted to
have identical machine code, because terminal reporting has moved ahead of
stack writes in both variants.

## Run from the main CPU repository directory

The script requires its sibling source file and includes `boggle.cpp` from
its current working directory. It uses temporary binaries and CSVs, removing
them on exit.

```sh
bash /path/to/boggle-cuda-literature-probe/run_gpu_probe.sh \
    ./boggle Boggle83.cub words.txt 10000000
```

This compiles the control and leaf-skipping variants with identical options,
compares both against the CPU on 3,000 boards, and interleaves three 10M-board
runs per variant. Timings include generation, search and frequency increments
in the kernel, but exclude allocation, initialization and host transfers.

To investigate block size separately, compile the source with
`-DBOGGLE_BLOCK_SIZE=96` or `64`, keeping `BOGGLE_SKIP_LEAVES` fixed.
Do not assume a smaller block improves throughput: the shared-memory limit
remains, and fewer warps per block can reduce latency hiding.

## Validation performed here

No CUDA Toolkit or CUDA device was available, so the source was NOT compiled
with nvcc and no GPU throughput or concurrent-kernel correctness is claimed.

The original and modified kernel search bodies were extracted and executed in
single-thread host emulation. Both matched an independent recursive oracle on
1,200 boards: two synthetic dice distributions, each on 4x4 and 5x5 boards,
three seeds (0, 42 and UINT64_MAX), 100 boards per case, and 1,349 accepted
synthetic dictionary words. Tests cover repeated letters, Qu, prefix words,
and terminal leaves. A 300-board 5x5 subset also passed host AddressSanitizer
and UndefinedBehaviorSanitizer with leak detection disabled.

Host emulation checks search logic, NOT CUDA synchronization, atomics,
compiler register allocation, or speed. The script's real-GPU comparison
must pass before interpreting its performance results.
