# ASDF integration

Running tests from ASDF and CI.

- **`test-system`** runs a test or suite and prints the report. It checks
  the report against **thresholds**, which limit how many tests may end
  each way. If asked, it writes the report as data to a file.
- When a threshold is exceeded, it signals **`thresholds-exceeded`**, an
  error. Called from an `.asd` file's `test-op`, that makes
  `asdf:test-system` fail. A Lisp run non-interactively then exits with a
  failure status, which is what a CI job checks.

**How a test can end.** A test ends with its verdict (`:falsified`,
`:flaky`, `:inconclusive` or `:corroborated`; see
[Evidence](evidence.md)). A test with no verdict ends with its status
instead:

- `:errored`: an experiment whose `:before-experiment` or
  `:after-experiment` hook signalled;
- `:exited`: a test that left the run by a non-local exit;
- `:skipped` or `:pending`.

A test that errors inside its trials gets a verdict like any failing
test. Corroborated tests never count against a threshold.

**Thresholds** are a plist from those outcomes to the most tests that may
end that way, or NIL for no limit. The defaults, in `*thresholds*`, allow
no falsified, flaky, inconclusive, errored or exited tests, and any number
of skipped or pending ones. A run that didn't finish (`abort-run`, or a
test that left it) always exceeds its thresholds.

**Using it from an `.asd` file.** Name the tests with a string, since
their package doesn't exist yet when the `.asd` file is read:

```lisp
(asdf:defsystem "demo"
  :depends-on ("cl-falsify")
  :components ((:file "demo"))
  :in-order-to ((asdf:test-op (asdf:test-op "demo/tests"))))

(asdf:defsystem "demo/tests"
  :depends-on ("demo" "cl-falsify")
  :components ((:file "demo-tests"))
  :perform (asdf:test-op (op c)
             (uiop:symbol-call '#:cl-falsify '#:test-system "DEMO-TESTS::ALL"
                               :seed 1
                               :report-file (asdf:system-relative-pathname c "test-report.sexp"))))
```

With `demo.lisp` and `demo-tests.lisp` as:

```lisp
(defpackage #:demo (:use #:cl) (:export #:clamp))
(in-package #:demo)
(defun clamp (x low high) (max low (min x high)))
```

```lisp
(defpackage #:demo-tests (:use #:cl #:cl-falsify))
(in-package #:demo-tests)
(defsuite all)
(deftest clamp-in-range (:suite all :trials 50 :claim "CLAMP stays within its bounds")
  (with-factors ((x (integers -100 100)))
    (expect (<= -10 (demo:clamp x -10 10) 10))))
(deftest clamp-identity (:suite all :trials 50 :claim "CLAMP leaves values inside the range alone")
  (with-factors ((x (integers -100 100)))
    (expect (= x (demo:clamp x -10 10)))))
```

`sbcl --non-interactive --eval '(asdf:test-system "demo")'` prints the
following, writes `test-report.sexp`, and exits with status 1:

```text
cl-falsify: 2 tests, 100 trials: 1 passed, 1 failed, 0 errored, 0 exited, 0 skipped, 0 pending; seed 1; 0.116 s
Verdicts: 1 falsified, 0 flaky, 0 inconclusive, 1 corroborated
Falsified:
  DEMO-TESTS::CLAMP-IDENTITY  CLAMP leaves values inside the range alone
    47 of 50 trials failed; first in trial 0, seed 5636411430465407867, with DEMO-TESTS::X = 41
    (= DEMO-TESTS::X (DEMO:CLAMP DEMO-TESTS::X -10 10)), with arguments 41 10
    replayed from its seed: failed the same way
Thresholds exceeded:
  1 falsified (at most 0 allowed): DEMO-TESTS::CLAMP-IDENTITY
Unhandled CL-FALSIFY:THRESHOLDS-EXCEEDED in thread …:
  cl-falsify: the run exceeded its thresholds (seed 1):
  1 falsified (at most 0 allowed): DEMO-TESTS::CLAMP-IDENTITY
```

With `:thresholds (list :falsified 1)` added, it prints "Within
thresholds." and exits with status 0.

**Implementation note.** The exit status comes from the Lisp, not from
cl-falsify. SBCL 2.6.11, given `--non-interactive`, exits with status 1 on
an unhandled error; that was checked. LispWorks 8.1.2 on Windows was
checked the same way, started as `lispworks-8-1-0-x64-windows.exe -build
script.lisp` with a script that loads Quicklisp and the demo system and
calls `(asdf:test-system "demo")`. It printed the same report and wrote
`test-report.sexp`. It then printed a backtrace and a summary of memory,
ending "Quitting because of error:" and the error's message, and exited
with status 127. Within thresholds it exited with status 0. Started some
other way, for instance from the IDE or with the debugger enabled,
LispWorks may stop in the debugger instead.

