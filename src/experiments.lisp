;;;; src/experiments.lisp
;;;;
;;;; Factors, events and experiments.  The ideas follow CLIP (UMass EKSL,
;;;; 1994): independent variables with levels (written either as a list or
;;;; as a LOOP FOR clause), factorial combination, repeated trials, hooks
;;;; before and after each trial and the whole experiment, and events
;;;; collected from the code under test.  CLIP's code is licensed for
;;;; non-commercial use only and none of it is used here.

(in-package #:cl-falsify)

;;; Factors drawn inside a test

(defun record-factor (name value)
  "Record that the factor NAME took VALUE in the current trial, and return
VALUE; but if the trial overrides NAME (as delta debugging does), record and
return the override instead.  The value was drawn anyway, so the trial's
later draws are the same either way."
  (when *trial*
    (let ((override (assoc name (trial-state-overrides *trial*))))
      (when override (setf value (cdr override))))
    (push (cons name value) (trial-state-factors *trial*)))
  value)

(defmacro with-factors ((&rest bindings) &body body)
  "Bind each VAR to a value drawn from its generator (or list of levels),
in order, with the current trial's PRNG, and record it as a factor of the
trial.  BINDINGS are (VAR GENERATOR-FORM)."
  (dolist (b bindings)
    (unless (and (consp b) (definable-name-p (first b)) (consp (rest b)) (null (cddr b)))
      (error 'invalid-argument :operator 'with-factors :name 'binding :value b
                               :expected "(VARIABLE GENERATOR-FORM)")))
  `(let* ,(loop for (var form) in bindings
                collect `(,var (record-factor ',var (draw ,form))))
     ,@body))

;;; Events

(defun observe (name &optional (value t))
  "Record the event NAME with VALUE in the current trial, and return VALUE.
Outside a trial this only checks one special variable and returns VALUE, so
it can stay in the code under test."
  (when *trial*
    (check-argument 'observe 'name name '(and symbol (not null)) "a non-NIL symbol")
    (push (cons name value) (trial-state-events *trial*)))
  value)

;;; Experiments

(defstruct (experiment (:constructor %make-experiment) (:copier nil))
  (factors '() :read-only t)            ; ((name . levels-or-generator) ...), in order
  (design :factorial :read-only t)      ; :FACTORIAL or (:SAMPLED n)
  (before-trial nil :read-only t)       ; functions of the factor alist, or NIL
  (after-trial nil :read-only t)
  (before-experiment nil :read-only t)  ; functions of no arguments, or NIL
  (after-experiment nil :read-only t))

(defparameter +loop-prepositions+ '("FROM" "UPFROM" "DOWNFROM" "IN" "ACROSS" "BELOW" "UPTO")
  "Words that start a LOOP FOR clause in a factor's levels.")

(defun loop-clause-p (spec)
  (and (consp (rest spec)) (symbolp (second spec))
       (member (symbol-name (second spec)) +loop-prepositions+ :test #'string=)))

(defun factor-levels-form (spec)
  "The form that computes a factor's levels or generator from its SPEC:
(NAME FORM) or (NAME . LOOP-FOR-CLAUSE)."
  (unless (and (consp spec) (definable-name-p (first spec)) (consp (rest spec))
               (alexandria:proper-list-p spec))
    (error 'invalid-argument :operator 'defexperiment :name 'factor :value spec
                             :expected "(NAME FORM) or (NAME . LOOP-FOR-CLAUSE)"))
  (cond ((loop-clause-p spec)
         (let ((v (gensym "LEVEL")))
           `(loop for ,v ,@(rest spec) collect ,v)))
        ((null (cddr spec)) (second spec))
        (t (error 'invalid-argument :operator 'defexperiment :name 'factor :value spec
                                    :expected "(NAME FORM), or a LOOP FOR clause starting with FROM, IN, ACROSS, BELOW ..."))))

(defun valid-design-p (design)
  (or (eq design :factorial)
      (and (consp design) (eq (first design) :sampled) (consp (rest design))
           (typep (second design) '(integer 1)) (null (cddr design)))))

(defun make-experiment (factors &key (design :factorial) before-trial after-trial
                                     before-experiment after-experiment)
  (check-argument 'defexperiment :design design '(satisfies valid-design-p)
                  ":FACTORIAL or (:SAMPLED n) for a positive integer n")
  (dolist (f factors)
    (let ((levels (cdr f)))
      (unless (or (generator-p levels)
                  (and (consp levels) (alexandria:proper-list-p levels)))
        (error 'invalid-argument :operator 'defexperiment :name (car f) :value levels
                                 :expected "a non-empty list of levels, or a generator"))
      (when (and (eq design :factorial) (generator-p levels))
        (error 'invalid-argument :operator 'defexperiment :name (car f) :value levels
                                 :expected "a list of levels: a factorial design can't use a generator"))))
  (dolist (hook (list before-trial after-trial before-experiment after-experiment))
    (check-argument 'defexperiment 'hook hook '(or null function) "a function or NIL"))
  (%make-experiment :factors factors :design design :before-trial before-trial
                    :after-trial after-trial :before-experiment before-experiment
                    :after-experiment after-experiment))

(defun design-points (experiment prng)
  "The list of factor alists EXPERIMENT's design calls for, in run order.
Factorial: every combination, the first factor varying slowest.  Sampled:
N combinations, each factor drawn with PRNG."
  (let ((factors (experiment-factors experiment))
        (design (experiment-design experiment)))
    (if (eq design :factorial)
        (labels ((product (fs)
                   (if (null fs)
                       (list '())
                       (let ((rest (product (rest fs))))
                         (loop for level in (cdr (first fs))
                               append (loop for r in rest
                                            collect (cons (cons (car (first fs)) level) r)))))))
          (product factors))
        (loop repeat (second design)
              collect (loop for (name . levels) in factors
                            collect (cons name (draw levels prng)))))))

(defun factor-value (name)
  "The value of the factor NAME in the current trial."
  (let ((entry (and *trial* (assoc name (trial-state-factors *trial*)))))
    (unless entry
      (error 'invalid-argument :operator 'factor-value :name 'name :value name
                               :expected "a factor of the current trial"))
    (cdr entry)))

(defmacro defexperiment (name (&rest options) &body body)
  "Define the experiment NAME: a test whose BODY runs once per trial at each
point of a design over FACTORS, with each factor's name bound to its value.

OPTIONS are DEFTEST's (:SUITE :CLAIM :TAGS :SKIP :PENDING :FIXTURES
:EVIDENCE, and :TRIALS, here the trials at each point), plus:

  :FACTORS   ((NAME FORM) or (NAME . LOOP-FOR-CLAUSE) ...).  FORM gives a
             list of levels, or a generator (sampled designs only); a
             clause like (DEPTH FROM 1 TO 256 BY 8) gives levels as LOOP
             FOR would.
  :DESIGN    :FACTORIAL (every combination; the default) or (:SAMPLED N).
  :BEFORE-TRIAL, :AFTER-TRIAL
             Functions of the trial's factor alist, called inside each trial.
  :BEFORE-EXPERIMENT, :AFTER-EXPERIMENT
             Functions of no arguments, called once around all the trials."
  (check-name 'defexperiment name)
  (parse-options 'defexperiment options
                 '(:suite :claim :tags :skip :pending :fixtures :trials :evidence :factors :design
                   :before-trial :after-trial :before-experiment :after-experiment))
  (destructuring-bind (&key suite claim tags skip pending fixtures trials evidence factors (design :factorial)
                            before-trial after-trial before-experiment after-experiment)
      options
    (check-argument 'defexperiment :design design '(satisfies valid-design-p)
                    ":FACTORIAL or (:SAMPLED n) for a positive integer n (not evaluated)")
    (check-argument 'defexperiment :evidence evidence '(satisfies evidence-spec-p) +evidence-spec-description+)
    (unless (and (listp factors) (alexandria:proper-list-p factors))
      (error 'invalid-argument :operator 'defexperiment :name :factors :value factors
                               :expected "a list of factor specifications"))
    (let ((names (mapcar (lambda (f) (if (consp f) (first f) f)) factors)))
      (let ((forms (mapcar #'factor-levels-form factors)))
        (unless (= (length names) (length (remove-duplicates names)))
          (error 'invalid-argument :operator 'defexperiment :name :factors :value names
                                   :expected "distinct factor names"))
        `(register-test ',name
                        (flet ((,name ()
                                 (let ,(loop for n in names collect `(,n (factor-value ',n)))
                                   (declare (ignorable ,@names))
                                   ,@body)))
                          #',name)
                        :operator 'defexperiment
                        :suite ',suite :claim ,claim :tags ',tags :skip ,skip
                        :pending ,pending :fixtures ',fixtures :trials ,trials
                        :evidence ',evidence
                        :experiment (make-experiment
                                     (list ,@(loop for n in names for f in forms
                                                   collect `(cons ',n ,f)))
                                     :design ',design
                                     :before-trial ,before-trial :after-trial ,after-trial
                                     :before-experiment ,before-experiment
                                     :after-experiment ,after-experiment))))))
