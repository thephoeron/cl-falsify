# Evidence

Verdicts, the evidence behind them, and the statistics they use.

A test's trials are observations. Its **verdict** says what they support,
in Popper's terms:

| Verdict | Meaning |
|---|---|
| `:falsified` | A failing trial failed **the same way** again when replayed from its seed: a reproducible counterexample |
| `:flaky` | Trials failed, but the replay passed or failed differently: something the seed doesn't control decides the outcome |
| `:inconclusive` | No trial failed, but too few ran for the evidence the test asked for (`:max-failure-rate` at `:confidence`) |
| `:corroborated` | No trial failed. Never "proven": the evidence gives an upper bound on the failure rate |

A test that didn't run (skipped, pending, an experiment whose
`:before-experiment` hook failed, or a test that left the run by a
non-local exit) has no verdict.

**How a verdict is reached.**

- **Replays.** After a test's trials, `run` replays the first failing trial
  at each failing design point (a plain test has one point), once, with
  the same seed and factors. The replay isn't added to the trials or the
  log. It runs before the `:after-experiment` hook, so the experiment's
  setup is still in place.
- **"The same way"** means the same status, plus the same condition type
  and message for an error, or the same failed predictions (kind and form)
  for a failure. This follows Zeller's *Debugging Book*. A trial read back
  from a log has no predictions, so for it only the status counts. A
  message that prints an object's address will differ between runs, and
  the test will then be called flaky. Step 6 makes the match configurable.
- **Without replays** (`run`'s `:replay nil`, or `:debug t`, where errors
  go to the debugger), a point whose every trial failed counts as
  falsified, and one with some passing trials as flaky.
- **Inconclusive** needs a requirement. With `:evidence (:max-failure-rate
  r)`, a test with no failures stays inconclusive until enough trials ran
  for the exact upper bound on its failure rate to be at most R, which
  takes `(trials-needed r)` trials. Without one, a passing test is
  corroborated however few trials ran, and the report gives its bound.
