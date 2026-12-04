;;;; tests/fixtures-evidence.lisp
;;;;
;;;; Root suites whose tests get each verdict, for the self-tests in
;;;; tests/evidence.lisp to run and inspect.

(in-package #:cl-falsify/tests)

(defvar *calls* 0)

(falsify:defsuite verdict-fixtures)

(falsify:deftest vf-property (:suite verdict-fixtures :trials 100 :claim "every draw is below 95")
  (falsify:with-factors ((n (falsify:integers 0 99)))
    (falsify:expect (< n 95))))

;; Fails on the third call only, whatever the seed, so its replay passes.
(falsify:deftest vf-flaky (:suite verdict-fixtures :trials 10)
  (falsify:expect (/= 3 (incf *calls*))))

;; Fails every time, but with a different message each time.
(falsify:deftest vf-different (:suite verdict-fixtures :trials 2)
  (error "call ~D" (incf *calls*)))

(falsify:deftest vf-few (:suite verdict-fixtures :trials 10 :evidence (:max-failure-rate 1/20))
  (falsify:expect t))

(falsify:deftest vf-enough (:suite verdict-fixtures :trials 59 :evidence (:max-failure-rate 1/20))
  (falsify:expect t))

(falsify:deftest vf-plain (:suite verdict-fixtures :trials 10)
  (falsify:expect t))

(falsify:defsuite effect-fixtures)

(falsify:defexperiment vf-sizes (:suite effect-fixtures :trials 5
                                 :factors ((size from 1 to 4) (mode '(:a :b))))
  (falsify:expect (< size 4)))
