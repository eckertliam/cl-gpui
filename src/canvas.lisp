(in-package #:cl-gpui)

;;; ---------------------------------------------------------------------------
;;; General-Purpose 2D GPU Canvas Draw Commands (Rects, Lines, Paths, Clip, Text)
;;; ---------------------------------------------------------------------------

(defstruct canvas-command
  "Abstract base struct for batched 2D GPU canvas draw commands.")

(defstruct (fill-rect-cmd (:include canvas-command)
                          (:constructor %make-fill-rect-cmd))
  (x 0.0f0 :type single-float)
  (y 0.0f0 :type single-float)
  (w 0.0f0 :type single-float)
  (h 0.0f0 :type single-float)
  (color :white)
  (border-color nil)
  (border-width 0.0f0 :type single-float)
  (radius 0.0f0 :type single-float))

(defstruct (stroke-line-cmd (:include canvas-command)
                            (:constructor %make-stroke-line-cmd))
  (x1 0.0f0 :type single-float)
  (y1 0.0f0 :type single-float)
  (x2 0.0f0 :type single-float)
  (y2 0.0f0 :type single-float)
  (color :white)
  (width 1.0f0 :type single-float))

(defstruct (draw-text-cmd (:include canvas-command)
                          (:constructor %make-draw-text-cmd))
  (x 0.0f0 :type single-float)
  (y 0.0f0 :type single-float)
  (text "" :type string)
  (font-family nil :type (or null string))
  (font-size 14.0f0 :type single-float)
  (line-height 0.0f0 :type single-float)
  (color :white)
  (runs nil :type list))

(defstruct (path-op (:constructor %make-path-op))
  "A single vector path segment (move-to, line-to, quad-to, cubic-to, close-path)."
  (kind :move-to :type keyword)
  (x 0.0f0 :type single-float)
  (y 0.0f0 :type single-float)
  (c1x 0.0f0 :type single-float)
  (c1y 0.0f0 :type single-float)
  (c2x 0.0f0 :type single-float)
  (c2y 0.0f0 :type single-float))

(defstruct (draw-path-cmd (:include canvas-command)
                          (:constructor %make-draw-path-cmd))
  (fill-p t :type boolean)
  (stroke-width 1.0f0 :type single-float)
  (color :white)
  (ops nil :type list))

(defstruct (clip-rect-cmd (:include canvas-command)
                          (:constructor %make-clip-rect-cmd))
  (x 0.0f0 :type single-float)
  (y 0.0f0 :type single-float)
  (w 0.0f0 :type single-float)
  (h 0.0f0 :type single-float)
  (commands nil :type list))

(defun fill-rect (x y w h color &key border-color (border-width 0.0f0) (radius 0.0f0))
  "Create a filled (and optionally bordered/rounded) rectangle draw command."
  (%make-fill-rect-cmd
   :x (%float x) :y (%float y) :w (%float w) :h (%float h)
   :color color
   :border-color border-color
   :border-width (%float border-width)
   :radius (%coerce-radius-token radius)))

(defun stroke-line (x1 y1 x2 y2 color &key (width 1.0f0))
  "Create a stroked 2D line segment draw command."
  (%make-stroke-line-cmd
   :x1 (%float x1) :y1 (%float y1)
   :x2 (%float x2) :y2 (%float y2)
   :color color
   :width (%float width)))

(defun draw-text (x y text &key font-family (font-size 14.0f0) (line-height 0.0f0)
                             (color :white) runs)
  "Create a cached GPU text draw command at (X, Y), optionally with multi-span RUNS."
  (%make-draw-text-cmd
   :x (%float x) :y (%float y)
   :text (princ-to-string text)
   :font-family font-family
   :font-size (%float font-size)
   :line-height (%float line-height)
   :color color
   :runs runs))

(defun move-to (x y)
  "Move the vector path pen to (X, Y)."
  (%make-path-op :kind :move-to :x (%float x) :y (%float y)))

(defun line-to (x y)
  "Append a straight line segment to (X, Y)."
  (%make-path-op :kind :line-to :x (%float x) :y (%float y)))

(defun quad-to (cx cy x y)
  "Append a quadratic Bézier curve with control point (CX, CY) ending at (X, Y)."
  (%make-path-op :kind :quad-to :c1x (%float cx) :c1y (%float cy) :x (%float x) :y (%float y)))

(defun cubic-to (c1x c1y c2x c2y x y)
  "Append a cubic Bézier curve with control points (C1X, C1Y), (C2X, C2Y) ending at (X, Y)."
  (%make-path-op :kind :cubic-to
                 :c1x (%float c1x) :c1y (%float c1y)
                 :c2x (%float c2x) :c2y (%float c2y)
                 :x (%float x) :y (%float y)))

(defun close-path ()
  "Close the current vector path subpath."
  (%make-path-op :kind :close))

(defun %flatten-path-ops (items)
  (let ((acc nil))
    (labels ((walk (x)
               (typecase x
                 (null nil)
                 (path-op (push x acc))
                 (list (dolist (el x) (walk el)))
                 (t (error 'gpui-error
                           :message (format nil "Expected PATH-OP, got ~S" x))))))
      (dolist (item items) (walk item)))
    (nreverse acc)))

(defun fill-path (color &rest ops)
  "Create a filled 2D vector path command with COLOR and path segments OPS."
  (%make-draw-path-cmd
   :fill-p t
   :stroke-width 0.0f0
   :color color
   :ops (%flatten-path-ops ops)))

(defun stroke-path (color width &rest ops)
  "Create a stroked 2D vector path command with COLOR, stroke WIDTH, and path segments OPS."
  (%make-draw-path-cmd
   :fill-p nil
   :stroke-width (%float width)
   :color color
   :ops (%flatten-path-ops ops)))

(defun %flatten-canvas-commands (items)
  (let ((acc nil))
    (labels ((walk (x)
               (typecase x
                 (null nil)
                 (canvas-command (push x acc))
                 (list (dolist (el x) (walk el)))
                 (t (error 'gpui-error
                           :message (format nil "Expected CANVAS-COMMAND, got ~S" x))))))
      (dolist (item items) (walk item)))
    (nreverse acc)))

(defun make-clip-rect (x y w h &rest commands)
  "Construct a clipped sub-batch of canvas draw COMMANDS restricted to (X, Y, W, H)."
  (%make-clip-rect-cmd
   :x (%float x) :y (%float y) :w (%float w) :h (%float h)
   :commands (%flatten-canvas-commands commands)))

(defmacro clip-rect ((x y w h) &body commands)
  "Clip all canvas draw COMMANDS inside the body to the rectangle (X, Y, W, H)."
  `(make-clip-rect ,x ,y ,w ,h ,@commands))

(defun %emit-canvas-commands (ptr commands)
  (dolist (cmd commands)
    (etypecase cmd
      (fill-rect-cmd
       (let ((c (coerce-color (fill-rect-cmd-color cmd)))
             (bc (when (fill-rect-cmd-border-color cmd)
                   (coerce-color (fill-rect-cmd-border-color cmd)))))
         (cl-gpui.ffi:%gpui-canvas-fill-rect
          ptr
          (fill-rect-cmd-x cmd) (fill-rect-cmd-y cmd)
          (fill-rect-cmd-w cmd) (fill-rect-cmd-h cmd)
          (color-r c) (color-g c) (color-b c) (color-a c)
          (not (null bc))
          (if bc (color-r bc) 0.0f0)
          (if bc (color-g bc) 0.0f0)
          (if bc (color-b bc) 0.0f0)
          (if bc (color-a bc) 0.0f0)
          (fill-rect-cmd-border-width cmd)
          (fill-rect-cmd-radius cmd))))
      (stroke-line-cmd
       (let ((c (coerce-color (stroke-line-cmd-color cmd))))
         (cl-gpui.ffi:%gpui-canvas-stroke-line
          ptr
          (stroke-line-cmd-x1 cmd) (stroke-line-cmd-y1 cmd)
          (stroke-line-cmd-x2 cmd) (stroke-line-cmd-y2 cmd)
          (color-r c) (color-g c) (color-b c) (color-a c)
          (stroke-line-cmd-width cmd))))
      (draw-path-cmd
       (let ((c (coerce-color (draw-path-cmd-color cmd))))
         (cl-gpui.ffi:%gpui-canvas-begin-path
          ptr
          (draw-path-cmd-fill-p cmd)
          (draw-path-cmd-stroke-width cmd)
          (color-r c) (color-g c) (color-b c) (color-a c))
         (dolist (op (draw-path-cmd-ops cmd))
           (ecase (path-op-kind op)
             (:move-to
              (cl-gpui.ffi:%gpui-canvas-path-move-to ptr (path-op-x op) (path-op-y op)))
             (:line-to
              (cl-gpui.ffi:%gpui-canvas-path-line-to ptr (path-op-x op) (path-op-y op)))
             (:quad-to
              (cl-gpui.ffi:%gpui-canvas-path-quad-to
               ptr (path-op-c1x op) (path-op-c1y op) (path-op-x op) (path-op-y op)))
             (:cubic-to
              (cl-gpui.ffi:%gpui-canvas-path-cubic-to
               ptr (path-op-c1x op) (path-op-c1y op)
               (path-op-c2x op) (path-op-c2y op)
               (path-op-x op) (path-op-y op)))
             (:close
              (cl-gpui.ffi:%gpui-canvas-path-close ptr))))))
      (clip-rect-cmd
       (cl-gpui.ffi:%gpui-canvas-push-clip
        ptr
        (clip-rect-cmd-x cmd) (clip-rect-cmd-y cmd)
        (clip-rect-cmd-w cmd) (clip-rect-cmd-h cmd))
       (%emit-canvas-commands ptr (clip-rect-cmd-commands cmd))
       (cl-gpui.ffi:%gpui-canvas-pop-clip ptr))
      (draw-text-cmd
       (let ((c (coerce-color (draw-text-cmd-color cmd)))
             (fam (draw-text-cmd-font-family cmd)))
         (flet ((emit (fam-ptr)
                  (cl-gpui.ffi:%gpui-canvas-draw-text
                   ptr
                   (draw-text-cmd-x cmd) (draw-text-cmd-y cmd)
                   (draw-text-cmd-text cmd)
                   fam-ptr
                   (draw-text-cmd-font-size cmd)
                   (draw-text-cmd-line-height cmd)
                   (color-r c) (color-g c) (color-b c) (color-a c))))
           (if fam
               (cffi:with-foreign-string (c-fam fam :encoding :utf-8)
                 (emit c-fam))
               (emit (cffi:null-pointer))))
         (when (draw-text-cmd-runs cmd)
           (%emit-text-runs #'cl-gpui.ffi:%gpui-canvas-draw-text-add-run
                            ptr
                            (draw-text-cmd-text cmd)
                            (draw-text-cmd-runs cmd))))))))
