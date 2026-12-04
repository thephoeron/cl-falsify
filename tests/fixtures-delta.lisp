;;;; tests/fixtures-delta.lisp
;;;;
;;;; Functions from Zeller's Debugging Book, ported to Lisp for the delta
;;;; debugging self-tests (the book's code is MIT-licensed), and suites whose
;;;; failing trials tests/delta.lisp reduces.

(in-package #:cl-falsify/tests)

;;; The book's examples (chapter "Reducing Failure-Inducing Inputs")

(defparameter +mystery-input+ "V\"/+!aF-(V4EOz*+s/Q,7)2@0_"
  "The book's FAILING_INPUT, a string from its fuzzer.")

(defun mystery (inp)
  "The book's MYSTERY: fails if a ( comes before a )."
  (let ((x (position (code-char (+ #o17 #o31)) inp))
        (y (position (code-char (+ #o27 #o22)) inp)))
    (when (and x y (< x y))
      (error "Invalid input"))))

(defun remove-html-markup (s)
  "The book's buggy REMOVE_HTML_MARKUP, with its postcondition: the quote
test is (c == '\"') or (c == \"'\" and tag), so a double quote outside a tag
still toggles QUOTE."
  (let ((tag nil) (quote nil) (out '()))
    (loop for c across s
          do (cond ((and (char= c #\<) (not quote)) (setf tag t))
                   ((and (char= c #\>) (not quote)) (setf tag nil))
                   ((or (char= c #\") (and (char= c #\') tag)) (setf quote (not quote)))
                   ((not tag) (push c out))))
    (let ((out (coerce (nreverse out) 'string)))
      (assert (and (not (find #\< out)) (not (find #\> out))))
      out)))

;;; MYEVAL: the book's eval() on '1 + 2 * 3 / 0', with Python's rules for
;;; the expressions its subsequences can form: integer literals (no leading
;;; zeros before other digits), unary and binary + -, * and /, spaces.

(define-condition python-syntax-error (error) ()
  (:report "invalid syntax"))

(define-condition python-zero-division (error) ()
  (:report "division by zero"))

(defun python-tokens (string)
  (let ((tokens '()) (i 0) (n (length string)))
    (loop while (< i n)
          do (let ((c (char string i)))
               (cond ((char= c #\Space) (incf i))
                     ((digit-char-p c)
                      (let ((end (or (position-if-not #'digit-char-p string :start i) n)))
                        (let ((digits (subseq string i end)))
                          (when (and (> (length digits) 1) (char= (char digits 0) #\0)
                                     (find-if (lambda (d) (char/= d #\0)) digits))
                            (error 'python-syntax-error))
                          (push (parse-integer digits) tokens))
                        (setf i end)))
                     ((find c "+-*/") (push c tokens) (incf i))
                     (t (error 'python-syntax-error)))))
    (nreverse tokens)))

(defun myeval (string)
  "Evaluate STRING as Python would, for these expressions."
  (let ((tokens (python-tokens string)))
    (labels ((peek () (first tokens))
             (next () (pop tokens))
             (expr ()
               (let ((value (term)))
                 (loop while (member (peek) '(#\+ #\-))
                       do (let ((op (next)) (right (term)))
                            (setf value (if (eql op #\+) (+ value right) (- value right)))))
                 value))
             (term ()
               (let ((value (factor)))
                 (loop while (member (peek) '(#\* #\/))
                       do (let ((op (next)) (right (factor)))
                            (setf value (if (eql op #\*)
                                            (* value right)
                                            (if (zerop right) (error 'python-zero-division) (/ value right))))))
                 value))
             (factor ()
               (let ((tok (next)))
                 (cond ((integerp tok) tok)
                       ((eql tok #\+) (factor))
                       ((eql tok #\-) (- (factor)))
                       (t (error 'python-syntax-error))))))
      (let ((value (expr)))
        (when tokens (error 'python-syntax-error))
        value))))

;;; Suites whose failing trials are reduced

(falsify:defsuite delta-fixtures)

(falsify:deftest dx-mystery-drawn (:suite delta-fixtures)
  (falsify:with-factors ((before (falsify:integers 0 1000))
                         (inp (falsify:one-of (list +mystery-input+)))
                         (after (falsify:integers 0 1000)))
    (declare (ignore before after))
    (mystery inp)))

(falsify:defexperiment dx-mystery-design (:suite delta-fixtures :factors ((inp (list +mystery-input+))))
  (mystery inp))

(falsify:deftest dx-form (:suite delta-fixtures)
  (falsify:with-factors ((form (falsify:one-of '((let ((a 1) (b 2)) (print a) (car b) (print b))))))
    (falsify:expect (not (find 'car (alexandria:flatten form))))))

(falsify:deftest dx-passes (:suite delta-fixtures)
  (falsify:with-factors ((inp (falsify:one-of '("abc"))))
    (falsify:expect (stringp inp))))
