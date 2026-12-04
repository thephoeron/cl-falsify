;;;; src/evidence.lisp
;;;;
;;;; Verdicts from evidence.  A test's trials are observations; its VERDICT
;;;; says what they support, in Popper's terms:
;;;;
;;;; - :FALSIFIED     a failing trial failed the same way again when replayed
;;;;                  from its seed: a reproducible counterexample.
;;;; - :FLAKY         trials failed, but the failure didn't reproduce from the
;;;;                  seed (it passed, or failed differently): something the
;;;;                  seed doesn't control decides the outcome.
;;;; - :CORROBORATED  no trial failed.  Never "proven": the evidence gives an
;;;;                  upper bound on the failure rate.
;;;; - :INCONCLUSIVE  no trial failed, but too few ran for the evidence the
;;;;                  test asked for (:MAX-FAILURE-RATE at :CONFIDENCE).
;;;;
;;;; For an experiment, each design point gets its own verdict, and each
;;;; factor with listed levels is tested for an effect on the outcome with
;;;; Fisher's exact test, Holm-adjusted across the factors.

(in-package #:cl-falsify)

(defparameter +verdicts+ '(:falsified :flaky :inconclusive :corroborated)
  "Every verdict, in report order.")

(defparameter +failure-statuses+ '(:failed :errored :exited)
  "Trial statuses that count as failures.")

(defstruct (evidence (:constructor %make-evidence) (:copier nil) (:conc-name %evidence-))
  (verdict nil :read-only t)
  (confidence 95/100 :read-only t)
  (trials 0 :read-only t)               ; trials that ran (not skipped)
  (failures 0 :read-only t)
  (interval nil :read-only t)           ; (low . high): Wilson interval on the failure rate
  (upper-bound 1d0 :read-only t)        ; one-sided Clopper-Pearson bound on the failure rate
  (max-failure-rate nil :read-only t)   ; asked for, or NIL
  (trials-needed nil :read-only t)      ; for :INCONCLUSIVE: how many more trials
  (replay nil :read-only t)             ; (:OUTCOME o :INDEX i :SEED s) or NIL
  (points '() :read-only t)             ; per design point, plists
  (effects '() :read-only t))           ; per factor, plists

(defmethod print-object ((e evidence) stream)
  (print-unreadable-object (e stream :type t)
    (format stream "~S ~D/~D failed" (%evidence-verdict e) (%evidence-failures e) (%evidence-trials e))))

(defun evidence-verdict (e) (%evidence-verdict e))
(defun evidence-confidence (e) (%evidence-confidence e))
(defun evidence-trials (e) (%evidence-trials e))
(defun evidence-failures (e) (%evidence-failures e))
(defun evidence-failure-rate (e) (/ (%evidence-failures e) (%evidence-trials e)))
(defun evidence-failure-rate-interval (e)
  "The Wilson interval on the failure rate: the lower and upper limits."
  (values (car (%evidence-interval e)) (cdr (%evidence-interval e))))
(defun evidence-upper-bound (e) (%evidence-upper-bound e))
(defun evidence-max-failure-rate (e) (%evidence-max-failure-rate e))
(defun evidence-trials-needed (e) (%evidence-trials-needed e))
(defun evidence-replay (e) (copy-list (%evidence-replay e)))
(defun evidence-points (e) (mapcar #'copy-plist-deep (%evidence-points e)))
(defun evidence-factor-effects (e) (mapcar #'copy-plist-deep (%evidence-effects e)))

(defun copy-plist-deep (plist)
  (copy-tree plist))

;;; Same failure?

(defun failure-signature (trial)
  "What must match for a replay to fail the same way: the status, and the
condition's type and message, or the failed predictions' kinds and forms.
A trial read back from a log has no predictions, so only its status counts."
  (let ((status (%trial-status trial)))
    (case status
      (:errored (list status (condition-text (%trial-condition trial))))
      (:failed (if (%trial-restored trial)
                   (list status)
                   (list status (mapcar (lambda (p) (list (%prediction-kind p) (safe-print (%prediction-form p))))
                                        (remove-if #'%prediction-passed (%trial-predictions trial))))))
      (t (list status)))))

(defun same-failure-p (a b)
  (let ((sa (failure-signature a)) (sb (failure-signature b)))
    (if (and (eq (%trial-status a) :failed) (eq (%trial-status b) :failed)
             (or (%trial-restored a) (%trial-restored b)))
        t
        (equal sa sb))))

(defun replay-failure (test context trial point test-seed)
  "Run TRIAL again with its seed at POINT.  :REPRODUCED if it fails the same
way, :NOT-REPRODUCED if it passes, :DIFFERENT if it fails otherwise, NIL if
replays are off (or :DEBUG is on) or a restart skipped the replay."
  (when (and (run-context-replay context) (not (run-context-debug context)))
    (let ((outcome (run-trial test context (list (%trial-index trial) (%trial-seed trial) point) test-seed)))
      (when (trial-p outcome)
        (case (%trial-status outcome)
          (:passed :not-reproduced)
          (:skipped nil)
          (t (if (same-failure-p trial outcome) :reproduced :different)))))))

;;; Evidence for one result

(defun point-verdict (n failures replay)
  (cond ((zerop failures) :corroborated)
        ((eq replay :reproduced) :falsified)
        (replay :flaky)
        ;; Not replayed: fall back on the trials alone.
        ((= failures n) :falsified)
        (t :flaky)))

(defun group-by-point (trials plans)
  "TRIALS grouped by design point, as ((point . trials) ...) in first-seen order."
  (let ((point-of (make-hash-table)) (groups '()))
    (dolist (plan plans) (setf (gethash (first plan) point-of) (third plan)))
    (dolist (tr trials)
      (let* ((point (gethash (%trial-index tr) point-of))
             (group (assoc point groups :test #'equal)))
        (if group
            (push tr (cdr group))
            (push (list point tr) groups))))
    (nreverse (mapcar (lambda (g) (cons (car g) (reverse (cdr g)))) groups))))

(defparameter +effect-exact-limit+ 200000
  "The partial tables an exact test of a factor's effect may keep before
the p-value is estimated by simulation instead.")

(defparameter +effect-simulations+ 9999
  "The random tables used when a factor's effect is estimated by simulation.")

(defun effect-p-value (table seed)
  "Fisher's exact p-value for TABLE, or a simulated one, seeded by SEED, if
the exact one would take too long.  Returns it and :EXACT or :SAMPLED."
  (handler-case (fisher-exact-test table :limit +effect-exact-limit+)
    (computation-limit-exceeded ()
      (fisher-exact-test table :simulate +effect-simulations+ :prng (make-prng seed)))))

(defun factor-effects (experiment groups seed)
  "For each factor of EXPERIMENT with listed levels, the failures at each
level and Fisher's exact p-value for level against outcome (simulated, with
a PRNG from SEED, for tables too big to do exactly), Holm-adjusted across
the factors."
  (let ((effects
          (loop for (name . levels) in (experiment-factors experiment)
                unless (generator-p levels)
                  append
                  (let ((counts '()))           ; ((level trials failures) ...)
                    (dolist (level (remove-duplicates levels :test #'equal :from-end t))
                      (let ((n 0) (f 0))
                        (loop for (point . trials) in groups
                              when (equal (cdr (assoc name point)) level)
                                do (incf n (length trials))
                                   (incf f (count-if (lambda (tr) (member (%trial-status tr) +failure-statuses+))
                                                     trials)))
                        (when (plusp n) (push (list level n f) counts))))
                    (setf counts (nreverse counts))
                    (when (rest counts)
                      (multiple-value-bind (p method)
                          (effect-p-value (list (mapcar #'third counts)
                                                (mapcar (lambda (c) (- (second c) (third c))) counts))
                                          seed)
                        (list (list :factor name :p-value p :method method :levels counts))))))))
    (let* ((tested (remove nil effects :key (lambda (e) (getf e :p-value))))
           (adjusted (holm-adjust (mapcar (lambda (e) (getf e :p-value)) tested))))
      (loop for e in effects
            collect (append e (list :adjusted-p-value
                                    (let ((pos (position e tested :test #'eq)))
                                      (and pos (nth pos adjusted)))))))))

(defun gather-evidence (test context plans trials test-seed)
  "The EVIDENCE from TRIALS of TEST (run from PLANS), replaying the first
failing trial at each failing design point.  NIL if no trial ran."
  (let* ((spec (or (%test-evidence test) (run-context-evidence context)))
         (confidence (getf spec :confidence *confidence*))
         (max-rate (getf spec :max-failure-rate))
         (ran (remove :skipped trials :key #'%trial-status)))
    (when ran
      (let* ((groups (group-by-point ran plans))
             (points
               (loop for (point . group) in groups
                     collect (let* ((n (length group))
                                    (failing (find-if (lambda (tr) (member (%trial-status tr) +failure-statuses+))
                                                      group))
                                    (f (count-if (lambda (tr) (member (%trial-status tr) +failure-statuses+)) group))
                                    (replay (and failing (replay-failure test context failing point test-seed))))
                               (list :factors (copy-alist point) :trials n :failures f
                                     :verdict (point-verdict n f replay) :replay replay
                                     :index (and failing (%trial-index failing))
                                     :seed (and failing (%trial-seed failing))))))
             (n (length ran))
             (f (reduce #'+ points :key (lambda (p) (getf p :failures))))
             (first-failing (find-if (lambda (p) (plusp (getf p :failures))) points))
             (enough (or (null max-rate) (plusp f)
                         (<= (expt (- 1 (exact max-rate)) n) (- 1 (exact confidence)))))
             (verdict (cond ((find :falsified points :key (lambda (p) (getf p :verdict))) :falsified)
                            ((find :flaky points :key (lambda (p) (getf p :verdict))) :flaky)
                            ((not enough) :inconclusive)
                            (t :corroborated))))
        (multiple-value-bind (low high) (wilson-interval f n :confidence confidence)
          (%make-evidence
           :verdict verdict :confidence confidence :trials n :failures f
           :interval (cons low high)
           :upper-bound (binomial-upper-bound f n :confidence confidence)
           :max-failure-rate max-rate
           :trials-needed (and (eq verdict :inconclusive)
                               (- (trials-needed max-rate :confidence confidence) n))
           :replay (and first-failing
                        (list :outcome (getf first-failing :replay)
                              :index (getf first-failing :index) :seed (getf first-failing :seed)))
           :points points
           :effects (and (%test-experiment test)
                         (factor-effects (%test-experiment test) groups (derive-trial-seed test-seed -1)))))))))

;;; Readers on results and reports

(defun result-evidence (r)
  "R's EVIDENCE, or NIL if no trial ran."
  (%result-evidence r))

(defun result-verdict (r)
  "R's verdict: :FALSIFIED, :FLAKY, :INCONCLUSIVE, :CORROBORATED, or NIL if
no trial ran (skipped, pending, an experiment whose setup failed, or a test
that left the run)."
  (let ((e (%result-evidence r)))
    (and e (%evidence-verdict e))))

(defun report-verdict-counts (r)
  "A plist of the number of results with each verdict."
  (loop for verdict in +verdicts+
        append (list verdict (count verdict (%report-results r) :key #'result-verdict))))

(defun report-verdict-results (r verdict)
  "The results with VERDICT, in run order."
  (check-argument 'report-verdict-results 'verdict verdict `(member ,@+verdicts+)
                  (format nil "one of ~{~S~^, ~}" +verdicts+))
  (remove-if-not (lambda (x) (eq (result-verdict x) verdict)) (report-results r)))
