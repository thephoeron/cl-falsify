;;;; tests/bootstrap.lisp
;;;;
;;;; The bootstrap harness: plain Common Lisp, no use of cl-falsify's own
;;;; runner, so it can check the core before the rest of the suite trusts
;;;; it.  A group is a named function of checks.  An error escaping a group
;;;; counts as one failed check, so one broken group can't hide the others.

(in-package #:cl-falsify/tests)

(defvar *groups* '()
  "Bootstrap groups as (name . function), in definition order.")

(defvar *results* nil
  "While a group runs, a list of (description passed detail).")

(defmacro define-bootstrap-group (name &body body)
  "Define (or redefine) a bootstrap group NAME whose BODY makes checks."
  `(progn
     (let ((entry (assoc ',name *groups*)))
       (if entry
           (setf (cdr entry) (lambda () ,@body))
           (setf *groups* (append *groups* (list (cons ',name (lambda () ,@body)))))))
     ',name))

(defun record (description passed &optional detail)
  (push (list description passed detail) *results*)
  passed)

(defmacro check (description form)
  "Record whether FORM is true.  A serious condition from FORM is a failure."
  `(handler-case (record ,description (and ,form t) ',form)
     (serious-condition (c)
       (record ,description nil (format nil "~S signalled ~A: ~A" ',form (type-of c) c)))))

(defmacro check-on (feature description form)
  "Like CHECK, but only on the implementation whose *FEATURES* holds
FEATURE.  For probes that record one implementation's behaviour, which
the standard leaves open and other implementations do differently."
  `(when (member ,feature *features*)
     (check ,description ,form)))

(defmacro check-signals (description type form)
  "Record whether FORM signals a condition of TYPE."
  `(handler-case (progn ,form
                        (record ,description nil (format nil "~S signalled nothing" ',form)))
     (,type () (record ,description t))
     (serious-condition (c)
       (record ,description nil
               (format nil "~S signalled ~A, not ~S" ',form (type-of c) ',type)))))

(defun run-bootstrap (&key (stream *standard-output*) errorp)
  "Run every bootstrap group.  Print each failure and a summary to STREAM.
Return the number of passed and failed checks as two values.  With
ERRORP, signal an error if any check failed (used by ASDF's TEST-OP)."
  (let ((passed 0) (failed 0))
    (dolist (group *groups*)
      (let ((*results* '()))
        (handler-case (funcall (cdr group))
          (serious-condition (c)
            (record (format nil "group ~S ran to the end" (car group)) nil
                    (format nil "~A: ~A" (type-of c) c))))
        (dolist (r (reverse *results*))
          (destructuring-bind (description ok detail) r
            (if ok
                (incf passed)
                (progn (incf failed)
                       (format stream "~&FAILED ~S: ~A~@[~%       ~A~]~%"
                               (car group) description detail)))))))
    (format stream "~&Bootstrap: ~D passed, ~D failed, in ~D group~:P.~%"
            passed failed (length *groups*))
    (when (and errorp (plusp failed))
      (error "cl-falsify bootstrap: ~D check~:P failed." failed))
    (values passed failed)))
