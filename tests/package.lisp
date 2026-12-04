;;;; tests/package.lisp

(defpackage #:cl-falsify/tests
  (:use #:cl)
  (:documentation "cl-falsify's own tests.  A small bootstrap harness of plain checks
runs first; once cl-falsify can run tests (step 2), the rest of the suite
is written in cl-falsify and runs only after the bootstrap passes.")
  (:export #:run-bootstrap #:run-all-tests))
