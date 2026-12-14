;;;; src/report.lisp
;;;;
;;;; Printing reports, and reports as plain data.  Printing user objects
;;;; can itself fail (a broken PRINT-OBJECT method), so every user value is
;;;; printed with a limit on length and depth, and a failure to print is
;;;; shown instead of stopping the report.

(in-package #:cl-falsify)

(defun safe-print (object)
  "A one-line printed representation of OBJECT, never signalling."
  ;; Pretty printing, so QUOTE prints as ', with a margin wide enough to
  ;; keep it on one line.
  (handler-case (let ((*print-length* 10) (*print-level* 4) (*print-lines* nil)
                      (*print-circle* t) (*print-readably* nil) (*print-pretty* t)
                      (*print-right-margin* most-positive-fixnum)
                      ;; Clasp leaves its circle-detection state set when a
                      ;; PRINT-OBJECT method signals with *PRINT-CIRCLE* true,
                      ;; and then prints some objects as nothing.  Binding it
                      ;; here keeps that state inside this call.
                      #+clasp (core::*circle-counter* nil))
                  (substitute #\Space #\Newline (prin1-to-string object)))
    (serious-condition (c)
      (format nil "#<unprintable ~A: ~A>" (ignore-errors (type-of object))
              (ignore-errors (type-of c))))))

(defun safe-condition-text (condition)
  (if (stringp condition)
      condition
      (safe-condition-text-1 condition)))

(defun condition-report-string (condition)
  "CONDITION's report.  For a plain SIMPLE-ERROR, SIMPLE-WARNING or
SIMPLE-CONDITION, its format control and arguments, which is what the
standard says its report is: CMUCL adds an \"Error in function\" prefix."
  (if (member (type-of condition) '(simple-error simple-warning simple-condition))
      (apply #'format nil (simple-condition-format-control condition)
             (simple-condition-format-arguments condition))
      (princ-to-string condition)))

(defun safe-condition-text-1 (condition)
  (handler-case (let ((*print-length* 10) (*print-level* 4)
                      #+clasp (core::*circle-counter* nil)) ; see SAFE-PRINT
                  (substitute #\Space #\Newline (condition-report-string condition)))
    (serious-condition (c)
      (format nil "#<condition whose report signalled ~A>" (ignore-errors (type-of c))))))

(defun describe-prediction (p)
  "One line saying what P expected and what happened."
  (let ((actual (%prediction-actual p))
        (expected (%prediction-expected p)))
    (ecase (%prediction-kind p)
      (:expect
       (if actual
           (format nil "~A, with arguments ~A" (safe-print (%prediction-form p))
                   (format nil "~{~A~^ ~}" (mapcar #'safe-print actual)))
           (safe-print (%prediction-form p))))
      (:expect-equal
       (format nil "~A: expected ~A, got ~A" (safe-print (%prediction-form p))
               (safe-print expected) (safe-print (first actual))))
      (:expect-values
       (format nil "~A: expected the values ~A, got ~A" (safe-print (%prediction-form p))
               (safe-print expected) (safe-print actual)))
      ((:expect-signals :expect-no-signal)
       (format nil "~A: ~A ~A, but ~A" (safe-print (%prediction-form p))
               (if (eq (%prediction-kind p) :expect-signals) "expected a" "expected no")
               (safe-print expected)
               (if (eq (first actual) :returned)
                   (format nil "it returned ~A" (safe-print (second actual)))
                   (format nil "it signalled ~A: ~A" (safe-print (type-of (first actual)))
                           (safe-condition-text (first actual)))))))))

(defun display-condition (condition)
  "\"TYPE: message\" for showing CONDITION, which may be a string from a log."
  (if (stringp condition)
      condition
      (format nil "~A: ~A" (safe-print (type-of condition)) (safe-condition-text condition))))

(defun describe-factors (factors)
  (format nil "~{~A~^, ~}"
          (mapcar (lambda (f) (format nil "~A = ~A"
                                      (if (stringp (car f)) (car f) (safe-print (car f)))
                                      (if (stringp (cdr f)) (cdr f) (safe-print (cdr f)))))
                  factors)))

(defun describe-trials (result stream)
  "For a result with several trials, or with factors: how many trials had
its status, and the seed and factors of the first, which replays it."
  (let* ((trials (%result-trials result))
         (tr (representative-trial result)))
    (when (and tr (member (%result-status result) '(:failed :errored :exited))
               (or (rest trials) (%trial-factors tr)))
      (format stream "    ~Afirst in trial ~D, seed ~D~@[, with ~A~]~%"
              (if (rest trials)
                  (format nil "~D of ~D trials ~(~A~); " (result-trial-count result (%result-status result))
                          (length trials) (%result-status result))
                  "")
              (%trial-index tr) (%trial-seed tr)
              (and (%trial-factors tr) (describe-factors (%trial-factors tr)))))))

(defun percent (x)
  "X, a proportion, as a percentage with two significant figures."
  (let ((pc (* 100 (float x 1d0))))
    (cond ((zerop pc) "0%")
          ((>= pc 99.95d0) (if (= pc 100) "100%" (format nil "~,1F%" pc)))
          ((>= pc 10) (format nil "~D%" (round pc)))
          ((>= pc 1) (format nil "~,1F%" pc))
          ((>= pc 1/100) (format nil "~,2F%" pc))
          (t "under 0.01%"))))

(defun format-p (p)
  "A p-value for reading: four decimals, or scientific notation below 0.001."
  (let ((x (float p 1d0)))
    (cond ((= x 1) "1")
          ((>= x 1/1000) (format nil "~,4F" x))
          (t (let ((*read-default-float-format* 'double-float))
               (format nil "~,1,,,,,'eE" x))))))

(defun describe-points (evidence stream)
  "For an experiment: the design points where trials failed, with their verdicts."
  (let* ((points (%evidence-points evidence))
         (failing (remove-if-not (lambda (p) (plusp (getf p :failures))) points)))
    (when (rest points)
      (loop for p in failing
            for i from 0
            when (< i 10)
              do (format stream "    at ~A: ~D of ~D trial~:P failed; ~(~A~)~%"
                         (describe-factors (getf p :factors)) (getf p :failures) (getf p :trials)
                         (getf p :verdict))
            finally (when (> (length failing) 10)
                      (format stream "    and ~D more failing point~:P~%" (- (length failing) 10)))))
    (dolist (e (%evidence-effects evidence))
      (format stream "    factor ~A: Fisher's ~:[exact~;simulated~] p = ~A~@[ (Holm-adjusted ~A)~]~%"
              (safe-print (getf e :factor))
              (eq (getf e :method) :sampled)
              (format-p (getf e :p-value))
              (and (getf e :adjusted-p-value) (rest (%evidence-effects evidence))
                   (format-p (getf e :adjusted-p-value)))))))

(defun describe-replay (evidence stream)
  (let ((replay (%evidence-replay evidence)))
    (when replay
      (format stream "    ~A~%"
              (ecase (getf replay :outcome)
                (:reproduced "replayed from its seed: failed the same way")
                (:not-reproduced "replayed from its seed: passed")
                (:different "replayed from its seed: failed differently")
                ((nil) "not replayed"))))))

(defun describe-rate (evidence stream)
  "The failure rate with its Wilson interval."
  (multiple-value-bind (low high) (evidence-failure-rate-interval evidence)
    (format stream "    failure rate ~A (~A interval ~A to ~A)~%"
            (percent (evidence-failure-rate evidence)) (percent (%evidence-confidence evidence))
            (percent low) (percent high))))

(defun describe-status (r stream)
  "The details of R's failing trials: its failed predictions or condition."
  (describe-trials r stream)
  (case (%result-status r)
    (:failed
     (dolist (p (result-failed-predictions r))
       (format stream "    ~A~@[  (~A)~]~%" (describe-prediction p) (%prediction-description p))))
    (:errored
     (let ((tr (representative-trial r)))
       (when (and tr (member (%trial-status tr) '(:errored :exited)))
         (format stream "    ~A (in the ~(~A~))~%"
                 (display-condition (%trial-condition tr)) (%trial-phase tr)))))))

(defun print-report (report &optional (stream *standard-output*))
  "Print REPORT to STREAM: a summary line, the verdict counts, then each
test that wasn't corroborated, with its evidence, failed predictions or
condition, or why it wasn't run."
  (let* ((results (report-results report))
         (counts (report-counts report))
         (verdicts (report-verdict-counts report))
         (width (min 40 (reduce #'max results :initial-value 0
                                              :key (lambda (r) (length (safe-print (%result-name r))))))))
    (format stream "~&cl-falsify: ~D test~:P, ~D trial~:P: ~D passed, ~D failed, ~D errored, ~D exited, ~
                    ~D skipped, ~D pending; seed ~D; ~,3F s~:[ (the run did not finish)~;~]~%"
            (length results) (report-trial-count report)
            (getf counts :passed) (getf counts :failed) (getf counts :errored)
            (getf counts :exited) (getf counts :skipped) (getf counts :pending)
            (%report-seed report) (%report-elapsed report) (%report-complete report))
    (format stream "Verdicts: ~D falsified, ~D flaky, ~D inconclusive, ~D corroborated~%"
            (getf verdicts :falsified) (getf verdicts :flaky) (getf verdicts :inconclusive)
            (getf verdicts :corroborated))
    (flet ((section (title test fn)
             (let ((rs (remove-if-not test results)))
               (when rs
                 (format stream "~A:~%" title)
                 (dolist (r rs)
                   (if (%result-claim r)
                       (format stream "  ~vA  ~A~%" width (safe-print (%result-name r))
                               (%result-claim r))
                       (format stream "  ~A~%" (safe-print (%result-name r))))
                   (funcall fn r)))))
           (verdict-is (v) (lambda (r) (eq (result-verdict r) v))))
      (section "Falsified" (verdict-is :falsified)
               (lambda (r)
                 (describe-status r stream)
                 (describe-points (%result-evidence r) stream)
                 (describe-replay (%result-evidence r) stream)))
      (section "Flaky" (verdict-is :flaky)
               (lambda (r)
                 (describe-status r stream)
                 (describe-rate (%result-evidence r) stream)
                 (describe-points (%result-evidence r) stream)
                 (describe-replay (%result-evidence r) stream)))
      (section "Inconclusive" (verdict-is :inconclusive)
               (lambda (r)
                 (let ((e (%result-evidence r)))
                   (format stream "    0 of ~D trial~:P failed: failure rate at most ~A (~A bound), ~
                                   not ~A; ~D more trial~:P needed~%"
                           (%evidence-trials e)
                           (percent (%evidence-upper-bound e)) (percent (%evidence-confidence e))
                           (percent (%evidence-max-failure-rate e))
                           (%evidence-trials-needed e)))))
      (section "Left the run by a non-local exit" (lambda (r) (eq (%result-status r) :exited))
               (lambda (r)
                 (format stream "    from the ~(~A~), after ~D prediction~:P~%"
                         (result-phase r) (length (result-predictions r)))))
      (section "Errors in experiment hooks" (lambda (r) (%result-condition r))
               (lambda (r)
                 (format stream "    ~A (in the ~(~A~))~%"
                         (display-condition (%result-condition r)) (%result-phase r))))
      (section "Skipped" (lambda (r) (eq (%result-status r) :skipped))
               (lambda (r) (when (%result-reason r) (format stream "    ~A~%" (%result-reason r)))))
      (section "Pending" (lambda (r) (eq (%result-status r) :pending))
               (lambda (r) (when (%result-reason r) (format stream "    ~A~%" (%result-reason r)))))
      (let ((silent (remove-if-not (lambda (r) (and (eq (%result-status r) :passed)
                                                    (null (result-predictions r))))
                                   results)))
        (when silent
          (format stream "Passed without making a prediction (nothing could have falsified them):~%")
          (dolist (r silent) (format stream "  ~A~%" (safe-print (%result-name r)))))))
    report))

;;; As data

(defun plain-string (x)
  "X as a (SIMPLE-ARRAY CHARACTER (*)).  Some implementations return base
strings that print with non-standard syntax (SBCL's #A), so every string
in report data is converted."
  (coerce (string x) '(simple-array character (*))))

(defun qualified-name (symbol)
  "SYMBOL's name with its package, as a string, readable in any package."
  (plain-string (let ((*package* (find-package '#:keyword))) (prin1-to-string symbol))))

(defun prediction-sexp (p)
  (list :kind (%prediction-kind p)
        :passed (%prediction-passed p)
        :form (plain-string (safe-print (%prediction-form p)))
        :expected (plain-string (safe-print (%prediction-expected p)))
        :actual (mapcar (lambda (x) (plain-string (safe-print x))) (%prediction-actual p))
        :description (and (%prediction-description p) (plain-string (%prediction-description p)))))

(defun trial-sexp (tr)
  (list :index (%trial-index tr)
        :seed (%trial-seed tr)
        :status (%trial-status tr)
        :elapsed (float (%trial-elapsed tr) 1d0)
        :factors (printed-alist (%trial-factors tr))
        :events (printed-alist (%trial-events tr))
        :predictions (mapcar #'prediction-sexp (%trial-predictions tr))
        :condition (and (%trial-condition tr) (plain-string (condition-text (%trial-condition tr))))
        :phase (%trial-phase tr)
        :restored (and (%trial-restored tr) t)))

(defun result-sexp (r)
  (list :name (qualified-name (%result-name r))
        :suite (and (%result-suite r) (qualified-name (%result-suite r)))
        :claim (and (%result-claim r) (plain-string (%result-claim r)))
        :status (%result-status r)
        :seed (%result-seed r)
        :elapsed (float (result-elapsed r) 1d0)
        :condition (and (%result-condition r) (plain-string (condition-text (%result-condition r))))
        :phase (%result-phase r)
        :reason (and (%result-reason r) (plain-string (%result-reason r)))
        :verdict (result-verdict r)
        :evidence (and (%result-evidence r) (evidence-sexp (%result-evidence r)))
        :trials (mapcar #'trial-sexp (%result-trials r))))

(defun float-or-nil (x) (and x (float x 1d0)))

(defun evidence-sexp (e)
  (list :confidence (float (%evidence-confidence e) 1d0)
        :trials (%evidence-trials e)
        :failures (%evidence-failures e)
        :failure-rate-interval (list (car (%evidence-interval e)) (cdr (%evidence-interval e)))
        :upper-bound (%evidence-upper-bound e)
        :max-failure-rate (float-or-nil (%evidence-max-failure-rate e))
        :trials-needed (%evidence-trials-needed e)
        :replay (%evidence-replay e)
        :points (mapcar (lambda (p)
                          (list :factors (printed-alist (getf p :factors))
                                :trials (getf p :trials) :failures (getf p :failures)
                                :verdict (getf p :verdict) :replay (getf p :replay)))
                        (%evidence-points e))
        :effects (mapcar (lambda (x)
                           (list :factor (qualified-name (getf x :factor))
                                 :p-value (float-or-nil (getf x :p-value))
                                 :method (getf x :method)
                                 :adjusted-p-value (float-or-nil (getf x :adjusted-p-value))
                                 :levels (mapcar (lambda (l) (list (plain-string (safe-print (first l)))
                                                                   (second l) (third l)))
                                                 (getf x :levels))))
                         (%evidence-effects e))))

(defun report-sexp (report &key thresholds)
  "REPORT as plain data: lists, keywords, strings, numbers, T and NIL, which
print readably and read back under standard syntax with *READ-EVAL* false.
Symbols from the tests are given as package-qualified strings.  With
THRESHOLDS (a plist, over *THRESHOLDS*), the data ends with :THRESHOLDS,
every limit, and :VIOLATIONS, as CHECK-THRESHOLDS returns them."
  (append
   (report-sexp-data report)
   (when thresholds
     (let ((limits (merged-thresholds 'report-sexp thresholds)))
       (list :thresholds limits :violations (check-thresholds report limits))))))

(defun report-sexp-data (report)
  (list :report 3
        :seed (%report-seed report)
        :trials (report-trial-count report)
        :complete (and (%report-complete report) t)
        :passed (and (report-passed-p report) t)
        :elapsed (float (%report-elapsed report) 1d0)
        :implementation (plain-string (%report-implementation report))
        :counts (report-counts report)
        :verdicts (report-verdict-counts report)
        :results (mapcar #'result-sexp (report-results report))))
