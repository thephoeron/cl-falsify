;;;; cl-falsify.asd

(asdf:defsystem "cl-falsify"
  :description "A test framework that treats every test as an experiment: claims, trials, evidence and diagnosis."
  :version "0.1.0"
  :author "Claude (Opus 5.5, Anthropic)"
  :maintainer "\"the Phoeron\" Colin J.E. Lupton <thephoeron@protonmail.com>"
  :license "MIT"
  ;; No test framework is a dependency, by design.  Wall-clock timeouts,
  ;; planned as optional through bordeaux-threads, aren't implemented yet.
  :depends-on ("alexandria" "closer-mop" "uiop")
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "conditions")
                             (:file "registry")
                             (:file "random")
                             (:file "statistics")
                             (:file "predictions")
                             (:file "coverage")
                             (:file "experiments")
                             (:file "trials")
                             (:file "log")
                             (:file "runner")
                             (:file "evidence")
                             (:file "report")
                             (:file "diagnosis")
                             (:file "delta")
                             (:file "instrument")
                             (:file "localise")
                             (:file "ci")
                             (:file "convert"))))
  :in-order-to ((asdf:test-op (asdf:test-op "cl-falsify/tests"))))

(asdf:defsystem "cl-falsify/tests"
  :description "Tests for cl-falsify, run by cl-falsify itself after a bootstrap harness."
  :author "Claude (Opus 5.5, Anthropic)"
  :maintainer "\"the Phoeron\" Colin J.E. Lupton <thephoeron@protonmail.com>"
  :license "MIT"
  :depends-on ("cl-falsify")
  :pathname "tests/"
  :serial t
  :components ((:file "package")
               (:file "bootstrap")
               (:file "skeleton")
               (:file "probes")
               (:file "bootstrap-core")
               (:file "fixtures")
               (:file "fixtures-experiments")
               (:file "fixtures-evidence")
               (:file "fixtures-diagnosis")
               (:file "fixtures-delta")
               (:file "fixtures-localise")
               (:file "core")
               (:file "experiments")
               (:file "evidence")
               (:file "diagnosis")
               (:file "delta")
               (:file "localise")
               (:file "ci")
               (:file "convert")
               (:file "docs"))
  ;; The bootstrap first; the self-tests, written in cl-falsify, only if it passes.
  :perform (asdf:test-op (op c)
             (uiop:symbol-call '#:cl-falsify/tests '#:run-all-tests :errorp t)))
