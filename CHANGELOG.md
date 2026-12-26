# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
While the major version is 0, the API is still settling and may change in
any minor release. Planned work is listed in the README's Roadmap.

## [Unreleased]

## [0.1.3] - UNRELEASED

### Changed

- The README's Roadmap lists two more fixes for the report, planned for
  v0.2: which tests it says passed without making a prediction, and a count
  of the passing trials that made none. Nothing in the code has changed.
- Only SBCL on Linux decides whether a CI run passes. SBCL on macOS and on
  Windows is optional, in the new workflow `other-systems.yml`, so a run no
  longer waits for them. That workflow stops when a machine is still
  missing after 6 minutes. The time limits of all jobs are shorter: 5 to
  20 minutes, where they were 10 to 45.
- Continuous integration starts on pushes to main and on tags, and once
  for each commit on a pull request. The tests run only when Lisp source
  or the CI itself has changed since the last commit on the branch (or,
  for a new branch, on main) whose run passed with the tests of SBCL on
  Linux run; otherwise they are skipped, which counts as passed. A newer
  commit on a pull request cancels the run still going for an older one.

## [0.1.2] - 2026-12-21

### Added

- Continuous integration with SBCL on macOS (Homebrew) and on Windows
  (sbcl.org's installer). All three SBCL jobs, Linux, macOS and Windows,
  now decide whether a run passes. The Windows job checks every text file
  out with CR LF line ends.

### Fixed

- With CR LF line ends, as git checks files out on Windows with
  `core.autocrlf true`, SBCL could not compile cl-falsify: nine FORMAT
  control strings ended a line with a tilde, and the tilde newline
  directive needs a Newline after the tilde, not a Return. They now keep
  their text on one line and print exactly what they printed before. The
  converter test that compared output with LF line ends now reads CR LF as
  LF, and so does the test that every exported symbol has a docs entry,
  which found no entries in pages with CR LF line ends. The suite passes on
  SBCL 2.6.11 with either.

## [0.1.1] - 2026-12-14

### Added

- GitHub Actions CI on seven implementations (SBCL, Clozure CL, ECL, ABCL,
  Clasp, CLISP and CMUCL), each from its most recent binary release. The
  full test suite passes on all seven.

### Fixed

- Every file cl-falsify reads or writes failed to open on CLISP, which
  rejects `:external-format :utf-8`. Files are now opened with
  `uiop:*utf-8-external-format*`. (#6)
- `load-diagnosis` and resuming from a run log let a read error escape on
  Clozure CL and ECL, which signal errors that aren't `reader-error`s for a
  missing package. Any read error now counts as unreadable data. (#2, #3)
- On CMUCL, a `simple-error`'s text began with "Error in function ...".
  Simple conditions are now reported from their format control and
  arguments, as the standard describes. (#7)
- On Clasp, a `print-object` method that signalled while printing a
  prediction left Clasp's print-circle state set, so later values printed
  as nothing and failures replayed as failing differently. cl-falsify now
  binds that state around its own printing. (#5)
- The self-tests ran into behaviour that differs between implementations:
  stack exhaustion that ends the image on CLISP, CMUCL, ABCL and Clasp,
  SBCL-only reader and package details, CLISP's readable hash tables and
  directory `probe-file`, CMUCL's substitution of a let-bound function, ABCL's
  missing package docstrings and its muffling of signalled warnings. They
  now pass on all seven implementations. (#2 to #7)
- Report files, run logs and saved diagnoses failed to open on LispWorks,
  whose default character element type can be `base-char`. They are now
  opened with element type `character`, so they can be read on LispWorks
  and can hold any character.
- `convert-file` laid out a rewritten `defpackage` with the
  implementation's pretty printer, so its output differed between Lisps.
  It now puts each option on its own line on every implementation.
- On LispWorks, instrumenting a method left an extra source-location
  record behind after the original was restored. It named the file being
  loaded when the instrumentation ran, so Find Source could open the wrong
  file. Instrumented methods are now installed without recording a
  location.

## [0.1.0] - 2026-12-04

The first release.

### Added

- Tests, suites and named fixtures (`deftest`, `defsuite`, `deffixture`),
  with each test stating a claim.
- Expectations recorded as predictions: `expect`, `expect-equal`,
  `expect-values`, `expect-signals` and `expect-no-signal`.
- A runner that records every serious condition from the code under test,
  stack exhaustion included, and records non-local exits; the restarts
  `retry-trial`, `skip-trial`, `skip-test` and `abort-run`; text reports
  and report data.
- Seeded trials: SplitMix64, with every trial's seed derived from one run
  seed, so any trial replays on its own; generators and `with-factors`;
  `replay-trial`; run logs that can be resumed.
- Experiments with factors and factorial or sampled designs
  (`defexperiment`), after CLIP's ideas, and events from the code under
  test (`observe`).
- Verdicts from evidence: falsified, flaky, inconclusive or corroborated,
  decided by replaying a failing trial from its seed.
- Statistics written from textbook definitions, exact in rationals where
  practical: Fisher's exact test, permutation tests, the bootstrap,
  Wilson intervals, Clopper–Pearson bounds and Holm's correction.
- A diagnosis log after Zeller's Scientific Debugging: hypotheses with
  predictions checked against every observation, experiments that test
  them, a lab notebook, and saving, loading and replay.
- Delta debugging: `ddmin`, `dd` (minimize, ddmax and isolation), `hdd`
  over s-expressions, `failure-oracle`, and `reduce-trial` for a failing
  trial's factor.
- Instrumentation of a system's functions and methods in the running
  image, with the originals restored, and fault localisation by
  Tarantula, Ochiai or DStar, with locations stated as hypotheses.
- ASDF and CI integration: `test-system` with thresholds on how tests end,
  and report files.
- `convert-file`, which converts Parachute test files to cl-falsify from
  source text, without loading Parachute.
- API documentation in `docs/`, with an example for every exported symbol,
  and a self-test that keeps it complete.

[unreleased]: https://github.com/thephoeron/cl-falsify/compare/v0.1.2...HEAD
[0.1.2]: https://github.com/thephoeron/cl-falsify/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/thephoeron/cl-falsify/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/thephoeron/cl-falsify/releases/tag/v0.1.0
