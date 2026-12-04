;;;; tests/ci.lisp
;;;;
;;;; Self-tests for running tests from ASDF and CI: thresholds, report
;;;; files, TEST-SYSTEM and its designators.  That a failing TEST-OP makes a
;;;; non-interactive SBCL exit with status 1 was checked by hand (see
;;;; progress.md); starting another Lisp from a test isn't portable.

(in-package #:cl-falsify/tests)

(falsify:defsuite ci-tests :parent self-tests)

;;; Fixtures: one test ending each way

(falsify:defsuite ci-fixtures)

(falsify:deftest ci-passes (:suite ci-fixtures) (falsify:expect t))
(falsify:deftest ci-falsified (:suite ci-fixtures) (falsify:expect nil))

(defvar *ci-flaky-calls* 0)
(falsify:deftest ci-flaky (:suite ci-fixtures :claim "fails on odd runs, so its replay passes")
  (falsify:expect (evenp (incf *ci-flaky-calls*))))

(falsify:deftest ci-inconclusive (:suite ci-fixtures :evidence (:max-failure-rate 1/100))
  (falsify:expect t))

(falsify:defexperiment ci-hook-error (:suite ci-fixtures :factors ((x '(1)))
                                      :before-experiment (lambda () (error "setup failed")))
  (falsify:expect (= x 1)))

(falsify:deftest ci-skipped (:suite ci-fixtures :skip "not here"))
(falsify:deftest ci-pending (:suite ci-fixtures :pending t))

(defun ci-report ()
  (setf *ci-flaky-calls* 0)
  (quiet-run 'ci-fixtures :seed 5))

(defun violation-outcomes (violations) (mapcar (lambda (v) (getf v :outcome)) violations))

;;; Thresholds

(falsify:deftest default-thresholds (:suite ci-tests :claim "by default only a clean run passes; skipped and pending don't count")
  (let ((violations (falsify:check-thresholds (ci-report))))
    (falsify:expect-equal '(:falsified :flaky :inconclusive :errored) (violation-outcomes violations))
    (falsify:expect-equal '(:outcome :falsified :count 1 :limit 0 :tests ("CL-FALSIFY/TESTS::CI-FALSIFIED"))
                          (first violations))
    (falsify:expect-equal '("CL-FALSIFY/TESTS::CI-HOOK-ERROR") (getf (fourth violations) :tests)
                          :description "an experiment whose setup failed has no verdict, but counts"))
  (falsify:expect-equal '() (falsify:check-thresholds (quiet-run '(ci-passes ci-skipped ci-pending)))))

(falsify:deftest given-thresholds (:suite ci-tests :claim "given limits override the defaults, key by key")
  (let ((r (ci-report)))
    (falsify:expect-equal '(:inconclusive :errored)
                          (violation-outcomes (falsify:check-thresholds r '(:falsified 1 :flaky nil))))
    (falsify:expect-equal '()
                          (falsify:check-thresholds r '(:falsified 1 :flaky 1 :inconclusive 1 :errored 1)))
    (falsify:expect-equal '(:skipped :pending)
                          (violation-outcomes (falsify:check-thresholds
                                               r '(:falsified nil :flaky nil :inconclusive nil :errored nil
                                                   :skipped 0 :pending 0))))
    (let ((falsify:*thresholds* '(:falsified nil :flaky nil :inconclusive nil :errored nil :exited nil)))
      (falsify:expect-equal '() (falsify:check-thresholds r) :description "*THRESHOLDS* is the default"))))

(falsify:deftest incomplete-runs (:suite ci-tests :claim "a run that didn't finish always fails its thresholds")
  (catch 'self-test-exit (falsify:test-system 'exits :stream nil :errorp nil))
  (let ((violations (falsify:check-thresholds falsify:*last-report* '(:exited nil))))
    (falsify:expect-equal '((:outcome :incomplete)) violations)))

(falsify:deftest thresholds-misuse (:suite ci-tests)
  (let ((r (quiet-run 'ci-passes)))
    (falsify:expect-signals falsify:invalid-argument (falsify:check-thresholds 'not-a-report))
    (falsify:expect-signals falsify:invalid-argument (falsify:check-thresholds r '(:failed 0)) :description "a status, not an outcome")
    (falsify:expect-signals falsify:invalid-argument (falsify:check-thresholds r '(:flaky -1)))
    (falsify:expect-signals falsify:invalid-argument (falsify:check-thresholds r '(:flaky)))
    (falsify:expect-signals falsify:invalid-argument (let ((falsify:*thresholds* 42)) (falsify:check-thresholds r)))))

;;; TEST-SYSTEM and report files

(defun temporary-report-path ()
  (merge-pathnames (format nil "cl-falsify-report-~D.sexp" (random 1000000000)) (uiop:temporary-directory)))

(falsify:deftest test-system-signals (:suite ci-tests :claim "exceeding a threshold signals, after the report file is written")
  (let ((path (temporary-report-path)))
    (unwind-protect
         (let ((c (handler-case (progn (falsify:test-system 'ci-falsified :stream nil :report-file path) nil)
                    (falsify:thresholds-exceeded (c) c))))
           (falsify:expect (typep c 'falsify:thresholds-exceeded))
           (falsify:expect (typep c 'falsify:falsify-error))
           (falsify:expect-equal '(:falsified) (violation-outcomes (falsify:thresholds-exceeded-violations c)))
           (falsify:expect (typep (falsify:thresholds-exceeded-report c) 'falsify:report))
           (falsify:expect (search "1 falsified (at most 0 allowed): CL-FALSIFY/TESTS::CI-FALSIFIED" (princ-to-string c)))
           (let ((data (falsify:read-report-file path)))
             (falsify:expect-equal 3 (second data))
             (falsify:expect-equal '(:falsified) (violation-outcomes (getf (cddr data) :violations)))
             (falsify:expect-equal 0 (getf (getf (cddr data) :thresholds) :falsified))))
      (when (probe-file path) (delete-file path)))))

(falsify:deftest test-system-returns (:suite ci-tests :claim "within thresholds, or without ERRORP, it returns the report and the violations")
  (multiple-value-bind (report violations) (falsify:test-system 'ci-passes :stream nil :seed 3)
    (falsify:expect (falsify:report-passed-p report))
    (falsify:expect-equal 3 (falsify:report-seed report) :description "SEED goes to RUN")
    (falsify:expect-equal '() violations))
  (multiple-value-bind (report violations) (falsify:test-system 'ci-falsified :stream nil :errorp nil)
    (falsify:expect (not (falsify:report-passed-p report)))
    (falsify:expect-equal '(:falsified) (violation-outcomes violations)))
  (falsify:expect-equal 4 (falsify:report-trial-count (falsify:test-system 'ci-passes :stream nil :trials 4))))

(falsify:deftest test-system-designators (:suite ci-tests :claim "a string PACKAGE::NAME names a test or suite without interning")
  (falsify:expect-equal '(ci-passes)
                        (mapcar #'falsify:result-name
                                (falsify:report-results (falsify:test-system "cl-falsify/tests::ci-passes" :stream nil))))
  (falsify:expect-equal '(ci-passes ci-skipped)
                        (mapcar #'falsify:result-name
                                (falsify:report-results
                                 (falsify:test-system (list "CL-FALSIFY/TESTS::CI-PASSES" 'ci-skipped) :stream nil))))
  (falsify:expect-signals falsify:invalid-argument (falsify:test-system "NO-SUCH-PACKAGE::X" :stream nil))
  (falsify:expect-signals falsify:invalid-argument (falsify:test-system "CL-FALSIFY/TESTS::NO-SUCH-NAME-ANYWHERE" :stream nil))
  (falsify:expect (null (find-symbol "NO-SUCH-NAME-ANYWHERE" '#:cl-falsify/tests)) "nothing interned")
  (falsify:expect-signals falsify:invalid-argument (falsify:test-system "ci-passes" :stream nil) :description "no package"))

(falsify:deftest test-system-output (:suite ci-tests :claim "the printed report ends with the thresholds' outcome, naming tests in full")
  (let ((*package* (find-package '#:cl-falsify/tests)))
    (falsify:expect (search "Within thresholds."
                            (with-output-to-string (s) (falsify:test-system 'ci-passes :stream s))))
    (falsify:expect (search (format nil "Thresholds exceeded:~%  1 falsified (at most 0 allowed): CL-FALSIFY/TESTS::CI-FALSIFIED")
                            (with-output-to-string (s) (falsify:test-system 'ci-falsified :stream s :errorp nil))))))

(falsify:deftest report-files (:suite ci-tests :claim "report files read back as the report's data")
  (let ((path (temporary-report-path))
        (r (ci-report)))
    (unwind-protect
         (progn
           (falsify:expect-equal path (falsify:write-report-file r path))
           (falsify:expect-equal (falsify:report-sexp r) (falsify:read-report-file path)
                                 :description "without thresholds, exactly REPORT-SEXP's data")
           (falsify:write-report-file r path :thresholds '(:falsified 5))
           (falsify:expect-equal (falsify:report-sexp r :thresholds '(:falsified 5)) (falsify:read-report-file path))
           (with-open-file (s path :direction :output :if-exists :supersede) (write-string "(:not-a-report)" s))
           (falsify:expect-signals falsify:invalid-argument (falsify:read-report-file path))
           (with-open-file (s path :direction :output :if-exists :supersede) (write-string "#.(error \"ran\")" s))
           (falsify:expect-signals falsify:invalid-argument (falsify:read-report-file path) :description "no code runs")
           (falsify:expect-signals falsify:invalid-argument (falsify:write-report-file 'nope path)))
      (when (probe-file path) (delete-file path)))))
