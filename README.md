# cl-falsify

[![Quicklisp](https://quickdocs.org/badge/cl-falsify.svg)](https://quickdocs.org/cl-falsify)
[![CI](https://github.com/thephoeron/cl-falsify/actions/workflows/ci.yml/badge.svg)](https://github.com/thephoeron/cl-falsify/actions/workflows/ci.yml)
[![MIT License](https://img.shields.io/badge/license-MIT-blue.svg)](./LICENSE)

A portable Common Lisp test framework that treats every test as an
experiment. A test states a **claim**; each run is an attempt to
**falsify** it; and verdicts come from the **evidence** of repeated,
seeded trials. A failure can then be followed up with Andreas Zeller's
**Scientific Debugging**, which applies the scientific method to
debugging: hypotheses, predictions and experiments, kept here as data,
with delta debugging and statistical fault localisation as the tools that
propose and narrow hypotheses.

- **Tests, suites, fixtures, expectations and a runner**, as in any
  framework, with no other test framework as a dependency.
- **Seeded trials:** every trial has its own seed, derived from one run
  seed, so any trial replays on its own, on any implementation.
- **Popper's verdicts:** falsified, flaky, inconclusive or corroborated,
  decided by replaying a failing trial from its seed, with exact
  confidence bounds.
- **Experiments** with factors and designs (after CLIP), and exact
  statistics: Fisher's exact test, permutation tests, the bootstrap,
  Wilson intervals and Clopper–Pearson bounds, Holm's correction.
- **A diagnosis log:** hypotheses whose predictions are checked against
  every observation and tested by new experiments; a lab notebook that
  saves, loads and replays.
- **Delta debugging:** ddmin, dd (minimize, ddmax, isolation) and
  hierarchical reduction of s-expressions, checked against the published
  outputs of Zeller's *Debugging Book*.
- **Fault localisation:** probes in the branches of a system's functions,
  ranked by Tarantula, Ochiai or DStar.
- **ASDF and CI:** `test-system` with thresholds, and report files.
- **A converter** for Parachute test files, from source text.

The API is documented in full in [`docs/`](docs/README.md): every
exported symbol has an entry with an example run against the library.

cl-falsify has no connection with the Haskell property-testing library
`falsify` (Well-Typed), which shares the name.

## Installing

cl-falsify is in [Quicklisp](https://www.quicklisp.org/beta/):

```lisp
(ql:quickload "cl-falsify")
```

To test a system of your own with it, add `"cl-falsify"` to the `:depends-on`
of its test system; [ASDF integration](docs/asdf.md) shows the rest.

For changes made since Quicklisp's last release, add
[Ultralisp](https://ultralisp.org/), which follows this repository, to
Quicklisp:

```lisp
(ql-dist:install-dist "http://dist.ultralisp.org/" :prompt nil)
```

In a new session, the same `ql:quickload` loads the latest version. Quicklisp
then takes any other library that Ultralisp has from there too. If you would
rather not, clone this repository into `~/quicklisp/local-projects/`, and the
same form loads your copy instead.

## Quick start

```lisp
(ql:quickload "cl-falsify")
(defpackage #:quick-start (:use #:cl #:cl-falsify))
(in-package #:quick-start)
```

Two functions, one with a defect, and two claims about them:

```lisp
(defun clamp (x low high) (max low (min x high)))
(defun mean (xs) (/ (reduce #'+ xs) (count-if #'plusp xs)))   ; counts only non-zero elements

(defsuite numbers)
(deftest clamp-in-range (:suite numbers :trials 200 :evidence (:max-failure-rate 1/50)
                         :claim "CLAMP's result lies between its bounds")
  (with-factors ((x (integers -100 100)) (low (integers -50 0)) (high (integers 0 50)))
    (expect (<= low (clamp x low high) high))))
(deftest mean-is-average (:suite numbers :trials 50
                          :claim "MEAN is the sum over the length")
  (with-factors ((xs (list-of (integers 0 9) :min-length 1 :max-length 6)))
    (expect (= (/ (reduce #'+ xs) (length xs)) (mean xs)))))
(run 'numbers :seed 1)
```

```text
cl-falsify: 2 tests, 250 trials: 1 passed, 1 failed, 0 errored, 0 exited, 0 skipped, 0 pending; seed 1; 0.032 s
Verdicts: 1 falsified, 0 flaky, 0 inconclusive, 1 corroborated
Falsified:
  MEAN-IS-AVERAGE  MEAN is the sum over the length
    17 of 50 trials failed; first in trial 4, seed 6532477895985015276, with XS = (9 8 3 0 5 0)
    (= (/ (REDUCE #'+ XS) (LENGTH XS)) (MEAN XS)), with arguments 25/6 25/4
    replayed from its seed: failed the same way
```

`clamp-in-range` passed 200 trials, so it is **corroborated**, with an
exact bound on its failure rate; it never counts as proven.
`mean-is-average` is **falsified**: a failing trial failed the same way
when replayed from its seed. Had the replay passed, it would be **flaky**.
Asking for `:max-failure-rate` makes a test **inconclusive** until enough
trials have passed to bound the rate below it.

The failing input can be reduced to its essence, and the cause stated as
a hypothesis and tested:

```lisp
(values (reduce-trial (last-failure 'mean-is-average) 'xs))
=> (5 0)
(with-diagnosis (d (last-failure 'mean-is-average))
  (hypothesize d :zeros "MEAN goes wrong whenever the list holds a zero"
               :predicts (fails-when (xs) (member 0 xs)))
  (test-hypothesis d :zeros :experiment (more-trials 100))
  (print-diagnosis d))
```

```text
Diagnosis of MEAN-IS-AVERAGE (seed 15121836704238998154)
Observations: 50 trials, 17 failed
  first failure: trial 4, seed 6532477895985015276, with XS = (9 8 3 0 5 0)
    (= (/ (REDUCE #'+ XS) (LENGTH XS)) (MEAN XS)), with arguments 25/6 25/4
1. Hypothesis :ZEROS: MEAN goes wrong whenever the list holds a zero
   Prediction: (FAILS-WHEN (XS) (MEMBER 0 XS))
   Agrees with all 50 observations
   Experiment 1 on hypothesis 1: 100 new trials: 100 trials
     prediction held in all 100; it fails at most 3.0% of the time (95% bound): supported
Conclusion: :ZEROS (1) supported
```

## The method

Zeller's Scientific Debugging, set out in his *Debugging Book*, applies
the scientific method to debugging: observe a failure, form a hypothesis
that explains it, derive a prediction, test the prediction with an
experiment, and refine or reject the hypothesis until it can't be refined
further. cl-falsify makes each part a thing you can write down and run:

| Step | In cl-falsify |
|---|---|
| A claim | `deftest`'s `:claim`; each expectation is a **prediction** |
| Observations | Each trial: its seed, factors, events, predictions and outcome |
| A verdict | From the evidence of the trials and a replay ([Evidence](docs/evidence.md)) |
| A hypothesis and its prediction | `hypothesize` with a `fails-when` rule, checked at once against every observation ([Diagnosis](docs/diagnosis.md)) |
| An experiment | `test-hypothesis` with `vary`, `at-points` or `more-trials` |
| Tools that propose hypotheses | `reduce-trial` ([Delta debugging](docs/delta-debugging.md)) and `hypothesize-locations` ([Fault localisation](docs/fault-localisation.md)) |

A tool never concludes silently. Its result enters the diagnosis as a
hypothesis, and the trials that produced it don't count as its support:
they are what chose it. New trials test it.

## Verdicts

| Verdict | Meaning |
|---|---|
| `:falsified` | A failing trial failed **the same way** again when replayed from its seed: a reproducible counterexample |
| `:flaky` | Trials failed, but the replay passed or failed differently: something the seed doesn't control decides the outcome |
| `:inconclusive` | No trial failed, but too few ran for the evidence the test asked for |
| `:corroborated` | No trial failed. Never "proven": the evidence gives an upper bound on the failure rate |

"The same way" means the same status, and the same condition type and
message or the same failed predictions. A test that uses `cl:random`
instead of `with-factors` can't be replayed exactly, so its failures look
flaky: draw values with `with-factors` (or `draw`) so the seed controls
them.

## Experiments and statistics

`defexperiment` runs a test at every point of a design: a factorial design
over listed levels, or a sampled one. Each point gets its own verdict, and
each factor with listed levels is tested for an effect on the outcome with
Fisher's exact test, Holm-adjusted across factors. Ideas come from CLIP
(UMass EKSL); no code does, since its licence is non-commercial only.

The statistics are written from textbook definitions, exact in rationals
where CL makes that cheap, and checked against published values where
there are any (Newcombe's Table I, R's `fisher.test` examples, Holm's
worked example). See [Experiments](docs/experiments.md) and
[Evidence](docs/evidence.md).

## ASDF and CI

In your system's `.asd`, run the tests through `test-system`, which signals
`thresholds-exceeded` when too many tests end badly, so
`asdf:test-system` fails:

```lisp
(asdf:defsystem "my-lib/tests"
  :depends-on ("my-lib" "cl-falsify")
  :components ((:file "tests"))
  :perform (asdf:test-op (op c)
             (uiop:symbol-call '#:cl-falsify '#:test-system "MY-LIB-TESTS::ALL"
                               :report-file "test-report.sexp")))
```

By default no test may end falsified, flaky, inconclusive, with a hook
error or by leaving the run; skipped and pending tests are allowed. See
[ASDF integration](docs/asdf.md).

## Converting Parachute tests

`convert-file` translates a Parachute test file into cl-falsify source,
without loading Parachute: forms without Parachute are copied exactly,
`define-test` forms are translated, and anything that can't keep its
meaning is left commented out with the reason. RT, FiveAM, 1am and
lisp-unit are planned for later. See [Converting other frameworks'
tests](docs/converters.md).

## Robust programming

Robust programming, in Bishop's sense, is writing code that keeps
working, or fails safely and clearly, when it is given bad input, misused,
or surprised by the code around it. Bishop sets it out as four principles:
**paranoia** (don't trust input or code you didn't write), **stupidity**
(assume every interface will be called wrongly), **dangerous implements**
(don't let callers reach your internals) and **"can't happen"** (check the
cases you believe are impossible). A test framework can't make code
robust, but it can turn each of these into a claim you state and test.
cl-falsify is designed for that:

- **Hostile input, drawn and replayed.** Generators and `with-factors`
  draw many inputs per test, including ones you didn't think of, and every
  trial's seed is recorded, so the input that broke your code replays
  exactly. `reduce-trial` then cuts it down to the part that matters.
- **Misuse as a claim.** `expect-signals` predicts that a wrong call
  signals a specific condition. If it signals another one, or none, that
  is recorded as what happened instead. So "a bad size is rejected with
  `my-lib:bad-size`" is a claim like any other, and can be tested over
  drawn bad arguments.
- **Failures that don't stop the run.** Every serious condition from the
  code under test is recorded as an observation, stack exhaustion
  included, so a crash in one test is evidence, not the end of the run.
- **Error paths you can see.** Inside `instrumenting`, each trial records
  which branches it reached, including each `handler-case` clause and the
  branch an `if`, `when` or `unless` didn't take, so you can check that
  your error handling was ever exercised.
- **Honest verdicts on intermittent failures.** A failure that doesn't
  replay from its seed is reported as flaky, not hidden, and
  `:max-failure-rate` asks for evidence that a rare failure is rare
  enough.
- **Internals kept out of reach, tested by hand.** Nothing in cl-falsify
  targets dangerous implements yet, but the check is short to write, and
  cl-falsify's own bootstrap checks its readers this way: take what a
  reader returns, change it destructively, read it again, and expect the
  object to be unchanged. Here a basket hands out its own list of items,
  and the test catches it:

  ```lisp
  (defstruct (basket (:constructor make-basket ())) (items '()))
  (defun add-item (basket item) (push item (basket-items basket)) basket)
  (defun basket-contents (basket) (basket-items basket))   ; its own list, not a copy

  (deftest contents-copied-out (:claim "changing BASKET-CONTENTS's list leaves the basket alone")
    (let ((b (add-item (add-item (make-basket) :apple) :pear)))
      (setf (first (basket-contents b)) :stone)
      (expect-equal '(:pear :apple) (basket-contents b))))
  (result-verdict (first (report-results (run 'contents-copied-out :seed 1 :print nil))))
  => :FALSIFIED
  (defun basket-contents (basket) (copy-list (basket-items basket)))
  (result-verdict (first (report-results (run 'contents-copied-out :seed 1 :print nil))))
  => :CORROBORATED
  ```

  The same pattern applies to a hash table or array your API hands out:
  change what you were given, then check the object didn't see it.

cl-falsify follows the same principles itself, as far as the scope
allows:

- **Paranoia.** A test body or fixture can signal anything, including
  `storage-condition` from stack exhaustion; every serious condition is
  recorded and the run goes on. A non-local exit out of a test (`throw`,
  `return-from`, `go`) is recorded, and the exit proceeds: CLHS 5.2
  abandons every exit point between the origin and the target, so it
  can't be stopped portably.
- **Stupidity.** Every exported operator checks its arguments and signals
  `invalid-argument`, naming the operator, the argument, the value and
  what was expected, with a `use-value` restart where one makes sense.
- **Dangerous implements.** Suites, tests, results and reports are
  structures with read-only slots, and their readers copy lists out.
- **"Can't happen."** cl-falsify's own invariants stay checked in every
  build, and a broken one signals `falsify-internal-error`, reported as a
  bug in cl-falsify, never as a failure of the code under test.

## Portability

cl-falsify is written in ANSI Common Lisp, and depends on alexandria,
closer-mop and UIOP. The full test suite (the bootstrap checks, then 124
self-tests) passes on the seven implementations under Continuous
integration below, and on:

| Implementation | Platform | Result |
|---|---|---|
| SBCL 2.6.11 | Linux x86-64 | passes (0.1.1) |
| SBCL 2.6.11 | Windows 11 x86-64 | passes (2026-12-10) |
| LispWorks 8.1.2 (64-bit) | Windows 11 x86-64 | passes (2026-12-10) |

Before the fixes released after 0.1.0, 8 self-tests failed on LispWorks
8.1. They failed on opening UTF-8 files and on the converter's layout of
`defpackage`; see the [changelog](CHANGELOG.md).

### Continuous integration

GitHub Actions runs the test suite on seven implementations, each from its
most recent binary release, on Ubuntu 24.04 (x86-64). A second workflow
runs it with SBCL on macOS and on Windows. SBCL on Linux decides whether a
run passes; each of the others shows its own result. macOS and Windows are
optional: CI doesn't wait for them, and gives up on one that has no
machine after 6 minutes, whose job then reads as cancelled. The Windows
job checks every text file out with CR LF line ends, so the suite runs on
files with Windows line ends. Every push to main, every tag and every pull
request starts both workflows, but the tests run only when Lisp source
(`*.lisp`, `*.asd`) or the CI itself (`.github/workflows/`,
`.github/ci/`) has changed since the last commit on the branch (or, for a
new branch, on main) whose run passed with the tests of SBCL on Linux run;
otherwise the tests are skipped, which GitHub counts as passed. A newer
commit on a pull request cancels the run still going for an older one. GCL
isn't tested, because Quicklisp doesn't support it. MKCL isn't tested
either: cl-falsify depends on closer-mop, which doesn't support MKCL
([#9](https://github.com/thephoeron/cl-falsify/issues/9)). Results on
2026-12-14:

| Implementation | Version (where it comes from) | Result |
|---|---|---|
| SBCL | 2.6.11 (sbcl.org binary release) | passes: 93 bootstrap checks, then 124 self-tests and 235 trials |
| Clozure CL | 1.14 (GitHub binary release, linuxx8664) | passes: 89 bootstrap checks, then 124 self-tests and 235 trials |
| ECL | 21.2.1 (Ubuntu's package `21.2.1+ds-4.1ubuntu2`; ECL publishes no Linux binaries) | passes: 89 bootstrap checks, then 124 self-tests and 235 trials |
| ABCL | 1.9.2 (abcl.org binary release, on OpenJDK 17.0.21.1) | passes: 89 bootstrap checks, then 124 self-tests and 235 trials |
| Clasp | 3.0.1-432-g90f0ff882 (the Clasp developers' nightly Ubuntu 24.04 package; its releases have no binaries) | passes: 89 bootstrap checks, then 124 self-tests and 235 trials |
| CLISP | 2.49.93+ (Ubuntu's package `1:2.49.20210628.gitde01f0f-3.1build3`; CLISP's last release, 2.49, is from 2010) | passes: 89 bootstrap checks, then 124 self-tests and 235 trials |
| CMUCL | 21f (common-lisp.net 32-bit x86 binary release) | passes: 89 bootstrap checks, then 124 self-tests and 235 trials |
| SBCL on macOS | 2.6.11 (Homebrew), macOS 26.7.3 arm64 | passes: 93 bootstrap checks, then 124 self-tests and 235 trials (2026-12-21) |
| SBCL on Windows | 2.6.11 (sbcl.org installer), Windows Server 2025 x86-64, files with CR LF | passes: 93 bootstrap checks, then 124 self-tests and 235 trials (2026-12-21) |

SBCL runs four more bootstrap checks than the others: they record choices
the standard leaves to the implementation, as SBCL makes them.

Behaviour that depends on the implementation:

- Stack exhaustion is a catchable `storage-condition`, more than once in
  an image, on SBCL, Clozure CL and ECL. SBCL signals
  `sb-kernel::control-stack-exhausted` and re-arms its guard page after
  unwinding. LispWorks signals `conditions:stack-allocation-overflow`.
  ANSI allows this but doesn't require it. Elsewhere a test that really
  exhausts the stack can end the image: CLISP resets to its top level,
  CMUCL reaches its red guard zone on a later exhaustion, ABCL crashes in
  Java and Clasp segfaults. So on those four the self-tests signal
  `storage-condition` themselves instead.
- Reading a symbol from a package that doesn't exist signals a
  `reader-error` on SBCL, but errors of other types on Clozure CL and
  ECL. cl-falsify treats any error while reading a log or a saved
  diagnosis as unreadable data.
- CLISP rejects `:external-format :utf-8`, so cl-falsify opens its files
  with `uiop:*utf-8-external-format*`. Code that opens files itself should
  do the same.
- On Clasp, when a `print-object` method signals while `*print-circle*`
  is true, the printer's circle-detection state stays set afterwards and
  some objects then print as nothing. cl-falsify binds that state around
  its own printing, so a report is unaffected; other printing in the same
  image can still be.
- `return-from` a block whose extent has ended signals `control-error` on
  SBCL and `simple-error` on LispWorks. The standard leaves it undefined.
- Restoring an instrumented method puts the original method object back,
  but the order of `generic-function-methods` may change. It does change
  on both SBCL and LispWorks.
- With `*print-readably*` and `*read-eval*` both true, SBCL prints a hash
  table as `#.(...)`, which can't be read back safely. LispWorks signals
  `print-not-readable` instead. Diagnoses are saved with `*read-eval*`
  false, so on both such values are marked unreadable.
- LispWorks's default character element type can be `base-char`, so
  cl-falsify opens its files with element type `character`. Code that
  opens files itself, for instance to write report data, should do the
  same.

## Limits

- **Instrumentation is source-level.** Forms aren't macroexpanded: inside
  macros the framework doesn't know, only positions declared with
  `define-evaluated-positions` get probes. Inlined calls and code not read
  from the given sources aren't observed.
- **Fault localisation ranks locations; it doesn't find bugs.** A defect
  in a loop with no branches, reached by every trial, ties with the code
  around it.
- **Statistical verdicts are only as good as the trials.** A failure that
  depends on something not modelled as a factor (machine load, the image's
  history) shows up as flakiness, not as a cause. Trials share the image.
- **Delta debugging needs a reproducible failure;** `reduce-trial` checks
  that first.
- **No time limits yet.** Wall-clock timeouts, planned as optional through
  bordeaux-threads, aren't implemented.
- **Exact bounds slow down for very large trial counts.** The exact
  Clopper–Pearson bound takes about 2.6 s at 3,000 trials and 31 s at
  10,000 on SBCL; a double-precision method above a limit is planned.
- **Not yet:** change isolation (it needs child-image runs), converters
  for other frameworks, call/return traces.

## What dogfooding found

cl-falsify was used on punycode, lru-cache and array-utils from Quicklisp
(Shinmera; zlib). Their Parachute suites converted with the same checks
and outcomes as under Parachute itself. Along the way it found a defect in
lru-cache 20261129 (`lru-cache-clear` numbers the cache's ring off by one,
against its documented guarantee), and several things to improve in
cl-falsify itself, listed in the [Roadmap](#roadmap).

## Running the tests

```lisp
(ql:quickload "cl-falsify/tests")
(asdf:test-system "cl-falsify")
```

A bootstrap harness of plain Lisp checks the core first (93 checks on SBCL, 89
on the other Lisps); the self-tests, written in cl-falsify, run only if it
passes.

## Prior art

- **Method:** Andreas Zeller, *The Debugging Book* (debuggingbook.org; its
  code is MIT-licensed, and the examples ported here are credited), and
  Zeller, "Scientific Debugging".
- **Empirical AI tools:** CLIP and CLASP (Anderson et al., UMass EKSL,
  1990–94); ideas only.
- **Delta debugging:** Zeller and Hildebrandt (TSE 2002); Kirschner et al.
  (ddmax, 2020); Misherghi and Su (HDD, ICSE 2006); Sun et al. (Perses,
  ICSE 2018); JKU's ddsexpr.
- **Fault localisation:** Jones, Harrold and Stasko (Tarantula, ICSE
  2002); Jones and Harrold (ASE 2005); Abreu et al. (Ochiai, 2007); DStar,
  with the formulas as Zou et al. give them (TSE 2019); Pearson et al.
  (ICSE 2017); FauxPy and SFLKit (Python).
- **Common Lisp:** RT, COVER, Eric Schulte's `delta-debug`, GrammaTech's
  SEL, cl-mathstats and cl-statistics, cl-spec, cl-confidence.
- **Invariants:** Daikon (Ernst et al., TSE 2001), for a later version.
- **Robust programming:** Bishop and Elliott, "Robust Programming by
  Example".

## Roadmap

Planned for v0.2 or later. None of it is in v0.1.

- **Faster exact bounds for large trial counts.** Above a new exported
  variable, `*exact-bound-limit*` (1,000 trials by default, a guess still
  to be checked on LispWorks), the Clopper–Pearson bound will be computed
  in double floats and raised by a small margin, so it errs high. A second
  value, and the report, will say when a bound is approximate.
- **Fixes from dogfooding:**
  - the converter will flag tests that call a macro it left out;
  - a broken test, failing from an error in its own code, won't share the
    verdict of a falsified claim;
  - the diagnosis notebook won't print `#1=` labels for shared structure;
  - failures from `cl:random` look flaky, since it can't be seeded
    portably; at the least, the API docs will point to `with-factors`
    instead;
  - fault localisation will count how often a loop body runs, to separate
    causes in loops that have no branches;
  - converted tests named after a library's own symbols won't clash;
  - the report will say that a test passed without making a prediction only
    when none of its passing trials made one, and never when any of them was
    read back from a log, since those trials carry no predictions;
  - the report will say how many of a test's passing trials made no
    prediction, since the failure-rate bound counts them as support.
- **Optional, after some brainstorming: targeting dangerous implements**
  directly, beyond the hand-written check shown under Robust programming.
- **Time limits:** optional wall-clock timeouts, through bordeaux-threads
  when the host has loaded it, and a portable step budget for code that
  calls `observe`.
- **More of Zeller's book:** dynamic slicing (tracking failure origins),
  mining likely invariants (after Daikon), generalising failure
  circumstances, and learning decision trees from failures.
- **Call/return traces** of instrumented functions.
- **Performance experiments.**
- **Child-image trials,** so trials no longer share one image, and then
  change isolation, which needs them.
- **Converters** for RT, FiveAM, 1am and lisp-unit.

## About this library

cl-falsify was written by Claude (Opus 5.5, Anthropic), from a pitch Claude
made, and built step by step with each step approved by "the Phoeron"
Colin J.E. Lupton <thephoeron@protonmail.com>. Colin orchestrated the
work, made the design decisions recorded in the progress notes (following
Zeller's method with delta debugging, drawing on CLIP and CLASP, a
stand-alone framework meant to replace the others with no test framework
as a dependency, self-tests behind a bootstrap harness, the name,
API documentation in `docs/`, instrumenting in the running image, not
counting a tool's own trials as support, Parachute first among the
converters, and dogfooding on punycode, lru-cache and array-utils), and is
the maintainer.

The pitch, the novelty survey and the dogfooding report are in `notes/`,
and the step-by-step progress notes are in `progress.md`. Changes between
versions are listed in `CHANGELOG.md`.

Licensed under the MIT licence; see `LICENSE`.
