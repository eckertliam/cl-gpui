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
(defvar *menu-actions* (make-hash-table :test 'eql))
(defvar *next-dispatch-id* 0)

(defvar *timer-table* (make-hash-table :test 'eql))
(defvar *next-timer-id* 0)

(defvar *dialog-table* (make-hash-table :test 'eql))
(defvar *next-dialog-id* 0)

(defun running-p ()
  "Return T if the GPUI application loop is currently active."
  (not (null *running-p*)))

(defun load-gpui-library (&optional path)
  "Load the Rust gpui-ffi shared library and verify its ABI version."
  (cl-gpui.ffi:load-gpui-library path))

(defun gpui-version ()
  "Return the version string of the loaded libgpui_ffi library."
  (load-gpui-library)
  (cl-gpui.ffi:%gpui-version))

(defun gpui-abi-version ()
  "Return the integer C-ABI version reported by the loaded libgpui_ffi library."
  (load-gpui-library)
  (cl-gpui.ffi:%gpui-abi-version))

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

(cffi:defcallback %list-range-begin-trampoline :void ((callback-id :uint64))
  (handler-case
      (%clear-list-row-callbacks callback-id)
    (error (c)
      (%record-callback-error 'list-range-begin c))))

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
                           (lambda (cb) (%register-list-row-callback callback-id view cb))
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

(cffi:defcallback %dialog-trampoline :void ((request-id :uint64)
                                            (status :int32)
                                            (choice-index :int64)
                                            (payload-ptr :pointer))
  (handler-case
      (let ((handler (bt:with-lock-held (*registry-lock*)
                       (prog1 (gethash request-id *dialog-table*)
                         (remhash request-id *dialog-table*))))
            (payload (unless (cffi:null-pointer-p payload-ptr)
                       (cffi:foreign-string-to-lisp payload-ptr :encoding :utf-8))))
        (when handler
          (funcall handler status choice-index payload)))
    (error (c)
      (%record-callback-error 'dialog c))))

(cffi:defcallback %dispatch-trampoline :void ((thunk-id :uint64))
  (handler-case
      (let ((thunk (bt:with-lock-held (*registry-lock*)
                     (multiple-value-bind (fn found-p)
                         (gethash thunk-id *dispatch-table*)
                       (if found-p
                           (progn
                             (remhash thunk-id *dispatch-table*)
                             fn)
                           (gethash thunk-id *menu-actions*))))))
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
;;; Public Runtime, Fonts, Menus, Dialogs, Clipboard, Timer & REPL API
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
                                          (cffi:callback %list-range-begin-trampoline)
                                          (cffi:callback %timer-trampoline)
                                          (cffi:callback %dialog-trampoline))
   'set-extra-callbacks))

(defun %reset-runtime-state ()
  (bt:with-lock-held (*registry-lock*)
    (clrhash *views*)
    (clrhash *callbacks*)
    (clrhash *list-callbacks*)
    (clrhash *list-row-callbacks*)
    (clrhash *windows*)
    (clrhash *dispatch-table*)
    (clrhash *menu-actions*)
    (clrhash *timer-table*)
    (clrhash *dialog-table*)))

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

;;; Custom fonts

(defun add-font-bytes (octets)
  "Register a TrueType/OpenType font from a sequence/vector of (unsigned-byte 8) OCTETS
into GPUI's TextSystem. Call while GPUI is running (e.g. inside RUN's ready callback)."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let ((len (length octets)))
    (when (zerop len)
      (error 'gpui-error :message "add-font-bytes: empty octet sequence"))
    (cffi:with-foreign-object (buf :uint8 len)
      (etypecase octets
        ((simple-array (unsigned-byte 8) (*))
         (dotimes (i len)
           (setf (cffi:mem-aref buf :uint8 i) (aref octets i))))
        (sequence
         (let ((i 0))
           (map nil (lambda (b)
                      (setf (cffi:mem-aref buf :uint8 i) b)
                      (incf i))
                octets))))
      (%check-ffi-status (cl-gpui.ffi:%gpui-add-font-bytes buf len) 'add-font-bytes)))
  t)

(defun load-font-file (path)
  "Load a TrueType/OpenType font file at PATH (pathname or string) into GPUI's TextSystem."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-load-font-file (namestring path)) 'load-font-file)
  t)

;;; Native application menus

(defstruct (menu-spec (:constructor %make-menu-spec (name items)))
  "A native menu or submenu specification."
  (name "" :type string)
  (items nil :type list))

(defstruct (menu-item-spec (:constructor %make-menu-item-spec))
  "A clickable native menu item specification."
  (name "" :type string)
  (on-action nil)
  (checked nil :type boolean)
  (disabled nil :type boolean))

(defstruct (menu-separator-spec (:constructor %make-menu-separator-spec))
  "A visual separator line inside a native menu.")

(defun menu (name &rest items)
  "Construct a native menu (or submenu) named NAME containing ITEMS.
ITEMS may be MENU-ITEMs, MENU-SEPARATORs, nested MENUs, lists of items, or NIL."
  (let ((acc nil))
    (labels ((walk (x)
               (cond
                 ((null x) nil)
                 ((or (typep x 'menu-item-spec)
                      (typep x 'menu-separator-spec)
                      (typep x 'menu-spec))
                  (push x acc))
                 ((listp x) (dolist (el x) (walk el)))
                 (t (error 'gpui-error
                           :message (format nil "Invalid menu entry: ~S" x))))))
      (dolist (item items) (walk item)))
    (%make-menu-spec (princ-to-string name) (nreverse acc))))

(defun menu-item (name on-action &key checked disabled)
  "Construct a clickable native menu item invoking zero-argument function ON-ACTION."
  (when on-action
    (check-type on-action function))
  (%make-menu-item-spec :name (princ-to-string name)
                        :on-action on-action
                        :checked (not (null checked))
                        :disabled (not (null disabled))))

(defun menu-separator ()
  "Construct a native menu separator."
  (%make-menu-separator-spec))

(defun %lower-menu-spec (spec register-action)
  (check-type spec menu-spec)
  (let ((ptr (cl-gpui.ffi:%gpui-menu-new (menu-spec-name spec)))
        (transferred nil))
    (unwind-protect
         (progn
           (dolist (item (menu-spec-items spec))
             (etypecase item
               (menu-separator-spec
                (cl-gpui.ffi:%gpui-menu-add-separator ptr))
               (menu-item-spec
                (let ((action-id (if (menu-item-spec-on-action item)
                                     (funcall register-action (menu-item-spec-on-action item))
                                     0)))
                  (cl-gpui.ffi:%gpui-menu-add-action ptr
                                                     (menu-item-spec-name item)
                                                     action-id
                                                     (menu-item-spec-checked item)
                                                     (menu-item-spec-disabled item))))
               (menu-spec
                (let ((sub-ptr (%lower-menu-spec item register-action)))
                  (cl-gpui.ffi:%gpui-menu-add-submenu ptr sub-ptr)))))
           (setf transferred t)
           ptr)
      (unless transferred
        (cl-gpui.ffi:%gpui-menu-free ptr)))))

(defun set-menus (&rest menus)
  "Install top-level native application MENUS (constructed via MENU, MENU-ITEM, MENU-SEPARATOR).
Replaces any previously installed menu bar and menu action callbacks."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let* ((flat-menus (loop for m in menus
                           if (listp m) append m
                           else collect m))
         (new-actions (make-hash-table :test 'eql))
         (ptrs nil)
         (transferred nil))
    (flet ((register-action (fn)
             (let ((id (bt:with-lock-held (*registry-lock*)
                         (incf *next-dispatch-id*))))
               (setf (gethash id new-actions) fn)
               id)))
      (unwind-protect
           (progn
             (setf ptrs (mapcar (lambda (m) (%lower-menu-spec m #'register-action))
                                flat-menus))
             (let ((count (length ptrs)))
               (cffi:with-foreign-object (arr :pointer (max 1 count))
                 (loop for p in ptrs
                       for i from 0
                       do (setf (cffi:mem-aref arr :pointer i) p))
                 (bt:with-lock-held (*registry-lock*)
                   (clrhash *menu-actions*)
                   (maphash (lambda (k v) (setf (gethash k *menu-actions*) v))
                            new-actions))
                 (setf transferred t)
                 (%check-ffi-status
                  (cl-gpui.ffi:%gpui-app-set-menus (if (zerop count) (cffi:null-pointer) arr)
                                                   count)
                  'set-menus))))
        (unless transferred
          (dolist (p ptrs)
            (unless (cffi:null-pointer-p p)
              (cl-gpui.ffi:%gpui-menu-free p)))))))
  t)

;;; Native file & alert dialogs

(defun %register-dialog-handler (fn)
  (bt:with-lock-held (*registry-lock*)
    (let ((id (incf *next-dialog-id*)))
      (setf (gethash id *dialog-table*) fn)
      id)))

(defun prompt-open-paths (&key (files t) (directories nil) (multiple nil) prompt on-result)
  "Open a native file/directory picker dialog asynchronously.
ON-RESULT is called on the UI thread with a list of selected path strings, or NIL if cancelled."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (when on-result
    (check-type on-result function))
  (let ((req-id (%register-dialog-handler
                 (lambda (status choice payload)
                   (declare (ignore choice))
                   (when on-result
                     (funcall on-result
                              (when (zerop status)
                                (%split-nonempty-lines payload))))))))
    (if prompt
        (cffi:with-foreign-string (c-prompt (princ-to-string prompt) :encoding :utf-8)
          (%check-ffi-status
           (cl-gpui.ffi:%gpui-prompt-open-paths req-id
                                                (not (null files))
                                                (not (null directories))
                                                (not (null multiple))
                                                c-prompt)
           'prompt-open-paths))
        (%check-ffi-status
         (cl-gpui.ffi:%gpui-prompt-open-paths req-id
                                              (not (null files))
                                              (not (null directories))
                                              (not (null multiple))
                                              (cffi:null-pointer))
         'prompt-open-paths)))
  t)

(defun prompt-save-path (directory &key suggested-name on-result)
  "Open a native save-file dialog rooted at DIRECTORY asynchronously.
ON-RESULT is called on the UI thread with the selected path string, or NIL if cancelled."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (when on-result
    (check-type on-result function))
  (let ((req-id (%register-dialog-handler
                 (lambda (status choice payload)
                   (declare (ignore choice))
                   (when on-result
                     (funcall on-result (when (zerop status) payload)))))))
    (if suggested-name
        (cffi:with-foreign-string (c-name (princ-to-string suggested-name) :encoding :utf-8)
          (%check-ffi-status
           (cl-gpui.ffi:%gpui-prompt-save-path req-id (namestring directory) c-name)
           'prompt-save-path))
        (%check-ffi-status
         (cl-gpui.ffi:%gpui-prompt-save-path req-id (namestring directory) (cffi:null-pointer))
         'prompt-save-path)))
  t)

(defun %encode-prompt-level (level)
  (ecase level
    (:info 0)
    (:warning 1)
    (:critical 2)))

(defun prompt-alert (window-or-id message &key (level :info) detail (buttons '("OK")) on-result)
  "Display a native modal alert/confirmation dialog attached to WINDOW-OR-ID asynchronously.
LEVEL is one of :INFO, :WARNING, or :CRITICAL. BUTTONS is a list of button label strings.
ON-RESULT is called with the 0-based clicked button index, or NIL if dismissed/cancelled."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (when on-result
    (check-type on-result function))
  (let ((req-id (%register-dialog-handler
                 (lambda (status choice payload)
                   (declare (ignore payload))
                   (when on-result
                     (funcall on-result (when (and (zerop status) (>= choice 0))
                                          choice))))))
        (buttons-str (format nil "~{~A~^~%~}" (mapcar #'princ-to-string (or buttons '("OK")))))
        (win-id (%window-id-designator window-or-id))
        (lvl (%encode-prompt-level level)))
    (if detail
        (cffi:with-foreign-string (c-detail (princ-to-string detail) :encoding :utf-8)
          (%check-ffi-status
           (cl-gpui.ffi:%gpui-window-prompt win-id req-id lvl (princ-to-string message)
                                            c-detail buttons-str)
           'prompt-alert))
        (%check-ffi-status
         (cl-gpui.ffi:%gpui-window-prompt win-id req-id lvl (princ-to-string message)
                                          (cffi:null-pointer) buttons-str)
         'prompt-alert)))
  t)

;;; Clipboard, URLs & Run Loop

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
  "Read plain text from the X11/Wayland primary selection, or return NIL.
Returns NIL on macOS and Windows where primary selection does not exist."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%read-owned-c-string (cl-gpui.ffi:%gpui-primary-read)))

(defun primary-selection-write (text)
  "Write TEXT to the X11/Wayland primary selection (no-op on macOS and Windows)."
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
Hardware floating-point traps are masked around the GPU event loop so Metal, Vulkan,
and DirectX drivers do not trigger spurious SBCL/ECL arithmetic conditions.
Pass :HEADLESS T to run without a display server or GPU (for tests and CI)."
  (check-type on-ready function)
  (load-gpui-library)
  (%install-callbacks)
  (let ((*on-ready-fn* on-ready))
    (setf *last-callback-error* nil
          *running-p* t)
    (unwind-protect
         (cl-gpui.ffi:with-gpu-float-traps-masked
           (%check-ffi-status
            (cl-gpui.ffi:%gpui-app-run (not (null headless))
                                       (cffi:callback %ready-trampoline))
            'app-run))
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
