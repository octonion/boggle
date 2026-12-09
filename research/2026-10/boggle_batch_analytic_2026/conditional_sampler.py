#!/usr/bin/env python3
"""Exact-weight conditional importance sampler for one 4x4 Boggle word.

Select a uniformly random spelling path, then sample its distinct physical
assigned dice with exact integer weights from a suffix DP.  Fill unused cells
with a uniform permutation of remaining dice and independently drawn faces.
The resulting board law Q(B) = P(B)*X_w(B)/E[X_w].

Estimator p = E[X_w] * mean_Q(1/X_w).  The Monte Carlo sampler is *conditional*;
the analytic first moment is exact (Fractions).
"""
import argparse
from collections import Counter
from functools import lru_cache
from pathlib import Path
import math
import random
import statistics
from exact_first_moment import first_moment, tile_word, walk_counts

SIDE = 4
M = 16
ADJ = [[j for j in range(M) if i != j and
        max(abs(i//SIDE-j//SIDE), abs(i%SIDE-j%SIDE)) == 1]
       for i in range(M)]


@lru_cache(maxsize=None)
def extensions(pos, mask, remain):
    if remain == 0:
        return 1
    return sum(extensions(nxt, mask | (1 << nxt), remain-1)
               for nxt in ADJ[pos] if not mask & (1 << nxt))


def sample_path(k, rng):
    def choose(weighted):
        total = sum(w for _, w in weighted)
        val = rng.randrange(total)
        for item, weight in weighted:
            if val < weight:
                return item
            val -= weight
        raise AssertionError
    pos = choose([(i, extensions(i, 1 << i, k-1)) for i in range(M)])
    path = [pos]
    used = 1 << pos
    while len(path) < k:
        remaining = k-len(path)-1
        nxt = choose([(j, extensions(j, used | 1 << j, remaining))
                      for j in ADJ[pos] if not used & (1 << j)])
        path.append(nxt)
        used |= 1 << nxt
        pos = nxt
    return path


@lru_cache(maxsize=None)
def suffix(word, dice, i, used):
    if i == len(word):
        return 1
    return sum(dice[j].count(word[i]) * suffix(word, dice, i+1, used | (1 << j))
               for j in range(M) if not used & (1 << j) and word[i] in dice[j])


def sample_conditional_board(word, dice, rng):
    k = len(word)
    def choose(weighted):
        total = sum(w for _, w in weighted)
        assert total > 0
        val = rng.randrange(total)
        for item, weight in weighted:
            if val < weight:
                return item
            val -= weight
        raise AssertionError

    path = sample_path(k, rng)
    used_dice = 0
    board = ['?'] * M
    for i, sq in enumerate(path):
        die = choose([(j, dice[j].count(word[i]) * suffix(word, dice, i+1, used_dice | (1 << j)))
                      for j in range(M) if not used_dice & (1 << j) and word[i] in dice[j]])
        used_dice |= 1 << die
        board[sq] = word[i]
    remaining = [j for j in range(M) if not used_dice & (1 << j)]
    rng.shuffle(remaining)
    for sq in range(M):
        if board[sq] == '?':
            board[sq] = rng.choice(dice[remaining.pop()])
    return board


def count_occurrences(board, word):
    k = len(word)
    def rec(pos, i, used):
        if i == k:
            return 1
        return sum(rec(j, i+1, used | (1 << j)) for j in ADJ[pos]
                   if not used & (1 << j) and board[j] == word[i])
    return sum(rec(i, 1, 1 << i) for i in range(M) if board[i] == word[0])


def main():
    p = argparse.ArgumentParser()
    p.add_argument('dice', type=Path)
    p.add_argument('word')
    p.add_argument('--samples', type=int, default=2000)
    p.add_argument('--seed', type=int, default=42)
    args = p.parse_args()
    dice = tuple(args.dice.read_text().split())
    if len(dice) != M:raise ValueError('This prototype supports 4x4 only')
    word = tile_word(args.word)
    if len(word)<3 or len(word)>16:raise ValueError('Need 3..16 tiles')
    rng = random.Random(args.seed)
    exact = first_moment(args.word, dice, walk_counts(SIDE))
    if not exact:raise ValueError('Word impossible on these dice')
    corrections=[]
    hist=Counter()
    for i in range(args.samples):
        board = sample_conditional_board(word, dice, rng)
        count = count_occurrences(board, word)
        assert count >= 1
        corrections.append(1/count)
        hist[count]+=1
    mean=statistics.fmean(corrections)
    stderror=statistics.stdev(corrections)/math.sqrt(args.samples) if args.samples>1 else float('nan')
    print('word',args.word,'physical tiles',len(word),'samples',args.samples)
    print('exact E[X]',str(exact),'=',float(exact))
    print('conditional E_Q[1/X]',mean,'MC standard error',stderror)
    print('estimated P(X >= 1)',float(exact)*mean,'MC standard error',float(exact)*stderror)
    print('conditional path multiplicities',sorted(hist.items()))

if __name__ == '__main__':
    main()