- **Experiments.** Each design point gets its own verdict. The test is
  falsified if any point is, or else flaky if any point is. Each factor
  with listed levels (not a generator) is tested for an effect on the
  outcome with Fisher's exact test, and the p-values are Holm-adjusted
  across the factors. A table too big to do exactly is simulated (9,999
  random tables, seeded from the test's seed), and the report says so.

**Statistics.** The functions below are written from textbook definitions.
No code comes from CLASP, whose licence is non-commercial only, or from
the libraries derived from it. Where CL makes it cheap they are exact:
Fisher's exact test, exact permutation tests, the bounds' decisions and
Holm's correction work in rationals, so their p-values have no rounding
error.

The examples on this page use:

```lisp
(defpackage #:example (:use #:cl #:cl-falsify))
(in-package #:example)

(defvar *calls* 0)
(defsuite verdict-demo)
(deftest below-95 (:suite verdict-demo :trials 100 :claim "every draw is below 95")
  (with-factors ((n (integers 0 99)))
    (expect (< n 95))))
(deftest third-call (:suite verdict-demo :trials 10 :claim "never fails")
  (expect (/= 3 (incf *calls*))))           ; fails on the third call, whatever the seed
(deftest few (:suite verdict-demo :trials 10 :evidence (:max-failure-rate 1/20))
  (expect t))
(deftest enough (:suite verdict-demo :trials 59 :evidence (:max-failure-rate 1/20))
  (expect t))
```

```lisp
(run 'verdict-demo :seed 4)
```

```text
cl-falsify: 4 tests, 179 trials: 2 passed, 2 failed, 0 errored, 0 exited, 0 skipped, 0 pending; seed 4; 0.072 s
Verdicts: 1 falsified, 1 flaky, 1 inconclusive, 1 corroborated
Falsified:
  BELOW-95    every draw is below 95
    8 of 100 trials failed; first in trial 3, seed 3779376308500488308, with N = 99
    (< N 95), with arguments 99 95
    replayed from its seed: failed the same way
Flaky:
  THIRD-CALL  never fails
    1 of 10 trials failed; first in trial 2, seed 14791718074453609028
    (/= 3 (INCF *CALLS*)), with arguments 3 3
    failure rate 10% (95% interval 1.8% to 40%)
    replayed from its seed: passed
Inconclusive:
  FEW
    0 of 10 trials failed: failure rate at most 26% (95% bound), not 5.0%; 49 more trials needed
=> #<REPORT 4 tests: 2 passed, 2 failed>
```

---

## Verdicts

### result-verdict, result-evidence

**Kind:** functions. **Syntax:** `(result-verdict result)`, `(result-evidence result)`

`result-verdict` returns the result's verdict (one of the four above), or
NIL if no trial ran. `result-evidence` returns its `evidence`, or NIL.

```lisp
(mapcar #'result-verdict (report-results *last-report*))
=> (:FALSIFIED :FLAKY :INCONCLUSIVE :CORROBORATED)
```

### report-verdict-counts, report-verdict-results

**Kind:** functions.

- `(report-verdict-counts report)`: a plist of the number of results with
  each verdict, in the order `:falsified :flaky :inconclusive :corroborated`.
- `(report-verdict-results report verdict)`: the results with VERDICT, in
  run order. **Signals** `invalid-argument` for anything but the four
  verdicts.

```lisp
(report-verdict-counts *last-report*)
=> (:FALSIFIED 1 :FLAKY 1 :INCONCLUSIVE 1 :CORROBORATED 1)
```

### The :evidence option, and run's :evidence and :replay

`deftest` and `defexperiment` take `:evidence`, a plist that isn't
evaluated: `:confidence` (a real strictly between 0 and 1; by default
`*confidence*`) and `:max-failure-rate` (likewise). `run` takes the same
plist as `:evidence`, for tests that don't give their own, and `:replay`
(by default true). `test-evidence` returns a test's plist. A bad plist
**signals** `invalid-argument`, from the macros at macroexpansion and from
`run` when it is called.

```lisp
(let ((*last-report* *last-report*))   ; keep VERDICT-DEMO's report for the examples below
  (list (result-verdict (first (report-results
                                (run 'enough :evidence '(:max-failure-rate 1/1000) :print nil))))
        (test-evidence (find-test 'enough))))
=> (:CORROBORATED (:MAX-FAILURE-RATE 1/20))      ; ENOUGH's own :EVIDENCE wins
```

---

## The evidence

### evidence, evidence-verdict, evidence-confidence, evidence-trials, evidence-failures, evidence-failure-rate, evidence-failure-rate-interval, evidence-upper-bound, evidence-max-failure-rate, evidence-trials-needed, evidence-replay, evidence-points, evidence-factor-effects

**Kind:** structure type and its readers. Lists are copied out.

| Reader | Value |
|---|---|
| `evidence-verdict` | The verdict |
| `evidence-confidence` | The confidence level used |
| `evidence-trials`, `evidence-failures` | Trials that ran (not skipped), and how many failed (`:failed`, `:errored` or `:exited`) |
| `evidence-failure-rate` | Failures over trials, a rational |
| `evidence-failure-rate-interval` | The Wilson interval on the failure rate: two values, the limits |
| `evidence-upper-bound` | The exact one-sided upper bound on the failure rate (`binomial-upper-bound`) |
| `evidence-max-failure-rate` | The rate asked for, or NIL |
| `evidence-trials-needed` | For `:inconclusive`: how many more failure-free trials would make it corroborated; otherwise NIL |
| `evidence-replay` | `(:outcome o :index i :seed s)` for the first failing point's replay, where O is `:reproduced`, `:not-reproduced`, `:different` or NIL (not replayed); NIL if nothing failed |
| `evidence-points` | Per design point: `(:factors alist :trials n :failures f :verdict v :replay o :index i :seed s)`, with the index and seed of its first failing trial |
| `evidence-factor-effects` | For an experiment, per factor with listed levels: `(:factor name :p-value p :method m :levels ((level trials failures) ...) :adjusted-p-value q)`, where M is `:exact` or `:sampled` |

```lisp
(let ((e (result-evidence (second (report-results *last-report*)))))   ; THIRD-CALL
  (list (evidence-verdict e) (evidence-trials e) (evidence-failures e) (evidence-failure-rate e)
        (multiple-value-list (evidence-failure-rate-interval e)) (evidence-upper-bound e)
        (evidence-replay e)))
=> (:FLAKY 10 1 1/10 (0.017876213095072896d0 0.40415002679523837d0) 0.3941633024365048d0
    (:OUTCOME :NOT-REPRODUCED :INDEX 2 :SEED 14791718074453609028))
```

For an experiment:

```lisp
(defexperiment sizes (:trials 5 :factors ((size from 1 to 4) (mode '(:a :b)))
                      :claim "every size works in every mode")
  (expect (< size 4)))
(run 'sizes :seed 2)
```

```text
cl-falsify: 1 test, 40 trials: 0 passed, 1 failed, 0 errored, 0 exited, 0 skipped, 0 pending; seed 2; 0.020 s
Verdicts: 1 falsified, 0 flaky, 0 inconclusive, 0 corroborated
Falsified:
  SIZES  every size works in every mode
    10 of 40 trials failed; first in trial 30, seed 12632606071703228780, with SIZE = 4, MODE = :A
    (< SIZE 4), with arguments 4 4
    at SIZE = 4, MODE = :A: 5 of 5 trials failed; falsified
    at SIZE = 4, MODE = :B: 5 of 5 trials failed; falsified
    factor SIZE: Fisher's exact p = 4.7e-9 (Holm-adjusted 9.4e-9)
    factor MODE: Fisher's exact p = 1 (Holm-adjusted 1)
    replayed from its seed: failed the same way
=> #<REPORT 1 test: 0 passed, 1 failed>
```

```lisp
(first (evidence-factor-effects (result-evidence (first (report-results *last-report*)))))
=> (:FACTOR SIZE :P-VALUE 1/211915132 :METHOD :EXACT :LEVELS ((1 10 0) (2 10 0) (3 10 0) (4 10 10))
    :ADJUSTED-P-VALUE 1/105957566)
```

1/211915132 is 4/C(40, 10): only the four tables with all ten failures in
one column are as improbable as the observed one.

---

## Statistics

### \*confidence\*

**Kind:** variable. **Default:** 95/100.

The confidence level used for intervals, bounds and verdicts when none is
given: a real strictly between 0 and 1.

```lisp
*confidence*
=> 19/20
(let ((*confidence* 99/100))
  (binomial-upper-bound 0 200))
=> 0.02276277904418933d0
```

### normal-quantile

**Kind:** function. **Syntax:** `(normal-quantile p)`

The standard normal quantile for P strictly between 0 and 1, as a double
float. Found by bisection on the Taylor series of the normal CDF, summed
exactly in rationals. It is accurate to about 1e-15 between the 1e-9 and 1
− 1e-9 quantiles; the limit is the rounding of sqrt(2π). **Signals**
`invalid-argument` for P outside (0, 1).

```lisp
(normal-quantile 39/40)
=> 1.9599639845400536d0      ; published: 1.959963984540054
```

### wilson-interval

**Kind:** function. **Syntax:** `(wilson-interval successes n &key (confidence *confidence*))`

Wilson's score interval (JASA 22, 1927) for the proportion SUCCESSES/N,
two-sided at CONFIDENCE. This is Newcombe's method 3 (Stat. Med. 17,
1998). Returns the lower and upper limits as double floats; with 0 or N
successes, that limit is exactly 0 or 1. **Signals** `invalid-argument`
unless N is a positive integer, SUCCESSES an integer from 0 to N, and
CONFIDENCE strictly between 0 and 1.

