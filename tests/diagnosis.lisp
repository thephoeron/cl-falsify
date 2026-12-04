;;;; tests/diagnosis.lisp
;;;;
;;;; Self-tests for the diagnosis log: observations, hypotheses and their
;;;; consistency, experiments and conclusions, the notebook, and saving,
;;;; loading and replaying.

(in-package #:cl-falsify/tests)

(falsify:defsuite diagnosis-tests :parent self-tests)

(defun depth-failure ()
  (falsify:last-failure 'df-depth (quiet-run 'df-depth :seed 7)))

(defun depth-diagnosis ()
  "A diagnosis of DF-DEPTH with a contradicted, a refuted and a supported
hypothesis, and a note."
  (falsify:with-diagnosis (d (depth-failure))
    (falsify:hypothesize d :encoding "Latin-1 input breaks the parser"
                         :predicts (falsify:fails-when (encoding) (eq encoding :latin-1)))
    (falsify:hypothesize d :deep "Deep nesting breaks it from depth 200"
                         :predicts (falsify:fails-when (depth) (>= depth 200)))
    (falsify:test-hypothesis d :deep :experiment (falsify:vary 'depth :from 64 :to 256 :by 8))
    (falsify:hypothesize d :depth-208 "The limit is depth 208" :refines :deep
                         :predicts (falsify:fails-when (depth) (>= depth 208)))
    (falsify:test-hypothesis d :depth-208 :experiment (falsify:vary 'depth :from 64 :to 256 :by 8))
    (falsify:test-hypothesis d :depth-208 :experiment (falsify:at-points '(((depth . 207)) ((depth . 208)))))
    (falsify:note d "Next: find the recursion.")))

(defun notebook-text (d)
  (let ((*package* (find-package '#:cl-user)))
    (with-output-to-string (s) (falsify:print-diagnosis d s))))

(falsify:deftest diagnosis-observations (:suite diagnosis-tests :claim "every trial of the result is an observation")
  (let* ((r (depth-failure))
         (d (falsify:make-diagnosis r))
         (obs (falsify:diagnosis-observations d)))
    (falsify:expect-equal 20 (length obs))
    (falsify:expect-equal 4 (count-if (lambda (o) (eq (getf o :status) :failed)) obs))
    (falsify:expect-equal 'df-depth (falsify:diagnosis-test d))
    (falsify:expect-equal (falsify:result-seed r) (falsify:diagnosis-seed d) :description "the result's seed by default")
    (falsify:expect-equal 5 (falsify:diagnosis-seed (falsify:make-diagnosis r :seed 5)))
    (falsify:expect (search "(PARSE-OK-P DEPTH ENCODING), with arguments 256"
                            (getf (find :failed obs :key (lambda (o) (getf o :status))) :failure)))
    (falsify:expect-signals falsify:invalid-argument (falsify:make-diagnosis 'df-depth))
    (falsify:expect-signals falsify:invalid-argument
                            (falsify:make-diagnosis (only-result (quiet-run 'st-skipped)))
                            :description "a result with no trials")))

(falsify:deftest last-failure (:suite diagnosis-tests)
  (let ((r (quiet-run '(df-depth df-passes) :seed 1)))
    (falsify:expect-equal 'df-depth (falsify:result-name (falsify:last-failure 'df-depth r)))
    (falsify:expect-equal nil (falsify:last-failure 'df-passes r) :description "a corroborated test")
    (falsify:expect-equal nil (falsify:last-failure 'no-such-test r))))

(falsify:deftest hypothesis-consistency (:suite diagnosis-tests :claim "a hypothesis must agree with every observation")
  (let* ((d (depth-diagnosis))
         (encoding (falsify:find-hypothesis d :encoding))
         (deep (falsify:find-hypothesis d :deep)))
    (falsify:expect-equal :refuted (falsify:hypothesis-status encoding)
                          :description "Latin-1 trials at low depth passed")
    (falsify:expect-equal '(10 20) (multiple-value-list (falsify:hypothesis-consistency encoding)))
    (falsify:expect-equal '(20 20) (multiple-value-list (falsify:hypothesis-consistency deep)))
    (falsify:expect-equal "(CL-FALSIFY:FAILS-WHEN (DEPTH) (>= DEPTH 200))" (falsify:hypothesis-prediction-form deep)
                          :description "the rule's form, printed in the test's package")
    (falsify:expect (functionp (falsify:hypothesis-prediction deep)))
    (falsify:expect-equal :deep (falsify:hypothesis-refines (falsify:find-hypothesis d :depth-208)))
    (falsify:expect-equal '(:encoding :deep :depth-208)
                          (mapcar #'falsify:hypothesis-name (falsify:diagnosis-hypotheses d)))))

(falsify:deftest hypothesis-misuse (:suite diagnosis-tests)
  (let ((d (falsify:make-diagnosis (depth-failure))))
    (falsify:hypothesize d :h "a hypothesis without a prediction yet")
    (falsify:expect-equal :untested (falsify:hypothesis-status (falsify:find-hypothesis d :h)))
    (falsify:expect-signals falsify:invalid-argument (falsify:test-hypothesis d :h)
                            :description "no prediction to test")
    (falsify:expect-signals falsify:invalid-argument (falsify:hypothesize d :h "again"))
    (falsify:expect-signals falsify:invalid-argument (falsify:hypothesize d :k "x" :refines :nope))
    (falsify:expect-signals falsify:invalid-argument (falsify:hypothesize d :k "x" :predicts 42))
    (falsify:expect-signals falsify:invalid-argument (falsify:hypothesize d :k 'not-a-string))
    (falsify:expect-signals falsify:invalid-argument (falsify:find-hypothesis d :nope))
    (falsify:expect-signals falsify:invalid-argument
                            (falsify:hypothesize d :k "uses a factor the trials don't have"
                                                 :predicts (falsify:fails-when (width) (> width 1))))
    (falsify:expect-signals falsify:invalid-argument (macroexpand-1 '(falsify:fails-when (:key) t)))))

(falsify:deftest experiments-conclude (:suite diagnosis-tests :claim "one mismatch refutes; all matching supports, with a bound")
  (let* ((d (depth-diagnosis))
         (deep (falsify:find-hypothesis d :deep))
         (refuting (first (falsify:hypothesis-experiments deep)))
         (supporting (first (falsify:hypothesis-experiments (falsify:find-hypothesis d :depth-208)))))
    (falsify:expect-equal :refuted (falsify:diagnosis-experiment-conclusion refuting))
    (falsify:expect-equal :refuted (falsify:hypothesis-status deep))
    (falsify:expect-equal '(24 1) (list (falsify:diagnosis-experiment-matches refuting)
                                        (falsify:diagnosis-experiment-mismatches refuting)))
    (let ((c (falsify:diagnosis-experiment-counterexample refuting)))
      (falsify:expect-equal 200 (cdr (assoc 'depth (getf c :factors))))
      (falsify:expect-equal '(t :passed) (list (getf c :predicted) (getf c :outcome))))
    (falsify:expect-equal :supported (falsify:diagnosis-experiment-conclusion supporting))
    (falsify:expect-equal (falsify:binomial-upper-bound 0 25) (falsify:diagnosis-experiment-bound supporting))
    (falsify:expect-equal nil (falsify:diagnosis-experiment-bound refuting))
    (falsify:expect-equal "vary DEPTH from 64 to 256 by 8" (falsify:diagnosis-experiment-description supporting))
    (falsify:expect-equal '(1 2 3) (mapcar #'falsify:diagnosis-experiment-number
                                           (append (falsify:hypothesis-experiments deep)
                                                   (falsify:hypothesis-experiments (falsify:find-hypothesis d :depth-208)))))
    (falsify:expect-equal '(:depth-208) (falsify:diagnosis-conclusion d))))

(falsify:deftest vary-one-thing (:suite diagnosis-tests :claim "VARY changes one factor, keeping the others and the seed")
  (let* ((d (depth-diagnosis))
         (base (find :failed (falsify:diagnosis-observations d) :key (lambda (o) (getf o :status))))
         (trials (falsify:diagnosis-experiment-trials
                  (first (falsify:hypothesis-experiments (falsify:find-hypothesis d :depth-208))))))
    (falsify:expect-equal 25 (length trials))
    (falsify:expect (every (lambda (tr) (eql (getf tr :seed) (getf base :seed))) trials) "the first failure's seed")
    (falsify:expect (every (lambda (tr) (eq (cdr (assoc 'encoding (getf tr :factors)))
                                            (cdr (assoc 'encoding (getf base :factors)))))
                           trials)
                    "the other factor as in the first failure")
    (falsify:expect-equal '(64 72 80) (subseq (mapcar (lambda (tr) (cdr (assoc 'depth (getf tr :point)))) trials) 0 3))))

(falsify:deftest more-trials-draws (:suite diagnosis-tests :claim "new seeds explore drawn factors, repeatably")
  (flet ((diagnose (rule)
           (let ((d (falsify:make-diagnosis (only-result (quiet-run 'df-draws :seed 3)))))
             (falsify:hypothesize d :h "high draws fail" :predicts rule)
             (values (falsify:test-hypothesis d :h :experiment (falsify:more-trials 60)) d))))
    (let ((right (diagnose (falsify:fails-when (n) (>= n 90))))
          (wrong (diagnose (falsify:fails-when (n) (>= n 80)))))
      (falsify:expect-equal :supported (falsify:diagnosis-experiment-conclusion right))
      (falsify:expect-equal 60 (falsify:diagnosis-experiment-matches right))
      (falsify:expect-equal :refuted (falsify:diagnosis-experiment-conclusion wrong))
      (falsify:expect-equal (mapcar (lambda (tr) (getf tr :seed)) (falsify:diagnosis-experiment-trials right))
                            (mapcar (lambda (tr) (getf tr :seed)) (falsify:diagnosis-experiment-trials wrong))
                            :description "seeds come from the diagnosis's seed")
      (falsify:expect-equal 60 (length (remove-duplicates (mapcar (lambda (tr) (getf tr :seed))
                                                                  (falsify:diagnosis-experiment-trials right)))))))
  (let ((d (falsify:make-diagnosis (only-result (quiet-run 'df-draws :seed 3)))))
    (falsify:hypothesize d :h "x" :predicts (falsify:fails-when (n) (>= n 90)))
    (falsify:expect-signals falsify:invalid-argument
                            (falsify:test-hypothesis d :h :experiment (falsify:vary 'n :levels '(1 2)))
                            :description "a drawn factor can't be varied")))

(falsify:deftest experiment-misuse (:suite diagnosis-tests)
  (falsify:expect-signals falsify:invalid-argument (falsify:vary 'depth :levels '(1) :from 1 :to 2))
  (falsify:expect-signals falsify:invalid-argument (falsify:vary 'depth))
  (falsify:expect-signals falsify:invalid-argument (falsify:vary 'depth :from 1 :to 2 :by 0))
  (falsify:expect-signals falsify:invalid-argument (falsify:vary 'depth :from 5 :to 1))
  (falsify:expect-signals falsify:invalid-argument (falsify:at-points '(1 2)))
  (falsify:expect-signals falsify:invalid-argument (falsify:more-trials 0))
  (let ((d (falsify:make-diagnosis (depth-failure))))
    (falsify:hypothesize d :h "x" :predicts (falsify:fails-when (depth) (>= depth 208)))
    (falsify:expect-signals falsify:invalid-argument
                            (falsify:test-hypothesis d :h :experiment (falsify:vary 'width :levels '(1))))
    (falsify:expect-signals falsify:invalid-argument
                            (falsify:test-hypothesis d :h :experiment (falsify:at-points '(((width . 1))))))
    (falsify:expect-signals falsify:invalid-argument (falsify:test-hypothesis d :h :experiment 50))))

(falsify:deftest last-report-kept (:suite diagnosis-tests :claim "experiments don't replace *LAST-REPORT*")
  (let* ((report (quiet-run 'df-depth :seed 7))
         (d (falsify:make-diagnosis (falsify:last-failure 'df-depth report))))
    (falsify:hypothesize d :h "x" :predicts (falsify:fails-when (depth) (>= depth 208)))
    (falsify:test-hypothesis d :h :experiment (falsify:more-trials 3))
    (falsify:expect (eq report (falsify:last-report)))))

(falsify:deftest notebook (:suite diagnosis-tests :claim "the diagnosis prints as a lab notebook")
  (let ((text (notebook-text (depth-diagnosis))))
    (dolist (line '("Diagnosis of CL-FALSIFY/TESTS::DF-DEPTH (seed "
                    "Observations: 20 trials, 4 failed"
                    "1. Hypothesis :ENCODING: Latin-1 input breaks the parser"
                    "   Prediction: (CL-FALSIFY:FAILS-WHEN (ENCODING) (EQ ENCODING :LATIN-1))"
                    ", which passed: refuted"
                    "   Agrees with all 20 observations"
                    "   Experiment 1 on hypothesis 2: vary DEPTH from 64 to 256 by 8: 25 trials"
                    "first mismatch in trial 17 (CL-FALSIFY/TESTS::DEPTH = 200, CL-FALSIFY/TESTS::ENCODING = :UTF-8): predicted to fail, passed: refuted"
                    "3. Hypothesis :DEPTH-208 (refines 2): The limit is depth 208"
                    "     prediction held in all 25; it fails at most 11% of the time (95% bound): supported"
                    "   Note: Next: find the recursion."
                    "Conclusion: :DEPTH-208 (3) supported"))
      (falsify:expect (search line text) line))))

(falsify:deftest form-text (:suite diagnosis-tests)
  (falsify:expect-equal "(A 'B \"two  spaces\" (C (D (E (F (G))))))"
                        (let ((*package* (find-package '#:cl-falsify/tests)))
                          (cl-falsify::form-text '(a 'b "two  spaces" (c (d (e (f (g))))))))
                        :description "whole, on one line, strings untouched"))

(defun temp-path (name)
  (merge-pathnames (format nil "cl-falsify-~A-~D-~D.sexp" name (get-universal-time) (random 1000000))
                   (uiop:temporary-directory)))

(defmacro with-temp-file ((var name) &body body)
  `(let ((,var (temp-path ,name)))
     (unwind-protect (progn ,@body)
       (when (probe-file ,var) (delete-file ,var)))))

(falsify:deftest save-load-replay (:suite diagnosis-tests :claim "a saved diagnosis loads without code, and replays")
  (with-temp-file (path "diagnosis")
    (let* ((d (depth-diagnosis))
           (data (falsify:diagnosis-sexp d)))
      (falsify:expect (equal data (with-standard-io-syntax
                                    (let ((*read-eval* nil))
                                      (read-from-string (let ((*print-readably* t)) (prin1-to-string data))))))
                      "the data reads back")
      (falsify:save-diagnosis d path)
      (let ((loaded (falsify:load-diagnosis path)))
        (falsify:expect-equal (notebook-text d) (notebook-text loaded) :description "the same notebook")
        (falsify:expect-equal nil (falsify:hypothesis-prediction (falsify:find-hypothesis loaded :deep))
                              :description "no prediction function is loaded")
        (falsify:expect-signals falsify:invalid-argument (falsify:test-hypothesis loaded :depth-208))
        (falsify:expect-equal '((:refuted :refuted t) (:supported :supported t) (:supported :supported t))
                              (mapcar (lambda (r) (list (getf r :conclusion) (getf r :replayed) (getf r :same-outcomes)))
                                      (falsify:replay-diagnosis loaded)))
        (falsify:expect-equal '(:depth-208) (falsify:diagnosis-conclusion loaded)))))
  (with-temp-file (path "not-a-diagnosis")
    (with-open-file (s path :direction :output) (write-string "(:something-else 1)" s))
    (falsify:expect-signals falsify:invalid-argument (falsify:load-diagnosis path)))
  (with-temp-file (path "unknown-package")
    (with-open-file (s path :direction :output) (write-string "(:diagnosis 1 :test no-such-package-xyz::t1)" s))
    (falsify:expect-signals falsify:invalid-argument (falsify:load-diagnosis path)))
  (falsify:expect-signals falsify:invalid-argument (falsify:load-diagnosis (temp-path "missing"))))

(falsify:deftest unreadable-levels (:suite diagnosis-tests :claim "a value that can't be saved readably is marked, and skipped in replay")
  (with-temp-file (path "opaque")
    (let ((d (falsify:make-diagnosis (falsify:last-failure 'df-opaque (quiet-run 'df-opaque :seed 1)))))
      (falsify:hypothesize d :h "only 1 works" :predicts (falsify:fails-when (thing) (not (eql thing 1))))
      (falsify:test-hypothesis d :h :experiment (falsify:vary 'thing :levels (list 1 *opaque-level*)))
      (falsify:save-diagnosis d path)
      (let* ((loaded (falsify:load-diagnosis path))
             (points (mapcar (lambda (tr) (cdr (first (getf tr :point))))
                             (falsify:diagnosis-experiment-trials
                              (first (falsify:hypothesis-experiments (falsify:find-hypothesis loaded :h)))))))
        (falsify:expect-equal 1 (first points))
        (falsify:expect-equal :unreadable (first (second points)))
        (falsify:expect-equal '(:supported :supported)
                              (let ((r (first (falsify:replay-diagnosis loaded))))
                                (list (getf r :conclusion) (getf r :replayed)))
                              :description "the readable trial replays")))))
