# Experiments

Seeds, generators, trials, factors, events, experiments, replay and run
logs.

A test runs one or more **trials**. Each trial has its own **seed**,
derived from the run's seed and the test's name (not from what else runs),
so a trial replays the same way on any implementation, and whether its
test runs alone or in a suite. The values a trial draws are its
**factors**; what the code under test reports with `observe` are its
**events**.

An **experiment** (`defexperiment`) is a test whose trials run at the
points of a **design**: every combination of its factors' levels
(`:factorial`) or N random combinations (`(:sampled n)`). The ideas follow
CLIP (UMass EKSL, 1994): independent variables with levels written as a
list or as a `loop` `for` clause, repeated trials, hooks around trials and
around the whole experiment, and events from the code under test. CLIP's
code is licensed for non-commercial use only, and none of it is used.

The examples on this page use:

```lisp
(defpackage #:example (:use #:cl #:cl-falsify))
(in-package #:example)
```

---

## Seeds

### prng, make-prng, prng-next, prng-below, prng-float

**Kind:** structure type and functions.

- `(make-prng seed)`: a SplitMix64 generator (Steele, Lea and Flood,
  OOPSLA 2014) from the integer SEED, reduced to 64 bits.
  **Signals** `invalid-argument` for a non-integer.
- `(prng-next prng)`: the next 64-bit unsigned integer.
- `(prng-below prng n)`: a uniform integer in [0, N) for a positive integer
  N of any size, by rejection sampling (no modulo bias).
  **Signals** `invalid-argument` unless N is a positive integer.
- `(prng-float prng)`: a double float uniform in [0, 1), from 53 bits.

```lisp
(let ((p (make-prng 0)))
  (list (prng-next p) (prng-below p 10) (prng-float p)))
=> (16294208416658607535 0 0.026433771592597743d0)
```

16294208416658607535 is `#xE220A8397B1DCDAF`, SplitMix64's first output
for seed 0, which a self-test checks along with the next two.

How seeds are derived (fixed, so logs and replays stay valid): a test's
seed is the SplitMix64 finalizer of the run seed XOR the 64-bit FNV-1a hash
of the test's package-qualified name; trial I's seed is the finalizer of
the test seed plus (I + 1) times SplitMix64's increment. The hash uses
`char-code`, which is the same for standard characters everywhere and
follows the implementation's encoding (Unicode on every common one) for
others.

---

## Generators

### generator, make-generator, draw

**Kind:** structure type and functions.

- `(make-generator function &optional description)`: a generator that calls
  FUNCTION with a `prng` for each value.
- `(draw generator &optional prng)`: a value from GENERATOR, or from a
  non-empty list of levels (drawn uniformly), using PRNG: by default the
  current trial's, or outside a trial, a generator seeded when cl-falsify
  was loaded. **Signals** `invalid-argument` for anything else.

```lisp
(defvar *evens* (make-generator (lambda (prng) (* 2 (prng-below prng 50))) "even integers below 100"))
(let ((p (make-prng 7)))
  (list (draw *evens* p) (draw *evens* p) (draw '(:a :b :c) p)))
=> (74 8 :A)
```

### integers, floats, booleans, one-of, list-of, string-of

**Kind:** functions returning generators.

| Call | Values |
|---|---|
| `(integers low high)` | Integers from LOW to HIGH inclusive |
| `(floats low high)` | Double floats in [LOW, HIGH) |
| `(booleans)` | T or NIL |
| `(one-of items)` | An element of the non-empty list ITEMS |
| `(list-of generator &key (min-length 0) (max-length 10))` | Lists of elements from GENERATOR |
| `(string-of &key (alphabet "a…z") (min-length 0) (max-length 10))` | Strings from ALPHABET |

All uniform. **Signals** `invalid-argument` for empty ranges, lists or
alphabets, or lengths out of order.

```lisp
(let ((p (make-prng 42)))
  (list (draw (integers 1 6) p) (draw (floats 0 1) p) (draw (booleans) p)
        (draw (one-of '(:red :green :blue)) p) (draw (list-of (integers 0 9) :max-length 4) p)
        (draw (string-of :alphabet "ab" :min-length 3 :max-length 3) p) (draw '(:x :y) p)))
=> (2 0.1599103928769201d0 NIL :RED NIL "bab" :X)
```