```lisp
(wilson-interval 81 263)
=> 0.2552885198782743d0, 0.3662095769828001d0     ; Newcombe's Table I: 0.2553, 0.3662
```

A self-test checks all four of Newcombe's Table I examples.

### binomial-upper-bound

**Kind:** function. **Syntax:** `(binomial-upper-bound successes n &key (confidence *confidence*))`

The exact (Clopper–Pearson, Biometrika 26, 1934) one-sided upper
confidence bound on a proportion: the largest P for which SUCCESSES or
fewer in N trials still has probability at least 1 − CONFIDENCE. It is a
double float, rounded up so it never understates the bound. It is found
by bisection on dyadic rationals; at each point the binomial CDF is
compared with 1 − CONFIDENCE exactly, in integers, stopping as soon as the
running sum exceeds it. Memory stays modest, but time grows roughly with
N²: on SBCL 2.6.11, 0.04 s for 280 of 300, 0.3 s for 900 of 1,000, 2.6 s
for 2,700 of 3,000 and 31 s for 9,000 of 10,000. With no successes it
is 1 − (1 − CONFIDENCE)^(1/N), a little under 3/N at 95% (the "rule
of three"). A two-sided 95% Clopper–Pearson interval's upper limit is
this bound at 97.5%. **Signals** as `wilson-interval`.

```lisp
(binomial-upper-bound 0 200)
=> 0.014867039231272083d0
(binomial-upper-bound 81 263 :confidence 975/1000)
=> 0.3676219226013514d0      ; Newcombe's Table I, method 5: 0.3676
```

### trials-needed

**Kind:** function. **Syntax:** `(trials-needed max-rate &key (confidence *confidence*))`

The fewest failure-free trials whose upper bound on the failure rate is at
most MAX-RATE at CONFIDENCE: the least N with (1 − MAX-RATE)^N ≤ 1 −
CONFIDENCE, decided exactly. **Signals** `invalid-argument` unless both
are strictly between 0 and 1.

```lisp
(trials-needed 1/20)
=> 59
```

### fisher-exact-test

**Kind:** function. **Syntax:** `(fisher-exact-test table &key (alternative :two-sided) (limit 1000000) simulate prng)`

Fisher's exact test of independence for a 2 × K TABLE of counts: two rows,
lists of non-negative integers of the same length, not all zero. Returns
the p-value, an exact rational, and `:exact`.

- **ALTERNATIVE** `:two-sided` sums the probabilities of the tables, with
  the same margins, that are no more probable than TABLE: the rule R's
  `fisher.test` documents. Because the arithmetic is exact, ties are exact
  too, and no tolerance is needed. For a 2 × 2 table only, `:greater` and
  `:less` give the probability of a top-left count at least, or at most,
  the observed one.
- The two-sided test uses a network algorithm (after Mehta and Patel).
  Partial tables with the same column, room and weight are merged. A
  partial table is settled at once when every completion counts (its
  completions' total weight is a binomial coefficient, by Vandermonde's
  identity) or none can. **LIMIT** bounds the partial tables kept; past
  it, `computation-limit-exceeded` is signalled. Exact weights don't merge
  as floating-point ones would, so large tables with many columns can
  exceed it. On SBCL, a 2 × 5 table of 250 trials took 0.15 s, and a 2 × 8
  table of 400 passed the default limit in 0.7 s.
- **SIMULATE**, a positive integer B, estimates the two-sided p-value
  instead from B random tables with the same margins, drawn with PRNG (by
  default the current trial's, or the default PRNG). The estimate is (b +
  1)/(B + 1), where b tables are no more probable than TABLE, so it is
  never below 1/(B + 1). The second value is then `:sampled`.

**Signals** `invalid-argument` for a bad table, alternative, limit or
SIMULATE, for `:greater` or `:less` on more than two columns, and for
SIMULATE with them; `computation-limit-exceeded`.

```lisp
(fisher-exact-test '((3 1) (1 3)) :alternative :greater)
=> 17/70, :EXACT             ; R's TeaTasting example: 0.2429
(fisher-exact-test '((0 3 5) (6 3 1)))
=> 3/143, :EXACT
(fisher-exact-test '((0 3 5) (6 3 1)) :simulate 9999 :prng (make-prng 1))
=> 109/5000, :SAMPLED
```

### permutation-test

**Kind:** function. **Syntax:** `(permutation-test xs ys &key (statistic #'mean-difference) (alternative :two-sided) (permutations 9999) prng)`

A permutation test of whether the samples XS and YS (non-empty lists of
reals) come from the same distribution. STATISTIC is a function of two
lists; by default it is the mean of the first minus the mean of the
second, computed exactly for rationals.

- If at most PERMUTATIONS regroupings of the pooled data exist, all are
  tried and the p-value is exact.
- Otherwise PERMUTATIONS random regroupings are drawn with PRNG (by
  default the current trial's, or the default PRNG), and the p-value is
  (b + 1)/(PERMUTATIONS + 1) (Phipson and Smyth, 2010).
- ALTERNATIVE is `:two-sided` (|statistic| at least as large as observed),
  `:greater` or `:less`.
- For float statistics, values within 64 epsilons count as ties, since a
  regrouping of the same numbers can differ in the last bits.

Returns the p-value, a rational, and `:exact` or `:sampled`. **Signals**
`invalid-argument` for bad samples, statistic, alternative, PERMUTATIONS or
PRNG.

```lisp
(permutation-test '(16 23 38 94 99 141 197) '(10 27 30 40 46 51 52 104 146)
                  :alternative :greater :permutations 20000)
=> 1613/11440, :EXACT
(permutation-test '(16 23 38 94 99 141 197) '(10 27 30 40 46 51 52 104 146)
                  :alternative :greater :prng (make-prng 1))
=> 7/50, :SAMPLED
```

1613/11440 was checked against a separate enumeration in Python with exact
fractions. I couldn't find a published exact value for these data to check
it against.

### bootstrap-interval

**Kind:** function. **Syntax:** `(bootstrap-interval data &key (statistic #'arithmetic-mean) (resamples 2000) (confidence *confidence*) prng)`

Efron's bootstrap percentile interval for STATISTIC (a function of a list;
by default the arithmetic mean) of DATA, a non-empty list of reals. It
draws RESAMPLES resamples with replacement using PRNG (by default the
current trial's, or the default PRNG). The limits are the order statistics
at ranks ⌈B·a/2⌉ and ⌈B·(1 − a/2)⌉ of the B resampled statistics, where a
= 1 − CONFIDENCE. Returns the lower and upper limits. **Signals**
`invalid-argument` for bad data, statistic, RESAMPLES, CONFIDENCE or PRNG.

```lisp
(bootstrap-interval '(1 2 3 4 5 6 7 8 9 10) :prng (make-prng 1))
=> 37/10, 73/10
```

There are no published values to check a seeded bootstrap against, so the
self-tests check its properties instead: the same seed gives the same
interval, the interval contains the sample mean, it is wider at higher
confidence, and constant data give a point.

### holm-adjust

**Kind:** function. **Syntax:** `(holm-adjust p-values)`

Holm's step-down adjustment (Scand. J. Statist. 6, 1979) of a list of
p-values (reals from 0 to 1). It returns the adjusted values in the same
order: the I-th smallest of M becomes the largest of (M − J + 1)·p(J) for J
up to I, capped at 1. Exact for rationals. **Signals** `invalid-argument`
for anything else.

```lisp
(holm-adjust '(1/100 4/100 3/100 5/1000))
=> (3/100 3/50 3/50 1/50)     ; Wikipedia's worked example: 0.03, 0.06, 0.06, 0.02
```

### computation-limit-exceeded

A condition, documented in [Conditions and restarts](conditions.md#computation-limit-exceeded).
