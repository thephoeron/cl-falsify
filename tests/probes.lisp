;;;; tests/probes.lisp
;;;;
;;;; Step 1 probes: test code only.  They record how the host implementation
;;;; behaves where the runner (step 2) and the converters (optional step 9)
;;;; depend on it.  Checks marked "ANSI" test behaviour the standard
;;;; requires; the others record implementation behaviour, to be documented
;;;; rather than relied on.

(in-package #:cl-falsify/tests)

;;; --------------------------------------------------------------------
;;; 1. Stack exhaustion as a capturable SERIOUS-CONDITION

(defparameter *stack-exhaustion-recoverable*
  (and (intersection '(:sbcl :ccl :ecl) *features*) t)
  "True where exhausting the stack is known to signal a STORAGE-CONDITION
that HANDLER-CASE catches, again and again in one image.  Elsewhere it
can end the image: CLISP resets to its top level, CMUCL reaches its red
guard zone on a later exhaustion, ABCL crashes in Java and Clasp
segfaults.  There the tests signal STORAGE-CONDITION themselves instead.")

(defun recurse-forever (n)
  ;; Not a tail call, so the stack grows.
  (1+ (recurse-forever (1+ n))))

(defun exhaust-stack ()
  "Exhaust the stack where that is recoverable; elsewhere signal the
STORAGE-CONDITION that exhaustion would."
  (if *stack-exhaustion-recoverable*
      (recurse-forever 0)
      (error 'storage-condition)))

(defun exhaustion-condition ()
  "Exhaust the stack under HANDLER-CASE; return the condition caught."
  (handler-case (exhaust-stack)
    (serious-condition (c) c)))

(define-bootstrap-group probe-stack-exhaustion
  (let ((first (exhaustion-condition)))
    (check "stack exhaustion is caught as a SERIOUS-CONDITION by HANDLER-CASE" first)
    (check "it is a STORAGE-CONDITION (not an ERROR)"
           (and (typep first 'storage-condition) (not (typep first 'error)))))
  (check "a second exhaustion in the same image is caught too (the guard is re-armed)"
         (typep (exhaustion-condition) 'storage-condition))
  (check "and a third, so a suite of runaway tests doesn't kill the image"
         (typep (exhaustion-condition) 'storage-condition)))

;;; --------------------------------------------------------------------
;;; 2. Non-local exits out of a test body
;;;
;;; The runner can only see a non-local exit from inside the extent being
;;; exited, with UNWIND-PROTECT.  It cannot portably cancel one: CLHS 5.2
;;; abandons every exit point between the origin and the target at the
;;; start of the transfer, and transferring to an abandoned exit point
;;; from a cleanup form has undefined consequences.  So the plan is to
;;; RECORD the exit (in a place outside the abandoned extent) and let it
;;; proceed.

(defvar *exit-log* '())

(defun call-recording-exits (name body)
  "The shape step 2's runner would use: run BODY, and record NAME in
*EXIT-LOG* if BODY leaves by a non-local exit rather than returning."
  (let ((returned nil))
    (unwind-protect (multiple-value-prog1 (funcall body) (setf returned t))
      (unless returned (push name *exit-log*)))))

(define-bootstrap-group probe-non-local-exits
  (check "ANSI: a normal return is not recorded"
         (let ((*exit-log* '()))
           (and (eql 42 (call-recording-exits :normal (lambda () 42)))
                (null *exit-log*))))
  (check "ANSI: THROW out of the body is recorded, and still reaches its CATCH"
         (let ((*exit-log* '()))
           (and (eq :caught (catch 'outer
                              (call-recording-exits :throw (lambda () (throw 'outer :caught)))))
                (equal *exit-log* '(:throw)))))
  (check "ANSI: RETURN-FROM an enclosing block is recorded"
         (let ((*exit-log* '()))
           (and (eq :returned (block outer
                                (call-recording-exits :return-from (lambda () (return-from outer :returned)))))
                (equal *exit-log* '(:return-from)))))
  (check "ANSI: GO to an enclosing tag is recorded"
         (let ((*exit-log* '()) (went nil))
           (tagbody
              (call-recording-exits :go (lambda () (go out)))
            out
              (setf went t))
           (and went (equal *exit-log* '(:go)))))
  (check "ANSI: a signalled error unwinding through the body is recorded too"
         (let ((*exit-log* '()))
           (handler-case (call-recording-exits :error (lambda () (error "boom")))
             (error () nil))
           (equal *exit-log* '(:error))))
  (check-signals "ANSI: THROW to a tag nobody catches signals CONTROL-ERROR before unwinding"
                 control-error
                 (throw (gensym "NO-SUCH-TAG") nil))
  (check "...and that CONTROL-ERROR is signalled inside the body, so the runner's handler sees it"
         (let ((*exit-log* '()))
           (and (eq :handled
                    (handler-case (call-recording-exits :stray-throw
                                                        (lambda () (throw (gensym "NO-SUCH-TAG") nil)))
                      (control-error () :handled)))
                (equal *exit-log* '(:stray-throw)))))
  ;; A closure that outlives its BLOCK: CLHS 5.2/RETURN-FROM say the
  ;; consequences of exiting to a point no longer in extent are undefined.
  ;; Record what this implementation does.
  (check-on :sbcl "SBCL: RETURN-FROM a block whose extent has ended signals CONTROL-ERROR"
         (let ((stale (block gone (lambda () (return-from gone :late)))))
           (handler-case (progn (funcall stale) nil)
             (control-error () t)))))

;;; --------------------------------------------------------------------
;;; 3. Reading another framework's source with stub packages

(defparameter *foreign-source*
  "(fiveam:def-suite my-suite)
(fiveam:test adds (fiveam:is (= 2 (+ 1 1))))
(fiveam:test odd (fiveam:unknown-macro 1))
(fiveam:test last (fiveam:is-true t))")

(defun call-with-stub-package (name exports function)
  "Make a package NAME exporting EXPORTS (strings) for FUNCTION's
extent, unless a package of that name already exists.  Delete it after."
  (let ((existing (find-package name)))
    (if existing
        (funcall function)
        (let ((package (make-package name :use '())))
          (unwind-protect
               (progn (export (mapcar (lambda (s) (intern s package)) exports) package)
                      (funcall function))
            (delete-package package))))))

(defun read-forms-skipping-errors (string)
  "Read every form of STRING.  A form that can't be read (an unknown
external symbol, say) is skipped with *READ-SUPPRESS*, and reported as
(:unreadable condition-type text)."
  (with-input-from-string (in string)
    (loop for start = (file-position in)
          for form = (handler-case (read in nil in)
                       ;; ERROR, not READER-ERROR: CCL signals a plain
                       ;; SIMPLE-ERROR for an unknown external symbol.
                       ;; The converter catches ERROR for the same reason.
                       (error (c)
                         (file-position in start)
                         (let ((*read-suppress* t)) (read in nil in))
                         (list :unreadable (type-of c)
                               (string-trim '(#\Space #\Newline)
                                            (subseq string start (file-position in))))))
          until (eq form in)
          collect form)))

(define-bootstrap-group probe-stub-packages
  (check "the probe assumes no real FIVEAM is loaded" (null (find-package "FIVEAM")))
  (check-signals "ANSI: reading FIVEAM:IS with no FIVEAM package signals an error"
                 error (read-from-string "(fiveam:is t)"))
  (check-on :sbcl "SBCL: that error is a READER-ERROR (and a PACKAGE-ERROR)"
         (handler-case (progn (read-from-string "(fiveam:is t)") nil)
           (error (c) (and (typep c 'reader-error) (typep c 'package-error)))))
  (let* ((captured '())
         (forms (call-with-stub-package
                 "FIVEAM" '("DEF-SUITE" "TEST" "IS" "IS-TRUE")
                 (lambda ()
                   (let ((forms (read-forms-skipping-errors *foreign-source*)))
                     ;; Record package and symbol names before the stub goes.
                     (setf captured (mapcar (lambda (f)
                                              (if (and (consp f) (symbolp (car f)))
                                                  (list (package-name (symbol-package (car f)))
                                                        (symbol-name (car f)))
                                                  f))
                                            forms))
                     forms)))))
    (check "a stub package exporting the known names reads ordinary forms"
           (equal (subseq captured 0 2) '(("FIVEAM" "DEF-SUITE") ("FIVEAM" "TEST"))))
    (check "an unknown external symbol makes only its form unreadable"
           (let ((third (third forms)))
             (and (eq (first third) :unreadable)
                  (subtypep (second third) 'error)
                  (search "unknown-macro" (third third)))))
    (check-on :sbcl "SBCL: and the reader signals a READER-ERROR for it"
           (subtypep (second (third forms)) 'reader-error))
    (check "*READ-SUPPRESS* skipped exactly that form; the next one reads"
           (equal (fourth captured) '("FIVEAM" "TEST")))
    (check "the stub package is gone afterwards" (null (find-package "FIVEAM")))
    ;; CLHS DELETE-PACKAGE: the home package of a symbol whose home was the
    ;; deleted package is implementation-dependent afterwards.  So a
    ;; converter must take package names while the stub exists, as above.
    (check-on :sbcl "SBCL: after DELETE-PACKAGE, symbols read from the stub have no home package"
           (null (symbol-package (car (first forms))))))
  (check "an existing package is used as is and not deleted"
         (let ((p (make-package (symbol-name (gensym "REAL-PKG-")) :use '())))
           (unwind-protect
                (progn (call-with-stub-package (package-name p) '("X") (lambda () nil))
                       (eq p (find-package (package-name p))))
             (delete-package p)))))
