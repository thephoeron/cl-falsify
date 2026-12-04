# cl-falsify step 10: dogfooding on punycode, lru-cache and array-utils

Date: 2026-12-04 · Author: Claude · Maintainer: "the Phoeron" Colin J.E. Lupton <thephoeron@protonmail.com>

Findings are for Colin, not upstream. The converted tests and the scripts
stayed in a scratch folder in the (temporary) workspace and are **not** part
of cl-falsify, as Colin asked. Everything was run on SBCL 2.6.11 only.

## Sources

- **Quicklisp dist 2026-11-29**, still the latest on 2026-12-04 (from
  `beta.quicklisp.org/dist/quicklisp.txt`); the same dist cl-falsify's
  environment already uses, which was not changed.
- Downloaded from beta.quicklisp.org: punycode 20260101, lru-cache 20261129,
  array-utils 20260101, and Parachute 20261129 with documentation-utils,
  form-fiddle, trivial-indent and trivial-custom-debugger, for running the
  original suites in a separate image.
- **All eight match the dist's `releases.txt`** in size, MD5 and content
  SHA-1. The content SHA-1 is the SHA-1 of the archive's files
  concatenated in sorted path order; I reproduced it after first wrongly
  comparing it with the archive's own SHA-1. **Not verified end to end:**
  the dist's index files are unsigned.
- All three libraries are zlib-licensed, by Shinmera, and test with
  Parachute.

## Converting the tests

| Library | Issues | Checks (cl-falsify / Parachute) | Outcome under Parachute | Outcome under cl-falsify |
|---|---|---|---|---|
| punycode | 1 note (Parachute removed from `defpackage`) | 54 / 54 | passed | 2 tests corroborated |
| lru-cache | 2 notes (that, and comments inside a test not kept) | 66 / 66 | 2 checks failed | falsified, the same 2 checks, same values |
| array-utils | 1 form left as it was, 8 notes | 100 / 100 (after hand-porting one macro) | passed | 12 tests corroborated |

Parachute's counts include one result per test; the numbers above have
them taken out. Both suites were run twice under Parachute with the same
outcome.

- **Yesterday's nickname fix works on the real file:** array-utils selects
  its test package by the nickname `ORG.SHIRAKUMO.ARRAY-UTILS.TEST`.
- array-utils' `:depends-on` options became notes. Parachute itself warns
  that it can't find those dependencies.

## Findings about the libraries

1. **lru-cache 20261129: `lru-cache-clear` breaks its documented
   contract.** Its docstring says that after a clear "the first pushed
   element will have the ID 0 and subsequent IDs are in order as if the
   cache had been freshly constructed". A fresh cache of size 4 gives ids
   (0 1 2 3); a cleared one gives (1 2 3 0). `clear` numbers the ring
   from the head, where `make-lru-cache` numbers it from the node left of
   the head. The release's own test suite fails on it (2 checks, under
   Parachute and under cl-falsify alike).
   - **cl-falsify's experiment** (`clear-next-id`: size 1, 2, 3, 5, 8 ×
     0, 1, 3, 10 pushes before the clear, 2 trials each) fails at every
     size from 2 up and passes at size 1. Fisher's test: SIZE p = 6.5e-8,
     PUSHES p = 1.
   - **The diagnosis** refuted "it goes wrong only after pushes" at once
     from an existing observation (size 1 with one push passed), and
     supported "clear numbers the ring from the head" in two experiments,
     varying size 1–12 and pushes 0–10.
   - **A candidate fix**, tried in a scratch image only: number from the
     node left of the head, so the head gets size − 1. With it the
     converted suite, the experiment and the model property below all pass,
     and a cleared cache gives (0 1 2 3).
2. **lru-cache's randomised test uses `cl:random`**, which nothing seeds,
   so a failure there couldn't be reproduced. I replaced it with a
   model-based property (below).
3. **No defects found in punycode or array-utils** by the properties
   below.

## New properties written with cl-falsify

All four held and were corroborated with seed 1. With the `clear-next-id` experiment, the run was 1,440 trials in 0.08 s.

