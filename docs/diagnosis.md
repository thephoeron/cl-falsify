# Diagnosis

The diagnosis log: Zeller's scientific method for debugging, kept as data.

The method, from Zeller's *Debugging Book*:

1. **Observe** a failure.
2. Form a **hypothesis** that explains it.
3. Derive a **prediction** from the hypothesis.
4. Test the prediction with an **experiment**.
5. **Refine** or reject the hypothesis, and repeat.

In cl-falsify:

- **Observations.** A diagnosis starts from a failing `result`, and every
  trial of that result becomes an observation: its factors, seed and
  outcome.
- **Hypotheses and predictions.** A hypothesis states a cause, in words,
  and makes a prediction: a function of a trial's factors that says
  whether the trial should fail. When the hypothesis is stated, its
  prediction is checked against every observation. A hypothesis must
  agree with all earlier observations, so one that contradicts any is
  refuted at once.
- **Experiments.** An experiment runs the test at chosen points, compares
  each outcome with the prediction, and reaches a conclusion:
  - **refuted** at the first mismatch: one counterexample is enough
    (Popper);
  - **supported** if every trial matches, with an exact upper bound on the
    rate at which the prediction fails. Never "proven".
- **Refinement and conclusions.** A hypothesis can refine an earlier one.
  The diagnosis's conclusion is the set of most specific supported
  hypotheses.
- **The notebook, saving and replay.** Everything is kept in order, so the
  log prints as a lab notebook. It saves as plain data and loads back
  without running any code. A loaded log can't state new predictions,
  since functions aren't saved, but it keeps each trial's predicted
  outcome. That is all `replay-diagnosis` needs to rerun every experiment
  and check its conclusion.

Experiments run the test through the normal runner, quietly and without
replays. `*last-report*` is left as it was. A failure, an error or a
non-local exit counts as the trial failing; a skipped trial doesn't
count.

The examples on this page use:

```lisp
(defpackage #:example (:use #:cl #:cl-falsify))
(in-package #:example)

(defun parse-ok-p (depth encoding) (declare (ignore encoding)) (< depth 208))
(defexperiment parser-depth (:claim "PARSE handles any nesting depth in either encoding"
                             :factors ((depth '(1 4 16 64 256)) (encoding '(:utf-8 :latin-1)))
                             :trials 2)
  (expect (parse-ok-p depth encoding)))
(run 'parser-depth :seed 7 :print nil)

(defvar *d*
  (with-diagnosis (d (last-failure 'parser-depth))
    (hypothesize d :encoding "Latin-1 input breaks the parser"
                 :predicts (fails-when (encoding) (eq encoding :latin-1)))
    (hypothesize d :deep-nesting "Recursion in PARSE-GROUP overflows from depth 200"
                 :predicts (fails-when (depth) (>= depth 200)))
    (test-hypothesis d :deep-nesting :experiment (vary 'depth :from 64 :to 256 :by 8))
    (hypothesize d :depth-208 "The limit is depth 208" :refines :deep-nesting
                 :predicts (fails-when (depth) (>= depth 208)))
    (test-hypothesis d :depth-208 :experiment (vary 'depth :from 64 :to 256 :by 8))
    (note d "Next: find PARSE-GROUP's recursion.")))
(print-diagnosis *d*)
```

```text
Diagnosis of PARSER-DEPTH (seed 16343295123290547935)
Observations: 20 trials, 4 failed
  first failure: trial 16, seed 5229931396295072441, with DEPTH = 256, ENCODING = :UTF-8
    (PARSE-OK-P DEPTH ENCODING), with arguments 256 :UTF-8
1. Hypothesis :ENCODING: Latin-1 input breaks the parser
   Prediction: (FAILS-WHEN (ENCODING) (EQ ENCODING :LATIN-1))
   Contradicted by observed trial 2 (DEPTH = 1, ENCODING = :LATIN-1), which passed: refuted
2. Hypothesis :DEEP-NESTING: Recursion in PARSE-GROUP overflows from depth 200
   Prediction: (FAILS-WHEN (DEPTH) (>= DEPTH 200))
   Agrees with all 20 observations
   Experiment 1 on hypothesis 2: vary DEPTH from 64 to 256 by 8: 25 trials
     prediction held in 24 of 25; first mismatch in trial 17 (DEPTH = 200, ENCODING = :UTF-8): predicted to fail, passed: refuted
3. Hypothesis :DEPTH-208 (refines 2): The limit is depth 208
   Prediction: (FAILS-WHEN (DEPTH) (>= DEPTH 208))
   Agrees with all 20 observations
   Experiment 2 on hypothesis 3: vary DEPTH from 64 to 256 by 8: 25 trials
     prediction held in all 25; it fails at most 11% of the time (95% bound): supported
   Note: Next: find PARSE-GROUP's recursion.
Conclusion: :DEPTH-208 (3) supported
```

