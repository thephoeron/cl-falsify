;;;; src/random.lisp
;;;;
;;;; Seeds, a portable generator, and value generators.  Every trial gets
;;;; its own seed, derived from the run's seed and the test's name, so a
;;;; trial replays the same way on any implementation, and whether its test
;;;; runs alone or in a suite.
;;;;
;;;; The generator is SplitMix64 (Steele, Lea and Flood, "Fast Splittable
;;;; Pseudorandom Number Generators", OOPSLA 2014), written for this library.

(in-package #:cl-falsify)

;;; DEFCONSTANT needs values that are EQL each time it's evaluated, and two
;;; reads of the same bignum needn't be (CLHS DEFCONSTANT), so compare with =.
(alexandria:define-constant +mask64+ #xFFFFFFFFFFFFFFFF :test #'=)
(alexandria:define-constant +golden-gamma+ #x9E3779B97F4A7C15 :test #'=)

(declaim (inline mix64))
(defun mix64 (z)
  "SplitMix64's finalizer: a 64-bit mixing function."
  (let* ((z (logand (* (logxor z (ash z -30)) #xBF58476D1CE4E5B9) +mask64+))
         (z (logand (* (logxor z (ash z -27)) #x94D049BB133111EB) +mask64+)))
    (logxor z (ash z -31))))

(defstruct (prng (:constructor %make-prng (state)) (:copier nil))
  (state 0 :type (unsigned-byte 64)))

(defmethod print-object ((p prng) stream)
  (print-unreadable-object (p stream :type t :identity t)))

(defun make-prng (seed)
  "A SplitMix64 generator started from SEED, an integer (reduced to 64 bits)."
  (check-argument 'make-prng 'seed seed 'integer "an integer")
  (%make-prng (logand seed +mask64+)))

(defun prng-next (prng)
  "The next 64-bit unsigned integer from PRNG."
  (setf (prng-state prng) (logand (+ (prng-state prng) +golden-gamma+) +mask64+))
  (mix64 (prng-state prng)))

(defun prng-below (prng n)
  "A uniformly distributed integer in [0, N), for a positive integer N of any
size.  Rejection sampling, so there is no modulo bias."
  (check-argument 'prng-below 'n n '(integer 1) "a positive integer")
  (let* ((words (ceiling (integer-length n) 64))
         (range (ash 1 (* 64 words)))
         (limit (- range (mod range n))))
    (loop for x = (let ((v 0)) (dotimes (i words v) (setf v (logior (ash v 64) (prng-next prng)))))
          when (< x limit) return (mod x n))))

(defun prng-float (prng)
  "A double float uniformly distributed in [0, 1), from 53 random bits."
  (* (ash (prng-next prng) -11) (scale-float 1d0 -53)))

;;; Seeds

(defun fnv1a-64 (string)
  "The 64-bit FNV-1a hash of STRING's character codes.  CHAR-CODE is the
same for standard characters on every implementation; for others it depends
on the implementation's character encoding, which every common one makes
Unicode."
  (let ((h #xCBF29CE484222325))
    (loop for c across string
          do (setf h (logand (* (logxor h (char-code c)) #x100000001B3) +mask64+)))
    h))

(defun derive-test-seed (run-seed name)
  "The seed of the test NAME in a run whose seed is RUN-SEED."
  (mix64 (logxor (logand run-seed +mask64+) (fnv1a-64 (qualified-name name)))))

(defun derive-trial-seed (test-seed index)
  "The seed of trial INDEX (from 0) of a test whose seed is TEST-SEED."
  (mix64 (logand (+ test-seed (* (1+ index) +golden-gamma+)) +mask64+)))

(defun fresh-seed ()
  "A new random 62-bit seed, for a run given none."
  (random (ash 1 62) (make-random-state t)))

;;; Generators

(defstruct (generator (:constructor %make-generator (function description)) (:copier nil))
  (function nil :read-only t)
  (description nil :read-only t))

(defmethod print-object ((g generator) stream)
  (print-unreadable-object (g stream :type t)
    (princ (generator-description g) stream)))

(defvar *prng* nil
  "During a trial, the trial's PRNG.  Outside one, NIL, and DRAW uses
*DEFAULT-PRNG*.")

(defvar *default-prng* (make-prng (fresh-seed))
  "The PRNG DRAW uses outside a trial.")

(defun current-prng () (or *prng* *default-prng*))

(defun make-generator (function &optional (description "a custom generator"))
  "A generator that calls FUNCTION with a PRNG to make each value."
  (check-argument 'make-generator 'function function 'function "a function of a PRNG")
  (check-argument 'make-generator 'description description 'string "a string")
  (%make-generator function description))

(defun draw (generator &optional (prng (current-prng)))
  "A value from GENERATOR (a generator, or a non-empty list of levels drawn
uniformly), using PRNG: by default the current trial's."
  (cond ((generator-p generator) (funcall (generator-function generator) prng))
        ((and (consp generator) (alexandria:proper-list-p generator))
         (nth (prng-below prng (length generator)) generator))
        (t (error 'invalid-argument :operator 'draw :name 'generator :value generator
                                    :expected "a generator or a non-empty list of levels"))))

(defun integers (low high)
  "Integers from LOW to HIGH inclusive, uniformly."
  (check-argument 'integers 'low low 'integer "an integer")
  (check-argument 'integers 'high high `(integer ,low) (format nil "an integer no less than ~D" low))
  (%make-generator (lambda (prng) (+ low (prng-below prng (1+ (- high low)))))
                   (format nil "integers from ~D to ~D" low high)))

(defun floats (low high)
  "Double floats in [LOW, HIGH), uniformly."
  (check-argument 'floats 'low low 'real "a real number")
  (check-argument 'floats 'high high `(real (,low)) (format nil "a real number greater than ~A" low))
  (let ((low (float low 1d0)) (high (float high 1d0)))
    (%make-generator (lambda (prng) (+ low (* (- high low) (prng-float prng))))
                     (format nil "floats from ~A below ~A" low high))))

(defun booleans ()
  "T or NIL, each half the time."
  (%make-generator (lambda (prng) (logbitp 0 (prng-next prng))) "booleans"))

(defun one-of (items)
  "One of the elements of the non-empty list ITEMS, uniformly."
  (check-argument 'one-of 'items items '(and cons (satisfies alexandria:proper-list-p))
                  "a non-empty proper list")
  (let ((items (copy-list items)))
    (%make-generator (lambda (prng) (nth (prng-below prng (length items)) items))
                     (format nil "one of ~D item~:P" (length items)))))

(defun list-of (generator &key (min-length 0) (max-length 10))
  "Lists of MIN-LENGTH to MAX-LENGTH elements, each drawn from GENERATOR."
  (check-argument 'list-of 'generator generator 'generator "a generator")
  (check-argument 'list-of 'min-length min-length '(integer 0) "a non-negative integer")
  (check-argument 'list-of 'max-length max-length `(integer ,min-length)
                  (format nil "an integer no less than ~D" min-length))
  (%make-generator (lambda (prng)
                     (loop repeat (+ min-length (prng-below prng (1+ (- max-length min-length))))
                           collect (draw generator prng)))
                   (format nil "lists of ~D to ~D of ~A" min-length max-length
                           (generator-description generator))))

(defun string-of (&key (alphabet "abcdefghijklmnopqrstuvwxyz") (min-length 0) (max-length 10))
  "Strings of MIN-LENGTH to MAX-LENGTH characters from the string ALPHABET."
  (check-argument 'string-of 'alphabet alphabet '(and string (satisfies plusp-length))
                  "a non-empty string")
  (check-argument 'string-of 'min-length min-length '(integer 0) "a non-negative integer")
  (check-argument 'string-of 'max-length max-length `(integer ,min-length)
                  (format nil "an integer no less than ~D" min-length))
  (let ((alphabet (coerce alphabet 'simple-string)))
    (%make-generator (lambda (prng)
                       (let ((s (make-string (+ min-length (prng-below prng (1+ (- max-length min-length)))))))
                         (dotimes (i (length s) s)
                           (setf (char s i) (char alphabet (prng-below prng (length alphabet)))))))
                     (format nil "strings of ~D to ~D characters" min-length max-length))))

(defun plusp-length (s) (plusp (length s)))
