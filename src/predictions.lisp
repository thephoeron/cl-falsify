;;;; src/predictions.lisp
;;;;
;;;; Expectations.  Each one records a PREDICTION: what was expected, what
;;;; happened, and whether the prediction held.  A failed prediction doesn't
;;;; stop the test; the test is falsified if any prediction failed.

(in-package #:cl-falsify)

(defvar *trial* nil
  "While a test body runs, the TRIAL-STATE collecting its predictions.")

(defstruct (trial-state (:copier nil))
  (predictions '())                     ; newest first
  (factors '())                         ; (name . value), newest first
  (events '())                          ; (name . value), newest first
  (overrides '())                       ; (name . value) used in place of drawn values
  (instrumented nil)                    ; true if an instrumentation was active when it began
  (coverage '())                        ; ((instrumentation . bits) ...), see coverage.lisp
  (own-exit nil))                       ; set when a cl-falsify restart leaves the trial

(defstruct (prediction (:constructor %make-prediction) (:copier nil) (:conc-name %prediction-))
  (kind nil :read-only t)
  (form nil :read-only t)
  (passed nil :read-only t)
  (expected nil :read-only t)
  (actual '() :read-only t)
  (description nil :read-only t))

(defmethod print-object ((p prediction) stream)
  (print-unreadable-object (p stream :type t)
    (format stream "~:[FAILED~;held~] ~S" (%prediction-passed p) (%prediction-kind p))))

(defun prediction-kind (p) (%prediction-kind p))
(defun prediction-form (p) (%prediction-form p))
(defun prediction-passed-p (p) (%prediction-passed p))
(defun prediction-expected (p) (%prediction-expected p))
(defun prediction-actual (p) (copy-list (%prediction-actual p)))
(defun prediction-description (p) (%prediction-description p))

(defun record-prediction (kind form passed &key expected actual description)
  "Record a prediction in the current trial, if there is one.  Returns
PASSED as T or NIL."
  (check-argument (find-symbol (symbol-name kind) '#:cl-falsify)
                  'description description '(or null string) "a string or NIL")
  (let ((passed (and passed t)))
    (when *trial*
      (push (%make-prediction :kind kind :form form :passed passed :expected expected
                              :actual (copy-list actual) :description description)
            (trial-state-predictions *trial*)))
    passed))

(defun function-call-form-p (form env)
  "True if FORM is a call to a function named by a symbol (not a macro or
special form), so its arguments can be evaluated and recorded."
  (and (consp form)
       (symbolp (car form))
       (car form)
       (not (special-operator-p (car form)))
       (not (macro-function (car form) env))
       (listp (cdr form))))

(defmacro expect (form &optional description &environment env)
  "Predict that FORM is true.  When FORM is a function call, its arguments
are evaluated once, in order, and recorded with the prediction.  Returns
T if the prediction held, NIL if not."
  (if (function-call-form-p form env)
      (let ((args (gensym "ARGS")))
        `(let ((,args (list ,@(cdr form))))
           (record-prediction :expect ',form (apply #',(car form) ,args)
                              :actual ,args :description ,description)))
      `(record-prediction :expect ',form ,form :description ,description)))

(defmacro expect-equal (expected form &key (test '#'equal) description)
  "Predict that FORM's value equals EXPECTED's under TEST (default EQUAL).
EXPECTED is evaluated first."
  (let ((e (gensym "EXPECTED")) (a (gensym "ACTUAL")))
    `(let* ((,e ,expected) (,a ,form))
       (record-prediction :expect-equal '(expect-equal ,expected ,form)
                          (funcall ,test ,e ,a)
                          :expected ,e :actual (list ,a) :description ,description))))

(defmacro expect-values (expected form &key (test '#'equal) description)
  "Predict that FORM returns exactly the values in the list EXPECTED,
compared one by one with TEST (default EQUAL)."
  (let ((e (gensym "EXPECTED")) (a (gensym "ACTUAL")) (f (gensym "TEST")))
    `(let* ((,e ,expected) (,a (multiple-value-list ,form)) (,f ,test))
       (record-prediction :expect-values '(expect-values ,expected ,form)
                          (and (listp ,e) (= (length ,e) (length ,a))
                               (every (lambda (x y) (funcall ,f x y)) ,e ,a))
                          :expected ,e :actual ,a :description ,description))))

(defun check-type-specifier (operator type)
  (check-argument operator 'type type '(or symbol cons) "a type specifier (not evaluated)"))

(defmacro expect-signals (type form &key description)
  "Predict that FORM signals a condition of TYPE (not evaluated), which is
then handled.  Any other serious condition from FORM is handled too and
recorded as what happened instead."
  (check-type-specifier 'expect-signals type)
  (let ((c (gensym "CONDITION")) (vals (gensym "VALUES")))
    `(handler-case (let ((,vals (multiple-value-list ,form)))
                     (record-prediction :expect-signals '(expect-signals ,type ,form) nil
                                        :expected ',type :actual (list :returned ,vals)
                                        :description ,description))
       (,type (,c)
         (record-prediction :expect-signals '(expect-signals ,type ,form) t
                            :expected ',type :actual (list ,c) :description ,description))
       (serious-condition (,c)
         (record-prediction :expect-signals '(expect-signals ,type ,form) nil
                            :expected ',type :actual (list ,c) :description ,description)))))

(defmacro expect-no-signal (form &key (type 'serious-condition) description)
  "Predict that FORM returns without signalling a condition of TYPE (not
evaluated; default SERIOUS-CONDITION).  A condition of TYPE is handled
and recorded."
  (check-type-specifier 'expect-no-signal type)
  (let ((c (gensym "CONDITION")) (vals (gensym "VALUES")))
    `(handler-case (let ((,vals (multiple-value-list ,form)))
                     (record-prediction :expect-no-signal '(expect-no-signal ,form) t
                                        :expected ',type :actual (list :returned ,vals)
                                        :description ,description))
       (,type (,c)
         (record-prediction :expect-no-signal '(expect-no-signal ,form) nil
                            :expected ',type :actual (list ,c) :description ,description)))))
