;;;; tests/parachute/sample.lisp
;;;;
;;;; A Parachute test file for the converter's self-tests: one assertion per
;;;; test, so each test's outcome shows one translation.  Never loaded by
;;;; cl-falsify's systems; tests/convert.lisp converts it as text.

(defpackage #:cl-falsify-parachute-sample
  (:use #:cl #:parachute))
(in-package #:cl-falsify-parachute-sample)

;; Plain assertions
(define-test true-passes (true (+ 1 1)))
(define-test true-fails (true nil))
(define-test false-passes (false nil))
(define-test false-fails (false 3))

;; IS and ISNT: Parachute calls the comparator with the value, then the expected value
(define-test is-eql (is eql 3 (+ 1 2)))
(define-test is-equal-fails (is equal "a" "b"))
(define-test is-less-passes (is < 5 3))
(define-test is-less-fails (is < 3 5))
(define-test is-sharp-quote (is #'string= "ab" (concatenate 'string "a" "b")))
(define-test is-lambda (is (lambda (value expected) (> value expected)) 1 2))
(define-test isnt-passes (isnt eql 1 2))
(define-test isnt-fails (isnt = 2 2))
(define-test isnt-order
  (let ((x 4))
    (isnt < (incf x) 3)))

;; Multiple values
(define-test is-values-same (is-values (floor 7 2) (= 3) (= 1)))
(define-test is-values-mixed (is-values (values 1 "a") (= 1) (equal "a") "two values"))
(define-test is-values-too-many (is-values (values 1 2) (= 1)))
(define-test is-values-less (is-values (values 1 2) (< 2) (< 3)))
(define-test isnt-values-passes (isnt-values (values 1 2) (= 5) (= 6)))

;; Conditions and types
(define-test fail-passes (fail (error "expected")))
(define-test fail-other-type (fail (error "not a type error") 'type-error))
(define-test fail-warning (fail (warn "a warning") warning))
(define-test fail-nothing (fail 1))
(define-test of-type-passes (of-type integer 5))
(define-test of-type-fails (of-type string 5))
(define-test finish-passes (finish 1))
(define-test finish-fails (finish (error "stops")))

;; Descriptions, groups and names
(define-test described (true nil "the value was ~a" 3))
(define-test grouped (group (inner) (true t)))
(define-test "a test with a string name" (true t))
(define-test finish (true t))

;; Parents
(define-test container)
(define-test (container named-child) (true t))
(define-test keyword-child :parent container (false t))
(define-test string-child :parent "CONTAINER" (true t))
(define-test outer
  (define-test inner-child (true t)))
