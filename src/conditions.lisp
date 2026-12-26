(in-package #:cl-gpui)

(define-condition gpui-error (error)
  ((message :initarg :message
            :initform "Unknown GPUI error"
            :reader gpui-error-message))
  (:report (lambda (condition stream)
             (format stream "GPUI error: ~A" (gpui-error-message condition))))
  (:documentation "Base condition for all errors signaled by cl-gpui."))

(define-condition gpui-ffi-error (gpui-error)
  ((operation :initarg :operation
              :initform nil
              :reader gpui-ffi-error-operation))
  (:report (lambda (condition stream)
             (format stream "GPUI FFI error~@[ in ~A~]: ~A"
                     (gpui-ffi-error-operation condition)
                     (gpui-error-message condition))))
  (:documentation "Signaled when a call into libgpui_ffi fails."))

(define-condition gpui-library-not-found (gpui-error)
  ((searched-paths :initarg :searched-paths
                   :initform nil
                   :reader gpui-library-searched-paths)
   (cause :initarg :cause
          :initform nil
          :reader gpui-library-load-cause))
  (:report (lambda (condition stream)
             (format stream
                     "Could not locate or load libgpui_ffi shared library.~%Searched: ~{~A~^, ~}~%~@[Underlying error: ~A~%~]Build it with `make build-rust` (or `cargo build` inside `rust/`), run `script/fetch-prebuilt.sh`, or set CL_GPUI_LIB_PATH."
                     (gpui-library-searched-paths condition)
                     (gpui-library-load-cause condition))))
  (:documentation "Signaled when libgpui_ffi cannot be located or loaded."))

(define-condition gpui-abi-mismatch (gpui-error)
  ((expected :initarg :expected :reader gpui-abi-expected)
   (actual :initarg :actual :reader gpui-abi-actual))
  (:report (lambda (condition stream)
             (format stream
                     "libgpui_ffi ABI version mismatch: cl-gpui expects ABI ~D, but loaded library reports ABI ~D.~%Rebuild `rust/` with `make build-rust` or fetch matching prebuilt binaries."
                     (gpui-abi-expected condition)
                     (gpui-abi-actual condition))))
  (:documentation "Signaled when the loaded libgpui_ffi binary ABI does not match cl-gpui."))

(define-condition gpui-not-running-error (gpui-error)
  ()
  (:default-initargs :message "GPUI application is not currently running.")
  (:documentation "Signaled when an operation requires an active GPUI application loop."))

(defun %check-ffi-status (status operation)
  (unless (zerop status)
    (let ((err (cl-gpui.ffi:%gpui-last-error)))
      (error 'gpui-ffi-error
             :operation operation
             :message (or err (format nil "returned status ~D" status)))))
  status)