---

## Trials and factors

How many trials a test runs: its own `:trials` (`deftest` or
`defexperiment`), else `run`'s `:trials`, else 1. For an experiment that's
the number at each design point.

### with-factors

**Kind:** macro. **Syntax:** `(with-factors ((var generator-form)*) &body body)`

Bind each VAR, in order, to a value drawn from its generator (or list of
levels) with the current trial's PRNG, and record it as a factor of the
trial. **Signals** `invalid-argument` at macroexpansion for a malformed
binding. When `reduce-trial` reruns a trial with a candidate value for a
factor, the value is still drawn but the candidate is bound and recorded
instead, so the trial's later draws stay the same (see
[Delta debugging](delta-debugging.md#reduce-trial)).

```lisp
(deftest commutes (:claim "+ commutes on small integers")
  (with-factors ((a (integers -1000 1000)) (b (integers -1000 1000)))
    (expect (= (+ a b) (+ b a)))))
(deftest below-900 (:claim "every draw is below 900")
  (with-factors ((n (integers 0 999)))
    (observe 'drawn n)
    (expect (< n 900))))
(run '(commutes below-900) :trials 100 :seed 42)
```

```text
cl-falsify: 2 tests, 200 trials: 1 passed, 1 failed, 0 errored, 0 exited, 0 skipped, 0 pending; seed 42; 0.064 s
Verdicts: 1 falsified, 0 flaky, 0 inconclusive, 1 corroborated
Falsified:
  BELOW-900  every draw is below 900
    12 of 100 trials failed; first in trial 2, seed 15756292338454100644, with N = 993
    (< N 900), with arguments 993 900
    replayed from its seed: failed the same way
```

### observe

**Kind:** function. **Syntax:** `(observe name &optional (value t))`

Record the event NAME (a non-NIL symbol) with VALUE in the current trial,
and return VALUE. Outside a trial it only checks one special variable and
returns VALUE, so it can stay in the code under test. **Signals**
`invalid-argument` for a bad name, inside a trial only.

```lisp
(observe 'cache-miss 3)                ; outside a trial
=> 3
(deftest observes (:claim "records an event")
  (observe 'cache-miss 3)
  (expect t))
(let ((*last-report* *last-report*))   ; keep the report the examples below use
  (trial-events (first (result-trials (first (report-results (run 'observes :seed 1 :print nil)))))))
=> ((CACHE-MISS . 3))
```

### trial, trial-index, trial-seed, trial-status, trial-predictions, trial-condition, trial-phase, trial-elapsed, trial-factors, trial-events, trial-restored-p, trial-instrumented-p, trial-coverage

**Kind:** structure type and its readers.

| Reader | Value |
|---|---|
| `trial-index` | From 0, in run order |
| `trial-seed` | The trial's seed |
| `trial-status` | `:passed`, `:failed`, `:errored`, `:exited` or `:skipped` |
| `trial-predictions` | A fresh list, in the order made |
| `trial-condition` | The serious condition, for `:errored` and `:exited`; a string for a restored trial |
| `trial-phase` | `:fixture`, `:hook` or `:body`, for `:errored` and `:exited` |
| `trial-elapsed` | Seconds |
| `trial-factors` | A fresh alist `((name . value) ...)`, in the order set |
| `trial-events` | A fresh alist, in the order observed |
| `trial-restored-p` | True if read back from a log rather than run. Its factors and events have strings as names and values, and it has no predictions |
| `trial-instrumented-p`, `trial-coverage` | Whether it ran inside `instrumenting`, and a fresh list of the locations it reached; see [Instrumentation and fault localisation](fault-localisation.md#trial-coverage-trial-instrumented-p) |

```lisp
(defvar *tr* (find :failed (result-trials (second (report-results *last-report*)))   ; the run above
                   :key #'trial-status))
(list (trial-index *tr*) (trial-seed *tr*) (trial-status *tr*) (trial-factors *tr*) (trial-events *tr*))
=> (2 15756292338454100644 :FAILED ((N . 993)) ((DRAWN . 993)))
```

A test's status comes from its trials: the worst of `:exited`, `:errored`,
`:failed` and `:passed` among the trials that ran, or `:skipped` if every
trial was skipped. The [framework core](core.md) page describes results
and reports.

### replay-trial

**Kind:** function.

**Syntax:** `(replay-trial name trial-or-seed &key factors (stream *standard-output*) (print t) debug)`

Run one trial of the test NAME again. TRIAL-OR-SEED is a `trial` from an
earlier report, or its seed. For an experiment, FACTORS (an alist, taken
from the trial when one is given) are the values at its design point.
Returns a report with that one trial. Its report's own seed is unused,
since the trial's seed is given. The trial isn't replayed a second time,
so a failure is `:falsified` (see [Evidence](evidence.md)) and the report
says "not replayed".

**Signals** `invalid-argument` for a seed that isn't an integer, or an
experiment given a seed without values for all its factors.

```lisp
(replay-trial 'below-900 *tr*)
```

```text
cl-falsify: 1 test, 1 trial: 0 passed, 1 failed, 0 errored, 0 exited, 0 skipped, 0 pending; seed 2151264295378511394; 0.012 s
Verdicts: 1 falsified, 0 flaky, 0 inconclusive, 0 corroborated
Falsified:
  BELOW-900  every draw is below 900
    first in trial 2, seed 15756292338454100644, with N = 993
    (< N 900), with arguments 993 900
    not replayed
```

### skip-trial

**Kind:** restart, and a function that invokes it.
**Syntax:** `(skip-trial &optional condition)`

Record the current trial as `:skipped` and go on to the next. Skipped
trials don't count against a test. Like the other restarts, it is
available during a run (with `:debug`, from the debugger or the caller's
handlers), and the function **signals** `control-error` outside one.

```lisp
(deftest even-draws (:trials 6 :claim "every draw tested is even")
  (with-factors ((n (integers 0 9)))
    (when (oddp n) (skip-trial))
    (expect (evenp n))))
(let* ((*last-report* *last-report*)
       (r (first (report-results (run 'even-draws :seed 1 :print nil)))))
  (list (result-status r) (mapcar #'trial-status (result-trials r))))
=> (:PASSED (:SKIPPED :SKIPPED :SKIPPED :SKIPPED :SKIPPED :PASSED))
```

---

## Experiments

### defexperiment

**Kind:** macro. **Syntax:** `(defexperiment name (&key ... ) &body body)`

Define the experiment NAME: a test whose BODY runs once per trial at each
point of a design, with each factor's name bound to its value. Options:
`deftest`'s (`:suite :claim :tags :skip :pending :fixtures :evidence
:trials`, where `:trials` is the number at each point), and:

| Option | Meaning |
|---|---|
| `:factors` | `((name form) or (name . loop-for-clause) ...)`. FORM gives a list of levels, or a generator (sampled designs only). A clause such as `(depth from 1 to 256 by 8)` gives levels as `loop` `for` would; it starts with `from`, `upfrom`, `downfrom`, `in`, `across`, `below` or `upto` |
| `:design` | `:factorial` (every combination, the first factor varying slowest; the default) or `(:sampled n)` (N combinations drawn from the test's seed). Not evaluated |
| `:before-trial`, `:after-trial` | Functions of the trial's factor alist, called inside each trial (phase `:hook`). The after-trial hook also sees factors drawn by `with-factors` in the body |
| `:before-experiment`, `:after-experiment` | Functions of no arguments, called once around all the trials. An error in either makes the test `:errored` with phase `:hook`; one before the trials means none run |

`with-factors` inside the body adds factors to each trial. Each design
point gets its own verdict, and each factor with listed levels is tested
for an effect on the outcome (see [Evidence](evidence.md)).

**Signals** `invalid-argument`: at macroexpansion for a bad name, option,
design, factor specification or repeated factor name; at load time for
levels that aren't a non-empty list or a generator, a generator in a
factorial design, or a hook that isn't a function. Also
`definition-during-run`.

```lisp
(defun parse-ok-p (depth encoding) (declare (ignore encoding)) (< depth 200))
(defexperiment parser-depth (:claim "PARSE handles any nesting depth in either encoding"
                             :factors ((depth from 1 to 256 by 85) (encoding '(:utf-8 :latin-1)))
                             :trials 2)
  (expect (parse-ok-p depth encoding)))
(run 'parser-depth :seed 7)
```

```text
cl-falsify: 1 test, 16 trials: 0 passed, 1 failed, 0 errored, 0 exited, 0 skipped, 0 pending; seed 7; 0.016 s
Verdicts: 1 falsified, 0 flaky, 0 inconclusive, 0 corroborated
Falsified:
  PARSER-DEPTH  PARSE handles any nesting depth in either encoding
    4 of 16 trials failed; first in trial 12, seed 7928337295944144663, with DEPTH = 256, ENCODING = :UTF-8
    (PARSE-OK-P DEPTH ENCODING), with arguments 256 :UTF-8
    at DEPTH = 256, ENCODING = :UTF-8: 2 of 2 trials failed; falsified
    at DEPTH = 256, ENCODING = :LATIN-1: 2 of 2 trials failed; falsified
    factor DEPTH: Fisher's exact p = 0.0022 (Holm-adjusted 0.0044)
    factor ENCODING: Fisher's exact p = 1 (Holm-adjusted 1)
    replayed from its seed: failed the same way
```

A sampled design:

```lisp
(defexperiment sampled (:factors ((x (integers 0 99)) (y '(:p :q))) :design (:sampled 3))
  (expect (<= 0 x 99)))
(mapcar #'trial-factors (result-trials (first (report-results (run 'sampled :seed 1 :print nil)))))
=> (((X . 13) (Y . :P)) ((X . 30) (Y . :P)) ((X . 6) (Y . :Q)))
```

### factor-value

**Kind:** function. **Syntax:** `(factor-value name)`

The value of the factor NAME in the current trial (what `defexperiment`
binds its factor variables to). **Signals** `invalid-argument` if there is
no such factor, or no trial.

```lisp
(defexperiment bound-sizes (:factors ((size '(1 2 3))) :claim "FACTOR-VALUE reads what SIZE is bound to")
  (expect (= size (factor-value 'size))))
(let ((*last-report* *last-report*))
  (result-status (first (report-results (run 'bound-sizes :seed 1 :print nil)))))
=> :PASSED
```

### test-trials, test-experiment-p

**Kind:** functions. A test's own `:trials` (or NIL), and whether it is an
experiment.

```lisp
(list (test-trials (find-test 'even-draws)) (test-trials (find-test 'commutes))
      (test-experiment-p (find-test 'bound-sizes)) (test-experiment-p (find-test 'commutes)))
=> (6 NIL T NIL)
```

---

## Run logs

`run` with `:log pathname` writes each trial to the file as one readable
form the moment it finishes, so an interrupted run loses at most the trial
in progress. With `:resume t` as well, trials already in the log (same
test, index and seed) are read back instead of run again, and the run's
seed is the log's; new trials are appended. Without `:resume`, the log is
started afresh. A trial that exited, or that was cut short at the end of
the file (a run killed while writing), is run again.

**Signals** (from `run`) `invalid-argument` for `:resume` without `:log`,
a `:seed` other than the log's, or a file that isn't a cl-falsify log.

The log holds only plain data, read with standard syntax and `*read-eval*`
false: a header, then one form per trial, with names as package-qualified
strings and values as printed strings.

```text
(:LOG 1 :SEED 7)
(:TRIAL :TEST "EXAMPLE::PARSER-DEPTH" :INDEX 0 :SEED 12196245812982759659 :STATUS :PASSED :ELAPSED 0.0d0 :FACTORS (("EXAMPLE::DEPTH" . "1") ("EXAMPLE::ENCODING" . ":UTF-8")) :EVENTS NIL :CONDITION NIL)
```
