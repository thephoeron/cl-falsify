# Delta debugging

Reducing a failure's cause to what matters.

- **`ddmin`** (Zeller and Hildebrandt, TSE 2002), as the standalone
  version in Zeller's *Debugging Book*. It removes chunks of the input,
  halving their size when none can go, until the input is **1-minimal**:
  removing any one element makes it stop failing.
- **`dd`**, the book's general form, works on subsets of the input's
  elements, in one of three modes:
  - `:minimize`: the smallest failing input;
  - `:maximize`: **ddmax** (Kirschner et al., 2020), the largest passing
    input;
  - `:difference`: **isolation**, a passing and a failing input whose
    difference is 1-minimal.

  `ddmax` is the maximize mode on its own.
- **`hdd`** (after Misherghi and Su, ICSE 2006) reduces an s-expression
  level by level, keeping the positions that standard forms need.
- **`failure-oracle`** turns an ordinary function into a test function,
  using the book's rule for "fails the same way": the same condition type
  and message.
- **`reduce-trial`** reduces a factor of a failing trial. Each candidate
  runs as a trial of the test with the same seed, and the result can go
  into a [diagnosis](diagnosis.md) as a hypothesis.

A **test function** takes a candidate and returns `:pass`, `:fail` or
`:unresolved`. Only `:fail` counts as failing. An unresolved outcome is
usually a different failure, and is treated like a pass, so a reduction
can't drift to another bug. As the book notes, the function must be
deterministic.

