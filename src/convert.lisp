;;;; src/convert.lisp
;;;;
;;;; Converting other frameworks' test files from source text.  So far only
;;;; Parachute (Shinmera; zlib).  Parachute is never loaded: its files are
;;;; read with a stub package named PARACHUTE that exports Parachute's
;;;; symbols, made for the conversion and deleted afterwards.  (If a package
;;;; of that name already exists, it is used as it is and left alone.)
;;;;
;;;; The output is a new file.  Top-level forms with nothing of Parachute in
;;;; them are copied as they were written, comments and all.  DEFINE-TEST
;;;; forms are translated and printed.  Anything that can't be translated
;;;; with the same meaning is left in the file as a commented-out form with
;;;; a FALSIFY-CONVERT line saying why: never guessed.
;;;;
;;;; Parachute's behaviour, as read in its source (GitHub, commit 9a6679e,
;;;; 2025-08-13): IS quotes a bare symbol as its comparator and evaluates any
;;;; other form, and calls it with the value first and the expected value
;;;; second; IS-VALUES compares positionally and fails on a different
;;;; number of values; FAIL's type defaults to ERROR and isn't evaluated;
;;;; FINISH passes when its form returns normally; a description is a FORMAT
;;;; control with arguments; nested DEFINE-TEST forms in a body are children.

(in-package #:cl-falsify)

(defparameter +parachute-package-names+ '("PARACHUTE" "ORG.SHIRAKUMO.PARACHUTE"))

(defparameter +parachute-exports+
  '("*FIXTURE-CAPTURES*" "*FIXTURE-RESTORES*" "DEFINE-FIXTURE-CAPTURE" "DEFINE-FIXTURE-RESTORE"
    "PACKAGE-FIXTURES" "CAPTURE-FIXTURES" "RESTORE-FIXTURES" "CALL-WITH-FIXTURES" "WITH-FIXTURES"
    "TEST" "TEST-TOPLEVEL" "REPORT" "TESTS-WITH-STATUS" "SUMMARIZE" "QUIET" "PLAIN" "SUMMARY"
    "OUTPUT" "REPORT-ON" "LARGESCALE" "INTERACTIVE"
    "*PARENT*" "*CONTEXT*" "EVAL-IN-CONTEXT" "CHECK-EVALUATABLE" "RESULT-FOR-TESTABLE" "RESULT"
    "EXPRESSION" "STATUS" "DURATION" "DESCRIPTION" "FORMAT-RESULT" "VALUE-RESULT" "VALUE"
    "MULTIPLE-VALUE-RESULT" "FINISHING-RESULT" "COMPARISON-RESULT" "VALUE-FORM" "EXPECTED"
    "COMPARISON" "COMPARISON-GEQ" "VALUE-EXPECTED-P" "MULTIPLE-VALUE-COMPARISON-RESULT"
    "PARENT-RESULT" "RESULTS" "FIND-CHILD-RESULT" "RESULTS-WITH-STATUS" "GROUP-RESULT" "BODY"
    "TEST-RESULT" "CONTROLLING-RESULT" "CHILD-STATUS"
    "*SILENCE-PLAIN-COMPILATION-ERRORS-P*" "*ABORT-ON-TIMEOUT-P*" "NAME" "HOME" "PARENT"
    "CHILDREN" "REFERENCED-DEPENDENCIES" "DEPENDENCIES" "FIXTURES" "TIME-LIMIT" "REFERENCED-SKIPS"
    "SKIPPED-CHILDREN" "TESTS" "SERIAL" "FIND-TEST" "REMOVE-TEST" "REMOVE-ALL-TESTS-IN-PACKAGE"
    "DEFINE-TEST" "DEFINE-TEST+RUN" "DEFINE-TEST+RUN-INTERACTIVELY" "TEST-PACKAGES" "PACKAGE-TESTS"
    "TRUE" "FALSE" "IS" "ISNT" "IS-VALUES" "ISNT-VALUES" "FAIL" "FAIL-COMPILE" "OF-TYPE" "FINISH"
    "WITH-FORCED-STATUS" "SKIP" "SKIP-ON" "GROUP"
    "FEATUREP" "WITH-SHUFFLING" "*STATUS-INDICATORS*" "STATUS-CHARACTER")
  "Parachute's exported symbols (its package.lisp, commit 9a6679e).")

(defparameter +parachute-translated+
  '("TRUE" "FALSE" "IS" "ISNT" "IS-VALUES" "ISNT-VALUES" "FAIL" "OF-TYPE" "FINISH" "GROUP"
    "DEFINE-TEST" "DEFINE-TEST+RUN")
  "Parachute's operators the converter translates.")

(defparameter +parachute-plain-words+
  '("VALUE" "EXPECTED" "NAME" "STATUS" "RESULT" "RESULTS" "BODY" "PARENT" "CHILDREN" "TESTS"
    "EXPRESSION" "DESCRIPTION" "DURATION" "COMPARISON" "HOME" "OUTPUT" "SUMMARY" "PLAIN" "QUIET"
    "INTERACTIVE" "LARGESCALE" "SERIAL" "DEPENDENCIES" "FIXTURES" "TIME-LIMIT" "VALUE-FORM"
    "COMPARISON-GEQ" "REPORT")
  "Parachute exports these, so in a package that uses it they are Parachute's