- `punycode-round-trip`: `decode` of `encode` gives the string back, 500
  strings of up to 12 characters from ASCII, Latin-1, Cyrillic, Greek,
  CJK, katakana and two astral characters; with `:max-failure-rate 1/100`.
- `punycode-domain-round-trip`: the same for `encode-domain` on dotted
  names, 300 trials.
- `lru-cache-model`: up to 40 random pushes and pops on a cache of size
  1–6, compared with a most-recent-first list after every operation (return
  values, order, count), 300 trials.
- `array-push-pop-position`: `vector-pop-position` undoes
  `vector-push-extend-position`, 300 trials.
- **Can the model property fail?** A copy with a planted bug (pushing a
  present value doesn't move it to the front) failed in 72 of 300 trials,
  falsified on replay. `reduce-trial` cut the first failing input from 27
  operations to `(8 12 8)`: push 4, push 6, push 4.

## Findings about cl-falsify

1. **The converter doesn't flag tests that depend on a macro it left
   out.** array-utils defines `(defmacro same (form exp) `(is same-array
   ,exp ,form))` and uses it 77 times. The converter correctly leaves the
   macro commented out, since it uses Parachute's `is`, but the 12 tests
   calling it are translated with no note, load without complaint, and
   then all error with `undefined-function`. Options for later: translate
   assertions inside a `defmacro`'s backquoted template, or at least note
   each test that calls a macro that was left out. I hand-ported the macro
   in one line for the comparison above.
2. **A broken test and a falsified claim get the same verdict.** Those 12
   errors were reported as *falsified*, because each replay errored the
   same way. That follows the definition, but an `undefined-function` in
   the test's own code isn't evidence against the claim. A design question
   for Colin: a separate verdict, or a separate report section, for errors
   that don't come from the code under test is one option. Telling the two
   apart reliably isn't obvious, though.
3. **The notebook printed shared structure as `#1=`.** The prediction
   `(fails-when (pushes) (plusp pushes))` printed as `(FAILS-WHEN #1=(PUSHES)
   (PLUSP . #1#))`. The likeliest cause is that `compile-file` merged the
   two similar `(pushes)` lists, which CLHS 3.2.4.4 allows, and that the
   notebook prints forms with `*print-circle*` on. **Likely, not
   confirmed.** A fix would print with `*print-circle*` only when a form is
   actually circular.
4. **CL's `random` makes deterministic failures look flaky.** Confirmed: a
   test failing on `(random 100)` is called flaky, since its replay drew
   different numbers. ANSI `make-random-state` takes no integer seed, so
   cl-falsify can't seed `cl:random` portably. Worth documenting with
   `with-factors` as the remedy, at least.
5. **Fault localisation couldn't separate the cause of the lru-cache
   defect.** `lru-cache-clear`, `lru-cache-next-id` and `make-lru-cache`
   tied at rank 3 (Ochiai 0.894), since every trial calls all three and the
   defect is in a loop with no branch to probe. This is the limit the pitch
   states, met in practice. Counting how often a loop body runs, not only
   whether it ran, would have told them apart here, since the loop runs
   SIZE times.
6. **Possible clash of converted test names (not observed).** A converted
   test is named by the symbol its file reads, so in a test package that
   uses the library, `encode` names punycode's own `encode`. Two converted
   files that both name a test after the same library symbol would
   redefine one test, where Parachute keeps them apart by home package.
7. **What worked:** the converted outcomes and check counts matched
   Parachute's exactly; replay told a deterministic defect from flakiness;
   the factor analysis put the effect on the right factor; the diagnosis
   refuted the wrong hypothesis from data already in hand; ddmin gave a
   three-operation case.

## Mistakes of mine during the step

- Compared Quicklisp's content SHA-1 with the archive's SHA-1 and reported
  eight mismatches; the sizes and MD5s already matched, and the content
  SHA-1s match too once computed as Quicklisp defines them.
- Ran Parachute's tests by symbol, where Parachute looks tests up by
  package; then by package.
- Treated `diagnosis-conclusion`'s result as hypothesis objects; it returns
  names.

## The book's running examples

Already ported in step 6 as self-test fixtures (`mystery`,
`remove_html_markup`, `myeval`, with credit; the book's code is MIT), and
checked there against the book's published outputs. Not repeated here.
