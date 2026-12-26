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
  "Run the cl-gpui test suite and return T on success, NIL on failure.
On Windows, GPUI 0.3 does not support opening headless windows, so run-tests
verifies all unit tests plus native DLL loading and the ABI handshake."
  #+(or win32 windows)
  (progn
    (format t "~&[cl-gpui/tests] Windows detected: running unit-suite and native DLL/ABI verification (GPUI 0.3 headless windows are Linux/macOS only).~%")
    (and (run! 'unit-suite)
         (run! 'library-loads-and-reports-version)))
  #-(or win32 windows)
  (run! 'cl-gpui-suite))
