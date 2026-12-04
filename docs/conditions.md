# Conditions and restarts

cl-falsify follows two of Bishop's robust-programming principles here:

- **"Stupidity"** (if it can be called wrongly, it will be): an exported
  operator given an argument it can't accept signals `invalid-argument`, a
  specific condition with the details, never a generic error.
- **"Can't happen"**: cl-falsify's own invariants stay checked in every
  build. A broken one signals `falsify-internal-error`, which is reported as
  a bug in cl-falsify, never as a failure of the code under test.

A test that fails is not a condition cl-falsify signals. Failures, and the
conditions a test body signals, are recorded as observations.

The hierarchy:

```text
condition
└── falsify-condition
    ├── falsify-error (also an error)
    │   ├── invalid-argument
    │   ├── definition-during-run
    │   ├── retry-limit-reached
    │   ├── computation-limit-exceeded
    │   ├── reduction-error
    │   ├── instrumentation-error
    │   └── thresholds-exceeded
    ├── falsify-warning (also a warning)
    │   └── suite-changed
    └── falsify-internal-error (also an error)
```

`falsify-internal-error` is deliberately **not** a `falsify-error`, so a
handler for misuse never hides a framework bug.

**Restarts** offered during a run: `retry-trial`, `skip-test` and
`abort-run`, documented with `run` in [the framework core](core.md#retry-trial-skip-test-abort-run),
and `skip-trial`, documented in [Experiments](experiments.md#skip-trial).
Operators that signal `invalid-argument` from `check-argument` offer
`use-value`.

---

## falsify-condition

**Kind:** condition type.

**Superclasses:** `condition`.

The root of every condition cl-falsify signals. Handle it to catch
anything cl-falsify itself signals.

```lisp
(handler-case (falsify:find-test 'no-such-test)
  (falsify:falsify-condition (c) (type-of c)))
=> CL-FALSIFY:INVALID-ARGUMENT
```

---

## falsify-error

**Kind:** condition type.

**Superclasses:** `falsify-condition`, `error`.

Signalled when cl-falsify's API is used wrongly.

**Example:** a handler for `falsify-error` catches its subclasses.

```lisp
(handler-case (error 'falsify:invalid-argument :operator 'make-widget :name 'size
                                               :value -1 :expected "a positive integer")
  (falsify:falsify-error (c) (type-of c)))
=> CL-FALSIFY:INVALID-ARGUMENT
```

---

## invalid-argument

**Kind:** condition type.

**Superclasses:** `falsify-error`.

**Slots and readers:**

| Initarg | Reader | Meaning |
|---|---|---|
| `:operator` | `invalid-argument-operator` | The exported operator that was called |
| `:name` | `invalid-argument-name` | The name of the argument that was wrong |
| `:value` | `invalid-argument-value` | The value that was given |
| `:expected` | `invalid-argument-expected` | A string describing what was expected |

Signalled when an exported operator gets an argument it can't accept.
Operators that signal it offer a `use-value` restart, which takes a
replacement value; the replacement is checked again.

**Example:**

```lisp
(let ((c (make-condition 'falsify:invalid-argument :operator 'make-widget :name 'size
                                                   :value -1 :expected "a positive integer")))
  (princ c)
  (list (falsify:invalid-argument-operator c) (falsify:invalid-argument-name c)
        (falsify:invalid-argument-value c) (falsify:invalid-argument-expected c)))
```

```text
MAKE-WIDGET: the argument SIZE should be a positive integer, but it is -1.
=> (MAKE-WIDGET SIZE -1 "a positive integer")
```

### invalid-argument-operator, invalid-argument-name, invalid-argument-value, invalid-argument-expected

**Kind:** functions (condition readers).

**Syntax:** `(invalid-argument-operator condition)`, and likewise for the
others.

**Arguments:** an `invalid-argument` condition.

**Values:** the slot's value, as in the table above.

---

## falsify-warning

**Kind:** condition type.

**Superclasses:** `falsify-condition`, `warning`.

The root of the warnings cl-falsify signals: so far, `suite-changed`.

```lisp
(falsify:defsuite suite-a)
(falsify:defsuite suite-b)
(falsify:deftest moving (:suite suite-a) (falsify:expect t))
(handler-case (falsify:deftest moving (:suite suite-b) (falsify:expect t))
  (falsify:falsify-warning (c) (type-of c)))
=> CL-FALSIFY:SUITE-CHANGED
```

---

## falsify-internal-error

**Kind:** condition type.

**Superclasses:** `falsify-condition`, `error`. Not a `falsify-error`.

**Slots and readers:**

| Initarg | Reader | Meaning |
|---|---|---|
| `:invariant` | `falsify-internal-error-invariant` | The invariant that failed, as a form |
| `:details` | `falsify-internal-error-details` | A plist of values that help explain the failure (default `nil`) |

Signalled when one of cl-falsify's own invariants fails. If you see one,
it's a bug in cl-falsify: please report it with the message.

**Example:**

```lisp
(let ((c (make-condition 'falsify:falsify-internal-error
                         :invariant '(plusp count) :details (list :count 0))))
  (princ c)
  (list (falsify:falsify-internal-error-invariant c)
        (falsify:falsify-internal-error-details c)))
```

```text
cl-falsify internal error: (PLUSP COUNT) does not hold (:COUNT 0).
This is a bug in cl-falsify, not in the code under test.
=> ((PLUSP COUNT) (:COUNT 0))
```

### falsify-internal-error-invariant, falsify-internal-error-details

**Kind:** functions (condition readers).

**Syntax:** `(falsify-internal-error-invariant condition)`,
`(falsify-internal-error-details condition)`.

**Arguments:** a `falsify-internal-error` condition.

**Values:** the slot's value, as in the table above.

---

## definition-during-run

**Kind:** condition type.

**Superclasses:** `falsify-error`.

**Slots and readers:** `:kind` / `definition-during-run-kind` (`:test`,
`:suite` or `:fixture`), and `:name` / `definition-during-run-name`.

Signalled when a suite, test or fixture is defined, or a suite or test
removed, while a run is in progress. Nothing is defined.

```text
Can't define the test MY-TEST while tests are running.
Define tests at top level, before running them.
```

```lisp
(falsify:deftest defines-a-test ()
  (eval '(falsify:deftest inner () (falsify:expect t))))
(let ((c (falsify:result-condition
          (first (falsify:report-results (falsify:run 'defines-a-test :seed 1 :print nil))))))
  (list (type-of c) (falsify:definition-during-run-kind c) (falsify:definition-during-run-name c)))
=> (CL-FALSIFY:DEFINITION-DURING-RUN :TEST INNER)
```

---

## retry-limit-reached

**Kind:** condition type.

**Superclasses:** `falsify-error`.

**Slots and readers:** `:name` / `retry-limit-reached-name` (the test) and
`:limit` / `retry-limit-reached-limit`.

Not signalled: recorded as the condition of a trial that `retry-trial` has
run again `*retry-limit*` times, whose status is then `:errored`.

```text
The test MY-TEST was retried 100 times, the limit set by CL-FALSIFY:*RETRY-LIMIT*.
```

```lisp
(falsify:deftest retries () (falsify:retry-trial) (falsify:expect t))
(let* ((falsify:*retry-limit* 2)
       (c (falsify:result-condition
           (first (falsify:report-results (falsify:run 'retries :seed 1 :print nil))))))
  (list (falsify:retry-limit-reached-name c) (falsify:retry-limit-reached-limit c)))
=> (RETRIES 2)
```

---

## computation-limit-exceeded

**Kind:** condition type.

**Superclasses:** `falsify-error`.

**Slots and readers:** `:operator` / `computation-limit-exceeded-operator`
and `:limit` / `computation-limit-exceeded-limit`.

Signalled by `fisher-exact-test` when its exact two-sided test would keep
more partial tables than its `:limit`. When working out a factor's effect
in an experiment, cl-falsify handles it itself and simulates the p-value
instead (see [Evidence](evidence.md)).

```text
FISHER-EXACT-TEST would need more than 10 steps, its limit.
```

```lisp
(handler-case (falsify:fisher-exact-test '((20 18 15 10 5) (0 2 5 10 15)) :limit 10)
  (falsify:computation-limit-exceeded (c)
    (list (falsify:computation-limit-exceeded-operator c) (falsify:computation-limit-exceeded-limit c))))
=> (CL-FALSIFY:FISHER-EXACT-TEST 10)
```

---

## reduction-error

**Kind:** condition type.

**Superclasses:** `falsify-error`.

**Slots and readers:** `:operator` / `reduction-error-operator`,
`:input` / `reduction-error-input` and `:reason` /
`reduction-error-reason` (a string).

Signalled when a reduction can't start. The causes are:

- the input doesn't fail (`ddmin`, `dd`, `hdd`);
- the empty input fails (`dd`);
- the function doesn't fail on the input (`failure-oracle`);
- the trial doesn't fail the same way when run again with its seed
  (`reduce-trial`).

See [Delta debugging](delta-debugging.md).

```text
DDMIN can't reduce "abc": it doesn't fail
```

```lisp
(handler-case (falsify:ddmin '(1 2 3) (lambda (input) (declare (ignore input)) :pass))
  (falsify:reduction-error (c)
    (list (falsify:reduction-error-operator c) (falsify:reduction-error-input c)
          (falsify:reduction-error-reason c))))
=> (CL-FALSIFY:DDMIN (1 2 3) "it doesn't fail")
```

---

## instrumentation-error

**Kind:** condition type.

**Superclasses:** `falsify-error`.

**Slots and readers:** `:source` / `instrumentation-error-source` (the
file or system, or NIL), `:definition` / `instrumentation-error-definition`
(the definition's name, or NIL) and `:reason` /
`instrumentation-error-reason` (a string).

Signalled by `instrumenting` when:

- a source file or system can't be found or read, including a form that
  needs `#.` or another readtable;
- a package named by `in-package` doesn't exist;
- a definition can't be installed, including a method that the image
  doesn't have;
- an original can't be put back (all the others are restored first).

When it is signalled, nothing is left instrumented, except as an
unrestored original says. See [Instrumentation and fault
localisation](fault-localisation.md).

```text
INSTRUMENTING: /tmp/ex/none.lisp: no such file
```

```lisp
(handler-case (falsify:instrumenting (#p"/no/such/file.lisp") t)
  (falsify:instrumentation-error (c)
    (list (falsify:instrumentation-error-source c) (falsify:instrumentation-error-definition c)
          (falsify:instrumentation-error-reason c))))
=> (#P"/no/such/file.lisp" NIL "no such file")
```

---

## thresholds-exceeded

**Kind:** condition type.

**Superclasses:** `falsify-error`.

**Slots and readers:** `:report` / `thresholds-exceeded-report` (the
report) and `:violations` / `thresholds-exceeded-violations` (as
`check-thresholds` returns them).

Signalled by `test-system` when a run exceeds its thresholds, after the
report is printed and any report file is written. Called from `test-op`,
it makes `asdf:test-system` fail. See [ASDF integration](asdf.md).

```text
cl-falsify: the run exceeded its thresholds (seed 1):
  1 falsified (at most 0 allowed): DEMO-TESTS::CLAMP-IDENTITY
```

```lisp
(falsify:deftest wrong-sum (:claim "2 + 2 is 5") (falsify:expect (= 5 (+ 2 2))))
(handler-case (falsify:test-system 'wrong-sum :seed 1 :stream nil)
  (falsify:thresholds-exceeded (c)
    (list (falsify:report-designator (falsify:thresholds-exceeded-report c))
          (falsify:thresholds-exceeded-violations c))))
=> (WRONG-SUM ((:OUTCOME :FALSIFIED :COUNT 1 :LIMIT 0 :TESTS ("COMMON-LISP-USER::WRONG-SUM"))))
```

---

## suite-changed

**Kind:** condition type (a warning).

**Superclasses:** `falsify-warning`.

**Slots and readers:** `:name` / `suite-changed-name`, `:old` /
`suite-changed-old` and `:new` / `suite-changed-new`.

Signalled by `deftest` when a test is redefined in a different suite,
after the test has moved, so a handler that unwinds can't leave the
redefinition half done.

```text
Redefining the test MY-TEST moves it from the suite OLD-SUITE to NEW-SUITE.
```

```lisp
(let ((seen nil))
  (handler-bind ((falsify:suite-changed
                   (lambda (c)
                     (setf seen (list (falsify:suite-changed-name c) (falsify:suite-changed-old c)
                                      (falsify:suite-changed-new c)))
                     (muffle-warning c))))
    (falsify:deftest moving (:suite suite-a) (falsify:expect t)))
  seen)
=> (MOVING SUITE-B SUITE-A)
```
