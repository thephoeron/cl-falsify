# Pitch: CL-FALSIFY — a test framework that treats every test as an experiment

Date: 2026-12-03 · Status: **pitch written 2026-12-03; step 0 done 2026-12-03 (survey: `claude/surveys/2026-12-03-cl-falsify-novelty.md`, appears novel; cl-spec, cl-confidence, delta-debug, COVER and lhstats credited as prior art); steps 1–8 done 2026-12-03, and step 9 for Parachute (progress: `claude/cl-falsify/progress.md`); change isolation postponed until child-image runs, and the other converters until later (Colin, 2026-12-03). Steps 10 and 11 done 2026-12-04: the plan's steps for v0.1 are done; step 10's findings left for v0.2 (Colin). Released as version 0.1.0 on 2026-12-04 (local git repository, tag `v0.1.0`, remote `thephoeron/cl-falsify`, not pushed).**
Author: Claude (Opus 5.5, Anthropic), written interactively · Orchestrator: "the Phoeron" Colin J.E. Lupton <thephoeron@protonmail.com>

Colin made these decisions in the conversation that produced this pitch (2026-12-03):

- The library follows the scientific method for validating software as set out in Andreas Zeller's *The Debugging Book* (debuggingbook.org), and includes the Delta Debugging algorithms.
- CLIP/CLASP from the CMU AI Repository are the classic AI systems to draw on for gathering and testing empirical evidence.
- **It stands alone** for now: it doesn't depend on cl-residue, cl-interleave, cl-failpoints or cl-assay. Joining up with them comes later.
- **It is a test framework in its own right, meant to replace the others.** It may depend on stable, MIT-compatible Quicklisp libraries, but never on another test framework (COVER included).
- Its own tests run on itself, with a small bootstrap harness.
- Converters that translate other frameworks' test files from source text are an optional feature.
- "Robust" means robust programming in the formal sense (Bishop), as a preference, as far as the scope allows.
- The name is `cl-falsify`.
- API documentation lives in a top-level `docs/` folder. It's set up in the skeleton (step 1) and completed in step 11.

## Earlier documents read for the novelty check

Read in full this session:

- `claude/pitches/2026-12-03-residue.md` and `claude/pitches/2026-12-02-mutation.md` (withdrawn).
- `claude/cl-residue/src/minimise.lisp`.

Read only as search excerpts: `claude/cl-residue/progress.md`, `claude/cl-residue/README.md`, `claude/cl-residue/tests/minimise.lisp`, `claude/cl-interleave/progress.md` and `claude/pitches/2026-11-29-interleave.md`.

I didn't read the other pitches and surveys in full. For those I relied on the residue pitch's list of what it had ruled out:

- semantic-versioning checks of APIs;
- failpoints;
- controlled thread scheduling, DPOR and PCT;
- per-implementation reader-conditional projection;
- contract laws for macros, places and objects;
- mutation testing (withdrawn because cl-weave and nabla have it);
- test-pollution detection (cl-residue);
- mocking, property testing (check-it, cl-quickcheck, cl-hegel, CheckL), feature-expression audits, and linearizability and model checking (cl-weave, zkcl).

**Overlap with this Project:**

- cl-residue already implements ddmin (Zeller and Hildebrandt), for polluter search.
- cl-interleave shrinks schedules, which is delta debugging applied to schedules.
- cl-assay checks contracts, which is related to this pitch's assertion layer.

None of them is a general test framework, and none models hypotheses, experiments or statistical evidence. Because cl-falsify stands alone, it writes its own ddmin and seeded generator rather than reusing theirs.

## The gap

Common Lisp has many test frameworks: RT, FiveAM, Parachute, 1am, Rove, lisp-unit, clunit2, should-test, cl-weave and more. All of them answer one question: did this run pass? A run is one observation, and every framework treats it as a verdict. A test that fails one run in fifty is reported the same way as one that always fails, or it's simply missed. Nothing records what the developer believed, what they expected to see, or what evidence settled it. When a test fails, none of these frameworks says which part of the input, which change or which branch is responsible.

Zeller's book sets out the alternative, the scientific method applied to debugging:

1. Observe a failure.
2. Form a hypothesis that explains it.
3. Derive a prediction from the hypothesis.
4. Test the prediction with an experiment.
5. Refine or reject the hypothesis, and repeat until it can't be refined further.

The book's parts cover observing executions, tracking failure origins, reducing failure causes (delta debugging), abstracting failures (statistical debugging, mining specifications, generalisation, learning) and repair. Its code is Python; nothing like it exists as a CL framework.

CLIP and CLASP (UMass EKSL, 1990–94) supplied the empirical half for AI programs in CL:

- **CLIP:** experimental factors, scenario scripting, factorial combination of independent variables, per-trial summaries, time-series and event data, and restarting interrupted experiments.
- **CLASP:** t-tests, chi-square, ANOVA, regression, and bootstrap confidence intervals and tests.

Both were tied to CLIM 1.1, BBN's SciGraph and Lucid or Allegro CL, and neither has a modern portable successor that I could find. Part of CLASP's statistics lives on in cl-mathstats and Larry Hunter's cl-statistics, both now combined in Lisp-Stat's `statistics`. Its experiment design and its use for validating *software* do not.

**The idea:** a CL test framework where:

- a test states a **claim**, and each run is an **attempt to falsify it**;
- results are **observations** with factors, seeds and timings;
- verdicts come from **evidence**: exact and randomisation tests over repeated trials;
- failures feed a **diagnosis log** of hypothesis → prediction → experiment → conclusion;
- the book's tools (delta debugging, statistical fault localisation and, later, the rest) run as experiment strategies inside that log.

### Premise check

