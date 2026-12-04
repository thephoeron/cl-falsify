;;;; src/trials.lisp
;;;;
;;;; Trial records, and the state of a run in progress.  Defined before the
;;;; log and the runner, which both use them.

(in-package #:cl-falsify)

(defparameter +trial-statuses+ '(:passed :failed :errored :exited :skipped)
  "Every status a trial can have.")

;;; Trials

(defstruct (trial (:constructor %make-trial) (:copier nil) (:conc-name %trial-))
  (index 0 :read-only t)
  (seed 0 :read-only t)
  (status nil :read-only t)
  (predictions '() :read-only t)        ; in the order made
  (condition nil :read-only t)          ; a condition, or a string for a restored trial
  (phase nil :read-only t)              ; :fixture, :hook or :body, for a condition or exit
  (elapsed 0 :read-only t)
  (factors '() :read-only t)            ; ((name . value) ...), in the order set
  (events '() :read-only t)             ; ((name . value) ...), in the order observed
  (restored nil :read-only t)           ; true if read back from a log, not run
  (instrumented nil :read-only t)       ; true if it ran inside INSTRUMENTING
  (coverage '() :read-only t))          ; the LOCATIONs it reached, if instrumented

(defmethod print-object ((tr trial) stream)
  (print-unreadable-object (tr stream :type t)
    (format stream "~D ~S~:[~; (restored)~]" (%trial-index tr) (%trial-status tr) (%trial-restored tr))))

(defun trial-index (tr) (%trial-index tr))
(defun trial-seed (tr) (%trial-seed tr))
(defun trial-status (tr) (%trial-status tr))
(defun trial-predictions (tr) (copy-list (%trial-predictions tr)))
(defun trial-condition (tr) (%trial-condition tr))
(defun trial-phase (tr) (%trial-phase tr))
(defun trial-elapsed (tr) (%trial-elapsed tr))
(defun trial-factors (tr) (copy-alist (%trial-factors tr)))
(defun trial-events (tr) (copy-alist (%trial-events tr)))
(defun trial-restored-p (tr) (%trial-restored tr))
(defun trial-instrumented-p (tr) (%trial-instrumented tr))
(defun trial-coverage (tr) (copy-list (%trial-coverage tr)))

(defstruct (run-context (:copier nil))
  report debug run-seed run-trials log restored exit (replay t) evidence)