symbols; but they are ordinary words, used as variable names.  Converted,
they become the package's own symbols wherever they appear.")

(defun parachute-api-name-p (name)
  "True for Parachute's exports that are neither translated nor plain words:
its API, which has no translation where it is used as an operator, and its
special variables, which have none anywhere."
  (and (member name +parachute-exports+ :test #'string=)
       (not (member name +parachute-translated+ :test #'string=))
       (not (member name +parachute-plain-words+ :test #'string=))))

(defun special-name-p (name)
  (and (> (length name) 1) (char= (char name 0) #\*) (char= (char name (1- (length name))) #\*)))

(defun qualified-parachute-references (text start end)
  "The names written with a PARACHUTE: or ORG.SHIRAKUMO.PARACHUTE: prefix in
TEXT from START to END, upcased."
  (let ((names '()) (i start))
    (loop
      (let ((hit (search "parachute:" text :start2 i :end2 end :test #'char-equal)))
        (unless hit (return))
        (let* ((j (+ hit (length "parachute:")))
               (j (if (and (< j end) (char= (char text j) #\:)) (1+ j) j))
               (k (or (position-if (lambda (c) (or (member c '(#\Space #\Tab #\Newline #\( #\) #\' #\" #\;))))
                                   text :start j :end end)
                      end)))
          (push (string-upcase (subseq text j k)) names)
          (setf i k))))
    names))

(defparameter +symmetric-comparators+
  '(eq eql equal equalp = /= string= string-equal char= char-equal tree-equal)
  "Comparators whose result doesn't depend on the order of their arguments.")

;;; State of one conversion

(defstruct (conversion (:copier nil))
  stub                                  ; the PARACHUTE package used to read
  stub-made                             ; true if made here, so deleted after
  (packages '())                        ; temporary packages made here
  (issues '())                          ; newest first
  (tests (make-hash-table :test 'equal)) ; name key -> entry
  (emitted (make-hash-table :test 'equal))) ; suite keys already written

(defstruct (entry (:copier nil))
  name key parent-key package line text form options body children nested-p parent-p)

(defun note-issue (conv kind line test text)
  (push (list :kind kind :line line :test test :text text) (conversion-issues conv)))

(defun stub-symbol-p (conv x)
  (and (symbolp x) x (eq (symbol-package x) (conversion-stub conv))))

(defun stub-name (conv x)
  "X's name if X is one of Parachute's symbols, else NIL."
  (and (stub-symbol-p conv x) (symbol-name x)))

(defun make-parachute-stub (conv)
  (let ((existing (some #'find-package +parachute-package-names+)))
    (if existing
        (setf (conversion-stub conv) existing)
        (let ((p (make-package "PARACHUTE" :nicknames '("ORG.SHIRAKUMO.PARACHUTE") :use '())))
          (dolist (name +parachute-exports+) (export (intern name p) p))
          (setf (conversion-stub conv) p (conversion-stub-made conv) t)))))

(defun temporary-package (conv name &key use shadow nicknames)
  "A package made for reading, deleted when the conversion ends.  Nicknames
already in use in this image are left out, since they can't be given twice."
  (let ((p (make-package name :use use
                              :nicknames (remove-if #'find-package (remove-duplicates nicknames :test #'string=)))))
    (when shadow (shadow shadow p))
    (push p (conversion-packages conv))
    p))

(defun used-package (conv designator)
  (let ((name (string designator)))
    (if (member name +parachute-package-names+ :test #'string=)
        (conversion-stub conv)
        (find-package name))))

(defun clean-up-conversion (conv)
  (dolist (p (conversion-packages conv)) (ignore-errors (delete-package p)))
  (when (conversion-stub-made conv) (ignore-errors (delete-package (conversion-stub conv)))))

;;; Reading the file: spans of text and their forms

(defun skip-whitespace-and-comments (text pos)
  "The position of the next form in TEXT after POS, past whitespace and
comments, or the end."
  (let ((n (length text)))
    (loop
      (loop while (and (< pos n) (member (char text pos) '(#\Space #\Tab #\Newline #\Return #\Page)))
            do (incf pos))
      (cond ((and (< pos n) (char= (char text pos) #\;))
             (setf pos (or (position #\Newline text :start pos) n)))
            ((and (< (1+ pos) n) (char= (char text pos) #\#) (char= (char text (1+ pos)) #\|))
             (let ((depth 1) (i (+ pos 2)))
               (loop while (and (< i n) (plusp depth))
                     do (cond ((and (< (1+ i) n) (char= (char text i) #\|) (char= (char text (1+ i)) #\#))
                               (decf depth) (incf i 2))
                              ((and (< (1+ i) n) (char= (char text i) #\#) (char= (char text (1+ i)) #\|))
                               (incf depth) (incf i 2))
                              (t (incf i))))
               (setf pos i)))
            (t (return pos))))))

(defun scan-span (text start end)
  "Whether TEXT from START to END holds a comment, and whether it holds a
feature expression (#+ or #-), outside strings, |symbols| and characters."
  (let ((comment nil) (feature nil) (i start))
    (loop while (< i end)
          do (let ((c (char text i)))
               (cond ((char= c #\")
                      (incf i)
                      (loop while (and (< i end) (char/= (char text i) #\"))
                            do (incf i (if (char= (char text i) #\\) 2 1))))
                     ((char= c #\|)
                      (incf i)
                      (loop while (and (< i end) (char/= (char text i) #\|))
                            do (incf i (if (char= (char text i) #\\) 2 1))))
                     ((and (char= c #\#) (< (1+ i) end))
                      (let ((d (char text (1+ i))))
                        (cond ((char= d #\\) (incf i 2))
                              ((member d '(#\+ #\-)) (setf feature t))
                              ((char= d #\|) (setf comment t)))))
                     ((char= c #\;) (setf comment t))))
             (incf i))
    (values comment feature)))

(defun line-at (text pos) (1+ (count #\Newline text :end pos)))

(defun read-spans (conv text path)
  "Read TEXT's top-level forms, following IN-PACKAGE and DEFPACKAGE.  Returns
a list of (:form form :start s :end e :package p) or (:unreadable :start s
:end e :reason r), in order, and the text after the last form."
  (declare (ignore path))
  (let ((spans '()) (pos 0) (n (length text)))
    (with-standard-io-syntax
      (let ((*read-eval* nil)
            (*package* (temporary-package conv (string (gensym "CL-FALSIFY-CONVERT-USER-")) :use '("COMMON-LISP"))))
        (with-input-from-string (s text)
          (loop
            (setf pos (skip-whitespace-and-comments text pos))
            (when (>= pos n) (return))
            (file-position s pos)
            (let ((package *package*))
              (handler-case
                  (let* ((form (read-preserving-whitespace s))
                         (end (file-position s)))
                    (push (list :form form :start pos :end end :package package) spans)
                    (setf pos end)
                    (when (consp form)
                      (cond ((and (eq (car form) 'in-package) (consp (cdr form)))
                             (setf *package*
                                   (or (find-package (second form))
                                       (progn
                                         (note-issue conv :note (line-at text pos) nil
                                                     (format nil "The package ~A isn't defined in this file or in the image; ~
                                                                  it was read as using COMMON-LISP and PARACHUTE."
                                                             (string (second form))))
                                         (temporary-package conv (string (second form))
                                                            :use (list "COMMON-LISP" (conversion-stub conv)))))))
                            ((and (eq (car form) 'defpackage) (consp (cdr form)) (not (find-package (second form))))
                             (let ((options (cddr form)))
                               (temporary-package
                                conv (string (second form))
                                :use (if (find :use options :key (lambda (o) (and (consp o) (car o))))
                                         (remove nil (mapcar (lambda (d) (used-package conv d))
                                                             (loop for o in options
                                                                   when (and (consp o) (eq (car o) :use))
                                                                     append (cdr o))))
                                         '("COMMON-LISP"))
                                :shadow (loop for o in options
                                              when (and (consp o) (eq (car o) :shadow))
                                                append (mapcar #'string (cdr o)))
                                :nicknames (loop for o in options
                                                 when (and (consp o) (eq (car o) :nicknames))
                                                   append (mapcar #'string (cdr o)))))))))
                (error (c)
                  ;; Skip the form as the reader sees it with *READ-SUPPRESS*.
                  (file-position s pos)
                  (let ((end (handler-case (let ((*read-suppress* t)) (read-preserving-whitespace s) (file-position s))
                               (error () n))))
                    (push (list :unreadable t :start pos :end end
                                :reason (format nil "it can't be read here (~A)" (safe-condition-text c)))
                          spans)
                    (setf pos end)))))))))
    (nreverse spans)))

;;; DEFINE-TEST entries

(defun test-key (name) (string name))

(defun define-test-form-p (conv form)
  (and (consp form) (member (stub-name conv (car form)) '("DEFINE-TEST" "DEFINE-TEST+RUN") :test #'equal)
       (consp (cdr form)) (alexandria:proper-list-p form)))

(defun parse-entry (conv form package line text parent-key nested-p)
  "An entry for the DEFINE-TEST FORM, with entries for its nested tests."
  (destructuring-bind (name &rest more) (cdr form)
    (let ((parent parent-key) (options '()))
      (when (and (consp name) (= (length name) 2))
        (setf parent (test-key (first name)) name (second name)))
      (loop while (and (keywordp (car more)) (cdr more))
            do (push (cons (first more) (second more)) options)
               (setf more (cddr more)))
      (setf options (nreverse options))
      (let* ((parent-option (assoc :parent options))
             (entry (make-entry :name name :key (and (or (symbolp name) (stringp name)) (test-key name))
                                :package package :line line :text text :form form :options options
                                :nested-p nested-p)))
        (when parent-option
          (setf parent (if (or (symbolp (cdr parent-option)) (stringp (cdr parent-option)))
                           (test-key (cdr parent-option))
                           (cdr parent-option))))
        (setf (entry-parent-key entry) parent)
        (dolist (x more)
          (if (define-test-form-p conv x)
              (push (parse-entry conv x package line nil (entry-key entry) t) (entry-children entry))
              (push x (entry-body entry))))
        (setf (entry-children entry) (nreverse (entry-children entry))
              (entry-body entry) (nreverse (entry-body entry)))
        entry))))

(defun register-entries (conv entry)
  (when (entry-key entry)
    (setf (gethash (entry-key entry) (conversion-tests conv)) entry))
  (mapc (lambda (e) (register-entries conv e)) (entry-children entry)))

(defun mark-parents (conv)
  (maphash (lambda (key e)
             (declare (ignore key))
             (let ((p (and (stringp (entry-parent-key e)) (gethash (entry-parent-key e) (conversion-tests conv)))))
               (when p (setf (entry-parent-p p) t))))
           (conversion-tests conv)))

;;; Translating a body

(defun description-args (args)
  "The description form for Parachute's DESCRIPTION &REST FORMAT-ARGS, or NIL."
  (cond ((null args) nil)
        ((and (stringp (first args)) (null (rest args))) (first args))
        (t `(format nil ,@args))))

(defun comparator-function (comp)
  "Parachute's comparator form as a function form, as its IS treats it: a
bare symbol is quoted, anything else is evaluated."
  (if (or (listp comp) (constantp comp)) comp `',comp))

(defun symmetric-comparator (comp)
  "The symbol of a CL comparator whose argument order doesn't matter, given as
a bare symbol or #'symbol, or NIL."
  (let ((s (cond ((symbolp comp) comp)
                 ((and (consp comp) (eq (car comp) 'function) (symbolp (second comp)) (null (cddr comp)))
                  (second comp)))))
    (and s (member s +symmetric-comparators+) s)))

(defun unquote-type (type)
  (if (and (consp type) (eq (car type) 'quote)) (second type) type))

(define-condition untranslatable (error)
  ((reason :initarg :reason :reader untranslatable-reason))
  (:report (lambda (c s) (write-string (untranslatable-reason c) s))))

(defun refuse (format &rest args)
  (error 'untranslatable :reason (apply #'format nil format args)))

(defun check-arity (operator args min &optional max)
  (unless (and (alexandria:proper-list-p args) (>= (length args) min) (or (null max) (<= (length args) max)))
    (refuse "~A has the wrong number of arguments" operator)))

(defvar *conversion-package* nil
  "The package of the test being translated, for symbols the translation makes.")

(defun local-symbol (name) (intern name *conversion-package*))

(defun renamed (conv symbol)
  "SYMBOL, one of Parachute's, as the converted package's own symbol."
  (let ((name (symbol-name symbol)))
    (when (or (special-name-p name) (and (parachute-api-name-p name) (not (fboundp-name-ok name))))
      (refuse "it uses Parachute's ~A, which has no translation" name))
    (unless (member *conversion-package* (conversion-packages conv))
      (refuse "it uses the word ~A, which is Parachute's symbol here, and its package already exists in this image" name))
    (local-symbol name)))

(defun fboundp-name-ok (name)
  "Parachute API names that are fine as variables: only when not special."
  (not (special-name-p name)))

(defun translate (conv form notes)
  "FORM with Parachute's assertions translated, and Parachute's other symbols
as the package's own (see +PARACHUTE-PLAIN-WORDS+).  NOTES is a cell whose
car collects notes.  Signals UNTRANSLATABLE for anything that can't keep its
meaning: Parachute's API called as an operator or named with #', and its
special variables."
  (cond
    ((stub-symbol-p conv form) (renamed conv form))
    ((atom form) form)
    ((and (eq (car form) 'function) (stub-symbol-p conv (second form))
          (parachute-api-name-p (symbol-name (second form))))
     (refuse "it uses Parachute's function ~A, which has no translation" (symbol-name (second form))))
    ((eq (car form) 'quote) (translate-data conv form))
    ((stub-symbol-p conv (car form))
     (let ((name (symbol-name (car form))))
       (cond ((member name +parachute-translated+ :test #'string=)
              (translate-assertion conv name (mapcar (lambda (x) (translate conv x notes)) (cdr form)) notes))
             ((member name +parachute-plain-words+ :test #'string=)
              (cons (renamed conv (car form)) (translate-rest conv (cdr form) notes)))
             (t (refuse "it uses Parachute's ~A, which has no translation" name)))))
    (t (cons (translate conv (car form) notes) (translate-rest conv (cdr form) notes)))))

(defun translate-rest (conv rest notes)
  (cond ((null rest) nil)
        ((atom rest) (translate conv rest notes))
        (t (cons (translate conv (car rest) notes) (translate-rest conv (cdr rest) notes)))))

(defun translate-data (conv form)
  "Quoted data: Parachute's symbols in it become the package's own."
  (labels ((walk (x)
             (cond ((stub-symbol-p conv x) (renamed conv x))
                   ((consp x) (cons (walk (car x)) (walk (cdr x))))
                   (t x))))
    (walk form)))

(defmacro operator-case (operator &body clauses)
  "COND on the string OPERATOR: each clause starts with a string, a list of
strings, or T."
  (let ((o (gensym "OPERATOR")))
    `(let ((,o ,operator))
       (cond ,@(loop for (keys . body) in clauses
                     collect (if (eq keys t)
                                 `(t ,@body)
                                 `((member ,o ',(alexandria:ensure-list keys) :test #'string=) ,@body)))))))

(defun translate-assertion (conv operator args notes)
  (declare (ignore conv))
  (flet ((with-description (form description) (if description (append form (list :description description)) form)))
    (operator-case operator
      ("TRUE" (check-arity operator args 1)
       `(expect ,(first args) ,@(let ((d (description-args (rest args)))) (and d (list d)))))
      ("FALSE" (check-arity operator args 1)
       `(expect (not ,(first args)) ,@(let ((d (description-args (rest args)))) (and d (list d)))))
      ("OF-TYPE" (check-arity operator args 2)
       `(expect (typep ,(second args) ',(unquote-type (first args)))
                ,@(let ((d (description-args (cddr args)))) (and d (list d)))))
      ("FAIL" (check-arity operator args 1)
       (with-description `(expect-signals ,(if (rest args) (unquote-type (second args)) 'error) ,(first args))
         (description-args (cddr args))))
      ("FINISH" (check-arity operator args 1)
       (with-description `(expect-no-signal ,(first args)) (description-args (rest args))))
      ("IS" (check-arity operator args 3)
       (destructuring-bind (comp expected form &rest d) args
         (let* ((symmetric (symmetric-comparator comp))
                ;; A comparator form other than a name is evaluated once, outside
                ;; the wrapper, so it can't see the wrapper's parameters.
                (bind (and (not symmetric) (consp comp) (not (eq (car comp) 'function))))
                (c (if bind (make-symbol "COMPARATOR") (comparator-function comp)))
                (check (with-description
                           `(expect-equal ,expected ,form
                                          ,@(cond ((eq symmetric 'equal) '())
                                                  (symmetric `(:test #',symmetric))
                                                  (t `(:test (lambda (,(local-symbol "EXPECTED") ,(local-symbol "ACTUAL"))
                                                               (funcall ,c ,(local-symbol "ACTUAL") ,(local-symbol "EXPECTED")))))))
                         (description-args d))))
           (if bind `(let ((,c ,comp)) ,check) check))))
      ("ISNT" (check-arity operator args 3)
       (destructuring-bind (comp expected form &rest d) args
         (let* ((symmetric (symmetric-comparator comp))
                (description (description-args d))
                (bind (and (not symmetric) (not (constantp expected))))
                (e (if bind (make-symbol "EXPECTED") expected))
                (check (if symmetric
                           `(expect (not (,symmetric ,expected ,form)) ,@(and description (list description)))
                           `(expect (not (funcall ,(comparator-function comp) ,form ,e))
                                    ,@(and description (list description))))))
           (if bind `(let ((,e ,expected)) ,check) check))))
      (("IS-VALUES" "ISNT-VALUES")
       (check-arity operator args 1)
       (destructuring-bind (form &rest body) args
         (let* ((description (find-if #'stringp body))
                (pairs (remove description body)))
           (unless (and (every (lambda (p) (and (alexandria:proper-list-p p) (= (length p) 2))) pairs)
                        (or (null description) (eq description (car (last body)))))
             (refuse "~A's body isn't (comparator expected) pairs with an optional final description" operator))
           (let* ((comps (mapcar #'first pairs))
                  (symmetric (and (string= operator "IS-VALUES") comps
                                  (symmetric-comparator (first comps))
                                  (every (lambda (c) (equal c (first comps))) comps)
                                  (symmetric-comparator (first comps)))))
             (if symmetric
                 (with-description `(expect-values (list ,@(mapcar #'second pairs)) ,form
                                                   ,@(and (not (eq symmetric 'equal)) `(:test #',symmetric)))
                   description)
                 (let ((vs (make-symbol "VALUES")) (es (make-symbol "EXPECTED")) (negate (string= operator "ISNT-VALUES")))
                   `(let* ((,es (list ,@(mapcar #'second pairs)))
                           (,vs (multiple-value-list ,form)))
                      (expect (and (= (length ,vs) ,(length pairs))
                                   ,@(loop for c in comps for i from 0
                                           collect (let ((call `(funcall ,(comparator-function c) (nth ,i ,vs) (nth ,i ,es))))
                                                     (if negate `(not ,call) call))))
                              ,@(and description (list description))))))))))
      ("GROUP"
       (unless (and (consp args) (consp (first args)))
         (refuse "GROUP needs (name ...) first"))
       (push "GROUP only groups results in Parachute's report; its forms run here as a PROGN." (car notes))
       `(progn ,@(rest args)))
      (t (refuse "it uses Parachute's ~A, which has no translation" operator)))))

;;; Writing the output

(defun printed (form package)
  (with-standard-io-syntax
    (let ((*package* package) (*print-readably* nil) (*print-pretty* t) (*print-case* :downcase)
          (*print-circle* t) (*print-right-margin* 100))
      (prin1-to-string form))))

(defun commented (text)
  (with-output-to-string (out)
    (dolist (line (uiop:split-string text :separator '(#\Newline)))
      (format out ";; ~A~%" line))))

(defun issue-comments (kind lines)
  (with-output-to-string (out)
    (dolist (l lines) (format out ";;; FALSIFY-CONVERT ~A: ~A~%" kind l))))

(defun entry-test-name (conv e)
  (let ((name (entry-name e)))
    (if (stringp name) (intern name (entry-package e)) (progn conv name))))

(defun option-notes (e)
  "Notes and refusals for E's options: (values notes refusals)."
  (let ((notes '()) (refusals '()) (*package* (entry-package e)))
    (dolist (o (entry-options e))
      (case (car o)
        (:parent nil)
        (:depends-on (push (format nil "Parachute runs it only after ~A; cl-falsify runs tests in definition order, ~
                                        and doesn't skip on a failed dependency." (safe-print (cdr o))) notes))
        (:serial (unless (cdr o) (push "Parachute would shuffle its children (:SERIAL NIL); cl-falsify runs them in order." notes)))
        (:time-limit (push (format nil "Parachute limits it to ~A second~P; cl-falsify has no time limits yet." (safe-print (cdr o)) (cdr o)) notes))
        (:compile-at (push (format nil "Parachute compiles it at ~(~S~); here it is compiled with the file." (cdr o)) notes))
        (:defun (push "Parachute also defines a function named after the test; cl-falsify doesn't." notes))
        (:fix (push (format nil ":FIX ~A restores those values after the test; there is no translation (use DEFFIXTURE)."
                            (safe-print (cdr o))) refusals))
        (:skip (push (format nil ":SKIP ~A skips child tests; there is no translation." (safe-print (cdr o))) refusals))
        (:home (push ":HOME puts the test in another package; there is no translation." refusals))
        (:test-class (push ":TEST-CLASS has no translation." refusals))
        (t (push (format nil "the option ~S is unknown to this converter" (car o)) refusals))))
    (values (nreverse notes) (nreverse refusals))))

(defun suite-form (conv e)
  (let ((p (entry-parent-key e)))
    `(defsuite ,(entry-test-name conv e)
         ,@(and (stringp p) (gethash p (conversion-tests conv))
                `(:parent ,(entry-test-name conv (gethash p (conversion-tests conv))))))))

(defun ensure-suite (conv key)
  "A DEFSUITE's text for the local test KEY, its parents' first, if not yet
written; a list of strings."
  (let ((e (gethash key (conversion-tests conv))))
    (when (and e (not (gethash key (conversion-emitted conv))))
      (setf (gethash key (conversion-emitted conv)) t)
      (append (and (stringp (entry-parent-key e)) (ensure-suite conv (entry-parent-key e)))
              (list (printed (suite-form conv e) (entry-package e)))))))

(defun original-text (conv e)
  (if (and (entry-text e) (null (entry-children e)) (not (entry-nested-p e)))
      (entry-text e)
      (printed (remove-if (lambda (x) (define-test-form-p conv x)) (entry-form e)) (entry-package e))))

(defun indented (text spaces)
  (let ((pad (make-string spaces :initial-element #\Space)))
    (format nil "~A~{~A~^~%~}" pad
            (loop for (line . more) on (uiop:split-string text :separator '(#\Newline))
                  for first = t then nil
                  collect (if first line (concatenate 'string pad line))))))

(defun deftest-text (name options body package)
  "A DEFTEST form's text, laid out by hand: an empty option list prints as ()."
  (format nil "(~A ~A ~A~{~%~A~})"
          (printed 'deftest package) (printed name package)
          (if options (printed options package) "()")
          (mapcar (lambda (f) (indented (printed f package) 2)) body)))

(defun convert-entry (conv e)
  "The translation of E and its children: a list of strings, one per form."
  (let* ((*package* (entry-package e))
         (*conversion-package* (entry-package e))
         (label (safe-print (entry-name e)))
         (chunks '()))
    (multiple-value-bind (notes refusals) (option-notes e)
      (unless (entry-key e) (push "its name can't be used as a cl-falsify test name here" refusals))
      (when (consp (entry-parent-key e))
        (push "its parent is in another package (home name); there is no translation" refusals))
      (when (and (entry-parent-p e) (entry-body e))
        (push (concatenate 'string "it has both checks and child tests, and cl-falsify can't name a test and a suite "
                           "the same; its suite is written, and its checks are left here to move into a test by hand")
              refusals))
      (let* ((cell (list '()))
             (body (handler-case (mapcar (lambda (f) (translate conv f cell)) (entry-body e))
                     (untranslatable (c) (push (untranslatable-reason c) refusals) nil))))
        (setf notes (append notes (reverse (car cell))))
        (when (and (stringp (entry-parent-key e)) (not (gethash (entry-parent-key e) (conversion-tests conv))))
          (push (format nil "its parent ~A isn't in this file; that suite must be defined before this file loads."
                        (entry-parent-key e))
                notes))
        (when (stringp (entry-parent-key e))
          (setf chunks (append chunks (ensure-suite conv (entry-parent-key e)))))
        (dolist (n notes) (note-issue conv :note (entry-line e) label n))
        (dolist (r refusals) (note-issue conv :left (entry-line e) label r))
        (flet ((add (text) (setf chunks (append chunks (list text)))))
          (cond
            (refusals
             (when (entry-parent-p e) (setf chunks (append chunks (ensure-suite conv (entry-key e)))))
             (add (string-right-trim '(#\Newline)
                                     (concatenate 'string (issue-comments "note" notes)
                                                  (issue-comments "left as it was" refusals)
                                                  (commented (original-text conv e))))))
            ((entry-parent-p e)
             (let ((suite (ensure-suite conv (entry-key e))))
               (when (and notes suite)
                 (setf (car (last suite)) (concatenate 'string (issue-comments "note" notes) (car (last suite)))))
               (setf chunks (append chunks suite))))
            (t
             (let ((p (entry-parent-key e)))
               (add (concatenate 'string (issue-comments "note" notes)
                                 (deftest-text (entry-test-name conv e)
                                               (and (stringp p)
                                                    `(:suite ,(let ((pe (gethash p (conversion-tests conv))))
                                                                (if pe (entry-test-name conv pe) (intern p (entry-package e))))))
                                               body (entry-package e))))))))
        (dolist (child (entry-children e))
          (setf chunks (append chunks (convert-entry conv child))))
        chunks))))

(defun rewrite-defpackage (form)
  "FORM without Parachute in its :USE, :IMPORT-FROM, :SHADOWING-IMPORT-FROM
or :LOCAL-NICKNAMES, or NIL if it doesn't mention Parachute."
  (flet ((parachute-p (d) (and (or (symbolp d) (stringp d))
                               (member (string d) +parachute-package-names+ :test #'string=))))
    (let ((changed nil))
      (let ((options
              (loop for o in (cddr form)
                    for kind = (and (consp o) (car o))
                    append (cond ((eq kind :use)
                                  (let ((kept (remove-if #'parachute-p (cdr o))))
                                    (unless (= (length kept) (length (cdr o))) (setf changed t))
                                    (list (cons :use kept))))
                                 ((and (member kind '(:import-from :shadowing-import-from)) (parachute-p (second o)))
                                  (setf changed t) '())
                                 ((eq kind :local-nicknames)
                                  (let ((kept (remove-if (lambda (pair) (and (consp pair) (parachute-p (second pair)))) (cdr o))))
                                    (unless (= (length kept) (length (cdr o))) (setf changed t))
                                    (and kept (list (cons :local-nicknames kept)))))
                                 (t (list o))))))
        (and changed (list* (first form) (second form) options))))))

(defun defpackage-text (form package)
  "A DEFPACKAGE form's text, laid out by hand with each option on its own
line, so the output doesn't depend on the implementation's pretty printer."
  (format nil "(~A ~A~{~%~A~})"
          (printed (first form) package) (printed (second form) package)
          (mapcar (lambda (o) (indented (printed o package) 2)) (cddr form))))

(defun parachute-use-outside-tests (conv form text start end)
  "Why the top-level FORM can't be copied as it is, or NIL: it calls or names
Parachute's API, uses its special variables, or names Parachute with a
package prefix.  Plain words are fine, since they read as the package's own
symbols once it no longer uses Parachute."
  (let ((qualified (qualified-parachute-references text start end)))
    (labels ((walk (x)
               (cond ((stub-symbol-p conv x)
                      (and (special-name-p (symbol-name x)) (symbol-name x)))
                     ((atom x) nil)
                     ((and (stub-symbol-p conv (car x))
                           (not (member (symbol-name (car x)) +parachute-plain-words+ :test #'string=)))
                      (symbol-name (car x)))
                     ((and (eq (car x) 'function) (stub-symbol-p conv (second x))
                           (parachute-api-name-p (symbol-name (second x))))
                      (symbol-name (second x)))
                     (t (or (walk (car x)) (walk (cdr x)))))))
      (let ((used (or (first qualified) (walk form))))
        (and used (format nil "it uses Parachute's ~A outside DEFINE-TEST" used))))))

(defun default-output-path (path)
  (make-pathname :name (format nil "~A-falsify" (pathname-name path)) :defaults path))

(defun convert-file (path &key (from :parachute) output (if-exists nil))
  "Convert the test file PATH, written for FROM (only :PARACHUTE so far), to
cl-falsify, without loading that framework, writing a new file: OUTPUT, by
default the same name with -falsify added, next to it.  IF-EXISTS is as for
OPEN; by default an existing output file is an error.  Load the system under
test first, so qualified symbols in the file can be read.  Returns the
output path and a list of plists (:KIND k :LINE n :TEST name :TEXT reason),
where K is :NOTE (translated, with a difference worth knowing) or :LEFT
(left in the output as commented-out text)."
  (check-argument 'convert-file 'path path '(or string pathname) "a pathname designator")
  (check-argument 'convert-file :from from '(member :parachute) ":PARACHUTE (the only framework converted so far)")
  (check-argument 'convert-file :if-exists if-exists '(member nil :supersede :error) "NIL, :ERROR or :SUPERSEDE")
  (let* ((path (pathname path))
         (output (pathname (or output (default-output-path path))))
         (text (handler-case (uiop:read-file-string path)
                 (error (c) (error 'invalid-argument :operator 'convert-file :name 'path :value path
                                                     :expected (format nil "a readable file (~A)" (safe-condition-text c))))))
         (conv (make-conversion)))
    (when (equal (truename path) (probe-file output))
      (error 'invalid-argument :operator 'convert-file :name :output :value output :expected "a file other than the input"))
    (when (and (probe-file output) (member if-exists '(nil :error)))
      (error 'invalid-argument :operator 'convert-file :name :output :value output
                               :expected "a file that doesn't exist yet (or pass :IF-EXISTS :SUPERSEDE)"))
    (unwind-protect
         (progn
           (make-parachute-stub conv)
           (let* ((spans (read-spans conv text path))
                  (info (make-hash-table :test 'eq)))   ; span -> (entry comment feature)
             ;; First pass: every test, so parents are known before writing.
             (dolist (s spans)
               (let ((form (getf s :form)))
                 (when (and (not (getf s :unreadable)) (define-test-form-p conv form))
                   (multiple-value-bind (comment feature) (scan-span text (getf s :start) (getf s :end))
                     (let ((e (parse-entry conv form (getf s :package) (line-at text (getf s :start))
                                           (subseq text (getf s :start) (getf s :end)) nil nil)))
                       (setf (gethash s info) (list e comment feature))
                       (unless feature (register-entries conv e)))))))
             (mark-parents conv)
             ;; Names that are Parachute's own symbols (a test called FINISH)
             ;; become symbols of the test's package, once Parachute is unused.
             (dolist (p (conversion-packages conv))
               (when (member (conversion-stub conv) (package-use-list p)) (unuse-package (conversion-stub conv) p)))
             (maphash (lambda (k e) (declare (ignore k))
                        (when (stub-symbol-p conv (entry-name e))
                          (if (member (entry-package e) (conversion-packages conv))
                              (setf (entry-name e) (intern (symbol-name (entry-name e)) (entry-package e)))
                              (setf (entry-key e) nil))))
                      (conversion-tests conv))
             ;; Second pass: write.
             (with-open-file (out output :direction :output :if-exists :supersede :if-does-not-exist :create
                                         :element-type 'character :external-format uiop:*utf-8-external-format*)
               (format out ";;;; Converted from Parachute by cl-falsify.  Read every FALSIFY-CONVERT line:~%~
                            ;;;; \"note\" marks a translation that differs in a way worth knowing, and~%~
                            ;;;; \"left as it was\" marks a form commented out because it can't be translated.~%~%")
               (let ((pos 0))
                 (dolist (s spans)
                   (write-string text out :start pos :end (getf s :start))
                   (let ((form (getf s :form)) (line (line-at text (getf s :start)))
                         (original (subseq text (getf s :start) (getf s :end))))
                     (destructuring-bind (&optional entry comment feature) (gethash s info)
                     (cond
                       ((getf s :unreadable)
                        (note-issue conv :left line nil (getf s :reason))
                        (format out "~A~A" (issue-comments "left as it was" (list (getf s :reason))) (string-right-trim (quote (#\Newline)) (commented original))))
                       (entry
                        (cond ((let ((bad (remove-if (lambda (n) (member n +parachute-translated+ :test #'string=))
                                                     (qualified-parachute-references text (getf s :start) (getf s :end)))))
                                 (when bad
                                   (let ((why (format nil "it names Parachute's ~A with a package prefix" (first bad))))
                                     (note-issue conv :left line (let ((*package* (entry-package entry))) (safe-print (entry-name entry))) why)
                                     (format out "~A~A" (issue-comments "left as it was" (list why))
                                             (string-right-trim '(#\Newline) (commented original))))
                                   t)))
                              (feature
                               (let ((why "it holds #+ or #- feature expressions, which reading here would resolve for this Lisp"))
                                 (note-issue conv :left line (let ((*package* (entry-package entry))) (safe-print (entry-name entry))) why)
                                 (format out "~A~A" (issue-comments "left as it was" (list why))
                                         (string-right-trim '(#\Newline) (commented original)))))
                              (t
                               (when comment
                                 (note-issue conv :note line (let ((*package* (entry-package entry))) (safe-print (entry-name entry)))
                                             "comments inside the original form aren't carried over")
                                 (format out "~A" (issue-comments "note" (list "comments inside the original form aren't carried over; see the original file"))))
                               (format out "~{~A~^~%~%~}" (convert-entry conv entry)))))
                       ((and (consp form) (eq (car form) 'defpackage))
                        (let ((rewritten (rewrite-defpackage form)))
                          (if rewritten
                              (progn (note-issue conv :note line nil "Parachute was removed from the package definition.")
                                     (format out "~A~A" (issue-comments "note" (list "Parachute was removed from this package definition."))
                                             (defpackage-text rewritten (getf s :package))))
                              (write-string original out))))
                       ((parachute-use-outside-tests conv form text (getf s :start) (getf s :end))
                        (let ((why (parachute-use-outside-tests conv form text (getf s :start) (getf s :end))))
                          (note-issue conv :left line nil why)
                          (format out "~A~A" (issue-comments "left as it was" (list why)) (string-right-trim (quote (#\Newline)) (commented original)))))
                       (t (write-string original out)))))
                   (setf pos (getf s :end)))
                 (write-string text out :start pos)
                 (fresh-line out)))))
      (clean-up-conversion conv))
    ;; In the order of the file's lines (notes about a form come in the order made).
    (values output (stable-sort (reverse (conversion-issues conv)) #'< :key (lambda (i) (getf i :line))))))
