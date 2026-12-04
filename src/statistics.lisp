;;;; src/statistics.lisp
;;;;
;;;; The statistics behind verdicts, written from textbook definitions (no
;;;; code from CLASP or the libraries derived from it, whose licences
;;;; don't fit).  Exact where CL makes that cheap: Fisher's exact test,
;;;; exact permutation tests, Clopper-Pearson bounds and Holm's correction
;;;; work in rationals, so their p-values have no rounding error at all.
;;;;
;;;; References:
;;;; - Fisher's exact test, with the two-sided p-value as the sum of the
;;;;   probabilities of tables no more probable than the observed one (the
;;;;   rule R's fisher.test documents).
;;;; - Permutation tests, with Phipson and Smyth's (b+1)/(m+1) when sampled
;;;;   (Stat. Appl. Genet. Mol. Biol. 9, 2010).
;;;; - Efron's bootstrap percentile interval.
;;;; - Wilson's score interval (JASA 22, 1927), as Newcombe's method 3
;;;;   (Stat. Med. 17, 1998).
;;;; - Clopper and Pearson's exact bound (Biometrika 26, 1934), whose
;;;;   zero-failure case is the "rule of three".
;;;; - Holm's step-down correction (Scand. J. Statist. 6, 1979).

(in-package #:cl-falsify)

(defvar *confidence* 95/100
  "The confidence level used for intervals and bounds when none is given:
a real strictly between 0 and 1.")

(define-condition computation-limit-exceeded (falsify-error)
  ((operator :initarg :operator :reader computation-limit-exceeded-operator)
   (limit :initarg :limit :reader computation-limit-exceeded-limit))
  (:report (lambda (c stream)
             (format stream "~S would need more than ~:D steps, its limit."
                     (computation-limit-exceeded-operator c) (computation-limit-exceeded-limit c))))
  (:documentation "Signalled when an exact computation would take more steps than its :LIMIT."))

(defun check-confidence (operator confidence)
  (check-argument operator :confidence confidence '(and real (satisfies proper-fraction-p))
                  "a real strictly between 0 and 1"))

(defun proper-fraction-p (x)
  (and (realp x) (< 0 x 1)))

(defun exact (x)
  "X as a rational: exactly the value of a float, or X itself."
  (rational x))

(defun binomial (n k)
  "The binomial coefficient, exactly; 0 when K is out of range."
  (if (or (< k 0) (> k n))
      0
      (let ((k (min k (- n k))) (result 1))
        (loop for i from 1 to k
              do (setf result (/ (* result (- n (- k i))) i)))
        result)))

(defun arithmetic-mean (xs)
  (/ (reduce #'+ xs) (length xs)))

;;; The normal distribution, for Wilson's interval

(defparameter +root-two-pi+ (exact (sqrt (* 2 pi)))
  "sqrt(2 pi), as the rational value of the nearest long float.")

(defun normal-cdf-exceeds-p (x p)
  "True if the standard normal CDF at the rational X is at least the rational
P.  Uses the Taylor series of the CDF, summed exactly in rationals until the
remaining terms are far below a double's precision, so the comparison is
exact up to the rounding of sqrt(2 pi) and the truncation (below 2^-80)."
  (let ((x2 (* x x)) (sum 0) (term x))
    ;; Phi(x) = 1/2 + (1/sqrt(2 pi)) * sum (-1)^n x^(2n+1) / (2^n n! (2n+1)).
    ;; TERM is (-1)^n x^(2n+1) / (2^n n!); past n > x^2 the terms shrink.
    (loop for n from 0
          for contribution = (/ term (1+ (* 2 n)))
          do (incf sum contribution)
             (setf term (/ (* term (- x2)) (* 2 (1+ n))))
          until (and (> n x2) (< (abs contribution) (expt 2 -80))))
    (>= (+ 1/2 (/ sum +root-two-pi+)) p)))

(defun normal-quantile (p)
  "The standard normal quantile: the X with Phi(X) = P, for P strictly
between 0 and 1, as a double float.  Found by bisection on an exact series
for Phi, accurate to about 1e-15 between the 1e-9 and 1 - 1e-9 quantiles."
  (check-argument 'normal-quantile 'p p '(and real (satisfies proper-fraction-p))
                  "a real strictly between 0 and 1")
  (let ((p (exact p)))
    (cond ((= p 1/2) 0d0)
          ((< p 1/2) (- (normal-quantile (- 1 p))))
          (t (let ((lo 0d0) (hi 8d0))
               ;; Phi(0) = 1/2 < p.  Widen HI until Phi(HI) >= p (rarely past 8,
               ;; where 1 - Phi is about 6e-16); the series costs more as X grows.
               (loop until (normal-cdf-exceeds-p (exact hi) p)
                     do (setf lo hi hi (* 2 hi)))
               (loop repeat 200
                     for mid = (/ (+ lo hi) 2)
                     until (or (= mid lo) (= mid hi))
                     do (if (normal-cdf-exceeds-p (exact mid) p)
                            (setf hi mid)
                            (setf lo mid)))
               hi)))))

(defun z-for (confidence)
  "The two-sided normal critical value for CONFIDENCE."
  (normal-quantile (- 1 (/ (- 1 (exact confidence)) 2))))

;;; Binomial proportions

(defun check-counts (operator successes n)
  (check-argument operator 'n n '(integer 1) "a positive integer")
  (check-argument operator 'successes successes `(integer 0 ,n)
                  (format nil "an integer from 0 to ~D" n)))

(defun wilson-interval (successes n &key (confidence *confidence*))
  "Wilson's score interval for a proportion SUCCESSES/N at CONFIDENCE
(two-sided).  Returns the lower and upper limits as double floats."
  (check-counts 'wilson-interval successes n)
  (check-confidence 'wilson-interval confidence)
  (let* ((z (z-for confidence))
         (z2 (* z z))
         (p (/ successes n))
         (denominator (+ 1 (/ z2 n)))
         (centre (/ (+ p (/ z2 (* 2 n))) denominator))
         (half (/ (* z (sqrt (+ (/ (* p (- 1 p)) n) (/ z2 (* 4 n n))))) denominator)))
    ;; At 0 or N successes one limit is exactly 0 or 1; say so without rounding.
    (values (if (zerop successes) 0d0 (max 0d0 (float (- centre half) 1d0)))
            (if (= successes n) 1d0 (min 1d0 (float (+ centre half) 1d0))))))

(defun binomial-cdf-exceeds-p (k n a b alpha)
  "True if P(X <= K) > ALPHA for X ~ Binomial(N, A/(A+B)), where A and B are
positive integers.  Decided exactly in integer arithmetic: the sum of
C(N,I) A^I B^(N-I) for I up to K is compared with ALPHA (A+B)^N, each term
made from the last with one multiplication and one exact division, and the
sum stops as soon as it settles the answer.  Rational terms would be
normalised at every step, which costs far more."
  (let ((threshold (* (numerator alpha) (expt (+ a b) n)))
        (scale (denominator alpha))
        (term (expt b n))
        (sum 0))
    (loop for i from 0 to k
          do (incf sum term)
             (when (> (* scale sum) threshold) (return t))
             ;; C(N,I+1) A^(I+1) B^(N-I-1) = term * (N-I) * A / ((I+1) * B), exactly.
             (setf term (truncate (* term (- n i) a) (* (1+ i) b)))
          finally (return nil))))

(defun binomial-upper-bound (successes n &key (confidence *confidence*))
  "The exact (Clopper-Pearson) one-sided upper confidence bound on a
proportion, from SUCCESSES in N trials, at CONFIDENCE: the largest P for
which seeing SUCCESSES or fewer still has probability at least 1 -
CONFIDENCE.  A double float.  With no successes it is 1 - (1 -
CONFIDENCE)^(1/N), about 3/N at 95% (the rule of three)."
  (check-counts 'binomial-upper-bound successes n)
  (check-confidence 'binomial-upper-bound confidence)
  (let ((alpha (- 1 (exact confidence))))
    (cond ((= successes n) 1d0)
          ((zerop successes)
           (- 1d0 (expt (float alpha 1d0) (/ 1d0 n))))
          (t
           ;; P(X <= successes) falls as p rises; find where it crosses ALPHA,
           ;; by bisection over dyadic fractions, until the interval is
           ;; narrower than a double float's precision at the bound.
           (let ((lo 0) (hi 1))
             (loop repeat 400
                   until (< (- hi lo) (* hi (expt 2 -56)))
                   do (let ((mid (/ (+ lo hi) 2)))
                        (if (binomial-cdf-exceeds-p successes n (numerator mid)
                                                    (- (denominator mid) (numerator mid)) alpha)
                            (setf lo mid)
                            (setf hi mid))))
             ;; Round up, so the bound is never understated: the nearest double
             ;; to HI can fall just below the crossing.
             (let ((bound (float hi 1d0)))
               (if (< (rational bound) hi)
                   (multiple-value-bind (mantissa exponent) (integer-decode-float bound)
                     (scale-float (float (1+ mantissa) 1d0) exponent))
                   bound)))))))

(defun trials-needed (max-rate &key (confidence *confidence*))
  "The fewest failure-free trials whose upper bound (BINOMIAL-UPPER-BOUND of
0 in N) on the failure rate is at most MAX-RATE, at CONFIDENCE.  Decided
exactly: the least N with (1 - MAX-RATE)^N <= 1 - CONFIDENCE."
  (check-argument 'trials-needed 'max-rate max-rate '(and real (satisfies proper-fraction-p))
                  "a real strictly between 0 and 1")
  (check-confidence 'trials-needed confidence)
  (let* ((keep (- 1 (exact max-rate)))
         (alpha (- 1 (exact confidence)))
         (n (max 1 (ceiling (/ (log (float alpha 1d0)) (log (float keep 1d0)))))))
    ;; The float estimate can be off by one either way; settle it exactly.
    (loop while (and (> n 1) (<= (expt keep (1- n)) alpha)) do (decf n))
    (loop until (<= (expt keep n) alpha) do (incf n))
    n))

;;; Fisher's exact test

(defun check-two-row-table (operator table)
  (unless (and (alexandria:proper-list-p table) (= (length table) 2)
               (every #'alexandria:proper-list-p table)
               (plusp (length (first table)))
               (= (length (first table)) (length (second table)))
               (every (lambda (row) (every (lambda (x) (typep x '(integer 0))) row)) table)
               (plusp (reduce #'+ (mapcar (lambda (row) (reduce #'+ row)) table))))
    (error 'invalid-argument :operator operator :name 'table :value table
                             :expected "two rows of non-negative integers, of the same length, not all zero")))

(defun fisher-exact-test (table &key (alternative :two-sided) (limit 1000000) simulate prng)
  "Fisher's exact test of independence for a 2 x K TABLE of counts, given as
two rows (lists of non-negative integers).  Returns the p-value as an exact
rational.

ALTERNATIVE is :TWO-SIDED (the sum of the probabilities of the tables, with
the same margins, that are no more probable than TABLE), or, for a 2 x 2
table only, :GREATER or :LESS (the probability of a top-left count at least,
or at most, the observed one).  LIMIT bounds the partial tables the
two-sided test keeps; past it, COMPUTATION-LIMIT-EXCEEDED is signalled.

With SIMULATE, a positive integer B, the two-sided p-value is estimated
instead from B random tables with the same margins, drawn with PRNG (by
default the current trial's, or the default PRNG): (b + 1)/(B + 1), where b
tables are no more probable than TABLE.  Returns the p-value and :EXACT or
:SAMPLED."
  (check-two-row-table 'fisher-exact-test table)
  (check-argument 'fisher-exact-test :alternative alternative '(member :two-sided :greater :less)
                  ":TWO-SIDED, :GREATER or :LESS")
  (check-argument 'fisher-exact-test :limit limit '(integer 1) "a positive integer")
  (check-argument 'fisher-exact-test :simulate simulate '(or null (integer 1)) "a positive integer or NIL")
  (when (and simulate (not (eq alternative :two-sided)))
    (error 'invalid-argument :operator 'fisher-exact-test :name :simulate :value simulate
                             :expected "used only with :ALTERNATIVE :TWO-SIDED"))
  (when simulate
    (return-from fisher-exact-test
      (values (sampled-fisher table simulate (or prng (current-prng))) :sampled)))
  (let* ((top (first table))
         (columns (mapcar #'+ (first table) (second table)))
         (r (reduce #'+ top))
         (total (reduce #'+ columns))
         (denominator (binomial total r)))
    ;; With fixed margins, a table's probability is the product over columns
    ;; of C(column, top cell), divided by C(total, top row).
    (flet ((weight (tops) (reduce #'* (mapcar #'binomial columns tops))))
      (if (not (eq alternative :two-sided))
          (progn
            (unless (= (length top) 2)
              (error 'invalid-argument :operator 'fisher-exact-test :name :alternative :value alternative
                                       :expected ":TWO-SIDED, for a table with more than two columns"))
            (let* ((a (first top))
                   (lo (max 0 (- r (second columns))))
                   (hi (min r (first columns))))
              (values (/ (loop for x from lo to hi
                               when (if (eq alternative :greater) (>= x a) (<= x a))
                                 sum (weight (list x (- r x))))
                         denominator)
                      :exact)))
          (values (two-sided-fisher columns r (weight top) denominator limit) :exact)))))

(defun sampled-fisher (table samples prng)
  "Estimate the two-sided Fisher p-value of TABLE from SAMPLES random tables
with its margins: shuffle the outcomes over the columns' places."
  (check-argument 'fisher-exact-test :prng prng 'prng "a PRNG")
  (let* ((top (first table))
         (columns (mapcar #'+ (first table) (second table)))
         (k (length columns))
         (choose (map 'vector (lambda (n) (let ((v (make-array (1+ n))))
                                            (dotimes (x (1+ n) v) (setf (aref v x) (binomial n x)))))
                      columns))
         (column-of (coerce (loop for n in columns for j from 0 append (make-list n :initial-element j))
                            'simple-vector))
         (outcomes (coerce (loop for i below (length column-of) collect (< i (reduce #'+ top)))
                           'simple-vector))
         (counts (make-array k))
         (observed (reduce #'* (loop for x in top for j from 0 collect (aref (aref choose j) x))))
         (hits 0))
    (loop repeat samples
          do (shuffle-vector outcomes prng)
             (fill counts 0)
             (loop for o across outcomes for j across column-of when o do (incf (aref counts j)))
             (when (<= (loop with w = 1 for j below k do (setf w (* w (aref (aref choose j) (aref counts j))))
                             finally (return w))
                       observed)
               (incf hits)))
    (/ (1+ hits) (1+ samples))))

(defun two-sided-fisher (columns r observed denominator limit)
  "The two-sided p-value: the total weight of tables with top-row total R
and weight at most OBSERVED, over DENOMINATOR.  A network algorithm (after
Mehta and Patel): partial tables reaching the same column with the same
room left and the same weight are merged, and a partial table is settled
at once when every completion counts (its completions' total weight is a
binomial coefficient, by Vandermonde's identity) or none can (by the exact
smallest completion weight).  LIMIT bounds the partial tables kept."
  (let* ((k (length columns))
         (cols (coerce columns 'simple-vector))
         (after (make-array (1+ k) :initial-element 0))
         (max-memo (make-hash-table :test 'equal))
         (min-memo (make-hash-table :test 'equal))
         (sum 0)
         (kept 0))
    (loop for j from (1- k) downto 0
          do (setf (aref after j) (+ (aref cols j) (aref after (1+ j)))))
    (labels ((extreme (j room memo better)
               ;; The largest (or smallest) product of C(col, x) over columns
               ;; J.. with the X summing to ROOM.  ROOM is always feasible.
               (if (= j k)
                   1
                   (let ((key (cons j room)))
                     (or (gethash key memo)
                         (setf (gethash key memo)
                               (loop with best = nil
                                     for x from (max 0 (- room (aref after (1+ j)))) to (min (aref cols j) room)
                                     for v = (* (binomial (aref cols j) x) (extreme (1+ j) (- room x) memo better))
                                     when (or (null best) (funcall better v best)) do (setf best v)
                                     finally (return best))))))))
      (let ((nodes (make-hash-table)))      ; room -> table of weight -> number of partial tables
        (setf (gethash r nodes) (let ((h (make-hash-table))) (setf (gethash 1 h) 1) h))
        (loop for j from 0 below k
              do (let ((next (make-hash-table)))
                   (maphash
                    (lambda (room weights)
                      (let ((most (extreme j room max-memo #'>))
                            (least (extreme j room min-memo #'<))
                            (all (binomial (aref after j) room)))
                        (maphash
                         (lambda (w m)
                           (cond ((<= (* w most) observed) (incf sum (* m w all)))
                                 ((> (* w least) observed))
                                 (t
                                  (loop for x from (max 0 (- room (aref after (1+ j)))) to (min (aref cols j) room)
                                        do (let ((table (or (gethash (- room x) next)
                                                            (setf (gethash (- room x) next) (make-hash-table))))
                                                 (w2 (* w (binomial (aref cols j) x))))
                                             (multiple-value-bind (old found) (gethash w2 table)
                                               (unless found
                                                 (when (> (incf kept) limit)
                                                   (error 'computation-limit-exceeded :operator 'fisher-exact-test
                                                                                      :limit limit)))
                                               (setf (gethash w2 table) (+ m (or old 0)))))))))
                         weights)))
                    nodes)
                   (setf nodes next)))
        ;; Past the last column only ROOM 0 remains, and its weights were all
        ;; settled or expanded; settle what is left.
        (maphash (lambda (room weights)
                   (declare (ignore room))
                   (maphash (lambda (w m) (when (<= w observed) (incf sum (* m w)))) weights))
                 nodes)
        (/ sum denominator)))))

;;; Permutation tests

(defun mean-difference (xs ys)
  "The mean of XS minus the mean of YS."
  (- (arithmetic-mean xs) (arithmetic-mean ys)))

(defun at-least (a b)
  "A >= B, allowing for rounding in float statistics: permutations that
regroup the same numbers can differ in the last bits."
  (if (or (floatp a) (floatp b))
      (>= a (- b (* 64 double-float-epsilon (max 1 (abs b)))))
      (>= a b)))

(defun combinations-count (n k) (binomial n k))

(defun map-combinations (function pool k)
  "Call FUNCTION with each K-element subset of the list POOL and its complement."
  (labels ((walk (rest k chosen others)
             (cond ((zerop k) (funcall function (reverse chosen) (append (reverse others) rest)))
                   ((null rest))
                   (t (walk (rest rest) (1- k) (cons (first rest) chosen) others)
                      (when (> (length rest) k)
                        (walk (rest rest) k chosen (cons (first rest) others)))))))
    (walk pool k '() '())))

(defun shuffle-vector (vector prng)
  (loop for i from (1- (length vector)) downto 1
        do (rotatef (aref vector i) (aref vector (prng-below prng (1+ i)))))
  vector)

(defun check-sample (operator name xs)
  (unless (and (alexandria:proper-list-p xs) xs (every #'realp xs))
    (error 'invalid-argument :operator operator :name name :value xs
                             :expected "a non-empty list of reals")))

(defun permutation-test (xs ys &key (statistic #'mean-difference) (alternative :two-sided)
                                    (permutations 9999) prng)
  "A permutation test of whether the samples XS and YS (lists of reals) come
from the same distribution, using STATISTIC, a function of two lists (by
default the difference of their means).

If at most PERMUTATIONS regroupings of the pooled data exist, all are tried
and the p-value is exact; otherwise PERMUTATIONS random regroupings are
drawn with PRNG (by default the current trial's, or the default PRNG) and
the p-value is (b + 1)/(PERMUTATIONS + 1).  ALTERNATIVE is :TWO-SIDED
(|statistic| at least as large as observed), :GREATER or :LESS.  Returns
the p-value (a rational) and :EXACT or :SAMPLED."
  (check-sample 'permutation-test 'xs xs)
  (check-sample 'permutation-test 'ys ys)
  (check-argument 'permutation-test :statistic statistic '(or function symbol) "a function designator")
  (check-argument 'permutation-test :alternative alternative '(member :two-sided :greater :less)
                  ":TWO-SIDED, :GREATER or :LESS")
  (check-argument 'permutation-test :permutations permutations '(integer 1) "a positive integer")
  (let* ((observed (funcall statistic xs ys))
         (pool (append xs ys))
         (n (length xs)))
    (flet ((extreme-p (value)
             (ecase alternative
               (:two-sided (at-least (abs value) (abs observed)))
               (:greater (at-least value observed))
               (:less (at-least (- value) (- observed))))))
      (if (<= (combinations-count (length pool) n) permutations)
          (let ((hits 0) (total 0))
            (map-combinations (lambda (a b)
                                (incf total)
                                (when (extreme-p (funcall statistic a b)) (incf hits)))
                              pool n)
            (values (/ hits total) :exact))
          (let ((prng (or prng (current-prng)))
                (vector (coerce pool 'simple-vector))
                (hits 0))
            (check-argument 'permutation-test :prng prng 'prng "a PRNG")
            (loop repeat permutations
                  do (shuffle-vector vector prng)
                     (let ((as (coerce (subseq vector 0 n) 'list))
                           (bs (coerce (subseq vector n) 'list)))
                       (when (extreme-p (funcall statistic as bs)) (incf hits))))
            (values (/ (1+ hits) (1+ permutations)) :sampled))))))

;;; The bootstrap

(defun bootstrap-interval (data &key (statistic #'arithmetic-mean) (resamples 2000)
                                     (confidence *confidence*) prng)
  "Efron's bootstrap percentile interval for STATISTIC (a function of a list;
by default the arithmetic mean) of DATA, a list of reals, at CONFIDENCE.
Draws RESAMPLES resamples with replacement using PRNG (by default the
current trial's, or the default PRNG).  The limits are the order statistics
at ranks ceiling(B a/2) and ceiling(B (1 - a/2)) of the B resampled
statistics, where a = 1 - CONFIDENCE.  Returns the lower and upper limits."
  (check-sample 'bootstrap-interval 'data data)
  (check-argument 'bootstrap-interval :statistic statistic '(or function symbol) "a function designator")
  (check-argument 'bootstrap-interval :resamples resamples '(integer 1) "a positive integer")
  (check-confidence 'bootstrap-interval confidence)
  (check-argument 'bootstrap-interval :prng (or prng (current-prng)) 'prng "a PRNG")
  (let* ((prng (or prng (current-prng)))
         (vector (coerce data 'simple-vector))
         (n (length vector))
         (alpha (- 1 (exact confidence)))
         (values (sort (coerce (loop repeat resamples
                                     collect (funcall statistic
                                                      (loop repeat n collect (aref vector (prng-below prng n)))))
                               'simple-vector)
                       #'<)))
    (flet ((rank (fraction) (aref values (max 0 (1- (ceiling (* resamples fraction)))))))
      (values (rank (/ alpha 2)) (rank (- 1 (/ alpha 2)))))))

;;; Multiple comparisons

(defun holm-adjust (p-values)
  "Holm's step-down adjustment of the list P-VALUES (reals from 0 to 1).
Returns the adjusted p-values in the same order: the I-th smallest becomes
the largest of (M - J + 1) p(J) for J up to I, capped at 1, for M p-values.
Exact for rationals."
  (unless (and (alexandria:proper-list-p p-values)
               (every (lambda (p) (and (realp p) (<= 0 p 1))) p-values))
    (error 'invalid-argument :operator 'holm-adjust :name 'p-values :value p-values
                             :expected "a list of reals from 0 to 1"))
  (let* ((m (length p-values))
         (order (stable-sort (loop for p in p-values for i from 0 collect (cons p i)) #'< :key #'car))
         (adjusted (make-array m))
         (running 0))
    (loop for (p . i) in order
          for j from 1
          do (setf running (max running (min 1 (* (- m j -1) p))))
             (setf (aref adjusted i) running))
    (coerce adjusted 'list)))
