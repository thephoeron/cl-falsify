# Framework core

Tests and suites, expectations as predictions, fixtures, the runner and
its restarts, results, and reports.

A test states a **claim**. Each expectation in its body records a
**prediction**: what was expected, what happened, and whether it held. A
failed prediction doesn't stop the test; the test is **falsified** if any
prediction failed.

A test runs one or more **trials** (see [Experiments](experiments.md)).
Each trial has a status of its own, and the test's **status** is the worst
among the trials that ran. Its **verdict** (`:falsified`, `:flaky`,
`:inconclusive` or `:corroborated`) comes from the evidence of its trials,
including a replay of a failing trial from its seed: see
[Evidence](evidence.md). The report is organised by verdict. The statuses:

| Status | Meaning |
|---|---|
| `:passed` | Every prediction held, and no serious condition was signalled |
| `:failed` | At least one prediction failed |
| `:errored` | A serious condition escaped a fixture or the body |
| `:exited` | The test left the run by a non-local exit (see `run`) |
| `:skipped` | Not run: `:skip`, the `skip-test` restart, or every trial skipped with `skip-trial` |
| `:pending` | Not run: `:pending` |

The examples on this page share these definitions:

```lisp
(defpackage #:example (:use #:cl #:cl-falsify))
(in-package #:example)

(defvar *table*)
(deffixture fresh-table (run)
  (let ((*table* (make-hash-table)))
    (funcall run)))
(defsuite tables :fixtures (fresh-table) :documentation "Hash table behaviour.")
(deftest stores (:suite tables :claim "a stored value can be read back")
  (setf (gethash :a *table*) 1)
  (expect-equal 1 (gethash :a *table*)))
(deftest counts (:suite tables :claim "COUNT is 2 after one insertion")
  (setf (gethash :a *table*) 1)
  (expect (= 2 (hash-table-count *table*)) "on purpose"))
(deftest later (:suite tables :pending "not written yet"))
```

---

## Suites

### defsuite

**Kind:** macro.

**Syntax:** `(defsuite name &key parent documentation fixtures)`

Define the suite NAME (a non-NIL, non-keyword symbol). PARENT names a
suite defined earlier; DOCUMENTATION is a string; FIXTURES is a list of
fixture names, applied around every test in the suite and its sub-suites.
Redefining a suite keeps its place in the run order. Returns NAME.

**Signals:** `invalid-argument` for a bad name, an unknown or repeated
option, options that aren't a plist, a parent not yet defined, or a
parent that would put the suite inside itself; `definition-during-run`.

```lisp
(defsuite slow-tables :parent tables :documentation "Tables too big to build quickly.")
=> SLOW-TABLES
```

### find-suite

**Kind:** function. **Syntax:** `(find-suite name &optional (errorp t))`

The `suite` named NAME. If there is none: `invalid-argument` with ERRORP,
otherwise NIL.

```lisp
(find-suite 'slow-tables)
=> #<SUITE SLOW-TABLES>
(find-suite 'no-such-suite nil)
=> NIL
```

### remove-suite

**Kind:** function. **Syntax:** `(remove-suite name)`

Remove the suite NAME, its tests and its sub-suites. Returns true if it
existed. **Signals:** `definition-during-run`.

```lisp
(remove-suite 'slow-tables)
=> T
(find-suite 'slow-tables nil)
=> NIL
```

### list-suites

**Kind:** function. **Syntax:** `(list-suites)`

Every suite, in definition order, as a fresh list.

```lisp
(mapcar #'suite-name (list-suites))
=> (TABLES)
```

### suite, suite-name, suite-parent, suite-documentation, suite-fixtures

**Kind:** structure type and its readers. **Syntax:** `(suite-name suite)`
and likewise.

A suite as `find-suite` returns it. Its slots can't be changed; redefine
the suite instead. `suite-fixtures` returns a fresh list.

