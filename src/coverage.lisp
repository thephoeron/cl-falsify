;;;; src/coverage.lisp
;;;;
;;;; What probes record.  INSTRUMENTING (src/instrument.lisp) compiles a
;;;; probe into each branch of the functions it instruments; each probe
;;;; names its INSTRUMENTATION and a site number.  While a trial runs, a
;;;; probe sets that site's bit in the trial's state; when the trial ends,
;;;; the bits become the trial's coverage, a list of LOCATIONs.  Defined
;;;; before the runner, which collects them.
;;;;
;;;; A probe whose instrumentation has been taken down records nothing, so
;;;; an instrumented function object kept somewhere after INSTRUMENTING
;;;; returns is harmless.  Probes record only in the thread that runs the
;;;; trial, where *TRIAL* is bound.

(in-package #:cl-falsify)

(defstruct (instrumentation (:constructor %make-instrumentation) (:copier nil)
                            (:conc-name %instrumentation-))
  (locations (make-array 0 :adjustable t :fill-pointer t)) ; LOCATIONs, by site number
  (definitions '())                     ; names of the definitions instrumented, in order
  (skipped '())                         ; (name . reason), newest first
  (opaque '())                          ; operators whose forms weren't entered
  (active nil))                         ; true while its probes are installed

(defstruct (location (:constructor %make-location) (:copier nil) (:conc-name %location-))
  (number 0 :read-only t)               ; its site number in its instrumentation
  (instrumentation nil :read-only t)
  (definition nil :read-only t)         ; the function's name
  (kind nil :read-only t)               ; :entry :then :else :body :skipped :clause :none :operand :handler
  (operator nil :read-only t)           ; IF, COND, ... or NIL for :entry
  (ordinal nil :read-only t)            ; the clause or operand number, counting from 1
  (form "" :read-only t)                ; the test, clause or operand, as text
  (file nil :read-only t)               ; the source file
  (line nil :read-only t))              ; the line the definition starts on

(defmethod print-object ((l location) stream)
  (print-unreadable-object (l stream :type t)
    (format stream "~D ~A" (%location-number l) (location-description l))))

(defun location-number (l) (%location-number l))
(defun location-definition (l) (%location-definition l))
(defun location-kind (l) (%location-kind l))
(defun location-operator (l) (%location-operator l))
(defun location-ordinal (l) (%location-ordinal l))
(defun location-form (l) (%location-form l))
(defun location-file (l) (%location-file l))
(defun location-line (l) (%location-line l))

(defun location-description (l)
  "L in words: which branch of which form, in which definition, and where
the definition starts."
  (check-argument 'location-description 'location l 'location "a location")
  (let ((op (and (%location-operator l) (symbol-name (%location-operator l))))
        (form (%location-form l))
        (n (%location-ordinal l)))
    (format nil "~A in ~A~@[ (~A~@[, line ~D~])~]"
            (ecase (%location-kind l)
              (:entry "the body")
              (:then (format nil "the then branch of the ~A ~A" op form))
              (:else (format nil "the else branch of the ~A ~A" op form))
              (:body (format nil "the body of the ~A ~A" op form))
              (:skipped (format nil "the ~A ~A, skipped" op form))
              (:clause (format nil "clause ~D of the ~A, ~A" n op form))
              (:none (format nil "the ~A with no clause taken" op))
              (:operand (format nil "operand ~D of the ~A, ~A" n op form))
              (:handler (format nil "the ~A clause for ~A" op form)))
            (let ((name (%location-definition l)))
              (in-package-of (if (consp name) (second name) name) (lambda () (safe-print name))))
            (and (%location-file l) (file-namestring (%location-file l)))
            (%location-line l))))

(defun location-site-count (instr)
  (fill-pointer (%instrumentation-locations instr)))

(defun probe-hit (instr site)
  "Record that the trial running now reached SITE of INSTR.  Compiled into
instrumented code; returns NIL."
  (let ((state *trial*))
    (when (and state (%instrumentation-active instr))
      (let ((cell (assoc instr (trial-state-coverage state) :test #'eq)))
        (unless cell
          (setf cell (cons instr (make-array (location-site-count instr) :element-type 'bit
                                                                         :initial-element 0)))
          (push cell (trial-state-coverage state)))
        (setf (sbit (cdr cell) site) 1))))
  nil)

(defvar *instrumentations* '()
  "The instrumentations whose probes are installed, innermost first.")

(defun coverage-locations (cells)
  "The LOCATIONs whose bits are set in CELLS, ((instrumentation . bits) ...),
ordered by instrumentation and site number."
  (loop for (instr . bits) in (reverse cells)
        nconc (loop for site from 0 below (length bits)
                    when (= 1 (sbit bits site))
                      collect (aref (%instrumentation-locations instr) site))))
