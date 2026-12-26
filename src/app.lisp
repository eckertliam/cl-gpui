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

(defvar *timer-table* (make-hash-table :test 'eql))
(defvar *next-timer-id* 0)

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
  (handler-case
      (let ((view (find-view view-id)))
        (if (null view)
            (cffi:null-pointer)
            (progn
              (%clear-view-callbacks view)
              (let ((tree (render view)))
                (%lower-node tree
                             (lambda (fn) (%register-view-callback view fn))
                             :window-id window-id
                             :register-list-callback (lambda (fn) (%register-list-callback view fn)))))))
    (error (c)
      (%record-callback-error 'render c)
      (if (eq *callback-error-policy* :render-error-view)
          (ignore-errors (%lower-node (%make-error-fallback-node c) (constantly 0)))
          (cffi:null-pointer)))))

(cffi:defcallback %event-trampoline :uint32 ((callback-id :uint64)
                                             (view-id :uint64)
                                             (window-id :uint64)
                                             (event-ptr :pointer))
  (declare (ignore view-id window-id))
  (handler-case
      (let ((entry (%lookup-callback callback-id)))
        (if (null entry)
            0
            (let* ((fn (cdr entry))
                   (ev (%read-ffi-event event-ptr))
                   (*current-event-actions* (list 0)))
              (let ((ret (funcall fn ev)))
                (case ret
                  (:stop (stop-propagation))
                  (:prevent-default (prevent-default)))
                (car *current-event-actions*)))))
    (error (c)
      (%record-callback-error 'event c)
      0)))

(cffi:defcallback %list-item-trampoline :pointer ((callback-id :uint64)
                                                  (view-id :uint64)
                                                  (window-id :uint64)
                                                  (index :size))
  (declare (ignore view-id))
  (handler-case
      (let ((entry (%lookup-list-callback callback-id)))
        (if (null entry)
            (cffi:null-pointer)
            (let* ((view (car entry))
                   (fn (cdr entry))
                   (item-node (funcall fn index)))
              (%lower-node item-node
                           (lambda (cb) (%register-view-callback view cb))
                           :window-id window-id
                           :register-list-callback (lambda (cb) (%register-list-callback view cb))))))
    (error (c)
      (%record-callback-error 'list-item c)
      (cffi:null-pointer))))

(cffi:defcallback %timer-trampoline :void ((timer-id :uint64))
  (handler-case
      (let ((entry (bt:with-lock-held (*registry-lock*)
                     (let ((e (gethash timer-id *timer-table*)))
                       (when (and e (not (cdr e)))
                         (remhash timer-id *timer-table*))
                       e))))
        (when entry
          (funcall (car entry))))
    (error (c)
      (%record-callback-error 'timer c))))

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
;;; Public Runtime, Clipboard, Timer & REPL API
;;; ---------------------------------------------------------------------------

(defun %install-callbacks ()
  (%check-ffi-status
   (cl-gpui.ffi:%gpui-set-callbacks (cffi:callback %render-trampoline)
                                    (cffi:callback %event-trampoline)
                                    (cffi:callback %dispatch-trampoline)
                                    (cffi:callback %view-drop-trampoline)
                                    (cffi:callback %window-close-trampoline))
   'set-callbacks)
  (%check-ffi-status
   (cl-gpui.ffi:%gpui-set-extra-callbacks (cffi:callback %list-item-trampoline)
                                          (cffi:callback %timer-trampoline))
   'set-extra-callbacks))

(defun %reset-runtime-state ()
  (bt:with-lock-held (*registry-lock*)
    (clrhash *views*)
    (clrhash *callbacks*)
    (clrhash *list-callbacks*)
    (clrhash *windows*)
    (clrhash *dispatch-table*)
    (clrhash *timer-table*)))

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

(defun %start-timer (delay-ms fn repeating)
  (check-type fn function)
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let ((id (bt:with-lock-held (*registry-lock*)
              (let ((next (incf *next-timer-id*)))
                (setf (gethash next *timer-table*) (cons fn repeating))
                next))))
    (%check-ffi-status (cl-gpui.ffi:%gpui-timer-start id (max 1 (round delay-ms)) repeating)
                       'timer-start)
    id))

(defun after (delay-ms fn)
  "Invoke zero-argument FN once on the GPUI UI thread after DELAY-MS milliseconds.
Returns a timer ID that can be passed to CANCEL-TIMER."
  (%start-timer delay-ms fn nil))

(defun every (interval-ms fn)
  "Invoke zero-argument FN repeatedly on the GPUI UI thread every INTERVAL-MS milliseconds.
Returns a timer ID that can be passed to CANCEL-TIMER."
  (%start-timer interval-ms fn t))

(defun cancel-timer (timer-id)
  "Cancel a timer previously scheduled with AFTER or EVERY."
  (bt:with-lock-held (*registry-lock*)
    (remhash timer-id *timer-table*))
  (when (running-p)
    (%check-ffi-status (cl-gpui.ffi:%gpui-timer-cancel timer-id) 'cancel-timer))
  t)

(defun %read-owned-c-string (ptr)
  (unless (cffi:null-pointer-p ptr)
    (unwind-protect
         (cffi:foreign-string-to-lisp ptr :encoding :utf-8)
      (cl-gpui.ffi:%gpui-string-free ptr))))

(defun clipboard-read ()
  "Read plain text from the OS clipboard, or return NIL if empty/unavailable."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%read-owned-c-string (cl-gpui.ffi:%gpui-clipboard-read)))

(defun clipboard-write (text)
  "Write TEXT to the OS clipboard."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-clipboard-write (princ-to-string text)) 'clipboard-write)
  text)

(defun primary-selection-read ()
  "Read plain text from the X11/Wayland primary selection, or return NIL."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%read-owned-c-string (cl-gpui.ffi:%gpui-primary-read)))

(defun primary-selection-write (text)
  "Write TEXT to the X11/Wayland primary selection."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-primary-write (princ-to-string text))
                     'primary-selection-write)
  text)

(defun open-url (url)
  "Ask the operating system to open URL in the default browser/application."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-open-url (princ-to-string url)) 'open-url)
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

(defun start-in-background (on-ready &key (headless nil))
  "Launch GPUI on a dedicated background thread (useful from SLIME/SLY on Linux).
Note: On macOS, AppKit requires GPUI to run on the OS main thread (thread 0);
use `trivial-main-thread:call-in-main-thread` with `ui:run` on macOS."
  (bt:make-thread (lambda () (run on-ready :headless headless))
                  :name "cl-gpui-event-loop"))
