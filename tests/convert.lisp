;;;; tests/convert.lisp
;;;;
;;;; Self-tests for converting Parachute test files.
;;;;
;;;; tests/parachute/sample.lisp has one assertion per test.  +PARACHUTE-
;;;; OUTCOMES+ is what real Parachute gave for each of its tests: Parachute
;;;; from GitHub, commit 9a6679e (2025-08-13), with its dependencies, run on
;;;; SBCL 2.6.11 on 2026-12-03 in a separate image (never a dependency of
;;;; cl-falsify).  The converted tests must reach the same outcome, test by
;;;; test.
;;;;
;;;; The sample is converted and loaded when this file loads: defining
;;;; tests during a run is refused.

(in-package #:cl-falsify/tests)

(falsify:defsuite convert-tests :parent self-tests)

(defparameter +parachute-outcomes+
  '(("DESCRIBED" . :failed) ("FAIL-NOTHING" . :failed) ("FAIL-OTHER-TYPE" . :failed)
    ("FAIL-PASSES" . :passed) ("FAIL-WARNING" . :passed) ("FALSE-FAILS" . :failed)
    ("FALSE-PASSES" . :passed) ("FINISH" . :passed) ("FINISH-FAILS" . :failed)
    ("FINISH-PASSES" . :passed) ("GROUPED" . :passed) ("INNER-CHILD" . :passed)
    ("IS-EQL" . :passed) ("IS-EQUAL-FAILS" . :failed) ("IS-LAMBDA" . :passed)
    ("IS-LESS-FAILS" . :failed) ("IS-LESS-PASSES" . :passed) ("IS-SHARP-QUOTE" . :passed)
    ("IS-VALUES-LESS" . :passed) ("IS-VALUES-MIXED" . :passed) ("IS-VALUES-SAME" . :passed)
    ("IS-VALUES-TOO-MANY" . :failed) ("ISNT-FAILS" . :failed) ("ISNT-ORDER" . :failed)
    ("ISNT-PASSES" . :passed) ("ISNT-VALUES-PASSES" . :passed) ("KEYWORD-CHILD" . :failed)
    ("NAMED-CHILD" . :passed) ("OF-TYPE-FAILS" . :failed) ("OF-TYPE-PASSES" . :passed)
    ("STRING-CHILD" . :passed) ("TRUE-FAILS" . :failed) ("TRUE-PASSES" . :passed)
    ("a test with a string name" . :passed))
  "Each leaf test of tests/parachute/sample.lisp and its status under real Parachute.")

(defun parachute-sample-path ()
  (asdf:system-relative-pathname "cl-falsify" "tests/parachute/sample.lisp"))

(defun temporary-lisp-path (stem)
  (merge-pathnames (format nil "cl-falsify-~A-~D.lisp" stem (random 1000000000)) (uiop:temporary-directory)))

(defvar *converted-sample* nil
  "(output-text issues) from converting the sample when this file loaded.")

(let ((path (temporary-lisp-path "converted")))
  (unwind-protect
       (multiple-value-bind (output issues) (falsify:convert-file (parachute-sample-path) :output path)
         (load output)
         (setf *converted-sample* (list (uiop:read-file-string output) issues)))
    (when (probe-file path) (delete-file path))))

