(defpackage #:cl-gpui/examples/hello-world
  (:use #:cl)
  (:local-nicknames (#:ui #:cl-gpui))
  (:export #:hello-world-view #:main))

(in-package #:cl-gpui/examples/hello-world)

(ui:defview hello-world-view ()
  ((subject :initarg :subject
            :initform "Common Lisp"
            :accessor hello-subject)))

(defun color-swatch (bg &key (border-color :white))
  (ui:div (:size 32
           :bg bg
           :border 1
           :border-dashed t
           :border-color border-color
           :rounded :md)))

(defmethod ui:render ((view hello-world-view))
  (ui:vstack (:size :full
              :bg #x505050
              :justify :center
              :items :center
              :gap 12
              :shadow :lg
              :border 1
              :border-color #x0000ff
              :text-size :xl
              :color :white)
    (ui:text "Hello, ~A!" (hello-subject view))
    (ui:hstack (:gap 8)
      (color-swatch :red)
      (color-swatch :green)
      (color-swatch :blue)
      (color-swatch :yellow)
      (color-swatch :black)
      (color-swatch :white :border-color :black))))

(defun main ()
  "Run the classic GPUI Hello World example in Common Lisp."
  (ui:run
   (lambda ()
     (ui:open-window (make-instance 'hello-world-view :subject "Common Lisp")
                     :title "cl-gpui — Hello World"
                     :width 500
                     :height 500))))
