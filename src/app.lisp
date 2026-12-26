(in-package #:cl-gpui)

;;; ---------------------------------------------------------------------------
;;; Runtime State & Error Boundary Policy
;;; ---------------------------------------------------------------------------

(defvar *running-p* nil
  "Non-NIL while a GPUI application loop is active.")

(defvar *callback-error-policy* :render-error-view
  "How to handle unhandled CL conditions signaled inside C-invoked callbacks:
  :RENDER-ERROR-VIEW — log error and render a fallback red error banner (default).
  :WARN              — log warning and return a safe default.
  :RECORD            — record in *LAST-CALLBACK-ERROR* silently (useful in tests).")

(defvar *last-callback-error* nil
  "Most recent condition caught at a CFFI callback boundary.")

(defvar *on-ready-fn* nil)
(defvar *dispatch-table* (make-hash-table :test 'eql))
(defvar *next-dispatch-id* 0)

(defun running-p ()
  "Return T if the GPUI application loop is currently active."
  (not (null *running-p*)))

(defun load-gpui-library (&optional path)
  "Load the Rust gpui-ffi shared library."
  (cl-gpui.ffi:load-gpui-library path))

(defun gpui-version ()
  "Return the version string of the loaded libgpui_ffi library."
  (load-gpui-library)
  (cl-gpui.ffi:%gpui-version))

(defun %record-callback-error (where condition)
  (setf *last-callback-error* condition)
  (unless (eq *callback-error-policy* :record)
    (format *error-output* "~&[cl-gpui] Unhandled error in ~A: ~A~%" where condition)
    (finish-output *error-output*)))

(defun %make-error-fallback-node (condition)
  (div (:size :full
        :flex :col
        :gap 8
        :p 20
        :bg #x450a0a
        :color #xfef2f2)
    (div (:text-size :lg :font-weight :bold)
      "cl-gpui render error (fix in REPL and call gpui:refresh-all)")
    (div (:text-size :sm :color #xfecaca)
      (princ-to-string condition))))

;;; ---------------------------------------------------------------------------
;;; CFFI Callback Trampolines
;;; ---------------------------------------------------------------------------

(cffi:defcallback %render-trampoline :pointer ((view-id :uint64) (window-id :uint64))
  (declare (ignore window-id))
  (handler-case
      (let ((view (find-view view-id)))
        (if (null view)
            (cffi:null-pointer)
            (progn
              (%clear-view-callbacks view)
              (let ((tree (render view)))
                (%lower-node tree (lambda (fn) (%register-view-callback view fn)))))))
    (error (c)
      (%record-callback-error 'render c)
      (if (eq *callback-error-policy* :render-error-view)
          (ignore-errors (%lower-node (%make-error-fallback-node c) (constantly 0)))
          (cffi:null-pointer)))))

(cffi:defcallback %event-trampoline :void ((callback-id :uint64)
                                           (view-id :uint64)
                                           (window-id :uint64)
                                           (event-ptr :pointer))
  (declare (ignore view-id window-id))
  (handler-case
      (let ((entry (%lookup-callback callback-id)))
        (when entry
          (let ((fn (cdr entry))
                (ev (%read-ffi-event event-ptr)))
            (funcall fn ev))))
    (error (c)
      (%record-callback-error 'event c))))

(cffi:defcallback %dispatch-trampoline :void ((thunk-id :uint64))
  (handler-case
      (let ((thunk (bt:with-lock-held (*registry-lock*)
                     (prog1 (gethash thunk-id *dispatch-table*)
                       (remhash thunk-id *dispatch-table*)))))
        (when thunk
          (funcall thunk)))
    (error (c)
      (%record-callback-error 'dispatch c))))

(cffi:defcallback %view-drop-trampoline :void ((view-id :uint64))
  (handler-case
      (%unregister-view view-id)
    (error (c)
      (%record-callback-error 'view-drop c))))

(cffi:defcallback %window-close-trampoline :void ((window-id :uint64))
  (handler-case
      (%on-window-closed window-id)
    (error (c)
      (%record-callback-error 'window-close c))))

(cffi:defcallback %ready-trampoline :void ()
  (handler-case
      (when *on-ready-fn*
        (funcall *on-ready-fn*))
    (error (c)
      (%record-callback-error 'on-ready c))))

;;; ---------------------------------------------------------------------------
;;; Public Runtime API
;;; ---------------------------------------------------------------------------

(defun %install-callbacks ()
  (%check-ffi-status
   (cl-gpui.ffi:%gpui-set-callbacks (cffi:callback %render-trampoline)
                                    (cffi:callback %event-trampoline)
                                    (cffi:callback %dispatch-trampoline)
                                    (cffi:callback %view-drop-trampoline)
                                    (cffi:callback %window-close-trampoline))
   'set-callbacks))

(defun %reset-runtime-state ()
  (bt:with-lock-held (*registry-lock*)
    (clrhash *views*)
    (clrhash *callbacks*)
    (clrhash *windows*)
    (clrhash *dispatch-table*)))

(defun dispatch (fn)
  "Schedule zero-argument function FN to execute on the GPUI main UI thread.
Safe to call from background threads such as a SLIME/SLY REPL."
  (check-type fn function)
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let ((id (bt:with-lock-held (*registry-lock*)
              (let ((next (incf *next-dispatch-id*)))
                (setf (gethash next *dispatch-table*) fn)
                next))))
    (%check-ffi-status (cl-gpui.ffi:%gpui-dispatch id) 'dispatch))
  t)

(defun quit ()
  "Gracefully shut down the running GPUI application loop."
  (when (running-p)
    (%check-ffi-status (cl-gpui.ffi:%gpui-app-quit) 'quit))
  t)

(defun run (on-ready &key (headless nil))
  "Start the GPUI application event loop and invoke ON-READY once initialized.
Blocks the calling thread until QUIT is called or the platform exits.
Pass :HEADLESS T to run without a display server or GPU (for tests and CI)."
  (check-type on-ready function)
  (load-gpui-library)
  (%install-callbacks)
  (let ((*on-ready-fn* on-ready))
    (setf *last-callback-error* nil
          *running-p* t)
    (unwind-protect
         (%check-ffi-status
          (cl-gpui.ffi:%gpui-app-run (not (null headless))
                                     (cffi:callback %ready-trampoline))
          'app-run)
      (setf *running-p* nil)
      (%reset-runtime-state)))
  t)

(defun run-headless (on-ready)
  "Start GPUI in headless mode (no display server or GPU required) and invoke ON-READY."
  (run on-ready :headless t))
