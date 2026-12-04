;;;; tests/fixtures-experiments.lisp
;;;;
;;;; Root suites with trials, factors and experiments, for the self-tests
;;;; in tests/experiments.lisp to run and inspect.

(in-package #:cl-falsify/tests)

(defvar *runs* 0)
(defvar *hook-log* '())

(falsify:defsuite trials-fixtures)

(falsify:deftest tf-seven (:suite trials-fixtures :trials 7)
  (incf *runs*)
  (falsify:expect t))

(falsify:deftest tf-default (:suite trials-fixtures)
  (falsify:expect t))

(falsify:deftest tf-factors (:suite trials-fixtures :claim "every draw is below 900")
  (falsify:with-factors ((n (falsify:integers 0 999)) (colour '(:red :green)))
    (falsify:observe 'drawn n)
    (falsify:observe 'flag)
    (falsify:expect (< n 900))
    (falsify:expect (member colour '(:red :green)))))

(falsify:deftest tf-flaky (:suite trials-fixtures :trials 20)
  (falsify:with-factors ((n (falsify:integers 1 4)))
    (when (= n 4) (error "four"))
    (falsify:expect t)))

(falsify:defsuite experiment-fixtures)

(falsify:defexperiment ef-factorial (:suite experiment-fixtures :trials 2
                                     :factors ((size from 1 to 3) (mode '(:a :b)))
                                     :before-experiment (lambda () (push :start *hook-log*))
                                     :after-experiment (lambda () (push :end *hook-log*))
                                     :before-trial (lambda (f) (push (list :before f) *hook-log*))
                                     :after-trial (lambda (f) (push (list :after f) *hook-log*)))
  (falsify:with-factors ((noise (falsify:integers 0 9)))
    (falsify:expect (<= size 2))
    (falsify:expect (<= 0 noise 9))))

(falsify:defexperiment ef-sampled (:suite experiment-fixtures :design (:sampled 6)
                                   :factors ((x (falsify:integers 0 99)) (y '(:p :q))))
  (falsify:expect (<= 0 x 99)))

(falsify:defexperiment ef-bad-setup (:suite experiment-fixtures :factors ((x '(1 2)))
                                     :before-experiment (lambda () (error "setup broke")))
  (incf *runs*)
  (falsify:expect t))

(falsify:defsuite skip-trial-fixtures)
(falsify:deftest stf-odd-fails (:suite skip-trial-fixtures :trials 6)
  (falsify:with-factors ((n (falsify:integers 1 6)))
    (when (oddp n) (error "odd"))
    (falsify:expect (evenp n))))

(falsify:defsuite log-fixtures)
(define-condition stop-here (error) ())
(defvar *stop-at* nil)
(falsify:defexperiment lf-ten (:suite log-fixtures :factors ((n from 1 to 10)))
  (incf *runs*)
  (when (eql *runs* *stop-at*) (error 'stop-here))
  (falsify:observe 'square (* n n))
  (falsify:expect (< n 9)))
