;;;; tests/fixtures.lisp
;;;;
;;;; Suites for the self-tests to run and inspect.  Each is a root suite of
;;;; its own, so running the self-tests never runs them directly.

(in-package #:cl-falsify/tests)

(defvar *fixture-log* '())

;;; Every status

(falsify:deffixture outer-logged (run)
  (push :outer-before *fixture-log*)
  (unwind-protect (funcall run) (push :outer-after *fixture-log*)))

(falsify:deffixture inner-logged (run)
  (push :inner-before *fixture-log*)
  (unwind-protect (funcall run) (push :inner-after *fixture-log*)))

(falsify:defsuite statuses :fixtures (outer-logged))
(falsify:defsuite statuses-inner :parent statuses :fixtures (inner-logged))

(falsify:deftest st-passes (:suite statuses :claim "addition works")
  (falsify:expect (= 2 (+ 1 1)))
  (falsify:expect-equal 4 (* 2 2)))

(falsify:deftest st-falsified (:suite statuses :claim "2 + 2 is 5")
  (falsify:expect (= 5 (+ 2 2)) "on purpose")
  (falsify:expect-equal 5 (+ 2 2))
  (falsify:expect-values '(1 2) (floor 7 2))
  (falsify:expect-signals division-by-zero (/ 1 1))
  (falsify:expect-no-signal (error "oops"))
  (falsify:expect t))

(falsify:deftest st-errors (:suite statuses) (falsify:expect t) (error "boom"))

(falsify:deftest st-exhausts (:suite statuses)
  ;; Exhausts the stack only where that is recoverable; see probes.lisp.
  (exhaust-stack))

(falsify:deftest st-skipped (:suite statuses :skip "not on this platform") (error "never run"))
(falsify:deftest st-pending (:suite statuses :pending t) (error "never run"))
(falsify:deftest st-silent (:suite statuses))
(falsify:deftest st-returns-early (:suite statuses)
  (falsify:expect t)
  (return-from st-returns-early)
  (falsify:expect nil))

(falsify:deftest st-inner (:suite statuses-inner :fixtures (test-fixture))
  (push :body *fixture-log*)
  (falsify:expect t))

(falsify:deffixture test-fixture (run)
  (push :test-before *fixture-log*)
  (unwind-protect (funcall run) (push :test-after *fixture-log*)))

;;; Fixtures used wrongly

(falsify:deffixture never-continues (run) (declare (ignore run)) :nothing)
(falsify:deffixture continues-twice (run) (funcall run) (funcall run))
(falsify:deffixture fixture-errors (run) (declare (ignore run)) (error "fixture broke"))

(falsify:defsuite bad-fixtures)
(falsify:deftest bf-never (:suite bad-fixtures :fixtures (never-continues)) (falsify:expect t))
(falsify:deftest bf-twice (:suite bad-fixtures :fixtures (continues-twice)) (falsify:expect t))
(falsify:deftest bf-errors (:suite bad-fixtures :fixtures (fixture-errors)) (falsify:expect t))
(falsify:deftest bf-unknown (:suite bad-fixtures :fixtures (no-such-fixture)) (falsify:expect t))

;;; Restarts

(defvar *attempts* 0)

(falsify:defsuite restarts)
(falsify:deftest rs-flaky (:suite restarts :claim "passes on the second attempt")
  (incf *attempts*)
  (when (< *attempts* 2) (error "first attempt fails"))
  (falsify:expect t))
(falsify:deftest rs-broken (:suite restarts) (error "always fails"))
(falsify:deftest rs-after (:suite restarts) (falsify:expect t))

(falsify:defsuite retries-itself)
(falsify:deftest ri-loops (:suite retries-itself :claim "invokes its own RETRY-TRIAL restart")
  (falsify:expect t)
  (falsify:retry-trial))

;;; Non-local exits

(falsify:defsuite exits)
(falsify:deftest ex-before (:suite exits) (falsify:expect t))
(falsify:deftest ex-throws (:suite exits)
  (falsify:expect t)
  (throw 'self-test-exit :left))
(falsify:deftest ex-after (:suite exits) (falsify:expect t))

;;; A small suite for the exact text of a report

(defclass unprintable () ())
(defmethod print-object ((x unprintable) stream)
  (declare (ignore stream))
  (error "can't print me"))

(falsify:defsuite report-text)
(falsify:deftest rt-ok (:suite report-text :claim "fine") (falsify:expect t))
(falsify:deftest rt-bad (:suite report-text :claim "wrong")
  (falsify:expect-equal 1 2)
  (falsify:expect-equal :a (make-instance 'unprintable)))
(falsify:deftest rt-err (:suite report-text) (error "plain error"))
(falsify:deftest rt-skip (:suite report-text :skip "a reason"))
