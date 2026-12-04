;;;; tests/evidence.lisp
;;;;
;;;; Self-tests for the statistics, checked against published values where
;;;; there are any, and for verdicts and their reports.
;;;;
;;;; Sources of the expected values:
;;;; - Newcombe, Stat. Med. 17 (1998) 857-872, Table I: Wilson (method 3)
;;;;   and Clopper-Pearson (method 5) 95% limits for 81/263, 15/148, 0/20
;;;;   and 1/29.
;;;; - R's fisher.test documentation: the TeaTasting example, p = 0.2429.
;;;; - Wikipedia, "Holm-Bonferroni method": p-values 0.01, 0.04, 0.03,
;;;;   0.005 adjust to 0.03, 0.06, 0.06, 0.02.
;;;; - The standard normal 97.5% quantile, 1.959963984540054.
;;;; Values with no published source (the 2 x 3 and 2 x 5 Fisher tests, the
;;;; exact permutation test) were cross-checked against a separate brute-
;;;; force enumeration in Python with exact fractions, when this step was
;;;; written.

(in-package #:cl-falsify/tests)

(falsify:defsuite statistics-tests :parent self-tests)
(falsify:defsuite verdict-tests :parent self-tests)

(defun near (a b &optional (tolerance 5d-5))
  (<= (abs (- a b)) tolerance))

;;; Statistics

(falsify:deftest normal-quantiles (:suite statistics-tests :claim "the normal quantile matches published values")
  (falsify:expect (near (falsify:normal-quantile 39/40) 1.959963984540054d0 1d-15))
  (falsify:expect (near (falsify:normal-quantile 199/200) 2.5758293035489004d0 1d-14))
  (falsify:expect (near (falsify:normal-quantile 0.84134474606854293d0) 1d0 1d-12) "Phi(1)")
  (falsify:expect-equal (- (falsify:normal-quantile 39/40)) (falsify:normal-quantile 1/40)
                        :description "symmetric")
  (falsify:expect-equal 0d0 (falsify:normal-quantile 1/2))
  (falsify:expect-signals falsify:invalid-argument (falsify:normal-quantile 1))
  (falsify:expect-signals falsify:invalid-argument (falsify:normal-quantile 0)))

(defparameter +newcombe-table-1+
  ;; successes n wilson-low wilson-high clopper-pearson-high
  '((81 263 0.2553 0.3662 0.3676)
    (15 148 0.0624 0.1605 0.1617)
    (0 20 0.0000 0.1611 0.1684)
    (1 29 0.0061 0.1718 0.1776)))