---

## Starting a diagnosis

### make-diagnosis, with-diagnosis

**Kind:** function and macro.

**Syntax:** `(make-diagnosis result &key seed)`, `(with-diagnosis (var result-form &key seed) &body body)`

`make-diagnosis` returns a new `diagnosis` of RESULT. RESULT must be a
`result` with at least one trial, of a test that is still defined. Every
trial that ran becomes an observation. SEED decides the seeds of the new
trials that `more-trials` runs; by default it is the result's own seed.
`with-diagnosis` binds VAR to such a diagnosis, runs BODY and returns the
diagnosis. **Signals** `invalid-argument` for anything else.

The examples below use a second diagnosis of the same failure, so `*d*`
stays as it is:

```lisp
(defvar *e* (make-diagnosis (last-failure 'parser-depth)))
(list (diagnosis-test *e*) (length (diagnosis-observations *e*)))
=> (PARSER-DEPTH 20)
(with-diagnosis (d (last-failure 'parser-depth))
  (note d "Nothing tried yet."))
=> #<DIAGNOSIS PARSER-DEPTH: 20 observations, 0 hypotheses>
```

### last-failure

**Kind:** function. **Syntax:** `(last-failure name &optional (report *last-report*))`

The result of the test NAME in REPORT, if its verdict is `:falsified` or
`:flaky`; otherwise NIL.

```lisp
(result-verdict (last-failure 'parser-depth))
=> :FALSIFIED
```

### diagnosis, diagnosis-test, diagnosis-seed, diagnosis-observations, diagnosis-hypotheses, find-hypothesis

**Kind:** structure type, its readers, and a function.

| Reader | Value |
|---|---|
| `diagnosis-test` | The test's name |
| `diagnosis-seed` | The seed for new trials |
| `diagnosis-observations` | A fresh list of plists `(:index i :seed s :status st :factors alist :restored flag :instrumented flag :coverage locations :failure text)`, in trial order. FAILURE is what went wrong, printed in the test's package, or NIL for a trial that passed. COVERAGE is the trial's `trial-coverage`; it isn't saved by `save-diagnosis` |
| `diagnosis-hypotheses` | A fresh list of its hypotheses, in the order stated |
| `(find-hypothesis diagnosis name &optional (errorp t))` | The hypothesis NAME, or NIL, or `invalid-argument` with ERRORP |

```lisp
(first (diagnosis-observations *d*))
=> (:INDEX 0 :SEED 12196245812982759659 :STATUS :PASSED :FACTORS ((DEPTH . 1) (ENCODING . :UTF-8))
    :RESTORED NIL :INSTRUMENTED NIL :COVERAGE NIL :FAILURE NIL)
```

---

## Hypotheses

### hypothesize

**Kind:** function. **Syntax:** `(hypothesize diagnosis name statement &key predicts refines)`

State the hypothesis NAME (a non-NIL symbol, new in this diagnosis) and
return it.

- STATEMENT is a string saying what causes the failure.
- PREDICTS is a `fails-when` rule, or any function of a trial's factor
  alist. It returns true for the trials it says should fail, false for
  those it says should pass, and `:either` for those it makes no claim
  about. It may be left out, to state an idea before working out what it
  predicts.
- REFINES names an earlier hypothesis that this one narrows.

The prediction is checked at once against every observation it makes a
claim about, except those read back from a run log, whose factors are
strings. One that disagrees with any observation is refuted.

