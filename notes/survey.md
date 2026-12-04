# Novelty survey: cl-falsify

Date: 2026-12-03 · Step 0 of the cl-falsify plan (`claude/pitches/2026-12-03-cl-falsify.md`), approved by "the Phoeron" Colin J.E. Lupton <thephoeron@protonmail.com>
Author: Claude (Opus 5.5, Anthropic)

## Summary

**I found no Common Lisp library that does what cl-falsify's core proposes.** That core is: tests as claims; repeated, seeded trials; statistical verdicts (confidence bounds, exact tests); CLIP-style designed experiments; and a hypothesis → prediction → experiment → conclusion log. Nor did I find any CL library with dd isolation, hierarchical delta debugging over s-expressions, change isolation, spectrum-based fault localisation or likely-invariant mining.

What I did find, and the pitch should credit:

- **cl-spec** (masatoi, MIT, GitHub only, not in either dist) is the closest prior art, for wording and for evidence:
  - It treats a passing property as "not falsified over the trials … evidence, not a proof", and separates the execution status from **evidence sufficiency**: a run can be `:passed` but `:insufficient`.
  - Its policies count trials and declared cases (`:min-checked-trials`, `:all-declared-cases`, `:requested-trials-completed`).
  - It has seeds, replay and shrinking.
  - Its evidence guide has **no statistics**: no confidence bounds, p-values or flakiness rates. So it overlaps with cl-falsify's verdict vocabulary but not its statistical verdicts, experiments or diagnosis log.
  - It is a contract and property framework that uses check-it and Rove as optional backends, not a stand-alone test framework.
