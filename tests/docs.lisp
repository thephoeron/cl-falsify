;;;; tests/docs.lisp
;;;;
;;;; The documentation can't fall behind the API: every external symbol of
;;;; the CL-FALSIFY package has an entry in docs/, and every entry has an
;;;; example.
;;;;
;;;; An entry is a "## " or "### " heading whose section holds a "**Kind:**"
;;;; line; its heading names its symbols, separated by commas.  A section
;;;; runs to the next heading of either level.  A condition's readers, named
;;;; CONDITION-SLOT, may instead appear in backquotes in its "## " entry, and
;;;; a "### " entry may rely on an example in the "## " entry it sits under.
;;;; (Whether each example gives what the page shows was checked when the
;;;; docs were written, by running every page's examples in order; that needs
;;;; a fresh image per page, so it isn't a self-test.)

(in-package #:cl-falsify/tests)

(falsify:defsuite docs-tests :parent self-tests)

(defun docs-directory ()
  (asdf:system-relative-pathname "cl-falsify" "docs/"))

(defun heading-level (line)
  (cond ((and (>= (length line) 4) (string= "### " line :end2 4)) 3)
        ((and (>= (length line) 3) (string= "## " line :end2 3)) 2)))

(defun heading-names (line)
  "The symbol names a heading lists, upcased: backslashes dropped, each
comma-separated item's first word."
  (let ((text (remove #\\ (subseq line (if (= (heading-level line) 3) 4 3)))))
    (loop for item in (uiop:split-string text :separator ",")
          for word = (first (uiop:split-string (string-trim " `" item) :separator " "))
          when (plusp (length word)) collect (string-upcase (string-trim "`" word)))))

(defun backquoted-names (text)
  (let ((names '()) (start 0))
    (loop for open = (position #\` text :start start)
          while open
          do (let ((close (position #\` text :start (1+ open))))
               (unless close (return))
               (push (string-upcase (subseq text (1+ open) close)) names)
               (setf start (1+ close))))
    names))

(defun docs-sections (path)
  "Each heading of the page at PATH as (level names text parent-text), where
TEXT runs to the next heading and PARENT-TEXT is the enclosing \"## \"
section's text up to its first \"### \" heading."
  ;; A Return ending a line is dropped, so a page checked out with CR LF
  ;; line ends reads as one with LF.
  (let ((lines (mapcar (lambda (line) (string-right-trim '(#\Return) line))
                       (uiop:split-string (uiop:read-file-string path :external-format uiop:*utf-8-external-format*)
                                          :separator '(#\Newline))))
        (sections '())
        (current nil)
        (parent-text ""))
    (flet ((finish ()
             (when current
               (destructuring-bind (level names body) current
                 (let ((text (format nil "~{~A~%~}" (reverse body))))
                   (when (= level 2) (setf parent-text text))
                   (push (list level names text (if (= level 3) parent-text "")) sections))))))
      (dolist (line lines)
        (let ((level (heading-level line)))
          (if level
              (progn (finish) (setf current (list level (heading-names line) '())))
              (when current (push line (third current))))))
      (finish))
    (nreverse sections)))

(defun docs-coverage ()
  "Two lists of exported symbol names: those without an entry, and those
whose entry has no example."
  (let ((entries (make-hash-table :test 'equal))) ; name -> has-example
    (dolist (path (uiop:directory-files (docs-directory) "*.md"))
      (dolist (section (docs-sections path))
        (destructuring-bind (level names text parent-text) section
          (when (search "**Kind:**" text)
            (let ((example (or (search "```lisp" text)
                               (and (= level 3) (search "**Kind:**" parent-text) (search "```lisp" parent-text)))))
              (dolist (name names)
                (setf (gethash name entries) (or (gethash name entries) (and example t))))
              ;; A condition's readers, in its own entry.
              (when (= level 2)
                (dolist (name (backquoted-names text))
                  (when (and (> (length name) (1+ (length (first names))))
                             (string= (concatenate 'string (first names) "-") name
                                      :end2 (1+ (length (first names)))))
                    (setf (gethash name entries) (or (gethash name entries) (and example t)))))))))))
    (let ((missing '()) (no-example '()))
      (do-external-symbols (s '#:cl-falsify)
        (multiple-value-bind (example found) (gethash (symbol-name s) entries)
          (cond ((not found) (push (symbol-name s) missing))
                ((not example) (push (symbol-name s) no-example)))))
      (values (sort missing #'string<) (sort no-example #'string<)))))

(falsify:deftest docs-cover-exports (:suite docs-tests :claim "every exported symbol has a docs entry with an example")
  ;; Not PROBE-FILE, which CLISP refuses for a directory.
  (unless (uiop:directory-exists-p (docs-directory))
    (falsify:skip-test "docs/ isn't next to the system"))
  (multiple-value-bind (missing no-example) (docs-coverage)
    (falsify:expect-equal '() missing :description "exported symbols without an entry")
    (falsify:expect-equal '() no-example :description "entries without an example")))

(falsify:deftest docs-coverage-catches (:suite docs-tests :claim "the check finds a missing entry and a missing example")
  ;; The parser on a page written here, so the check itself can fail.
  (let ((path (merge-pathnames (format nil "cl-falsify-docs-~D.md" (random 1000000000)) (uiop:temporary-directory))))
    (unwind-protect
         (progn
           (with-open-file (s path :direction :output :if-exists :supersede :element-type 'character :external-format uiop:*utf-8-external-format*)
             (format s "# Page~%~%## some-condition~%~%**Kind:** condition type.~%~%Readers: `some-condition-slot`.~%~%```lisp~%(x)~%```~%~%### alpha, \\*beta\\*~%~%**Kind:** functions.~%~%### gamma~%~%See elsewhere.~%"))
           (let ((sections (docs-sections path)))
             (falsify:expect-equal '((2 ("SOME-CONDITION")) (3 ("ALPHA" "*BETA*")) (3 ("GAMMA")))
                                   (mapcar (lambda (s) (list (first s) (second s))) sections)
                                   :description "headings and their names")
             (falsify:expect (search "```lisp" (fourth (second sections)))
                             "a ### entry sees its ## entry's example")
             (falsify:expect (not (search "**Kind:**" (third (third sections))))
                             "a pointer without **Kind:** isn't an entry")
             (falsify:expect (member "SOME-CONDITION-SLOT" (backquoted-names (third (first sections))) :test #'string=)
                             "a reader named in backquotes")))
      (delete-file path))))
