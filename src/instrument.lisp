;;;; src/instrument.lisp
;;;;
;;;; INSTRUMENTING: put probes into the branches of a system's functions,
;;;; run some code, and put the original definitions back.
;;;;
;;;; The source files are read again with the standard reader (and
;;;; *READ-EVAL* false), following IN-PACKAGE.  Each top-level DEFUN and
;;;; DEFMETHOD that is defined in the image gets a probe at its entry and in
;;;; each branch of the IF, WHEN, UNLESS, COND, CASE, TYPECASE (and their E-
;;;; and C- forms), AND, OR and HANDLER-CASE forms in its body.  Forms are
;;;; not macroexpanded: the walker enters only the positions a table says
;;;; are evaluated, so it never puts a probe into data.  Forms of a macro or
;;;; special operator the tables don't describe are left whole, and the
;;;; operator is recorded; DEFINE-EVALUATED-POSITIONS describes your own.
;;;;
;;;; A function's original object is kept and put back with
;;;; (SETF FDEFINITION); a method's original method object is kept and put
;;;; back with REMOVE-METHOD and ADD-METHOD.  The originals are restored in
;;;; an UNWIND-PROTECT, so also after an error or a non-local exit.

(in-package #:cl-falsify)

;;; The tables of evaluated positions
;;;
;;; A pattern describes the arguments of a form (its cdr), in order:
;;;   :FORM       one evaluated form
;;;   :SKIP       one element that isn't evaluated
;;;   :BODY       every remaining element is a form (declarations are left alone)
;;;   :SKIP-REST  the remaining elements aren't evaluated
;;;   :BINDINGS   one element, a LET-style list of VAR or (VAR [INIT-FORM])
;;;   (P ...)     one element that is a list, described by the pattern (P ...)
;;;   (:REPEAT P ...)  the elements P ... (each :FORM, :SKIP or a list), again
;;;               and again until the arguments run out
;;; Arguments left over when a pattern runs out are left alone.

(defparameter +standard-positions+
  '((progn :body) (prog1 :body) (prog2 :body) (locally :body) (tagbody :body)
    (unwind-protect :body) (catch :body) (multiple-value-call :body) (multiple-value-prog1 :body)
    (ignore-errors :body) (with-standard-io-syntax :body)
    (block :skip :body) (eval-when :skip :body)
    (return-from :skip :form) (return :form) (throw :form :form) (the :skip :form)
    (multiple-value-list :form) (nth-value :form :form) (multiple-value-setq :skip :form)
    (time :form) (step :form) (progv :form :form :body)
    (let :bindings :body) (let* :bindings :body) (prog :bindings :body) (prog* :bindings :body)
    (multiple-value-bind :skip :form :body) (destructuring-bind :skip :form :body)
    (with-slots :skip :form :body) (with-accessors :skip :form :body)
    (dolist (:skip :form :form) :body) (dotimes (:skip :form :form) :body)
    (do ((:repeat (:skip :form :form))) (:form :body) :body)
    (do* ((:repeat (:skip :form :form))) (:form :body) :body)
    (handler-bind ((:repeat (:skip :form))) :body)
    (restart-bind ((:repeat (:skip :body))) :body)
    (with-simple-restart (:skip :body) :body) (with-condition-restarts :form :form :body)
    (restart-case :form :skip-rest) (assert :form :skip-rest)
    (with-open-file (:skip :body) :body) (with-open-stream (:skip :form) :body)
    (with-output-to-string (:skip :body) :body) (with-input-from-string (:skip :body) :body)
    (with-hash-table-iterator (:skip :form) :body)
    (setq (:repeat :skip :form)) (psetq (:repeat :skip :form))
    (setf (:repeat :skip :form)) (psetf (:repeat :skip :form))
    (incf :skip :form) (decf :skip :form) (push :form :skip) (pushnew :form :skip-rest)
    (pop :skip-rest) (remf :skip-rest) (rotatef :skip-rest) (shiftf :skip-rest)
    (quote :skip-rest) (go :skip-rest) (load-time-value :skip-rest) (check-type :skip-rest)
    (declaim :skip-rest) (in-package :skip-rest))
  "The evaluated positions of the standard operators the walker enters by
pattern.  The branching operators, FUNCTION, LAMBDA, FLET, LABELS,
MACROLET, SYMBOL-MACROLET and simple LOOP are handled by the walker itself.
Places (in SETF and the like) are never entered.")

(defparameter +walked-operators+
  '(if when unless cond case ecase ccase typecase etypecase ctypecase and or handler-case
    function lambda flet labels macrolet symbol-macrolet loop declare)
  "The operators the walker handles itself.")

