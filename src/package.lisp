;;;; src/package.lisp

(defpackage #:cl-falsify
  (:nicknames #:falsify)
  (:use #:cl)
  (:documentation "A test framework that treats every test as an experiment.

A test states a CLAIM.  Each run of it is a TRIAL: an attempt to falsify
the claim, recorded as an OBSERVATION with its factors, seed and timing.
A VERDICT comes from the evidence of the trials: FALSIFIED (failed
reproducibly), CORROBORATED (no failure in N trials, with an upper bound
on the failure rate, never \"proven\"), FLAKY or INCONCLUSIVE.  A failure
starts a DIAGNOSIS: hypotheses, the predictions they make, the experiments
that test them, and the conclusions drawn, following the scientific method
for debugging set out in Andreas Zeller's The Debugging Book.

Experiments vary FACTORS over designed levels, an idea taken from CLIP
(UMass EKSL, 1994), whose code is not used.  Delta debugging and
statistical fault localisation run as experiments inside a diagnosis.")
  ;; Exports are added step by step, as each part is implemented.
  (:export
   ;; Conditions
   #:falsify-condition
   #:falsify-error
   #:invalid-argument #:invalid-argument-operator #:invalid-argument-name
   #:invalid-argument-value #:invalid-argument-expected
   #:falsify-warning
   #:falsify-internal-error #:falsify-internal-error-invariant
   #:falsify-internal-error-details
   #:definition-during-run #:definition-during-run-kind #:definition-during-run-name
   #:suite-changed #:suite-changed-name #:suite-changed-old #:suite-changed-new
   ;; Suites, tests and fixtures
   #:defsuite #:find-suite #:remove-suite #:list-suites
   #:suite #:suite-name #:suite-parent #:suite-documentation #:suite-fixtures
   #:deftest #:find-test #:remove-test #:list-tests
   #:test #:test-name #:test-suite #:test-claim #:test-tags #:test-skip #:test-pending
   #:test-fixtures #:test-trials #:test-experiment-p #:test-evidence
   #:deffixture
   ;; Seeds and generators
   #:prng #:make-prng #:prng-next #:prng-below #:prng-float
   #:generator #:make-generator #:draw
   #:integers #:floats #:booleans #:one-of #:list-of #:string-of
   ;; Factors, events and experiments
   #:with-factors #:observe #:defexperiment #:factor-value
   #:trial #:trial-index #:trial-seed #:trial-status #:trial-predictions
   #:trial-condition #:trial-phase #:trial-elapsed #:trial-factors #:trial-events
   #:trial-restored-p #:trial-instrumented-p #:trial-coverage
   #:replay-trial #:skip-trial
   ;; Statistics
   #:*confidence* #:normal-quantile #:wilson-interval #:binomial-upper-bound #:trials-needed
   #:fisher-exact-test #:permutation-test #:bootstrap-interval #:holm-adjust
   #:computation-limit-exceeded #:computation-limit-exceeded-operator
   #:computation-limit-exceeded-limit
   ;; Evidence and verdicts
   #:evidence #:evidence-verdict #:evidence-confidence #:evidence-trials #:evidence-failures
   #:evidence-failure-rate #:evidence-failure-rate-interval #:evidence-upper-bound
   #:evidence-max-failure-rate #:evidence-trials-needed #:evidence-replay
   #:evidence-points #:evidence-factor-effects
   #:result-evidence #:result-verdict #:report-verdict-counts #:report-verdict-results
   ;; The diagnosis log
   #:diagnosis #:make-diagnosis #:with-diagnosis #:last-failure
   #:diagnosis-test #:diagnosis-seed #:diagnosis-observations #:diagnosis-hypotheses
   #:find-hypothesis #:diagnosis-conclusion
   #:hypothesize #:fails-when #:failure-rule #:failure-rule-form #:note
   #:hypothesis #:hypothesis-name #:hypothesis-statement #:hypothesis-prediction
   #:hypothesis-prediction-form #:hypothesis-refines #:hypothesis-consistency
   #:hypothesis-status #:hypothesis-experiments
   #:test-hypothesis #:vary #:at-points #:more-trials
   #:diagnosis-experiment #:diagnosis-experiment-number #:diagnosis-experiment-hypothesis
   #:diagnosis-experiment-description #:diagnosis-experiment-trials
   #:diagnosis-experiment-matches #:diagnosis-experiment-mismatches
   #:diagnosis-experiment-conclusion #:diagnosis-experiment-bound
   #:diagnosis-experiment-counterexample
   #:print-diagnosis #:diagnosis-sexp #:save-diagnosis #:load-diagnosis #:replay-diagnosis
   ;; Delta debugging
   #:ddmin #:dd #:ddmax #:hdd #:failure-oracle #:reduce-trial
   #:reduction-error #:reduction-error-operator #:reduction-error-input #:reduction-error-reason
   ;; Instrumentation and fault localisation
   #:instrumenting #:call-with-instrumentation #:current-instrumentation
   #:define-evaluated-positions #:evaluated-positions
   #:instrumentation #:instrumentation-locations #:instrumentation-definitions
   #:instrumentation-skipped #:instrumentation-opaque-operators
   #:instrumentation-error #:instrumentation-error-source #:instrumentation-error-definition
   #:instrumentation-error-reason
   #:location #:location-number #:location-definition #:location-kind #:location-operator
   #:location-ordinal #:location-form #:location-file #:location-line #:location-description
   #:location-instrumentation
   #:suspiciousness #:rank-locations #:hypothesize-locations
   ;; ASDF and CI
   #:test-system #:*thresholds* #:check-thresholds
   #:thresholds-exceeded #:thresholds-exceeded-report #:thresholds-exceeded-violations
   #:write-report-file #:read-report-file
   ;; Converting other frameworks' tests
   #:convert-file
   ;; Predictions
   #:expect #:expect-equal #:expect-values #:expect-signals #:expect-no-signal
   #:prediction #:prediction-kind #:prediction-form #:prediction-passed-p
   #:prediction-expected #:prediction-actual #:prediction-description
   ;; Running, restarts and results
   #:run #:retry-trial #:skip-test #:abort-run
   #:*retry-limit* #:retry-limit-reached #:retry-limit-reached-name #:retry-limit-reached-limit
   #:result #:result-name #:result-suite #:result-claim #:result-status
   #:result-predictions #:result-failed-predictions #:result-condition #:result-phase
   #:result-elapsed #:result-reason #:result-seed #:result-trials #:result-trial-count
   #:report #:report-designator #:report-seed #:report-trial-count
   #:report-results #:report-complete-p #:report-elapsed
   #:report-implementation #:report-counts #:report-status-results #:report-passed-p
   #:*last-report* #:last-report
   ;; Reports
   #:print-report #:report-sexp))
