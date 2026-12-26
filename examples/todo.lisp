(defpackage #:cl-gpui/examples/todo
  (:use #:cl)
  (:local-nicknames (#:ui #:cl-gpui))
  (:export #:todo-item #:todo-app #:*todo-app* #:add-todo #:toggle-todo #:main))

(in-package #:cl-gpui/examples/todo)

(defvar *todo-app* nil
  "Live reference to the running TODO-APP for interactive REPL hacking.")

(defstruct todo-item
  (id 0 :type fixnum)
  (title "" :type string)
  (done-p nil :type boolean))

(ui:defview todo-app ()
  ((items :initarg :items :initform nil :accessor todo-items)
   (filter :initarg :filter :initform :all :accessor todo-filter)
   (next-id :initform 1 :accessor todo-next-id :reactive nil)))

(defun add-todo (app title)
  "Append a new todo item and notify APP. Safe to call from a SLIME/SLY REPL."
  (let ((item (make-todo-item :id (prog1 (todo-next-id app)
                                    (incf (todo-next-id app)))
                              :title title
                              :done-p nil)))
    (setf (todo-items app) (append (todo-items app) (list item)))
    item))

(defun toggle-todo (app id)
  (let ((item (find id (todo-items app) :key #'todo-item-id)))
    (when item
      (setf (todo-item-done-p item) (not (todo-item-done-p item)))
      (ui:notify app))))

(defun remove-todo (app id)
  (setf (todo-items app) (remove id (todo-items app) :key #'todo-item-id)))

(defun visible-items (app)
  (ecase (todo-filter app)
    (:all (todo-items app))
    (:active (remove-if #'todo-item-done-p (todo-items app)))
    (:done (remove-if-not #'todo-item-done-p (todo-items app)))))

(defun filter-pill (app mode label)
  (let ((active (eq (todo-filter app) mode)))
    (ui:button (:id (format nil "filter-~A" mode)
                :px 10
                :py 4
                :text-size :xs
                :rounded :full
                :bg (if active :indigo-600 :slate-800)
                :color (if active :white :slate-300)
                :hover (:bg (if active :indigo-500 :slate-700))
                :on-click (lambda (ev)
                            (declare (ignore ev))
                            (setf (todo-filter app) mode)))
      label)))

(defun render-todo-row (app item)
  (let ((done (todo-item-done-p item))
        (id (todo-item-id item)))
    (ui:hstack (:id (format nil "todo-~D" id)
                :w :full
                :items :center
                :justify :between
                :px 14
                :py 10
                :rounded :lg
                :bg :slate-800
                :border 1
                :border-color :slate-700
                :hover (:border-color :slate-500))
      (ui:hstack (:id (format nil "toggle-~D" id)
                  :items :center
                  :gap 10
                  :flex-1 t
                  :cursor :pointer
                  :on-click (lambda (ev)
                              (declare (ignore ev))
                              (toggle-todo app id)))
        (ui:div (:size 18
                 :rounded :sm
                 :border 1
                 :border-color (if done :emerald-500 :slate-500)
                 :bg (if done :emerald-500 :transparent)))
        (ui:div (:text-size :sm
                 :color (if done :slate-400 :slate-100))
          (todo-item-title item)))
      (ui:button (:id (format nil "delete-~D" id)
                  :px 8
                  :py 4
                  :text-size :xs
                  :bg :transparent
                  :color :slate-400
                  :hover (:bg :rose-600 :color :white)
                  :on-click (lambda (ev)
                              (declare (ignore ev))
                              (remove-todo app id)))
        "Delete"))))

(defmethod ui:render ((app todo-app))
  (let* ((items (visible-items app))
         (remaining (count-if-not #'todo-item-done-p (todo-items app))))
    (ui:vstack (:size :full
                :bg :slate-950
                :color :slate-100
                :p 24
                :gap 16)
      (ui:hstack (:w :full :items :center :justify :between)
        (ui:div (:text-size :2xl :font-weight :bold)
          "cl-gpui Todos")
        (ui:div (:text-size :xs :color :slate-400)
          (ui:text "~D remaining" remaining)))
      (ui:hstack (:gap 8)
        (filter-pill app :all "All")
        (filter-pill app :active "Active")
        (filter-pill app :done "Done")
        (ui:spacer)
        (ui:button (:id "add-sample-btn"
                    :px 12
                    :py 4
                    :text-size :xs
                    :on-click (lambda (ev)
                                (declare (ignore ev))
                                (add-todo app (format nil "Task #~D" (todo-next-id app)))))
          "+ Add Task"))
      (ui:vstack (:flex-1 t :w :full :gap 8 :overflow-y :scroll)
        (if items
            (mapcar (lambda (item) (render-todo-row app item)) items)
            (ui:div (:p 24 :text-align :center :color :slate-500 :text-size :sm)
              "No tasks in this view."))))))

(defun main ()
  "Run the interactive Todo example."
  (ui:run
   (lambda ()
     (setf *todo-app* (make-instance 'todo-app))
     (ui:with-batched-updates
       (add-todo *todo-app* "Wrap GPUI 0.3 with a clean C-ABI bridge")
       (add-todo *todo-app* "Design idiomatic CLOS views & S-expr DSL")
       (add-todo *todo-app* "Live-hack UI from SLIME/SLY REPL"))
     (ui:open-window *todo-app*
                     :title "cl-gpui — Todos"
                     :width 520
                     :height 460))))
