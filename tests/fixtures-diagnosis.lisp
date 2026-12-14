;;;; tests/fixtures-diagnosis.lisp
;;;;
;;;; Root suites for the diagnosis self-tests in tests/diagnosis.lisp to run
;;;; and diagnose.

(in-package #:cl-falsify/tests)

(falsify:defsuite diagnosis-fixtures)

(defun parse-ok-p (depth encoding)
  (declare (ignore encoding))
  (< depth 208))

;; Fails from depth 208 on, whatever the encoding.
(falsify:defexperiment df-depth (:suite diagnosis-fixtures :trials 2
                                 :factors ((depth '(1 4 16 64 256)) (encoding '(:utf-8 :latin-1))))
  (falsify:expect (parse-ok-p depth encoding)))

;; Fails for draws of 90 and over.
(falsify:deftest df-draws (:suite diagnosis-fixtures :trials 30)
  (falsify:with-factors ((n (falsify:integers 0 99)))
    (falsify:expect (< n 90))))

;; A standard object, not a hash table: CLISP prints hash tables readably.
(defclass opaque-thing () ())
(defvar *opaque-level* (make-instance 'opaque-thing))

;; A design factor with a level that can't be printed readably.
(falsify:defexperiment df-opaque (:suite diagnosis-fixtures
                                  :factors ((thing (list 1 *opaque-level*))))
  (falsify:expect (eql thing 1)))

(falsify:deftest df-passes (:suite diagnosis-fixtures)
  (falsify:expect t))
