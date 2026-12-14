;;;; tests/localise.lisp
;;;;
;;;; Self-tests for instrumentation and fault localisation.
;;;;
;;;; Tarantula is checked against Figure 1 of Jones and Harrold, "Empirical
;;;; Evaluation of the Tarantula Automatic Fault-Localization Technique"
;;;; (ASE 2005), read 2026-12-03: the suspiciousness and rank of each of
;;;; mid()'s 13 statements under its six tests.  The figure's coverage dots
;;;; don't survive text extraction, so the counts below were worked out from
;;;; the program; the published ranks (7 7 7 3 13 2 1 13 13 13 13 13 7) and
;;;; values (0.5 0.5 0.5 0.63 0 0.71 0.83 0 0 0 0 0 0.5) agree with them.
;;;; Ochiai and DStar are checked against their definitions as Zou, Liang,
;;;; Xiong, Ernst and Zhang state them (TSE 2019), with DStar's * = 2.

(in-package #:cl-falsify/tests)

(falsify:defsuite localise-tests :parent self-tests)

(defun localise-fixture-file ()
  (asdf:system-relative-pathname "cl-falsify" "tests/fixtures-localise.lisp"))

;;; Fixture suites (run by the tests below, not as self-tests)

(falsify:defsuite localise-fixtures)

(defun true-mid (x y z) (second (sort (list x y z) #'<)))

;; The six tests of Jones, Harrold and Stasko; the last one fails.
(falsify:defexperiment lx-mid (:suite localise-fixtures
                               :factors ((input '((3 3 5) (1 2 3) (3 2 1) (5 5 5) (5 3 4) (2 1 3)))))
  (falsify:expect-equal (apply #'true-mid input) (apply #'mid input)))

(falsify:deftest lx-mid-drawn (:suite localise-fixtures :trials 60)
  (falsify:with-factors ((x (falsify:integers 1 5)) (y (falsify:integers 1 5)) (z (falsify:integers 1 5)))
    (falsify:expect-equal (true-mid x y z) (mid x y z))))

;;; Formulas

(defun fake-spectra ()
  "Thirteen locations standing for mid()'s statements, and six trials
reaching them as the published tests reach the statements."
  (let* ((instr (falsify::%make-instrumentation))
         (locations (loop for i from 1 to 13
                          collect (let ((l (falsify::%make-location :number (1- i) :instrumentation instr
                                                                    :definition 'mid :kind :entry)))
                                    (vector-push-extend l (falsify::%instrumentation-locations instr))
                                    l)))
         (coverage '((1 2 3 4 6 7 13)        ; 3,3,5  passes
                     (1 2 3 4 5 13)          ; 1,2,3  passes
                     (1 2 3 8 9 10 13)       ; 3,2,1  passes
                     (1 2 3 8 9 11 13)       ; 5,5,5  passes
                     (1 2 3 4 6 13)          ; 5,3,4  passes
                     (1 2 3 4 6 7 13)))      ; 2,1,3  fails
         (trials (loop for c in coverage for i from 0
                       collect (falsify::%make-trial :index i :status (if (= i 5) :failed :passed)
                                                     :instrumented t
                                                     :coverage (mapcar (lambda (n) (nth (1- n) locations)) c)))))
    (values trials locations)))

(falsify:deftest tarantula-published (:suite localise-tests :claim "Tarantula ranks mid()'s statements as Jones and Harrold publish")
  (multiple-value-bind (trials locations) (fake-spectra)
    (let ((ranking (falsify:rank-locations trials :formula :tarantula)))
      (flet ((entry (statement) (find (nth (1- statement) locations) ranking :key (lambda (e) (getf e :location)))))
        (falsify:expect-equal '(7 7 7 3 13 2 1 13 13 13 13 13 7)
                              (loop for s from 1 to 13 collect (getf (entry s) :rank))
                              :description "the published ranks")
        (falsify:expect-equal '(50 50 50 63 0 71 83 0 0 0 0 0 50)
                              (loop for s from 1 to 13 collect (floor (+ (* 100 (getf (entry s) :score)) 1/2)))
                              :description "the published values, to two places, rounding halves up")
        (falsify:expect-equal '(1/2 5/8 0 5/7 5/6)
                              (loop for s from 3 to 7 collect (getf (entry s) :score))
                              :description "exact scores")
        (falsify:expect-equal '(1 1) (list (getf (entry 7) :failed) (getf (entry 7) :passed)))
        (falsify:expect-equal (nth 6 locations) (getf (first ranking) :location)
                              :description "the faulty statement first")))))

(falsify:deftest formula-definitions (:suite localise-tests :claim "Ochiai and DStar follow their definitions; edge cases are defined")
  (falsify:expect-equal 5/6 (falsify:suspiciousness :tarantula 1 1 1 5))
  (falsify:expect-equal 1 (falsify:suspiciousness :tarantula 1 0 1 0) :description "no passing trials at all")
  (falsify:expect-equal 0 (falsify:suspiciousness :tarantula 0 0 1 5) :description "unreached")
  (falsify:expect (< (abs (- (falsify:suspiciousness :ochiai 1 1 1 5) (/ (sqrt 2d0)))) 1d-15))
  (falsify:expect (< (abs (- (falsify:suspiciousness :ochiai 2 3 4 10) (/ 2 (sqrt 20d0)))) 1d-15))
  (falsify:expect (typep (falsify:suspiciousness :ochiai 2 3 4 10) 'double-float))
  (falsify:expect-equal 0d0 (falsify:suspiciousness :ochiai 0 3 4 10) :description "Ochiai's scores are all double-floats")
  (falsify:expect-equal 4/5 (falsify:suspiciousness :dstar 2 3 4 10) :description "2^2 / (3 + (4 - 2))")
  (falsify:expect-equal 8/5 (falsify:suspiciousness :dstar 2 3 4 10 :stars 3))
  (falsify:expect-equal :infinity (falsify:suspiciousness :dstar 3 0 3 7)
                        :description "reached by every failing trial and no passing one")
  (falsify:expect-equal 0 (falsify:suspiciousness :dstar 0 0 3 7))
  (falsify:expect-equal 42 (falsify:suspiciousness (lambda (f p tf tp) (+ f p tf tp 32)) 1 2 3 4)))

(falsify:deftest rank-ties (:suite localise-tests :claim "ties share the worst position; Ochiai ties are exact")
  (multiple-value-bind (trials locations) (fake-spectra)
    (declare (ignore locations))
    (let ((ochiai (falsify:rank-locations trials))
          (dstar (falsify:rank-locations trials :formula :dstar)))
      (falsify:expect-equal '(1 2 3 7 7 7 7) (mapcar (lambda (e) (getf e :rank)) (subseq ochiai 0 7)))
      (falsify:expect-equal '(1 1/2 1/3 1/5) (mapcar (lambda (e) (getf e :score)) (subseq dstar 0 4))))))

(falsify:deftest localise-misuse (:suite localise-tests)
  (falsify:expect-signals falsify:invalid-argument (falsify:suspiciousness :jaccard 1 1 1 1))
  (falsify:expect-signals falsify:invalid-argument (falsify:suspiciousness :ochiai 2 1 1 1) :description "more than the total")
  (falsify:expect-signals falsify:invalid-argument (falsify:suspiciousness :dstar 1 1 1 1 :stars 0))
  (falsify:expect-signals falsify:invalid-argument (falsify:rank-locations 42))
  (falsify:expect-signals falsify:invalid-argument (falsify:rank-locations '())
                          :description "no instrumented trials")
  (falsify:expect-signals falsify:invalid-argument
                          (falsify:rank-locations (falsify:result-trials (only-result (quiet-run 'lx-mid))))
                          :description "trials run outside INSTRUMENTING")
  (multiple-value-bind (trials locations) (fake-spectra)
    (declare (ignore locations))
    (falsify:expect-signals falsify:invalid-argument (falsify:rank-locations (butlast trials))
                            :description "no failing trial")
    (falsify:expect-signals falsify:invalid-argument (falsify:rank-locations trials :formula (constantly "high")))))

;;; INSTRUMENTING

(defun sample-calls ()
  (list (mapcar #'mid '(3 1 3 5 5 2) '(3 2 2 5 3 1) '(5 3 1 5 4 3))
        (mapcar #'sample-cond '(-1 0 2 3)) (mapcar #'sample-case '(1 3 9)) (sample-ecase 2)
        (mapcar #'sample-typecase (list 1 "a" 'b)) (multiple-value-list (sample-and-or nil 7))
        (multiple-value-list (sample-and-or t 7)) (sample-unless 0) (sample-unless 1)
        (sample-handler 0) (sample-handler 5) (sample-local 4) (sample-macros 1) (sample-loops '(t nil t))
        (let ((c (list 9))) (setf (sample-place c) 'x) c) (mapcar #'sample-describe (list 3 4 "s"))))

(defun reached (thunk)
  "The locations THUNK reaches, recorded as a trial would."
  (let ((falsify::*trial* (falsify::make-trial-state :instrumented t)))
    (funcall thunk)
    (falsify::coverage-locations (falsify::trial-state-coverage falsify::*trial*))))

(defun reached-descriptions (thunk)
  (mapcar (lambda (l) (subseq (falsify:location-description l) 0 (search " in " (falsify:location-description l))))
          (reached thunk)))

(falsify:deftest instrumenting-preserves (:suite localise-tests :claim "instrumented code computes what the original does")
  (let ((plain (sample-calls)))
    (falsify:instrumenting ((localise-fixture-file))
      (let ((i (falsify:current-instrumentation)))
        (falsify:expect-equal plain (sample-calls))
        (falsify:expect-equal '(mid sample-cond sample-case sample-ecase sample-typecase sample-and-or sample-unless
                                sample-handler sample-local sample-macros sample-loops (setf sample-place)
                                sample-describe sample-describe)
                              (falsify:instrumentation-definitions i))
        (falsify:expect-equal '((never-defined . "not defined in the image")) (falsify:instrumentation-skipped i))
        (falsify:expect-equal '(unknown-to-the-walker loop) (falsify:instrumentation-opaque-operators i)
                              :description "an undeclared macro and the extended LOOP are left whole")))
    (falsify:expect-equal nil (falsify:current-instrumentation))))

(falsify:deftest instrumenting-branches (:suite localise-tests :claim "each branch has a probe, and only branches taken are reached")
  (falsify:instrumenting ((localise-fixture-file))
    (falsify:expect-equal '("the body" "the then branch of the IF (< Y Z)" "the else branch of the IF (< X Y)"
                            "the body of the WHEN (< X Z)")
                          (reached-descriptions (lambda () (mid 2 1 3))))
    (falsify:expect-equal '("the body" "operand 2 of the AND, :ZERO" "clause 2 of the COND, (AND (ZEROP X) :ZERO)")
                          (reached-descriptions (lambda () (sample-cond 0))))
    (falsify:expect-equal '("the body" "the COND with no clause taken") (reached-descriptions (lambda () (sample-cond 3))))
    (falsify:expect-equal '("the body" "the CASE with no clause taken") (reached-descriptions (lambda () (sample-case 9))))
    (falsify:expect-equal '("the body" "the HANDLER-CASE clause for DIVISION-BY-ZERO")
                          (reached-descriptions (lambda () (sample-handler 0))))
    (falsify:expect-equal '("the body" "the HANDLER-CASE clause for :NO-ERROR")
                          (reached-descriptions (lambda () (sample-handler 2))))
    (falsify:expect-equal '("the body" "the UNLESS (PLUSP X), skipped") (reached-descriptions (lambda () (sample-unless 1))))
    (falsify:expect (member "the then branch of the IF (> K X)" (reached-descriptions (lambda () (sample-macros 1))) :test #'equal)
                    "inside a declared macro")
    (falsify:expect (notany (lambda (d) (search "(> X 0)" d)) (reached-descriptions (lambda () (sample-macros 1))))
                    "not inside an undeclared one")
    (falsify:expect-equal '("the body" "the then branch of the IF (ODDP X)" "the body")
                          (reached-descriptions (lambda () (sample-describe 3)))
                          :description "the primary method, then the :AROUND method, in source order")
    (let ((l (first (reached (lambda () (mid 1 2 3))))))
      (falsify:expect-equal 'mid (falsify:location-definition l))
      (falsify:expect-equal :entry (falsify:location-kind l))
      (falsify:expect-equal 14 (falsify:location-line l))
      (falsify:expect-equal "fixtures-localise.lisp" (file-namestring (falsify:location-file l)))
      (falsify:expect-equal (falsify:current-instrumentation) (falsify:location-instrumentation l)))))

(falsify:deftest instrumenting-restores (:suite localise-tests :claim "the originals come back, after a return, an error or a throw")
  ;; FDEFINITION, not #'MID: CMUCL's compiler replaces a variable bound to
  ;; #'MID with #'MID itself, which reads the replacement inside.
  (let ((mid (fdefinition 'mid))
        (methods (copy-list (closer-mop:generic-function-methods #'sample-describe)))
        (inside nil))
    (falsify:instrumenting ((localise-fixture-file) :functions '(mid sample-describe))
      (setf inside #'mid)
      (falsify:expect (not (eq mid #'mid)) "replaced inside")
      (falsify:expect-equal '(mid sample-describe sample-describe)
                            (falsify:instrumentation-definitions (falsify:current-instrumentation))
                            :description ":FUNCTIONS limits what is instrumented"))
    (falsify:expect (eq mid #'mid) "after a return")
    (falsify:expect (null (set-exclusive-or methods (closer-mop:generic-function-methods #'sample-describe)))
                    "the same method objects")
    #+lispworks
    ;; Checked against the file, not a snapshot: an earlier test's
    ;; instrumentation may already have left a stray record.
    (falsify:expect (every (lambda (record)
                             (and (pathnamep (second record))
                                  (equal (truename (second record)) (truename (localise-fixture-file)))))
                           (dspec:find-dspec-locations '(method sample-describe (integer))))
                    "LispWorks: the method's source records name only its file")
    (ignore-errors (falsify:instrumenting ((localise-fixture-file)) (error "inside")))
    (falsify:expect (eq mid #'mid) "after an error")
    (catch 'out (falsify:instrumenting ((localise-fixture-file)) (throw 'out nil)))
    (falsify:expect (eq mid #'mid) "after a throw")
    (falsify:expect-equal '() (reached (lambda () (funcall inside 1 2 3)))
                          :description "an instrumented function kept afterwards records nothing")))

(defun temporary-source (text)
  (let ((path (merge-pathnames (format nil "cl-falsify-source-~D.lisp" (random 1000000000)) (uiop:temporary-directory))))
    (with-open-file (s path :direction :output :if-exists :supersede) (write-string text s))
    path))

(falsify:deftest instrumenting-misuse (:suite localise-tests)
  (falsify:expect-signals falsify:invalid-argument (falsify:instrumenting (42) t))
  (falsify:expect-signals falsify:invalid-argument (falsify:instrumenting ((localise-fixture-file) :functions 'mid) t))
  (falsify:expect-signals falsify:instrumentation-error (falsify:instrumenting (#p"/no/such/file.lisp") t))
  (falsify:expect-signals falsify:instrumentation-error (falsify:instrumenting ("no-such-system-anywhere") t))
  (let ((read-eval (temporary-source "(in-package #:cl-falsify/tests) (defun mid (x y z) #.(+ x y z))"))
        (no-package (temporary-source "(in-package #:no-such-package-anywhere) (defun f () 1)"))
        (new-method (temporary-source "(in-package #:cl-falsify/tests) (defmethod sample-describe ((x string)) :string)"))
        (methods (copy-list (closer-mop:generic-function-methods #'sample-describe)))
        (mid #'mid))
    (unwind-protect
         (progn
           (falsify:expect (search "line 1" (handler-case (progn (falsify:instrumenting (read-eval) t) "")
                                              (falsify:instrumentation-error (c) (princ-to-string c))))
                           "#. isn't read")
           (falsify:expect-signals falsify:instrumentation-error (falsify:instrumenting (no-package) t))
           (falsify:expect-signals falsify:instrumentation-error (falsify:instrumenting ((list (localise-fixture-file) new-method)) t)
                                   :description "a method the image doesn't have")
           (falsify:expect (eq mid #'mid) "nothing left instrumented")
           (falsify:expect (null (set-exclusive-or methods (closer-mop:generic-function-methods #'sample-describe)))
                           "no method added or lost"))
      (mapc #'delete-file (list read-eval no-package new-method)))))

(falsify:deftest evaluated-positions-tables (:suite localise-tests)
  (falsify:expect-equal '(:walked t) (multiple-value-list (falsify:evaluated-positions 'if)))
  (falsify:expect-equal '((:bindings :body) t) (multiple-value-list (falsify:evaluated-positions 'let)))
  (falsify:expect-equal '(((:skip) :body) t) (multiple-value-list (falsify:evaluated-positions 'twice)))
  (falsify:expect-equal '(nil nil) (multiple-value-list (falsify:evaluated-positions 'unknown-to-the-walker)))
  (falsify:expect-signals falsify:invalid-argument (macroexpand-1 '(falsify:define-evaluated-positions when :body)))
  (falsify:expect-signals falsify:invalid-argument (macroexpand-1 '(falsify:define-evaluated-positions twice :body :form)))
  (falsify:expect-signals falsify:invalid-argument (macroexpand-1 '(falsify:define-evaluated-positions twice (:repeat :body)))))

;;; Spectra from runs, and hypotheses

(falsify:deftest trial-spectra (:suite localise-tests :claim "trials run inside INSTRUMENTING record their coverage")
  (let ((outside (only-result (quiet-run 'lx-mid))))
    (falsify:expect (notany #'falsify:trial-instrumented-p (falsify:result-trials outside)))
    (falsify:instrumenting ((localise-fixture-file) :functions '(mid))
      (let* ((r (only-result (quiet-run 'lx-mid)))
             (tarantula (falsify:rank-locations r :formula :tarantula))
             (ochiai (falsify:rank-locations r))
             (dstar (falsify:rank-locations r :formula :dstar)))
        (falsify:expect (every #'falsify:trial-instrumented-p (falsify:result-trials r)))
        (falsify:expect-equal '(:passed :passed :passed :passed :passed :failed)
                              (mapcar #'falsify:trial-status (falsify:result-trials r)))
        (falsify:expect-equal "the body of the WHEN (< X Z) in MID (fixtures-localise.lisp, line 14)"
                              (falsify:location-description (getf (first tarantula) :location)))
        (falsify:expect-equal '(5/6 5/7 5/8 1/2) (mapcar (lambda (e) (getf e :score)) (subseq tarantula 0 4))
                              :description "the published values of statements 7, 6, 4 and 1")
        (falsify:expect-equal (getf (first tarantula) :location) (getf (first ochiai) :location))
        (falsify:expect (< (abs (- (getf (first ochiai) :score) (/ (sqrt 2d0)))) 1d-15))
        (falsify:expect-equal 1 (getf (first dstar) :score))
        (falsify:expect-equal 11 (length tarantula) :description "every location of MID, reached or not")))))

(defun drawn-mid-diagnosis ()
  (falsify:make-diagnosis (falsify:last-failure 'lx-mid-drawn (quiet-run 'lx-mid-drawn :seed 3))))

(falsify:deftest location-hypotheses (:suite localise-tests :claim "top-ranked locations become testable hypotheses")
  (let ((saved nil))
    (falsify:instrumenting ((localise-fixture-file) :functions '(mid))
      (let* ((d (drawn-mid-diagnosis))
             (hs (falsify:hypothesize-locations d :top 1))
             (h (first hs)))
        (falsify:expect-equal 1 (length hs))
        (falsify:expect (search "the defect is at the body of the WHEN (< X Z) in MID" (falsify:hypothesis-statement h)))
        (falsify:expect (search "Ochiai" (falsify:hypothesis-statement h)))
        (falsify:expect-equal :untested (falsify:hypothesis-status h)
                              :description "the trials that ranked it don't count as support")
        (multiple-value-bind (consistent checked) (falsify:hypothesis-consistency h)
          (falsify:expect (and (plusp checked) (= consistent checked)) "agrees with every observation it claims"))
        (let ((x (falsify:test-hypothesis d (falsify:hypothesis-name h) :experiment (falsify:more-trials 40))))
          (falsify:expect-equal :supported (falsify:diagnosis-experiment-conclusion x))
          (falsify:expect (< (falsify:diagnosis-experiment-matches x) 40) "trials reaching it make no claim"))
        (falsify:expect-equal '() (falsify:hypothesize-locations d :top 1) :description "not stated twice")
        ;; A location some failing trial doesn't reach is refuted at once.
        (let* ((then (find "the then branch of the IF (< X Y)"
                           (falsify:instrumentation-locations (falsify:current-instrumentation))
                           :key #'falsify:location-description :test (lambda (a b) (search a b))))
               (wrong (falsify:hypothesize d :wrong "the defect is in the first branch"
                                           :predicts (falsify::coverage-rule then "a trial that doesn't reach it passes"))))
          (falsify:expect-equal :refuted (falsify:hypothesis-status wrong)))
        (falsify:expect (search "more it makes no claim about" (notebook-text d)) "the notebook counts trials with no claim")
        (setf saved d)))
    (falsify:expect-signals falsify:invalid-argument
                            (falsify:test-hypothesis saved (falsify:hypothesis-name (first (falsify:diagnosis-hypotheses saved))))
                            :description "outside the INSTRUMENTING form that found it")))

(falsify:deftest either-predictions (:suite localise-tests :claim "a FAILS-WHEN rule may make no claim about a trial")
  (let* ((d (falsify:make-diagnosis (falsify:last-failure 'lx-mid-drawn (quiet-run 'lx-mid-drawn :seed 3))))
         (h (falsify:hypothesize d :needs-y<z "it fails only when y < z"
                                 :predicts (falsify:fails-when (y z) (if (< y z) :either nil))))
         (x (falsify:test-hypothesis d :needs-y<z :experiment (falsify:more-trials 30))))
    (falsify:expect-equal :supported (falsify:hypothesis-status h))
    (multiple-value-bind (consistent checked) (falsify:hypothesis-consistency h)
      (falsify:expect (and (= consistent checked) (< checked 60)) "observations with y < z aren't checked"))
    (falsify:expect (< (falsify:diagnosis-experiment-matches x) 30))
    (falsify:expect (every (lambda (r) (member (getf r :replayed) '(:supported :inconclusive)))
                           (falsify:replay-diagnosis d)))))
