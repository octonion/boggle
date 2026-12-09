#!/usr/bin/env python3
"""Generate an experimental compact-state Boggle C++ source.

Reads the current octonion/boggle boggle.cpp and writes a separate copy.
Does NOT change the original. Uses a compile-time switch so the same
copy can be compiled in standard mode for comparison.
"""
import argparse
from pathlib import Path

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('source', type=Path)
p.add_argument('destination', type=Path)
a = p.parse_args()
if a.source.resolve() == a.destination.resolve():
    p.error('destination must differ from source')
s = a.source.read_text()

old = '''struct alignas(64) Worker {
    std::vector<uint64_t> counts;
    std::vector<uint32_t> seen;
    uint32_t epoch = 0;'''
new = '''struct alignas(64) Worker {
#ifdef BOGGLE_COMPACT_WORKERS
    // Validated only when every worker processes <= UINT32_MAX boards.
    using CountType = uint32_t;
    using StampType = uint16_t;
#else
    using CountType = uint64_t;
    using StampType = uint32_t;
#endif
    std::vector<CountType> counts;
    std::vector<StampType> seen;
    StampType epoch = 0;'''
if s.count(old) != 1:
    raise SystemExit('Unsupported source: Worker definition not found exactly once')
s = s.replace(old, new)

old = '''        std::vector<Worker> workers;
        workers.reserve(workers_count);'''
new = '''#ifdef BOGGLE_COMPACT_WORKERS
        // A word can occur at most once on each board, so its per-worker
        // count cannot exceed the number of boards assigned to that worker.
        // Check before allocation; never allow silent uint32_t overflow.
        if (opt.simulations / workers_count +
                (opt.simulations % workers_count != 0) >
            std::numeric_limits<uint32_t>::max())
            throw std::runtime_error("Compact counters require at most UINT32_MAX boards per worker; rebuild without BOGGLE_COMPACT_WORKERS");
#endif
        std::vector<Worker> workers;
        workers.reserve(workers_count);'''
if s.count(old) != 1:
    raise SystemExit('Unsupported source: workers allocation not found exactly once')
s = s.replace(old, new)

# Automatic wrap handling exists already: if (++epoch == 0) fill(seen, 0).
if s.count('if (++epoch == 0)') != 1:
    raise SystemExit('Unsupported source: epoch wrap handling not found')

# Retain existing source formatting and other algorithm semantics.
a.destination.parent.mkdir(parents=True, exist_ok=True)
a.destination.write_text(s)
print(f'Wrote {a.destination}; {len(s)} bytes. Original unchanged.')
