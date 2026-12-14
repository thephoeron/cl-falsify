;;;; src/diagnosis.lisp
;;;;
;;;; The diagnosis log: Zeller's scientific method as data.  A diagnosis
;;;; starts from a failing result.  Its trials are the OBSERVATIONS.  A
;;;; HYPOTHESIS states a cause and makes a PREDICTION: for any trial's
;;;; factors, whether it should fail.  It must agree with the observations
;;;; so far.  An EXPERIMENT runs the test at points chosen to test it, and
;;;; compares each outcome with the prediction.  One mismatch refutes the
;;;; hypothesis (Popper); if every trial matches, it is supported, with an
;;;; upper bound on the mismatch rate, never "proven".
;;;;
;;;; Everything is kept in order as entries, so the log prints as a lab
;;;; notebook.  It saves as plain data and loads back without evaluating
;;;; any code: a loaded log keeps each trial's predicted outcome, which is
;;;; all REPLAY-DIAGNOSIS needs, but not the prediction functions.

(in-package #:cl-falsify)

;;; Records

(defstruct (diagnosis (:constructor %make-diagnosis) (:copier nil) (:conc-name %diagnosis-))
  (test nil :read-only t)               ; the test's name
  (seed 0 :read-only t)                 ; decides the seeds of new trials
  (observations '() :read-only t)       ; plists, in trial order
  (entries '())                         ; newest first: hypotheses, experiments, notes
  (experiment-count 0))

(defstruct (hypothesis (:constructor %make-hypothesis) (:copier nil) (:conc-name %hypothesis-))
  (name nil :read-only t)
  (statement "" :read-only t)
  (prediction nil :read-only t)         ; a function of a factor alist, or NIL
  (prediction-form nil :read-only t)    ; a printed form, or NIL
  (refines nil :read-only t)            ; the name of the hypothesis it refines, or NIL
  (basis :factors :read-only t)         ; :FACTORS, or the LOCATION a coverage prediction is about
  (consistent 0 :read-only t)           ; observations its prediction agrees with
  (checked 0 :read-only t)              ; observations it was checked against
  (contradiction nil :read-only t)      ; the first observation it disagrees with, or NIL
  (experiments '()))                    ; newest first

(defstruct (diagnosis-experiment (:constructor %make-diagnosis-experiment) (:copier nil)
                                 (:conc-name %dx-))
  (number 0 :read-only t)
  (hypothesis nil :read-only t)         ; its name
  (description "" :read-only t)
  (trials '() :read-only t)             ; plists, in run order
  (confidence 95/100 :read-only t))

(defstruct (failure-rule (:constructor %make-failure-rule) (:copier nil))
  (function nil :read-only t)
  (form nil :read-only t)
  (basis :factors :read-only t))        ; :FACTORS, or a LOCATION: the function gets the trial's coverage

(defstruct (plan (:constructor %make-plan) (:copier nil))
  (kind nil :read-only t)               ; :VARY, :POINTS or :TRIALS
  (factor nil :read-only t)
  (data nil :read-only t)               ; levels, points, or a trial count
  (range nil :read-only t))             ; for VARY with :FROM: (from to below by)

(defmethod print-object ((d diagnosis) stream)
  (print-unreadable-object (d stream :type t)
    (let ((n (count-if #'hypothesis-p (%diagnosis-entries d))))
      (format stream "~S: ~D observation~:P, ~D hypothes~:[es~;is~]"
              (%diagnosis-test d) (length (%diagnosis-observations d)) n (= n 1)))))

(defmethod print-object ((h hypothesis) stream)
  (print-unreadable-object (h stream :type t)
    (format stream "~S ~S" (%hypothesis-name h) (hypothesis-status h))))

(defmethod print-object ((x diagnosis-experiment) stream)
  (print-unreadable-object (x stream :type t)
    (format stream "~D of ~S: ~S" (%dx-number x) (%dx-hypothesis x) (diagnosis-experiment-conclusion x))))

;;; Readers.  Lists are copied out.

(defun diagnosis-test (d) (%diagnosis-test d))
(defun diagnosis-seed (d) (%diagnosis-seed d))
(defun diagnosis-observations (d) (mapcar #'copy-tree (%diagnosis-observations d)))
(defun diagnosis-hypotheses (d)
  "D's hypotheses, in the order stated."
  (reverse (remove-if-not #'hypothesis-p (%diagnosis-entries d))))

(defun find-hypothesis (d name &optional (errorp t))
  (or (find name (remove-if-not #'hypothesis-p (%diagnosis-entries d)) :key #'%hypothesis-name)
      (and errorp
           (error 'invalid-argument :operator 'find-hypothesis :name 'name :value name
                                    :expected "the name of a hypothesis in the diagnosis"))))

(defun hypothesis-name (h) (%hypothesis-name h))
(defun hypothesis-statement (h) (%hypothesis-statement h))
(defun hypothesis-prediction (h) (%hypothesis-prediction h))
(defun hypothesis-prediction-form (h) (%hypothesis-prediction-form h))
(defun hypothesis-refines (h) (%hypothesis-refines h))
(defun hypothesis-experiments (h) (reverse (%hypothesis-experiments h)))
(defun hypothesis-consistency (h)
  "How many earlier observations the prediction agrees with, and how many it
was checked against."
  (values (%hypothesis-consistent h) (%hypothesis-checked h)))

(defun hypothesis-status (h)
  ":UNTESTED, :SUPPORTED or :REFUTED.  Refuted if the prediction disagrees
with an earlier observation or any experiment's trial; supported if an
experiment ran and every trial matched."
  (let ((conclusions (mapcar #'diagnosis-experiment-conclusion (%hypothesis-experiments h))))
    (cond ((or (%hypothesis-contradiction h) (member :refuted conclusions)) :refuted)
          ((member :supported conclusions) :supported)
          (t :untested))))

(defun diagnosis-experiment-number (x) (%dx-number x))
(defun diagnosis-experiment-hypothesis (x) (%dx-hypothesis x))
(defun diagnosis-experiment-description (x) (%dx-description x))
(defun diagnosis-experiment-trials (x) (mapcar #'copy-tree (%dx-trials x)))
(defun diagnosis-experiment-matches (x) (count-if (lambda (tr) (getf tr :matched)) (ran-trials x)))
(defun diagnosis-experiment-mismatches (x) (count-if-not (lambda (tr) (getf tr :matched)) (ran-trials x)))

(defun ran-trials (x)
  "The trials of X that ran and that the prediction made a claim about."
  (remove-if (lambda (tr) (or (eq (getf tr :outcome) :skipped) (eq (getf tr :predicted) :either)))
             (%dx-trials x)))

(defun unclaimed-trials (x)
  (count-if (lambda (tr) (and (not (eq (getf tr :outcome) :skipped)) (eq (getf tr :predicted) :either)))
            (%dx-trials x)))

(defun diagnosis-experiment-conclusion (x)
  ":REFUTED if a trial's outcome differed from the prediction, :SUPPORTED if
every trial that ran matched, :INCONCLUSIVE if none ran."
  (cond ((null (ran-trials x)) :inconclusive)
        ((plusp (diagnosis-experiment-mismatches x)) :refuted)
        (t :supported)))

(defun diagnosis-experiment-bound (x)
  "For a supported experiment, the exact upper bound on the rate at which
the prediction fails, at the experiment's confidence; otherwise NIL."
  (when (eq (diagnosis-experiment-conclusion x) :supported)
    (binomial-upper-bound 0 (length (ran-trials x)) :confidence (%dx-confidence x))))

(defun diagnosis-experiment-counterexample (x)
  "The first trial whose outcome differed from the prediction, or NIL."
  (copy-tree (find-if-not (lambda (tr) (getf tr :matched)) (ran-trials x))))

;;; Starting a diagnosis

(defun failing-status-p (status) (member status +failure-statuses+))

(defun observation-from-trial (tr)
  (list :index (%trial-index tr) :seed (%trial-seed tr) :status (%trial-status tr)
        :factors (copy-alist (%trial-factors tr))
        :restored (and (%trial-restored tr) t)
        :instrumented (and (%trial-instrumented tr) t) :coverage (copy-list (%trial-coverage tr))
        :failure (and (failing-status-p (%trial-status tr)) (plain-string (trial-failure-text tr)))))

(defun trial-failure-text (tr)
  (case (%trial-status tr)
    (:failed (let ((p (find-if-not #'%prediction-passed (%trial-predictions tr))))
               (if p (describe-prediction p) "a prediction failed")))
    (t (if (%trial-condition tr) (display-condition (%trial-condition tr)) (string-downcase (%trial-status tr))))))

(defun last-failure (name &optional (report *last-report*))
  "The result of the test NAME in REPORT (by default the last run's), if its
verdict is :FALSIFIED or :FLAKY; otherwise NIL."
  (let ((r (and report (find name (%report-results report) :key #'%result-name))))
    (and r (member (result-verdict r) '(:falsified :flaky)) r)))

(defun make-diagnosis (result &key seed)
  "A new diagnosis of RESULT (a RESULT with at least one trial).  Every trial
of RESULT becomes an observation.  SEED (by default RESULT's own seed)
decides the seeds of the new trials its experiments run."
  (check-argument 'make-diagnosis 'result result 'result "a result")
  (check-argument 'make-diagnosis :seed seed '(or null integer) "an integer or NIL")
  (unless (%result-trials result)
    (error 'invalid-argument :operator 'make-diagnosis :name 'result :value result
                             :expected "a result with trials to observe"))
  (unless (find-test (%result-name result) nil)
    (error 'invalid-argument :operator 'make-diagnosis :name 'result :value result
                             :expected "the result of a test that is still defined"))
  (%make-diagnosis :test (%result-name result)
                   :seed (or seed (%result-seed result) 0)
                   :observations (in-package-of (%result-name result)
                                                (lambda ()
                                                  (mapcar #'observation-from-trial
                                                          (remove :skipped (%result-trials result)
                                                                  :key #'%trial-status))))))

(defmacro with-diagnosis ((var result-form &key seed) &body body)
  "Bind VAR to (MAKE-DIAGNOSIS RESULT-FORM :SEED SEED), run BODY, and return
the diagnosis."
  `(let ((,var (make-diagnosis ,result-form :seed ,seed)))
     ,@body
     ,var))

;;; Hypotheses

(defmacro fails-when ((&rest factors) &body body)
  "A prediction rule: a function of a trial's factor alist that binds each
of FACTORS to its value and returns true where BODY predicts a failure.
The form is kept for the notebook.  A factor the trial doesn't have signals
INVALID-ARGUMENT when the rule is applied."
  (dolist (f factors)
    (check-argument 'fails-when 'factor f '(satisfies definable-name-p) "a factor name"))
  (let ((alist (gensym "FACTORS")))
    `(%make-failure-rule
      :function (lambda (,alist)
                  (let ,(loop for f in factors
                              collect `(,f (rule-factor ,alist ',f)))
                    (declare (ignorable ,@factors))
                    ,@body))
      :form ',`(fails-when ,factors ,@body))))

(defun rule-factor (alist name)
  (let ((entry (assoc name alist)))
    (unless entry
      (error 'invalid-argument :operator 'fails-when :name 'factor :value name
                               :expected (format nil "a factor of the trial, one of ~{~S~^, ~}"
                                                 (mapcar #'car alist))))
    (cdr entry)))

(defun form-text (form)
  "FORM printed in full on one line, for the notebook: pretty, so QUOTE
prints as ', with line breaks and the indentation after them turned into
single spaces outside strings.  A form that can't be printed gives
SAFE-PRINT's text."
  (let ((text (handler-case (let ((*print-length* nil) (*print-level* nil) (*print-circle* t)
                                  (*print-readably* nil) (*print-pretty* t) (*print-lines* nil)
                                  (*print-right-margin* most-positive-fixnum))
                              (prin1-to-string form))
                (serious-condition () (return-from form-text (safe-print form))))))
    (with-output-to-string (out)
      (let ((in-string nil) (escaped nil) (space nil))
        (loop for c across text
              do (cond (in-string
                        (write-char c out)
                        (cond (escaped (setf escaped nil))
                              ((char= c #\\) (setf escaped t))
                              ((char= c #\") (setf in-string nil))))
                       ((member c '(#\Space #\Newline #\Tab)) (setf space t))
                       (t (when space (write-char #\Space out) (setf space nil))
                          (when (char= c #\") (setf in-string t))
                          (write-char c out))))))))

(defun prediction-function (predicts)
  (if (failure-rule-p predicts) (failure-rule-function predicts) predicts))

(defun predicted-outcome (function basis factors coverage)
  "What FUNCTION predicts for a trial: T (it fails), NIL (it passes) or
:EITHER (no claim).  A coverage prediction (BASIS a location) gets the
trial's coverage, any other its factors."
  (let ((v (funcall function (if (eq basis :factors) factors coverage))))
    (if (eq v :either) :either (and v t))))

(defun observation-checkable-p (o basis)
  "Whether a prediction on BASIS can be checked against the observation O:
restored factors are printed strings, and only instrumented trials have
coverage."
  (and (not (getf o :restored))
       (or (eq basis :factors) (getf o :instrumented))))

(defun add-entry (d entry)
  (push entry (%diagnosis-entries d))
  entry)

(defun hypothesize (d name statement &key predicts refines)
  "State the hypothesis NAME in the diagnosis D: STATEMENT says what causes
the failure.  PREDICTS, a FAILS-WHEN rule or a function of a trial's factor
alist, returns true for the trials it says should fail, false for those
that should pass, and :EITHER for those it makes no claim about.  REFINES names an
earlier hypothesis this one narrows.  The prediction is checked at once
against every observation (Zeller: a hypothesis must agree with all earlier
observations); one that disagrees is refuted from the start.  Returns the
hypothesis."
  (check-argument 'hypothesize 'diagnosis d 'diagnosis "a diagnosis")
  (check-argument 'hypothesize 'name name '(and symbol (not null)) "a non-NIL symbol")
  (check-argument 'hypothesize 'statement statement 'string "a string")
  (check-argument 'hypothesize :predicts predicts '(or null function failure-rule)
                  "a FAILS-WHEN rule, a function, or NIL")
  (when (find-hypothesis d name nil)
    (error 'invalid-argument :operator 'hypothesize :name 'name :value name
                             :expected "a name not yet used in this diagnosis (refine with a new name)"))
  (when refines (find-hypothesis d refines))
  (let ((checked 0) (consistent 0) (contradiction nil)
        (basis (if (failure-rule-p predicts) (failure-rule-basis predicts) :factors)))
    (when predicts
      (dolist (o (%diagnosis-observations d))
        (when (observation-checkable-p o basis)
          (let ((predicted (predicted-outcome (prediction-function predicts) basis
                                              (getf o :factors) (getf o :coverage))))
            (unless (eq predicted :either)
              (incf checked)
              (if (eq predicted (and (failing-status-p (getf o :status)) t))
                  (incf consistent)
                  (unless contradiction (setf contradiction (copy-tree o)))))))))
    (add-entry d (%make-hypothesis :name name :statement (plain-string statement)
                                   :prediction (and predicts (prediction-function predicts))
                                   :prediction-form (and (failure-rule-p predicts)
                                                         (let ((form (failure-rule-form predicts)))
                                                           ;; A rule made inside cl-falsify may describe itself in words.
                                                           (plain-string
                                                            (if (stringp form)
                                                                form
                                                                (in-package-of (%diagnosis-test d)
                                                                               (lambda () (form-text form)))))))
                                   :refines refines :basis basis :consistent consistent :checked checked
                                   :contradiction contradiction))))

(defun note (d text)
  "Add the free-form note TEXT to the diagnosis D.  Returns TEXT."
  (check-argument 'note 'diagnosis d 'diagnosis "a diagnosis")
  (check-argument 'note 'text text 'string "a string")
  (add-entry d (list :note (plain-string text)))
  text)

;;; Experiments

(defun vary (factor &key levels (from nil fromp) to (by 1) below)
  "An experiment that varies FACTOR, one of the experiment's design factors,
over LEVELS, or from FROM to TO (or below BELOW) by BY, keeping the other
factors and the seed of the diagnosis's first failing trial: one change at
a time."
  (check-argument 'vary 'factor factor '(satisfies definable-name-p) "a factor name")
  (when (and levels fromp)
    (error 'invalid-argument :operator 'vary :name :levels :value levels
                             :expected "either :LEVELS or :FROM, not both"))
  (let ((levels (cond (levels
                       (check-argument 'vary :levels levels '(and cons (satisfies alexandria:proper-list-p))
                                       "a non-empty list")
                       (copy-list levels))
                      (fromp
                       (check-argument 'vary :from from 'real "a real")
                       (check-argument 'vary :by by '(and real (satisfies plusp)) "a positive real")
                       (unless (or (realp to) (realp below))
                         (error 'invalid-argument :operator 'vary :name :to :value to
                                                  :expected "a real, or :BELOW a real"))
                       (let ((low from) (high to) (step by) (limit below))
                         (if high
                             (loop for x from low to high by step collect x)
                             (loop for x from low below limit by step collect x))))
                      (t (error 'invalid-argument :operator 'vary :name :levels :value nil
                                                  :expected ":LEVELS or :FROM")))))
    (unless levels
      (error 'invalid-argument :operator 'vary :name :to :value to :expected "a range with at least one level"))
    (%make-plan :kind :vary :factor factor :data levels :range (and fromp (list from to below by)))))

(defun plan-text (plan)
  "What PLAN does, in words, printed in the current package."
  (ecase (plan-kind plan)
    (:vary (if (plan-range plan)
               (destructuring-bind (from to below by) (plan-range plan)
                 (format nil "vary ~A from ~A ~:[below ~A~;to ~:*~A~*~] by ~A"
                         (safe-print (plan-factor plan)) (safe-print from) to below (safe-print by)))
               (format nil "vary ~A over ~A" (safe-print (plan-factor plan)) (form-text (plan-data plan)))))
    (:points (format nil "at ~D chosen point~:P" (length (plan-data plan))))
    (:trials (format nil "~D new trial~:P" (plan-data plan)))))

(defun in-package-of (name thunk)
  "Call THUNK with *PACKAGE* bound to NAME's home package (or KEYWORD), so
forms print as the test's own code reads."
  (let ((*package* (or (and (symbolp name) (symbol-package name)) (find-package '#:keyword))))
    (funcall thunk)))

(defun at-points (points)
  "An experiment at the given POINTS: alists of design factors, each merged
over the first failing trial's factors, with its seed."
  (unless (and (consp points) (alexandria:proper-list-p points)
               (every (lambda (p) (and (alexandria:proper-list-p p) (every #'consp p))) points))
    (error 'invalid-argument :operator 'at-points :name 'points :value points
                             :expected "a non-empty list of alists"))
  (%make-plan :kind :points :data (mapcar #'copy-alist points)))

(defun more-trials (n)
  "An experiment of N new trials with fresh seeds (derived from the
diagnosis's seed), at the first failing trial's design point for an
experiment.  New seeds give new draws for factors drawn with WITH-FACTORS."
  (check-argument 'more-trials 'n n '(integer 1) "a positive integer")
  (%make-plan :kind :trials :data n))

(defun base-observation (d)
  (or (find-if (lambda (o) (failing-status-p (getf o :status))) (%diagnosis-observations d))
      (first (%diagnosis-observations d))))

(defun design-factor-names (test)
  (let ((e (%test-experiment test)))
    (and e (mapcar #'car (experiment-factors e)))))

(defun base-point (d test)
  "The design factors of the first failing observation, in design order."
  (let ((o (base-observation d)))
    (loop for name in (design-factor-names test)
          for entry = (assoc name (getf o :factors))
          unless entry
            do (error 'invalid-argument :operator 'test-hypothesis :name 'diagnosis :value d
                                        :expected "observations with real factor values (not read back from a log)")
          collect (cons name (cdr entry)))))

(defun plan-trials (d test plan number)
  "The (index seed point) lists PLAN calls for."
  (let ((base (base-point d test))
        (seed (getf (base-observation d) :seed))
        (designed (design-factor-names test)))
    (ecase (plan-kind plan)
      (:vary
       (unless (member (plan-factor plan) designed)
         (error 'invalid-argument :operator 'vary :name 'factor :value (plan-factor plan)
                                  :expected (if designed
                                                (format nil "a design factor of ~S, one of ~{~S~^, ~} (explore drawn factors with MORE-TRIALS)"
                                                        (%test-name test) designed)
                                                (format nil "a design factor, but ~S isn't an experiment (use MORE-TRIALS)"
                                                        (%test-name test)))))
       (loop for level in (plan-data plan) for i from 0
             collect (list i seed (mapcar (lambda (f) (if (eq (car f) (plan-factor plan)) (cons (car f) level) f))
                                          base))))
      (:points
       (loop for p in (plan-data plan) for i from 0
             do (dolist (f p)
                  (unless (member (car f) designed)
                    (error 'invalid-argument :operator 'at-points :name 'factor :value (car f)
                                             :expected (format nil "a design factor of ~S" (%test-name test)))))
             collect (list i seed (mapcar (lambda (f) (or (assoc (car f) p) f)) base))))
      (:trials
       (let ((experiment-seed (derive-trial-seed (%diagnosis-seed d) (+ 1000000 number))))
         (loop for i from 0 below (plan-data plan)
               collect (list i (derive-trial-seed experiment-seed i) base)))))))

(defun run-plans (test plans)
  "Run TEST's trials at PLANS, quietly, without replays, leaving
*LAST-REPORT* as it was.  Returns the trials."
  (let ((*last-report* *last-report*))
    (%result-trials (first (%report-results
                            (call-with-run (%test-name test) (list (cons test plans))
                                           :stream nil :print nil :replay nil))))))

(defun test-hypothesis (d name &key (experiment (more-trials 50)) (confidence *confidence*))
  "Test the hypothesis NAME of the diagnosis D with EXPERIMENT (made by VARY,
AT-POINTS or MORE-TRIALS; by default 50 new trials).  Each trial's outcome
(failed, errored or exited counts as a failure) is compared with what the
hypothesis predicts from its factors.  Returns the DIAGNOSIS-EXPERIMENT,
whose conclusion is :REFUTED at the first mismatch, :SUPPORTED if all
match (with a bound on the mismatch rate at CONFIDENCE), or :INCONCLUSIVE."
  (check-argument 'test-hypothesis 'diagnosis d 'diagnosis "a diagnosis")
  (check-argument 'test-hypothesis :experiment experiment 'plan "an experiment from VARY, AT-POINTS or MORE-TRIALS")
  (check-confidence 'test-hypothesis confidence)
  (let* ((h (find-hypothesis d name))
         (prediction (or (%hypothesis-prediction h)
                         (error 'invalid-argument :operator 'test-hypothesis :name 'name :value name
                                                  :expected "a hypothesis with a prediction (one loaded from a file has none: state it again)")))
         (basis (%hypothesis-basis h))
         (test (find-test (%diagnosis-test d)))
         (number (progn
                   (unless (or (eq basis :factors)
                               (%instrumentation-active (%location-instrumentation basis)))
                     (error 'invalid-argument :operator 'test-hypothesis :name 'name :value name
                                              :expected "a coverage hypothesis tested inside the INSTRUMENTING form that found its location"))
                   (incf (%diagnosis-experiment-count d))))
         (plans (plan-trials d test experiment number))
         (trials (run-plans test plans))
         (records
           (loop for tr in trials
                 for plan = (find (%trial-index tr) plans :key #'first)
                 collect (let* ((status (%trial-status tr))
                                (factors (%trial-factors tr))
                                (predicted (if (or (eq basis :factors) (%trial-instrumented tr))
                                               (predicted-outcome prediction basis factors (%trial-coverage tr))
                                               (invariant nil :trial (%trial-index tr) :instrumented nil))))
                           (list :index (%trial-index tr) :seed (%trial-seed tr)
                                 :point (copy-alist (third plan)) :factors (copy-alist factors)
                                 :outcome status :predicted predicted
                                 :matched (or (eq status :skipped) (eq predicted :either)
                                              (eq predicted (and (failing-status-p status) t)))))))
         (x (%make-diagnosis-experiment :number number :hypothesis name
                                        :description (plain-string
                                                      (in-package-of (%diagnosis-test d)
                                                                     (lambda () (plan-text experiment))))
                                        :trials records :confidence confidence)))
    (push x (%hypothesis-experiments h))
    (add-entry d x)
    x))

(defun diagnosis-conclusion (d)
  "The names of D's supported hypotheses that no other supported hypothesis
refines: the most specific explanations the evidence supports so far."
  (let ((supported (remove-if-not (lambda (h) (eq (hypothesis-status h) :supported)) (diagnosis-hypotheses d))))
    (mapcar #'%hypothesis-name
            (remove-if (lambda (h) (find (%hypothesis-name h) supported :key #'%hypothesis-refines))
                       supported))))

;;; The lab notebook

(defun print-diagnosis (d &optional (stream *standard-output*))
  "Print D as a lab notebook: the observations, then each hypothesis,
experiment and note in the order they were made, and the conclusion.
Returns D."
  (check-argument 'print-diagnosis 'diagnosis d 'diagnosis "a diagnosis")
  (let* ((obs (%diagnosis-observations d))
         (failing (remove-if-not (lambda (o) (failing-status-p (getf o :status))) obs))
         (first-failing (first failing))
         (numbers '())
         (n 0))
    (format stream "~&Diagnosis of ~A (seed ~D)~%" (safe-print (%diagnosis-test d)) (%diagnosis-seed d))
    (format stream "Observations: ~D trial~:P, ~D failed~%" (length obs) (length failing))
    (when first-failing
      (format stream "  first failure: trial ~D, seed ~D~@[, with ~A~]~%    ~A~%"
              (getf first-failing :index) (getf first-failing :seed)
              (and (getf first-failing :factors) (describe-factors (getf first-failing :factors)))
              (getf first-failing :failure)))
    (dolist (e (reverse (%diagnosis-entries d)))
      (cond
        ((hypothesis-p e)
         (push (cons (%hypothesis-name e) (incf n)) numbers)
         (format stream "~D. Hypothesis ~A~@[ (refines ~D)~]: ~A~%" n (safe-print (%hypothesis-name e))
                 (and (%hypothesis-refines e) (cdr (assoc (%hypothesis-refines e) numbers)))
                 (%hypothesis-statement e))
         (cond ((%hypothesis-prediction-form e)
                (format stream "   Prediction: ~A~%" (%hypothesis-prediction-form e)))
               ((%hypothesis-prediction e)
                (format stream "   Prediction: a function of the factors~%"))
               (t (format stream "   No prediction yet~%")))
         (when (plusp (%hypothesis-checked e))
           (if (%hypothesis-contradiction e)
               (let ((c (%hypothesis-contradiction e)))
                 (format stream "   Contradicted by observed trial ~D~@[ (~A)~], which ~:[passed~;failed~]: refuted~%"
                         (getf c :index) (and (getf c :factors) (describe-factors (getf c :factors)))
                         (failing-status-p (getf c :status))))
               (format stream "   Agrees with ~[no observations~;the one observation~:;all ~:*~D observations~]~%"
                       (%hypothesis-checked e)))))
        ((diagnosis-experiment-p e)
         (let ((ran (length (ran-trials e)))
               (k (cdr (assoc (%dx-hypothesis e) numbers))))
           (format stream "   Experiment ~D on hypothesis ~D: ~A: ~D trial~:P~[~:;, and ~:*~D more it makes no claim about~]~%"
                   (%dx-number e) k (%dx-description e) ran (unclaimed-trials e))
           (ecase (diagnosis-experiment-conclusion e)
             (:supported
              (format stream "     prediction held in all ~D; it fails at most ~A of the time (~A bound): supported~%"
                      ran (percent (diagnosis-experiment-bound e)) (percent (%dx-confidence e))))
             (:refuted
              (let ((c (diagnosis-experiment-counterexample e)))
                (format stream "     prediction held in ~D of ~D; first mismatch in trial ~D~@[ (~A)~]: predicted to ~:[pass~;fail~], ~(~A~): refuted~%"
                        (diagnosis-experiment-matches e) ran (getf c :index)
                        (and (getf c :factors) (describe-factors (getf c :factors)))
                        (getf c :predicted) (getf c :outcome))))
             (:inconclusive (format stream "     no trial ran: inconclusive~%")))))
        (t (format stream "   Note: ~A~%" (second e)))))
    (let ((conclusion (diagnosis-conclusion d)))
      (format stream "Conclusion: ~:[nothing supported yet~;~:*~{~A~^, ~} supported~]~%"
              (mapcar (lambda (name) (format nil "~A (~D)" (safe-print name) (cdr (assoc name numbers))))
                      conclusion))))
  d)

;;; As data, saved and loaded

(defun readable-value (x)
  "X if it prints readably under standard syntax; otherwise (:UNREADABLE string)."
  ;; *READ-EVAL* false: otherwise SBCL prints some objects "readably" as
  ;; #.(...), which LOAD-DIAGNOSIS, reading with *READ-EVAL* false, refuses.
  (handler-case (progn (with-standard-io-syntax
                         (let ((*print-readably* t) (*read-eval* nil)) (prin1-to-string x)))
                       (if (stringp x) (plain-string x) x))
    (serious-condition () (list :unreadable (plain-string (safe-print x))))))

(defun readable-alist (alist)
  (mapcar (lambda (f) (cons (readable-value (car f)) (readable-value (cdr f)))) alist))

(defun readable-trial (tr)
  (list :index (getf tr :index) :seed (getf tr :seed) :status (or (getf tr :status) (getf tr :outcome))
        :point (readable-alist (getf tr :point))
        :factors (readable-alist (getf tr :factors))
        :predicted (getf tr :predicted) :matched (getf tr :matched)
        :failure (getf tr :failure) :restored (getf tr :restored)))

(defun diagnosis-sexp (d)
  "D as data that prints readably under standard syntax: symbols (factor
names, the test's name), numbers, strings and keywords, with any value
that can't be printed readably given as (:UNREADABLE string).  Prediction
functions aren't included; each trial's predicted outcome is."
  (list :diagnosis 1
        :test (%diagnosis-test d)
        :seed (%diagnosis-seed d)
        :experiment-count (%diagnosis-experiment-count d)
        :observations (mapcar (lambda (o) (let ((r (readable-trial o)))
                                            (remf r :point) (remf r :predicted) (remf r :matched) r))
                              (%diagnosis-observations d))
        :entries
        (mapcar (lambda (e)
                  (cond ((hypothesis-p e)
                         (list :hypothesis (%hypothesis-name e) :statement (%hypothesis-statement e)
                               :prediction-form (%hypothesis-prediction-form e)
                               :refines (%hypothesis-refines e)
                               :consistent (%hypothesis-consistent e) :checked (%hypothesis-checked e)
                               :contradiction (and (%hypothesis-contradiction e)
                                                   (readable-trial (%hypothesis-contradiction e)))))
                        ((diagnosis-experiment-p e)
                         (list :experiment (%dx-number e) :hypothesis (%dx-hypothesis e)
                               :description (%dx-description e)
                               :confidence (%dx-confidence e)
                               :trials (mapcar (lambda (tr)
                                                 (let ((r (readable-trial tr)))
                                                   (setf (getf r :outcome) (getf r :status))
                                                   (remf r :status) (remf r :failure) (remf r :restored)
                                                   r))
                                               (%dx-trials e))))
                        (t (list :note (second e)))))
                (reverse (%diagnosis-entries d)))))

(defun save-diagnosis (d path)
  "Write D to the file PATH as DIAGNOSIS-SEXP's data.  Returns PATH."
  (check-argument 'save-diagnosis 'diagnosis d 'diagnosis "a diagnosis")
  (check-argument 'save-diagnosis 'path path '(or string pathname) "a pathname designator")
  (let ((data (diagnosis-sexp d)))
    (with-open-file (s path :direction :output :if-exists :supersede :if-does-not-exist :create
                            :element-type 'character :external-format uiop:*utf-8-external-format*)
      (with-standard-io-syntax
        (let ((*print-readably* t) (*read-eval* nil))
          (prin1 data s)
          (terpri s)))))
  path)

(defun diagnosis-from-sexp (data)
  (unless (and (consp data) (eq (first data) :diagnosis) (eql (second data) 1)
               (evenp (length (cddr data))))
    (error 'invalid-argument :operator 'load-diagnosis :name 'data :value data
                             :expected "a diagnosis saved by cl-falsify"))
  (let* ((plist (cddr data))
         (d (%make-diagnosis :test (getf plist :test) :seed (getf plist :seed)
                             :observations (getf plist :observations)
                             :experiment-count (or (getf plist :experiment-count) 0))))
    (dolist (e (getf plist :entries))
      (ecase (first e)
        (:hypothesis
         (add-entry d (%make-hypothesis :name (getf e :hypothesis) :statement (getf e :statement)
                                        :prediction-form (getf e :prediction-form) :refines (getf e :refines)
                                        :consistent (getf e :consistent) :checked (getf e :checked)
                                        :contradiction (getf e :contradiction))))
        (:experiment
         (let ((x (%make-diagnosis-experiment :number (getf e :experiment) :hypothesis (getf e :hypothesis)
                                              :description (getf e :description)
                                              :confidence (getf e :confidence)
                                              :trials (getf e :trials))))
           (push x (%hypothesis-experiments (find-hypothesis d (getf e :hypothesis))))
           (add-entry d x)))
        (:note (add-entry d e))))
    d))

(defun load-diagnosis (path)
  "Read a diagnosis saved by SAVE-DIAGNOSIS.  It is read with standard
syntax and *READ-EVAL* false, so loading runs no code; the packages of its
symbols must exist.  Its hypotheses have no prediction functions, but
REPLAY-DIAGNOSIS works on it."
  (check-argument 'load-diagnosis 'path path '(or string pathname) "a pathname designator")
  (let ((data (handler-case
                  (with-open-file (s path :element-type 'character :external-format uiop:*utf-8-external-format*)
                    (with-standard-io-syntax
                      (let ((*read-eval* nil)) (read s))))
                (file-error (c) (error 'invalid-argument :operator 'load-diagnosis :name 'path :value path
                                                         :expected (format nil "a readable file (~A)" (safe-condition-text c))))
                (end-of-file () (error 'invalid-argument :operator 'load-diagnosis :name 'path :value path
                                                         :expected "a complete diagnosis file"))
                ;; ERROR, not READER-ERROR: for a missing package CCL and ECL
                ;; signal errors that aren't READER-ERRORs.
                (error (c) (error 'invalid-argument :operator 'load-diagnosis :name 'path :value path
                                                    :expected (format nil "a file whose packages exist (~A)" (safe-condition-text c)))))))
    (handler-case (diagnosis-from-sexp data)
      (invalid-argument (c) (error c))
      (error () (error 'invalid-argument :operator 'load-diagnosis :name 'path :value path
                                         :expected "a diagnosis saved by cl-falsify")))))

(defun replay-diagnosis (d)
  "Run every experiment of D again, trial by trial, with the same seeds and
points, and compare each new outcome with the recorded prediction.  Returns
one plist per experiment: (:EXPERIMENT n :HYPOTHESIS name :CONCLUSION was
:REPLAYED now :SAME-OUTCOMES flag).  A trial whose point couldn't be saved
readably is skipped, and the experiment's replay is :INCONCLUSIVE if none
can run."
  (check-argument 'replay-diagnosis 'diagnosis d 'diagnosis "a diagnosis")
  (let ((test (find-test (%diagnosis-test d) nil)))
    (unless test
      (error 'invalid-argument :operator 'replay-diagnosis :name 'diagnosis :value d
                               :expected "a diagnosis of a test that is defined"))
    (loop for x in (reverse (remove-if-not #'diagnosis-experiment-p (%diagnosis-entries d)))
          collect
          (let* ((runnable (remove-if (lambda (tr) (or (eq (getf tr :outcome) :skipped)
                                                       (find :unreadable (alexandria:flatten (getf tr :point)))))
                                      (%dx-trials x)))
                 ;; One at a time, so each new trial lines up with the record it replays.
                 (trials (loop for tr in runnable
                               collect (first (run-plans test (list (list (getf tr :index) (getf tr :seed)
                                                                          (getf tr :point)))))))
                 (records (loop for old in runnable
                                for new in trials
                                when (and new (not (eq (%trial-status new) :skipped))
                                          (not (eq (getf old :predicted) :either)))
                                  collect (list :outcome (%trial-status new) :was (getf old :outcome)
                                                :matched (eq (getf old :predicted)
                                                             (and (failing-status-p (%trial-status new)) t)))))
                 (replayed (cond ((null records) :inconclusive)
                                 ((every (lambda (r) (getf r :matched)) records) :supported)
                                 (t :refuted))))
            (list :experiment (%dx-number x) :hypothesis (%dx-hypothesis x)
                  :conclusion (diagnosis-experiment-conclusion x) :replayed replayed
                  :same-outcomes (every (lambda (r) (eq (getf r :outcome) (getf r :was))) records))))))
