# Converting other frameworks' tests

Turning test files written for another framework into cl-falsify tests.
So far only **Parachute** (Shinmera; zlib) is converted. RT, FiveAM, 1am
and lisp-unit are put off until later (Colin's decision, 2026-12-03).

**Parachute is never loaded.** The file is read as text with a stub
package named `PARACHUTE` that exports Parachute's symbols. The stub is made
for the conversion and deleted afterwards; if a package of that name
already exists, it is used as it is and left alone. Packages the file
defines, or names with `in-package`, are made for the reading and deleted
afterwards too, unless they already exist; their `:nicknames` are made
too, so `in-package` may name one by a nickname. **Load the system under test
first**, so qualified symbols such as `mylib:frob` can be read.

**What the output holds.** It is a new file:

- Top-level forms with nothing of Parachute in them are copied exactly as
  written, with the comments around them.
- A `defpackage` that uses Parachute is printed again without it, so
  Parachute's names become the package's own. The new file doesn't use
  `cl-falsify` either; its symbols are written `cl-falsify:expect` and so
  on, so they can't clash with the package's own names.
- `define-test` forms are translated and printed.
- Anything that can't be translated with the same meaning is left in the
  file, commented out, under a line `;;; FALSIFY-CONVERT left as it was:`
  giving the reason. Translations that differ in a way worth knowing get a
  `;;; FALSIFY-CONVERT note:` line. Nothing is guessed.

**The translations.** These follow Parachute's own source (GitHub, commit
9a6679e, 2025-08-13):

