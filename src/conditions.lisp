;;;; src/conditions.lisp
;;;;
;;;; The condition hierarchy.  Following robust programming (Bishop and
;;;; Elliott, "Robust Programming by Example"): misuse of the API signals a
;;;; specific, documented condition ("stupidity": if it can be called
;;;; wrongly, it will be), and internal invariants stay checked and report
;;;; themselves as framework bugs ("can't happen").

(in-package #:cl-falsify)

(define-condition falsify-condition (condition)
  ()
  (:documentation "The root of every condition cl-falsify signals."))

(define-condition falsify-error (falsify-condition error)
  ()
  (:documentation "Signalled when cl-falsify's API is used wrongly.  A test that fails
is not an error of this kind: failures are recorded as observations."))

(define-condition invalid-argument (falsify-error)
  ((operator :initarg :operator :reader invalid-argument-operator
             :documentation "The exported operator that was called.")
   (name :initarg :name :reader invalid-argument-name
         :documentation "The name of the argument that was wrong.")
   (value :initarg :value :reader invalid-argument-value
          :documentation "The value that was given.")
   (expected :initarg :expected :reader invalid-argument-expected
             :documentation "A string describing what was expected."))
  (:report (lambda (c stream)
             (format stream "~S: the argument ~A should be ~A, but it is ~S."
                     (invalid-argument-operator c) (invalid-argument-name c)
                     (invalid-argument-expected c) (invalid-argument-value c))))
  (:documentation "Signalled when an exported operator gets an argument it can't accept."))

(define-condition falsify-warning (falsify-condition warning)
  ()
  (:documentation "The root of the warnings cl-falsify signals."))

(define-condition falsify-internal-error (falsify-condition error)
  ((invariant :initarg :invariant :reader falsify-internal-error-invariant
              :documentation "The invariant that failed, as a form.")
   (details :initarg :details :initform nil :reader falsify-internal-error-details
            :documentation "A plist of values that help explain the failure."))
  (:report (lambda (c stream)
             (format stream "cl-falsify internal error: ~S does not hold~@[ (~{~S ~S~^, ~})~].~%~
                             This is a bug in cl-falsify, not in the code under test."
                     (falsify-internal-error-invariant c)
                     (falsify-internal-error-details c))))
  (:documentation "Signalled when one of cl-falsify's own invariants fails.  It is
reported as a bug in the framework, never as a failure of the code under test."))

;;; Internal helpers, used by the exported operators from step 2 on.

(defun check-argument (operator name value type expected)
  "Signal INVALID-ARGUMENT unless VALUE is of TYPE.  Offers USE-VALUE, so a
caller in the debugger can supply a better value.  Returns the value."
  (if (typep value type)
      value
      (restart-case (error 'invalid-argument :operator operator :name name
                                             :value value :expected expected)
        (use-value (new)
          :report "Supply a value to use instead."
          :interactive (lambda ()
                         (format *query-io* "~&Value to use (evaluated): ")
                         (finish-output *query-io*)
                         (list (eval (read *query-io*))))
          (check-argument operator name new type expected)))))

(defmacro invariant (form &rest details)
  "Signal FALSIFY-INTERNAL-ERROR unless FORM is true.  DETAILS is a plist
whose values are evaluated only when the invariant fails.  Invariants are
never compiled out."
  `(unless ,form
     (error 'falsify-internal-error :invariant ',form :details (list ,@details))))
