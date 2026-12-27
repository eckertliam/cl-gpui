(in-package #:cl-gpui)

(defvar *windows* (make-hash-table :test 'eql))

(defclass window ()
  ((id :initarg :id
       :reader window-id
       :documentation "Opaque numeric window identifier.")
   (view :initarg :view
         :reader window-view
         :documentation "Root CLOS VIEW mounted in this window.")
   (title :initarg :title
          :initform "cl-gpui"
          :accessor %window-title)
   (open-p :initform t
           :accessor window-open-p))
  (:documentation "Handle representing an open GPUI window."))

(defun find-window (window-id)
  "Return the WINDOW instance for WINDOW-ID, or NIL."
  (bt:with-lock-held (*registry-lock*)
    (gethash window-id *windows*)))

(defun all-windows ()
  "Return a fresh list of all open WINDOW instances."
  (bt:with-lock-held (*registry-lock*)
    (alexandria:hash-table-values *windows*)))

(defun %window-id-designator (window-or-id)
  (etypecase window-or-id
    (window (window-id window-or-id))
    (integer window-or-id)))

(defun %on-window-closed (window-id)
  (let ((win (bt:with-lock-held (*registry-lock*)
               (prog1 (gethash window-id *windows*)
                 (remhash window-id *windows*)))))
    (when win
      (setf (window-open-p win) nil))))

(defun %install-window-observers (window-id view)
  (let ((app-cb (%register-persistent-callback
                 view (lambda (ev)
                        (on-appearance-change view (event-appearance ev)))))
        (bounds-cb (%register-persistent-callback
                    view (lambda (ev)
                           (on-window-resize view
                                             (event-bounds-width ev)
                                             (event-bounds-height ev))))))
    (when (running-p)
      (cl-gpui.ffi:%gpui-window-set-observers window-id app-cb bounds-cb))))

(defun open-window (view &key
                           (title "cl-gpui")
                           (width 800)
                           (height 600)
                           (centered t)
                           (resizable t)
                           (show-titlebar t)
                           (focus t)
                           (dialog nil))
  "Open a new GPUI window hosting VIEW as its root view.
Returns a WINDOW handle. Can be called inside RUN's ready callback, inside event
handlers, or from a background REPL thread."
  (check-type view view)
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let ((view-id (%register-view view)))
    (%install-view-focus-hooks view)
    (cffi:with-foreign-object (opts '(:struct cl-gpui.ffi:gpui-window-options-t))
      (cffi:with-foreign-string (c-title (or title "") :encoding :utf-8)
        (cffi:with-foreign-slots ((cl-gpui.ffi::title
                                   cl-gpui.ffi::width
                                   cl-gpui.ffi::height
                                   cl-gpui.ffi::centered
                                   cl-gpui.ffi::resizable
                                   cl-gpui.ffi::show-titlebar
                                   cl-gpui.ffi::focus
                                   cl-gpui.ffi::is-dialog)
                                  opts (:struct cl-gpui.ffi:gpui-window-options-t))
          (setf cl-gpui.ffi::title (if title c-title (cffi:null-pointer))
                cl-gpui.ffi::width (%float width)
                cl-gpui.ffi::height (%float height)
                cl-gpui.ffi::centered (not (null centered))
                cl-gpui.ffi::resizable (not (null resizable))
                cl-gpui.ffi::show-titlebar (not (null show-titlebar))
                cl-gpui.ffi::focus (not (null focus))
                cl-gpui.ffi::is-dialog (not (null dialog))))
        (let ((win-id (cl-gpui.ffi:%gpui-open-window opts view-id)))
          (when (zerop win-id)
            (error 'gpui-ffi-error
                   :operation 'open-window
                   :message (or (cl-gpui.ffi:%gpui-last-error) "failed to open window")))
          (let ((win (make-instance 'window
                                    :id win-id
                                    :view view
                                    :title title)))
            (bt:with-lock-held (*registry-lock*)
              (setf (gethash win-id *windows*) win))
            (setf (%view-window-id view) win-id
                  (%view-mounted-p view) t)
            (%install-window-observers win-id view)
            (on-mount view win)
            win))))))

(defun close-window (window-or-id)
  "Close the specified WINDOW (or numeric window ID)."
  (when (running-p)
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-close (%window-id-designator window-or-id))
                       'close-window))
  t)

(defun set-window-title (window-or-id title)
  "Update the native title of WINDOW-OR-ID."
  (let ((id (%window-id-designator window-or-id)))
    (when (running-p)
      (%check-ffi-status (cl-gpui.ffi:%gpui-window-set-title id (princ-to-string title))
                         'set-window-title))
    (let ((win (find-window id)))
      (when win
        (setf (%window-title win) title)))
    title))

(defun toggle-fullscreen (window-or-id)
  "Toggle native fullscreen mode on WINDOW-OR-ID."
  (when (running-p)
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-toggle-fullscreen
                        (%window-id-designator window-or-id))
                       'toggle-fullscreen))
  t)

(defun minimize-window (window-or-id)
  "Minimize WINDOW-OR-ID."
  (when (running-p)
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-minimize (%window-id-designator window-or-id))
                       'minimize-window))
  t)

(defun zoom-window (window-or-id)
  "Maximize / zoom WINDOW-OR-ID."
  (when (running-p)
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-zoom (%window-id-designator window-or-id))
                       'zoom-window))
  t)

(defun window-bounds (window-or-id)
  "Return (values x y width height) in logical pixels for WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (cffi:with-foreign-objects ((x :float) (y :float) (w :float) (h :float))
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-bounds
                        (%window-id-designator window-or-id) x y w h)
                       'window-bounds)
    (values (cffi:mem-ref x :float)
            (cffi:mem-ref y :float)
            (cffi:mem-ref w :float)
            (cffi:mem-ref h :float))))

(defun window-appearance (window-or-id)
  "Return the OS appearance keyword (:LIGHT, :VIBRANT-LIGHT, :DARK, :VIBRANT-DARK) for WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let ((code (cl-gpui.ffi:%gpui-window-appearance (%window-id-designator window-or-id))))
    (when (minusp code)
      (error 'gpui-ffi-error :operation 'window-appearance :message "failed to query appearance"))
    (%decode-appearance code)))

(defun window-scale-factor (window-or-id)
  "Return the HiDPI scale factor (e.g. 1.0 or 2.0) of WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (cl-gpui.ffi:%gpui-window-scale-factor (%window-id-designator window-or-id)))

(defun focus-view (window-or-id view)
  "Move keyboard focus in WINDOW-OR-ID to VIEW (root or nested child view)."
  (when (and (running-p) (%view-id view))
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-focus-view
                        (%window-id-designator window-or-id)
                        (%view-id view))
                       'focus-view))
  view)

(defun view-focused-p (window-or-id view)
  "Return T if VIEW's FocusHandle currently has keyboard focus in WINDOW-OR-ID."
  (and (running-p)
       (%view-id view)
       (not (zerop (cl-gpui.ffi:%gpui-view-is-focused
                    (%window-id-designator window-or-id)
                    (%view-id view))))))

(defun scroll-to-item (list-id index &key (strategy :nearest))
  "Scroll the UNIFORM-LIST identified by LIST-ID to item INDEX.
STRATEGY is one of :TOP, :CENTER, :BOTTOM, or :NEAREST."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-list-scroll-to
                      (princ-to-string list-id)
                      index
                      (%encode-scroll-strategy strategy))
                     'scroll-to-item)
  t)

;;; ---------------------------------------------------------------------------
;;; Headless Testing & Automation Helpers
;;; ---------------------------------------------------------------------------

(defun dispatch-click (window-or-id x y &key (button :left))
  "Synthesize a mouse click at (X, Y) in WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let ((btn-code (ecase button (:left 0) (:right 1) (:middle 2))))
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-dispatch-click
                        (%window-id-designator window-or-id)
                        (%float x) (%float y) btn-code)
                       'dispatch-click))
  t)

(defun dispatch-mouse-move (window-or-id x y &key button modifiers)
  "Synthesize a mouse-move event at (X, Y) in WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let ((btn-code (if button
                      (ecase button (:left 0) (:right 1) (:middle 2))
                      -1)))
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-dispatch-mouse-move
                        (%window-id-designator window-or-id)
                        (%float x) (%float y)
                        btn-code
                        (%encode-modifiers modifiers))
                       'dispatch-mouse-move))
  t)

