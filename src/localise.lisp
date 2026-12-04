;;;; src/localise.lisp
;;;;
;;;; Spectrum-based fault localisation.  Each trial run inside INSTRUMENTING
;;;; records the locations it reached: its spectrum.  A location reached
;;;; mostly by failing trials is suspicious.  Three formulas rank them:
;;;;
;;;;   Tarantula (Jones, Harrold and Stasko, ICSE 2002; Jones and Harrold,
;;;;     ASE 2005):  (f/F) / (p/P + f/F)
;;;;   Ochiai (Abreu, Zoeteweij and van Gemund, 2006):  f / sqrt(F (f + p))
;;;;   DStar (Wong, Debroy, Gao and Li, 2014):  f^* / (p + (F - f)), * = 2
;;;;
;;;; where f and p count the failing and passing trials that reached the
;;;; location, and F and P all the failing and passing trials.  Scores are
;;;; exact: Tarantula's and DStar's are rationals, and Ochiai is ranked by
;;;; its exact square, so ties are real ties.  A location's rank counts the
;;;; locations scoring at least as high, itself included, as Jones and
;;;; Harrold rank statements: tied locations share the worst position.
;;;;
;;;; HYPOTHESIZE-LOCATIONS turns the top-ranked locations into hypotheses
;;;; of a diagnosis.  If the defect is at a location, a trial that doesn't
;;;; reach it can't fail because of it, so each hypothesis predicts that a
;;;; trial not reaching its location passes, and makes no claim about a
;;;; trial that reaches it (a defect can be reached without failing).

