# Instrumentation and fault localisation

Where in the code a failure comes from.

- **`instrumenting`** puts a probe into each branch of the functions
  defined in a system's source files, runs some code, and puts the
  original definitions back.
- Every trial that runs inside it records the locations it reached: its
  **spectrum** (`trial-coverage`).
- **`rank-locations`** ranks the locations by how strongly reaching them
  goes with failing, by one of three formulas: **Tarantula**, **Ochiai** or
  **DStar**.
- **`hypothesize-locations`** turns the top-ranked locations into
  hypotheses in a [diagnosis](diagnosis.md), to be tested like any other.

**What is instrumented.** The source files are read again with the
standard reader, following `in-package`. Each top-level `defun` and
`defmethod` that is defined in the image gets a probe at its entry. It
also gets one in each branch of these forms in its body:

- `if`, `when` and `unless`, with a probe for the branch not taken too;
- each clause of `cond`, `case`, `ecase`, `ccase`, `typecase`,
  `etypecase` and `ctypecase`, and a probe for "no clause taken" where a
  `cond`, `case` or `typecase` has no default clause;
- each operand of `and` and `or` after the first;
- each clause of `handler-case`, including `:no-error`.

Forms are not macroexpanded. The walker enters only the positions that a
table says are evaluated, so a probe never ends up in data, such as a
macro's argument that it quotes. A form whose operator the tables don't
describe is left whole, and its operator is listed by
`instrumentation-opaque-operators`. Describe your own macros with
`define-evaluated-positions`.

**Putting the originals back.** For a function, its original function
object is kept and restored with `(setf fdefinition)`. For a method, the
original method object is kept and swapped back with `remove-method` and
`add-method`. The originals are restored in an `unwind-protect`, so after
an error or a throw too. An instrumented function object kept somewhere
afterwards still runs, but records nothing.

**Limits.**
- The source files should be the ones that were loaded. If a file has
  changed since, its new definitions run while instrumented.
- Callers that inlined a function keep the uninstrumented code.
- Macros aren't instrumented, because their expansions are already
  compiled into their callers.
- `defun`s inside a `let` (closures) aren't instrumented, nor are local
  functions given probes at their entries. Their branches are probed only
  if they are inside an instrumented definition.
- Lambda-list default forms and places (in `setf`, `incf` and the like)
  aren't entered.
- Only trials record coverage, and only in the thread that runs the
  trial.
- A file is read with standard syntax and `*read-eval*` false. A file that
  needs another readtable, or uses `#.`, can't be read, and
  `instrumentation-error` says where.
- An implementation's records of where a function was defined may not
  survive the swap and the restore. In SBCL 2.6.11 they do (checked with
  `sb-introspect`), but `generic-function-methods` may then list a generic
  function's methods in another order, which the standard leaves
  unspecified anyway. In LispWorks 8.1.2 (checked with
  `dspec:find-dspec-locations`), a function's record survives unchanged.
  The original method objects come back, in another order. But a method's
  records keep an extra entry, listed first, added when the instrumented
  method was installed. It names the file that was being loaded when the
  instrumentation ran, so the editor's Find Source may go there first.

**The formulas.** For a location, f and p count the failing and passing
trials that reached it, and F and P count all the failing and passing
trials:

| Formula | Score | Source |
|---|---|---|
| Tarantula | (f/F) / (p/P + f/F) | Jones, Harrold and Stasko, ICSE 2002; Jones and Harrold, ASE 2005 |
| Ochiai | f / √(F (f + p)) | Abreu, Zoeteweij and van Gemund, 2006 |
| DStar | f^* / (p + (F − f)), with * = 2 by default | Wong, Debroy, Gao and Li, 2014 |

Tarantula and DStar give exact rationals. Ochiai gives a double-float, but
is ranked by its exact square, so tied scores are real ties. A location's
**rank** counts the locations scoring at least as high as it does, itself
included. Tied locations therefore share the worst position, as Jones and
Harrold rank statements.

**Checked against the published example.** The self-tests check the
following against Figure 1 of Jones and Harrold (ASE 2005), read on
2026-12-03:

- Tarantula's values and ranks for the 13 statements of `mid()`, under its
  six tests. The figure's coverage marks don't survive text extraction,
  so the counts were worked out from the program; the published ranks
  agree with them exactly.
- The same `mid()`, ported to Lisp and instrumented. Its branches score
  5/6, 5/7, 5/8 and 1/2, which are the published values of statements 7,
  6, 4 and 1.