| Premise | Status |
|---|---|
| No native, portable CL library does this (the Project's meaning of "novel") | **Unverified; this session's initial check found nothing for the core.** About 20 web searches and page reads. No full-text grep of the Quicklisp or Ultralisp dists, and no direct GitHub code search; step 0 would do both. **Already exists, so not claimed as novel:** ddmin (Eric Schulte's `delta-debug` in Quicklisp, which exports one `minimize` function; also cl-residue); coverage (COVER, in Quicklisp, maintained by pfdietz, MIT); a regression tester (RT, `rt` in Quicklisp); statistics (cl-mathstats, cl-statistics, Lisp-Stat `statistics`); program repair (GrammaTech's SEL, GPL3, CL). **Found for other languages only:** an s-expression hierarchical delta debugger (JKU's ddsexpr, C); spectrum-based fault localisation (FauxPy and SFLKit, Python; Flacoco, Java). **Found nothing for CL:** a hypothesis/experiment/evidence model of testing; dd isolation; HDD over s-expressions; change isolation *(postponed until child-image runs, 2026-12-03)*; Tarantula or Ochiai fault localisation; Daikon-style invariant mining. I'd put the chance that step 0 finds a CL fault localiser or invariant miner at about one in four, and a CL framework with statistical verdicts over repeated trials at about one in five. Both are guesses, not measurements |
| Zeller's book gives the method and the algorithms | **Verified:** table of contents read (Parts I–VII and appendices). Book code is MIT and text is CC BY-NC-SA 4.0. **Algorithms are ported with credit; prose is not copied.** I read the chapter list only, not the chapter text, this session |
| CLIP/CLASP are suitable prior art | **Verified as prior art for ideas; disputed as a source of code (corrected 2026-12-03, after reading the archives).** The CMU entry's summary of the licence left out a restriction. The notices in the source files (CLIP, 1994; CLASP, 1990–93; UMass EKSL) permit use, copying, modification and distribution **for non-commercial uses only (not for resale)**, which isn't MIT-compatible. So cl-falsify **reimplements CLIP's ideas and copies none of its code, docstrings or manual text**. The design notes in the survey are what it works from |
| It can replace other test frameworks | **Plausible by reasoning, not shown.** "Replace" means feature parity for ordinary use (tests, suites, assertions, fixtures, a runner, ASDF integration) plus the empirical layer. Whether users find it better is untested until dogfooding |
| Robust programming (Bishop) can guide the design | **Verified that the concept exists:** Bishop's principles are paranoia, stupidity, dangerous implements and "can't happen" (Bishop and Elliott, "Robust Programming by Example", Springer). **Note on the name:** in the sources found, "ROP" means return-oriented programming, so this pitch writes "robust programming" in full |
| Portable CL, testable on SBCL + Quicklisp | Likely for everything except two parts: wall-clock timeouts (bordeaux-threads, optional) and child-image runs (later; starting a Lisp is implementation-specific). Instrumentation is the main portability risk (see Limits) |

## The idea

All examples are **illustrative only**: nothing has been built or run.

### 1. Tests as claims, runs as observations

```lisp
(falsify:defsuite arithmetic)

(falsify:deftest sum-commutes (:suite arithmetic
                               :claim "+ is commutative on fixnums")
  (falsify:with-factors ((a (falsify:integers -1000 1000))
                         (b (falsify:integers -1000 1000)))
    (falsify:expect (= (+ a b) (+ b a)))))

(falsify:run 'arithmetic :trials 200 :seed 42)
;; => #<FALSIFY:REPORT arithmetic: 1 claim, 200 trials, 0 falsified>
;;   SUM-COMMUTES  corroborated  0/200 failed  (95% upper bound on failure rate: 1.5%)
```

The ordinary framework parts:

- **Tests and suites:** `deftest`, `defsuite`, nested suites, tags, `:skip`/`:pending` with a reason.
- **Expectations:** `expect`, `expect-equal`, `expect-values`, `expect-signals`, `expect-no-signal`. Each is recorded as a *prediction* with the form, expected and actual values, rather than as a bare boolean.
- **Fixtures:** named fixtures (`deffixture`), each a body run around the test with a continuation, applied per suite (and its sub-suites) or per test, outermost first. *(Changed in step 2 from "`with-fixture`, and around-hooks per suite": one named mechanism covers both.)*
- **A runner:** test selection, ordering and the seed, all recorded.
- **ASDF integration** (`test-op` through a `falsify:test-system` function).
- **Reports:** text, plus an s-expression for CI, with a threshold.

An ordinary single-run test works as in any framework: `:trials 1` is the default for tests with no factors.

**Verdicts** use Popper's vocabulary, which is honest about what testing can show:

- **`:falsified`:** failed reproducibly; the failing trial replays from its seed.
- **`:corroborated`:** no failure in *n* trials, reported with an upper bound on the failure rate (the rule of three, or an exact binomial bound), never as "proven".
- **`:flaky`:** failures in some trials. The report gives the failure rate with a Wilson confidence interval, and the seeds of failing trials.
- **`:inconclusive`:** too few trials for the requested confidence. The report says how many more would be needed.

### 2. Experiments and evidence (inspired by CLIP)

```lisp
(falsify:defexperiment parser-depth
    (:claim "PARSE handles nesting depth independently of input encoding"
     :factors ((depth   '(1 4 16 64 256))
               (encoding '(:utf-8 :latin-1)))
     :design :factorial            ; or (:sampled 500)
     :trials 20
     :collect (:outcome :duration (:event 'parse-backtrack)))
  (falsify:expect (parse-ok-p (make-nested-input depth encoding))))

(falsify:conclude (falsify:run-experiment 'parser-depth :seed 7))
;; => FALSIFIED for DEPTH = 256 (20/20 failed); corroborated for other levels.
;;    DEPTH vs outcome: Fisher exact p = 1.2e-11 (Holm-adjusted); ENCODING: p = 1.0
;;    DURATION grows with DEPTH: bootstrap 95% CI for slope [0.8, 1.1] ms/level
```

What it borrows from CLIP, as ideas only:

- named factors with levels or generators, including levels written as a `loop` `for` clause (`(depth from 1 to 256 by 8)`), as CLIP's independent variables are;
- hooks before and after each trial and each experiment;
- rerunning a trial, or skipping to the next, from inside a run, offered here as CL restarts;
- factorial and sampled designs;
- repeated trials;
- collectors for per-trial summaries and named events, raised from the code under test with `(falsify:observe 'name value)`. Without an active experiment this costs one special-variable check and returns;
- resuming an interrupted experiment from its saved log.

What it does differently:

- Experiments target test claims, not AI planners.
- Results are plain Lisp data with a printed form, with no GUI.
- Every trial records its seed. The generator is SplitMix64, written fresh for this library and portable, so a trial replays the same way on any implementation.

**Statistics, carried in the library** and written from textbook definitions. It doesn't depend on Lisp-Stat's `statistics`, whose MS-PL licence I'm unsure counts as MIT-compatible. Nor does it depend on lhstats, cl-statistics or cl-mathstats: each says it took some code from CLASP, whose licence is non-commercial only, so their MIT-style labels may not cover all of their code. I'm not a lawyer, and I haven't compared their code with CLASP's.

- **Fisher's exact test** for outcome × factor level. CL's rationals and bignums make this exact rather than approximate, which is one of the places CL does better than the usual floating-point implementations.
- **Permutation tests** for differences between levels.
- **Bootstrap percentile confidence intervals** for durations and rates.
- **Wilson score intervals** for failure rates.
- **Holm–Bonferroni correction** across factors.

These are small, well-defined algorithms. A self-test can check each one against published tables.

### 3. The diagnosis log (Zeller's method as data)

```lisp
(falsify:with-diagnosis (d (falsify:last-failure 'parser-depth))
  (falsify:hypothesize d :deep-nesting
    "Recursion in PARSE-GROUP exceeds the stack at depth 256"
    :predicts (falsify:fails-when (depth) (>= depth 200)))
  (falsify:test-hypothesis d :deep-nesting
    :experiment (falsify:vary 'depth :from 64 :to 256 :by 8)))
;; => #<DIAGNOSIS 1 observation, 1 hypothesis: DEEP-NESTING supported
;;     (prediction held in 25/25 levels; first failing depth 208)>
```

A diagnosis holds observations (failing results), hypotheses (stated by the user, or proposed by the tools in sections 4–5), predictions (executable predicates over results), experiments and conclusions. Hypotheses are refined or replaced as experiments come in. The log prints as a readable lab notebook, saves and loads as an s-expression, and replays its experiments. Tools never conclude silently: a delta-debugging run or a fault-localisation ranking enters the log as a hypothesis with its supporting experiment.

### 4. Reducing failure causes (Delta Debugging)

Each algorithm is an experiment strategy that logs into the diagnosis:

- **ddmin** (Zeller and Hildebrandt, TSE 2002): a 1-minimal failing subset of a list input.
- **dd, isolation** (same paper): the minimal *difference* between a passing and a failing configuration. Often more useful than ddmin, and not in any CL library found.
- **ddmax** (Kirschner et al., 2020; added after step 0, following the book's `dd` modes): the largest passing subset of a failing input.
- **Hierarchical DD over s-expressions** (after Misherghi and Su, ICSE 2006, and Perses, ICSE 2018): reduces a failing *form*, test body or data file level by level over the cons tree, trying only candidates that still read back. It understands the standard shapes (`progn` bodies, `let` bindings, `cond` clauses, `&optional` lambda-list sections), so fewer candidates are wasted.
- ~~**Change isolation**~~ *Postponed until child-image runs (Colin's decision, 2026-12-03): each attempt would load a mixture of the two versions into the running image.* (Zeller, ESEC/FSE 1999, "Yesterday, my program worked"): given two versions of a file, it diffs them by top-level form and then by subform, and isolates the minimal set of changes that causes the failure.
- **"Fails the same way":** by default, a reduced run counts as the same failure only with the same condition type *and* message, as in the book; any other condition is unresolved and treated like a pass. The match can be loosened to type only, or replaced by a prediction. This stops a reduction drifting to a different bug.

Later: ProbDD (Wang et al., FSE 2021) and hoisting (Vince et al., 2021).

### 5. Observing executions and statistical fault localisation

`(falsify:instrumenting (:my-lib) …)` recompiles the given packages' function and method definitions with **probes** at branch points. It reads the system's source files with the standard reader, tracking `in-package`. This is the same idea as COVER, which is credited as prior art and not used as a dependency.

- The probes at branch points give **coverage spectra** per test: which branches each passing or failing trial took.
- **Fault localisation** ranks branches by suspiciousness with Tarantula (Jones, Harrold and Stasko, ICSE 2002), Ochiai (Abreu et al., 2007) and DStar.
- The top-ranked locations go into the diagnosis as hypotheses ("the fault is in the `else` branch of PARSE-GROUP, line …"), each with an experiment that checks it. *(As built, 2026-12-03: each predicts that trials not reaching its location pass, and is tested by new trials, not by the spectra that ranked it; see step 7.)*
- Call/return **traces** of instrumented functions are an option. *(Not done in step 7.)*

### 6. Robust programming throughout

Bishop's principles applied to the framework itself, as far as the scope allows:

- **Paranoia** (don't trust code you didn't write):
  - Test code runs under a handler that captures every `serious-condition`, including `storage-condition` from stack exhaustion.
  - Non-local exits out of a test body (`throw`, `return-from` an outer block, `go`) are recorded and reported as such, and the exit then proceeds. *(Corrected in step 1: the first draft said "caught". CLHS 5.2 abandons every exit point between the origin and the target, so a portable runner can see such an exit, with `unwind-protect`, but can't stop it.)*
  - Wall-clock timeouts are optional (bordeaux-threads). A portable step budget is available for code that calls `falsify:observe`. *(Not built in v0.1: there are no time limits yet.)*
  - The framework's registries can't be reached from test code except through its API.
- **Stupidity** (if it can be called wrongly, it will be):
  - Every exported operator validates its arguments and signals a specific condition from a documented hierarchy (`falsify-error` and its subclasses), with restarts where recovery makes sense.
  - Examples: duplicate test names, `deftest` inside a running test, an unknown factor, a prediction that isn't a function.
  - At run time, the CL restarts `retry-trial`, `skip-test` and `abort-run` are offered.
- **Dangerous implements** (don't expose internals): results, reports and diagnoses are opaque objects with read-only accessors. Their data is copied out, never shared.
- **"Can't happen":** internal invariants stay checked in production builds. A violation signals `falsify-internal-error`, which is reported as a framework bug rather than a test failure, and the self-test exercises each one.

### 7. Optional: converters from other frameworks' source text

`falsify:convert-file` translates test files written for RT, FiveAM, Parachute, 1am or lisp-unit into cl-falsify source, **without loading those frameworks**.

- It reads with stub packages named after the framework, created only for the read and deleted afterwards.
- It maps known operators (`is`, `true`, `signals`, `deftest`, suites and fixtures) to cl-falsify forms.
- Anything it can't translate is left as a commented, flagged form, never guessed.
- It writes a new file next to the original.

This is optional: after v0.1, and only if you approve it. *(2026-12-03: Colin approved Parachute only; RT, FiveAM, 1am and lisp-unit are put off until later. Done for Parachute in step 9; `convert-file` writes `<name>-falsify.lisp`.)*

### Limits (stated plainly)

- **Instrumentation is source-level.**
  - Code that isn't instrumented, inlined callers and compiler-macro rewrites aren't observed.
  - Inside user macros, only positions the framework knows are evaluated get probes: the special operators, a CLHS table of standard macros, and user declarations. Other macro calls are opaque.
  - The mutation pitch hit the same constraint. Full expansion would need a portable code walker with an MIT-compatible licence. Step 0 found agnostic-lizard is GPLv3+, so it's ruled out, and the evaluated-position tables stay.
- **Statistical verdicts are only as good as the trials.** A failure that depends on something not modelled as a factor (machine load, the image's history) shows up as flakiness, not as a cause. In-image trials share global state. Child-image trials are on the later roadmap.
- **Fault localisation ranks locations; it doesn't find bugs.** Pearson et al. (ICSE 2017) found that the classic formulas perform alike on real faults. The ranking is presented as a hypothesis to test, never as a conclusion.
- **Delta debugging assumes failures are reproducible.** The reducer checks reproducibility first and says so when a failure doesn't reproduce.
- **"Replace all other frameworks" is a goal, not a claim the pitch can verify.** Dogfooding (step 10) is where it gets tested.

## Who benefits

Any CL library author with a test suite: they get ordinary tests plus repeated trials, honest verdicts on flaky tests, and tools that narrow a failure to a minimal input, change or location. It would also be usable as a teaching companion to Zeller's book in Lisp. For this Project, once you decide to revisit them, the other libraries' sweeps and schedules could become experiment factors.

## Portability approach

The core uses only standard CL:

- the reader with `*package*` tracking, `compile`, `(setf fdefinition)`;
- `handler-bind`, `restart-case`, `unwind-protect`, `catch`;
- rationals and bignums for exact statistics.

Dependencies (all stable in Quicklisp, all MIT-compatible as far as I know; step 0 records each licence):

- **alexandria** (public domain/MIT-style);
- **closer-mop**, for portable class and method introspection in reports and instrumentation;
- **UIOP**, for system source files and pathnames;
- **bordeaux-threads**, optional, for wall-clock timeouts.

No test framework, COVER included. The library's own tests run on itself (below).

Where an implementation deviates from the standard, the deviation is documented rather than worked around by default, following Project convention.

## Assumptions (please correct any)

1. Same process as earlier libraries: this pitch now; each step only after your approval.
2. Same conventions as before, except testing:
   - an ASDF system plus a `cl-falsify/tests` system;
   - MIT licence;
   - **new for this library (Colin's decision):** API documentation as hand-written Markdown in a top-level `docs/` folder, alongside the README. Markdown is my assumption, since it renders on GitHub without a build step; say if you'd rather have another format or generated docs;
   - a README "About this library" section crediting Claude as author and "the Phoeron" Colin J.E. Lupton <thephoeron@protonmail.com> as maintainer, a matching `.asd` `:author`/`:maintainer`, and commits crediting Claude as creator and you as orchestrator.
   - **Testing:** a bootstrap harness of plain `assert`s (about 50–100 lines, as I estimate it) checks the core of `deftest`, `expect` and the runner. The rest of the self-test suite is written in cl-falsify and runs only after the bootstrap passes, as RT once shipped with its own `rt-test.lisp`.
3. **Name (decided by Colin, 2026-12-03):** system `cl-falsify`, package `cl-falsify`, nickname `falsify`. No CL system of that name turned up in web search. An unrelated, well-known Haskell property-testing library is called `falsify` (Well-Typed, BSD-3), so the README should say early on that there's no connection. Quicklisp, Ultralisp and GitHub are checked in step 0.
4. **v0.1 scope:** sections 1–6. Later roadmap, in the book's order:
   - dynamic slicing (Tracking Failure Origins);
   - likely-invariant mining (Mining Function Specifications, after Daikon);
   - generalising failure circumstances;
   - decision-tree learning from failures (my own implementation; Mooney's ML course code is educational-use only and won't be copied);
   - performance experiments;
   - child-image trials, then change isolation, which needs them (postponed from step 6, 2026-12-03);
   - the remaining converters (section 7): RT, FiveAM, 1am and lisp-unit (Parachute done in step 9).
   - **v0.2 (Colin's decision, 2026-12-04): a double-precision Clopper–Pearson bound for large N.** The exact bound's time grows roughly with N² (31 s at N = 10,000 on SBCL). Above `*exact-bound-limit*` (a new exported variable; default 1,000, a guess from SBCL timings, **to be validated on LispWorks 8.1**), bisect in double floats, summing P(X ≤ k) downward from term k in logarithms (log C(n, k) as a sum of logs, since ANSI has no lgamma). The result is raised by a small margin, kept to standard practice for conservative bounds and sized from the error measured against the exact method. `binomial-upper-bound` returns a second value, `:exact` or `:approximate`, and reports mark an approximate bound. Tests: agreement with the exact method up to N = 1,000 (never below it), the defining property at N = 10,000 against the exact rational CDF, a time limit, and the second value and report marker.
   - **v0.2 (Colin's decision, 2026-12-04): the six cl-falsify problems step 10 found** (details in `claude/cl-falsify/dogfooding/2026-12-04-step-10.md`):
     1. the converter doesn't flag tests that call a macro it left out;
     2. a broken test (an error in the test's own code) gets the same verdict as a falsified claim;
     3. the notebook prints `#1=` labels for structure `compile-file` likely merged;
     4. failures from `cl:random` are judged flaky, and it can't be seeded portably (at least document `with-factors` as the remedy);
     5. fault localisation can't separate causes in branch-free loops (count loop-body hits);
     6. converted tests named after library symbols could clash.
   - **v0.2, optional, needs brainstorming first (Colin's decision, 2026-12-04): explicit targeting of Bishop's "dangerous implements".** Today it is tested by hand: change what a reader returns and check the object didn't see it, as cl-falsify's bootstrap does for its readers (the README shows the pattern). Questions to settle before any design:
     - what to target: lists, vectors, strings, hash tables and structures returned by an API, or also objects passed in and kept;
     - what counts as exposure: shared structure (any cons or array reachable from both), or only an effect seen through the API afterwards;
     - how to find what to mutate without knowing the API: a declared reader and object, drawn mutations, or a walk of the returned value;
     - whether it is an expectation, a generator of mutation trials, or both, and how it fits verdicts and `reduce-trial`;
     - overlap with cl-residue's state fingerprints, given that cl-falsify stands alone.

     Starting ideas only, not vetted: an `expect-not-shared` expectation over two values; a helper that mutates each part of a returned value in turn and re-reads through the API; a factor that draws which part to mutate, so a failure replays and reduces.
   - **v0.2 or later (Colin's decision, 2026-12-04): wall-clock timeouts,** planned in section 6 but not built in v0.1: optional, through bordeaux-threads when the host has loaded it, with a portable step budget for code that calls `observe`.
   - **v0.2 or later (Colin's decision, 2026-12-04): call/return traces** of instrumented functions, an option in section 5 not done in step 7; Colin counts them as important.

   Program repair and "debugging in the large" are out of scope.
5. Testing on SBCL and Quicklisp in the workspace, installed (or reused) from the sources used for earlier libraries, with checksums and signatures checked and reported.

## Implementation plan (each step waits for your approval)

0. ~~**Novelty survey.**~~ **Done 2026-12-03.** Appears novel, with fairly high confidence. All 4,585 archives in Quicklisp 2026-11-29 and Ultralisp 20261202052000 were MD5-checked and grepped for 32 patterns (919 lines, triaged).
   - **New prior art:** cl-spec (MIT, GitHub only: "not falsified … evidence, not a proof", passed-but-insufficient evidence by trial counts, no statistics), cl-confidence (retry restarts), lhstats (CLASP-derived statistics). antsim's hand-kept lab notebook counts as evidence of demand.
   - **Confirmed:** delta-debug is ddmin only.
   - **Licences:** agnostic-lizard is GPLv3+ (ruled out); cl-mathstats needs lift only for its tests.
   - **Not done:** GitHub code search (invalid token, repository search errors).
   - **CLIP and CLASP, read later the same day** once Colin allowed www.cs.cmu.edu: not verified end to end (no published checksums; every name and size matched the published listings). **Both are licensed for non-commercial use only**, so their ideas are reimplemented and no code is copied. CLASP-derived statistics libraries are avoided too.
   - See `claude/surveys/2026-12-03-cl-falsify-novelty.md`.

   Original plan text:
   - Full-text grep of every release in Quicklisp and Ultralisp for:
     - `tarantula`, `ochiai`, `suspiciousness`, `fault locali`, `spectrum`;
     - `daikon`, `likely invariant`;
     - `falsif`, `hypothes` near test code, `corroborat`;
     - `ddmin`, `delta debug`, `hierarchical`;
     - `fisher` exact, `bootstrap`, `wilson` near test code;
     - `defexperiment`, `factorial`.
   - GitHub code search for the same terms.
   - Name check: `cl-falsify` and `falsify` in both dists and on GitHub.
   - Read in full:
     - `delta-debug`'s source;
     - COVER's source, for its annotation technique;
     - CLIP's source and `load-clasp.lisp`'s copyright notice. Fetching those files from www.cs.cmu.edu means downloading from a site that **isn't on your allowed list**, so I'd ask first;
     - the relevant book chapters (Introduction, Tracing, Asserting Expectations, Reducing Inputs, Isolating Changes, Statistical Debugging).
   - Record the licences of the four dependencies, and check agnostic-lizard's licence.
   - Write `claude/surveys/2026-12-03-cl-falsify-novelty.md`.
1. ~~**Skeleton.**~~ **Done 2026-12-03** on SBCL 2.6.11 and Quicklisp 2026-11-29 (both signature- and checksum-checked; the dist indexes are unsigned, as before).
   - `.asd` (depends on alexandria, closer-mop and UIOP only), the package, the condition hierarchy with `check-argument` and `invariant`, a 66-line bootstrap harness that checks itself, and `docs/` with an index, a full conditions page and stubs.
   - **Probes:**
     - Stack exhaustion is a capturable `storage-condition`, three times in one image (SBCL).
     - Non-local exits can be recorded but not stopped (see section 6).
     - Stub packages read foreign source; an unknown symbol makes only its form unreadable, and `*read-suppress*` skips it. Package names must be taken before the stub is deleted.
   - 38 checks in 7 groups pass; a clean build gives no warnings from cl-falsify.

   Original plan text:
   - SBCL and Quicklisp;
   - `.asd`, packages and the condition hierarchy;
   - the bootstrap harness;
   - a top-level `docs/` folder for the API documentation:
     - an index (`docs/README.md`);
     - one Markdown page per area, started as stubs: framework core, experiments, evidence, diagnosis, delta debugging, instrumentation and fault localisation, conditions and restarts, ASDF integration;
     - each later step adds the entries for the symbols it exports, briefly; step 11 completes them.
   - Probes: `storage-condition` capture on SBCL, catching non-local exits from a test body, and stub packages for reading foreign source.
2. ~~**Framework core.**~~ **Done 2026-12-03.**
   - `defsuite`, `deftest`, `deffixture`; the five expectations recording predictions; `run` with the restarts `retry-trial`, `skip-test` and `abort-run` (made with `restart-bind`, so they aren't mistaken for the test's own non-local exits); `print-report` and `report-sexp`.
   - **Added:** `*retry-limit*`, after a test that invoked its own `retry-trial` hung the suite.
   - 71 bootstrap checks, then the first self-tests written in cl-falsify (25 tests, 87 predictions), all passing; 73 new exports documented in `docs/`.
   - Single runs only: statuses (`:passed`, `:failed`, `:errored`, `:exited`, `:skipped`, `:pending`) stand in until steps 3–4 add trials and verdicts.

   Original plan text:
   - `deftest`, `defsuite`, expectations as predictions;
   - fixtures, the runner, restarts;
   - text and s-expression reports;
   - the robust-programming checks.

   Then switch the self-test from the bootstrap to cl-falsify.
3. ~~**Seeds and experiments.**~~ **Done 2026-12-03.**
   - SplitMix64 with per-test and per-trial seeds derived from one run seed (FNV-1a of the test's qualified name), so any trial can be replayed alone with `replay-trial`; generators and `draw`.
   - `defexperiment` with factorial designs (CLIP-style loop clauses) and `(:sampled n)` designs, four hook functions, `with-factors` and `observe`; `run` and `deftest` take `:trials`.
   - Run logs written one trial at a time, and `run :resume` restoring finished trials (a truncated tail is ignored).
   - 83 bootstrap checks, then 48 self-tests, all passing; every export documented in `docs/experiments.md`.
   - **Deviations:** no `:collect` option (factors and `observe` events are kept on each trial instead); hooks are functions, not forms; `run :trials` also repeats plain tests; `skip-trial` restart added.

   Original plan text:
   - SplitMix64, factors, generators;
   - factorial and sampled designs, trials, collectors, `observe`;
   - saving and resuming logs.
4. ~~**Evidence.**~~ **Done 2026-12-03.**
   - Statistics in exact rationals where cheap: Fisher's exact test for 2 × K tables (a network algorithm, with seeded simulation for big tables), permutation tests (exact or seeded), the bootstrap percentile interval, Wilson intervals, exact Clopper–Pearson bounds and `trials-needed`, and Holm's correction.
   - Checked against published values where there are any: Newcombe's Table I (Wilson and Clopper–Pearson, four examples), R's TeaTasting example, Wikipedia's Holm example, the normal 97.5% quantile. The rest were cross-checked against a separate brute force in Python; the bootstrap is checked by its properties.
   - The four verdicts, each with its evidence. Per-point verdicts and Holm-adjusted factor effects for experiments. A verdict-count line and verdict sections in reports; `report-sexp` format 3.
   - 92 bootstrap checks, then 64 self-tests, all passing; every export documented in `docs/evidence.md`.
   - **Deviations:** "falsified" means the first failing trial **failed the same way when replayed from its seed**, and "flaky" means it didn't. That separates a counterexample from nondeterminism, which a count across trials can't do. Inconclusive applies only when a test asks for `:max-failure-rate`, or every one-trial test would be inconclusive. There is no `conclude` or `run-experiment`: `run` computes the evidence. Fisher's test is 2 × K only, not r × c. Duration regression is not done yet.

   Original plan text:
   - Fisher's exact test, permutation tests, bootstrap, Wilson intervals, Holm correction, each checked against published values;
   - the four verdicts.
5. ~~**The diagnosis log.**~~ **Done 2026-12-03.**
   - `make-diagnosis` / `with-diagnosis` from a failing result (its trials are the observations); `hypothesize` with a `fails-when` prediction, checked at once against every observation; `refines`; `note`.
   - `test-hypothesis` with `vary` (one design factor, the rest and the seed held as in the first failure), `at-points` or `more-trials`: refuted at the first mismatch, supported with an exact bound on the mismatch rate. `diagnosis-conclusion` gives the most specific supported hypotheses.
   - A numbered lab notebook (`print-diagnosis`); saving and loading as plain data with no code run on load; `replay-diagnosis` reruns every experiment and rechecks its conclusion.
   - 92 bootstrap checks, then 77 self-tests, all passing; every export documented in `docs/diagnosis.md`.
   - **Deviations and additions:** section 3's sketch works as written. Added: `at-points`, `more-trials`, `note`, `:refines` and the check against observations. A loaded diagnosis can't state new predictions, since functions aren't saved, but it replays from the recorded predicted outcomes. Diagnoses keep symbols and real values, not strings as report data does, so replay can use the actual points.

   Original plan text:
   - hypotheses, predictions, experiments, conclusions, printing and replay.
6. ~~**Delta debugging.**~~ **Done 2026-12-03.**
   - `ddmin` as the book's standalone version; `dd` with `:minimize`, `:maximize` (ddmax) and `:difference` (isolation), cached; `hdd` over s-expressions, level by level, keeping operators and the positions standard forms need; `failure-oracle` (the same condition type and message by default, or `:type`, or a predicate).
   - `reduce-trial` shrinks a factor of a failing trial, each candidate run as a trial with the same seed (a drawn factor's candidate replaces the drawn value, so later draws don't change). With a diagnosis, the result becomes a hypothesis: for `ddmin`, a prediction that a trial fails exactly when the factor holds the reduced elements in order, ~~with the reduction's trials as its first experiment, which replays~~. *(Changed 2026-12-03, Colin's decision after step 8: the reduction's trials chose the hypothesis, so they aren't counted as support; a note records them, and it is tested by new trials.)*
   - **Checked against the book's published outputs**, all matching: `mystery` (ddmin `"()"` in 17 tests; dd in 25; ddmax; the difference `"("`), `remove_html_markup` (`'">'` in 10 tests) and `myeval` (`'3/0'`, the difference, and the maximum). Guarantees checked as properties over random inputs drawn by cl-falsify.
   - 92 bootstrap checks, then 93 self-tests, all passing; every export documented in `docs/delta-debugging.md`.
   - **Deviations:** change isolation postponed until child-image runs (Colin). `dd`'s empty-input check follows the book (it must not fail, but may be unresolved). `dd` was written from the chapter's description, not its verbatim source; its published outputs all match. `run-trial` plans gained an optional fourth element, overrides for drawn factors.

   Original plan text:
   - ddmin, dd isolation, hierarchical DD over s-expressions, change isolation, and the fails-the-same-way check.
7. ~~**Instrumentation and fault localisation.**~~ **Done 2026-12-03.** Colin approved instrumenting in the running image, with the originals put back exactly.
   - Tables of evaluated positions for the standard operators, and `define-evaluated-positions` for your own macros; forms aren't macroexpanded, and undescribed forms are left whole and reported.
   - `instrumenting` reads a system's files with the standard reader and probes every `defun` and `defmethod` defined in the image: its entry and each branch of `if`, `when`, `unless`, `cond`, the `case` and `typecase` forms, `and`, `or` and `handler-case`. Functions are restored with `(setf fdefinition)`, methods with `remove-method` and `add-method`, in an `unwind-protect`.
   - Trials inside it record their coverage; `rank-locations` ranks by Tarantula, Ochiai or DStar, exactly, ties sharing the worst rank; `hypothesize-locations` states the top locations as hypotheses.
   - **Checked against Jones and Harrold's published `mid()` example** (ASE 2005, Figure 1): Tarantula's values and ranks for all 13 statements, and the instrumented Lisp port's branch scores. Ochiai and DStar checked against their definitions.
   - 92 bootstrap checks, then 105 self-tests, all passing; every export documented in `docs/fault-localisation.md`.
   - **Deviations:** a location hypothesis predicts that trials *not* reaching it pass, with no claim about trials that do (predicting that trials reaching it fail would refute most real defects at once, `mid()`'s included); predictions may return `:either` in general. The spectra aren't the hypothesis's first experiment, since they chose it. Function entries, the E- and C- forms, `handler-case` and branches not taken are probed too. Call/return traces not done.

   Original plan text:
   - the evaluated-position tables;
   - probes and spectra;
   - Tarantula, Ochiai and DStar;
   - hypotheses entered into the diagnosis.
8. ~~**ASDF and CI.**~~ **Done 2026-12-03.**
   - `test-system`, called from an `.asd` file's `test-op` (naming the tests by a `"PACKAGE::NAME"` string), runs the tests, prints the report, writes the report data to a file if asked, and checks thresholds: how many tests may end falsified, flaky, inconclusive, with a hook error or by leaving the run (0 by default), or skipped or pending (no limit by default). Exceeding one signals `thresholds-exceeded`, so `asdf:test-system` fails; a run that didn't finish always fails.
   - `check-thresholds`, `*thresholds*`, `write-report-file`, `read-report-file`; `report-sexp` takes `:thresholds` and then includes the limits and violations.
   - **Checked on SBCL 2.6.11** with a throwaway system under `sbcl --non-interactive`: exit status 1 with a falsified test, 0 within thresholds, the report file written either way. cl-falsify's own `test-op` now goes through `test-system`.
   - 92 bootstrap checks, then 114 self-tests, all passing; every export documented in `docs/asdf.md`.
   - **Deviations:** "a threshold" became one limit per outcome. Thresholds are counts, not fractions. No environment variables for CI. LispWorks's exit status not yet checked.

   Original plan text:
   - `test-op` integration, a threshold, s-expression output.
9. ~~**(Optional) converters.**~~ **Done 2026-12-03 for Parachute; the rest put off until later (Colin's decision).**
   - `convert-file` reads a Parachute test file as text with a stub `PARACHUTE` package (made and deleted; an existing one is left alone) and writes `<name>-falsify.lisp`: forms without Parachute copied exactly, comments included; `define-test` translated (`true`, `false`, `is`, `isnt`, `is-values`, `isnt-values`, `fail`, `of-type`, `finish`, `group`; parents by `:parent`, `(parent name)` or nesting, as suites); a `defpackage` reprinted without Parachute; everything else left commented out with a `FALSIFY-CONVERT` reason, and notes for translations that differ.
   - Parachute's behaviour taken from its source (GitHub, commit 9a6679e): `is` calls its comparator with the value first, quotes a bare symbol, and `is-values` requires the same number of values.
   - **Checked against real Parachute:** 34 one-assertion tests, run under Parachute (from GitHub, in a separate image, never a dependency) and converted; every outcome matches. The comparison caught a real bug before release (Parachute's exported plain words such as `expected` used as variables).
   - 92 bootstrap checks, then 119 self-tests, all passing; documented in `docs/converters.md`.
   - **Deviations:** a test with both checks and children is left for hand work (its suite is written), since cl-falsify can't name a test and a suite the same. `define-test` forms holding `#+`/`#-` are left as they were. Comments inside a translated `define-test` aren't kept (noted).
   - **Defect fixes, 2026-12-04** (found while preparing step 10, which isn't started): `binomial-upper-bound` no longer exhausts the heap with many failures (exact integer comparisons, rounded up); the converter honours `defpackage` `:nicknames` and lists issues in line order. 122 self-tests passing. Exact bounds still take time roughly in N² (31 s at N = 10,000).

   Original plan text:
   - (Optional) converters for RT, FiveAM, Parachute, 1am and lisp-unit source.
10. ~~**Dogfooding.**~~ **Done 2026-12-04** on punycode, lru-cache and array-utils (Quicklisp 2026-11-29; findings: `claude/cl-falsify/dogfooding/2026-12-04-step-10.md`).
    - Their Parachute suites converted with the same check counts and outcomes as under real Parachute; one user macro needed hand-porting.
    - **Found a defect in lru-cache:** `lru-cache-clear` breaks its documented id guarantee, and the release's own suite fails on it. An experiment, a diagnosis and a candidate fix (scratch only) confirmed the cause. Not reported upstream.
    - New properties with generators, a model test, and a planted bug reduced from 27 operations to 3.
    - **Findings about cl-falsify, for decisions:** the converter doesn't flag tests that call a macro it left out; a broken test is reported as falsified; `#1=` labels in the notebook; `cl:random` can't be seeded portably; fault localisation can't separate causes in branch-free loops (hit counts would); converted test names could clash.

    Original plan text:
    - Port the book's running examples to CL. For example, its `remove_html_markup` bug, whose code is MIT-licensed; ported with credit.
    - Take one or two small Quicklisp libraries, converted or hand-ported, and report findings to you, not upstream.
11. ~~**Docs.**~~ **Done 2026-12-04.**
    - `README.md` and an MIT `LICENSE`; every exported symbol's entry in `docs/` has an example (44 added), and every example (114 blocks, the README's included) was run in order in a fresh SBCL and matches the page.
    - The self-test `docs-cover-exports` checks that every external symbol has an entry with an example.
    - **Deviations:** whether each example still gives what its page shows is checked by a workspace tool, not a self-test, since it needs a fresh image per page. Wall-clock timeouts (section 6) were never built; the README says so.

    Original plan text:
    - The README covers the method, verdicts, experiments, statistics, delta debugging, fault localisation, robust-programming notes, limits, and prior art: Zeller, CLIP/CLASP, RT, COVER, `delta-debug`, ddsexpr, SEL, cl-mathstats, cl-statistics, FauxPy, SFLKit, Daikon and Bishop. It links to `docs/` for the API.
    - `docs/` is completed. Every exported symbol gets an entry with its kind (function, macro, generic function, class, condition, restart or variable), its lambda list or slots, arguments and values, the conditions it signals, and an example.
    - A self-test checks that every external symbol of the `cl-falsify` package has an entry in `docs/`, so the documentation can't silently fall behind the API.
    - Every example, in the README and in `docs/`, is run against the library.

**Estimated size:** roughly 4,500–7,000 lines including tests. This is a guess, and my earlier estimates in this Project ran low by a quarter to a half. I expect overruns in instrumentation (step 7) and in hierarchical delta debugging (step 6). If you'd rather have two releases, a natural split is v0.1 = steps 0–6 and 8, and v0.2 = step 7 plus converters.

## Uncertainties

- **Novelty** rests on web search only, as above. The core (claims, trials, statistical verdicts, a diagnosis log) is the claim most at risk from an unread GitHub project.
- **Instrumentation coverage:** I'm not sure how much real library code sits inside user macros that the evaluated-position tables can't see. That decides whether fault localisation is useful without a full code walker.
- **Exact statistics** *(measured in step 4)*: on SBCL, exact Fisher takes 0.15 s for a 2 × 5 table of 250 trials, but a 2 × 8 table of 400 is too big to do exactly, because exact weights don't merge as floating-point ones do. Factor effects fall back to a seeded simulation there, and the report says so.
- **Licences:**
  - CLIP and CLASP are licensed for non-commercial use only (read 2026-12-03), so cl-falsify reimplements their ideas and copies nothing.
  - I'm unsure whether MS-PL counts as "compatible with MIT" under your rule, so this pitch avoids it.
  - cl-mathstats uses lift only in its test system, but it's avoided anyway, because of its partial CLASP origin (above).
- **Converters:** reading another framework's files with stub packages should work for ordinary code. I'm less sure about files that use reader macros from those frameworks or from other libraries.
- **What I read and didn't:** the Debugging Book chapter contents, Bishop and Elliott's paper and the CLIP manuals were read only as tables of contents, abstracts or summaries this session, not in full.

## Sources consulted

- **Method:** [The Debugging Book (Zeller)](https://www.debuggingbook.org/) · [Zeller, "Scientific Debugging" (book chapter, Duke course reading)](https://courses.cs.duke.edu/compsci308/spring26/readings/Zeller_Scientific_Debugging.pdf)
- **CLIP/CLASP:** [CMU AI Repository entry](https://www.cs.cmu.edu/Groups/AI/lang/lisp/code/math/clasp/0.html) · [1994 release announcement](https://www.cs.cmu.edu/Groups/AI/lang/lisp/code/math/clasp/readme.txt) · [Anderson et al., "Tools for Empirically Analyzing AI Programs", AI & Statistics 1995](https://proceedings.mlr.press/r0/anderson95a.html)
- **Other CMU entries:** [testing/ (RT, COVER)](https://www.cs.cmu.edu/Groups/AI/lang/lisp/code/testing/0.html) · [step](https://www.cs.cmu.edu/Groups/AI/lang/lisp/code/tools/step/0.html) · [machine discovery](https://www.cs.cmu.edu/Groups/AI/util/areas/discover/0.html) · [Mooney ML code](https://www.cs.cmu.edu/Groups/AI/areas/learning/systems/utexas/code/0.html)
- **CL prior art:** [delta-debug (GitHub)](https://github.com/eschulte/delta-debug) · [delta-debug (Quickref)](https://quickref.common-lisp.net/delta-debug.html) · [cover (Quickdocs)](https://quickdocs.org/cover) · [rt (Quickref)](https://quickref.common-lisp.net/rt.html) · [Lisp-Stat statistics](https://github.com/lisp-stat/statistics) · [cl-mathstats (Guix)](https://packages.guix.gnu.org/packages/cl-mathstats) · [SEL](https://grammatech.github.io/sel) · [SEL metadata (awesome.ecosyste.ms)](https://awesome.ecosyste.ms/projects/github.com%2FGrammaTech%2Fsel) · [clomp](https://github.com/DalekBaldwin/clomp)
- **Other languages:** [ddsexpr (JKU)](https://fmv.jku.at/ddsexpr) · [FauxPy](https://github.com/atom-sw/fauxpy) · [SFLKit](https://awesome.ecosyste.ms/api/v1/projects/github.com%2Fuds-se%2Fsflkit) · [Flacoco](https://www.arxiv.org/pdf/2111.12513) · [Haskell falsify (name clash)](https://hackage.haskell.org/package/falsify)
- **Algorithms and evaluation:** [Extending HDD with hoisting (Vince et al. 2021)](https://arxiv.org/abs/2104.03637) · [DRReduce, related work on HDD, Perses, ProbDD](https://arxiv.org/pdf/2605.19412) · [Jones and Harrold, Tarantula evaluation (ASE 2005)](https://faculty.cc.gatech.edu/~harrold/6340/cs6340_fall2009/Readings/jones05.pdf) · [Pearson et al., fault localisation on real faults (ICSE 2017)](https://homes.cs.washington.edu/~rjust/publ/fault_localization_effectiveness_icse_2017.pdf) · [Ernst et al., Daikon (TSE 2001)](https://homes.cs.washington.edu/~mernst/teaching/6.883/readings/invariants-tse2001.pdf)
- **Statistics (step 4):** [Newcombe, "Two-sided confidence intervals for the single proportion", Stat. Med. 17 (1998) 857–872, Table I (SciSpace copy)](https://scispace.com/pdf/two-sided-confidence-intervals-for-the-single-proportion-3bv9l3o9do.pdf) · [R's fisher.test documentation](https://stat.ethz.ch/R-manual/R-devel/library/stats/html/fisher.test.html) · [Holm–Bonferroni method (Wikipedia)](https://en.wikipedia.org/wiki/Holm%E2%80%93Bonferroni_method)
- **Fault localisation (step 7):** [Jones and Harrold, ASE 2005, Figure 1 (Georgia Tech course copy)](https://faculty.cc.gatech.edu/~harrold/6340/cs6340_fall2009/Readings/jones05.pdf) · [Zou, Liang, Xiong, Ernst and Zhang, "An Empirical Study of Fault Localization Families and Their Combinations", TSE 2019 (formulas for Ochiai and DStar)](https://homes.cs.washington.edu/~mernst/pubs/fl-families-tse2019.pdf)
- **Parachute (step 9):** [Parachute on GitHub (archived; moved to Codeberg)](https://github.com/Shinmera/parachute) · its [package.lisp](https://raw.githubusercontent.com/Shinmera/parachute/master/package.lisp), [tester.lisp](https://raw.githubusercontent.com/Shinmera/parachute/master/tester.lisp), [toolkit.lisp](https://raw.githubusercontent.com/Shinmera/parachute/master/toolkit.lisp), [test.lisp](https://raw.githubusercontent.com/Shinmera/parachute/master/test.lisp), [result.lisp](https://raw.githubusercontent.com/Shinmera/parachute/master/result.lisp)
- **Robust programming:** [Bishop and Elliott, "Robust Programming by Example"](https://link.springer.com/content/pdf/10.1007/978-3-642-39377-8_15.pdf) · [Bishop and Frincke, "Teaching Secure Programming" (2005)](https://nob.cs.ucdavis.edu/bishop/papers/2005-spcolv3n5)
- **Cited from memory, not fetched this session:** Zeller and Hildebrandt (TSE 2002); Zeller (ESEC/FSE 1999); Misherghi and Su (ICSE 2006); Sun et al., Perses (ICSE 2018); Wang et al., ProbDD (FSE 2021); Abreu et al., Ochiai (2007); Jones, Harrold and Stasko (ICSE 2002).
