;;;; src/log.lisp
;;;;
;;;; Run logs.  With RUN's :LOG, every trial is written to a file as one
;;;; readable form the moment it finishes, so an interrupted run loses at
;;;; most the trial in progress.  With :RESUME, trials already in the log
;;;; (with the same seed) are read back instead of run again: CLIP's
;;;; "restart a partially completed experiment" idea.
;;;;
;;;; A log holds only plain data: a header (:LOG 1 :SEED n), then one
;;;; (:TRIAL ...) per trial, with names as package-qualified strings and
;;;; values as printed strings.  It is read with standard syntax and
;;;; *READ-EVAL* false.

(in-package #:cl-falsify)

(defun write-log-form (stream form)
  (with-standard-io-syntax
    (let ((*print-readably* nil))
      (prin1 form stream)))
  (terpri stream)
  (finish-output stream))

(defun call-with-run-log (path seed append function)
  (if (null path)
      (funcall function nil)
      (with-open-file (stream path :direction :output
                                   :if-exists (if append :append :supersede)
                                   :if-does-not-exist :create
                                   :element-type 'character :external-format uiop:*utf-8-external-format*)
        (unless append
          (write-log-form stream (list :log 1 :seed seed)))
        (funcall function stream))))

(defmacro with-run-log ((var path &key seed append) &body body)
  "Run BODY with VAR bound to an output stream on the log PATH, or NIL."
  `(call-with-run-log ,path ,seed ,append (lambda (,var) ,@body)))

(defun condition-text (condition)
  "\"TYPE: message\" for CONDITION, or CONDITION itself if it is already a string."
  (if (stringp condition)
      condition
      (format nil "~A: ~A" (qualified-name (type-of condition)) (safe-condition-text condition))))

(defun printed-alist (alist)
  (mapcar (lambda (entry)
            (cons (if (stringp (car entry)) (plain-string (car entry)) (qualified-name (car entry)))
                  (if (stringp (cdr entry)) (plain-string (cdr entry)) (plain-string (safe-print (cdr entry))))))
          alist))

(defun trial-log-form (test trial)
  (list :trial
        :test (qualified-name (%test-name test))
        :index (%trial-index trial)
        :seed (%trial-seed trial)
        :status (%trial-status trial)
        :elapsed (float (%trial-elapsed trial) 1d0)
        :factors (printed-alist (%trial-factors trial))
        :events (printed-alist (%trial-events trial))
        :condition (and (%trial-condition trial) (plain-string (condition-text (%trial-condition trial))))))

(defun log-trial (context test trial)
  "Write TRIAL of TEST to the run's log, if it has one."
  (let ((stream (run-context-log context)))
    (when stream
      (write-log-form stream (trial-log-form test trial)))))

(defun read-run-log (path)
  "Read the log PATH.  Return its seed and a table from (test-name . index)
to the trial's plist, or NIL and NIL if there is no such file.  A form cut
short at the end (a run killed while writing) is ignored."
  (if (not (probe-file path))
      (values nil nil)
      (with-open-file (stream path :element-type 'character :external-format uiop:*utf-8-external-format*)
        (with-standard-io-syntax
          (let ((*read-eval* nil)
                (table (make-hash-table :test 'equal))
                (header (handler-case (read stream nil nil) (error () nil))))
            (unless (and (consp header) (eq (first header) :log) (eql (second header) 1)
                         (integerp (getf (cddr header) :seed)))
              (error 'invalid-argument :operator 'run :name :log :value path
                                       :expected "a log written by cl-falsify"))
            (loop for form = (handler-case (read stream nil :eof)
                               ;; Any read error ends the log: CCL and ECL signal
                               ;; errors that aren't READER-ERRORs for a missing package.
                               (error () :eof))
                  until (eq form :eof)
                  when (and (consp form) (eq (first form) :trial))
                    do (let ((plist (rest form)))
                         (setf (gethash (cons (getf plist :test) (getf plist :index)) table) plist)))
            (values (getf (cddr header) :seed) table))))))

(defun restored-trial (context test plan)
  "The trial PLAN (index seed factors) of TEST as read back from the log
being resumed, or NIL if it isn't there, has another seed, or exited."
  (let ((table (run-context-restored context)))
    (when table
      (let ((plist (gethash (cons (qualified-name (%test-name test)) (first plan)) table)))
        (when (and plist
                   (eql (getf plist :seed) (second plan))
                   (member (getf plist :status) '(:passed :failed :errored :skipped)))
          (%make-trial :index (first plan) :seed (second plan) :status (getf plist :status)
                       :elapsed (or (getf plist :elapsed) 0d0)
                       :factors (getf plist :factors) :events (getf plist :events)
                       :condition (getf plist :condition)
                       :phase (and (getf plist :condition) :body)
                       :restored t))))))
