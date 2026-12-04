;;;; src/registry.lisp
;;;;
;;;; Suites, tests and named fixtures.  The tables are internal: callers
;;;; see them only through the exported functions, which return fresh
;;;; lists ("dangerous implements": don't expose internals).

(in-package #:cl-falsify)

(defvar *tests* (make-hash-table :test 'eq) "Test name -> TEST.")
(defvar *suites* (make-hash-table :test 'eq) "Suite name -> SUITE.")
(defvar *fixtures* (make-hash-table :test 'eq) "Fixture name -> function of a continuation.")
(defvar *definition-counter* 0 "Increases with every definition, to keep definition order.")
(defvar *current-run* nil "The REPORT of the run in progress, or NIL.")

(define-condition definition-during-run (falsify-error)
  ((kind :initarg :kind :reader definition-during-run-kind)
   (name :initarg :name :reader definition-during-run-name))
  (:report (lambda (c stream)
             (format stream "Can't define the ~(~A~) ~S while tests are running.~%~
                             Define tests at top level, before running them."
                     (definition-during-run-kind c) (definition-during-run-name c))))
  (:documentation "Signalled when a suite, test or fixture is defined while a run is in progress."))

(define-condition suite-changed (falsify-warning)
  ((name :initarg :name :reader suite-changed-name)
   (old :initarg :old :reader suite-changed-old)
   (new :initarg :new :reader suite-changed-new))
  (:report (lambda (c stream)
             (format stream "Redefining the test ~S moves it from the suite ~S to ~S."
                     (suite-changed-name c) (suite-changed-old c) (suite-changed-new c))))
  (:documentation "Signalled when a test is redefined in a different suite."))

(defstruct (suite (:constructor %make-suite) (:copier nil) (:conc-name %suite-))
  (name nil :read-only t)
  (parent nil :read-only t)
  (documentation nil :read-only t)
  (fixtures '() :read-only t)
  (order 0 :read-only t))

(defstruct (test (:constructor %make-test) (:copier nil) (:conc-name %test-))
  (name nil :read-only t)
  (suite nil :read-only t)
  (claim nil :read-only t)
  (tags '() :read-only t)
  (skip nil :read-only t)
  (pending nil :read-only t)
  (fixtures '() :read-only t)
  (function nil :read-only t)
  (trials nil :read-only t)              ; NIL (the run decides) or a positive integer
  (experiment nil :read-only t)          ; NIL, or an EXPERIMENT (src/experiments.lisp)
  (evidence '() :read-only t)            ; the evidence asked for: (:CONFIDENCE c :MAX-FAILURE-RATE r)
  (order 0 :read-only t))

(defmethod print-object ((s suite) stream)
  (print-unreadable-object (s stream :type t)
    (prin1 (%suite-name s) stream)))

(defmethod print-object ((s test) stream)
  (print-unreadable-object (s stream :type t)
    (prin1 (%test-name s) stream)))

;;; Exported readers.  Lists are copied out.

(defun suite-name (suite) (%suite-name suite))
(defun suite-parent (suite) (%suite-parent suite))
(defun suite-documentation (suite) (%suite-documentation suite))
(defun suite-fixtures (suite) (copy-list (%suite-fixtures suite)))
(defun test-name (test) (%test-name test))
(defun test-suite (test) (%test-suite test))
(defun test-claim (test) (%test-claim test))
(defun test-tags (test) (copy-list (%test-tags test)))
(defun test-skip (test) (%test-skip test))
(defun test-pending (test) (%test-pending test))
(defun test-fixtures (test) (copy-list (%test-fixtures test)))
(defun test-trials (test) (%test-trials test))
(defun test-experiment-p (test) (and (%test-experiment test) t))
(defun test-evidence (test) (copy-list (%test-evidence test)))

;;; Validation, used at macroexpansion time and by the registration functions.

(defun definable-name-p (x)
  (and x (symbolp x) (not (keywordp x)) (not (eq x t))))

(defun check-name (operator x)
  (check-argument operator 'name x '(satisfies definable-name-p)
                  "a non-NIL, non-keyword symbol"))

(defun symbol-list-p (x)
  (and (listp x) (every #'definable-name-p x)))

(defun reason-p (x)
  (or (null x) (eq x t) (stringp x)))

(defun evidence-spec-p (x)
  "True for a plist with only :CONFIDENCE and :MAX-FAILURE-RATE, each at
most once, each a real strictly between 0 and 1."
  (and (listp x) (evenp (length x)) (alexandria:proper-list-p x)
       (loop for (key value) on x by #'cddr
             always (and (member key '(:confidence :max-failure-rate))
                         (realp value) (< 0 value 1)))
       (loop for (key) on x by #'cddr
             for seen = (list key) then (cons key seen)
             never (member key (rest seen)))))

(defparameter +evidence-spec-description+
  "a plist of :CONFIDENCE and :MAX-FAILURE-RATE, each a real strictly between 0 and 1")

(defun parse-options (operator options allowed)
  "Check that OPTIONS is a plist whose keys are in ALLOWED, each at most once."
  (check-argument operator 'options options '(and list (satisfies plistp)) "a property list")
  (let ((seen '()))
    (loop for (key) on options by #'cddr
          do (check-argument operator key key `(member ,@allowed)
                             (format nil "one of the options ~{~S~^, ~}" allowed))
             (when (member key seen)
               (error 'invalid-argument :operator operator :name key :value options
                                        :expected "each option given at most once"))
             (push key seen)))
  options)

(defun plistp (x)
  (and (listp x) (evenp (length x))))

(defun check-not-running (kind name)
  (when *current-run*
    (error 'definition-during-run :kind kind :name name)))

;;; Suites

(defun register-suite (name &key parent documentation fixtures)
  (check-name 'defsuite name)
  (check-not-running :suite name)
  (when parent
    (check-argument 'defsuite 'parent parent '(satisfies definable-name-p)
                    "the name of a suite, or NIL")
    (unless (gethash parent *suites*)
      (error 'invalid-argument :operator 'defsuite :name 'parent :value parent
                               :expected "the name of a suite defined earlier"))
    (loop for p = parent then (%suite-parent (gethash p *suites*))
          while p
          when (eq p name)
            do (error 'invalid-argument :operator 'defsuite :name 'parent :value parent
                                        :expected (format nil "a suite that isn't ~S or inside it" name))))
  (check-argument 'defsuite 'documentation documentation '(or null string) "a string or NIL")
  (check-argument 'defsuite 'fixtures fixtures '(satisfies symbol-list-p) "a list of fixture names")
  (let ((old (gethash name *suites*)))
    (setf (gethash name *suites*)
          (%make-suite :name name :parent parent :documentation documentation
                       :fixtures (copy-list fixtures)
                       :order (if old (%suite-order old) (incf *definition-counter*)))))
  name)

(defmacro defsuite (name &rest options)
  "Define the suite NAME.  OPTIONS: :PARENT (a suite defined earlier),
:DOCUMENTATION (a string) and :FIXTURES (fixture names, applied around
every test in the suite and its sub-suites).  Redefining a suite keeps its
place in the run order."
  (check-name 'defsuite name)
  (parse-options 'defsuite options '(:parent :documentation :fixtures))
  (destructuring-bind (&key parent documentation fixtures) options
    `(register-suite ',name :parent ',parent :documentation ,documentation
                            :fixtures ',fixtures)))

(defun find-suite (name &optional (errorp t))
  "The suite named NAME, or NIL (or an error, with ERRORP) if there is none."
  (or (gethash name *suites*)
      (and errorp
           (error 'invalid-argument :operator 'find-suite :name 'name :value name
                                    :expected "the name of a defined suite"))))

(defun remove-suite (name)
  "Remove the suite NAME, its tests and its sub-suites.  Returns true if it existed."
  (check-not-running :suite name)
  (when (gethash name *suites*)
    (dolist (child (loop for s being the hash-values of *suites*
                         when (eq (%suite-parent s) name) collect (%suite-name s)))
      (remove-suite child))
    (loop for test being the hash-values of *tests*
          when (eq (%test-suite test) name) do (remhash (%test-name test) *tests*))
    (remhash name *suites*)
    t))

;;; Tests

(defun register-test (name function &key suite claim tags skip pending fixtures trials experiment
                                          evidence (operator 'deftest))
  (check-name operator name)
  (check-not-running :test name)
  (check-argument operator 'function function 'function "a function")
  (when suite (find-suite suite))
  (check-argument operator :claim claim '(or null string) "a string or NIL")
  (check-argument operator :tags tags '(satisfies symbol-list-p) "a list of non-keyword symbols")
  (check-argument operator :skip skip '(satisfies reason-p) "T, NIL or a string giving the reason")
  (check-argument operator :pending pending '(satisfies reason-p) "T, NIL or a string giving the reason")
  (check-argument operator :fixtures fixtures '(satisfies symbol-list-p) "a list of fixture names")
  (check-argument operator :trials trials '(or null (integer 1)) "a positive integer or NIL")
  (check-argument operator :evidence evidence '(satisfies evidence-spec-p) +evidence-spec-description+)
  (let ((old (gethash name *tests*)))
    (setf (gethash name *tests*)
          (%make-test :name name :suite suite :claim claim :tags (copy-list tags)
                      :skip skip :pending pending :fixtures (copy-list fixtures)
                      :function function :trials trials :experiment experiment
                      :evidence (copy-list evidence)
                      :order (if old (%test-order old) (incf *definition-counter*))))
    ;; After the change, so a handler that unwinds can't leave it half done.
    (when (and old (not (eq (%test-suite old) suite)))
      (warn 'suite-changed :name name :old (%test-suite old) :new suite)))
  name)

(defmacro deftest (name (&rest options) &body body)
  "Define the test NAME, whose BODY makes predictions with EXPECT and its
relatives.  OPTIONS: :SUITE (a suite defined earlier), :CLAIM (a string:
what the test claims), :TAGS (symbols), :SKIP and :PENDING (T or a reason
string; the body isn't run), :FIXTURES (fixture names) and :TRIALS (how
many times to run it; by default the run's :TRIALS, or 1) and :EVIDENCE
(not evaluated: a plist of :CONFIDENCE and :MAX-FAILURE-RATE, the evidence
a passing verdict needs; see RUN).  Within BODY,
(RETURN-FROM NAME) ends the test normally.  Redefining a test keeps its
place in the run order."
  (check-name 'deftest name)
  (parse-options 'deftest options '(:suite :claim :tags :skip :pending :fixtures :trials :evidence))
  (destructuring-bind (&key suite claim tags skip pending fixtures trials evidence) options
    (check-argument 'deftest :evidence evidence '(satisfies evidence-spec-p) +evidence-spec-description+)
    `(register-test ',name (flet ((,name () ,@body)) #',name)
                    :suite ',suite :claim ,claim :tags ',tags :skip ,skip
                    :pending ,pending :fixtures ',fixtures :trials ,trials
                    :evidence ',evidence)))

(defun find-test (name &optional (errorp t))
  "The test named NAME, or NIL (or an error, with ERRORP) if there is none."
  (or (gethash name *tests*)
      (and errorp
           (error 'invalid-argument :operator 'find-test :name 'name :value name
                                    :expected "the name of a defined test"))))

(defun remove-test (name)
  "Remove the test NAME.  Returns true if it existed."
  (check-not-running :test name)
  (remhash name *tests*))

(defun list-tests (&optional suite)
  "The tests of SUITE and its sub-suites, in run order; with no SUITE,
every test, in definition order.  A fresh list."
  (if suite
      (collect-suite-tests (find-suite suite))
      (sort (loop for test being the hash-values of *tests* collect test) #'< :key #'%test-order)))

(defun list-suites ()
  "Every suite, in definition order.  A fresh list."
  (sort (loop for s being the hash-values of *suites* collect s) #'< :key #'%suite-order))

(defun collect-suite-tests (suite)
  "SUITE's own tests in definition order, then each sub-suite's, in definition order."
  (let ((name (%suite-name suite)))
    (append (sort (loop for test being the hash-values of *tests*
                        when (eq (%test-suite test) name) collect test)
                  #'< :key #'%test-order)
            (loop for child in (sort (loop for s being the hash-values of *suites*
                                           when (eq (%suite-parent s) name) collect s)
                                     #'< :key #'%suite-order)
                  append (collect-suite-tests child)))))

;;; Fixtures

(defun register-fixture (name function)
  (check-name 'deffixture name)
  (check-not-running :fixture name)
  (check-argument 'deffixture 'function function 'function "a function")
  (setf (gethash name *fixtures*) function)
  name)

(defmacro deffixture (name (continuation) &body body)
  "Define the fixture NAME.  BODY runs around each test that uses it, with
CONTINUATION bound to a function of no arguments that runs the rest (the
inner fixtures and the test body).  Call it exactly once, usually inside
LET or UNWIND-PROTECT:

  (deffixture fresh-table (run)
    (let ((*table* (make-hash-table)))
      (funcall run)))"
  (check-name 'deffixture name)
  (check-argument 'deffixture 'continuation continuation '(satisfies definable-name-p)
                  "a variable name")
  `(register-fixture ',name (lambda (,continuation) ,@body)))

(defun fixtures-for (test)
  "The fixture names around TEST, outermost first: the root suite's, then
each sub-suite's down to TEST's own suite, then TEST's own."
  (let ((chain '()))
    (loop for s = (%test-suite test) then (%suite-parent (find-suite s))
          while s do (push s chain))
    (append (loop for s in chain append (%suite-fixtures (find-suite s)))
            (%test-fixtures test))))
