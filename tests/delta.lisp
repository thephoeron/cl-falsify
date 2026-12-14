;;;; tests/delta.lisp
;;;;
;;;; Self-tests for delta debugging.  The book's examples are checked
;;;; against the outputs and test counts Zeller's Debugging Book publishes
;;;; (chapter "Reducing Failure-Inducing Inputs", read 2026-12-03); the
;;;; algorithms' guarantees are checked as properties, over random inputs
;;;; drawn by cl-falsify itself.

(in-package #:cl-falsify/tests)

(falsify:defsuite delta-tests :parent self-tests)

(defun mystery-oracle () (falsify:failure-oracle #'mystery +mystery-input+))

(falsify:deftest book-mystery (:suite delta-tests :claim "the book's mystery() example reduces as published")
  (falsify:expect-equal '("()" 17) (multiple-value-list (falsify:ddmin +mystery-input+ (mystery-oracle)))
                        :description "the standalone ddmin, 17 tests in the book's trace")
  (falsify:expect-equal '("" "()" "()" 25) (multiple-value-list (falsify:dd +mystery-input+ (mystery-oracle)))
                        :description "dd's minimize mode: the book's 25 steps")
  (falsify:expect-equal "V\"/+!aF-V4EOz*+s/Q,7)2@0_" (falsify:ddmax +mystery-input+ (mystery-oracle))
                        :description "ddmax drops only the first parenthesis")
  (falsify:expect-equal '("z*+s/Q,7)2@0_" "(z*+s/Q,7)2@0_" "(")
                        (subseq (multiple-value-list (falsify:dd +mystery-input+ (mystery-oracle) :mode :difference)) 0 3)
                        :description "the 1-minimal difference"))

(falsify:deftest book-html (:suite delta-tests :claim "the book's remove_html_markup example reduces as published")
  (let ((input "\"x > y\""))
    (falsify:expect-equal '("\">" 10)
                          (let ((r (multiple-value-list (falsify:dd input (falsify:failure-oracle #'remove-html-markup input)))))
                            (list (second r) (fourth r))))))

(falsify:deftest book-myeval (:suite delta-tests :claim "the book's myeval example reduces as published")
  (let* ((input "1 + 2 * 3 / 0")
         (oracle (falsify:failure-oracle #'myeval input)))
    (falsify:expect-equal "3/0" (second (multiple-value-list (falsify:dd input oracle))))
    (falsify:expect-equal '(" 3 " " 3 /0" "/0")
                          (subseq (multiple-value-list (falsify:dd input oracle :mode :difference)) 0 3))
    (falsify:expect-equal "1 + 2 * 3  " (falsify:ddmax input oracle))))

;;; Properties, over random inputs

(defun has-a-before-b (s)
  (let ((a (position #\a s)) (b (position #\b s :from-end t)))
    (and a b (< a b))))

(defun ab-test (s) (if (has-a-before-b s) :fail :pass))

(defun remove-at (s i) (concatenate 'string (subseq s 0 i) (subseq s (1+ i))))

(defun failing-string ()
  "Random strings that always hold an a before a b."
  (falsify:make-generator
   (lambda (prng)
     (concatenate 'string "a" (falsify:draw (falsify:string-of :alphabet "abcxyz" :max-length 28) prng) "b"))
   "strings holding an a before a b"))

(falsify:deftest ddmin-1-minimal (:suite delta-tests :trials 25 :claim "ddmin's result fails, and removing any element passes")
  (falsify:with-factors ((s (failing-string)))
    (let ((r (falsify:ddmin s #'ab-test)))
      (falsify:expect (has-a-before-b r))
      (falsify:expect (loop for i below (length r) never (has-a-before-b (remove-at r i)))
                      "1-minimal")
      (falsify:expect (falsify::subsequence-p r s) "a subsequence of the input"))))

(defun indices-test (s)
  "A test over lists of indices into S."
  (lambda (indices) (ab-test (coerce (mapcar (lambda (i) (char s i)) indices) 'string))))

(falsify:deftest ddmax-1-maximal (:suite delta-tests :trials 25 :claim "ddmax's result passes, and adding any element back stops it passing")
  (falsify:with-factors ((s (failing-string)))
    (let* ((all (loop for i below (length s) collect i))
           (test (indices-test s))
           (kept (falsify:ddmax all test)))
      (falsify:expect-equal :pass (funcall test kept))
      (falsify:expect (loop for i in (set-difference all kept)
                            never (eq (funcall test (sort (cons i (copy-list kept)) #'<)) :pass))
                      "1-maximal"))))

(falsify:deftest dd-difference (:suite delta-tests :trials 25 :claim "isolation: a passing and a failing input, one element apart here")
  (falsify:with-factors ((s (failing-string)))
    (progn
      (multiple-value-bind (pass fail diff) (falsify:dd s #'ab-test :mode :difference)
        (falsify:expect (not (has-a-before-b pass)))
        (falsify:expect (has-a-before-b fail))
        (falsify:expect (falsify::subsequence-p pass fail))
        (falsify:expect-equal 1 (length diff))))))

(falsify:deftest dd-caches (:suite delta-tests :claim "dd never tests the same candidate twice")
  (let ((seen (make-hash-table :test 'equal)) (repeats 0) (calls 0))
    (multiple-value-bind (pass fail diff tests)
        (falsify:dd +mystery-input+
                    (let ((oracle (mystery-oracle)))
                      (lambda (c) (incf calls) (when (gethash c seen) (incf repeats)) (setf (gethash c seen) t)
                        (funcall oracle c)))
                    :mode :difference)
      (declare (ignore pass fail diff))
      (falsify:expect-equal 0 repeats)
      (falsify:expect-equal calls tests :description "the count is of real calls"))))

(falsify:deftest sequence-kinds (:suite delta-tests :claim "lists and vectors reduce like strings, and keep their kind")
  (let ((test (lambda (xs) (if (and (find 3 xs) (find 7 xs)) :fail :pass))))
    (falsify:expect-equal '(3 7) (falsify:ddmin '(1 2 3 4 5 6 7 8) test))
    (falsify:expect-equal #(3 7) (falsify:ddmin #(1 2 3 4 5 6 7 8) test) :test #'equalp)
    (falsify:expect (simple-vector-p (falsify:ddmin #(1 2 3 4 5 6 7 8) test)))
    (multiple-value-bind (pass fail diff) (falsify:dd '(1 2 3 4 5 6 7 8) test :mode :difference)
      (falsify:expect-equal :pass (funcall test pass))
      (falsify:expect-equal :fail (funcall test fail))
      (falsify:expect-equal 1 (length diff))
      (falsify:expect (listp diff)))))

(falsify:deftest delta-misuse (:suite delta-tests)
  (falsify:expect-signals falsify:invalid-argument (falsify:ddmin 42 #'ab-test))
  (falsify:expect-signals falsify:invalid-argument (falsify:ddmin '(1 2 . 3) #'ab-test))
  (falsify:expect-signals falsify:invalid-argument (falsify:ddmin "ab" (lambda (s) (declare (ignore s)) t)))
  (falsify:expect-signals falsify:reduction-error (falsify:ddmin "xyz" #'ab-test) :description "the input passes")
  (falsify:expect-signals falsify:reduction-error (falsify:dd "ab" (constantly :fail)) :description "the empty input fails")
  (falsify:expect-signals falsify:invalid-argument (falsify:dd "ab" #'ab-test :mode :both))
  (falsify:expect-signals falsify:reduction-error (falsify:failure-oracle #'identity "abc"))
  (falsify:expect (search "doesn't fail"
                          (handler-case (falsify:ddmin "xyz" #'ab-test)
                            (falsify:reduction-error (c) (princ-to-string c))))))

(falsify:deftest oracle-matching (:suite delta-tests :claim "failing the same way: type and message, type, or a predicate")
  (flet ((counter-error (s) (when (find #\a s) (error "seen ~D" (length s)))))
    (let ((by-message (falsify:failure-oracle #'counter-error "abc"))
          (by-type (falsify:failure-oracle #'counter-error "abc" :match :type))
          (by-function (falsify:failure-oracle #'counter-error "abc"
                                               :match (lambda (c ref) (declare (ignore ref)) (search "seen" (princ-to-string c))))))
      (falsify:expect-equal :pass (funcall by-message "xyz") :description "no error passes")
      (falsify:expect-equal :unresolved (funcall by-message "ab") :description "another message is another failure")
      (falsify:expect-equal :fail (funcall by-message "abd"))
      (falsify:expect-equal :fail (funcall by-type "ab"))
      (falsify:expect-equal :fail (funcall by-function "ab"))
      (falsify:expect-equal :unresolved (funcall by-type 42) :description "a different condition type"))))

(falsify:deftest hdd-shapes (:suite delta-tests :claim "HDD reduces level by level, keeping what standard forms need")
  (let ((has-car (lambda (form) (if (find 'car (alexandria:flatten form)) :fail :pass))))
    (falsify:expect-equal '((defun f (x) (let () (car))) 10)
                          (multiple-value-list
                           (falsify:hdd '(defun f (x) (let ((a 1) (b 2)) (print a) (car x) (print b))) has-car)))
    (falsify:expect-equal '(progn (list (car))) (falsify:hdd '(progn (print 1) (list (car x) 2)) has-car))
    (falsify:expect-equal '(((car))) (falsify:hdd '(progn (print 1) (list (car x) 2)) has-car :keep-heads nil)
                          :description "without KEEP-HEADS, operators go too")
    (falsify:expect-equal '(a (b . c) car)
                          (falsify:hdd '(a (b . c) x car)
                                       (lambda (f) (if (and (member 'car f) (member '(b . c) f :test #'equal)) :fail :pass)))
                          :description "a dotted list is kept whole")
    (falsify:expect-signals falsify:reduction-error (falsify:hdd '(a b) has-car))
    (let ((circular (list 1 2 3)))
      (setf (cdr (last circular)) circular)
      (falsify:expect-signals falsify:invalid-argument (falsify:hdd circular has-car)))))

;;; Reducing failing trials

(defun mystery-result (name)
  (only-result (quiet-run name :seed 5)))

(falsify:deftest reduce-drawn-factor (:suite delta-tests :claim "a drawn factor reduces, and the trial's other draws stay the same")
  (let* ((result (mystery-result 'dx-mystery-drawn))
         (original (first (falsify:result-trials result))))
    (multiple-value-bind (reduced info) (falsify:reduce-trial result 'inp)
      (falsify:expect-equal "()" reduced)
      (falsify:expect-equal 17 (getf info :tests) :description "as many tests as ddmin alone")
      (falsify:expect-equal +mystery-input+ (getf info :original))
      (falsify:expect-equal '(:ddmin nil 0) (list (getf info :algorithm) (getf info :hypothesis) (getf info :trial))))
    (let ((trials (getf (nth-value 1 (falsify:reduce-trial result 'inp)) :trials)))
      (falsify:expect-equal 17 (length trials) :description "every trial the reduction ran")
      (falsify:expect (every (lambda (tr) (and (eql (cdr (assoc 'before (falsify:trial-factors tr)))
                                                    (cdr (assoc 'before (falsify:trial-factors original))))
                                               (eql (cdr (assoc 'after (falsify:trial-factors tr)))
                                                    (cdr (assoc 'after (falsify:trial-factors original))))))
                             trials)
                      "BEFORE and AFTER as in the original trial"))))

(falsify:deftest reduce-design-factor (:suite delta-tests :claim "a design factor of an experiment reduces too")
  (falsify:expect-equal "()" (falsify:reduce-trial (mystery-result 'dx-mystery-design) 'inp)))

(falsify:deftest reduce-into-diagnosis (:suite delta-tests :claim "a reduction becomes a hypothesis; its own trials don't count as support")
  (let* ((result (mystery-result 'dx-mystery-drawn))
         (d (falsify:make-diagnosis result)))
    (multiple-value-bind (reduced info) (falsify:reduce-trial result 'inp :diagnosis d)
      (declare (ignore reduced))
      (let ((h (falsify:find-hypothesis d (getf info :hypothesis))))
        (falsify:expect-equal :reduced-inp-1 (getf info :hypothesis))
        (falsify:expect (search "INP = \"()\" is enough to fail" (falsify:hypothesis-statement h)))
        (falsify:expect-equal '(1 1) (multiple-value-list (falsify:hypothesis-consistency h))
                              :description "agrees with the observation")
        (falsify:expect-equal :untested (falsify:hypothesis-status h))
        (falsify:expect-equal '() (falsify:hypothesis-experiments h) :description "no experiment from the reduction")
        (falsify:expect (search "Note: The ddmin reduction ran 17 trials (17 resolved) to find :REDUCED-INP-1. They chose it, so they don't count as support"
                                (notebook-text d)))
        (falsify:expect-equal :supported
                              (falsify:diagnosis-experiment-conclusion
                               (falsify:test-hypothesis d :reduced-inp-1 :experiment (falsify:more-trials 10)))
                              :description "new trials can support it")
        (falsify:expect-equal '((:experiment 1 :hypothesis :reduced-inp-1 :conclusion :supported :replayed :supported
                                 :same-outcomes t))
                              (falsify:replay-diagnosis d))))))

(falsify:deftest reduce-form (:suite delta-tests :claim "HDD reduces a form factor, and is noted in a diagnosis")
  (let* ((result (only-result (quiet-run 'dx-form :seed 1)))
         (d (falsify:make-diagnosis result)))
    (multiple-value-bind (reduced info) (falsify:reduce-trial result 'form :algorithm :hdd :diagnosis d :name :car)
      (falsify:expect-equal '(let () (car)) reduced)
      (falsify:expect-equal :car (getf info :hypothesis))
      (falsify:expect-equal nil (falsify:hypothesis-prediction (falsify:find-hypothesis d :car)))
      ;; Printed as the report prints it, since CLISP prints () as NIL.
      (falsify:expect (search (format nil "FORM reduces to ~A" (falsify::form-text '(let () (car)))) (falsify:hypothesis-statement (falsify:find-hypothesis d :car)))))))

(falsify:deftest reduce-misuse (:suite delta-tests)
  (let ((result (mystery-result 'dx-mystery-drawn)))
    (falsify:expect-signals falsify:invalid-argument (falsify:reduce-trial result 'nope))
    (falsify:expect-signals falsify:invalid-argument (falsify:reduce-trial result 'before) :description "not a sequence")
    (falsify:expect-signals falsify:invalid-argument (falsify:reduce-trial result 'inp :algorithm :magic))
    (falsify:expect-signals falsify:invalid-argument
                            (falsify:reduce-trial result 'inp :diagnosis (falsify:make-diagnosis (only-result (quiet-run 'dx-form :seed 1))))
                            :description "a diagnosis of another test")
    (falsify:expect-signals falsify:invalid-argument (falsify:reduce-trial (only-result (quiet-run 'dx-passes)) 'inp)
                            :description "nothing failed")
    (falsify:expect-signals falsify:invalid-argument (falsify:reduce-trial 'dx-mystery-drawn 'inp))))
