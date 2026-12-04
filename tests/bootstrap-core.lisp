;;;; tests/bootstrap-core.lisp
;;;;
;;;; Bootstrap checks of the core: enough of DEFTEST, EXPECT and RUN to trust
;;;; them for the self-tests, plus everything that defines or removes tests,
;;;; which can't be checked from inside a run.  Scratch definitions use
;;;; uninterned names or names in this file's own suites, removed after.

(in-package #:cl-falsify/tests)

(defmacro with-scratch-suite ((name) &body body)
  "Run BODY with a fresh suite NAME, removed afterwards with its tests."
  `(unwind-protect
        (progn (falsify:remove-suite ',name)
               (falsify:defsuite ,name)
               ,@body)
     (falsify:remove-suite ',name)))

(defun quiet-run (designator &rest keys)
  (apply #'falsify:run designator :print nil keys))

(define-bootstrap-group core-basics
  (with-scratch-suite (boot-scratch)
    (falsify:deftest boot-pass (:suite boot-scratch :claim "true is true") (falsify:expect t))
    (falsify:deftest boot-fail (:suite boot-scratch) (falsify:expect nil) (falsify:expect t))
    (falsify:deftest boot-error (:suite boot-scratch) (error "boom"))
    (let* ((report (quiet-run 'boot-scratch))
           (results (falsify:report-results report)))
      (check "RUN returns a report with one result per test, in definition order"
             (equal (mapcar #'falsify:result-name results) '(boot-pass boot-fail boot-error)))
      (check "a test whose predictions hold has passed"
             (eq :passed (falsify:result-status (first results))))
      (check "the claim is kept" (equal "true is true" (falsify:result-claim (first results))))
      (check "a failed prediction falsifies the test, and later predictions still run"
             (and (eq :failed (falsify:result-status (second results)))
                  (equal (mapcar #'falsify:prediction-passed-p
                                 (falsify:result-predictions (second results)))
                         '(nil t))))
      (check "an error is recorded, not signalled"
             (and (eq :errored (falsify:result-status (third results)))
                  (typep (falsify:result-condition (third results)) 'simple-error)))
      (check "the run is complete, and has not passed" (and (falsify:report-complete-p report)
                                                            (not (falsify:report-passed-p report))))
      (check "the run is the last report" (eq report (falsify:last-report)))))
  (check-signals "outside a run, RETRY-TRIAL signals CONTROL-ERROR" control-error (falsify:retry-trial))
  (check-signals "outside a run, SKIP-TEST signals CONTROL-ERROR" control-error (falsify:skip-test))
  (check-signals "outside a run, ABORT-RUN signals CONTROL-ERROR" control-error (falsify:abort-run))
  (check "outside a test, EXPECT returns T or NIL and records nothing"
         (and (eq t (falsify:expect (= 1 1))) (null (falsify:expect (= 1 2))))))

(define-bootstrap-group core-registry
  (with-scratch-suite (boot-registry)
    (falsify:defsuite boot-child :parent boot-registry)
    (falsify:deftest boot-a (:suite boot-registry))
    (falsify:deftest boot-c (:suite boot-child))
    (falsify:deftest boot-b (:suite boot-registry))
    (check "LIST-TESTS gives a suite's own tests, then its sub-suites'"
           (equal (mapcar #'falsify:test-name (falsify:list-tests 'boot-registry))
                  '(boot-a boot-b boot-c)))
    (falsify:deftest boot-a (:suite boot-registry :claim "redefined"))
    (check "redefining a test keeps its place and replaces it"
           (and (equal (mapcar #'falsify:test-name (falsify:list-tests 'boot-registry))
                       '(boot-a boot-b boot-c))
                (equal "redefined" (falsify:test-claim (falsify:find-test 'boot-a)))))
    (check "moving a test to another suite warns with SUITE-CHANGED"
           (handler-case (progn (falsify:deftest boot-a (:suite boot-child)) nil)
             (falsify:suite-changed (w) (and (eq (falsify:suite-changed-old w) 'boot-registry)
                                             (eq (falsify:suite-changed-new w) 'boot-child)))))
    (check "readers copy lists out"
           (let ((test (progn (falsify:deftest boot-tags (:suite boot-registry :tags (x y))) (falsify:find-test 'boot-tags))))
             (setf (first (falsify:test-tags test)) 'changed)
             (equal (falsify:test-tags test) '(x y))))
    (check "a suite's parent, documentation and fixtures"
           (progn (falsify:defsuite boot-doc :parent boot-registry :documentation "d" :fixtures (f g))
                  (let ((s (falsify:find-suite 'boot-doc)))
                    (and (eq (falsify:suite-parent s) 'boot-registry)
                         (equal (falsify:suite-documentation s) "d")
                         (equal (falsify:suite-fixtures s) '(f g))))))
    (falsify:remove-suite 'boot-child)
    (check "REMOVE-SUITE removes sub-suites and their tests"
           (and (null (falsify:find-suite 'boot-child nil)) (null (falsify:find-test 'boot-c nil))
                (null (falsify:find-test 'boot-a nil)))))
  (check "the scratch suite and its tests are gone"
         (and (null (falsify:find-suite 'boot-registry nil)) (null (falsify:find-test 'boot-b nil)))))

(define-bootstrap-group core-validation
  ;; Misuse is caught when the definition is macroexpanded or registered.
  (check-signals "a keyword can't name a test" falsify:invalid-argument
                 (macroexpand-1 '(falsify:deftest :foo ())))
  (check-signals "NIL can't name a suite" falsify:invalid-argument
                 (macroexpand-1 '(falsify:defsuite nil)))
  (check-signals "an unknown option" falsify:invalid-argument
                 (macroexpand-1 '(falsify:deftest boot-x (:sweet s))))
  (check-signals "an option given twice" falsify:invalid-argument
                 (macroexpand-1 '(falsify:deftest boot-x (:claim "a" :claim "b"))))
  (check-signals "options that aren't a plist" falsify:invalid-argument
                 (macroexpand-1 '(falsify:defsuite boot-x :parent)))
  (check-signals "a suite that doesn't exist" falsify:invalid-argument
                 (falsify::register-test 'boot-x (lambda ()) :suite (gensym "NO-SUITE")))
  (check-signals "a claim that isn't a string" falsify:invalid-argument
                 (falsify::register-test 'boot-x (lambda ()) :claim 42))
  (check-signals "a parent defined later" falsify:invalid-argument
                 (falsify:defsuite boot-x :parent boot-not-yet))
  (check "a suite can't be inside itself"
         (unwind-protect
              (progn (falsify:defsuite boot-p)
                     (falsify:defsuite boot-q :parent boot-p)
                     (handler-case (progn (falsify:defsuite boot-p :parent boot-q) nil)
                       (falsify:invalid-argument () t)))
           (falsify:remove-suite 'boot-p)))
  (check-signals "EXPECT's description is evaluated, and must be a string or NIL"
                 falsify:invalid-argument (falsify:expect t (+ 40 2)))
  (check "a computed description is accepted"
         (falsify:expect t (string-downcase "COMPUTED")))
  (check-signals "EXPECT-SIGNALS's type isn't evaluated, so it must be a type specifier"
                 falsify:invalid-argument (macroexpand-1 '(falsify:expect-signals "error" (f))))
  (check "nothing named BOOT-X was registered by the failed definitions"
         (null (falsify:find-test 'boot-x nil))))

(define-bootstrap-group core-definition-during-run
  (with-scratch-suite (boot-during)
    (falsify:deftest boot-defines (:suite boot-during)
      (falsify:expect-signals falsify:definition-during-run
                              (eval '(falsify:deftest boot-inner ())))
      (falsify:expect-signals falsify:definition-during-run
                              (eval '(falsify:defsuite boot-inner-suite)))
      (falsify:expect-signals falsify:definition-during-run
                              (eval '(falsify:deffixture boot-inner-fixture (run) (funcall run)))))
    (let ((r (first (falsify:report-results (quiet-run 'boot-during)))))
      (check "defining a test, suite or fixture during a run signals DEFINITION-DURING-RUN"
             (eq :passed (falsify:result-status r)))
      (check "and nothing was defined" (and (null (falsify:find-test 'boot-inner nil))
                                            (null (falsify:find-suite 'boot-inner-suite nil)))))))

(define-bootstrap-group experiment-definitions
  (check-signals "a factorial design can't use a generator" falsify:invalid-argument
                 (falsify:defexperiment boot-gen-factorial (:factors ((x (falsify:integers 0 9))))))
  (check-signals "a factor's levels must be a list or a generator" falsify:invalid-argument
                 (falsify:defexperiment boot-bad-levels (:factors ((x 42)))))
  (check-signals "the design isn't evaluated, and must be :FACTORIAL or (:SAMPLED n)" falsify:invalid-argument
                 (macroexpand-1 '(falsify:defexperiment boot-x (:design (:sampled 0)))))
  (check-signals "factor names must be distinct" falsify:invalid-argument
                 (macroexpand-1 '(falsify:defexperiment boot-x (:factors ((a '(1)) (a '(2)))))))
  (check-signals "a factor specification with two forms isn't a LOOP clause" falsify:invalid-argument
                 (macroexpand-1 '(falsify:defexperiment boot-x (:factors ((a 1 2))))))
  (check-signals "an unknown option" falsify:invalid-argument
                 (macroexpand-1 '(falsify:defexperiment boot-x (:factor ((a '(1)))))))
  (check-signals "a hook must be a function" falsify:invalid-argument
                 (falsify:defexperiment boot-bad-hook (:factors ((a '(1))) :before-trial 42)))
  (check-signals "DEFTEST's :TRIALS must be a positive integer" falsify:invalid-argument
                 (falsify:deftest boot-x (:trials 0)))
  (check-signals "WITH-FACTORS checks its bindings" falsify:invalid-argument
                 (macroexpand-1 '(falsify:with-factors ((a)) a)))
  (check "nothing was registered by the failed definitions"
         (notany (lambda (n) (falsify:find-test n nil))
                 '(boot-gen-factorial boot-bad-levels boot-bad-hook boot-x)))
  (with-scratch-suite (boot-experiments)
    (falsify:defexperiment boot-ok (:suite boot-experiments :factors ((a from 1 to 3) (b '(:x :y)))
                                    :trials 2)
      (falsify:expect (integerp a)))
    (check "an experiment is a test, with its trials and a flag"
           (let ((test (falsify:find-test 'boot-ok)))
             (and (eql 2 (falsify:test-trials test)) (falsify:test-experiment-p test)
                  (not (falsify:test-experiment-p
                        (progn (falsify:deftest boot-plain (:suite boot-experiments))
                               (falsify:find-test 'boot-plain)))))))
    (check "a factorial design with 3 x 2 levels and 2 trials at each point runs 12 trials"
           (= 12 (falsify:result-trial-count
                  (first (falsify:report-results (quiet-run 'boot-ok))))))))

(defvar *boot-calls* 0)

(define-bootstrap-group verdict-basics
  (with-scratch-suite (boot-verdicts)
    (falsify:deftest boot-v-pass (:suite boot-verdicts :trials 3) (falsify:expect t))
    (falsify:deftest boot-v-fail (:suite boot-verdicts) (falsify:expect nil))
    ;; Fails on its first call only, whatever the seed: replaying it passes.
    (falsify:deftest boot-v-flaky (:suite boot-verdicts :trials 4)
      (falsify:expect (/= 1 (incf *boot-calls*))))
    (falsify:deftest boot-v-few (:suite boot-verdicts :trials 3 :evidence (:max-failure-rate 1/10))
      (falsify:expect t))
    (falsify:deftest boot-v-skip (:suite boot-verdicts :skip t))
    (setf *boot-calls* 0)
    (let ((results (falsify:report-results (quiet-run 'boot-verdicts :seed 1))))
      (flet ((verdict (name) (falsify:result-verdict (find name results :key #'falsify:result-name))))
        (check "a passing test is corroborated" (eq :corroborated (verdict 'boot-v-pass)))
        (check "a failure that replays from its seed falsifies" (eq :falsified (verdict 'boot-v-fail)))
        (check "a failure that doesn't replay is flaky" (eq :flaky (verdict 'boot-v-flaky)))
        (check "too few passing trials for the evidence asked for is inconclusive"
               (eq :inconclusive (verdict 'boot-v-few)))
        (check "a test that didn't run has no verdict" (null (verdict 'boot-v-skip)))
        (check "the replay doesn't add a trial"
               (= 1 (falsify:result-trial-count (find 'boot-v-fail results :key #'falsify:result-name))))))
    (setf *boot-calls* 0)
    (check "without replays, a test whose every trial failed is falsified, otherwise flaky"
           (let ((results (falsify:report-results (quiet-run 'boot-verdicts :seed 1 :replay nil))))
             (and (eq :falsified (falsify:result-verdict (second results)))
                  (eq :flaky (falsify:result-verdict (third results))))))
    (check-signals "a test's :EVIDENCE is checked when it is defined" falsify:invalid-argument
                   (macroexpand-1 '(falsify:deftest boot-x (:evidence (:confidence 1)))))
    (check-signals "RUN's :EVIDENCE is checked" falsify:invalid-argument
                   (quiet-run 'boot-verdicts :evidence '(:max-failure-rate 0)))))
