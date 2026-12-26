(in-package #:cl-gpui)

(defun %props-form-p (form)
  "Return T when FORM looks like a DSL property-list header `(:key val ...)` or `()`."
  (and (listp form)
       (or (null form)
           (keywordp (car form)))))

(defun %expand-props-list (props)
  "Turn a literal plist `(:k1 v1 :k2 v2)` into `(list :k1 v1 :k2 v2)`."
  (when (oddp (length props))
    (error "Odd number of elements in cl-gpui property list: ~S" props))
  (let ((pairs nil))
    (loop for (k v) on props by #'cddr
          do (unless (keywordp k)
               (error "Expected keyword property name, got ~S in ~S" k props))
             (push k pairs)
             (push (if (and (member k '(:hover :active))
                            (listp v)
                            (keywordp (car v)))
                       (%expand-props-list v)
                       v)
                   pairs))
    `(list ,@(nreverse pairs))))

(defmacro div (&rest args)
  "Build a GPUI flex/grid container node.
Usage:
  (div (:flex :col :gap 12 :bg #x1e1e2e :p 16)
    (text \"Hello\")
    child-form)
  (div child-1 child-2)"
  (if (and args (%props-form-p (first args)))
      `(make-div ,(%expand-props-list (first args)) ,@(rest args))
      `(make-div nil ,@args)))

(defmacro box (&rest args)
  "Alias for DIV."
  `(div ,@args))

(defmacro vstack (&rest args)
  "Build a vertical flex stack (`:flex :col`)."
  (if (and args (%props-form-p (first args)))
      `(make-div (list* :flex :col ,(%expand-props-list (first args))) ,@(rest args))
      `(make-div (list :flex :col) ,@args)))

(defmacro hstack (&rest args)
  "Build a horizontal flex stack (`:flex :row`)."
  (if (and args (%props-form-p (first args)))
      `(make-div (list* :flex :row ,(%expand-props-list (first args))) ,@(rest args))
      `(make-div (list :flex :row) ,@args)))

(defmacro canvas (&rest args)
  "Build a batched 2D GPU canvas node.
Usage:
  (canvas (:size :full :bg :slate-950 :on-bounds #'handle-bounds)
    (fill-rect 0 0 100 24 :indigo-600 :radius 4)
    (draw-text 8 4 \"Hello GPU\" :font-size 14 :color :white))"
  (if (and args (%props-form-p (first args)))
      `(make-canvas ,(%expand-props-list (first args)) ,@(rest args))
      `(make-canvas nil ,@args)))

(defmacro uniform-list (props item-fn)
  "Build a virtualized uniform-height scrollable list.
Usage:
  (uniform-list (:id \"rows\" :count 10000 :size :full)
    (lambda (index) (div (:h 24) (text \"Row ~D\" index))))"
  `(make-uniform-list ,(%expand-props-list props) ,item-fn))

(defmacro anchored (props &body body)
  "Build a floating overlay anchored at window coordinates (:X :Y) with viewport clamping.
Usage:
  (anchored (:x 120 :y 80 :anchor :top-left :priority 10)
    (div (:bg :slate-800 :p 8 :rounded :md :shadow :lg) \"Tooltip\"))"
  `(make-anchored ,(%expand-props-list props)
                  ,(if (= 1 (length body))
                       (first body)
                       `(div () ,@body))))

(defmacro img (props)
  "Build an image element (`:src` path/URL, optional `:fit`, plus sizing/style props)."
  `(make-img ,(%expand-props-list props)))

(defmacro svg (props)
  "Build an SVG vector icon element (`:path` plus `:size`, `:color`, and style props)."
  `(make-svg ,(%expand-props-list props)))

(defun %merge-props (defaults overrides)
  "Return a new plist with OVERRIDES taking precedence over DEFAULTS."
  (let ((result (copy-list defaults)))
    (loop for (k v) on overrides by #'cddr
          do (setf (getf result k) v))
    result))

(defparameter *default-button-props*
  '(:flex :row
    :items :center
    :justify :center
    :px 14
    :py 8
    :rounded :md
    :bg :indigo-600
    :color :white
    :font-weight :medium
    :cursor :pointer
    :hover (:bg :indigo-500)
    :active (:opacity 0.85))
  "Default styling applied to BUTTON elements; individual properties can be overridden.")

(defmacro button (&rest args)
  "Build an interactive styled button with sensible defaults."
  (if (and args (%props-form-p (first args)))
      `(make-div (%merge-props *default-button-props* ,(%expand-props-list (first args)))
                 ,@(rest args))
      `(make-div (copy-list *default-button-props*) ,@args)))

(defun text (string-or-format &rest args)
  "Build a TEXT-NODE, optionally formatting STRING-OR-FORMAT with ARGS."
  (apply #'make-text string-or-format args))

(defun spacer ()
  "Build a flexible spacer element (`:flex-1 t`)."
  (make-div '(:flex-1 t)))
