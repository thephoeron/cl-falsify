;;;; tests/skeleton.lisp

(in-package #:cl-falsify/tests)

(defun package-docstrings-kept-p ()
  "True if a package made by DEFPACKAGE with :DOCUMENTATION keeps it."
  (let ((name (symbol-name (gensym "CL-FALSIFY-DOC-PROBE-"))))
    (unwind-protect
         (stringp (documentation (eval `(defpackage ,name (:use) (:documentation "probe"))) t))
      (when (find-package name) (delete-package name)))))

(define-bootstrap-group package
  (check "the package exists" (find-package '#:cl-falsify))
  (check "FALSIFY is a nickname" (eq (find-package '#:falsify) (find-package '#:cl-falsify)))
  ;; ABCL 1.9.2 returned NIL here in CI, so this is checked
  ;; only where a package defined with one keeps it.
  (check "the package has a docstring, where the implementation keeps package docstrings"
         (or (not (package-docstrings-kept-p))
             (stringp (documentation (find-package '#:cl-falsify) t))))
  (check "every exported symbol names something (a class, function, macro or variable)"
         (let ((unbound '()))
           (do-external-symbols (s '#:cl-falsify)
             (unless (or (find-class s nil) (fboundp s) (boundp s))
               (push s unbound)))
           (null unbound))))

(define-bootstrap-group conditions
  (check "the hierarchy"
         (and (subtypep 'falsify:falsify-error 'falsify:falsify-condition)
              (subtypep 'falsify:falsify-error 'error)
              (subtypep 'falsify:invalid-argument 'falsify:falsify-error)
              (subtypep 'falsify:falsify-warning 'warning)
              (subtypep 'falsify:falsify-warning 'falsify:falsify-condition)
              (subtypep 'falsify:falsify-internal-error 'falsify:falsify-condition)
              (subtypep 'falsify:falsify-internal-error 'error)))
  (check "an internal error is not a FALSIFY-ERROR (misuse) and vice versa"
         (and (not (subtypep 'falsify:falsify-internal-error 'falsify:falsify-error))
              (not (subtypep 'falsify:falsify-error 'falsify:falsify-internal-error))))
  (check "every condition class has a docstring"
         (every (lambda (name) (documentation name 'type))
                '(falsify:falsify-condition falsify:falsify-error falsify:invalid-argument
                  falsify:falsify-warning falsify:falsify-internal-error)))
  (check "INVALID-ARGUMENT's readers and report"
         (let ((c (make-condition 'falsify:invalid-argument :operator 'falsify::run :name 'trials
                                                            :value -1 :expected "a positive integer")))
           (and (eq (falsify:invalid-argument-operator c) 'falsify::run)
                (eq (falsify:invalid-argument-name c) 'trials)
                (eql (falsify:invalid-argument-value c) -1)
                (equal (falsify:invalid-argument-expected c) "a positive integer")
                (search "should be a positive integer, but it is -1" (princ-to-string c)))))
  (check "FALSIFY-INTERNAL-ERROR's readers and report"
         (let ((c (make-condition 'falsify:falsify-internal-error :invariant '(plusp n) :details '(:n 0))))
           (and (equal (falsify:falsify-internal-error-invariant c) '(plusp n))
                (equal (falsify:falsify-internal-error-details c) '(:n 0))
                ;; Printed in this package, so N prints unqualified.
                (let ((*package* (find-package '#:cl-falsify/tests)))
                  (search "(PLUSP N) does not hold (:N 0)" (princ-to-string c)))
                (search "a bug in cl-falsify" (princ-to-string c))))))

(define-bootstrap-group helpers
  (check "CHECK-ARGUMENT returns a good value" (eql 3 (falsify::check-argument 'op 'n 3 'integer "an integer")))
  (check-signals "CHECK-ARGUMENT signals INVALID-ARGUMENT for a bad one" falsify:invalid-argument
                 (falsify::check-argument 'op 'n :x 'integer "an integer"))
  (check "CHECK-ARGUMENT's USE-VALUE restart is checked again"
         (eql 7 (handler-bind ((falsify:invalid-argument
                                 (lambda (c)
                                   (if (eql (falsify:invalid-argument-value c) :x)
                                       (use-value "still wrong" c)
                                       (use-value 7 c)))))
                  (falsify::check-argument 'op 'n :x 'integer "an integer"))))
  (check "INVARIANT returns NIL when the form holds" (null (falsify::invariant (= 1 1))))
  (check "INVARIANT signals with its form and evaluated details"
         (let ((n 0))
           (handler-case (progn (falsify::invariant (plusp n) :n n) nil)
             (falsify:falsify-internal-error (c)
               (and (equal (falsify:falsify-internal-error-invariant c) '(plusp n))
                    (equal (falsify:falsify-internal-error-details c) '(:n 0))))))))

(define-bootstrap-group harness
  ;; The harness checks itself, through a private group list.
  (check "a failing check, a signalling check and an escaping error are each counted once"
         (let ((*groups* '()))
           (define-bootstrap-group inner
             (check "true" t)
             (check "false" nil)
             (check "signals" (error "boom"))
             (error "escapes"))
           (multiple-value-bind (passed failed) (run-bootstrap :stream (make-broadcast-stream))
             (and (= passed 1) (= failed 3)))))
  (check-signals "ERRORP signals when a check fails" error
                 (let ((*groups* '()))
                   (define-bootstrap-group inner (check "false" nil))
                   (run-bootstrap :stream (make-broadcast-stream) :errorp t)))
  (check "redefining a group replaces it"
         (let ((*groups* '()))
           (define-bootstrap-group inner (check "false" nil))
           (define-bootstrap-group inner (check "true" t))
           (and (= 1 (length *groups*))
                (equal (multiple-value-list (run-bootstrap :stream (make-broadcast-stream))) '(1 0))))))
