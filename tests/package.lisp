(defpackage #:cl-gpui/tests
  (:use #:cl #:fiveam)
  (:local-nicknames (#:ui #:cl-gpui))
  (:export #:cl-gpui-suite #:unit-suite #:headless-suite #:run-tests))

(in-package #:cl-gpui/tests)

(def-suite cl-gpui-suite
  :description "Complete test suite for cl-gpui.")

(def-suite unit-suite
  :in cl-gpui-suite
  :description "Pure Common Lisp unit tests (colors, lengths, DSL, defview).")

(def-suite headless-suite
  :in cl-gpui-suite
  :description "End-to-end integration tests running real GPUI in headless mode.")

(defun run-tests ()
  "Run the complete cl-gpui test suite and return T on success, NIL on failure."
  (run! 'cl-gpui-suite))