- **delta-debug** (Eric Schulte, public domain, in both dists): **ddmin only**, with memoised test results; one exported function, `minimize`. No dd isolation, no ddmax, no hierarchical reduction. Its executable reduces text by line or patches by diff.
- **COVER** (Waters 1991, maintained by Paul Dietz; in Quicklisp; MIT-style notice with 2018 changes "without restriction"): instruments code by **shadowing `defun`, `defmacro`, `defmethod`, `defgeneric` and `in-package`**, then wraps conditionals. This is prior art for the pitch's instrumentation. cl-falsify won't depend on it (Colin's rule: no other test frameworks).
- **cl-confidence** (melusina-org, in Quicklisp): interactive retry restarts for assertions and test cases (`assertion-retry`, `testcase-retry`). Prior art for the pitch's restarts. Its predecessor, cl-kaputt, lists "flacky tests" only as a TODO (marking a test non-reproducible). No statistics.
- **Statistics libraries:** `lhstats` (Larry Hunter, partly from CLASP: Fisher's exact test, binomial tests, confidence intervals), Lisp-Stat `statistics`, and cl-mathstats (MIT-style; run-time dependencies metatilities-base and cl-containers; **lift is used only by its test system**, which settles an open question in the pitch).

**Verdict: appears novel**, with fairly high confidence for the core, and the same for the DD and fault-localisation parts. The main gap is GitHub: search was unavailable (below).

## What was searched

- **Full text of both dists:**
  - Every release archive in Quicklisp **2026-11-29** (2,436 releases) and Ultralisp **20261202052000** (2,149), 4,585 archives in all.
  - Each archive was checked against the size and MD5 in its dist's `releases.txt` before being read. All 4,585 passed; one download failed once and succeeded on retry.
  - Each was extracted into its own empty directory, grepped case-insensitively (skipping `.c`, `.h` and `.js`), and deleted. Nothing was loaded or run.
  - The index files were fetched over HTTPS but are unsigned, so the MD5 check catches corruption but not a substituted index. These are the same dist versions the cl-residue survey used.
  - 32 patterns, covering fault localisation (`tarantula`, `ochiai`, `suspiciousness`, `fault locali[sz]`, `spectrum-based`, `statistical debugging`), invariants (`daikon`, `likely invariant`, `invariant detection|mining|inference`), falsification (`falsif…`, `corroborat`, `scientific debugging|method`), reduction (`ddmin`, `delta debug`, `hierarchical delta`, `test-case reduc|minimi`, `failure-inducing`, `cause-effect chain`, `dynamic|program slic`), statistics (`fisher's exact`, `wilson score|interval`, `permutation test`, `bootstrap confidence|interval|test`) and experiments (`defexperiment`, `factorial design|combination`, `experimental factors`, `independent variables`, flakiness with rates or statistics).
  - **919 matching lines.** Most were word lists (WordNet, spellcheckers, the acronyms list, cl-data-structures' test dictionary), an author's surname (Takaya Ochiai, in tkych's libraries), theorem-prover vocabulary (SNARK, SHOP3, bourbaki), FiveAM's random-testing message "Falsifiable with …" (also vendored in iterate and xh4-web-toolkit), and statistics packages. The rest were read.
- **Closer reads,** each archive downloaded again and MD5-checked: delta-debug, COVER, cl-mcp, antsim, cl-confidence, cl-mathstats, and the dependency candidates (alexandria, closer-mop, bordeaux-threads, UIOP, agnostic-lizard).
- **GitHub:**
  - The GitHub token in this workspace is invalid, so **code search wasn't possible**.
  - Unauthenticated repository search returned "Server Error" for every query (as in earlier surveys), and the repository API refused metadata reads for this session.
  - Raw file reads from `raw.githubusercontent.com` worked; that's how cl-spec's README, evidence guide and licence were read.
  - In place of search: three web searches limited to github.com, run in extended mode.
- **Book chapters** (debuggingbook.org, read as pages): Statistical Debugging and Delta Debugging.
- **CMU AI Repository** (added 2026-12-03, after Colin put www.cs.cmu.edu on his allowed list):
  - Downloaded `clip_14.tgz` (383,934 bytes, SHA-256 `21a6d014…7f650`) and `clasp132.tgz` (626,071 bytes, SHA-256 `800fad80…a1d01`), with their `.ltv` listings.
  - **Not verified end to end:** CMU publishes no checksums or signatures. The only check available was that every entry's name and size in each archive matches its published `.ltv` listing (126 and 150 entries); all matched.
  - Both archives contain members under `./../extended-lisp/` (a sibling folder). GNU tar strips the leading `../`, and each archive was extracted into its own empty directory. Nothing was loaded or run.
  - Read: the copyright notices; CLIP's exported symbols; and the docstrings of `define-experiment` and `defclip`.

## Dist hits worth noting

| Project | What the hits are | Match? |
|---|---|---|
| `delta-debug`, `eschulte-delta-debug` | ddmin as described above; cites Zeller and Hildebrandt 2002 | **No, but prior art** for ddmin only. Credit it |
| `cl-mcp` (Quicklisp) | An MCP server for CL. Its `spec-check` tool wraps cl-spec and reports "passed: not falsified over the trials that were generated … evidence about the inputs that were tried, not a proof", with ten other outcome kinds (`timeout`: "NOTHING was proved or disproved"); "Three outcomes rather than two" in its headline builder | No: an agent tool, not a test library. Its vocabulary comes from cl-spec, which is prior art (below) |
| `bonkzwonil-antsim` (Ultralisp) | An ant-colony simulation whose `docs/experiments.md` is "a lab notebook": diagnose, "say what would falsify the diagnosis", screen one factor at a time, combine, set defaults from the numbers. Its factor harness is "session scratch, not in the repo" | No; **evidence of demand.** Someone doing CLIP-style factor screening and Zeller-style diagnosis by hand, in CL, in 2026 |
| `fstamour-breeze` (Ultralisp) | Design notes: "ddmin to reduce" parser test cases; program slicing in `docs/ideas.org` | No: ideas only. Evidence of interest |
| `40ants-doc`, `40ants-bots`, `40ants-logging` (Ultralisp) | A vendored agent skill, `systematic-debugging/SKILL.md`, with a "Scientific method" section | No: agent instructions, not a CL library (the same bundle the residue survey found) |
| `cl-confidence` (Quicklisp) | Retry restarts for assertions and test cases | No; prior art for restarts |
| `lhstats`, `mrc-lhstats`, Lisp-Stat `statistics` | Fisher's exact test and other tests; lhstats partly from CLASP | No; statistics libraries. Credit them |
| `cl-mw` | A comment about "permutation testing" | No |
| `snark`, `shop3`, `bourbaki`, `informatimago-lisp` | `falsify` in logic or concurrency senses | No |
| `onlyarche-rulisp` (Ultralisp) | "Falsified both ways" in its ROADMAP's review notes | No: a project's own practice |

No dist hit for: `statistical debugging`, `likely invariant`, invariant detection or mining, `hierarchical delta`, `cause-effect chain`, `dynamic slic`, `wilson score`, `bootstrap confidence`, `defexperiment`, `factorial design`, `experimental factors`. The `fault locali[sz]` and `spectrum-based` hits were unrelated (jQuery's datepicker "default localizations"; Cisco radio MIBs).

## GitHub and web hits worth noting

| Repository | What it is | Match? |
|---|---|---|
| `masatoi/cl-spec` | Read from raw files: README (v1.1.1), `docs/guides/evidence-sufficiency.md`, `LICENCE` (MIT, 2026, Satoshi Imai). Systems: core, `check-it` backend, `instrument`, `laws`, `rove`, examples | **No, but the closest prior art.** It overlaps on verdict honesty ("evidence, not proof"; passed but insufficient) and on seeds and replay. It differs: no statistics, no experiments or factors, no diagnosis log, no delta debugging or fault localisation, and it isn't a stand-alone framework (it uses Rove). Credit it, and keep cl-falsify's verdict names distinct |
| `foretspaisibles/cl-kaputt` (predecessor of cl-confidence) | "Mark a test as flacky (non-reproducible failures)" listed as TODO | No |
| Many repositories named `falsify` (agent skills and plugins; a .NET validation library) | Prompt protocols for AI agents, a Claude Code plugin, a .NET validation library | No; **relevant to naming** (below) |
| `mizchi/flaker`, a browser-test project | Flaky-test detection with confidence intervals (JavaScript/TypeScript) | No: other languages. Shows the statistical approach to flakiness is established elsewhere |
| SBFL packages (`agb94/sbfl`, Suresoft SBFL, SFLKit, STARDUST) | Tarantula, Ochiai, DStar and others in Python and Java | No: other languages. Prior art for the formulas |

## The book chapters (algorithms to port, MIT-licensed code)

- **Delta Debugging:** a standalone `ddmin`, and a general `dd` with three modes: `-` (minimise the failing input), `+` (maximise the passing input, **ddmax**, Kirschner et al. 2020) and `+-` (minimise the difference). It also reduces code by lines, characters and syntax trees. A reduced run counts as **the same failure only with the same exception type and message**; any other exception is UNRESOLVED and treated like a pass; results are cached by argument values. **This changes the pitch:** add ddmax, and match type *and* message by default.
- **Statistical Debugging:** Tarantula and Ochiai over line coverage. The chapter also collects call events and variable values, and has a decision-tree classifier (scikit-learn) that explains outcomes. The pitch's DStar is extra; variable-value events are a candidate for the later roadmap.

## CLIP and CLASP (read 2026-12-03)

**Licence: correction to the pitch.** Every CLIP source file (18 of them carry the notice) says: Copyright (c) 1994 University of Massachusetts, EKSL; permission to use, copy, modify and distribute "without fee for **non-commercial uses only (not for resale)**". CLASP's `load-clasp.lisp` and its other 74 files say the same for 1990–1993. The CMU repository entry, which the pitch relied on, summarised this as "may be used, copied, modified, and distributed" and left out the restriction.

**This isn't compatible with an MIT library.** So:

- **cl-falsify can't port CLIP or CLASP code.** It reimplements their *ideas* (not protected by copyright) from the published descriptions and from the design summarised below, and copies no code, docstrings or manual text.
- **A knock-on question about CLASP-derived libraries** (I'm not a lawyer, and I haven't compared their code with CLASP's):
  - lhstats says some numeric functions "were taken from CLASP";
  - Lisp-Stat describes cl-statistics and cl-mathstats as partly based on CLASP;
  - all three are labelled MIT-style.

  If any of that code was copied rather than rewritten, the non-commercial restriction might still apply to it. **That's a reason not to depend on cl-mathstats after all**, and to write cl-falsify's few tests from their textbook definitions.

**Design, as far as needed to reimplement the ideas:**

- **Exports** (13): `defclip`, `define-experiment`, `define-simulator`, `run-experiment`, `write-current-experiment-data`, `trial-number`, `timestamp`, `shutdown-and-rerun-trial`, `shutdown-and-run-next-trial`, `shutdown-experiment`, `*data-separator-character*`, `*output-format*`, `*current-experiment*`.
- **`define-experiment`:**
  - independent variables (`:ivs`) written either as a list of values or as a `loop` `for` clause, e.g. `(iv1 from 1 to 6 by 5)`;
  - `:locals`;
  - a timed `:script`;
  - `:before-experiment`, `:before-trial`, `:after-trial` and `:after-experiment` hooks;
  - `:instrumentation`, a list of clips enabled during the run;
  - a `:simulator` it drives.
- **`defclip`:** a named data collector. Clips can be grouped (`:components`) and mapped over a list of items (`:map-function`). They collect on a `:period` or a `:trigger-event`, or else just before a report, and have enable, disable, reset, display and report functions.
- **Trial control:** a trial can be rerun, or skipped to the next, from inside the run.
- **Output:** CLASP's format or separator-delimited tables.

**What cl-falsify takes as ideas:**

- the `loop`-clause syntax for factor levels, which is natural for Lisp users;
- named, composable collectors with period or event triggers (the pitch's `observe` and `:collect`);
- before/after hooks per trial and per experiment;
- rerun-trial and next-trial controls, which map naturally to CL restarts.

**What it doesn't take:** the simulator and timed scripts, which are specific to AI planners, and the CLIM interface.

**Release history:** the archives are dated February 1994, and the repository copy June 1995. Ports were listed for Lucid and Allegro, with fasl folders for LispWorks 3.1/3.2, MCL and the TI Explorer.

## Dependencies and licences (from each archive's `.asd` and licence file)

| System | Licence | Verdict |
|---|---|---|
| alexandria | "Public Domain / 0-clause MIT" | OK |
| closer-mop | "MIT-style license" | OK |
| UIOP | "MIT" | OK |
| bordeaux-threads | "MIT" | OK (optional) |
| agnostic-lizard | **"GPLv3+"** | **Not compatible** with an MIT library under Colin's rule. The pitch's fallback stands: evaluated-position tables, no full code walker |

## Naming check

- **Dists:** no release or system name in either dist contains `falsif` or `refut`.
- **GitHub:** a github.com web search for `"cl-falsify"` found no CL project of that name; repository search was unavailable.
- **The name is crowded outside CL:**
  - Well-Typed's Haskell property-testing library (already noted in the pitch);
  - at least six repositories named `falsify` that are AI-agent "scientific thinking" skills or plugins, all from 2026 as far as I can tell;
  - a .NET validation library.

  None is a CL library, so the `cl-` name is free. But a search for "falsify" will mostly find agent prompts, which counts a little against discoverability. I don't think it's a reason to change the name.

## Demand

Indirect, but present:

- antsim keeps a hand-run lab notebook with factor screening and falsifiable diagnoses.
- cl-mcp and cl-spec both took care to word verdicts as evidence rather than proof.
- breeze plans ddmin for its own test cases.
- cl-kaputt planned flaky-test marking and never finished it.

I found no CL tool that turns repeated runs into a statistical verdict, or a failure into a minimal cause plus a log of how it was found.

## What this changes in the pitch

1. **The novelty claim holds.** It now rests on the full dists plus web search, not web search alone.
2. **Credit new prior art:**
   - cl-spec (verdict wording, evidence sufficiency, replay);
   - cl-confidence (retry restarts);
   - lhstats (CLASP-derived statistics);
   - antsim (the practice the library automates).
3. **Delta debugging:** add **ddmax**, and default "fails the same way" to condition type *and* message, as the book does, with UNRESOLVED outcomes treated as passes.
4. **Licences settled:**
   - agnostic-lizard is GPLv3+, so it's ruled out, and the evaluated-position-table approach stays.
   - cl-mathstats needs lift only for its tests, which removes one obstacle. But see the next item.
5. **CLIP and CLASP are non-commercial only (read 2026-12-03).** cl-falsify reimplements their ideas and copies no code. The pitch's claim that the licence "permits use, copying, modification and distribution" must be corrected. Because lhstats, cl-statistics and cl-mathstats each say they took code from CLASP, cl-falsify **shouldn't depend on them either**. It writes its own small set of tests (Fisher's exact test, permutation, bootstrap, Wilson interval, Holm correction) from textbook definitions.

## Limitations

- **GitHub code search wasn't available** (invalid token; repository search errors). So a CL project that exists only on GitHub and uses none of the searched words in its name or description could have been missed. cl-spec was found only because cl-mcp, in Quicklisp, mentions it.
- **Dists:** English patterns only, full text, skipping `.c`, `.h` and `.js`. MD5s checked; indexes unsigned.
- **Not searched:** GitLab, Codeberg, SourceHut, vendor tools (LispWorks, Allegro).
- **Book chapters** were read through WebFetch summaries, not line by line. Each covered only the first ~100,000 characters of a longer page.
- **CLIP and CLASP downloads aren't verified end to end** (no published checksums; only listing match). Of CLIP, only the licence notices, exports and two docstrings were read, not the code or manual (`doc/manual.ps`).

## Verdict

**Appears novel**, with fairly high but not complete confidence. Each piece has prior art to credit: ddmin (delta-debug), coverage by shadowing definers (COVER), evidence-honest verdict wording (cl-spec), retry restarts (cl-confidence), CLASP-derived statistics (lhstats, cl-mathstats), and the book and CLIP themselves. No CL library combines them, and none has statistical verdicts, designed experiments, a diagnosis log, dd isolation, hierarchical s-expression reduction, change isolation or fault localisation.

## Sources

- Dist indexes: `https://beta.quicklisp.org/dist/quicklisp/2026-11-29/releases.txt`, `https://dist.ultralisp.org/ultralisp/20261202052000/releases.txt` (and their `systems.txt`).
- [cl-spec README](https://raw.githubusercontent.com/masatoi/cl-spec/main/README.md) · [cl-spec evidence-sufficiency guide](https://raw.githubusercontent.com/masatoi/cl-spec/main/docs/guides/evidence-sufficiency.md) · [cl-spec LICENCE](https://raw.githubusercontent.com/masatoi/cl-spec/main/LICENCE)
- [The Debugging Book: Delta Debugging](https://www.debuggingbook.org/html/DeltaDebugger.html) · [Statistical Debugging](https://www.debuggingbook.org/html/StatisticalDebugger.html)
- [CMU listing: CLIP](https://www.cs.cmu.edu/Groups/AI/lang/lisp/code/math/clasp/clip/) (`clip_14.tgz`, read 2026-12-03) · [CMU listing: CLASP](https://www.cs.cmu.edu/Groups/AI/lang/lisp/code/math/clasp/clasp/) (`clasp132.tgz`, read 2026-12-03)
- [cl-kaputt](https://github.com/michipili/cl-kaputt) · [cl-confidence](https://github.com/melusina-org/cl-confidence) · [lhstats](https://github.com/mrc/lhstats/blob/master/lhstats.lisp) · [flaker, why-flaker](https://github.com/mizchi/flaker/blob/main/docs/why-flaker.md) · [agb94/sbfl](https://github.com/agb94/sbfl) · [SFLKit](https://github.com/smythi93/sflkit)
- "falsify" name results: [263311487-ux/falsify](https://github.com/263311487-ux/falsify) · [srnichols/Falsify](https://github.com/srnichols/Falsify) · [maxymlyskov/falsify](https://github.com/maxymlyskov/falsify) · [JoeCooper/Falsify](https://github.com/JoeCooper/Falsify)
