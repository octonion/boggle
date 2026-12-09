#!/usr/bin/env python3
"""Exact E[# of Boggle spelling paths] for a word on a square board.

Counts self-avoiding king-graph paths by subset DP, and favorable distinct
physical die assignments by subset DP. Python integers yield exact rational
probabilities. Intended for small boards (4x4); 5x5 paths may need much more RAM.
"""
import argparse
from collections import defaultdict
from fractions import Fraction
from math import perm
from pathlib import Path


def walk_counts(side):
    m = side * side
    neighbors = []
    for i in range(m):
        r, c = divmod(i, side)
        neighbors.append([j for j in range(m) if j != i
                          and max(abs(r - j // side), abs(c - j % side)) == 1])
    states = {(1 << i, i): 1 for i in range(m)}
    result = [0, m]
    for k in range(1, m):
        nxt = defaultdict(int)
        for (mask, last), count in states.items():
            for j in neighbors[last]:
                if not (mask >> j) & 1:
                    nxt[(mask | (1 << j), j)] += count
        result.append(sum(nxt.values()))
        states = nxt
    return result


def tile_word(word):
    word = word.lower()
    result = []
    i = 0
    while i < len(word):
        c = word[i]
        if not ('a' <= c <= 'z'):
            raise ValueError('Only lowercase ASCII letters are accepted')
        if c == 'q':
            if i + 1 >= len(word) or word[i + 1] != 'u':
                raise ValueError('q must be followed by u (the Qu cube)')
            i += 1
        result.append(c)
        i += 1
    return ''.join(result)


def first_moment(word, dice, path_counts):
    w = tile_word(word)
    m, k = len(dice), len(w)
    if k > m:
        return Fraction(0)
    states = {0: 1}
    for c in w:
        nxt = defaultdict(int)
        for mask, value in states.items():
            for j, d in enumerate(dice):
                face_count = d.count(c)
                if not (mask >> j) & 1 and face_count:
                    nxt[mask | (1 << j)] += value * face_count
        states = nxt
    favorable = sum(states.values())
    return Fraction(path_counts[k] * favorable, perm(m, k) * 6 ** k)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('dice', type=Path, help='one six-character die per line')
    parser.add_argument('words', nargs='+', help='words to analyze')
    args = parser.parse_args()
    dice = args.dice.read_text().split()
    m = len(dice)
    side = int(m ** .5)
    if side * side != m:
        raise ValueError(f'Not a square number of dice: {m}')
    if m > 16:
        raise ValueError('Current exact path DP designed for at most 16 dice')
    counts = walk_counts(side)
    print('Exact ordered self-avoiding paths by length:', counts[1:])
    for word in args.words:
        e = first_moment(word, dice, counts)
        print(f'{word:24s} E[X]={float(e):.12g}, '
              f'expected paths per 100 million boards={float(e)*1e8:.8g}, '
              f'exact={e}')


if __name__ == '__main__':
    main()