**Change isolation**, which isolates the changes between two versions of
a program that cause a failure, is postponed until child-image runs
exist. It would have to load mixtures of the two versions into the
running image. (Colin's decision, 2026-12-03.)

**Checked against the book.** The examples below are the book's, ported
to Lisp (its code is MIT-licensed). Every value and test count shown is
the one the book publishes, from the chapter "Reducing Failure-Inducing
Inputs", read on 2026-12-03:

- `mystery` reduces to `"()"` in 17 tests with `ddmin`, and in 25 with
  `dd`;
- `ddmax` drops only the first parenthesis;
- the 1-minimal difference is `"("`;
- `remove_html_markup('"x > y"')` reduces to `'">'` in 10 tests;
- `eval('1 + 2 * 3 / 0')` gives `'3/0'`, the difference `(' 3 ', ' 3 /0',
  '/0')`, and the maximum `'1 + 2 * 3  '`.

The self-tests check all of these. They also check the guarantees
(1-minimality, 1-maximality, and that a difference passes on one side and
fails on the other) over random inputs, drawn by cl-falsify itself.

The examples on this page use:

```lisp
(defpackage #:example (:use #:cl #:cl-falsify))
(in-package #:example)

(defun mystery (inp)                    ; the book's: fails if a ( comes before a )
  (let ((x (position #\( inp)) (y (position #\) inp)))
    (when (and x y (< x y)) (error "Invalid input"))))
(defparameter *input* "V\"/+!aF-(V4EOz*+s/Q,7)2@0_")    ; the book's failing input
```

---

## Reducing sequences

### ddmin

**Kind:** function. **Syntax:** `(ddmin input test)`

Reduce INPUT, a string, vector or proper list, to a 1-minimal failing
subsequence. TEST is called with candidates of INPUT's kind. The algorithm
starts at granularity 2 and tries only complements. A failing complement
is adopted, and the granularity drops by one, to no less than 2. When no
complement fails, the granularity doubles, until it equals the input's
length. Returns the reduced input and the number of tests run, counting
the first, of INPUT itself.

**Signals** `reduction-error` if INPUT doesn't fail, and
`invalid-argument` for an INPUT that isn't a sequence or a TEST that
returns anything else.

```lisp
(ddmin *input* (failure-oracle #'mystery *input*))
=> "()", 17
(ddmin '(1 2 3 4 5 6 7 8) (lambda (xs) (if (and (find 3 xs) (find 7 xs)) :fail :pass)))
=> (3 7), 15
```

### dd, ddmax

**Kind:** functions.

**Syntax:** `(dd input test &key (mode :minimize))`, `(ddmax input test)`

The book's DD, over subsets of INPUT's elements, which keep their order
and INPUT's kind. The passing candidate starts empty, and the failing one
as INPUT. At each step the elements between them are split into N nearly
equal parts, the longer first, and four moves are tried in order. When
N = 2, the first two moves are:

1. reduce the failing input to its part plus the passing input;
2. increase the passing input to the failing one minus the part.

At any N, the other two are:

3. reduce the failing input to its complement;
4. increase the passing input by the part.

`:minimize` makes only the reducing moves, `:maximize` only the
increasing ones, and `:difference` all four. A success drops the
granularity (to 2 after a subset move, by one after a complement move)
and starts the next round at the part that worked, as the book's version
does. Otherwise the granularity doubles, up to the size of the difference.

Outcomes are cached, so no candidate is tested twice. `dd` returns the
passing input, the failing input, their difference, and the number of
tests run. `ddmax` returns the passing input of `:maximize` and the test
count.

**Signals** `reduction-error` if INPUT doesn't fail or the empty input
fails. As in the book, the empty input may be unresolved: `eval('')` is a
syntax error, yet the book maximizes that example. Also `invalid-argument`
for a bad INPUT, TEST or MODE.

```lisp
(dd *input* (failure-oracle #'mystery *input*))
=> "", "()", "()", 25
(ddmax *input* (failure-oracle #'mystery *input*))
=> "V\"/+!aF-V4EOz*+s/Q,7)2@0_", 9
(dd *input* (failure-oracle #'mystery *input*) :mode :difference)
=> "z*+s/Q,7)2@0_", "(z*+s/Q,7)2@0_", "(", 10
```

I didn't see the book's `dd` source verbatim; it is written from the
chapter's description. Its published outputs match on all three examples,
which makes a mismatch in the details unlikely but doesn't rule one out.
The book publishes no test counts for the maximize and difference runs,
so the counts shown for those (9 and 10) are unchecked.

---

## Reducing s-expressions

### hdd

**Kind:** function. **Syntax:** `(hdd form test &key (keep-heads t) (repeat t))`

Reduce the s-expression FORM by removing elements of its lists, one level
of the tree at a time, top down. At each level it first tries removing
every removable node at once, then runs `ddmin` over them.

- **What stays.** With KEEP-HEADS, the first element of a list that starts
  with a symbol (an operator) stays. The positions that standard forms
  need always stay: the bindings of `let`, `let*`, `flet`, `labels`,
  `macrolet` and `symbol-macrolet`; the name and lambda list of `defun`
  and `defmacro`; the lambda list of `lambda`; and so on. Their contents
  can still be reduced. Dotted lists are left whole.
- **Repeating.** With REPEAT, passes continue until one removes nothing.

Returns the reduced form and the number of tests run. **Signals**
`reduction-error` if FORM doesn't fail, and `invalid-argument` for a
circular FORM or a bad TEST.

```lisp
(hdd '(defun f (x) (let ((a 1) (b 2)) (print a) (car x) (print b)))
     (lambda (form) (if (find 'car (alexandria:flatten form)) :fail :pass)))
=> (DEFUN F (X) (LET () (CAR))), 10
(hdd '(progn (print 1) (list (car x) 2))
     (lambda (form) (if (find 'car (alexandria:flatten form)) :fail :pass))
     :keep-heads nil)
=> (((CAR))), 17
```

---

## Failing the same way

### failure-oracle

**Kind:** function. **Syntax:** `(failure-oracle function input &key (match :message))`

A test function made from FUNCTION, an ordinary function of one argument.
FUNCTION is called on INPUT first, to see how it fails. For a candidate,
the test is:

- `:pass` if FUNCTION returns;
- `:fail` if it signals a serious condition that matches the first one;
- `:unresolved` if it signals any other.

MATCH says what matches:

- `:message`: the same condition type and message, as in the book;
- `:type`: the same type;
- a function of the new condition and the first, true for a match.

**Signals** `reduction-error` if FUNCTION doesn't fail on INPUT. Messages
that include changing details, such as SBCL's division-by-zero message,
which names the operands, need `:type` or a function.

```lisp
(let ((oracle (failure-oracle #'mystery *input*)))
  (list (funcall oracle "()") (funcall oracle ")(") (funcall oracle 42)))
=> (:FAIL :PASS :UNRESOLVED)      ; 42 signals a type error, not "Invalid input"
```

---

## Reducing a failing trial

### reduce-trial

**Kind:** function. **Syntax:** `(reduce-trial result factor &key (algorithm :ddmin) (match :message) trial diagnosis name)`

Reduce the value of FACTOR in a failing trial of RESULT: its first
failing trial, unless TRIAL names one of its trials.

- **How a candidate runs.** Each candidate value runs as a trial of the
  test, with the trial's seed and its other factors as they were.
  - For a factor drawn with `with-factors`, the candidate replaces the
    drawn value. The draw still happens, so later draws don't change.
  - For a design factor of an experiment, the candidate is set in the
    design point.
- **Outcomes.** A candidate is `:fail` if the trial fails the same way.
  With MATCH `:message`, that is the same status plus the same condition
  type and message, or the same failed predictions. With `:type`, it is
  the same status and condition type. MATCH can also be a function of the
  original and new trials. A candidate is `:pass` if the trial passes, and
  `:unresolved` otherwise.
- **ALGORITHM** is `:ddmin` (the factor's value must be a sequence) or
  `:hdd` (any tree).

Returns the reduced value and a plist `(:tests n :factor f :original value
:trial index :algorithm a :hypothesis name :trials list)`. TRIALS holds
every trial the reduction ran, in order.

With DIAGNOSIS, a diagnosis of the same test, the result goes into it as a
hypothesis named NAME (by default `:reduced-<factor>-<n>`):

- **For `:ddmin`**, the hypothesis predicts that a trial fails exactly
  when the factor's value holds the reduced value's elements in that
  order. Like any hypothesis, it is checked against the observations.
  The reduction's own trials are **not** counted as support, because
  they are what chose the hypothesis. A note in the notebook says how
  many there were, and the hypothesis stays `:untested` until
  `test-hypothesis` runs new trials. The prediction is a natural
  generalisation of a 1-minimal input, but nothing guarantees it, so new
  trials can refute it.
- **For `:hdd`**, the hypothesis states the reduced form, with no
  prediction.

**Signals** `invalid-argument` for any of these:

- a result of a test no longer defined;
- a result with no failing trial;
- an unknown factor;
- a `:ddmin` factor that isn't a sequence;
- a bad ALGORITHM or MATCH;
- a diagnosis of another test.

It **signals** `reduction-error` if the trial doesn't fail the same way
when run again with its seed.

```lisp
(deftest parses (:claim "MYSTERY accepts any input")
  (with-factors ((n (integers 0 1000))
                 (inp (one-of (list *input*))))
    (declare (ignore n))
    (mystery inp)))
(run 'parses :seed 5 :print nil)
(multiple-value-bind (reduced plist) (reduce-trial (last-failure 'parses) 'inp)
  (list reduced (getf plist :tests) (getf plist :original) (length (getf plist :trials))))
=> ("()" 17 "V\"/+!aF-(V4EOz*+s/Q,7)2@0_" 17)
(defvar *d* (make-diagnosis (last-failure 'parses)))
(reduce-trial (last-failure 'parses) 'inp :diagnosis *d*)
(test-hypothesis *d* :reduced-inp-1 :experiment (more-trials 20))
(print-diagnosis *d*)
```

```text
Diagnosis of PARSES (seed 14353505795620492017)
Observations: 1 trial, 1 failed
  first failure: trial 0, seed 14992043623268379462, with N = 272, INP = V"/+!aF-(V4EOz*+s/Q,7)2@0_
    SIMPLE-ERROR: Invalid input
1. Hypothesis :REDUCED-INP-1: INP = "()" is enough to fail, and each of its elements is needed (ddmin, 17 tests)
   Prediction: fails when INP holds the elements of "()" in that order
   Agrees with the one observation
   Note: The ddmin reduction ran 17 trials (17 resolved) to find :REDUCED-INP-1. They chose it, so they don't count as support; test it with new trials.
   Experiment 1 on hypothesis 1: 20 new trials: 20 trials
     prediction held in all 20; it fails at most 14% of the time (95% bound): supported
Conclusion: :REDUCED-INP-1 (1) supported
```

---

### reduction-error

A condition, documented in [Conditions and restarts](conditions.md#reduction-error).
