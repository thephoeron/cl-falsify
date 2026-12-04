;;;; src/runner.lisp
;;;;
;;;; Running tests.  Each run of a test body is a TRIAL, with its own seed;
;;;; a test runs one or more trials, and an experiment runs trials at each
;;;; point of its design.  A test's RESULT gathers its trials.  Robust
;;;; programming's "paranoia" principle applies: the runner never trusts
;;;; test code.
;;;;
;;;; - Every SERIOUS-CONDITION from a fixture, hook or body is captured,
;;;;   including STORAGE-CONDITION from stack exhaustion: the handler unwinds
;;;;   at once, before doing any work, so it doesn't run on an exhausted stack.
;;;; - A non-local exit out of the test (THROW, RETURN-FROM, GO to a point
;;;;   outside the run) can't be stopped portably (CLHS 5.2), so it is
;;;;   RECORDED in the run's report, kept in *LAST-REPORT*, and proceeds.

(in-package #:cl-falsify)

(defparameter +statuses+ '(:passed :failed :errored :exited :skipped :pending)
  "Every status a result can have, in report order.")

;;; Results

(defstruct (result (:constructor %make-result) (:copier nil) (:conc-name %result-))
  (name nil :read-only t)
  (suite nil :read-only t)
  (claim nil :read-only t)
  (status nil :read-only t)
  (seed nil :read-only t)               ; the test's seed, or NIL if not run
  (trials '() :read-only t)             ; in run order
  (condition nil :read-only t)          ; for an error outside any trial (an experiment hook)
  (phase nil :read-only t)
  (reason nil :read-only t)             ; for :skipped and :pending
  (evidence nil :read-only t))          ; an EVIDENCE (src/evidence.lisp), or NIL if no trial ran

(defmethod print-object ((r result) stream)
  (print-unreadable-object (r stream :type t)
    (format stream "~S ~S" (%result-name r) (%result-status r))))

(defun representative-trial (r)
  "The first trial with R's status, or the last trial: the one a report shows."
  (let ((trials (%result-trials r)))
    (or (find (%result-status r) trials :key #'%trial-status)
        (car (last trials)))))

(defun result-name (r) (%result-name r))
(defun result-suite (r) (%result-suite r))
(defun result-claim (r) (%result-claim r))
(defun result-status (r) (%result-status r))
(defun result-seed (r) (%result-seed r))
(defun result-trials (r) (copy-list (%result-trials r)))
(defun result-reason (r) (%result-reason r))
(defun result-trial-count (r &optional status)
  "The number of R's trials, or of those with STATUS."
  (if status
      (count status (%result-trials r) :key #'%trial-status)
      (length (%result-trials r))))

(defun result-predictions (r)
  "The predictions of R's representative trial: the first with R's status."
  (let ((tr (representative-trial r)))
    (and tr (copy-list (%trial-predictions tr)))))

(defun result-failed-predictions (r)
  (remove-if #'%prediction-passed (result-predictions r)))

(defun result-condition (r)
  (or (%result-condition r)
      (let ((tr (representative-trial r)))
        (and tr (member (%trial-status tr) '(:errored :exited)) (%trial-condition tr)))))

(defun result-phase (r)
  (or (%result-phase r)
      (let ((tr (representative-trial r)))
        (and tr (member (%trial-status tr) '(:errored :exited)) (%trial-phase tr)))))

(defun result-elapsed (r)
  "Seconds spent in R's trials."
  (reduce #'+ (%result-trials r) :key #'%trial-elapsed :initial-value 0d0))

(defun aggregate-status (trials)
  "A test's status from its trials: the worst of exited, errored, failed and
passed among the trials that ran; skipped if none ran."
  (let ((statuses (remove :skipped (mapcar #'%trial-status trials))))
    (cond ((null statuses) :skipped)
          ((member :exited statuses) :exited)
          ((member :errored statuses) :errored)
          ((member :failed statuses) :failed)
          (t :passed))))

;;; Reports

(defstruct (report (:constructor %make-report) (:copier nil) (:conc-name %report-))
  (designator nil :read-only t)
  (seed nil :read-only t)
  (results '())                         ; newest first, while running
  (complete nil)
  (started 0 :read-only t)              ; internal real time
  (elapsed 0)
  (implementation (format nil "~A ~A" (lisp-implementation-type) (lisp-implementation-version))
   :read-only t))

(defmethod print-object ((r report) stream)
  (print-unreadable-object (r stream :type t)
    (let ((counts (report-counts r)))
      (format stream "~D test~:P: ~D passed, ~D failed~@[, ~D errored~]~@[, ~D exited~]~:[ (incomplete)~;~]"
              (length (%report-results r)) (getf counts :passed) (getf counts :failed)
              (let ((n (getf counts :errored))) (and (plusp n) n))
              (let ((n (getf counts :exited))) (and (plusp n) n))
              (%report-complete r)))))

(defun report-designator (r) (%report-designator r))
(defun report-seed (r) (%report-seed r))
(defun report-results (r) (reverse (%report-results r)))
(defun report-complete-p (r) (%report-complete r))
(defun report-elapsed (r) (%report-elapsed r))
(defun report-implementation (r) (%report-implementation r))

(defun report-counts (r)
  "A plist of the number of results with each status."
  (loop for status in +statuses+
        append (list status (count status (%report-results r) :key #'%result-status))))

(defun report-trial-count (r)
  "The number of trials in R."
  (reduce #'+ (%report-results r) :key (lambda (x) (length (%result-trials x))) :initial-value 0))

(defun report-status-results (r status)
  "The results with STATUS, in run order."
  (check-argument 'report-status-results 'status status `(member ,@+statuses+)
                  (format nil "one of ~{~S~^, ~}" +statuses+))
  (remove-if-not (lambda (x) (eq (%result-status x) status)) (report-results r)))

(defun report-passed-p (r)
  "True if the run finished and no test failed, errored or exited."
  (and (%report-complete r)
       (notany (lambda (x) (member (%result-status x) '(:failed :errored :exited)))
               (%report-results r))))

(defvar *run-exit* (list nil)
  "A cell set to true when ABORT-RUN leaves the current run, so the trial
it interrupts isn't recorded as having exited on its own.")

(defvar *last-report* nil
  "The report of the most recent run, finished or not.  After a test leaves
a run by a non-local exit, this is where its record is.")

(defun last-report () *last-report*)

;;; Restarts.  Named like CL's ABORT and CONTINUE: a function of an
;;; optional condition that invokes the restart of that name.

(defun find-restart-or-error (name condition)
  (or (find-restart name condition)
      (error 'control-error)))

(defun retry-trial (&optional condition)
  "Invoke the RETRY-TRIAL restart: run the current trial again, with the same seed."
  (invoke-restart (find-restart-or-error 'retry-trial condition)))

(defun skip-trial (&optional condition)
  "Invoke the SKIP-TRIAL restart: record the current trial as skipped and go on."
  (invoke-restart (find-restart-or-error 'skip-trial condition)))

(defun skip-test (&optional condition)
  "Invoke the SKIP-TEST restart: record the current test as skipped."
  (invoke-restart (find-restart-or-error 'skip-test condition)))

(defun abort-run (&optional condition)
  "Invoke the ABORT-RUN restart: stop the run, keeping the results so far."
  (invoke-restart (find-restart-or-error 'abort-run condition)))

(defvar *retry-limit* 100
  "The most times RETRY-TRIAL may run one trial again.  A test body can find
and invoke the restart itself, so without a limit it could loop forever.")

(define-condition retry-limit-reached (falsify-error)
  ((name :initarg :name :reader retry-limit-reached-name)
   (limit :initarg :limit :reader retry-limit-reached-limit))
  (:report (lambda (c stream)
             (format stream "The test ~S was retried ~D times, the limit set by ~S."
                     (retry-limit-reached-name c) (retry-limit-reached-limit c) '*retry-limit*)))
  (:documentation "Recorded as a trial's condition when RETRY-TRIAL has run it again
*RETRY-LIMIT* times."))

;;; Running one trial

(defun elapsed-seconds (start)
  (/ (float (- (get-internal-real-time) start) 1d0) internal-time-units-per-second))

(defun call-with-fixtures (names thunk)
  (if (null names)
      (funcall thunk)
      (let ((fixture (gethash (first names) *fixtures*)))
        (unless fixture
          (error 'invalid-argument :operator 'run :name 'fixture :value (first names)
                                   :expected "the name of a defined fixture"))
        (let ((calls 0))
          (multiple-value-prog1
              (funcall fixture (lambda ()
                                 (incf calls)
                                 (when (> calls 1)
                                   (error 'invalid-argument :operator (first names) :name 'continuation
                                                            :value calls
                                                            :expected "called at most once"))
                                 (call-with-fixtures (rest names) thunk)))
            (when (zerop calls)
              (error 'invalid-argument :operator (first names) :name 'continuation :value 0
                                       :expected "called once")))))))

(defvar *test-trials* nil
  "While a test runs, a cell holding its finished trials, newest first, so a
non-local exit can still record them.")

(defun make-test-result (test status trials &key seed condition phase reason evidence)
  (%make-result :name (%test-name test) :suite (%test-suite test) :claim (%test-claim test)
                :status status :seed seed :trials trials :condition condition :phase phase
                :reason reason :evidence evidence))

(defun run-trial (test context plan test-seed)
  "Run one trial of TEST.  PLAN is (index seed factors [overrides]), where
OVERRIDES replace the values WITH-FACTORS draws.  Return a TRIAL, or
:RETRY, :SKIP-TRIAL or (:SKIP-TEST reason) when a restart asks for it.
Invoked from inside the trial, cl-falsify's restarts mark the exit as their
own before it happens, so it isn't recorded as the test's."
  (destructuring-bind (index seed factors &optional overrides) plan
    (let* ((state (make-trial-state :factors (reverse factors) :overrides overrides
                                    :instrumented (and *instrumentations* t)))
           (experiment (%test-experiment test))
           (report (run-context-report context))
           (debug (run-context-debug context))
           (start (get-internal-real-time))
           (phase :fixture)
           (condition nil)
           (finished nil)
           (tag (list 'trial)))
      (flet ((make-trial (status &key condition phase)
               (%make-trial :index index :seed seed :status status
                            :predictions (reverse (trial-state-predictions state))
                            :condition condition :phase phase :elapsed (elapsed-seconds start)
                            :factors (reverse (trial-state-factors state))
                            :events (reverse (trial-state-events state))
                            :instrumented (trial-state-instrumented state)
                            :coverage (coverage-locations (trial-state-coverage state)))))
        (let ((outcome
                (catch tag
                  (restart-bind ((retry-trial (lambda ()
                                                (setf (trial-state-own-exit state) t)
                                                (throw tag :retry))
                                   :report-function (lambda (s) (format s "Run this trial of ~S again." (%test-name test))))
                                 (skip-trial (lambda ()
                                               (setf (trial-state-own-exit state) t)
                                               (throw tag :skip-trial))
                                   :report-function (lambda (s) (format s "Skip this trial of ~S." (%test-name test))))
                                 (skip-test (lambda (&optional reason)
                                              (setf (trial-state-own-exit state) t)
                                              (throw tag (list :skip-test (or reason "skipped from the debugger"))))
                                   :report-function (lambda (s) (format s "Skip the test ~S." (%test-name test)))))
                    (unwind-protect
                         (progn
                           (block body
                             (handler-bind ((serious-condition
                                              (lambda (c)
                                                (unless debug
                                                  (setf condition c)
                                                  (return-from body)))))
                               (let ((*trial* state)
                                     (*prng* (make-prng seed)))
                                 (call-with-fixtures
                                  (fixtures-for test)
                                  (lambda ()
                                    (when (and experiment (experiment-before-trial experiment))
                                      (setf phase :hook)
                                      (funcall (experiment-before-trial experiment) (copy-alist factors)))
                                    (setf phase :body)
                                    (funcall (%test-function test))
                                    (when (and experiment (experiment-after-trial experiment))
                                      (setf phase :hook)
                                      (funcall (experiment-after-trial experiment)
                                               (reverse (trial-state-factors state))))
                                    (setf phase :fixture))))))
                           (setf finished t))
                      (unless (or finished (trial-state-own-exit state) (car (run-context-exit context)))
                        ;; Leaving the run altogether: record the test where
                        ;; the caller can still find it, and log the trial.
                        (let ((trial (make-trial :exited :phase phase)))
                          (log-trial context test trial)
                          (push (make-test-result test :exited (reverse (cons trial (car *test-trials*)))
                                                  :seed test-seed)
                                (%report-results report))
                          (setf (%report-elapsed report) (elapsed-seconds (%report-started report))))))
                    :finished))))
          (if (eq outcome :finished)
              (let ((status (cond (condition :errored)
                                  ((notevery #'%prediction-passed (trial-state-predictions state)) :failed)
                                  (t :passed))))
                (invariant (member status +trial-statuses+) :status status)
                (make-trial status :condition condition :phase (and condition phase)))
              (if (eq outcome :skip-trial)
                  (make-trial :skipped)
                  outcome)))))))

(defun trial-plans (test test-seed run-trials)
  "TEST's trials as a list of (index seed factors)."
  (let* ((n (or (%test-trials test) run-trials 1))
         (experiment (%test-experiment test))
         (points (if experiment
                     (design-points experiment (make-prng test-seed))
                     (list '())))
         (index -1))
    (loop for point in points
          append (loop repeat n
                       collect (let ((i (incf index)))
                                 (list i (derive-trial-seed test-seed i) point))))))

(defun call-experiment-hook (test context which)
  "Call the experiment's :BEFORE-EXPERIMENT or :AFTER-EXPERIMENT function.
Return a condition it signalled, unless :DEBUG."
  (let* ((experiment (%test-experiment test))
         (hook (and experiment (funcall which experiment))))
    (when hook
      (block hook
        (handler-bind ((serious-condition (lambda (c)
                                            (unless (run-context-debug context)
                                              (return-from hook c)))))
          (funcall hook)
          nil)))))

(defun run-test (test context &optional plans)
  "Run TEST's trials (PLANS, or those its trials and design call for),
honouring :SKIP, :PENDING, the restarts and *RETRY-LIMIT*.  Returns a RESULT."
  (let* ((test-seed (derive-test-seed (run-context-run-seed context) (%test-name test)))
         (plans (or plans (trial-plans test test-seed (run-context-run-trials context))))
         (*test-trials* (list '())))
    (check-argument 'run '*retry-limit* *retry-limit* '(integer 0) "a non-negative integer")
    (flet ((done () (reverse (car *test-trials*))))
      (cond
        ((%test-skip test)
         (make-test-result test :skipped '() :reason (and (stringp (%test-skip test)) (%test-skip test))))
        ((%test-pending test)
         (make-test-result test :pending '() :reason (and (stringp (%test-pending test)) (%test-pending test))))
        (t
         (let ((c (call-experiment-hook test context #'experiment-before-experiment)))
           (when c
             (return-from run-test (make-test-result test :errored '() :seed test-seed
                                                                       :condition c :phase :hook))))
         (dolist (plan plans)
           (let ((restored (restored-trial context test plan)))
             (if restored
                 (push restored (car *test-trials*))
                 (loop for retries from 0
                       for outcome = (run-trial test context plan test-seed)
                       do (cond ((eq outcome :retry)
                                 (when (>= retries *retry-limit*)
                                   (let ((trial (%make-trial :index (first plan) :seed (second plan)
                                                             :status :errored :phase :body
                                                             :factors (copy-alist (third plan))
                                                             :condition (make-condition 'retry-limit-reached
                                                                                        :name (%test-name test)
                                                                                        :limit *retry-limit*))))
                                     (log-trial context test trial)
                                     (push trial (car *test-trials*))
                                     (return))))
                                ((and (consp outcome) (eq (first outcome) :skip-test))
                                 (return-from run-test
                                   (make-test-result test :skipped (done) :seed test-seed
                                                                          :reason (second outcome))))
                                (t (log-trial context test outcome)
                                   (push outcome (car *test-trials*))
                                   (return)))))))
         ;; Replays happen here, before the after-experiment hook undoes its setup.
         (let* ((evidence (gather-evidence test context plans (done) test-seed))
                (c (call-experiment-hook test context #'experiment-after-experiment)))
           (if c
               (make-test-result test :errored (done) :seed test-seed :condition c :phase :hook
                                      :evidence evidence)
               (make-test-result test (aggregate-status (done)) (done) :seed test-seed
                                      :evidence evidence
                                      :reason (and (done) (every (lambda (tr) (eq (%trial-status tr) :skipped)) (done))
                                                   "every trial was skipped")))))))))

;;; The run

(defun resolve-designator (designator)
  "The tests DESIGNATOR names, in run order, without duplicates."
  (labels ((one (d)
             (cond ((eq d :all) (list-tests))
                   ((and (definable-name-p d) (gethash d *tests*) (gethash d *suites*))
                    (error 'invalid-argument :operator 'run :name 'designator :value d
                                             :expected "a name that names a test or a suite, not both"))
                   ((and (definable-name-p d) (gethash d *tests*)) (list (gethash d *tests*)))
                   ((and (definable-name-p d) (gethash d *suites*))
                    (collect-suite-tests (gethash d *suites*)))
                   (t (error 'invalid-argument :operator 'run :name 'designator :value d
                                               :expected "the name of a test or suite, :ALL, or a list of these")))))
    (remove-duplicates (if (and (listp designator) designator)
                           (loop for d in designator append (one d))
                           (one designator))
                       :from-end t)))

(defun call-with-run (designator tests-and-plans &key stream print debug seed trials log resume
                                                      (replay t) evidence)
  "Run TESTS-AND-PLANS, a list of (test . plans-or-nil), as one run."
  (check-argument 'run 'stream stream '(or stream (member t nil)) "a stream, T or NIL")
  (check-argument 'run :evidence evidence '(satisfies evidence-spec-p) +evidence-spec-description+)
  (check-argument 'run :seed seed '(or null integer) "an integer or NIL")
  (check-argument 'run :trials trials '(or null (integer 1)) "a positive integer or NIL")
  (check-argument 'run :log log '(or null string pathname) "a pathname designator or NIL")
  (when (and resume (not log))
    (error 'invalid-argument :operator 'run :name :resume :value resume
                             :expected "used only with :LOG"))
  (multiple-value-bind (logged-seed restored) (if (and log resume) (read-run-log log) (values nil nil))
    (when (and seed logged-seed (/= seed logged-seed))
      (error 'invalid-argument :operator 'run :name :seed :value seed
                               :expected (format nil "the seed ~D recorded in the log being resumed" logged-seed)))
    (let* ((seed (or seed logged-seed (fresh-seed)))
           (report (%make-report :designator designator :seed seed :started (get-internal-real-time)))
           (exit (list nil)))
      (setf *last-report* report)
      (with-run-log (log-stream log :seed seed :append (and resume logged-seed))
        (let ((context (make-run-context :report report :debug debug :run-seed seed :run-trials trials
                                         :log log-stream :restored restored
                                         :replay (and replay t) :evidence evidence))
              (*current-run* report)
              (*trial* nil)
              (*prng* nil)
              (*run-exit* exit)
              (tag (list 'run)))
          (setf (run-context-exit context) exit)
          (catch tag
            (restart-bind ((abort-run (lambda ()
                                        (setf (car exit) t)
                                        (throw tag nil))
                             :report-function (lambda (s) (format s "Stop the run, keeping the results so far."))))
              (loop for (test . plans) in tests-and-plans
                    do (push (run-test test context plans) (%report-results report)))
              (setf (%report-complete report) t)))))
      (setf (%report-elapsed report) (elapsed-seconds (%report-started report)))
      (when (and print stream)
        (print-report report (if (eq stream t) *standard-output* stream)))
      report)))

(defun run (designator &key (stream *standard-output*) (print t) debug seed trials log resume
                           (replay t) evidence)
  "Run the tests DESIGNATOR names: a test or suite name, :ALL, or a list of
these.  Print the report to STREAM unless PRINT is false, and return it.

SEED (an integer; by default a fresh one, recorded in the report) decides
every trial's seed.  TRIALS is how many trials each test runs (each point
of an experiment's design), unless the test sets its own :TRIALS; by
default 1.  LOG names a file that receives each trial as it finishes; with
RESUME, trials already in the log are read back instead of run again.

Each test gets a VERDICT from the evidence of its trials (see
RESULT-VERDICT).  With REPLAY (the default), the first failing trial at
each failing design point is run once more with its seed: if it fails the
same way the test is :FALSIFIED, otherwise :FLAKY.  EVIDENCE, a plist of
:CONFIDENCE (by default *CONFIDENCE*) and :MAX-FAILURE-RATE, applies to
tests that don't give their own: a test with no failures is :INCONCLUSIVE
until enough trials ran to bound its failure rate by :MAX-FAILURE-RATE.

Without DEBUG, every serious condition from a test is recorded and the run
goes on.  With DEBUG, conditions go to the debugger (or the caller's
handlers), where the restarts RETRY-TRIAL, SKIP-TRIAL, SKIP-TEST and
ABORT-RUN are available."
  (call-with-run designator (mapcar #'list (resolve-designator designator))
                 :stream stream :print print :debug debug :seed seed :trials trials
                 :log log :resume resume :replay replay :evidence evidence))

(defun replay-trial (name trial-or-seed &key factors (stream *standard-output*) (print t) debug)
  "Run one trial of the test NAME again.  TRIAL-OR-SEED is a TRIAL from an
earlier report, or its seed.  For an experiment, FACTORS (an alist; taken
from the trial if one is given) are the values at its design point.
Returns a report with that one trial.  It isn't replayed again, so a
failure's verdict is :FALSIFIED."
  (let* ((test (find-test name))
         (trial (and (trial-p trial-or-seed) trial-or-seed))
         (seed (if trial (%trial-seed trial) trial-or-seed)))
    (check-argument 'replay-trial 'trial-or-seed seed 'integer "a trial or an integer seed")
    (let ((factors (or factors
                       (and trial (%test-experiment test)
                            (remove-if-not (lambda (f) (assoc (car f) (experiment-factors (%test-experiment test))))
                                           (%trial-factors trial))))))
      (when (and (%test-experiment test)
                 (notevery (lambda (f) (assoc (car f) factors)) (experiment-factors (%test-experiment test))))
        (error 'invalid-argument :operator 'replay-trial :name :factors :value factors
                                 :expected "a value for each of the experiment's factors"))
      (call-with-run name (list (cons test (list (list (if trial (%trial-index trial) 0) seed factors))))
                     :stream stream :print print :debug debug :replay nil))))
