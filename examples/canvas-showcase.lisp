(defpackage #:cl-gpui/examples/canvas-showcase
  (:use #:cl)
  (:local-nicknames (#:ui #:cl-gpui))
  (:export #:canvas-pane #:list-pane #:showcase-app #:*app* #:main))

(in-package #:cl-gpui/examples/canvas-showcase)

(defvar *app* nil
  "Live reference to the running SHOWCASE-APP.")

(ui:defview canvas-pane ()
  ((cursor-x :initform 40.0f0 :accessor pane-cursor-x)
   (cursor-y :initform 40.0f0 :accessor pane-cursor-y)
   (bounds-w :initform 400.0f0 :accessor pane-bounds-w :reactive nil)
   (bounds-h :initform 300.0f0 :accessor pane-bounds-h :reactive nil)
   (focused-p :initform nil :accessor pane-focused-p)
   (show-tooltip-p :initform nil :accessor pane-show-tooltip-p)))

(defmethod ui:on-focus ((view canvas-pane))
  (setf (pane-focused-p view) t))

(defmethod ui:on-blur ((view canvas-pane))
  (setf (pane-focused-p view) nil))

(defmethod ui:render ((view canvas-pane))
  (let ((sample "λx. (format nil \"GPUI + Common Lisp\")"))
    (ui:vstack (:flex-1 t
                :h :full
                :bg :slate-950
                :border 1
                :border-color (if (pane-focused-p view) :indigo-500 :slate-800)
                :rounded :md
                :overflow :hidden)
      (ui:hstack (:px 12 :py 6 :bg :slate-900 :justify :between :items :center)
        (ui:styled-text "2D GPU Canvas + Styled Runs"
          :color :slate-200
          :runs (list (ui:text-run 13 :color :indigo-400 :font-weight :bold)
                      (ui:text-run 14 :color :emerald-500)))
        (ui:button (:px 8 :py 2 :text-size :xs
                    :on-click (lambda (ev)
                                (declare (ignore ev))
                                (setf (pane-show-tooltip-p view)
                                      (not (pane-show-tooltip-p view)))))
          (if (pane-show-tooltip-p view) "Hide Overlay" "Show Overlay")))
      (ui:canvas (:id "main-canvas"
                  :flex-1 t
                  :w :full
                  :cursor :crosshair
                  :on-bounds (lambda (ev)
                               (setf (pane-bounds-w view) (ui:event-bounds-width ev)
                                     (pane-bounds-h view) (ui:event-bounds-height ev)))
                  :on-mouse-move (lambda (ev)
                                   (ui:with-batched-updates
                                     (setf (pane-cursor-x view) (ui:event-x ev)
                                           (pane-cursor-y view) (ui:event-y ev)))))
        (ui:fill-rect 16 16 320 68 :slate-900 :border-color :slate-700 :border-width 1 :radius :lg)
        (ui:draw-text 28 28 sample
          :font-size 14
          :line-height 22
          :color :slate-100
          :runs (list (ui:text-run 3 :color :purple :font-weight :bold)
                      (ui:text-run 1 :color :slate-400)
                      (ui:text-run 12 :color :cyan)
                      (ui:text-run 21 :color :emerald-500 :underline :emerald-500 :underline-wavy t)))
        (ui:stroke-line 28 60 320 60 :indigo-500 :width 1.5)
        (ui:fill-rect (max 0.0 (- (pane-cursor-x view) 6))
                      (max 0.0 (- (pane-cursor-y view) 6))
                      12 12 :amber-500 :radius :full))
      (when (pane-show-tooltip-p view)
        (ui:anchored (:x 80 :y 120 :anchor :top-left :priority 10)
          (ui:div (:bg :slate-800 :color :slate-100 :p 10 :rounded :md
                   :border 1 :border-color :indigo-500 :shadow :lg :text-size :xs)
            "Anchored floating overlay (deferred z-layer)"))))))

(ui:defview list-pane ()
  ((selected :initform 0 :accessor list-selected)
   (total :initform 10000 :accessor list-total)))

(defmethod ui:render ((view list-pane))
  (ui:vstack (:w 220 :h :full :bg :slate-900 :border 1 :border-color :slate-800 :rounded :md)
    (ui:div (:px 12 :py 8 :text-size :xs :font-weight :bold :color :slate-400)
      (ui:text "Virtualized List (~D rows)" (list-total view)))
    (ui:uniform-list (:id "showcase-list" :count (list-total view) :flex-1 t :w :full)
      (lambda (idx)
        (let ((sel (= idx (list-selected view))))
          (ui:div (:id (format nil "row-~D" idx)
                   :h 26
                   :px 12
                   :flex :row
                   :items :center
                   :cursor :pointer
                   :bg (if sel :indigo-600 :transparent)
                   :color (if sel :white :slate-300)
                   :hover (:bg (if sel :indigo-500 :slate-800))
                   :on-click (lambda (ev)
                               (declare (ignore ev))
                               (setf (list-selected view) idx)))
            (ui:text "Item #~D" idx)))))))

(ui:defview showcase-app ()
  ((left :initform (make-instance 'list-pane) :accessor app-left)
   (right :initform (make-instance 'canvas-pane) :accessor app-right)))

(defmethod ui:render ((app showcase-app))
  (ui:hstack (:size :full :bg :slate-950 :p 12 :gap 12)
    (ui:mount (app-left app) :w 220 :h :full)
    (ui:mount (app-right app) :flex-1 t :h :full)))

(defun main ()
  "Launch the showcase app featuring nested views, 2D canvas, styled text, virtualized lists, and overlays."
  (ui:run
   (lambda ()
     (setf *app* (make-instance 'showcase-app))
     (ui:open-window *app*
                     :title "cl-gpui — Canvas & Primitives Showcase"
                     :width 760
                     :height 480))))