```lisp
(let ((s (find-suite 'tables)))
  (list (suite-name s) (suite-parent s) (suite-documentation s) (suite-fixtures s)))
=> (TABLES NIL "Hash table behaviour." (FRESH-TABLE))
```

---

## Tests

### deftest

**Kind:** macro.

**Syntax:** `(deftest name (&key suite claim tags skip pending fixtures trials evidence) &body body)`

Define the test NAME. SUITE names a suite defined earlier; CLAIM is a
string saying what the test claims; TAGS is a list of non-keyword
symbols; SKIP and PENDING are T or a reason string, and the body isn't
run; FIXTURES is a list of fixture names, inside the suite's; TRIALS is how
many trials to run (by default `run`'s `:trials`, or 1); EVIDENCE, not
evaluated, is a plist of `:confidence` and `:max-failure-rate`, the
evidence a passing verdict needs (see [Evidence](evidence.md)). Within BODY,
`(return-from name)` ends the test normally. Redefining a test keeps its
place in the run order. Returns NAME.

**Signals:** `invalid-argument` (at macroexpansion for the name and the
option keys; at load time for the option values); `definition-during-run`;
the warning `suite-changed` when a test is redefined in another suite.

**Example:**

```lisp
(mapcar #'test-name (list-tests 'tables))
=> (STORES COUNTS LATER)
```

### find-test, remove-test, list-tests

**Kind:** functions.

- `(find-test name &optional (errorp t))`: the `test` named NAME, or NIL
  or `invalid-argument` as for `find-suite`.
- `(remove-test name)`: remove it; returns true if it existed.
  **Signals:** `definition-during-run`.
- `(list-tests &optional suite)`: the tests of SUITE and its sub-suites in
  run order (the suite's own tests in definition order, then each
  sub-suite's, in definition order); with no SUITE, every test in
  definition order. A fresh list.

```lisp
(find-test 'stores)
=> #<TEST STORES>
(find-test 'no-such-test nil)
=> NIL
(deftest scratch (:suite tables) (expect t))
(remove-test 'scratch)
=> T
(mapcar #'test-name (list-tests 'tables))
=> (STORES COUNTS LATER)
```

### test, test-name, test-suite, test-claim, test-tags, test-skip, test-pending, test-fixtures, test-evidence

**Kind:** structure type and its readers.

A test as `find-test` returns it. Its slots can't be changed; redefine the
test instead. `test-tags` and `test-fixtures` return fresh lists.

```lisp
(let ((s (find-test 'counts)))
  (list (test-name s) (test-suite s) (test-claim s) (test-tags s) (test-skip s)
        (test-fixtures s) (test-evidence s) (test-pending (find-test 'later))))
=> (COUNTS TABLES "COUNT is 2 after one insertion" NIL NIL NIL NIL "not written yet")
```

---

## Fixtures

### deffixture

**Kind:** macro.

**Syntax:** `(deffixture name (continuation) &body body)`

Define the fixture NAME. BODY runs around each test that uses it, with
CONTINUATION bound to a function of no arguments that runs the rest: the
inner fixtures and the test body. Fixtures run outermost first: the root
suite's, then each sub-suite's, then the test's own.

The continuation must be called exactly once. Calling it never or twice
makes the test `:errored` with `invalid-argument`. So does a test that
names a fixture nobody defined. Either way, the run goes on.

**Signals:** `invalid-argument` (bad name or continuation variable);
`definition-during-run`.

**Example:** the order fixtures run in.

```lisp
(defvar *log* '())
(deffixture outer (run) (push :outer-in *log*) (funcall run) (push :outer-out *log*))
(deffixture inner (run) (push :inner-in *log*) (funcall run) (push :inner-out *log*))
(defsuite logged :fixtures (outer))
(deftest logged-test (:suite logged :fixtures (inner)) (push :body *log*) (expect t))
(run 'logged :seed 1 :print nil)
(reverse *log*)
=> (:OUTER-IN :INNER-IN :BODY :INNER-OUT :OUTER-OUT)
```

---

## Predictions

Each expectation records a `prediction` in the current test and returns
T if it held, NIL if not. Outside a test, it records nothing and just
returns T or NIL:

```lisp
(list (expect (= 1 1)) (expect-equal 2 (+ 1 1)) (expect-values '(3 1) (floor 7 2))
      (expect-signals division-by-zero (/ 1 0)) (expect-no-signal (+ 1 1)))
=> (T T T T T)
```

DESCRIPTION, where accepted, is evaluated, and must be a string or NIL;
otherwise **signals** `invalid-argument`.

### expect

**Kind:** macro. **Syntax:** `(expect form &optional description)`

Predict that FORM is true. When FORM is a call to a function named by a
symbol, its arguments are evaluated once, in order, and recorded with the
prediction, so a failure shows them.

```lisp
(expect (< 1 2))
=> T
(expect (> 1 2) "one isn't bigger")
=> NIL
```

### expect-equal

**Kind:** macro. **Syntax:** `(expect-equal expected form &key (test #'equal) description)`

Predict that FORM's value equals EXPECTED's under TEST. EXPECTED is
evaluated first.

```lisp
(expect-equal "abc" (string-downcase "ABC") :test #'string=)
=> T
```

### expect-values

**Kind:** macro. **Syntax:** `(expect-values expected form &key (test #'equal) description)`

Predict that FORM returns exactly the values in the list EXPECTED,
compared one by one with TEST.

```lisp
(expect-values '(2 1) (floor 7 3))
=> T
(expect-values '(2) (floor 7 3))      ; FLOOR returns two values
=> NIL
```

### expect-signals

**Kind:** macro. **Syntax:** `(expect-signals type form &key description)`

Predict that FORM signals a condition of TYPE (a type specifier, not
evaluated), which is then handled. Any other serious condition from FORM
is handled too, and recorded as what happened instead.

```lisp
(expect-signals division-by-zero (/ 1 (identity 0)))
=> T
(expect-signals type-error (/ 1 (identity 0)))
=> NIL
```

### expect-no-signal

**Kind:** macro. **Syntax:** `(expect-no-signal form &key (type 'serious-condition) description)`

Predict that FORM returns without signalling a condition of TYPE (not
evaluated). A condition of TYPE is handled and recorded.

```lisp
(expect-no-signal (parse-integer "42"))
=> T
(expect-no-signal (parse-integer "x"))
=> NIL
```

### prediction, prediction-kind, prediction-form, prediction-passed-p, prediction-expected, prediction-actual, prediction-description

**Kind:** structure type and its readers.

| Reader | Value |
|---|---|
| `prediction-kind` | `:expect`, `:expect-equal`, `:expect-values`, `:expect-signals` or `:expect-no-signal` |
| `prediction-form` | The form, as written |
| `prediction-passed-p` | T or NIL |
| `prediction-expected` | The expected value, list of values or condition type |
| `prediction-actual` | A fresh list: a call's arguments (`expect`), the value (`expect-equal`), the values (`expect-values`), or the condition signalled, or `(:returned values)` |
| `prediction-description` | The description, or NIL |

```lisp
(deftest division (:claim "integer division")
  (expect (= 3 (floor 7 2)) "FLOOR rounds down")
  (expect-equal 2 (nth-value 1 (floor 7 2)) :description "wrong on purpose"))
(mapcar (lambda (p) (list (prediction-kind p) (prediction-form p) (prediction-passed-p p)
                          (prediction-expected p) (prediction-actual p) (prediction-description p)))
        (result-predictions (first (report-results (run 'division :seed 1 :print nil)))))
=> ((:EXPECT (= 3 (FLOOR 7 2)) T NIL (3 3) "FLOOR rounds down")
    (:EXPECT-EQUAL (EXPECT-EQUAL 2 (NTH-VALUE 1 (FLOOR 7 2))) NIL 2 (1) "wrong on purpose"))
```

---

## Running

### run

**Kind:** function.

**Syntax:** `(run designator &key (stream *standard-output*) (print t) debug seed trials log resume (replay t) evidence)`

Run the tests DESIGNATOR names: a test name, a suite name, `:all`, or a
list of these (duplicates run once). Print the report to STREAM (a
stream, T for `*standard-output*`, or NIL) unless PRINT is false, and
return the `report`. The report is also kept in `*last-report*` from the
start of the run.

- **SEED** (an integer; by default a fresh one, recorded in the report and
  printed in its summary) decides every trial's seed.
- **TRIALS** is how many trials each test runs (each design point of an
  experiment), unless the test sets its own `:trials`; by default 1.
- **LOG** and **RESUME** write each trial to a file as it finishes, and read
  logged trials back instead of running them again. See
  [run logs](experiments.md#run-logs).
- **REPLAY** (by default true) replays the first failing trial at each
  failing design point once, from its seed, to tell `:falsified` from
  `:flaky`. **EVIDENCE**, a plist of `:confidence` and
  `:max-failure-rate`, applies to tests that don't give their own. See
  [Evidence](evidence.md).

- **Without DEBUG**, every serious condition from a fixture or test body is
  recorded and the run goes on. That includes `storage-condition` from
  stack exhaustion: the handler unwinds before doing any work.
- **With DEBUG**, conditions go to the debugger or the caller's handlers,
  where the restarts `retry-trial`, `skip-trial`, `skip-test` and
  `abort-run` are available.
- **A non-local exit** (`throw`, `return-from`, `go`) from a test to a point
  outside the run can't be stopped portably: CLHS 5.2 abandons every exit
  point between the origin and the target. The test is recorded as
  `:exited` in the report, which stays incomplete, and the exit proceeds.
  Find the record with `last-report`.

**Signals:** `invalid-argument` for a designator that names nothing, or
names both a test and a suite, a bad STREAM, SEED, TRIALS, LOG or EVIDENCE, a log
problem (see run logs), or a bad `*retry-limit*`; `definition-during-run`
if a test defines things.

**Example:**

```lisp
(run 'tables :seed 1)
```

```text
cl-falsify: 3 tests, 2 trials: 1 passed, 1 failed, 0 errored, 0 exited, 0 skipped, 1 pending; seed 1; 0.024 s
Verdicts: 1 falsified, 0 flaky, 0 inconclusive, 1 corroborated
Falsified:
  COUNTS  COUNT is 2 after one insertion
    (= 2 (HASH-TABLE-COUNT *TABLE*)), with arguments 2 1  (on purpose)
    replayed from its seed: failed the same way
Pending:
  LATER
    not written yet
=> #<REPORT 3 tests: 1 passed, 1 failed>
```

### retry-trial, skip-test, abort-run

**Kind:** restarts, and functions that invoke them.

**Syntax:** `(retry-trial &optional condition)`, likewise for the others.

Like CL's `abort`, each function invokes the restart of its name that is
visible for CONDITION, and **signals** `control-error` if there is none
(outside a run).

| Restart | Effect |
|---|---|
| `retry-trial` | Run the current trial again, with the same seed; its result replaces the attempt's |
| `skip-trial` | Record the current trial as `:skipped` and go on to the next (see [Experiments](experiments.md#skip-trial)) |
| `skip-test` | Record the current test as `:skipped`, reason "skipped from the debugger" |
| `abort-run` | Stop the run, keeping the results so far; the report is incomplete |

These restarts leave the test by a non-local exit too, but mark it as
their own first, so it isn't recorded as `:exited`.

**Example:** retry a test that fails once.

```lisp
(defvar *tries* 0)
(deftest flaky (:claim "passes on the second try")
  (when (< (incf *tries*) 2) (error "first try fails"))
  (expect t))
(handler-bind ((error #'retry-trial))
  (run 'flaky :debug t :print nil))
=> #<REPORT 1 test: 1 passed, 0 failed>
```

### \*retry-limit\*

**Kind:** variable. **Default:** 100.

The most times `retry-trial` may run one trial again. A test body
can find and invoke the restart itself, so without a limit it could loop
forever. Past the limit, the trial is `:errored` with `retry-limit-reached`.
Must be a non-negative integer.

```lisp
(deftest retries-forever (:claim "never gets past its first line")
  (retry-trial)
  (expect t))
(let* ((*retry-limit* 3)
       (r (first (report-results (run 'retries-forever :seed 1 :print nil)))))
  (list (result-status r) (type-of (result-condition r))))
=> (:ERRORED RETRY-LIMIT-REACHED)
```

### \*last-report\*, last-report

**Kind:** variable, and a function returning it.

The report of the most recent run, finished or not.

```lisp
(list (eq *last-report* (last-report)) (report-designator (last-report)))
=> (T RETRIES-FOREVER)
```

---

## Results

### result, result-name, result-suite, result-claim, result-status, result-seed, result-trials, result-trial-count, result-predictions, result-failed-predictions, result-condition, result-phase, result-elapsed, result-reason

**Kind:** structure type and its readers.

| Reader | Value |
|---|---|
| `result-name`, `result-suite`, `result-claim` | From the test |
| `result-status` | One of the statuses above |
| `result-seed` | The test's seed in this run, or NIL if it wasn't run |
| `result-trials` | A fresh list of its `trial`s, in run order |
| `(result-trial-count result &optional status)` | How many trials, or how many with STATUS |
| `result-predictions` | A fresh list of the predictions of the **representative trial**: the first with the test's status (or the last trial) |
| `result-failed-predictions` | A fresh list of those that failed |
| `result-condition` | The serious condition, for `:errored` and `:exited`: the representative trial's, or one from an experiment hook |
| `result-phase` | `:fixture`, `:hook` or `:body`, for `:errored` and `:exited` |
| `result-elapsed` | Seconds spent in its trials, as a double float |
| `result-reason` | The reason string, for `:skipped` and `:pending` |

A result's verdict and evidence are read with `result-verdict` and
`result-evidence`, documented in [Evidence](evidence.md).

**Example:**

```lisp
(defvar *report* (run 'tables :seed 1 :print nil))
(let ((r (second (report-results *report*))))
  (list (result-name r) (result-status r) (result-claim r)))
=> (COUNTS :FAILED "COUNT is 2 after one insertion")
```

---

## Reports

### report, report-designator, report-seed, report-trial-count, report-results, report-complete-p, report-elapsed, report-implementation, report-counts, report-status-results, report-passed-p

**Kind:** structure type and functions.

| Function | Value |
|---|---|
| `report-designator` | What was run |
| `report-seed` | The run's seed |
| `report-trial-count` | The number of trials in it |
| `report-results` | A fresh list of the results, in run order |
| `report-complete-p` | True if every test was run (false after `abort-run` or a non-local exit) |
| `report-elapsed` | Seconds |
| `report-implementation` | The Lisp implementation and version, as a string |
| `report-counts` | A plist of the number of results with each status |
| `(report-status-results report status)` | The results with STATUS. **Signals** `invalid-argument` for an unknown status |
| `report-passed-p` | True if the run finished and no test failed, errored or exited. Skipped and pending tests don't count against it. A flaky test fails the run too, since its status is `:failed` or `:errored` |

`report-verdict-counts` and `report-verdict-results`, the counterparts by
verdict, are documented in [Evidence](evidence.md).

```lisp
(report-counts *report*)
=> (:PASSED 1 :FAILED 1 :ERRORED 0 :EXITED 0 :SKIPPED 0 :PENDING 1)
```

### print-report

**Kind:** function. **Syntax:** `(print-report report &optional (stream *standard-output*))`

Print a summary line (tests, trials, counts by status, the run's seed and
the time) and a line of counts by verdict. Then come sections for the
falsified, flaky and inconclusive tests. Each test in them is shown with
its failed predictions or its condition (and in which phase), and with its
evidence: the failure rate and its interval for a flaky test, the bound
and the trials still needed for an inconclusive one, the failing design
points and factor effects for an experiment, and what its replay showed.
For a test with several trials or with factors, a line gives how many
trials had its status, and the index, seed and factors of the first, which
`replay-trial` replays. Further sections list tests that left the run,
errors in experiment hooks, skipped and pending tests, and tests that
passed without making any prediction: nothing could have falsified them.
User values are printed with limits (10 items, 4 levels), and a value
whose printing fails is shown as `#<unprintable TYPE: CONDITION-TYPE>`
instead of stopping the report. Returns REPORT.

```lisp
(print-report (run '(stores later) :seed 1 :print nil))
```

```text
cl-falsify: 2 tests, 1 trial: 1 passed, 0 failed, 0 errored, 0 exited, 0 skipped, 1 pending; seed 1; 0.012 s
Verdicts: 0 falsified, 0 flaky, 0 inconclusive, 1 corroborated
Pending:
  LATER
    not written yet
```

### report-sexp

**Kind:** function. **Syntax:** `(report-sexp report &key thresholds)`

The report as plain data (lists, keywords, strings, numbers, T and NIL)
that prints readably and reads back under standard syntax with
`*read-eval*` false. Names are package-qualified strings. Every string is
a `(simple-array character (*))`, since some implementations print base
strings with non-standard syntax (SBCL's `#A`).

The top level is `(:report 3 :seed … :trials … :complete … :passed …
:elapsed … :implementation … :counts … :verdicts … :results …)`. Each
result carries its verdict, its evidence (p-values and bounds as double
floats) and its trials, each trial with its seed, factors, events and
predictions. Format 3 added `:verdicts`, `:verdict` and `:evidence`.

With THRESHOLDS (a plist, merged over `*thresholds*`), the data ends with
`:thresholds`, every limit, and `:violations`, as `check-thresholds`
returns them (see [ASDF integration](asdf.md)). Readers that look keys up
with `getf` are unaffected, so the format number stays 3.

```lisp
(second (getf (report-sexp *report*) :results))
=> (:NAME "EXAMPLE::COUNTS" :SUITE "EXAMPLE::TABLES" :CLAIM "COUNT is 2 after one insertion"
    :STATUS :FAILED :SEED 15461182274175703062 :ELAPSED 0.0d0 :CONDITION NIL :PHASE NIL
    :REASON NIL :VERDICT :FALSIFIED
    :EVIDENCE (:CONFIDENCE 0.95d0 :TRIALS 1 :FAILURES 1
               :FAILURE-RATE-INTERVAL (0.20654931437723745d0 1.0d0) :UPPER-BOUND 1.0d0
               :MAX-FAILURE-RATE NIL :TRIALS-NEEDED NIL
               :REPLAY (:OUTCOME :REPRODUCED :INDEX 0 :SEED 1090897964265348365)
               :POINTS ((:FACTORS NIL :TRIALS 1 :FAILURES 1 :VERDICT :FALSIFIED :REPLAY :REPRODUCED))
               :EFFECTS NIL)
    :TRIALS ((:INDEX 0 :SEED 1090897964265348365 :STATUS :FAILED :ELAPSED 0.0d0
              :FACTORS NIL :EVENTS NIL
              :PREDICTIONS ((:KIND :EXPECT :PASSED NIL :FORM "(= 2 (HASH-TABLE-COUNT *TABLE*))"
                             :EXPECTED "NIL" :ACTUAL ("2" "1") :DESCRIPTION "on purpose"))
              :CONDITION NIL :PHASE NIL :RESTORED NIL)))
```
