;;;; tests/core.lisp
;;;;
;;;; cl-falsify's self-tests, written in cl-falsify.  They run only after the
;;;; bootstrap has passed.  Each runs a fixture suite (tests/fixtures.lisp)
;;;; quietly and makes predictions about its report.

(in-package #:cl-falsify/tests)

(falsify:defsuite self-tests :documentation "cl-falsify's own tests.")
(falsify:defsuite runner-tests :parent self-tests)
(falsify:defsuite prediction-tests :parent self-tests)
(falsify:defsuite report-tests :parent self-tests)

(defun result-named (report name)
  (find name (falsify:report-results report) :key #'falsify:result-name))

(defun status-of (report name)
  (falsify:result-status (result-named report name)))

;;; The runner

(falsify:deftest every-status (:suite runner-tests :claim "each kind of outcome gets its status")
  (let ((r (quiet-run 'statuses)))
    (falsify:expect-equal :passed (status-of r 'st-passes))
    (falsify:expect-equal :failed (status-of r 'st-falsified))
    (falsify:expect-equal :errored (status-of r 'st-errors))
    (falsify:expect-equal :errored (status-of r 'st-exhausts))
    (falsify:expect-equal :skipped (status-of r 'st-skipped))
    (falsify:expect-equal :pending (status-of r 'st-pending))
    (falsify:expect-equal :passed (status-of r 'st-silent))
    (falsify:expect-equal :passed (status-of r 'st-inner))
    (falsify:expect (falsify:report-complete-p r))
    (falsify:expect-equal '(:passed 4 :failed 1 :errored 2 :exited 0 :skipped 1 :pending 1)
                          (falsify:report-counts r))))

(falsify:deftest run-order (:suite runner-tests :claim "a suite's tests run first, then its sub-suites'")
  (falsify:expect-equal '(st-passes st-falsified st-errors st-exhausts st-skipped st-pending
                          st-silent st-returns-early st-inner)
                        (mapcar #'falsify:result-name (falsify:report-results (quiet-run 'statuses)))))

(falsify:deftest stack-exhaustion (:suite runner-tests :claim "stack exhaustion is captured, repeatedly")
  (dotimes (i 3)
    (let ((c (falsify:result-condition (result-named (quiet-run 'st-exhausts) 'st-exhausts))))
      (falsify:expect (typep c 'storage-condition)))))

(falsify:deftest errors-and-phases (:suite runner-tests)
  (let ((r (quiet-run '(st-errors bf-errors))))
    (falsify:expect-equal :body (falsify:result-phase (result-named r 'st-errors)))
    (falsify:expect-equal :fixture (falsify:result-phase (result-named r 'bf-errors)))
    (falsify:expect-equal 1 (length (falsify:result-predictions (result-named r 'st-errors)))
                          :description "the prediction before the error is kept")))

(falsify:deftest reasons (:suite runner-tests)
  (let ((r (quiet-run 'statuses)))
    (falsify:expect-equal "not on this platform" (falsify:result-reason (result-named r 'st-skipped)))
    (falsify:expect-equal nil (falsify:result-reason (result-named r 'st-pending))
                          :description ":PENDING T gives no reason")))

(falsify:deftest return-from-ends-normally (:suite runner-tests)
  (let ((result (result-named (quiet-run 'st-returns-early) 'st-returns-early)))
    (falsify:expect-equal :passed (falsify:result-status result))
    (falsify:expect-equal 1 (length (falsify:result-predictions result)))))

(falsify:deftest fixtures-nest (:suite runner-tests :claim "fixtures run outermost first, around the body")
  (setf *fixture-log* '())
  (quiet-run 'st-inner)
  (falsify:expect-equal '(:outer-before :inner-before :test-before :body
                          :test-after :inner-after :outer-after)
                        (reverse *fixture-log*)))

(falsify:deftest fixtures-misused (:suite runner-tests :claim "a fixture used wrongly errors the test, not the run")
  (let ((r (quiet-run 'bad-fixtures)))
    (dolist (name '(bf-never bf-twice bf-errors bf-unknown))
      (falsify:expect-equal :errored (status-of r name) :description (string name)))
    (falsify:expect (typep (falsify:result-condition (result-named r 'bf-never)) 'falsify:invalid-argument))
    (falsify:expect (typep (falsify:result-condition (result-named r 'bf-twice)) 'falsify:invalid-argument))
    (falsify:expect (typep (falsify:result-condition (result-named r 'bf-unknown)) 'falsify:invalid-argument))
    (falsify:expect (falsify:report-complete-p r))))

(falsify:deftest designators (:suite runner-tests)
  (falsify:expect-equal '(st-passes st-errors)
                        (mapcar #'falsify:result-name
                                (falsify:report-results (quiet-run '(st-passes st-errors st-passes))))
                        :description "a list, without duplicates")
  (falsify:expect-signals falsify:invalid-argument (quiet-run 'no-such-test-or-suite))
  (falsify:expect-signals falsify:invalid-argument (quiet-run 42))
  ;; Not RUN :ALL here: that would run the self-tests from inside themselves.
  (falsify:expect-equal (mapcar #'falsify:test-name (falsify:list-tests))
                        (mapcar #'falsify:test-name (falsify::resolve-designator :all))
                        :description ":ALL names every test, in definition order"))

(falsify:deftest restart-retry (:suite runner-tests :claim "RETRY-TRIAL runs the test again")
  (setf *attempts* 0)
  (let ((r (handler-bind ((error (lambda (c) (falsify:retry-trial c))))
             (quiet-run 'rs-flaky :debug t))))
    (falsify:expect-equal 2 *attempts*)
    (falsify:expect-equal :passed (status-of r 'rs-flaky))
    (falsify:expect-equal 1 (length (falsify:report-results r))
                          :description "one result, not one per attempt")))

(falsify:deftest restart-skip (:suite runner-tests)
  (let ((r (handler-bind ((error (lambda (c) (falsify:skip-test c))))
             (quiet-run '(rs-broken rs-after) :debug t))))
    (falsify:expect-equal :skipped (status-of r 'rs-broken))
    (falsify:expect-equal "skipped from the debugger" (falsify:result-reason (result-named r 'rs-broken)))
    (falsify:expect-equal :passed (status-of r 'rs-after))
    (falsify:expect (falsify:report-complete-p r))))

(falsify:deftest restart-abort (:suite runner-tests :claim "ABORT-RUN keeps the results so far")
  (setf *attempts* 0)
  (let ((r (handler-bind ((error (lambda (c) (falsify:abort-run c))))
             (quiet-run 'restarts :debug t))))
    (falsify:expect (not (falsify:report-complete-p r)))
    (falsify:expect-equal '() (falsify:report-results r)
                          :description "the interrupted test isn't recorded as exiting")
    (falsify:expect (not (falsify:report-passed-p r)))))

(falsify:deftest retry-limit (:suite runner-tests :claim "a test that retries itself can't loop forever")
  (let* ((falsify:*retry-limit* 5)
         (r (result-named (quiet-run 'ri-loops) 'ri-loops)))
    (falsify:expect-equal :errored (falsify:result-status r))
    (falsify:expect (typep (falsify:result-condition r) 'falsify:retry-limit-reached))
    (falsify:expect-equal 5 (falsify:retry-limit-reached-limit (falsify:result-condition r))))
  (let ((falsify:*retry-limit* -1))
    (falsify:expect-signals falsify:invalid-argument (quiet-run 'st-passes))))

;; That the restart functions signal CONTROL-ERROR outside a run is checked
;; in the bootstrap: inside a self-test, the self-test's own restarts exist.

(falsify:deftest non-local-exit (:suite runner-tests :claim "a test that leaves the run is recorded, and the exit proceeds")
  (let ((value (catch 'self-test-exit (quiet-run 'exits)))
        (r (falsify:last-report)))
    (falsify:expect-equal :left value)
    (falsify:expect (not (falsify:report-complete-p r)))
    (falsify:expect-equal '(ex-before ex-throws) (mapcar #'falsify:result-name (falsify:report-results r)))
    (falsify:expect-equal :exited (status-of r 'ex-throws))
    (falsify:expect-equal :body (falsify:result-phase (result-named r 'ex-throws)))
    (falsify:expect-equal 1 (length (falsify:result-predictions (result-named r 'ex-throws))))))

(falsify:deftest debug-signals (:suite runner-tests :claim "with :DEBUG, conditions reach the caller's handlers")
  (falsify:expect-signals simple-error
                          (handler-bind ((error (lambda (c) (declare (ignore c)) nil)))
                            (quiet-run 'st-errors :debug t))))

;;; Predictions

(defun predictions-of (name)
  (falsify:result-predictions (result-named (quiet-run name) name)))

(falsify:deftest prediction-records (:suite prediction-tests :claim "each expectation records what it expected and got")
  (destructuring-bind (e1 e2 e3 e4 e5 e6) (predictions-of 'st-falsified)
    (falsify:expect-equal '(:expect :expect-equal :expect-values :expect-signals :expect-no-signal :expect)
                          (mapcar #'falsify:prediction-kind (list e1 e2 e3 e4 e5 e6)))
    (falsify:expect-equal '(nil nil nil nil nil t) (mapcar #'falsify:prediction-passed-p (list e1 e2 e3 e4 e5 e6)))
    (falsify:expect-equal '(5 4) (falsify:prediction-actual e1) :description "a function call's arguments")
    (falsify:expect-equal "on purpose" (falsify:prediction-description e1))
    (falsify:expect-equal '(= 5 (+ 2 2)) (falsify:prediction-form e1))
    (falsify:expect-equal 5 (falsify:prediction-expected e2))
    (falsify:expect-equal '(4) (falsify:prediction-actual e2))
    (falsify:expect-equal '(3 1) (falsify:prediction-actual e3))
    (falsify:expect-equal '(:returned (1)) (falsify:prediction-actual e4))
    (falsify:expect-equal 'division-by-zero (falsify:prediction-expected e4))
    (falsify:expect (typep (first (falsify:prediction-actual e5)) 'simple-error))))

(defmacro unrecorded (&body body)
  "Evaluate BODY outside any trial, so the expectations in it record
nothing in the self-test that runs it."
  `(let ((falsify::*trial* nil)) ,@body))

(falsify:deftest expectations-return-booleans (:suite prediction-tests)
  (falsify:expect-equal '(t t t t t)
                        (unrecorded (list (falsify:expect (= 1 1)) (falsify:expect-equal 1 1)
                                          (falsify:expect-values '(1) 1)
                                          (falsify:expect-signals error (error "x"))
                                          (falsify:expect-no-signal 1))))
  (falsify:expect-equal '(nil nil nil nil nil)
                        (unrecorded (list (falsify:expect (= 1 2)) (falsify:expect-equal 1 2)
                                          (falsify:expect-values '(2) 1)
                                          (falsify:expect-signals error 1)
                                          (falsify:expect-no-signal (error "x"))))))

(falsify:deftest expect-evaluates-once (:suite prediction-tests)
  (let ((n 0))
    (unrecorded (falsify:expect (= 1 (incf n))))
    (falsify:expect-equal 1 n :description "a call's arguments are evaluated once")
    (unrecorded (falsify:expect (and (incf n) t)))
    (falsify:expect-equal 2 n :description "a form that isn't a call is evaluated once")))

(falsify:deftest expect-signals-handles (:suite prediction-tests)
  (falsify:expect-equal nil (unrecorded (falsify:expect-signals type-error (error "not a type error")))
                        :description "a different error fails the prediction instead of escaping")
  ;; A plain condition, not a warning: ABCL's WITH-COMPILATION-UNIT, which
  ;; ASDF's TEST-OP runs inside, muffles every warning signalled, and a
  ;; warning from SIGNAL has no MUFFLE-WARNING restart.
  (falsify:expect-equal t (unrecorded (falsify:expect-no-signal (signal 'simple-condition) :type error))
                        :description "only the given type counts"))

(falsify:deftest expect-values-length (:suite prediction-tests)
  (falsify:expect-equal '(nil t t)
                        (unrecorded (list (falsify:expect-values '(1) (values 1 2))
                                          (falsify:expect-values '(1 2) (values 1 2))
                                          (falsify:expect-values '("a") (values "A") :test #'string-equal)))))

;;; Reports

(defun report-text (report)
  "REPORT's text, printed in CL-USER so names print the same however the tests are run."
  (let ((*package* (find-package '#:cl-user)))
    (with-output-to-string (s) (falsify:print-report report s))))

(falsify:deftest report-exact-text (:suite report-tests :claim "the text report, line by line")
  (let* ((text (report-text (quiet-run 'report-text)))
         (lines (uiop:split-string (string-right-trim '(#\Newline) text) :separator '(#\Newline))))
    (falsify:expect (search "cl-falsify: 4 tests, 3 trials: 1 passed, 1 failed, 1 errored, 0 exited, 1 skipped, 0 pending; seed "
                            (first lines)))
    (falsify:expect-equal '("Verdicts: 2 falsified, 0 flaky, 0 inconclusive, 1 corroborated"
                            "Falsified:"
                            ;; Names padded to the longest in the report (RT-SKIP).
                            "  CL-FALSIFY/TESTS::RT-BAD   wrong"
                            "    (CL-FALSIFY:EXPECT-EQUAL 1 2): expected 1, got 2"
                            "    (CL-FALSIFY:EXPECT-EQUAL :A (MAKE-INSTANCE 'CL-FALSIFY/TESTS::UNPRINTABLE)): expected :A, got #<unprintable UNPRINTABLE: SIMPLE-ERROR>"
                            "    replayed from its seed: failed the same way"
                            "  CL-FALSIFY/TESTS::RT-ERR"
                            "    SIMPLE-ERROR: plain error (in the body)"
                            "    replayed from its seed: failed the same way"
                            "Skipped:"
                            "  CL-FALSIFY/TESTS::RT-SKIP"
                            "    a reason")
                          (rest lines))
    (falsify:expect (notany (lambda (l) (and (plusp (length l)) (char= #\Space (char l (1- (length l))))))
                            lines)
                    "no trailing spaces")))

(falsify:deftest report-sexp-round-trip (:suite report-tests :claim "report data reads back under standard syntax")
  (let* ((data (falsify:report-sexp (quiet-run 'report-text)))
         (text (with-standard-io-syntax (prin1-to-string data)))
         (back (with-standard-io-syntax (let ((*read-eval* nil)) (read-from-string text)))))
    (falsify:expect (equal data back))
    (falsify:expect (not (search "BASE-CHAR" text)))
    (falsify:expect-equal '(:passed 1 :failed 1 :errored 1 :exited 0 :skipped 1 :pending 0) (getf data :counts))
    (falsify:expect-equal '(:falsified 2 :flaky 0 :inconclusive 0 :corroborated 1) (getf data :verdicts))
    (falsify:expect-equal :falsified (getf (second (getf data :results)) :verdict))
    (falsify:expect-equal "CL-FALSIFY/TESTS::RT-OK" (getf (first (getf data :results)) :name))
    (falsify:expect-equal nil (getf data :passed))))

(falsify:deftest report-passed-p (:suite report-tests)
  (falsify:expect (falsify:report-passed-p (quiet-run 'st-passes)))
  (falsify:expect (not (falsify:report-passed-p (quiet-run 'st-falsified))))
  (falsify:expect (falsify:report-passed-p (quiet-run '(st-passes st-skipped st-pending)))
                  "skipped and pending tests don't fail a run"))

(falsify:deftest report-silent-tests (:suite report-tests)
  (falsify:expect (search "Passed without making a prediction" (report-text (quiet-run 'st-silent)))))

(falsify:deftest report-status-results (:suite report-tests)
  (let ((r (quiet-run 'statuses)))
    (falsify:expect-equal '(st-errors st-exhausts)
                          (mapcar #'falsify:result-name (falsify:report-status-results r :errored)))
    (falsify:expect-signals falsify:invalid-argument (falsify:report-status-results r :broken))))

;;; Running the self-tests after the bootstrap

(defun run-all-tests (&key (stream *standard-output*) errorp report-file)
  "Run the bootstrap; if it passes, run the self-tests with TEST-SYSTEM and
its default thresholds, writing the report data to REPORT-FILE if given.
Returns true if both passed.  With ERRORP, a failing bootstrap signals an
error, and the self-tests signal THRESHOLDS-EXCEEDED."
  (multiple-value-bind (passed failed) (run-bootstrap :stream stream)
    (declare (ignore passed))
    (cond ((plusp failed)
           (when errorp (error "cl-falsify's bootstrap failed: the self-tests weren't run."))
           nil)
          (t (multiple-value-bind (report violations)
                 (falsify:test-system 'self-tests :stream stream :report-file report-file :errorp errorp)
               (declare (ignore report))
               (null violations))))))
