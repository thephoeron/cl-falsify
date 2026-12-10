# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
While the major version is 0, the API is still settling and may change in
any minor release. Planned work is listed in the README's Roadmap.

## [Unreleased]

### Fixed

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

[unreleased]: https://github.com/thephoeron/cl-falsify/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/thephoeron/cl-falsify/releases/tag/v0.1.0