(defvar *evaluated-positions* (make-hash-table :test 'eq)
  "Patterns for operators outside COMMON-LISP, from DEFINE-EVALUATED-POSITIONS.")

(defun one-element-pattern-p (p)
  (or (member p '(:form :skip)) (and (consp p) (not (eq (car p) :repeat)) (valid-pattern-p p))))

(defun valid-pattern-p (pattern)
  "True if PATTERN is a list of pattern elements, with :BODY and :SKIP-REST last."
  (and (alexandria:proper-list-p pattern)
       (loop for (p . more) on pattern
             always (cond ((member p '(:form :skip :bindings)) t)
                          ((member p '(:body :skip-rest)) (null more))
                          ((and (consp p) (eq (car p) :repeat))
                           (and (alexandria:proper-list-p (cdr p)) (cdr p)
                                (every #'one-element-pattern-p (cdr p))))
                          ((consp p) (valid-pattern-p p))
                          (t nil)))))

(defun standard-pattern (operator)
  (let ((entry (assoc operator +standard-positions+ :test #'eq)))
    (and entry (values (cdr entry) t))))

(defmacro define-evaluated-positions (operator &rest pattern)
  "Describe the evaluated positions of the macro OPERATOR (not one of
COMMON-LISP's), so INSTRUMENTING can put probes into the branches inside its
forms.  PATTERN describes the macro's arguments; see the manual.  For
example, a macro used as (WITH-RETRIES (VAR COUNT-FORM) BODY...) is
described by ((:SKIP :FORM) :BODY).  Returns OPERATOR."
  (check-argument 'define-evaluated-positions 'operator operator '(and symbol (not null)) "a symbol")
  (when (eq (symbol-package operator) (find-package '#:common-lisp))
    (error 'invalid-argument :operator 'define-evaluated-positions :name 'operator :value operator
                             :expected "a symbol not in COMMON-LISP (cl-falsify describes those itself)"))
  (unless (valid-pattern-p pattern)
    (error 'invalid-argument :operator 'define-evaluated-positions :name 'pattern :value pattern
                             :expected "a pattern of :FORM, :SKIP, :BODY, :SKIP-REST, :BINDINGS, (:REPEAT ...) and lists"))
  `(progn (setf (gethash ',operator *evaluated-positions*) ',(copy-tree pattern))
          ',operator))

(defun evaluated-positions (operator)
  "The pattern describing OPERATOR's evaluated positions, and whether there
is one.  The operators the walker handles itself have the pattern :WALKED."
  (if (member operator +walked-operators+)
      (values :walked t)
      (multiple-value-bind (pattern found) (standard-pattern operator)
        (if found
            (values pattern t)
            (gethash operator *evaluated-positions*)))))

;;; The walker

(defstruct (walk (:copier nil))
  instrumentation definition file line package
  (locals '()))                         ; (name . :function or :macro), innermost first

(defun extend-walk (w names kind)
  (let ((new (copy-structure w)))
    (setf (walk-locals new) (append (mapcar (lambda (n) (cons n kind)) names) (walk-locals w)))
    new))

(defun short-text (w form)
  (let* ((text (let ((*package* (walk-package w))) (form-text form))))
    (if (> (length text) 60) (concatenate 'string (subseq text 0 57) "...") text)))

(defun probe (w kind &key operator ordinal form)
  "A new location of W's instrumentation, and the probe form that records it."
  (let* ((instr (walk-instrumentation w))
         (locations (%instrumentation-locations instr))
         (site (fill-pointer locations)))
    (vector-push-extend (%make-location :number site :instrumentation instr
                                        :definition (walk-definition w) :kind kind :operator operator
                                        :ordinal ordinal :form (if form (short-text w form) "")
                                        :file (walk-file w) :line (walk-line w))
                        locations)
    `(probe-hit ',instr ,site)))

(defun note-opaque (w operator)
  (pushnew operator (%instrumentation-opaque (walk-instrumentation w))))

(defun walk-form (form w)
  (cond
    ((atom form) form)
    ((not (alexandria:proper-list-p form)) form)
    ((and (consp (car form)) (eq (caar form) 'lambda))
     (cons (walk-lambda (car form) w) (walk-body (cdr form) w)))
    ((not (symbolp (car form))) form)
    (t
     (let* ((op (car form))
            (local (cdr (assoc op (walk-locals w)))))
       (case local
         (:macro form)
         (:function (cons op (walk-body (cdr form) w)))
         (t
          (multiple-value-bind (pattern found) (evaluated-positions op)
            (cond ((eq pattern :walked) (walk-special form w))
                  (found (cons op (walk-elements pattern (cdr form) w)))
                  ((or (special-operator-p op) (macro-function op))
                   (note-opaque w op)
                   form)
                  (t (cons op (walk-body (cdr form) w)))))))))))

(defun walk-body (forms w)
  (mapcar (lambda (f) (walk-form f w)) forms))

(defun walk-elements (pattern elements w)
  (cond
    ((or (null elements) (atom elements)) elements)
    ((null pattern) elements)
    (t
     (let ((p (first pattern)))
       (cond
         ((eq p :form) (cons (walk-form (car elements) w) (walk-elements (rest pattern) (cdr elements) w)))
         ((eq p :skip) (cons (car elements) (walk-elements (rest pattern) (cdr elements) w)))
         ((eq p :body) (if (alexandria:proper-list-p elements) (walk-body elements w) elements))
         ((eq p :skip-rest) elements)
         ((eq p :bindings)
          (cons (walk-bindings (car elements) w) (walk-elements (rest pattern) (cdr elements) w)))
         ((eq (car p) :repeat)
          (walk-elements (append (cdr p) pattern) elements w))
         (t (cons (if (alexandria:proper-list-p (car elements))
                      (walk-elements p (car elements) w)
                      (car elements))
                  (walk-elements (rest pattern) (cdr elements) w))))))))

(defun walk-bindings (bindings w)
  (if (alexandria:proper-list-p bindings)
      (mapcar (lambda (b)
                (if (and (consp b) (alexandria:proper-list-p b) (cdr b))
                    (list* (first b) (walk-form (second b) w) (cddr b))
                    b))
              bindings)
      bindings))

(defun walk-lambda (form w)
  "(LAMBDA lambda-list . body), with its body walked."
  (if (and (alexandria:proper-list-p form) (cdr form))
      (list* (first form) (second form) (walk-body (cddr form) w))
      form))

(defun probed-body (w body kind &rest probe-args)
  "BODY, an implicit progn, walked and with a probe in front."
  (cons (apply #'probe w kind probe-args) (walk-body body w)))

(defun default-clause-p (clause)
  (and (consp clause) (member (car clause) '(t otherwise))))

(defun walk-special (form w)
  (let ((op (car form)) (args (cdr form)))
    (flet ((well-formed (min &optional max)
             (and (>= (length args) min) (or (null max) (<= (length args) max)))))
      (case op
        (declare form)
        (if (if (well-formed 2 3)
                (destructuring-bind (test then &optional else) args
                  `(if ,(walk-form test w)
                       (progn ,(probe w :then :operator 'if :form test) ,(walk-form then w))
                       (progn ,(probe w :else :operator 'if :form test) ,(walk-form else w))))
                form))
        ((when unless)
         (if (well-formed 1)
             (let* ((test (first args))
                    (walked (walk-form test w))
                    (body `(progn ,@(probed-body w (rest args) :body :operator op :form test)))
                    (skipped `(progn ,(probe w :skipped :operator op :form test) nil)))
               (if (eq op 'when)
                   `(if ,walked ,body ,skipped)
                   `(if ,walked ,skipped ,body)))
             form))
        (cond
          (let ((clauses
                  (loop for clause in args for i from 1
                        collect (cond ((not (and (consp clause) (alexandria:proper-list-p clause))) clause)
                                      ((cdr clause)
                                       (list* (walk-form (car clause) w)
                                              (probed-body w (cdr clause) :clause :operator 'cond :ordinal i
                                                                                  :form (car clause))))
                                      (t (let ((g (gensym "TEST")))
                                           `((let ((,g ,(walk-form (car clause) w)))
                                               (if ,g
                                                   (progn ,(probe w :clause :operator 'cond :ordinal i
                                                                             :form (car clause))
                                                          ,g)
                                                   nil)))))))))
            (if (and args (consp (car (last args))) (eq (car (car (last args))) t))
                `(cond ,@clauses)
                `(cond ,@clauses (t ,(probe w :none :operator 'cond) nil)))))
        ((case ecase ccase typecase etypecase ctypecase)
         (if (well-formed 1)
             (let* ((key (if (member op '(ccase ctypecase)) (first args) (walk-form (first args) w)))
                    (clauses (loop for clause in (rest args) for i from 1
                                   collect (if (and (consp clause) (alexandria:proper-list-p clause))
                                               (list* (car clause)
                                                      (probed-body w (cdr clause) :clause :operator op :ordinal i
                                                                                          :form (car clause)))
                                               clause))))
               (if (and (member op '(case typecase))
                        (not (default-clause-p (car (last (rest args))))))
                   `(,op ,key ,@clauses (otherwise ,(probe w :none :operator op) nil))
                   `(,op ,key ,@clauses)))
             form))
        ((and or)
         (if args
             `(,op ,(walk-form (first args) w)
                   ,@(loop for operand in (rest args) for i from 2
                           collect `(progn ,(probe w :operand :operator op :ordinal i :form operand)
                                           ,(walk-form operand w))))
             form))
        (handler-case
         (if (well-formed 1)
             `(handler-case ,(walk-form (first args) w)
                ,@(loop for clause in (rest args)
                        collect (if (and (consp clause) (alexandria:proper-list-p clause) (cdr clause))
                                    (destructuring-bind (type lambda-list &rest body) clause
                                      (multiple-value-bind (forms declarations) (alexandria:parse-body body)
                                        `(,type ,lambda-list ,@declarations
                                                ,(probe w :handler :operator 'handler-case :form type)
                                                ,@(walk-body forms w))))
                                    clause)))
             form))
        (function
         (if (and (well-formed 1 1) (consp (first args)) (eq (car (first args)) 'lambda))
             `(function ,(walk-lambda (first args) w))
             form))
        (lambda (walk-lambda form w))
        ((flet labels)
         (if (and (well-formed 1) (alexandria:proper-list-p (first args)) (every #'consp (first args)))
             (let* ((names (mapcar #'car (first args)))
                    (inner (extend-walk w names :function))
                    (definitions (if (eq op 'labels) inner w)))
               `(,op ,(mapcar (lambda (def)
                                (if (and (alexandria:proper-list-p def) (cdr def))
                                    (list* (first def) (second def) (walk-body (cddr def) definitions))
                                    def))
                              (first args))
                     ,@(walk-body (rest args) inner)))
             form))
        (macrolet
         (if (and (well-formed 1) (alexandria:proper-list-p (first args)) (every #'consp (first args)))
             `(macrolet ,(first args)
                ,@(walk-body (rest args) (extend-walk w (mapcar #'car (first args)) :macro)))
             form))
        (symbol-macrolet
         (if (well-formed 1) `(symbol-macrolet ,(first args) ,@(walk-body (rest args) w)) form))
        (loop
          ;; Only the simple LOOP, whose arguments are all compound forms.
          (if (every #'consp args)
              `(loop ,@(walk-body args w))
              (progn (note-opaque w 'loop) form)))
        (t (invariant nil :operator op))))))

;;; Definitions

(define-condition instrumentation-error (falsify-error)
  ((source :initarg :source :initform nil :reader instrumentation-error-source
           :documentation "The file or system concerned, or NIL.")
   (definition :initarg :definition :initform nil :reader instrumentation-error-definition
               :documentation "The name of the definition concerned, or NIL.")
   (reason :initarg :reason :reader instrumentation-error-reason
           :documentation "A string saying what went wrong."))
  (:report (lambda (c stream)
             (format stream "INSTRUMENTING: ~@[~A~]~:[~;, ~]~@[~A~]: ~A"
                     (and (instrumentation-error-definition c) (safe-print (instrumentation-error-definition c)))
                     (and (instrumentation-error-definition c) (instrumentation-error-source c))
                     (let ((s (instrumentation-error-source c)))
                       (and s (if (pathnamep s) (namestring s) (safe-print s))))
                     (instrumentation-error-reason c))))
  (:documentation "Signalled when INSTRUMENTING can't read a source, can't install an
instrumented definition, or can't put an original back.  Nothing is left
instrumented when it is signalled, except as its reason says."))

(defun function-name-p (x)
  (or (and (symbolp x) x)
      (and (consp x) (eq (car x) 'setf) (consp (cdr x)) (symbolp (cadr x)) (cadr x) (null (cddr x)))))

(defun block-name (name) (if (consp name) (second name) name))

(defun instrument-defun (form w)
  "The plan to instrument the DEFUN FORM: (:FUNCTION name lambda-form)."
  (destructuring-bind (name lambda-list &rest body) (cdr form)
    (multiple-value-bind (forms declarations) (alexandria:parse-body body :documentation t)
      (list :function name
            `(lambda ,lambda-list ,@declarations
               (block ,(block-name name) ,(probe w :entry) ,@(walk-body forms w)))))))

(defun instrument-defmethod (form w)
  "The plan to instrument the DEFMETHOD FORM: (:METHOD name defmethod-form)."
  (destructuring-bind (name &rest more) (cdr form)
    (let* ((qualifiers (loop for x in more until (listp x) collect x))
           (rest (nthcdr (length qualifiers) more))
           (lambda-list (first rest)))
      (multiple-value-bind (forms declarations documentation) (alexandria:parse-body (rest rest) :documentation t)
        (list :method name
              `(defmethod ,name ,@qualifiers ,lambda-list ,@(and documentation (list documentation)) ,@declarations
                 ,(probe w :entry) ,@(walk-body forms w)))))))

(defun definition-form-p (form)
  (and (consp form) (member (car form) '(defun defmethod)) (alexandria:proper-list-p form)
       (function-name-p (second form))
       (if (eq (car form) 'defun)
           (and (cddr form) (listp (third form)))
           (some #'listp (cddr form)))))

(defun skip-definition (instr name reason)
  (push (cons name reason) (%instrumentation-skipped instr))
  nil)

(defun definition-plan (instr form functions file line package)
  "A plan for the definition FORM, or NIL (recorded) if it can't or needn't
be instrumented."
  (let ((name (second form)))
    (cond
      ((and functions (not (member name functions :test #'equal))) nil)
      ((not (fboundp name)) (skip-definition instr name "not defined in the image"))
      ((and (symbolp name) (or (macro-function name) (special-operator-p name)))
       (skip-definition instr name "a macro or special operator in the image"))
      ((and (eq (car form) 'defun) (typep (fdefinition name) 'generic-function))
       (skip-definition instr name "a generic function in the image, defined here by DEFUN"))
      ((and (eq (car form) 'defmethod) (not (typep (fdefinition name) 'generic-function)))
       (skip-definition instr name "not a generic function in the image"))
      (t
       (let ((w (make-walk :instrumentation instr :definition name :file file :line line :package package)))
         (if (eq (car form) 'defun)
             (instrument-defun form w)
             (instrument-defmethod form w)))))))

(defun skip-comments (stream)
  "Skip whitespace and ; comments, leaving STREAM at the next form."
  (loop for c = (peek-char t stream nil nil)
        while (and c (char= c #\;))
        do (read-line stream nil nil)))

(defun file-plans (instr path functions)
  "Read the file PATH and return the plans for its definitions, in order."
  (let ((text (handler-case (uiop:read-file-string path)
                (error (c) (error 'instrumentation-error :source path
                                                         :reason (format nil "can't read the file (~A)" (safe-condition-text c))))))
        (plans '()))
    (with-standard-io-syntax
      (let ((*read-eval* nil)
            (*package* (find-package '#:common-lisp-user)))
        (with-input-from-string (s text)
          (labels ((top (form line)
                     (cond ((not (consp form)))
                           ((and (eq (car form) 'in-package) (consp (cdr form)))
                            (setf *package* (or (find-package (second form))
                                                (error 'instrumentation-error :source path
                                                                              :reason (format nil "the package ~A doesn't exist"
                                                                                              (second form))))))
                           ((and (eq (car form) 'progn) (alexandria:proper-list-p form))
                            (dolist (f (cdr form)) (top f line)))
                           ((and (eq (car form) 'eval-when) (alexandria:proper-list-p form) (cdr form))
                            (dolist (f (cddr form)) (top f line)))
                           ((definition-form-p form)
                            (let ((plan (definition-plan instr form functions path line *package*)))
                              (when plan (push plan plans)))))))
            (loop
              (skip-comments s)
              (let* ((start (file-position s))
                     (form (handler-case (read s nil s)
                             (error (c) (error 'instrumentation-error
                                               :source path
                                               :reason (format nil "can't read the form at line ~D (~A)"
                                                               (1+ (count #\Newline text :end start))
                                                               (safe-condition-text c)))))))
                (when (eq form s) (return))
                (top form (1+ (count #\Newline text :end start)))))))))
    (nreverse plans)))

(defun source-files (source)
  "The files SOURCE names: a pathname is a file; a string or symbol is an
ASDF system, whose Lisp source files are read in the order it lists them."
  (etypecase source
    (pathname
     (unless (probe-file source)
       (error 'instrumentation-error :source source :reason "no such file"))
     (list source))
    ((or string symbol)
     (let ((system (and (find-package '#:asdf) (uiop:symbol-call '#:asdf '#:find-system source nil))))
       (unless system
         (error 'instrumentation-error :source source :reason "no such ASDF system (use a pathname for a file)"))
       (let ((source-file (find-class (uiop:find-symbol* '#:cl-source-file '#:asdf)))
             (parent (find-class (uiop:find-symbol* '#:parent-component '#:asdf))))
         (labels ((walk (c)
                    (cond ((typep c source-file) (list (uiop:symbol-call '#:asdf '#:component-pathname c)))
                          ((typep c parent)
                           (mapcan #'walk (copy-list (uiop:symbol-call '#:asdf '#:component-children c))))
                          (t '()))))
           (walk system)))))))

(defun compile-quietly (form)
  "Compile FORM, a lambda expression, with warnings muffled: they belong to
the code under test, which was compiled once already."
  (handler-bind ((warning #'muffle-warning))
    (values (compile nil form))))

(defun install-plan (plan)
  "Install PLAN and return a function that puts the original back."
  (destructuring-bind (kind name form) plan
    (ecase kind
      (:function
       (let ((original (fdefinition name))
             (new (compile-quietly form)))
         (setf (fdefinition name) new)
         (lambda () (setf (fdefinition name) original))))
      (:method
       (let* ((gf (fdefinition name))
              (before (copy-list (c2mop:generic-function-methods gf))))
         ;; On LispWorks, DEFMETHOD records where the method was defined, and
         ;; the record would outlive the restore; the original's is left alone.
         (let (#+lispworks (dspec:*record-source-files* nil))
           (handler-bind ((warning #'muffle-warning))
             (funcall (compile-quietly `(lambda () ,form)))))
         (let* ((after (c2mop:generic-function-methods gf))
                (added (set-difference after before))
                (replaced (set-difference before after)))
           (unless (and (= 1 (length added)) (= 1 (length replaced)))
             ;; The source doesn't match the image: undo it at once.
             (dolist (m added) (remove-method gf m))
             (dolist (m replaced) (add-method gf m))
             (error 'instrumentation-error :definition name
                                           :reason "the method in the source isn't one defined in the image"))
           (let ((new (first added)) (old (first replaced)))
             (lambda () (remove-method gf new) (add-method gf old)))))))))

(defun normalize-sources (sources)
  (let ((list (if (and (listp sources) sources) sources (list sources))))
    (dolist (s list)
      (check-argument 'instrumenting 'sources s '(or pathname string (and symbol (not null)))
                      "a pathname, or a string or symbol naming an ASDF system"))
    list))

(defun call-with-instrumentation (sources thunk &key functions)
  "Instrument the definitions in SOURCES (see INSTRUMENTING), call THUNK,
and put the original definitions back.  Returns THUNK's values."
  (check-argument 'instrumenting :functions functions '(and list (satisfies alexandria:proper-list-p))
                  "a list of function names")
  (let* ((instr (%make-instrumentation))
         (plans (loop for source in (normalize-sources sources)
                      nconc (loop for file in (source-files source)
                                  nconc (file-plans instr file functions))))
         (restorers '()))
    ;; A definition that appears twice: the later one is what the image has.
    (let ((kept '()))
      (dolist (p (reverse plans))
        (if (and (eq (first p) :function) (find (second p) kept :key #'second :test #'equal))
            (skip-definition instr (second p) "defined again later in the sources")
            (push p kept)))
      (setf plans kept))
    (unwind-protect
         (progn
           (dolist (plan plans)
             (push (handler-case (install-plan plan)
                     (instrumentation-error (c) (error c))
                     (error (c) (error 'instrumentation-error :definition (second plan)
                                                              :reason (format nil "can't install it (~A)"
                                                                              (safe-condition-text c)))))
                   restorers)
             (push (second plan) (%instrumentation-definitions instr)))
           (setf (%instrumentation-definitions instr) (reverse (%instrumentation-definitions instr))
                 (%instrumentation-active instr) t)
           (let ((*instrumentations* (cons instr *instrumentations*)))
             (funcall thunk)))
      (setf (%instrumentation-active instr) nil)
      (let ((failures '()))
        (dolist (r restorers)
          (handler-case (funcall r)
            (error (c) (push (safe-condition-text c) failures))))
        (when failures
          (error 'instrumentation-error
                 :reason (format nil "~D original~:P couldn't be put back: ~{~A~^; ~}"
                                 (length failures) (reverse failures))))))))

(defmacro instrumenting ((sources &key functions) &body body)
  "Run BODY with probes in the definitions read from SOURCES, then put the
original definitions back, whether BODY returns or exits.  SOURCES is
evaluated: a pathname (a file), a string or symbol (an ASDF system), or a
list of them.  FUNCTIONS, if given, lists the names of the only
definitions to instrument.  Trials that run inside BODY record the
locations they reach (TRIAL-COVERAGE).  Returns BODY's values."
  `(call-with-instrumentation ,sources (lambda () ,@body) :functions ,functions))

(defun current-instrumentation ()
  "The innermost active instrumentation, or NIL outside INSTRUMENTING."
  (first *instrumentations*))

(defun instrumentation-locations (instr)
  "The locations INSTR has probes for, by number."
  (check-argument 'instrumentation-locations 'instrumentation instr 'instrumentation "an instrumentation")
  (coerce (%instrumentation-locations instr) 'list))

(defun instrumentation-definitions (instr)
  "The names of the definitions INSTR instrumented, in source order."
  (check-argument 'instrumentation-definitions 'instrumentation instr 'instrumentation "an instrumentation")
  (copy-list (%instrumentation-definitions instr)))

(defun instrumentation-skipped (instr)
  "The definitions INSTR found but didn't instrument, as (name . reason), in
source order."
  (check-argument 'instrumentation-skipped 'instrumentation instr 'instrumentation "an instrumentation")
  (reverse (%instrumentation-skipped instr)))

(defun instrumentation-opaque-operators (instr)
  "The macros and special operators whose forms INSTR left whole, because
no table describes their evaluated positions."
  (check-argument 'instrumentation-opaque-operators 'instrumentation instr 'instrumentation "an instrumentation")
  (reverse (%instrumentation-opaque instr)))

(defun location-instrumentation (l)
  "The instrumentation L belongs to."
  (check-argument 'location-instrumentation 'location l 'location "a location")
  (%location-instrumentation l))