| Parachute | cl-falsify |
|---|---|
| `(define-test name body...)` | `(deftest name () body...)` |
| a test with children and no checks of its own | `(defsuite name)` |
| `:parent p`, a `(p name)` name, a nested `define-test` | `(:suite p)`; a parent outside the file must be defined before the file loads |
| a string name, such as `"a test"` | the symbol `\|a test\|` (Parachute keeps the string's case) |
| `(true form [description args...])` | `(expect form [description])` |
| `(false form ...)` | `(expect (not form) ...)` |
| `(is comp expected form ...)` | `(expect-equal expected form :test ...)`. Parachute calls the comparator with the value first, so a comparator whose argument order matters is wrapped. A bare symbol is called as the global function, as Parachute quotes it |
| `(isnt comp expected form ...)` | `(expect (not ...))`, with EXPECTED still evaluated first |
| `(is-values form (comp expected)... [description])` | `expect-values` when every comparator is the same and order doesn't matter; otherwise one `expect` comparing positionally. Either way the number of values must match, as in Parachute |
| `isnt-values` | one `expect` that no listed value matches, with the same count |
| `(fail form [type ...])` | `(expect-signals type form)`; TYPE defaults to `error` and isn't evaluated |
| `(of-type type form ...)` | `(expect (typep form 'type) ...)` |
| `(finish form ...)` | `(expect-no-signal form ...)` |
| `(group (name ...) forms...)` | `(progn forms...)`, with a note |

A description with format arguments becomes `(format nil description
args...)`.

**Noted, but translated:** `:depends-on` (cl-falsify runs tests in
definition order, and doesn't skip after a failed dependency); `:serial
nil` (no shuffling); `:time-limit` (no time limits yet); `:compile-at`;
`:defun` (no function is defined); comments inside a `define-test` (not
carried over).

**Left as it was:** `skip`, `skip-on`, `with-forced-status`,
`fail-compile`, `with-fixtures`, `:fix`, `:skip`, `:home`, `:test-class`,
and any other use of Parachute's API, such as calling `test`. Also left:

- Parachute's special variables, wherever they are used.
- A name written with a `parachute:` prefix, if it isn't translated.
- A test with both checks and children. cl-falsify can't name a test and
  a suite the same, so its suite is written and its checks are left for
  you to move.
- A `define-test` holding `#+` or `#-`, since reading it here would settle
  those for this Lisp.
- A form that can't be read here.

**Parachute's plain words.** Parachute exports ordinary words such as
`value`, `expected`, `name` and `result`, so in a package that uses it they
are Parachute's symbols. Used as variables or data, they become the
package's own symbols, as they will be once the package no longer uses
Parachute.

**Differences that remain.**

- Parachute counts an error inside a comparator as a failed comparison;
  cl-falsify records the error, so the trial is `:errored`. Either way the
  test is falsified.
- `fail` with a type that doesn't match lets the other error escape in
  Parachute; `expect-signals` records it as a failed prediction instead.
- A comparator given as a form other than a name is evaluated once, before
  the expected value. Parachute's order there isn't documented.

**Checked against real Parachute.** `tests/parachute/sample.lisp` has 34
tests with one assertion each. Every one of them, converted, passes or
fails as it did under Parachute itself. Parachute was run from GitHub, at
commit 9a6679e, on SBCL 2.6.11 on 2026-12-03, in a separate image; it is
not a dependency. The cases include a comparator whose argument order
matters, `isnt` with a side effect in its expected value, mixed
`is-values` comparators, the wrong number of values, descriptions with
format arguments, string names, and parents given in each of the three
ways.

---

### convert-file

**Kind:** function.

**Syntax:** `(convert-file path &key (from :parachute) output if-exists)`

Convert the test file PATH, written for FROM (only `:parachute` so far), to
cl-falsify, writing a new file. OUTPUT defaults to PATH's name with
`-falsify` added, in the same folder. IF-EXISTS is NIL or `:error` (an
existing output file is an error, the default) or `:supersede`. Returns
the output path and a list of issues, each a plist `(:kind k :line n :test
name :text reason)`, in line order:

- K is `:note` for a translation with a difference worth knowing;
- K is `:left` for a form left commented out.

**Signals** `invalid-argument` for a PATH that can't be read, an unknown
FROM, a bad IF-EXISTS, an OUTPUT that is the input, or an existing OUTPUT
without `:if-exists :supersede`.

With `/tmp/ex9/clamp-tests.lisp` holding:

```lisp
(defpackage #:clamp-tests
  (:use #:cl #:parachute))
(in-package #:clamp-tests)

(defun clamp (x low high) (max low (min x high)))

;; Bounds
(define-test clamp)
(define-test inside :parent clamp
  (is = 5 (clamp 5 0 10))
  (is < 11 (clamp 20 0 10) "clamped below ~a" 11))
(define-test outside :parent clamp
  :time-limit 1
  (is-values (floor (clamp 25 0 10) 3) (= 3) (= 1))
  (fail (clamp "x" 0 10) type-error))
(define-test later
  (skip "not written yet" (true nil)))
```

```lisp
(defpackage #:example (:use #:cl #:cl-falsify))
(in-package #:example)

(convert-file "/tmp/ex9/clamp-tests.lisp")
=> #P"/tmp/ex9/clamp-tests-falsify.lisp",
   ((:KIND :NOTE :LINE 1 :TEST NIL :TEXT "Parachute was removed from the package definition.")
    (:KIND :NOTE :LINE 12 :TEST "OUTSIDE" :TEXT "Parachute limits it to 1 second; cl-falsify has no time limits yet.")
    (:KIND :LEFT :LINE 16 :TEST "LATER" :TEXT "it uses Parachute's SKIP, which has no translation"))
```

`/tmp/ex9/clamp-tests-falsify.lisp` then holds:

```lisp
;;;; Converted from Parachute by cl-falsify.  Read every FALSIFY-CONVERT line:
;;;; "note" marks a translation that differs in a way worth knowing, and
;;;; "left as it was" marks a form commented out because it can't be translated.

;;; FALSIFY-CONVERT note: Parachute was removed from this package definition.
(defpackage #:clamp-tests
  (:use #:cl))
(in-package #:clamp-tests)

(defun clamp (x low high) (max low (min x high)))

;; Bounds
(cl-falsify:defsuite clamp)
(cl-falsify:deftest inside (:suite clamp)
  (cl-falsify:expect-equal 5 (clamp 5 0 10) :test #'=)
  (cl-falsify:expect-equal 11 (clamp 20 0 10) :test
                           (lambda (expected actual) (funcall '< actual expected)) :description
                           (format nil "clamped below ~a" 11)))
;;; FALSIFY-CONVERT note: Parachute limits it to 1 second; cl-falsify has no time limits yet.
(cl-falsify:deftest outside (:suite clamp)
  (cl-falsify:expect-values (list 3 1) (floor (clamp 25 0 10) 3) :test #'=)
  (cl-falsify:expect-signals type-error (clamp "x" 0 10)))
;;; FALSIFY-CONVERT left as it was: it uses Parachute's SKIP, which has no translation
;; (define-test later
;;   (skip "not written yet" (true nil)))
```

Loaded, `(run 'clamp-tests::clamp :seed 1)` reports both tests
corroborated.