`hypothesize-locations` states hypotheses whose predictions are about a
trial's coverage rather than its factors; see [Instrumentation and fault
localisation](fault-localisation.md#hypothesize-locations). Their
predictions are checked only against observations of instrumented
trials.

**Signals** `invalid-argument` for a bad diagnosis, name, statement or
PREDICTS, for a name already used, or for an unknown REFINES. Also for a
`fails-when` rule that names a factor the observations don't have. Errors
in a prediction function of your own aren't caught.

```lisp
(hypothesize *e* :utf-8 "UTF-8 input breaks the parser"
             :predicts (fails-when (encoding) (eq encoding :utf-8)))
=> #<HYPOTHESIS :UTF-8 :REFUTED>
(hypothesize *e* :deep "Depth 200 and over fails"
             :predicts (fails-when (depth) (>= depth 200)))
=> #<HYPOTHESIS :DEEP :UNTESTED>
```

### fails-when, failure-rule, failure-rule-form

**Kind:** macro, structure type and its reader.

**Syntax:** `(fails-when (factor*) &body body)`

A prediction rule, for `hypothesize`'s PREDICTS. Applied to a trial, it
binds each FACTOR to its value in the trial's factor alist, and predicts a
failure where BODY returns true, a pass where it returns false, and
nothing where it returns `:either`. The rule is a `failure-rule`
structure, not a function, so its form can be kept for the notebook,
printed in the test's package. `failure-rule-form` returns the form. Applying a rule to a trial without
one of its factors **signals** `invalid-argument`; so does a factor that
isn't a symbol, at macroexpansion.

```lisp
(failure-rule-form (fails-when (depth) (>= depth 200)))
=> (FAILS-WHEN (DEPTH) (>= DEPTH 200))
```

### hypothesis, hypothesis-name, hypothesis-statement, hypothesis-prediction, hypothesis-prediction-form, hypothesis-refines, hypothesis-consistency, hypothesis-status, hypothesis-experiments

**Kind:** structure type and its readers.

| Reader | Value |
|---|---|
| `hypothesis-name`, `hypothesis-statement`, `hypothesis-refines` | As stated |
| `hypothesis-prediction` | The prediction function, or NIL (none stated, or loaded from a file) |
| `hypothesis-prediction-form` | A `fails-when` rule's form as a string, or NIL |
| `hypothesis-consistency` | Two values: how many observations the prediction agrees with, and how many it was checked against |
| `hypothesis-status` | `:refuted` if it contradicts an observation or any experiment refuted it; `:supported` if an experiment supported it; otherwise `:untested` |
| `hypothesis-experiments` | A fresh list of its experiments, in the order run |

```lisp
(mapcar #'hypothesis-status (diagnosis-hypotheses *d*))
=> (:REFUTED :REFUTED :SUPPORTED)
(hypothesis-consistency (find-hypothesis *d* :encoding))
=> 10, 20
(hypothesis-prediction-form (find-hypothesis *d* :depth-208))
=> "(FAILS-WHEN (DEPTH) (>= DEPTH 208))"
```

### note

**Kind:** function. **Syntax:** `(note diagnosis text)`

Add a free-form note to the notebook. Returns TEXT. **Signals**
`invalid-argument` unless TEXT is a string.

```lisp
(note *e* "Depth 200 passed in the first run; try 199 and 200 again.")
=> "Depth 200 passed in the first run; try 199 and 200 again."
```

---

## Experiments

### test-hypothesis

**Kind:** function. **Syntax:** `(test-hypothesis diagnosis name &key (experiment (more-trials 50)) (confidence *confidence*))`

Run EXPERIMENT and compare each trial's outcome with what the hypothesis
NAME predicts from that trial's factors (or, for a location hypothesis,
its coverage). Trials it makes no claim about are kept in the record, but
neither support nor refute it. Returns the
`diagnosis-experiment`, which is also added to the hypothesis and the
notebook. The conclusion is:

- `:refuted` at the first mismatch;
- `:supported` if every trial that ran and that it made a claim about
  matched, with the bound at CONFIDENCE;
- `:inconclusive` if there was no such trial.

**Signals** `invalid-argument` for a hypothesis without a prediction
(including one loaded from a file), an unknown name, an experiment that
isn't one, or a factor the test's design doesn't have (see `vary`). Also
for a location hypothesis tested outside the `instrumenting` form whose
trials found its location.

```lisp
(test-hypothesis *e* :deep :experiment (vary 'depth :levels '(199 200)))
=> #<DIAGNOSIS-EXPERIMENT 1 of :DEEP: :REFUTED>
```

