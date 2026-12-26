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

(defun focus-view (window-or-id view)
  "Move keyboard focus in WINDOW-OR-ID to VIEW."
  (when (and (running-p) (%view-id view))
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-focus-view
                        (%window-id-designator window-or-id)
                        (%view-id view))
                       'focus-view))
  view)

(defun dispatch-click (window-or-id x y &key (button :left))
  "Synthesize a mouse click at (X, Y) in WINDOW-OR-ID (useful in headless tests)."
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let ((btn-code (ecase button
                    (:left 0)
                    (:right 1)
                    (:middle 2))))
    (%check-ffi-status (cl-gpui.ffi:%gpui-window-dispatch-click
                        (%window-id-designator window-or-id)
                        (%float x)
                        (%float y)
                        btn-code)
                       'dispatch-click))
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