(defun dispatch-scroll (window-or-id x y dx dy &key (lines nil) modifiers)
  "Synthesize a scroll event at (X, Y) with delta (DX, DY) in WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-window-dispatch-scroll
                      (%window-id-designator window-or-id)
                      (%float x) (%float y)
                      (%float dx) (%float dy)
                      (not (null lines))
                      (%encode-modifiers modifiers))
                     'dispatch-scroll)
  t)

(defun dispatch-key (window-or-id key &key modifiers)
  "Synthesize a key-down event for KEY (e.g. \"a\", \"enter\", \"up\") in WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-window-dispatch-key
                      (%window-id-designator window-or-id)
                      (princ-to-string key)
                      (%encode-modifiers modifiers))
                     'dispatch-key)
  t)

(defun dispatch-key-up (window-or-id key &key modifiers)
  "Synthesize a key-up event for KEY in WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-window-dispatch-key-up
                      (%window-id-designator window-or-id)
                      (princ-to-string key)
                      (%encode-modifiers modifiers))
                     'dispatch-key-up)
  t)

(defun dispatch-text-input (window-or-id view text)
  "Synthesize an IME committed text-input event for VIEW in WINDOW-OR-ID."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-window-dispatch-text-input
                      (%window-id-designator window-or-id)
                      (%view-id view)
                      (princ-to-string text))
                     'dispatch-text-input)
  t)

(defun dispatch-text-mark (window-or-id view text &key range-start range-end
                                                    selected-range-start selected-range-end)
  "Synthesize an IME marked/composing text event (`replace_and_mark_text_in_range`)
for VIEW in WINDOW-OR-ID, with optional UTF-16 replacement and selection ranges."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (%check-ffi-status (cl-gpui.ffi:%gpui-window-dispatch-text-mark
                      (%window-id-designator window-or-id)
                      (%view-id view)
                      (princ-to-string text)
                      (if (integerp range-start) range-start -1)
                      (if (integerp range-end) range-end -1)
                      (if (integerp selected-range-start) selected-range-start -1)
                      (if (integerp selected-range-end) selected-range-end -1))
                     'dispatch-text-mark)
  t)