(defun converted-sample-tests ()
  (let ((package (find-package '#:cl-falsify-parachute-sample)))
    (remove-if-not (lambda (name) (eq (symbol-package name) package))
                   (mapcar #'falsify:test-name (falsify:list-tests)))))

(falsify:deftest parachute-outcomes (:suite convert-tests :claim "each converted test passes or fails as it did under Parachute")
  (let* ((report (quiet-run (converted-sample-tests)))
         (outcomes (mapcar (lambda (r) (cons (string (falsify:result-name r))
                                             (if (eq (falsify:result-verdict r) :corroborated) :passed :failed)))
                           (falsify:report-results report))))
    (falsify:expect-equal (length +parachute-outcomes+) (length outcomes) :description "every test converted")
    (dolist (expected +parachute-outcomes+)
      (falsify:expect-equal (cdr expected) (cdr (assoc (car expected) outcomes :test #'string=))
                            :description (car expected)))
    (falsify:expect-equal '("the value was 3")
                          (mapcar #'falsify:prediction-description
                                  (falsify:result-predictions (find "DESCRIBED" (falsify:report-results report)
                                                                    :key (lambda (r) (string (falsify:result-name r)))
                                                                    :test #'string=)))
                          :description "a description with format arguments")))

(falsify:deftest parachute-sample-text (:suite convert-tests :claim "the output keeps the file's text and translates its tests")
  (destructuring-bind (text issues) *converted-sample*
    (falsify:expect-equal '((:note "Parachute was removed from the package definition.")
                            (:note "GROUP only groups results in Parachute's report; its forms run here as a PROGN."))
                          (mapcar (lambda (i) (list (getf i :kind) (getf i :text))) issues))
    (falsify:expect (search (format nil "(defpackage #:cl-falsify-parachute-sample~%  (:use #:cl))") text)
                    "Parachute is out of the package's :USE")
    (falsify:expect (search ";; IS and ISNT: Parachute calls the comparator with the value, then the expected value" text)
                    "comments between forms are kept")
    (falsify:expect (search "(cl-falsify:deftest |a test with a string name| ()" text))
    (falsify:expect (search "(cl-falsify:defsuite container)" text))
    (falsify:expect (search "(cl-falsify:deftest string-child (:suite container)" text))
    (falsify:expect (search "(cl-falsify:deftest inner-child (:suite outer)" text) "a nested test")
    (falsify:expect (search "(funcall '< actual expected)" text) "value first, as Parachute calls it")
    (falsify:expect (null (search "define-test" text)) "nothing left untranslated")))

(defun convert-text (text &rest keys)
  "Convert TEXT, written to a temporary file; returns the output's text and the issues."
  (let ((in (temporary-lisp-path "input")) (out (temporary-lisp-path "output")))
    (unwind-protect
         (progn
           (with-open-file (s in :direction :output :if-exists :supersede) (write-string text s))
           (multiple-value-bind (output issues) (apply #'falsify:convert-file in :output out keys)
             (values (uiop:read-file-string output) issues)))
      (dolist (p (list in out)) (when (probe-file p) (delete-file p))))))

(defparameter +untranslatable-sample+
  "(defpackage #:cl-falsify-parachute-left (:use #:cl #:parachute))
(in-package #:cl-falsify-parachute-left)
(define-test skipped (skip \"later\" (true nil)))
(define-test fixed :fix (*print-base*) (true t))
(define-test compiled (fail-compile (frob)))
(define-test featured #+sbcl (true t) #-sbcl (true nil))
(define-test commented
  ;; a comment
  (true t))
(define-test prefixed (parachute:test 'skipped))
(define-test special (true parachute:*context*))
(define-test parent (true t))
(define-test child :parent parent (true t))
(define-test elsewhere :parent other-file (true t))
(define-test local-words (let ((value 1) (name 2)) (is = value (1- name))))
(define-test sharp-quote (true (functionp #'test)))
(test 'skipped)
(defvar *kept* 1)
(no-such-package-anywhere:frob)
")

(falsify:deftest parachute-left-as-it-was (:suite convert-tests :claim "what can't be translated is left as commented text, with the reason")
  (multiple-value-bind (text issues) (convert-text +untranslatable-sample+)
    (flet ((issue (line kind) (find-if (lambda (i) (and (eql (getf i :line) line) (eq (getf i :kind) kind))) issues))
           ;; The sample is a literal in this file, so it has the file's line ends,
           ;; CR LF in a checkout on Windows; they are read as LF here.
           (has (s) (search s (remove #\Return text))))
      (falsify:expect (search "SKIP" (getf (issue 3 :left) :text)))
      (falsify:expect (search ":FIX" (getf (issue 4 :left) :text)))
      (falsify:expect (search "FAIL-COMPILE" (getf (issue 5 :left) :text)))
      (falsify:expect (search "feature expressions" (getf (issue 6 :left) :text)))
      (falsify:expect (search "comments inside" (getf (issue 7 :note) :text)) "converted, with a note")
      (falsify:expect (search "TEST with a package prefix" (getf (issue 10 :left) :text)))
      (falsify:expect (search "*CONTEXT*" (getf (issue 11 :left) :text)))
      (falsify:expect (search "both checks and child tests" (getf (issue 12 :left) :text)))
      (falsify:expect (search "OTHER-FILE isn't in this file" (getf (issue 14 :note) :text)))
      (falsify:expect (null (issue 15 :left)) "Parachute's plain words as variables are fine")
      (falsify:expect (search "function TEST" (getf (issue 16 :left) :text)))
      (falsify:expect (search "TEST outside DEFINE-TEST" (getf (issue 17 :left) :text)))
      (falsify:expect (null (issue 18 :left)) "a form without Parachute is copied")
      (falsify:expect (search "can't be read here" (getf (issue 19 :left) :text)))
      (falsify:expect (has ";; (define-test skipped (skip \"later\" (true nil)))"))
      (falsify:expect (has ";;; FALSIFY-CONVERT left as it was: it uses Parachute's SKIP"))
      (falsify:expect (has "(cl-falsify:defsuite parent)") "the parent's suite is still written")
      (falsify:expect (has "(cl-falsify:deftest child (:suite parent)"))
      (falsify:expect (has "(let ((value 1) (name 2))"))
      (falsify:expect (has (format nil "(defvar *kept* 1)~%")))
      (falsify:expect (has ";; (no-such-package-anywhere:frob)"))
      (falsify:expect (handler-case (with-input-from-string (s text)
                                      (with-standard-io-syntax
                                        (let ((*read-eval* nil) (*package* (find-package '#:cl-falsify/tests)))
                                          (loop for form = (read s nil s) until (eq form s) count t))))
                        (error () nil))
                      "the output reads, Parachute or not"))
    (falsify:expect (null (find-package '#:cl-falsify-parachute-left)) "temporary packages are deleted")))

(falsify:deftest parachute-stub (:suite convert-tests :claim "the stub package is made and deleted, and an existing PARACHUTE is left alone")
  (when (find-package '#:parachute) (falsify:skip-test "Parachute is loaded in this image"))
  (convert-text "(define-test x (true t))")
  (falsify:expect (null (find-package '#:parachute)) "the stub is deleted")
  (let ((p (make-package "PARACHUTE" :use '())))
    (unwind-protect
         (progn
           (export (intern "TRUE" p) p)
           (export (intern "DEFINE-TEST" p) p)
           (multiple-value-bind (text issues)
               (convert-text "(in-package #:cl-falsify/tests) (parachute:define-test uses-existing (parachute:true t))")
             (declare (ignore issues))
             (falsify:expect (search "(cl-falsify:deftest uses-existing ()" text)))
           (falsify:expect (eq p (find-package '#:parachute)) "left alone"))
      (delete-package p))))

(falsify:deftest parachute-nicknames (:suite convert-tests :claim "IN-PACKAGE may name a package by a nickname its DEFPACKAGE gives")
  ;; Found 2026-12-04: array-utils' tests define ARRAY-UTILS-TEST with the
  ;; nickname ORG.SHIRAKUMO.ARRAY-UTILS.TEST and select it by the nickname.
  (multiple-value-bind (text issues)
      (convert-text "(defpackage #:cl-falsify-nickname-test (:use #:cl #:parachute) (:shadow #:run)
  (:nicknames #:cl-falsify-nickname-alias))
(in-package #:cl-falsify-nickname-alias)
(define-test uses-run (true (run)))
(define-test skips (skip \"later\" (true t)))
")
    (falsify:expect (notany (lambda (i) (search "isn't defined" (getf i :text))) issues)
                    "the package is found by its nickname")
    (falsify:expect (search "(cl-falsify:deftest uses-run ()" text))
    (falsify:expect (search "(cl-falsify:expect (run))" text) "RUN read as the package's own, shadowed symbol")
    (falsify:expect-equal '(1 5) (mapcar (lambda (i) (getf i :line)) issues) :description "issues in line order")
    (falsify:expect (null (find-package '#:cl-falsify-nickname-alias)) "deleted with its package")))

(falsify:deftest convert-misuse (:suite convert-tests)
  (falsify:expect-signals falsify:invalid-argument (falsify:convert-file #p"/no/such/file.lisp"))
  (falsify:expect-signals falsify:invalid-argument (falsify:convert-file (parachute-sample-path) :from :fiveam))
  (falsify:expect-signals falsify:invalid-argument (falsify:convert-file (parachute-sample-path) :if-exists :append))
  (falsify:expect-signals falsify:invalid-argument (falsify:convert-file (parachute-sample-path) :output (parachute-sample-path))
                          :description "never over the input")
  (let ((out (temporary-lisp-path "exists")))
    (unwind-protect
         (progn
           (with-open-file (s out :direction :output :if-exists :supersede) (write-string ";; mine" s))
           (falsify:expect-signals falsify:invalid-argument (falsify:convert-file (parachute-sample-path) :output out)
                                   :description "an existing file, without :IF-EXISTS :SUPERSEDE")
           (falsify:expect-equal ";; mine" (uiop:read-file-string out) :description "untouched"))
      (delete-file out)))
  (falsify:expect-equal "sample-falsify" (pathname-name (falsify::default-output-path (parachute-sample-path)))))
