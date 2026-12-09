# Batch exact Boggle path expectations

`batch_first_moments.cpp` computes **exact rational expected numbers of spelling paths** for every eligible word in a word list.  This is not (in general) the probability that the word is found at least once.  It is, however, an exact upper bound on that probability, and the starting point for importance sampling:

\[
\lambda_w=\mathbb E[X_w],\qquad
\Pr(X_w>0)=\lambda_w\mathbb E_Q[1/X_w].
\]

The calculation uses a multivariate generating function, a small sparse coefficient DP, and caching by the multiset of **physical tile letters**.  It uses 128-bit integer arithmetic for exact reduced rational output, and no third-party libraries.  The 4x4 self-avoiding path counts are hardcoded after independent verification by `exact_first_moment.py`.

## Compiling and running against the original dictionary

```sh
g++ -std=c++17 -O3 batch_first_moments.cpp -o batch_first_moments
./batch_first_moments /path/to/boggle/words.txt Boggle83.cub boggle83_exact.csv
./batch_first_moments /path/to/boggle/words.txt Boggle92.cub boggle92_exact.csv
```

The output CSV has:

- `word`: dictionary spelling.
- `tiles`: physical tile count (`qu` is one tile).
- `expected_paths`: decimal approximation of \(\mathbb E[X_w]\).
- `occurrence_upper_bound`: \(\min(1,\mathbb E[X_w])\), rigorous.
- `exact_numerator`, `exact_denominator`: reduced positive integers giving the **exact** value of \(\mathbb E[X_w]\).

A zero expected path count proves the word is **impossible** on that dice set, not merely absent from a finite simulation. The program excludes entries that fail the standard three-physical-tile requirement or lack a valid `qu` spelling.

## Validation and speed

The earlier Python exact first-moment solver was independently compared with the batch C++ outputs for 26 words (including long rare words): all exact fractions agreed. A separate CMU-derived English word list of 117,389 entries produced 116,986 eligible outputs, of which 583 were impossible under the 1983 dice and 6,094 under the 1992 dice. The 1983 run took **12.3 s** and the 1992 run **9.8 s** in a restricted 4-CPU container. Those are **not** the counts for the repository's TWL06 dictionary.

These timings are for the exact first moment, **not** for conditional importance sampling on every word. The latter must be budgeted separately and is best targeted toward words with rare appearances in conventional Monte Carlo.

## Scope and caveats

The 4x4 dice are ready to use immediately. For 5x5, the program requires an independently verified exact ordered self-avoiding path count \(S_5(k)\) for each tile length \(k\), which is a separate, more expensive finite computation. Supply it with `--path-counts FILE` (pairs `k count`), but do not interpret zeros for missing entries as impossibility. The 5x5 exact path counts are **not** supplied by this package. For 5x5, if computed path counts or products exceed 128 bits, the program should be upgraded to arbitrary-precision integer arithmetic before use. 

The conditional importance sampler in `conditional_sampler.py` supports targeted 4x4 words and can estimate occurrence probabilities using the exact moments calculated above. It is currently a single-word Python prototype, **not** a production all-words estimator. For a complete frequency table, use ordinary Monte Carlo for common words and conditional sampling for the rare tail.