Ochiai and DStar are checked against their definitions, as Zou, Liang,
Xiong, Ernst and Zhang state them (TSE 2019).

The examples on this page use this file, `/tmp/ex/mid.lisp`:

```lisp
(in-package #:example)

(defun mid (x y z)                      ; Jones, Harrold and Stasko's, with its fault
  (let ((m z))
    (if (< y z)
        (if (< x y)
            (setf m y)
            (when (< x z)
              (setf m y)))              ; should be (setf m x)
        (if (> x y)
            (setf m y)
            (when (> x z)
              (setf m x))))
    m))
```

and these definitions:

```lisp
(defpackage #:example (:use #:cl #:cl-falsify))
(in-package #:example)
(load "/tmp/ex/mid.lisp")
(defparameter *file* #p"/tmp/ex/mid.lisp")
(defun true-mid (x y z) (second (sort (list x y z) #'<)))
(defexperiment mid-cases (:factors ((input '((3 3 5) (1 2 3) (3 2 1) (5 5 5) (5 3 4) (2 1 3)))))
  (expect-equal (apply #'true-mid input) (apply #'mid input)))
(deftest mid-drawn (:trials 60)
  (with-factors ((x (integers 1 5)) (y (integers 1 5)) (z (integers 1 5)))
    (expect-equal (true-mid x y z) (mid x y z))))
```

---

## Instrumenting

### instrumenting, call-with-instrumentation

**Kind:** macro and function.

**Syntax:** `(instrumenting (sources &key functions) &body body)`,
`(call-with-instrumentation sources thunk &key functions)`

Instrument the definitions read from SOURCES, run BODY (or call THUNK),
and put the original definitions back, whether BODY returns or exits.
Returns BODY's values.

- SOURCES is evaluated. It is a pathname (a file), a string or symbol (an
  ASDF system, whose Lisp source files are all read), or a list of these.
- FUNCTIONS, if given, lists the names of the only definitions to
  instrument.

Definitions are read and instrumented first, then installed one by one.
If installing one fails, those already installed are put back before the
error is signalled. A definition that appears twice is instrumented once,
from its later occurrence, since that is the one the image has.

Instrumentations nest. Trials record the locations of every active one.

**Signals** `instrumentation-error` in these cases:

- a source can't be found or read;
- a package named by `in-package` doesn't exist;
- a definition can't be installed, including a method the image doesn't
  have;
- an original can't be put back.

Also `invalid-argument` for a SOURCES element or FUNCTIONS of the wrong
type.

```lisp
(instrumenting (*file*)
  (instrumentation-definitions (current-instrumentation)))
=> (MID)
```

### current-instrumentation

**Kind:** function. **Syntax:** `(current-instrumentation)`

The innermost active instrumentation, or NIL outside `instrumenting`.

```lisp
(current-instrumentation)
=> NIL
(instrumenting (*file*)
  (length (instrumentation-definitions (current-instrumentation))))
=> 1
```

### instrumentation, instrumentation-locations, instrumentation-definitions, instrumentation-skipped, instrumentation-opaque-operators

**Kind:** structure type and its readers.

