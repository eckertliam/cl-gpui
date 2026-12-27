(in-package #:cl-gpui)

;;; ---------------------------------------------------------------------------
;;; View, Event Callback, and List-Item Callback Registries
;;; ---------------------------------------------------------------------------

(defvar *registry-lock* (bt:make-lock "cl-gpui-registry"))
(defvar *views* (make-hash-table :test 'eql))
(defvar *next-view-id* 0)

(defvar *callbacks* (make-hash-table :test 'eql))
(defvar *next-callback-id* 0)

(defvar *list-callbacks* (make-hash-table :test 'eql))
(defvar *next-list-callback-id* 0)
(defvar *list-row-callbacks* (make-hash-table :test 'eql))

(defvar *batching-updates-p* nil)
(defvar *batched-views* nil)

(defclass view ()
  ((id :initform nil
       :accessor %view-id
       :reader view-id
       :documentation "Opaque numeric view identifier assigned when mounted.")
   (window-id :initform nil
              :accessor %view-window-id
              :reader view-window-id
              :documentation "Identifier of the window currently hosting this view.")
   (mounted-p :initform nil
              :accessor %view-mounted-p
              :reader view-mounted-p
              :documentation "Non-NIL while the view is mounted in a GPUI window.")
   (callback-ids :initform nil
                 :accessor %view-callback-ids
                 :documentation "Per-frame event callback IDs owned by the most recent render.")
   (list-callback-ids :initform nil
                      :accessor %view-list-callback-ids
                      :documentation "Per-frame uniform-list item callback IDs.")
   (persistent-callback-ids :initform nil
                            :accessor %view-persistent-callback-ids
                            :documentation "Long-lived callback IDs (focus, blur, IME, window observers) freed on unmount."))
  (:documentation "Base CLOS class for GPUI views.
Subclasses implement RENDER and optionally ON-MOUNT, ON-UNMOUNT, ON-FOCUS, ON-BLUR,
ON-TEXT-INPUT, ON-TEXT-MARK, ON-APPEARANCE-CHANGE, and ON-WINDOW-RESIZE. Any VIEW
instance can be mounted either as a window root via OPEN-WINDOW or embedded directly
as a child inside another view's element tree."))

(defgeneric render (view)
  (:documentation "Return the element tree (DIV-NODE, CANVAS-NODE, STYLED-TEXT-NODE, etc.) for VIEW."))

(defmethod render ((view view))
  (div (:size :full :flex :col :items :center :justify :center)
    (text "Empty view (~A)" (class-name (class-of view)))))

(defgeneric on-mount (view window)
  (:documentation "Called when VIEW is mounted inside WINDOW."))

(defmethod on-mount ((view view) window)
  (declare (ignore window))
  nil)

(defgeneric on-unmount (view)
  (:documentation "Called when GPUI drops VIEW."))

(defmethod on-unmount ((view view))
  nil)

(defgeneric on-focus (view)
  (:documentation "Called when VIEW's GPUI FocusHandle gains focus."))

(defmethod on-focus ((view view))
  nil)

(defgeneric on-blur (view)
  (:documentation "Called when VIEW's GPUI FocusHandle loses focus."))

(defmethod on-blur ((view view))
  nil)

(defgeneric on-text-input (view text &key range-start range-end)
  (:documentation "Called when OS text input / IME commits TEXT into VIEW."))

(defmethod on-text-input ((view view) text &key range-start range-end)
  (declare (ignore text range-start range-end))
  nil)

(defgeneric on-text-mark (view text &key range-start range-end
                                      selected-range-start selected-range-end)
  (:documentation "Called when OS IME updates marked/composing TEXT in VIEW.
RANGE-START and RANGE-END (when non-NIL) are document UTF-16 code-unit offsets.
SELECTED-RANGE-START and SELECTED-RANGE-END (when non-NIL) are UTF-16 offsets
relative to the start of TEXT specifying the IME's requested selection/caret."))

(defmethod on-text-mark ((view view) text &key range-start range-end
                                            selected-range-start selected-range-end)
  (declare (ignore text range-start range-end selected-range-start selected-range-end))
  nil)

(defgeneric selected-text-range (view)
  (:documentation "Return (values start end reversed-p) in UTF-16 code units for VIEW's active
selection, or NIL to use GPUI's default 0..0 selection."))

(defmethod selected-text-range ((view view))
  nil)

(defgeneric marked-text-range (view)
  (:documentation "Return (values start end) in UTF-16 code units for VIEW's currently marked
IME composition range, (values nil nil t) (or :NONE) to explicitly report that
no marked text is active, or NIL to use cl-gpui's native fallback."))

(defmethod marked-text-range ((view view))
  nil)

(defgeneric text-for-range (view start end)
  (:documentation "Return (values string adjusted-start adjusted-end) for UTF-16 range [START, END)
in VIEW, or NIL to use cl-gpui's default."))

(defmethod text-for-range ((view view) start end)
  (declare (ignore start end))
  nil)

(defgeneric bounds-for-range (view start end element-x element-y element-w element-h)
  (:documentation "Return (values x y width height) in window coordinates for UTF-16 range
[START, END) inside VIEW, or NIL to fall back to SET-IME-CURSOR-BOUNDS / element bounds."))

(defmethod bounds-for-range ((view view) start end element-x element-y element-w element-h)
  (declare (ignore start end element-x element-y element-w element-h))
  nil)

(defgeneric character-index-for-point (view x y)
  (:documentation "Return the UTF-16 character index at window point (X, Y) in VIEW, or NIL."))

(defmethod character-index-for-point ((view view) x y)
  (declare (ignore x y))
  nil)

(defgeneric on-appearance-change (view appearance)
  (:documentation "Called on a window's root VIEW when the OS light/dark APPEARANCE changes."))

(defmethod on-appearance-change ((view view) appearance)
  (declare (ignore appearance))
  nil)

(defgeneric on-window-resize (view width height)
  (:documentation "Called on a window's root VIEW when the window's logical bounds change."))

(defmethod on-window-resize ((view view) width height)
  (declare (ignore width height))
  nil)

(defun %register-view (view)
  (bt:with-lock-held (*registry-lock*)
    (or (%view-id view)
        (let ((id (incf *next-view-id*)))
          (setf (%view-id view) id
                (gethash id *views*) view)
          id))))

(defun %register-persistent-callback (view fn)
  (check-type fn function)
  (bt:with-lock-held (*registry-lock*)
    (let ((cb-id (incf *next-callback-id*)))
      (setf (gethash cb-id *callbacks*) (cons view fn))
      (push cb-id (%view-persistent-callback-ids view))
      cb-id)))

(defun %install-view-focus-hooks (view)
  (let* ((view-id (%register-view view))
         (focus-cb (%register-persistent-callback
                    view (lambda (ev)
                           (declare (ignore ev))
                           (on-focus view))))
         (blur-cb (%register-persistent-callback
                   view (lambda (ev)
                          (declare (ignore ev))
                          (on-blur view)))))
    (when (running-p)
      (cl-gpui.ffi:%gpui-view-set-focus-callbacks view-id focus-cb blur-cb))))

(defun %ensure-child-view-mounted (child-view window-id)
  "Register and mark CHILD-VIEW mounted when embedded inside a parent view's element tree."
  (check-type child-view view)
  (let ((view-id (%register-view child-view)))
    (unless (%view-mounted-p child-view)
      (setf (%view-window-id child-view) window-id
            (%view-mounted-p child-view) t)
      (%install-view-focus-hooks child-view)
      (on-mount child-view (and window-id (find-window window-id))))
    view-id))

(defun %clear-list-row-callbacks-unlocked (list-cb-id)
  (dolist (cb-id (gethash list-cb-id *list-row-callbacks*))
    (remhash cb-id *callbacks*))
  (remhash list-cb-id *list-row-callbacks*))

(defun %clear-list-row-callbacks (list-cb-id)
  "Free event callbacks allocated during the previous visible range render of LIST-CB-ID."
  (bt:with-lock-held (*registry-lock*)
    (%clear-list-row-callbacks-unlocked list-cb-id)))

(defun %clear-view-callbacks (view)
  (bt:with-lock-held (*registry-lock*)
    (dolist (cb-id (%view-callback-ids view))
      (remhash cb-id *callbacks*))
    (setf (%view-callback-ids view) nil)
    (dolist (lcb-id (%view-list-callback-ids view))
      (%clear-list-row-callbacks-unlocked lcb-id)
      (remhash lcb-id *list-callbacks*))
    (setf (%view-list-callback-ids view) nil)))

(defun %clear-persistent-callbacks (view)
  (bt:with-lock-held (*registry-lock*)
    (dolist (cb-id (%view-persistent-callback-ids view))
      (remhash cb-id *callbacks*))
    (setf (%view-persistent-callback-ids view) nil)))

(defun %register-view-callback (view fn)
  (check-type fn function)
  (bt:with-lock-held (*registry-lock*)
    (let ((cb-id (incf *next-callback-id*)))
      (setf (gethash cb-id *callbacks*) (cons view fn))
      (push cb-id (%view-callback-ids view))
      cb-id)))

(defun %register-list-row-callback (list-cb-id view fn)
  "Register an event callback owned by the current visible range of LIST-CB-ID."
  (check-type fn function)
  (bt:with-lock-held (*registry-lock*)
    (let ((cb-id (incf *next-callback-id*)))
      (setf (gethash cb-id *callbacks*) (cons view fn))
      (push cb-id (gethash list-cb-id *list-row-callbacks*))
      cb-id)))

(defun %register-list-callback (view fn)
  (check-type fn function)
  (bt:with-lock-held (*registry-lock*)
    (let ((cb-id (incf *next-list-callback-id*)))
      (setf (gethash cb-id *list-callbacks*) (cons view fn))
      (push cb-id (%view-list-callback-ids view))
      cb-id)))

(defun %lookup-callback (cb-id)
  (bt:with-lock-held (*registry-lock*)
    (gethash cb-id *callbacks*)))

(defun %lookup-list-callback (cb-id)
  (bt:with-lock-held (*registry-lock*)
    (gethash cb-id *list-callbacks*)))

(defun %unregister-view (view-id)
  (let ((view (bt:with-lock-held (*registry-lock*)
                (prog1 (gethash view-id *views*)
                  (remhash view-id *views*)))))
    (when view
      (%clear-view-callbacks view)
      (%clear-persistent-callbacks view)
      (setf (%view-mounted-p view) nil
            (%view-window-id view) nil)
      (on-unmount view))))

(defun find-view (view-id)
  "Look up a mounted VIEW by its numeric VIEW-ID, or NIL."
  (bt:with-lock-held (*registry-lock*)
    (gethash view-id *views*)))

(defun all-views ()
  "Return a fresh list of all currently registered views."
  (bt:with-lock-held (*registry-lock*)
    (alexandria:hash-table-values *views*)))

;;; ---------------------------------------------------------------------------
;;; OS Text Input / IME Configuration
;;; ---------------------------------------------------------------------------

(defun enable-text-input (view &key (enabled t) on-input)
  "Enable or disable OS IME / text input handling (`EntityInputHandler`) for VIEW.
Committed text invokes ON-INPUT (if provided) or the CLOS generic functions
ON-TEXT-INPUT and ON-TEXT-MARK."
  (check-type view view)
  (unless (running-p)
    (error 'gpui-not-running-error))
  (let* ((view-id (%register-view view))
         (cb-id (if enabled
                    (%register-persistent-callback
                     view
                     (lambda (ev)
                       (if on-input
                           (funcall on-input ev)
                           (case (event-kind ev)
                             (:text-input
                              (on-text-input view (or (event-text ev) "")
                                             :range-start (event-range-start ev)
                                             :range-end (event-range-end ev)))
                             (:text-mark
                              (on-text-mark view (or (event-text ev) "")
                                            :range-start (event-range-start ev)
                                            :range-end (event-range-end ev)
                                            :selected-range-start (event-selected-range-start ev)
                                            :selected-range-end (event-selected-range-end ev)))))))
                    0)))
    (%check-ffi-status (cl-gpui.ffi:%gpui-view-set-text-input view-id (not (null enabled)) cb-id)
                       'enable-text-input))
  view)

(defun set-ime-cursor-bounds (view x y width height)
  "Update the window-space cursor rectangle reported to OS IME candidate windows for VIEW."
  (check-type view view)
  (when (and (running-p) (%view-id view))
    (%check-ffi-status (cl-gpui.ffi:%gpui-view-set-ime-bounds
                        (%view-id view)
                        (%float x) (%float y) (%float width) (%float height))
                       'set-ime-cursor-bounds))
  view)

;;; ---------------------------------------------------------------------------
;;; Reactivity & Batched Updates
;;; ---------------------------------------------------------------------------

(defun %ffi-notify-view (view)
  (when (running-p)
    (cl-gpui.ffi:%gpui-view-notify (%view-id view))))

(defvar *view-notifier* #'%ffi-notify-view)

(defun notify (view)
  "Schedule a re-render for VIEW (and only VIEW's own GPUI entity subtree).
Safe to call from GPUI event callbacks as well as background SLIME/SLY REPL threads."
  (when (and view (%view-mounted-p view) (%view-id view))
    (if *batching-updates-p*
        (pushnew view *batched-views* :test #'eq)
        (funcall *view-notifier* view)))
  view)

(defun refresh-all ()
  "Force all live views across all open windows to re-render.
Ideal after redefining a RENDER method interactively from SLIME/SLY."
  (when (running-p)
    (%check-ffi-status (cl-gpui.ffi:%gpui-refresh-all) 'refresh-all))
  t)

(defun %call-with-batched-updates (thunk)
  (if *batching-updates-p*
      (funcall thunk)
      (let ((*batching-updates-p* t)
            (*batched-views* nil))
        (unwind-protect
             (funcall thunk)
          (let ((dirty (nreverse *batched-views*)))
            (setf *batched-views* nil
                  *batching-updates-p* nil)
            (dolist (v dirty)
              (notify v)))))))

(defmacro with-batched-updates (&body body)
  "Coalesce reactive slot mutations and NOTIFY calls inside BODY into a single redraw per view."
  (let ((thunk (gensym "BATCH-THUNK-")))
    `(flet ((,thunk () ,@body))
       (declare (dynamic-extent #',thunk))
       (%call-with-batched-updates #',thunk))))

;;; ---------------------------------------------------------------------------
;;; DEFVIEW Macro (CLOS + Reactive Auto-Notify Slots)
;;; ---------------------------------------------------------------------------

(defun %parse-defview-slot (slot-spec)
  "Parse a DEFVIEW slot spec, stripping :REACTIVE and returning (values clean-spec writer-names)."
  (if (symbolp slot-spec)
      (values slot-spec nil)
      (destructuring-bind (slot-name &rest options) slot-spec
        (let ((reactive-specified nil)
              (reactive-val t)
              (writers nil)
              (clean-opts nil))
          (loop for (k v) on options by #'cddr
                do (cond
                     ((eq k :reactive)
                      (setf reactive-specified t
                            reactive-val v))
                     ((eq k :accessor)
                      (push `(setf ,v) writers)
                      (push k clean-opts)
                      (push v clean-opts))
                     ((eq k :writer)
                      (push v writers)
                      (push k clean-opts)
                      (push v clean-opts))
                     (t
                      (push k clean-opts)
                      (push v clean-opts))))
          (let ((enabled (if reactive-specified reactive-val t)))
            (values (cons slot-name (nreverse clean-opts))
                    (when enabled (nreverse writers))))))))

(defmacro defview (name superclasses slots &rest options)
  "Define a CLOS GPUI view class with automatic reactive redraw on slot mutation.

Each slot with an `:accessor` or `:writer` automatically calls `(notify view)`
in an `:after` method whenever mutated while mounted, unless `:reactive nil`
is specified on that slot."
  (let* ((supers (if (null superclasses)
                     '(view)
                     (if (member 'view superclasses)
                         superclasses
                         (append superclasses '(view)))))
         (clean-slots nil)
         (reactive-writers nil))
    (dolist (slot slots)
      (multiple-value-bind (clean writers) (%parse-defview-slot slot)
        (push clean clean-slots)
        (setf reactive-writers (nconc reactive-writers writers))))
    `(progn
       (defclass ,name ,supers
         ,(nreverse clean-slots)
         ,@options)
       ,@(loop for writer in reactive-writers
               collect
               `(defmethod ,writer :after (new-value (view ,name))
                  (declare (ignore new-value))
                  (notify view)))
       (find-class ',name))))