### vary, at-points, more-trials

**Kind:** functions returning experiments.

- `(vary factor &key levels from to below (by 1))` changes one design
  factor of an experiment. Its levels are LEVELS, or the numbers from
  FROM to TO (or below BELOW) by BY. Every other factor, and the seed,
  stay as in the diagnosis's first failing trial, so only one thing
  changes at a time.
- `(at-points points)` runs at the given POINTS. Each point is an alist of
  design factors, merged over the first failing trial's factors, with its
  seed.
- `(more-trials n)` runs N trials with new seeds derived from the
  diagnosis's seed, at the first failing trial's design point for an
  experiment. New seeds give new values for factors drawn with
  `with-factors`. This is the only experiment for a plain test, and the
  way to explore drawn factors, which can't be set directly.

**Signals** `invalid-argument` for bad arguments: both LEVELS and FROM, no
levels at all, an empty range, a BY that isn't positive, points that
aren't alists, or an N that isn't a positive integer.
`test-hypothesis` **signals** it too for `vary` or `at-points` on a
factor that isn't in the test's design (for example, one drawn with
`with-factors`, or any factor of a plain test).

```lisp
(deftest below-90 (:trials 30 :claim "every draw is below 90")
  (with-factors ((n (integers 0 99))) (expect (< n 90))))
(run 'below-90 :seed 3 :print nil)
(let ((d (make-diagnosis (last-failure 'below-90))))
  (hypothesize d :high "Draws of 90 and over fail" :predicts (fails-when (n) (>= n 90)))
  (test-hypothesis d :high :experiment (more-trials 60)))
=> #<DIAGNOSIS-EXPERIMENT 1 of :HIGH: :SUPPORTED>
(test-hypothesis *d* :depth-208 :experiment (at-points '(((depth . 207)) ((depth . 208)))))
=> #<DIAGNOSIS-EXPERIMENT 3 of :DEPTH-208: :SUPPORTED>
```

### diagnosis-experiment, diagnosis-experiment-number, diagnosis-experiment-hypothesis, diagnosis-experiment-description, diagnosis-experiment-trials, diagnosis-experiment-matches, diagnosis-experiment-mismatches, diagnosis-experiment-conclusion, diagnosis-experiment-bound, diagnosis-experiment-counterexample

**Kind:** structure type and its readers.

| Reader | Value |
|---|---|
| `diagnosis-experiment-number` | Its number in the diagnosis, from 1 |
| `diagnosis-experiment-hypothesis` | The hypothesis's name |
| `diagnosis-experiment-description` | What it did, in words, printed in the test's package |
| `diagnosis-experiment-trials` | A fresh list of plists `(:index i :seed s :point alist :factors alist :outcome status :predicted flag :matched flag)` |
| `diagnosis-experiment-matches`, `diagnosis-experiment-mismatches` | Counts over the trials that ran |
| `diagnosis-experiment-conclusion` | `:refuted`, `:supported` or `:inconclusive` |
| `diagnosis-experiment-bound` | For a supported experiment, the exact upper bound on the rate at which the prediction fails (`binomial-upper-bound` of 0 in N); otherwise NIL |
| `diagnosis-experiment-counterexample` | The first mismatching trial's plist, or NIL |

```lisp
(diagnosis-experiment-counterexample (first (hypothesis-experiments (find-hypothesis *d* :deep-nesting))))
=> (:INDEX 17 :SEED 5229931396295072441 :POINT ((DEPTH . 200) (ENCODING . :UTF-8))
    :FACTORS ((DEPTH . 200) (ENCODING . :UTF-8)) :OUTCOME :PASSED :PREDICTED T :MATCHED NIL)
```

### diagnosis-conclusion

**Kind:** function. **Syntax:** `(diagnosis-conclusion diagnosis)`

The names of the supported hypotheses that no other supported hypothesis
refines: the most specific explanations supported so far.

```lisp
(diagnosis-conclusion *d*)
=> (:DEPTH-208)
```

---

## The notebook, saving and replay

### print-diagnosis

**Kind:** function. **Syntax:** `(print-diagnosis diagnosis &optional (stream *standard-output*))`

Print the notebook shown at the top of this page, and return DIAGNOSIS:
the observations and the first failure, then each hypothesis, experiment
and note in order, then the conclusion. Hypotheses are numbered, and an
experiment names its hypothesis by number.

