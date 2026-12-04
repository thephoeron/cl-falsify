;;;; src/delta.lisp
;;;;
;;;; Delta debugging: reducing a failure's cause to what matters.
;;;;
;;;; - DDMIN (Zeller and Hildebrandt, TSE 2002), as the standalone version in
;;;;   Zeller's Debugging Book: remove complements, halving granularity, until
;;;;   the input is 1-minimal (removing any one element makes it stop failing).
;;;; - DD, the book's general form over index sets, with three modes:
;;;;   :MINIMIZE (the smallest failing input), :MAXIMIZE (ddmax, Kirschner et
;;;;   al. 2020: the largest passing input) and :DIFFERENCE (a passing and a
;;;;   failing input whose difference is 1-minimal: isolation).
;;;; - HDD (after Misherghi and Su, ICSE 2006): ddmin over the nodes of an
;;;;   s-expression, one level of the tree at a time, keeping the positions
;;;;   that standard forms need.
;;;;
;;;; A test function returns :PASS, :FAIL or :UNRESOLVED.  FAILURE-ORACLE
;;;; makes one from an ordinary function, with the book's rule that only a
;;;; failure the same way (the same condition type and message) is :FAIL.
;;;; REDUCE-TRIAL reduces a factor of a failing trial, running each candidate
;;;; as a trial with the same seed.
;;;;
;;;; Change isolation is postponed until child-image runs exist (Colin's
;;;; decision, 2026-12-03): it would load code into the running image.