(falsify:deftest wilson-newcombe (:suite statistics-tests :claim "Wilson intervals match Newcombe's Table I")
  (loop for (x n low high) in +newcombe-table-1+
        do (multiple-value-bind (l h) (falsify:wilson-interval x n)
             (falsify:expect-equal (list low high) (list (/ (round l 1/10000) 10000.0)
                                                         (/ (round h 1/10000) 10000.0))
                                   :test (lambda (a b) (every #'near a b))
                                   :description (format nil "~D/~D" x n))))
  (falsify:expect-equal '(0d0 1d0) (multiple-value-list (falsify:wilson-interval 0 1 :confidence 1/1000000))
                        :test (lambda (a b) (and (= (first a) (first b)) (< (second b) 1)))
                        :description "0 successes gives a lower limit of exactly 0")
  (falsify:expect-signals falsify:invalid-argument (falsify:wilson-interval 3 2))
  (falsify:expect-signals falsify:invalid-argument (falsify:wilson-interval 1 2 :confidence 95)))

(falsify:deftest clopper-pearson-newcombe (:suite statistics-tests :claim "exact upper bounds match Newcombe's Table I")
  ;; A two-sided 95% interval's upper limit is the one-sided 97.5% bound.
  (loop for (x n nil nil high) in +newcombe-table-1+
        do (falsify:expect (near (falsify:binomial-upper-bound x n :confidence 975/1000) high)
                           (format nil "~D/~D" x n)))
  (falsify:expect (near (falsify:binomial-upper-bound 0 200) (- 1 (expt 0.05d0 1/200)) 1d-15)
                  "no failures: 1 - (1 - c)^(1/n)")
  (falsify:expect (< (falsify:binomial-upper-bound 0 200) 3/200) "below the rule of three's 3/n")
  (falsify:expect-equal 1d0 (falsify:binomial-upper-bound 5 5)))

(defun rational-binomial-cdf (k n p)
  "P(X <= K) for X ~ Binomial(N, P), by the textbook sum, exactly: an
independent check on BINOMIAL-UPPER-BOUND's integer arithmetic."
  (loop for i from 0 to k
        sum (* (falsify::binomial n i) (expt p i) (expt (- 1 p) (- n i)))))

(falsify:deftest clopper-pearson-defining-property (:suite statistics-tests :trials 40
                                                    :claim "at the bound P(X <= k) is at most alpha, and just below it above")
  (falsify:with-factors ((n (falsify:integers 2 60)))
    (falsify:with-factors ((k (falsify:integers 1 (1- n))))
      (let* ((bound (falsify:binomial-upper-bound k n))
             (below (- bound (* bound double-float-epsilon 2))))
        (falsify:expect (<= (rational-binomial-cdf k n (rational bound)) 1/20) "at the bound")
        (falsify:expect (> (rational-binomial-cdf k n (rational below)) 1/20) "two units in the last place below it")))))

(falsify:deftest clopper-pearson-many-failures (:suite statistics-tests
                                                :claim "a bound for a test that fails in most of its trials is cheap")
  ;; Before 2026-12-04 the rational summation consed about 1.2 GB for 84 of
  ;; 100, and larger counts exhausted SBCL's default heap.  0.896988800484348
  ;; is the old, exact computation's result.
  (falsify:expect (near (falsify:binomial-upper-bound 84 100) 0.896988800484348d0 1d-15))
  (falsify:expect (< 0.95 (falsify:binomial-upper-bound 280 300) 0.96))
  #+sbcl
  (let ((before (sb-ext:get-bytes-consed)))
    (falsify:binomial-upper-bound 280 300)
    (falsify:expect (< (- (sb-ext:get-bytes-consed) before) 300000000)
                    "under 300 MB consed for 280 of 300 (it was about 1.5 GB)")))

(falsify:deftest trials-needed-exact (:suite statistics-tests :claim "the fewest failure-free trials for a bound")
  (falsify:expect-equal 59 (falsify:trials-needed 1/20))
  (falsify:expect-equal 299 (falsify:trials-needed 1/100))
  (loop for (rate c) in '((1/20 95/100) (1/100 99/100) (1/3 1/2) (1/1000 95/100))
        do (let ((n (falsify:trials-needed rate :confidence c)))
             (falsify:expect (and (<= (expt (- 1 rate) n) (- 1 c))
                                  (or (= n 1) (> (expt (- 1 rate) (1- n)) (- 1 c))))
                             (format nil "~A at ~A: ~D is the least" rate c n))))
  (falsify:expect-signals falsify:invalid-argument (falsify:trials-needed 0)))

(falsify:deftest fisher-exact-values (:suite statistics-tests :claim "Fisher's exact test, exactly")
  (falsify:expect-equal 17/70 (falsify:fisher-exact-test '((3 1) (1 3)) :alternative :greater)
                        :description "R's TeaTasting example, 0.2429")
  (falsify:expect-equal 17/35 (falsify:fisher-exact-test '((3 1) (1 3))) :description "two-sided")
  (falsify:expect-equal 3/143 (falsify:fisher-exact-test '((0 3 5) (6 3 1))))
  (falsify:expect-equal 11157650602762502/100359650069595970217703
                        (falsify:fisher-exact-test '((20 18 15 10 5) (0 2 5 10 15)))
                        :description "2 x 5, with unequal columns")
  (falsify:expect-equal 1 (falsify:fisher-exact-test '((0 0) (4 6))) :description "no failures at all")
  (falsify:expect (<= (falsify:fisher-exact-test '((2 15) (10 3)) :alternative :less)
                      (falsify:fisher-exact-test '((2 15) (10 3))))
                  "a one-sided p-value is at most the two-sided one here"))

(falsify:deftest fisher-simulated (:suite statistics-tests :claim "a simulated p-value approaches the exact one")
  (multiple-value-bind (p kind) (falsify:fisher-exact-test '((0 3 5) (6 3 1)) :simulate 9999 :prng (falsify:make-prng 1))
    (falsify:expect-equal :sampled kind)
    (falsify:expect (near p 3/143 0.01))
    (falsify:expect-equal p (falsify:fisher-exact-test '((0 3 5) (6 3 1)) :simulate 9999 :prng (falsify:make-prng 1))
                          :description "the same PRNG seed gives the same p-value"))
  (falsify:expect-equal :exact (nth-value 1 (falsify:fisher-exact-test '((0 3 5) (6 3 1)))))
  (falsify:expect-equal :sampled
                        (nth-value 1 (cl-falsify::effect-p-value '((2 5 8 12 15 20 25 30) (48 45 42 38 35 30 25 20)) 1))
                        :description "a factor's effect is simulated when the exact test is too big")
  (falsify:expect-signals falsify:invalid-argument
                          (falsify:fisher-exact-test '((3 1) (1 3)) :alternative :greater :simulate 99)))

(falsify:deftest fisher-misuse (:suite statistics-tests)
  (falsify:expect-signals falsify:invalid-argument (falsify:fisher-exact-test '((1 2) (3 4) (5 6))))
  (falsify:expect-signals falsify:invalid-argument (falsify:fisher-exact-test '((1 -2) (3 4))))
  (falsify:expect-signals falsify:invalid-argument (falsify:fisher-exact-test '((1 2) (3))))
  (falsify:expect-signals falsify:invalid-argument (falsify:fisher-exact-test '((0 0) (0 0))))
  (falsify:expect-signals falsify:invalid-argument
                          (falsify:fisher-exact-test '((1 2 3) (4 5 6)) :alternative :greater))
  (falsify:expect-signals falsify:computation-limit-exceeded
                          (falsify:fisher-exact-test '((20 18 15 10 5) (0 2 5 10 15)) :limit 10)))

(falsify:deftest holm-wikipedia (:suite statistics-tests :claim "Holm's adjustment matches the worked example")
  (falsify:expect-equal '(3/100 6/100 6/100 2/100) (falsify:holm-adjust '(1/100 4/100 3/100 5/1000)))
  (falsify:expect-equal '(1 1) (falsify:holm-adjust '(6/10 7/10)) :description "capped at 1")
  (falsify:expect-equal '() (falsify:holm-adjust '()))
  (falsify:expect-signals falsify:invalid-argument (falsify:holm-adjust '(2))))

(defparameter +treated+ '(16 23 38 94 99 141 197))
(defparameter +control+ '(10 27 30 40 46 51 52 104 146))

(falsify:deftest permutation-tests (:suite statistics-tests :claim "exact when small, seeded when sampled")
  (falsify:expect-equal '(1613/11440 :exact)
                        (multiple-value-list (falsify:permutation-test +treated+ +control+ :alternative :greater
                                                                                           :permutations 20000)))
  (multiple-value-bind (p kind) (falsify:permutation-test +treated+ +control+ :alternative :greater
                                                                              :prng (falsify:make-prng 1))
    (falsify:expect-equal :sampled kind)
    (falsify:expect (near p 1613/11440 0.02) "close to the exact value")
    (falsify:expect-equal p (falsify:permutation-test +treated+ +control+ :alternative :greater
                                                                          :prng (falsify:make-prng 1))
                          :description "the same PRNG seed gives the same p-value"))
  (falsify:expect-equal 1 (falsify:permutation-test '(1 2) '(1 2)) :description "identical samples")
  (falsify:expect (near (falsify:permutation-test '(0.1d0 0.2d0 0.3d0) '(0.3d0 0.2d0 0.1d0)) 1 0)
                  "float rounding doesn't lose ties")
  (falsify:expect-signals falsify:invalid-argument (falsify:permutation-test '() '(1))))

(falsify:deftest bootstrap-intervals (:suite statistics-tests :claim "percentile intervals, seeded")
  (let ((data '(1 2 3 4 5 6 7 8 9 10)))
    (flet ((interval (&rest keys)
             (multiple-value-list (apply #'falsify:bootstrap-interval data :prng (falsify:make-prng 1) keys))))
      (falsify:expect-equal (interval) (interval) :description "the same PRNG seed gives the same interval")
      (falsify:expect (destructuring-bind (low high) (interval) (< low 11/2 high)) "contains the sample mean")
      (falsify:expect (destructuring-bind ((l90 h90) (l99 h99)) (list (interval :confidence 9/10)
                                                                      (interval :confidence 99/100))
                        (and (<= l99 l90) (<= h90 h99)))
                      "wider at higher confidence")
      (falsify:expect-equal '(7 7) (multiple-value-list (falsify:bootstrap-interval '(7 7 7) :prng (falsify:make-prng 2)))
                            :description "constant data")
      (falsify:expect-equal '(1 10) (interval :statistic (lambda (xs) (reduce #'max xs)) :confidence 999/1000)
                            :test (lambda (a b) (<= (first b) (second b) (second a)))
                            :description "any statistic"))
    (falsify:expect-signals falsify:invalid-argument (falsify:bootstrap-interval '()))
    (falsify:expect-signals falsify:invalid-argument (falsify:bootstrap-interval data :resamples 0))))

;;; Verdicts

(defun verdict-run (designator &rest keys)
  (setf *calls* 0)
  (apply #'quiet-run designator :seed 4 keys))

(falsify:deftest verdicts (:suite verdict-tests :claim "each verdict, from the evidence of the trials")
  (let ((r (verdict-run 'verdict-fixtures)))
    (flet ((verdict (name) (falsify:result-verdict (result-named r name))))
      (falsify:expect-equal :falsified (verdict 'vf-property) :description "a counterexample that replays")
      (falsify:expect-equal :flaky (verdict 'vf-flaky) :description "a failure whose replay passes")
      (falsify:expect-equal :flaky (verdict 'vf-different) :description "a failure whose replay fails differently")
      (falsify:expect-equal :inconclusive (verdict 'vf-few))
      (falsify:expect-equal :corroborated (verdict 'vf-enough) :description "59 trials bound the rate by 5%")
      (falsify:expect-equal :corroborated (verdict 'vf-plain) :description "no evidence asked for")
      (falsify:expect-equal '(:falsified 1 :flaky 2 :inconclusive 1 :corroborated 2)
                            (falsify:report-verdict-counts r))
      (falsify:expect-equal '(vf-flaky vf-different)
                            (mapcar #'falsify:result-name (falsify:report-verdict-results r :flaky)))
      (falsify:expect-signals falsify:invalid-argument (falsify:report-verdict-results r :passed)))))

(falsify:deftest evidence-values (:suite verdict-tests :claim "the evidence behind a verdict")
  (let* ((r (verdict-run 'verdict-fixtures))
         (property (falsify:result-evidence (result-named r 'vf-property)))
         (flaky (falsify:result-evidence (result-named r 'vf-flaky)))
         (different (falsify:result-evidence (result-named r 'vf-different)))
         (few (falsify:result-evidence (result-named r 'vf-few))))
    (falsify:expect-equal :reproduced (getf (falsify:evidence-replay property) :outcome))
    (falsify:expect-equal (falsify:trial-index (find :failed (falsify:result-trials (result-named r 'vf-property))
                                                     :key #'falsify:trial-status))
                          (getf (falsify:evidence-replay property) :index)
                          :description "the first failing trial is the one replayed")
    (falsify:expect-equal :not-reproduced (getf (falsify:evidence-replay flaky) :outcome))
    (falsify:expect-equal :different (getf (falsify:evidence-replay different) :outcome))
    (falsify:expect-equal '(10 1 1/10) (list (falsify:evidence-trials flaky) (falsify:evidence-failures flaky)
                                             (falsify:evidence-failure-rate flaky)))
    (falsify:expect (multiple-value-bind (low high) (falsify:evidence-failure-rate-interval flaky)
                      (and (< 0 low 1/10 high) (equal (list low high)
                                                      (multiple-value-list (falsify:wilson-interval 1 10)))))
                    "the Wilson interval on the failure rate")
    (falsify:expect-equal 49 (falsify:evidence-trials-needed few))
    (falsify:expect-equal 1/20 (falsify:evidence-max-failure-rate few))
    (falsify:expect-equal 95/100 (falsify:evidence-confidence few))
    (falsify:expect-equal (falsify:binomial-upper-bound 0 10) (falsify:evidence-upper-bound few))
    (falsify:expect-equal 10 (falsify:result-trial-count (result-named r 'vf-flaky))
                          :description "replays don't add trials")))

(falsify:deftest evidence-options (:suite verdict-tests :claim "RUN's :EVIDENCE applies unless a test gives its own")
  (let ((r (verdict-run '(vf-plain vf-enough) :evidence '(:max-failure-rate 1/1000 :confidence 9/10))))
    (falsify:expect-equal :inconclusive (falsify:result-verdict (result-named r 'vf-plain)))
    (falsify:expect-equal 9/10 (falsify:evidence-confidence (falsify:result-evidence (result-named r 'vf-plain))))
    (falsify:expect-equal :corroborated (falsify:result-verdict (result-named r 'vf-enough))))
  (let ((r (verdict-run 'vf-flaky :replay nil)))
    (falsify:expect-equal :flaky (falsify:result-verdict (only-result r)))
    (falsify:expect-equal nil (getf (falsify:evidence-replay (falsify:result-evidence (only-result r))) :outcome)
                          :description "not replayed"))
  (falsify:expect-equal nil (falsify:result-verdict (only-result (quiet-run 'st-skipped)))))

(falsify:deftest experiment-evidence (:suite verdict-tests :claim "verdicts per design point, and factor effects")
  (let* ((e (falsify:result-evidence (only-result (quiet-run 'vf-sizes :seed 2))))
         (points (falsify:evidence-points e))
         (effects (falsify:evidence-factor-effects e)))
    (falsify:expect-equal :falsified (falsify:evidence-verdict e))
    (falsify:expect-equal 8 (length points))
    (falsify:expect-equal '(:corroborated :corroborated :corroborated :corroborated
                            :corroborated :corroborated :falsified :falsified)
                          (mapcar (lambda (p) (getf p :verdict)) points))
    (falsify:expect-equal '((size . 4) (mode . :b)) (getf (car (last points)) :factors))
    (falsify:expect-equal '(size mode) (mapcar (lambda (x) (getf x :factor)) effects))
    (falsify:expect-equal '((1 10 0) (2 10 0) (3 10 0) (4 10 10)) (getf (first effects) :levels))
    ;; Only the four tables with all ten failures in one column are as
    ;; improbable as the observed one: 4 / C(40, 10).
    (falsify:expect-equal 4/847660528 (getf (first effects) :p-value))
    (falsify:expect-equal 8/847660528 (getf (first effects) :adjusted-p-value) :description "Holm, over two factors")
    (falsify:expect-equal 1 (getf (second effects) :p-value) :description "mode has no effect")
    (falsify:expect-equal '(:exact :exact) (mapcar (lambda (x) (getf x :method)) effects))))

(falsify:deftest report-verdicts (:suite report-tests :claim "reports show verdicts and their evidence")
  (let ((text (report-text (verdict-run 'verdict-fixtures)))
        (sizes (report-text (quiet-run 'vf-sizes :seed 2))))
    (falsify:expect (search "Verdicts: 1 falsified, 2 flaky, 1 inconclusive, 2 corroborated" text))
    (falsify:expect (search (format nil "Flaky:~%  CL-FALSIFY/TESTS::VF-FLAKY") text))
    (falsify:expect (search "failure rate 10% (95% interval 1.8% to 40%)" text))
    (falsify:expect (search "replayed from its seed: passed" text))
    (falsify:expect (search "replayed from its seed: failed differently" text))
    (falsify:expect (search "0 of 10 trials failed: failure rate at most 26% (95% bound), not 5.0%; 49 more trials needed" text))
    (falsify:expect (search "at CL-FALSIFY/TESTS::SIZE = 4, CL-FALSIFY/TESTS::MODE = :A: 5 of 5 trials failed; falsified" sizes))
    (falsify:expect (search "factor CL-FALSIFY/TESTS::SIZE: Fisher's exact p = 4.7e-9 (Holm-adjusted 9.4e-9)" sizes))
    (falsify:expect (search "factor CL-FALSIFY/TESTS::MODE: Fisher's exact p = 1 (Holm-adjusted 1)" sizes))))

(falsify:deftest report-sexp-evidence (:suite report-tests :claim "evidence in report data reads back")
  (let* ((data (falsify:report-sexp (quiet-run 'vf-sizes :seed 2)))
         (back (with-standard-io-syntax (let ((*read-eval* nil)) (read-from-string (prin1-to-string data)))))
         (evidence (getf (first (getf data :results)) :evidence)))
    (falsify:expect (equal data back))
    (falsify:expect-equal 3 (getf data :report))
    (falsify:expect-equal :falsified (getf (first (getf data :results)) :verdict))
    (falsify:expect-equal "CL-FALSIFY/TESTS::SIZE" (getf (first (getf evidence :effects)) :factor))
    (falsify:expect-equal '("4" 10 10) (fourth (getf (first (getf evidence :effects)) :levels)))))
