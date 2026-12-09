#!/usr/bin/env python3
"""Exact 4x4 factorial second moment and Bonferroni bounds for short words.

Brute-force compatible PAIRS of self-avoiding spelling paths, then group by
required tile multisets and apply exact dice-assignment probabilities.
Practical for 3 or 4 tiles; longer words have many more path pairs.
"""
import argparse
from collections import Counter, defaultdict
from fractions import Fraction
from itertools import combinations
from math import perm
from pathlib import Path
from exact_first_moment import tile_word, first_moment, walk_counts


def paths(side, length):
    m = side * side
    neighbors = [[j for j in range(m) if i != j and
                  max(abs(i//side-j//side), abs(i%side-j%side)) == 1]
                 for i in range(m)]
    result = [(i,) for i in range(m)]
    for _ in range(1, length):
        result = [p+(j,) for p in result for j in neighbors[p[-1]] if j not in p]
    return result


def fixed_specification_probability(characters, dice):
    m, k = len(dice), len(characters)
    dp = {0: 1}
    for c in characters:
        nxt = defaultdict(int)
        for used, v in dp.items():
            for die, faces in enumerate(dice):
                if not used & (1 << die) and (a := faces.count(c)):
                    nxt[used | (1 << die)] += v * a
        dp = nxt
    return Fraction(sum(dp.values()), perm(m, k)*6**k)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('dice', type=Path)
    p.add_argument('word')
    args = p.parse_args()
    dice = args.dice.read_text().split()
    side = int(len(dice)**.5)
    if side*side != len(dice):raise ValueError('Dice file not square')
    tiles = tile_word(args.word)
    if len(tiles) > 4:raise ValueError('Use <=4 physical tiles for tractability')
    paths_for_word = paths(side, len(tiles))
    pairs = Counter()
    for p1, p2 in combinations(paths_for_word, 2):
        locations = dict(zip(p1, tiles))
        for cell, char in zip(p2, tiles):
            if cell in locations and locations[cell] != char:
                break
            locations[cell] = char
        else:
            pairs[''.join(sorted(locations.values()))] += 1
    moment2 = sum((v*fixed_specification_probability(letters, dice)
                  for letters, v in pairs.items()), Fraction(0))
    moment1 = first_moment(args.word, dice, walk_counts(side))
    lower = max(Fraction(0), moment1 - moment2)
    print('word',args.word,'paths',len(paths_for_word), 'compatible path pairs',sum(pairs.values()))
    print('exact E[X]',moment1,float(moment1))
    print('exact E[binom(X,2)]',moment2,float(moment2))
    print('Bonferroni lower',lower,float(lower))
    print('Bonferroni upper',moment1,float(moment1))

if __name__ == '__main__':
    main()