```lisp
(print-diagnosis *e*)
```

```text
Diagnosis of PARSER-DEPTH (seed 16343295123290547935)
Observations: 20 trials, 4 failed
  first failure: trial 16, seed 5229931396295072441, with DEPTH = 256, ENCODING = :UTF-8
    (PARSE-OK-P DEPTH ENCODING), with arguments 256 :UTF-8
1. Hypothesis :UTF-8: UTF-8 input breaks the parser
   Prediction: (FAILS-WHEN (ENCODING) (EQ ENCODING :UTF-8))
   Contradicted by observed trial 0 (DEPTH = 1, ENCODING = :UTF-8), which passed: refuted
2. Hypothesis :DEEP: Depth 200 and over fails
   Prediction: (FAILS-WHEN (DEPTH) (>= DEPTH 200))
   Agrees with all 20 observations
   Note: Depth 200 passed in the first run; try 199 and 200 again.
   Experiment 1 on hypothesis 2: vary DEPTH over (199 200): 2 trials
     prediction held in 1 of 2; first mismatch in trial 1 (DEPTH = 200, ENCODING = :UTF-8): predicted to fail, passed: refuted
Conclusion: nothing supported yet
```

### diagnosis-sexp, save-diagnosis, load-diagnosis

**Kind:** functions.

- `(diagnosis-sexp diagnosis)`: the diagnosis as data, `(:diagnosis 1 :test
  … :seed … :experiment-count … :observations … :entries …)`. It holds
  symbols (the test's and factors' names), numbers, strings and keywords.
  A value that can't be printed readably, such as a hash table as a factor
  level, is given as `(:unreadable "printed text")`. Prediction functions
  aren't included; each trial's predicted outcome is.
- `(save-diagnosis diagnosis path)`: writes that data to PATH, under
  standard syntax with `*read-eval*` false. Returns PATH.
- `(load-diagnosis path)`: reads it back with standard syntax and
  `*read-eval*` false, so loading runs no code. The packages of its
  symbols must exist, so load the test's system first. **Signals**
  `invalid-argument` for a file that can't be read, isn't complete, needs
  a package that doesn't exist, or isn't a diagnosis.

Unlike report data (`report-sexp`), which gives names as strings, a
diagnosis keeps symbols and real values, because replaying it needs the
actual design points.

**Implementation note (SBCL 2.6.11):** with `*print-readably*` true and
`*read-eval*` true, as `with-standard-io-syntax` sets them, SBCL prints a
hash table "readably" as `#.(...)`. A file like that couldn't be loaded
with `*read-eval*` false. So cl-falsify prints with `*read-eval*` false,
which makes SBCL refuse such values, and they are saved as `:unreadable`.

```lisp
(save-diagnosis *d* "/tmp/parser-depth.diagnosis")
(load-diagnosis "/tmp/parser-depth.diagnosis")
=> #<DIAGNOSIS PARSER-DEPTH: 20 observations, 3 hypotheses>
```

### replay-diagnosis

**Kind:** function. **Syntax:** `(replay-diagnosis diagnosis)`

Run every experiment of DIAGNOSIS again, trial by trial, with the same
seeds and points. Each new outcome is compared with the recorded
prediction; trials it made no claim about are run but not compared. Returns one plist per experiment: `(:experiment n :hypothesis
name :conclusion was :replayed now :same-outcomes flag)`. A trial whose
point was saved as `:unreadable` is skipped. If none of an experiment's
trials can run, its replay is `:inconclusive`. **Signals**
`invalid-argument` if the test isn't defined.

```lisp
(replay-diagnosis (load-diagnosis "/tmp/parser-depth.diagnosis"))
=> ((:EXPERIMENT 1 :HYPOTHESIS :DEEP-NESTING :CONCLUSION :REFUTED :REPLAYED :REFUTED :SAME-OUTCOMES T)
    (:EXPERIMENT 2 :HYPOTHESIS :DEPTH-208 :CONCLUSION :SUPPORTED :REPLAYED :SUPPORTED :SAME-OUTCOMES T)
    (:EXPERIMENT 3 :HYPOTHESIS :DEPTH-208 :CONCLUSION :SUPPORTED :REPLAYED :SUPPORTED :SAME-OUTCOMES T))
```
