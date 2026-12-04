# cl-falsify API documentation

The API of cl-falsify, one page per area. Every exported symbol of the
`cl-falsify` package (nickname `falsify`) has an entry on one of these
pages. Each entry gives:

- its **kind** (function, macro, generic function, class, condition,
  restart or variable);
- its **syntax**: lambda list, or slots and readers;
- its **arguments and values**;
- the **conditions it signals**;
- an **example**, run against the library.

A self-test checks that every exported symbol has an entry with an
example. Each page's examples run in order in a fresh image with
cl-falsify loaded, and the values (`=>`) and printed output shown are what
they gave on SBCL 2.6.11. Times and object addresses differ between runs.

| Page | Covers |
|---|---|
| [Framework core](core.md) | Tests and suites, expectations, fixtures, the runner and its restarts, results, reports |
| [Experiments](experiments.md) | Seeds, generators, trials and factors, `observe`, `defexperiment` and its designs, replay, run logs |
| [Evidence](evidence.md) | Verdicts and their evidence: replays, failure-rate intervals and bounds, factor effects; Fisher's exact test, permutation tests, the bootstrap, Wilson intervals, Clopper–Pearson bounds, Holm's correction |
| [Diagnosis](diagnosis.md) | Observations, hypotheses and their predictions, experiments that test them, conclusions; the lab notebook, saving, loading and replay |
| [Delta debugging](delta-debugging.md) | ddmin, dd (minimize, ddmax, isolation), hierarchical reduction of s-expressions, failing the same way, reducing a failing trial's factor (change isolation is postponed until child-image runs) |
| [Instrumentation and fault localisation](fault-localisation.md) | Probes in the branches of a system's functions, trials' coverage, ranking locations by Tarantula, Ochiai and DStar, locations as hypotheses |
| [Converting other frameworks' tests](converters.md) | `convert-file`: Parachute test files to cl-falsify, from source text, without loading Parachute (other frameworks later) |
| [Conditions and restarts](conditions.md) | The condition hierarchy and the restarts cl-falsify offers |
| [ASDF integration](asdf.md) | Running tests from `asdf:test-system` and CI: `test-system`, thresholds on how tests end, report files |

Conventions used on every page:

- Symbols are written without a package prefix; they are all in
  `cl-falsify`. Examples run in a package that uses `cl-falsify`, except
  on the conditions page, whose examples write the prefix.
- "Signals" lists only conditions cl-falsify signals itself. A test body's
  own conditions are recorded as observations, not signalled.
- Where an implementation behaves differently from the ANSI standard in a
  way that matters, the entry says so.