(in-package #:cl-falsify)

(defparameter +outcomes+ '(:pass :fail :unresolved))

(define-condition reduction-error (falsify-error)
  ((operator :initarg :operator :reader reduction-error-operator)
   (input :initarg :input :reader reduction-error-input)
   (reason :initarg :reason :reader reduction-error-reason))
  (:report (lambda (c stream)
             (format stream "~S can't reduce ~A: ~A" (reduction-error-operator c)
                     (safe-print (reduction-error-input c)) (reduction-error-reason c))))
  (:documentation "Signalled when a reduction can't start: the input doesn't fail, or (for DD) the
empty input fails."))

(defun reduction-precondition (operator input reason)
  (error 'reduction-error :operator operator :input input :reason reason))

(defun call-outcome (operator test candidate)
  "TEST's outcome for CANDIDATE, checked."
  (let ((outcome (funcall test candidate)))
    (unless (member outcome +outcomes+)
      (error 'invalid-argument :operator operator :name 'test :value outcome
                               :expected "a test function returning :PASS, :FAIL or :UNRESOLVED"))
    outcome))

(defun sequence-kind (input)
  (typecase input (string 'string) (list 'list) (t 'simple-vector)))

(defun check-sequence-input (operator input)
  (unless (or (stringp input) (vectorp input) (alexandria:proper-list-p input))
    (error 'invalid-argument :operator operator :name 'input :value input
                             :expected "a string, a vector or a proper list")))

(defun check-test-function (operator test)
  (check-argument operator 'test test '(or function (and symbol (not null))) "a function designator"))

;;; ddmin, as the book's standalone version

(defun ddmin (input test)
  "Reduce INPUT (a string, vector or list) to a 1-minimal failing
subsequence: removing any one element of it no longer gives :FAIL.  TEST is
called with candidate subsequences, of INPUT's kind, and returns :PASS,
:FAIL or :UNRESOLVED; only :FAIL counts as failing.  Returns the reduced
input and the number of tests run (including the first, of INPUT itself).
Signals REDUCTION-ERROR if INPUT doesn't fail."
  (check-sequence-input 'ddmin input)
  (check-test-function 'ddmin test)
  (let ((tests 0) (kind (sequence-kind input)) (inp input) (n 2))
    (flet ((outcome (c) (incf tests) (call-outcome 'ddmin test c)))
      (unless (eq (outcome inp) :fail)
        (reduction-precondition 'ddmin input "it doesn't fail"))
      (loop while (>= (length inp) 2)
            do (let* ((len (length inp))
                      (subset-length (floor len n))
                      (start 0)
                      (found nil))
                 (loop while (< start len)
                       do (let ((complement (concatenate kind (subseq inp 0 start)
                                                         (subseq inp (min len (+ start subset-length))))))
                            (when (eq (outcome complement) :fail)
                              (setf inp complement n (max (1- n) 2) found t)
                              (return))
                            (incf start subset-length)))
                 (unless found
                   (when (= n len) (return))
                   (setf n (min (* n 2) len)))))
      (values inp tests))))

;;; dd: minimize, maximize, or isolate the difference

(defun split-indices (elems n)
  "ELEMS (a sorted list) in N parts of nearly equal size, the longer first."
  (multiple-value-bind (k m) (floor (length elems) n)
    (loop for i below n
          collect (subseq elems (+ (* i k) (min i m)) (+ (* (1+ i) k) (min (1+ i) m))))))

;; UNION and SET-DIFFERENCE may share structure with their arguments, so
;; copy before the destructive SORT.
(defun index-union (a b) (sort (copy-list (union a b)) #'<))
(defun index-difference (a b) (sort (copy-list (set-difference a b)) #'<))

(defun dd (input test &key (mode :minimize))
  "Delta debugging over the elements of INPUT (a string, vector or list), as
the Debugging Book's DD.  Candidates are subsequences of INPUT; the passing
one starts empty and the failing one as INPUT.  MODE is:

- :MINIMIZE: shrink the failing input to a 1-minimal one;
- :MAXIMIZE (ddmax): grow the passing input to a 1-maximal one, to which
  adding any further element of INPUT makes it stop passing;
- :DIFFERENCE: both, until the difference between them is 1-minimal.

TEST returns :PASS, :FAIL or :UNRESOLVED, and its outcomes are cached, so no
candidate is tested twice.  Returns the passing input, the failing input,
their difference, and the number of tests run.  Signals REDUCTION-ERROR if
INPUT doesn't fail, or if the empty input fails."
  (check-sequence-input 'dd input)
  (check-test-function 'dd test)
  (check-argument 'dd :mode mode '(member :minimize :maximize :difference) ":MINIMIZE, :MAXIMIZE or :DIFFERENCE")
  (let* ((elements (coerce input 'simple-vector))
         (kind (sequence-kind input))
         (minimize (member mode '(:minimize :difference)))
         (maximize (member mode '(:maximize :difference)))
         (cache (make-hash-table :test 'equal))
         (tests 0)
         (c-pass '())
         (c-fail (loop for i below (length elements) collect i))
         (n 2)
         (offset 0))
    (labels ((build (indices) (coerce (loop for i in indices collect (aref elements i)) kind))
             (outcome (indices)
               (multiple-value-bind (known found) (gethash indices cache)
                 (if found
                     known
                     (setf (gethash indices cache)
                           (progn (incf tests) (call-outcome 'dd test (build indices))))))))
      (unless (eq (outcome c-fail) :fail)
        (reduction-precondition 'dd input "it doesn't fail"))
      ;; As in the book: the empty input must not fail (it may be unresolved).
      (when (eq (outcome c-pass) :fail)
        (reduction-precondition 'dd input "the empty input fails"))
      (loop
        (let ((delta (index-difference c-fail c-pass)))
          (when (< (length delta) n) (return))
          (let ((deltas (split-indices delta n)) (found nil))
            (loop for j below n
                  for i = (mod (+ j offset) n)
                  for next-pass = (index-union c-pass (nth i deltas))
                  for next-fail = (index-difference c-fail (nth i deltas))
                  do (cond ((and minimize (= n 2) (eq (outcome next-pass) :fail))
                            (setf c-fail next-pass n 2 offset 0 found t))
                           ((and maximize (= n 2) (eq (outcome next-fail) :pass))
                            (setf c-pass next-fail n 2 offset 0 found t))
                           ((and minimize (eq (outcome next-fail) :fail))
                            (setf c-fail next-fail n (max (1- n) 2) offset i found t))
                           ((and maximize (eq (outcome next-pass) :pass))
                            (setf c-pass next-pass n (max (1- n) 2) offset i found t)))
                     (when found (return)))
            (unless found
              (when (>= n (length delta)) (return))
              (setf n (min (length delta) (* n 2)))))))
      (values (build c-pass) (build c-fail) (build (index-difference c-fail c-pass)) tests))))

(defun ddmax (input test)
  "The largest passing subsequence of INPUT that DD's :MAXIMIZE mode finds:
1-maximal, so adding any further element of INPUT makes it stop passing.
Returns it and the number of tests run."
  (multiple-value-bind (pass fail diff tests) (dd input test :mode :maximize)
    (declare (ignore fail diff))
    (values pass tests)))

;;; Hierarchical delta debugging over s-expressions

(defparameter +protected-positions+
  '((defun 1 2) (defmacro 1 2) (lambda 1)
    (let 1) (let* 1) (flet 1) (labels 1) (macrolet 1) (symbol-macrolet 1)
    (destructuring-bind 1 2) (multiple-value-bind 1 2) (dolist 1) (dotimes 1) (do 1 2) (do* 1 2))
  "For standard forms, the positions (after the operator) that the form's
shape needs, so HDD keeps them.  Their contents can still be reduced.")

(defun check-tree (operator form)
  "Signal INVALID-ARGUMENT if FORM contains a cycle."
  (let ((seen (make-hash-table :test 'eq)))
    (labels ((walk (x)
               (when (consp x)
                 (when (gethash x seen)
                   (error 'invalid-argument :operator operator :name 'form :value '|a circular structure|
                                            :expected "a tree without cycles"))
                 (setf (gethash x seen) t)
                 (walk (car x)) (walk (cdr x))
                 (remhash x seen))))
      (walk form))))

(defun removable-positions (list keep-heads)
  "The positions of LIST's elements that HDD may remove."
  (let ((protected (append (and keep-heads (symbolp (first list)) '(0))
                           (and (symbolp (first list)) (rest (assoc (first list) +protected-positions+))))))
    (loop for i below (length list) unless (member i protected) collect i)))

(defun nodes-at-level (form level keep-heads)
  "The paths of removable nodes at depth LEVEL (the root's elements are at 1)."
  (let ((paths '()))
    (labels ((walk (x path depth)
               (when (and (consp x) (alexandria:proper-list-p x))
                 (if (= (1+ depth) level)
                     (dolist (i (removable-positions x keep-heads))
                       (push (append path (list i)) paths))
                     (loop for e in x for i from 0
                           do (walk e (append path (list i)) (1+ depth)))))))
      (walk form '() 0))
    (nreverse paths)))

(defun remove-paths (form removed)
  "A copy of FORM without the nodes at the paths REMOVED."
  (labels ((walk (x path)
             (if (and (consp x) (alexandria:proper-list-p x))
                 (loop for e in x for i from 0
                       for p = (append path (list i))
                       unless (member p removed :test #'equal)
                         collect (walk e p))
                 x)))
    (walk form '())))

(defun hdd (form test &key (keep-heads t) (repeat t))
  "Reduce the s-expression FORM by removing elements of its lists, one
level of the tree at a time, top down; at each level, first try removing
every removable node, then DDMIN over them.  TEST is called with candidate
forms and returns :PASS, :FAIL or :UNRESOLVED.  KEEP-HEADS keeps the first
element of a list that starts with a symbol (an operator), and the positions
standard forms need (a LET's bindings, a DEFUN's name and lambda list, ...)
are always kept.  With REPEAT, passes continue until one removes nothing.
Dotted lists are left as they are.  Returns the reduced form and the number
of tests run.  Signals REDUCTION-ERROR if FORM doesn't fail."
  (check-tree 'hdd form)
  (check-test-function 'hdd test)
  (let ((tests 0) (current form))
    (flet ((outcome (candidate) (incf tests) (call-outcome 'hdd test candidate)))
      (unless (eq (outcome current) :fail)
        (reduction-precondition 'hdd form "it doesn't fail"))
      (loop
        (let ((changed nil))
          (loop for level from 1
                while (<= level (tree-depth current))
                do (let ((nodes (nodes-at-level current level keep-heads)))
                    (when nodes
                     (if (eq (outcome (remove-paths current nodes)) :fail)
                         (setf current (remove-paths current nodes) changed t)
                         (when (rest nodes)
                           ;; Every call goes through OUTCOME, so TESTS counts them all,
                           ;; including DDMIN's first, of the unchanged form.
                           (let ((kept (ddmin nodes (lambda (kept)
                                                      (outcome (remove-paths current (set-difference nodes kept :test #'equal)))))))
                             (when (< (length kept) (length nodes))
                               (setf current (remove-paths current (set-difference nodes kept :test #'equal))
                                     changed t))))))))
          (unless (and repeat changed) (return))))
      (values current tests))))

(defun tree-depth (x)
  (if (and (consp x) (alexandria:proper-list-p x))
      (1+ (reduce #'max x :key #'tree-depth :initial-value 0))
      0))

;;; Failing the same way

(defun capture-failure (function input)
  (handler-case (progn (funcall function input) nil)
    (serious-condition (c) c)))

(defun same-condition-p (condition reference match)
  (etypecase match
    ((eql :message) (and (eq (type-of condition) (type-of reference))
                         (string= (safe-condition-text condition) (safe-condition-text reference))))
    ((eql :type) (eq (type-of condition) (type-of reference)))
    (function (and (funcall match condition reference) t))))

(defun failure-oracle (function input &key (match :message))
  "A test function for DDMIN, DD and HDD made from FUNCTION, an ordinary
function of one argument.  FUNCTION is called on INPUT first to see how it
fails.  For a candidate, the test is :PASS if FUNCTION returns, :FAIL if it
signals a serious condition matching that failure, and :UNRESOLVED if it
signals any other.  MATCH is :MESSAGE (the same condition type and message,
as in the Debugging Book), :TYPE (the same type), or a function of the new
condition and the first that returns true for a match.  Signals
REDUCTION-ERROR if FUNCTION doesn't fail on INPUT."
  (check-test-function 'failure-oracle function)
  (check-argument 'failure-oracle :match match '(or (member :message :type) function)
                  ":MESSAGE, :TYPE or a function")
  (let ((reference (capture-failure function input)))
    (unless reference
      (reduction-precondition 'failure-oracle input "the function doesn't fail on it"))
    (lambda (candidate)
      (let ((c (capture-failure function candidate)))
        (cond ((null c) :pass)
              ((same-condition-p c reference match) :fail)
              (t :unresolved))))))

;;; Reducing a factor of a failing trial

(defun subsequence-p (needle haystack)
  "True if the elements of NEEDLE appear in HAYSTACK in order (EQL)."
  (and (typep haystack 'sequence)
       (let ((i 0) (n (length needle)))
         (map nil (lambda (x) (when (and (< i n) (eql x (elt needle i))) (incf i))) haystack)
         (= i n))))

(defun same-trial-failure-p (original new match)
  (etypecase match
    ((eql :message) (same-failure-p original new))
    ((eql :type) (and (eq (%trial-status original) (%trial-status new))
                      (or (not (eq (%trial-status new) :errored))
                          (equal (type-of (%trial-condition original)) (type-of (%trial-condition new))))))
    (function (and (funcall match original new) t))))

(defun reduce-trial (result factor &key (algorithm :ddmin) (match :message) trial diagnosis name)
  "Reduce the value of FACTOR in a failing trial of RESULT: by default its
first failing trial, or TRIAL (one of RESULT's trials).  Each candidate value
runs as a trial of the test with the same seed and the other factors as
they were, so later draws don't change.  A candidate is :FAIL if the trial
fails the same way (MATCH :MESSAGE: the same status, condition type and
message, or failed predictions; :TYPE: the same status and condition type;
or a function of the original and new trials), :PASS if it passes, and
otherwise :UNRESOLVED.

ALGORITHM is :DDMIN (FACTOR's value must be a sequence) or :HDD (any tree).
With DIAGNOSIS, a diagnosis of the same test, the result goes into it as a
hypothesis, named NAME (by default REDUCED-<factor>-<n>).  For :DDMIN the
hypothesis predicts that a trial fails exactly when FACTOR's value contains
the reduced value as a subsequence; it is checked against the observations.
The reduction's own trials chose it, so they aren't counted as support: a
note records them, and the hypothesis stays untested until TEST-HYPOTHESIS
runs new trials.  For :HDD the hypothesis states the reduced form, with no
prediction.

Returns the reduced value and a plist (:TESTS n :FACTOR factor :ORIGINAL
value :TRIAL index :ALGORITHM algorithm :HYPOTHESIS name-or-nil :TRIALS
trials), where TRIALS are the trials the reduction ran, in order."
  (check-argument 'reduce-trial 'result result 'result "a result")
  (check-argument 'reduce-trial :algorithm algorithm '(member :ddmin :hdd) ":DDMIN or :HDD")
  (check-argument 'reduce-trial :match match '(or (member :message :type) function) ":MESSAGE, :TYPE or a function")
  (check-argument 'reduce-trial :diagnosis diagnosis '(or null diagnosis) "a diagnosis or NIL")
  (let* ((test (or (find-test (%result-name result) nil)
                   (error 'invalid-argument :operator 'reduce-trial :name 'result :value result
                                            :expected "the result of a test that is still defined")))
         (original (or trial
                       (find-if (lambda (tr) (and (failing-status-p (%trial-status tr)) (not (%trial-restored tr))))
                                (%result-trials result))
                       (error 'invalid-argument :operator 'reduce-trial :name 'result :value result
                                                :expected "a result with a failing trial (not read back from a log)")))
         (entry (assoc factor (%trial-factors original)))
         (designed (design-factor-names test))
         (point (loop for name in designed
                      collect (or (assoc name (%trial-factors original))
                                  (error 'invalid-argument :operator 'reduce-trial :name :trial :value original
                                                           :expected "a trial with all the experiment's factors")))))
    (unless (member original (%result-trials result))
      (error 'invalid-argument :operator 'reduce-trial :name :trial :value original
                               :expected "one of the result's trials"))
    (unless (failing-status-p (%trial-status original))
      (error 'invalid-argument :operator 'reduce-trial :name :trial :value original :expected "a failing trial"))
    (when (and diagnosis (not (eq (%diagnosis-test diagnosis) (%test-name test))))
      (error 'invalid-argument :operator 'reduce-trial :name :diagnosis :value diagnosis
                               :expected (format nil "a diagnosis of ~S" (%test-name test))))
    (unless entry
      (error 'invalid-argument :operator 'reduce-trial :name 'factor :value factor
                               :expected (format nil "a factor of the trial, one of ~{~S~^, ~}"
                                                 (mapcar #'car (%trial-factors original)))))
    (when (eq algorithm :ddmin) (check-sequence-input 'reduce-trial (cdr entry)))
    (let* ((records '())
           (outcome
             (lambda (candidate)
               (let* ((designed-p (member factor designed))
                      (plan (list (%trial-index original) (%trial-seed original)
                                  (if designed-p
                                      (mapcar (lambda (f) (if (eq (car f) factor) (cons factor candidate) f)) point)
                                      point)
                                  (and (not designed-p) (list (cons factor candidate)))))
                      (new (first (run-plans test (list plan))))
                      (result (cond ((null new) :unresolved)
                                    ((eq (%trial-status new) :passed) :pass)
                                    ((and (failing-status-p (%trial-status new))
                                          (same-trial-failure-p original new match))
                                     :fail)
                                    (t :unresolved))))
                 (when new (push (list new result plan) records))
                 result))))
      (multiple-value-bind (reduced tests)
          (handler-case (ecase algorithm
                          (:ddmin (ddmin (cdr entry) outcome))
                          (:hdd (hdd (cdr entry) outcome)))
            (reduction-error ()
              (reduction-precondition 'reduce-trial (cdr entry)
                                      "the trial doesn't fail the same way when run again with its seed")))
        (let ((hypothesis
                (when diagnosis
                  (record-reduction diagnosis test factor reduced tests algorithm (reverse records)
                                    (or name (alexandria:make-keyword
                                              (format nil "REDUCED-~A-~D" (symbol-name factor)
                                                      (1+ (count-if #'hypothesis-p (%diagnosis-entries diagnosis))))))))))
          (values reduced (list :tests tests :factor factor :original (cdr entry)
                                :trial (%trial-index original) :algorithm algorithm
                                :hypothesis (and hypothesis (%hypothesis-name hypothesis))
                                :trials (mapcar #'first (reverse records)))))))))

(defun record-reduction (d test factor reduced tests algorithm records name)
  "Enter a reduction into the diagnosis D as the hypothesis NAME.  The
reduction's own trials chose the hypothesis, so they aren't entered as an
experiment supporting it: a note says how many there were, and the
hypothesis stays untested until TEST-HYPOTHESIS runs new trials."
  (let ((text (in-package-of (%test-name test) (lambda () (form-text reduced)))))
    (ecase algorithm
      (:ddmin
       (let* ((predicts (lambda (factors)
                          (let ((entry (assoc factor factors)))
                            (and entry (subsequence-p reduced (cdr entry))))))
              (factor-text (in-package-of (%test-name test) (lambda () (safe-print factor))))
              (h (hypothesize d name (format nil "~A = ~A is enough to fail, and each of its elements is needed (ddmin, ~D tests)"
                                             factor-text text tests)
                              :predicts (%make-failure-rule
                                         :function predicts
                                         :form (format nil "fails when ~A holds the elements of ~A in that order"
                                                       factor-text text))))
              (resolved (count-if-not (lambda (r) (eq (second r) :unresolved)) records)))
         (note d (format nil "The ddmin reduction ran ~D trial~:P (~D resolved) to find ~A. They chose it, ~
                              so they don't count as support; test it with new trials."
                         (length records) resolved (in-package-of (%test-name test) (lambda () (safe-print name)))))
         h))
      (:hdd
       (hypothesize d name (format nil "~A reduces to ~A (hdd, ~D tests)"
                                   (in-package-of (%test-name test) (lambda () (safe-print factor)))
                                   text tests))))))