---

### test-system

**Kind:** function.

**Syntax:** `(test-system designator &key thresholds report-file (stream *standard-output*) seed trials evidence log resume (errorp t))`

Run the tests DESIGNATOR names, print the report to STREAM, and check it
against THRESHOLDS. Returns the report and the list of violations (see
`check-thresholds`).

- DESIGNATOR is what `run` takes: a test or suite name, `:all`, or a list.
  A string `"PACKAGE::NAME"` (or `"PACKAGE:NAME"`) names a symbol, read
  with the standard case rules. It must already exist; nothing is interned.
- THRESHOLDS is a plist, merged over `*thresholds*`.
- REPORT-FILE, if given, receives the report data, thresholds and
  violations included, before the thresholds are checked, so a failing CI
  job still leaves it behind.
- STREAM NIL prints nothing. Otherwise the report ends with "Within
  thresholds." or "Thresholds exceeded:" and each violation, naming tests
  in full.
- If a threshold is exceeded and ERRORP is true, it signals
  `thresholds-exceeded`.
- SEED, TRIALS, EVIDENCE, LOG and RESUME are passed to `run`.

**Signals** `thresholds-exceeded` as above. Also `invalid-argument` for
bad THRESHOLDS, a string that doesn't name an existing symbol, or
anything `run` refuses.

```lisp
(nth-value 1 (test-system 'all :seed 1 :stream nil :errorp nil))
=> ((:OUTCOME :FALSIFIED :COUNT 1 :LIMIT 0 :TESTS ("DEMO-TESTS::CLAMP-IDENTITY")))
```

### \*thresholds\*

**Kind:** variable.

**Default:** `(:falsified 0 :flaky 0 :inconclusive 0 :errored 0 :exited 0 :skipped nil :pending nil)`

The default thresholds. Thresholds given to `test-system`,
`check-thresholds`, `write-report-file` or `report-sexp` override it key by
key.

```lisp
(let ((*thresholds* (list* :falsified 1 *thresholds*)))
  (nth-value 1 (test-system 'all :seed 1 :stream nil)))
=> NIL
```

### check-thresholds

**Kind:** function. **Syntax:** `(check-thresholds report &optional thresholds)`

Check REPORT against THRESHOLDS (a plist, merged over `*thresholds*`).
Returns a list of violations, empty if REPORT is within every threshold.
Each violation is a plist `(:outcome o :count n :limit l :tests names)`,
with the tests' package-qualified names as strings. A run that didn't
finish gives `(:outcome :incomplete)`, first.

**Signals** `invalid-argument` for a REPORT that isn't one, or THRESHOLDS
(or `*thresholds*`) that isn't a plist of known outcomes to non-negative
integers or NIL.

```lisp
(defvar *r* (run 'all :seed 1 :print nil))
(check-thresholds *r*)
=> ((:OUTCOME :FALSIFIED :COUNT 1 :LIMIT 0 :TESTS ("DEMO-TESTS::CLAMP-IDENTITY")))
(check-thresholds *r* '(:falsified 1))
=> NIL
```

### thresholds-exceeded, thresholds-exceeded-report, thresholds-exceeded-violations

See [Conditions and restarts](conditions.md#thresholds-exceeded).

### write-report-file, read-report-file

**Kind:** functions.

**Syntax:** `(write-report-file report path &key thresholds)`, `(read-report-file path)`

`write-report-file` writes `report-sexp`'s data for REPORT to PATH, in
UTF-8, under standard syntax with `*read-eval*` false, and returns PATH.
With THRESHOLDS, the data ends with `:thresholds` (every limit, after
merging) and `:violations`.

`read-report-file` reads it back under standard syntax with `*read-eval*`
false, so reading runs no code.

**Signals** `invalid-argument` for a REPORT that isn't one, a PATH that
isn't a pathname designator, bad THRESHOLDS, or a file that can't be read
or isn't a cl-falsify report.

```lisp
(write-report-file *r* "/tmp/report.sexp" :thresholds '(:falsified 1))
=> "/tmp/report.sexp"
(getf (cddr (read-report-file "/tmp/report.sexp")) :thresholds)
=> (:FALSIFIED 1 :FLAKY 0 :INCONCLUSIVE 0 :ERRORED 0 :EXITED 0 :SKIPPED NIL :PENDING NIL)
(getf (cddr (read-report-file "/tmp/report.sexp")) :violations)
=> NIL
```

For the data's layout, see [`report-sexp`](core.md#report-sexp).
