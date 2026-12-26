(in-package #:cl-gpui)

;;; ---------------------------------------------------------------------------
;;; View & Callback Registries
;;; ---------------------------------------------------------------------------

(defvar *registry-lock* (bt:make-lock "cl-gpui-registry"))
(defvar *views* (make-hash-table :test 'eql))
(defvar *next-view-id* 0)

(defvar *callbacks* (make-hash-table :test 'eql))
(defvar *next-callback-id* 0)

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
                 :documentation "Event callback IDs owned by the most recent render frame."))
  (:documentation "Base CLOS class for GPUI views.
Subclasses should implement a method on RENDER (and optionally ON-MOUNT / ON-UNMOUNT)."))

(defgeneric render (view)
  (:documentation "Return the element tree (DIV-NODE, TEXT-NODE, string, or NIL) for VIEW."))

(defmethod render ((view view))
  (div (:size :full :flex :col :items :center :justify :center)
    (text "Empty view (~A)" (class-name (class-of view)))))

(defgeneric on-mount (view window)
  (:documentation "Called when VIEW is mounted as the root view of WINDOW."))

(defmethod on-mount ((view view) window)
  (declare (ignore window))
  nil)

(defgeneric on-unmount (view)
  (:documentation "Called when GPUI drops VIEW."))

(defmethod on-unmount ((view view))
  nil)

(defun %register-view (view)
  (bt:with-lock-held (*registry-lock*)
    (or (%view-id view)
        (let ((id (incf *next-view-id*)))
          (setf (%view-id view) id
                (gethash id *views*) view)
          id))))

(defun %clear-view-callbacks (view)
  (bt:with-lock-held (*registry-lock*)
    (dolist (cb-id (%view-callback-ids view))
      (remhash cb-id *callbacks*))
    (setf (%view-callback-ids view) nil)))

(defun %register-view-callback (view fn)
  (check-type fn function)
  (bt:with-lock-held (*registry-lock*)
    (let ((cb-id (incf *next-callback-id*)))
      (setf (gethash cb-id *callbacks*) (cons view fn))
      (push cb-id (%view-callback-ids view))
      cb-id)))

(defun %lookup-callback (cb-id)
  (bt:with-lock-held (*registry-lock*)
    (gethash cb-id *callbacks*)))

(defun %unregister-view (view-id)
  (let ((view (bt:with-lock-held (*registry-lock*)
                (prog1 (gethash view-id *views*)
                  (remhash view-id *views*)))))
    (when view
      (%clear-view-callbacks view)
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
;;; Reactivity & Batched Updates
;;; ---------------------------------------------------------------------------

(defun notify (view)
  "Schedule a re-render for VIEW.
Safe to call from GPUI event callbacks as well as background SLIME/SLY REPL threads."
  (when (and view (%view-mounted-p view) (%view-id view))
    (if *batching-updates-p*
        (pushnew view *batched-views* :test #'eq)
        (when (running-p)
          (cl-gpui.ffi:%gpui-view-notify (%view-id view)))))
  view)

(defun refresh-all ()
  "Force all live views across all open windows to re-render.
Ideal after redefining a RENDER method interactively from SLIME/SLY."
  (when (running-p)
    (%check-ffi-status (cl-gpui.ffi:%gpui-refresh-all) 'refresh-all))
  t)

(defmacro with-batched-updates (&body body)
  "Coalesce reactive slot mutations and NOTIFY calls inside BODY into a single redraw per view."
  (let ((already-batching (gensym "ALREADY-BATCHING-")))
    `(let* ((,already-batching *batching-updates-p*)
            (*batching-updates-p* t)
            (*batched-views* (if ,already-batching *batched-views* nil)))
       (unwind-protect
            (progn ,@body)
         (unless ,already-batching
           (let ((dirty *batched-views*))
             (setf *batched-views* nil
                   *batching-updates-p* nil)
             (dolist (v dirty)
               (notify v))))))))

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
               (if (and (consp writer) (eq (car writer) 'setf))
                   `(defmethod ,writer :after (new-value (view ,name))
                      (declare (ignore new-value))
                      (notify view))
                   `(defmethod ,writer :after (new-value (view ,name))
                      (declare (ignore new-value))
                      (notify view))))
       (find-class ',name))))
