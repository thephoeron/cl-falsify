;;;; tests/fixtures-localise.lisp
;;;;
;;;; Code for the instrumentation and fault-localisation self-tests to
;;;; instrument.  tests/localise.lisp reads this file with INSTRUMENTING, so
;;;; it must read with standard syntax and *READ-EVAL* false.
;;;;
;;;; MID is the faulty program of Jones, Harrold and Stasko (ICSE 2002),
;;;; also Figure 1 of Jones and Harrold (ASE 2005), ported to Lisp: it
;;;; should return the middle of three numbers, but its statement 7 assigns
;;;; Y where it should assign X.

(in-package #:cl-falsify/tests)

(defun mid (x y z)
  "The middle of X, Y and Z, with the published fault."
  (let ((m z))                          ; 2: m = z
    (if (< y z)                         ; 3: if (y<z)
        (if (< x y)                     ; 4:   if (x<y)
            (setf m y)                  ; 5:     m = y
            (when (< x z)               ; 6:   else if (x<z)
              (setf m y)))              ; 7:     m = y   *** the fault: should be x ***
        (if (> x y)                     ; 9:   if (x>y)
            (setf m y)                  ; 10:    m = y
            (when (> x z)               ; 11:  else if (x>z)
              (setf m x))))             ; 12:    m = x
    m))

;;; Every form the walker handles, for the self-tests of INSTRUMENTING.

(defmacro twice ((var) &body body)
  "Run BODY twice with VAR bound to 1, then 2; returns the second values."
  `(progn (let ((,var 1)) ,@body) (let ((,var 2)) ,@body)))

(defmacro unknown-to-the-walker (&body body)
  `(progn ,@body))

(cl-falsify:define-evaluated-positions twice (:skip) :body)

(defun sample-cond (x)
  "A COND with an empty clause, whose test's value is returned."
  (declare (type integer x))
  (cond ((minusp x) :negative)
        ((and (zerop x) :zero))
        ((evenp x) :even)))

(defun sample-case (x)
  (case x
    ((1 2) :small)
    (3 :three)))

(defun sample-ecase (x)
  (ecase x (1 :one) (2 :two)))

(defun sample-typecase (x)
  (typecase x
    (integer :integer)
    (string :string)
    (otherwise :other)))

(defun sample-and-or (a b)
  "Multiple values must come through AND and OR."
  (values (multiple-value-list (and a (floor b 2)))
          (multiple-value-list (or a (floor b 3)))))

(defun sample-unless (x)
  (unless (plusp x) :not-positive))

(defun sample-handler (x)
  (handler-case (/ 10 x)
    (division-by-zero (c)
      (declare (ignore c))
      :infinite)
    (:no-error (q) (list :quotient q))))

(defun sample-local (n)
  "Local functions, and a local macro whose argument is data."
  (flet ((half (k) (if (evenp k) (/ k 2) nil)))
    (labels ((down (k) (if (> k 0) (cons k (down (1- k))) '())))
      (macrolet ((as-data (form) `',form))
        (list (half n) (down (min n 3)) (as-data (if n n n)))))))

(defun sample-macros (x)
  "A declared macro is entered; an undeclared one is left whole."
  (list (twice (k) (if (> k x) :big :small))
        (unknown-to-the-walker (if (> x 0) :pos :non-pos))))

(defun sample-loops (xs)
  (let ((total 0))
    (loop (when (null xs) (return)) (incf total (if (car xs) 1 0)) (pop xs))
    (list total (loop for i from 1 to 3 collect (if (oddp i) i 0)))))

(defun (setf sample-place) (value cell)
  (setf (car cell) (if (numberp value) value 0)))

(defgeneric sample-describe (x)
  (:method ((x t)) :thing))

(defmethod sample-describe ((x integer))
  "Integers are numbers, and odd or even."
  (if (oddp x) :odd :even))

(defmethod sample-describe :around ((x number))
  (list :around (call-next-method)))

(eval-when ()
  (defun never-defined () (if t 1 2)))