(in-package #:cl-falsify)

(defparameter +formulas+ '(:tarantula :ochiai :dstar)
  "The suspiciousness formulas cl-falsify knows by name.")

(defun check-spectrum-counts (operator failed passed total-failed total-passed)
  (check-argument operator 'total-failed total-failed '(integer 0) "a non-negative integer")
  (check-argument operator 'total-passed total-passed '(integer 0) "a non-negative integer")
  (check-argument operator 'failed failed `(integer 0 ,total-failed) "an integer from 0 to TOTAL-FAILED")
  (check-argument operator 'passed passed `(integer 0 ,total-passed) "an integer from 0 to TOTAL-PASSED"))

(defun suspiciousness-key (formula failed passed total-failed total-passed stars)
  "The exact value suspiciousness is ranked by: the score itself, except
Ochiai's square.  DStar's is :INFINITY when no passing trial reaches the
location and every failing trial does."
  (ecase formula
    (:tarantula
     (let ((fr (if (zerop total-failed) 0 (/ failed total-failed)))
           (pr (if (zerop total-passed) 0 (/ passed total-passed))))
       (if (zerop (+ fr pr)) 0 (/ fr (+ fr pr)))))
    (:ochiai
     (if (zerop failed) 0 (/ (* failed failed) (* total-failed (+ failed passed)))))
    (:dstar
     (let ((denominator (+ passed (- total-failed failed))))
       (cond ((plusp denominator) (/ (expt failed stars) denominator))
             ((plusp failed) :infinity)
             (t 0))))))

(defun key-score (formula key)
  (if (and (eq formula :ochiai) (realp key)) (sqrt (coerce key 'double-float)) key))

(defun check-formula (operator formula stars)
  (unless (or (member formula +formulas+) (functionp formula))
    (error 'invalid-argument :operator operator :name :formula :value formula
                             :expected "one of :TARANTULA, :OCHIAI or :DSTAR, or a function"))
  (check-argument operator :stars stars '(integer 1) "a positive integer"))

(defun suspiciousness (formula failed passed total-failed total-passed &key (stars 2))
  "The suspiciousness of a location reached by FAILED of TOTAL-FAILED failing
trials and PASSED of TOTAL-PASSED passing trials, by FORMULA: :TARANTULA,
:OCHIAI or :DSTAR (with exponent STARS), or a function of the same four
counts.  Tarantula and DStar give rationals, Ochiai a double-float, and
DStar :INFINITY when the location is reached by every failing trial and no
passing one.  A location no failing trial reached scores zero."
  (check-formula 'suspiciousness formula stars)
  (check-spectrum-counts 'suspiciousness failed passed total-failed total-passed)
  (if (functionp formula)
      (funcall formula failed passed total-failed total-passed)
      (key-score formula (suspiciousness-key formula failed passed total-failed total-passed stars))))

(defun key> (a b)
  (cond ((eq a :infinity) (not (eq b :infinity)))
        ((eq b :infinity) nil)
        (t (> a b))))

(defun spectra (source operator)
  "The spectra in SOURCE, a RESULT, a list of TRIALs, or a DIAGNOSIS, as a
list of (failed-p . locations): only trials that ran instrumented and
weren't skipped."
  (let ((spectra
          (typecase source
            (result (spectra (%result-trials source) operator))
            (diagnosis
             (loop for o in (%diagnosis-observations source)
                   when (and (getf o :instrumented) (not (eq (getf o :status) :skipped)))
                     collect (cons (and (failing-status-p (getf o :status)) t) (getf o :coverage))))
            (list
             (unless (and (alexandria:proper-list-p source) (every #'trial-p source))
               (error 'invalid-argument :operator operator :name 'source :value source
                                        :expected "a result, a list of trials, or a diagnosis"))
             (loop for tr in source
                   when (and (%trial-instrumented tr) (not (eq (%trial-status tr) :skipped)))
                     collect (cons (and (failing-status-p (%trial-status tr)) t) (%trial-coverage tr))))
            (t (error 'invalid-argument :operator operator :name 'source :value source
                                        :expected "a result, a list of trials, or a diagnosis")))))
    spectra))

(defun rank-locations (source &key (formula :ochiai) (stars 2))
  "Rank the locations reached by the trials in SOURCE (a RESULT, a list of
TRIALs, or a DIAGNOSIS) by FORMULA (see SUSPICIOUSNESS), most suspicious
first.  Every location of the instrumentations those trials ran under is
ranked, those no trial reached last.  Only trials run inside INSTRUMENTING
count, and at least one must have failed.  Returns a list of plists (:LOCATION l :SCORE s :RANK r
:FAILED f :PASSED p), where r counts the locations scoring at least s;
equal scores keep the locations' order."
  (check-formula 'rank-locations formula stars)
  (let* ((spectra (spectra source 'rank-locations))
         (total-failed (count t spectra :key #'car))
         (total-passed (count nil spectra :key #'car))
         (counts (make-hash-table :test 'eq))
         (instrumentations '()))
    (unless spectra
      (error 'invalid-argument :operator 'rank-locations :name 'source :value source
                               :expected "trials that ran inside INSTRUMENTING"))
    (when (zerop total-failed)
      (error 'invalid-argument :operator 'rank-locations :name 'source :value source
                               :expected "trials of which at least one failed"))
    (loop for (failed-p . locations) in spectra
          do (dolist (l locations)
               (let ((cell (or (gethash l counts)
                               (progn (pushnew (%location-instrumentation l) instrumentations)
                                      (setf (gethash l counts) (list 0 0))))))
                 (if failed-p (incf (first cell)) (incf (second cell))))))
    ;; Every location of the instrumentations involved, so the ones no trial
    ;; reached are ranked too, last, as Jones and Harrold rank statements.
    (let* ((entries
             (loop for l in (loop for instr in (reverse instrumentations)
                                  append (coerce (%instrumentation-locations instr) 'list))
                   do (unless (gethash l counts) (setf (gethash l counts) (list 0 0)))
                   collect (destructuring-bind (f p) (gethash l counts)
                             (let ((key (if (functionp formula)
                                            (funcall formula f p total-failed total-passed)
                                            (suspiciousness-key formula f p total-failed total-passed stars))))
                               (unless (or (realp key) (eq key :infinity))
                                 (error 'invalid-argument :operator 'rank-locations :name :formula :value formula
                                                          :expected "a function returning a real or :INFINITY"))
                               (list key l f p)))))
           (sorted (stable-sort entries #'key> :key #'first)))
      (loop for (key l f p) in sorted
            collect (list :location l
                          :score (if (functionp formula) key (key-score formula key))
                          :rank (count-if-not (lambda (e) (key> key (first e))) sorted)
                          :failed f :passed p)))))

(defun coverage-rule (location text)
  "The prediction of a defect at LOCATION: a trial that doesn't reach it
passes; no claim about one that does."
  (%make-failure-rule :function (lambda (coverage) (if (member location coverage :test #'eq) :either nil))
                      :form text :basis location))

(defun formula-name (formula)
  (if (functionp formula) "the given formula" (string-capitalize (symbol-name formula))))

(defun hypothesize-locations (d &key (formula :ochiai) (top 3) (stars 2))
  "Rank the locations reached by D's observations (see RANK-LOCATIONS) and
state a hypothesis in D for each of the TOP most suspicious, and any tied
with the last of them, leaving out locations that score 0 or already have
one.  Each, named :LOCATION-n after its location's number, says the defect
is at its location, and predicts that a trial that doesn't reach it
passes.  Test it with TEST-HYPOTHESIS inside the same INSTRUMENTING form.
Returns the new hypotheses, most suspicious first."
  (check-argument 'hypothesize-locations 'diagnosis d 'diagnosis "a diagnosis")
  (check-argument 'hypothesize-locations :top top '(integer 1) "a positive integer")
  (let* ((ranking (rank-locations d :formula formula :stars stars))
         (positive (remove-if (lambda (e) (let ((s (getf e :score))) (and (realp s) (zerop s)))) ranking))
         (cutoff (and positive (nth (min top (length positive)) (cons nil positive))))
         (chosen (loop for e in positive
                       for i from 1
                       while (or (<= i top) (equal (getf e :score) (getf cutoff :score)))
                       collect e)))
    (loop for e in chosen
          for l = (getf e :location)
          for name = (alexandria:make-keyword (format nil "LOCATION-~D" (%location-number l)))
          unless (find-hypothesis d name nil)
            collect (let ((where (location-description l)))
                      (hypothesize d name
                                   (format nil "the defect is at ~A (~A ~A, rank ~D of ~D)"
                                           where (formula-name formula) (score-text (getf e :score))
                                           (getf e :rank) (length ranking))
                                   :predicts (coverage-rule l (format nil "a trial that doesn't reach ~A passes" where)))))))

(defun score-text (score)
  (cond ((eq score :infinity) "infinite")
        ((integerp score) (format nil "~D" score))
        ((rationalp score) (format nil "~,3F" (coerce score 'double-float)))
        ((floatp score) (format nil "~,3F" score))
        (t (safe-print score))))