| Reader | Value |
|---|---|
| `instrumentation-locations` | A fresh list of its locations, by number |
| `instrumentation-definitions` | The names of the definitions instrumented, in source order (a generic function's name once per method) |
| `instrumentation-skipped` | The definitions found but not instrumented, as `(name . reason)`: not defined in the image, a macro, defined again later, and so on |
| `instrumentation-opaque-operators` | The macros and special operators whose forms were left whole, because no table describes their evaluated positions |

```lisp
(instrumenting (*file*)
  (fourth (instrumentation-locations (current-instrumentation))))
=> #<LOCATION 3 the else branch of the IF (< X Y) in MID (mid.lisp, line 3)>
```

### location, location-number, location-definition, location-kind, location-operator, location-ordinal, location-form, location-file, location-line, location-description, location-instrumentation

**Kind:** structure type and its readers.

| Reader | Value |
|---|---|
| `location-number` | Its number in its instrumentation, from 0 in source order |
| `location-definition` | The name of the function or generic function it is in |
| `location-kind` | `:entry`; `:then` or `:else` (of an `if`); `:body` or `:skipped` (of a `when` or `unless`); `:clause` or `:none` (no clause taken); `:operand` (of `and` or `or`); `:handler` (a `handler-case` clause) |
| `location-operator` | `if`, `cond` and so on, or NIL for `:entry` |
| `location-ordinal` | The clause or operand number, from 1, or NIL |
| `location-form` | The branch's test, clause keys, operand or condition type, as text (at most 60 characters) |
| `location-file`, `location-line` | The source file, and the line the definition starts on |
| `location-description` | All of that in words |
| `location-instrumentation` | Its instrumentation |

```lisp
(instrumenting (*file*)
  (location-description (fifth (instrumentation-locations (current-instrumentation)))))
=> "the body of the WHEN (< X Z) in MID (mid.lisp, line 3)"
```

### trial-coverage, trial-instrumented-p

**Kind:** functions. **Syntax:** `(trial-coverage trial)`, `(trial-instrumented-p trial)`

`trial-instrumented-p` is true if the trial ran inside `instrumenting`.
`trial-coverage` returns a fresh list of the locations the trial reached,
in order of their instrumentations and numbers. It is empty for a trial
that wasn't instrumented. Coverage isn't written to run logs, so a
restored trial has none.

```lisp
(instrumenting (*file*)
  (let ((tr (sixth (result-trials (first (report-results (run 'mid-cases :print nil)))))))
    (list (trial-instrumented-p tr) (mapcar #'location-number (trial-coverage tr)))))
=> (T (0 1 3 4))
```

### define-evaluated-positions, evaluated-positions

**Kind:** macro and function.

**Syntax:** `(define-evaluated-positions operator &rest pattern)`,
`(evaluated-positions operator)`

`define-evaluated-positions` describes the evaluated positions of the
macro OPERATOR, so that `instrumenting` can probe the branches inside its
forms. It returns OPERATOR. PATTERN describes the macro's arguments, in
order:

| Element | Describes |
|---|---|
| `:form` | one evaluated form |
| `:skip` | one element that isn't evaluated |
| `:body` | every remaining element is a form; declarations are left alone |
| `:skip-rest` | the remaining elements aren't evaluated |
| `:bindings` | one element, a `let`-style list of `var` or `(var [init-form])` |
| `(p ...)` | one element that is a list, described by the pattern `(p ...)` |
| `(:repeat p ...)` | the elements `p ...` (each `:form`, `:skip` or a list) again and again, until the arguments run out |

Arguments left over when a pattern runs out aren't entered.

`evaluated-positions` returns OPERATOR's pattern and whether it has one.
For the operators the walker handles itself (the branching forms,
`function`, `lambda`, `flet`, `labels`, `macrolet`, `symbol-macrolet`,
`loop` and `declare`), the pattern is `:walked`. Only a `loop` whose
arguments are all compound forms is entered; the extended `loop` is left
whole.

**Signals** `invalid-argument`, at macroexpansion, for an OPERATOR in
`common-lisp` (cl-falsify describes those itself) or a malformed PATTERN.

```lisp
(defmacro with-retries ((var count) &body body) `(dotimes (,var ,count) ,@body))
(define-evaluated-positions with-retries (:skip :form) :body)
=> WITH-RETRIES
(evaluated-positions 'let)
=> (:BINDINGS :BODY), T
(evaluated-positions 'when)
=> :WALKED, T
```

---

## Ranking locations

### suspiciousness

**Kind:** function.

**Syntax:** `(suspiciousness formula failed passed total-failed total-passed &key (stars 2))`

The suspiciousness of a location reached by FAILED of TOTAL-FAILED failing
trials, and by PASSED of TOTAL-PASSED passing trials. FORMULA is
`:tarantula`, `:ochiai` or `:dstar` (with exponent STARS), or a function
of the same four counts.

The edge cases are defined:

- a location no failing trial reached scores zero;
- Tarantula with no passing trials at all counts p/P as 0;
- DStar gives `:infinity` for a location reached by every failing trial
  and by no passing one.

**Signals** `invalid-argument` for an unknown formula, counts that aren't
non-negative integers no greater than their totals, or a STARS that isn't
a positive integer.

```lisp
(suspiciousness :tarantula 1 1 1 5)
=> 5/6
(suspiciousness :ochiai 1 1 1 5)
=> 0.7071067811865476d0
(suspiciousness :dstar 1 1 1 5)
=> 1
(suspiciousness :dstar 1 0 1 5)
=> :INFINITY
```

### rank-locations

**Kind:** function. **Syntax:** `(rank-locations source &key (formula :ochiai) (stars 2))`

Rank locations by FORMULA (see `suspiciousness`), most suspicious first.
SOURCE is a result, a list of trials, or a diagnosis; only its trials that
ran inside `instrumenting` and weren't skipped count. Every location of
the instrumentations those trials ran under is ranked, and those no trial
reached come last. Returns a list of plists `(:location l :score s :rank r
:failed f :passed p)`. Equal scores keep the locations' order.

FORMULA may be a function of the four counts. It must return a real or
`:infinity`.

**Signals** `invalid-argument` for a SOURCE that isn't one, for one with no
instrumented trials or no failing trial, or for a function FORMULA that
returns anything else.

```lisp
(instrumenting (*file*)
  (subseq (rank-locations (first (report-results (run 'mid-cases :print nil))) :formula :tarantula) 0 3))
=> ((:LOCATION #<LOCATION 4 the body of the WHEN (< X Z) in MID (mid.lisp, line 3)>
     :SCORE 5/6 :RANK 1 :FAILED 1 :PASSED 1)
    (:LOCATION #<LOCATION 3 the else branch of the IF (< X Y) in MID (mid.lisp, line 3)>
     :SCORE 5/7 :RANK 2 :FAILED 1 :PASSED 2)
    (:LOCATION #<LOCATION 1 the then branch of the IF (< Y Z) in MID (mid.lisp, line 3)>
     :SCORE 5/8 :RANK 3 :FAILED 1 :PASSED 3))
```

With `:ochiai` the top three score 0.7071067811865476d0,
0.5773502691896257d0 and 0.5d0; with `:dstar`, 1, 1/2 and 1/3.

---

## Locations as hypotheses

### hypothesize-locations

**Kind:** function. **Syntax:** `(hypothesize-locations diagnosis &key (formula :ochiai) (top 3) (stars 2))`

Rank the locations reached by DIAGNOSIS's observations, and state a
hypothesis in DIAGNOSIS for each of the TOP most suspicious, plus any tied
with the last of them. Locations that score zero, or that already have a
hypothesis, are left out. Returns the new hypotheses, most suspicious
first.

Each hypothesis is named `:location-n`, after its location's number, and
says the defect is at its location. It predicts that **a trial that
doesn't reach the location passes**, and makes no claim about a trial
that does reach it, since a defect can be reached without causing a
failure. A location that some failing observation didn't reach is
therefore refuted at once.

The trials that ranked a location don't also count as support for it: the
hypothesis is `:untested` until `test-hypothesis` runs new trials. Those
trials need coverage, so test it inside the same `instrumenting` form that
produced the observations.

**Signals** `invalid-argument` as `rank-locations` does, for a TOP that
isn't a positive integer, and, from `test-hypothesis`, for a location
hypothesis tested outside its `instrumenting` form.

```lisp
(instrumenting (*file*)
  (let ((d (make-diagnosis (last-failure 'mid-drawn (run 'mid-drawn :seed 3 :print nil)))))
    (hypothesize-locations d :top 2)
    (test-hypothesis d :location-4 :experiment (more-trials 40))
    (print-diagnosis d)))
```

prints

```text
Diagnosis of MID-DRAWN (seed 2582511103501166716)
Observations: 60 trials, 4 failed
  first failure: trial 4, seed 12622785297024091144, with X = 3, Y = 2, Z = 4
    (EXPECT-EQUAL (TRUE-MID X Y Z) (MID X Y Z)): expected 3, got 2
1. Hypothesis :LOCATION-4: the defect is at the body of the WHEN (< X Z) in MID (mid.lisp, line 3) (Ochiai 0.667, rank 1 of 11)
   Prediction: a trial that doesn't reach the body of the WHEN (< X Z) in MID (mid.lisp, line 3) passes
   Agrees with all 51 observations
2. Hypothesis :LOCATION-3: the defect is at the else branch of the IF (< X Y) in MID (mid.lisp, line 3) (Ochiai 0.459, rank 2 of 11)
   Prediction: a trial that doesn't reach the else branch of the IF (< X Y) in MID (mid.lisp, line 3) passes
   Agrees with all 41 observations
   Experiment 1 on hypothesis 1: 40 new trials: 36 trials, and 4 more it makes no claim about
     prediction held in all 36; it fails at most 8.0% of the time (95% bound): supported
Conclusion: :LOCATION-4 (1) supported
```

### instrumentation-error

See [Conditions and restarts](conditions.md#instrumentation-error).
