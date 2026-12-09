#!/usr/bin/env python3
"""Independent verifier for the 120-case 4x4 Boggle geometry certificate.

Each row is checked by direct inspection, no enumeration or solver required.
A: paths differ at the listed index (same letters can occupy both squares).
S: paths use same 15 cells, differ by swapping the two listed indices.
"""
from pathlib import Path
import sys

file = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).with_name('geometry_certificate.tsv')
seen_a, seen_s = set(), set()
for raw in file.read_text().splitlines():
    if not raw or raw.startswith('#'):
        continue
    op, si, sj, s1, s2 = raw.split('\t')
    i = int(si)
    j = int(sj) if sj != '-' else None
    p = [int(c, 16) for c in s1]
    q = [int(c, 16) for c in s2]
    assert len(p) == len(q) == 15
    assert len(set(p)) == len(set(q)) == 15
    for path in (p, q):
        assert all(0 <= x < 16 for x in path)
        assert all(max(abs(a//4-b//4), abs(a%4-b%4)) == 1
                   for a, b in zip(path, path[1:]))
    diffs = [k for k in range(15) if p[k] != q[k]]
    if op == 'A':
        assert sj == '-' and 0 <= i < 15
        assert diffs == [i]
        seen_a.add(i)
    elif op == 'S':
        assert j is not None and 0 <= i < j < 15
        assert diffs == [i, j]
        assert set(p) == set(q)
        assert (p[i], p[j]) == (q[j], q[i])
        seen_s.add((i, j))
    else:
        raise AssertionError(op)
assert seen_a == set(range(15))
assert seen_s == {(i, j) for i in range(15) for j in range(i + 1, 15)}
print(f'PASS: {len(seen_a)} single-coordinate and {len(seen_s)} swap witnesses, '
      'all paths legal, no repeated cells')
