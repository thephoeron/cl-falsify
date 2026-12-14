;;;; src/ci.lisp
;;;;
;;;; Running tests from ASDF and CI.  TEST-SYSTEM runs a designator, prints
;;;; the report, writes it as data to a file if asked, and checks it against
;;;; THRESHOLDS: how many tests may end each way.  Exceeding one signals
;;;; THRESHOLDS-EXCEEDED, an error, so ASDF's TEST-OP fails and a
;;;; non-interactive Lisp exits with a failure status.

(in-package #:cl-falsify)

(defparameter +outcomes-for-thresholds+
  '(:falsified :flaky :inconclusive :errored :exited :skipped :pending)
  "How a test can end, for thresholds: its verdict, or, for a test without
one, its status (an experiment hook that errored, a test that left the run,
or a skipped or pending test).")

(defvar *thresholds* '(:falsified 0 :flaky 0 :inconclusive 0 :errored 0 :exited 0
                       :skipped nil :pending nil)
  "The default thresholds: for each way a test can end, the most tests that
may end that way, or NIL for no limit.")

(defun result-outcome (r)
  "How R ended, for thresholds: its verdict, or its status if it has none.
NIL for a test that corroborated its claim."
  (let ((verdict (result-verdict r)))
    (cond ((eq verdict :corroborated) nil)
          (verdict)
          (t (%result-status r)))))

(defun thresholds-plist-p (x)
  (and (alexandria:proper-list-p x) (evenp (length x))
       (loop for (k v) on x by #'cddr
             always (and (member k +outcomes-for-thresholds+) (typep v '(or null (integer 0)))))))

(defun merged-thresholds (operator thresholds)
  "THRESHOLDS over *THRESHOLDS*, with every key present."
  (check-argument operator :thresholds thresholds '(satisfies thresholds-plist-p)
                  "a plist of :FALSIFIED, :FLAKY, :INCONCLUSIVE, :ERRORED, :EXITED, :SKIPPED or :PENDING to a count or NIL")
  (check-argument operator '*thresholds* *thresholds* '(satisfies thresholds-plist-p)
                  "a plist of outcomes to counts or NIL")
  (loop for k in +outcomes-for-thresholds+
        append (list k (let ((given (getf thresholds k :absent)))
                         (if (eq given :absent) (getf *thresholds* k) given)))))

(defun check-thresholds (report &optional thresholds)
  "Check REPORT against THRESHOLDS (a plist, over *THRESHOLDS*).  Returns a
list of violations, empty if REPORT is within every threshold.  Each is a
plist (:OUTCOME o :COUNT n :LIMIT l :TESTS names), with the tests'
qualified names as strings, or (:OUTCOME :INCOMPLETE) for a run that
didn't finish."
  (check-argument 'check-thresholds 'report report 'report "a report")
  (let ((limits (merged-thresholds 'check-thresholds thresholds))
        (results (report-results report)))
    (append
     (unless (%report-complete report) (list (list :outcome :incomplete)))
     (loop for outcome in +outcomes-for-thresholds+
           for limit = (getf limits outcome)
           for matching = (remove-if-not (lambda (r) (eq (result-outcome r) outcome)) results)
           when (and limit (> (length matching) limit))
             collect (list :outcome outcome :count (length matching) :limit limit
                           :tests (mapcar (lambda (r) (qualified-name (%result-name r))) matching))))))

(define-condition thresholds-exceeded (falsify-error)
  ((report :initarg :report :reader thresholds-exceeded-report
           :documentation "The report that exceeded them.")
   (violations :initarg :violations :reader thresholds-exceeded-violations
               :documentation "The violations, as CHECK-THRESHOLDS returns them."))
  (:report (lambda (c stream)
             (format stream "cl-falsify: the run exceeded its thresholds (seed ~D):~{~%  ~A~}"
                     (%report-seed (thresholds-exceeded-report c))
                     (mapcar #'violation-text (thresholds-exceeded-violations c)))))
  (:documentation "Signalled by TEST-SYSTEM when a run exceeds its thresholds."))

(defun violation-text (v)
  (if (eq (getf v :outcome) :incomplete)
      "the run didn't finish"
      (format nil "~D ~(~A~) (at most ~D allowed): ~{~A~^, ~}~@[, ...~]"
              (getf v :count) (getf v :outcome) (getf v :limit)
              (subseq (getf v :tests) 0 (min 5 (length (getf v :tests))))
              (> (length (getf v :tests)) 5))))

(defun write-report-file (report path &key thresholds)
  "Write REPORT-SEXP's data for REPORT to the file PATH, under standard syntax
with *READ-EVAL* false, in UTF-8.  With THRESHOLDS (a plist, over
*THRESHOLDS*), the data also holds :THRESHOLDS and :VIOLATIONS.  Returns
PATH."
  (check-argument 'write-report-file 'report report 'report "a report")
  (check-argument 'write-report-file 'path path '(or string pathname) "a pathname designator")
  (let ((data (report-sexp report :thresholds thresholds)))
    (with-open-file (s path :direction :output :if-exists :supersede :if-does-not-exist :create
                            :element-type 'character :external-format uiop:*utf-8-external-format*)
      (with-standard-io-syntax
        (let ((*print-readably* t) (*read-eval* nil))
          (prin1 data s)
          (terpri s)))))
  path)

(defun read-report-file (path)
  "Read the data WRITE-REPORT-FILE wrote to PATH, under standard syntax with
*READ-EVAL* false, so reading runs no code."
  (check-argument 'read-report-file 'path path '(or string pathname) "a pathname designator")
  (let ((data (handler-case
                  (with-open-file (s path :element-type 'character :external-format uiop:*utf-8-external-format*)
                    (with-standard-io-syntax
                      (let ((*read-eval* nil)) (read s))))
                (error (c) (error 'invalid-argument :operator 'read-report-file :name 'path :value path
                                                    :expected (format nil "a readable report file (~A)"
                                                                      (safe-condition-text c)))))))
    (unless (and (consp data) (eq (first data) :report) (integerp (second data)))
      (error 'invalid-argument :operator 'read-report-file :name 'path :value path
                               :expected "a report file written by cl-falsify"))
    data))

(defun designator-from-string (string)
  "The symbol STRING names, as PACKAGE::NAME or PACKAGE:NAME, read with the
standard reader's case rules but without interning anything."
  (let* ((colon (position #\: string))
         (package-name (and colon (subseq string 0 colon)))
         (name (and colon (string-left-trim ":" (subseq string colon))))
         (package (and package-name (find-package (string-upcase package-name))))
         (symbol (and package (plusp (length name)) (find-symbol (string-upcase name) package))))
    (or symbol
        (error 'invalid-argument :operator 'test-system :name 'designator :value string
                                 :expected "a string PACKAGE::NAME naming an existing symbol"))))

(defun resolve-test-designator (designator)
  (cond ((stringp designator) (designator-from-string designator))
        ((and (consp designator) (alexandria:proper-list-p designator))
         (mapcar (lambda (d) (if (stringp d) (designator-from-string d) d)) designator))
        (t designator)))

(defun test-system (designator &key thresholds report-file (stream *standard-output*) seed trials
                                    evidence log resume (errorp t))
  "Run the tests DESIGNATOR names (as RUN takes it; a string PACKAGE::NAME
names a symbol, so an .asd file can name tests before their package
exists), print the report to STREAM, and check it against THRESHOLDS (a
plist, over *THRESHOLDS*).  With REPORT-FILE, write the report data there,
thresholds and violations included, before checking.  If a threshold is
exceeded and ERRORP is true (the default), signal THRESHOLDS-EXCEEDED.
Returns the report and the list of violations.  SEED, TRIALS, EVIDENCE,
LOG and RESUME are passed to RUN."
  (let* ((limits (merged-thresholds 'test-system thresholds))
         (report (run (resolve-test-designator designator) :stream stream :print (and stream t)
                      :seed seed :trials trials :evidence evidence :log log :resume resume))
         (violations (check-thresholds report limits)))
    (when report-file
      (write-report-file report report-file :thresholds limits))
    (when stream
      (let ((out (if (eq stream t) *standard-output* stream)))
        (if violations
            (format out "~&Thresholds exceeded:~{~%  ~A~}~%" (mapcar #'violation-text violations))
            (format out "~&Within thresholds.~%"))))
    (when (and violations errorp)
      (error 'thresholds-exceeded :report report :violations violations))
    (values report violations)))
