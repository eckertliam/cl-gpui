(defpackage #:cl-gpui/examples/counter
  (:use #:cl)
  (:local-nicknames (#:ui #:cl-gpui))
  (:export #:counter-view #:*counter* #:main))

(in-package #:cl-gpui/examples/counter)

(defvar *counter* nil
  "Live reference to the active COUNTER-VIEW for interactive REPL hacking.")

(ui:defview counter-view ()
  ((count :initarg :count :initform 0 :accessor counter-count)
   (step  :initarg :step  :initform 1 :accessor counter-step)))

(defun increment (view)
  (incf (counter-count view) (counter-step view)))

(defun decrement (view)
  (decf (counter-count view) (counter-step view)))

(defun reset (view)
  (setf (counter-count view) 0))

(defmethod ui:render ((view counter-view))
  (ui:vstack (:size :full
              :bg :slate-900
              :color :slate-100
              :justify :center
              :items :center
              :gap 20
              :p 32
              :on-key-down (lambda (ev)
                             (let ((k (ui:event-key ev)))
                               (cond
                                 ((member k '("up" "=" "+") :test #'string=)
                                  (increment view))
                                 ((member k '("down" "-") :test #'string=)
                                  (decrement view))
                                 ((string= k "r")
                                  (reset view))
                                 ((string= k "escape")
                                  (ui:quit))))))
    (ui:div (:text-size :sm :color :slate-400 :font-weight :medium)
      "cl-gpui Reactive Counter")
    (ui:div (:text-size 56
             :font-weight :bold
             :color (cond ((plusp (counter-count view)) :emerald-500)
                          ((minusp (counter-count view)) :rose-500)
                          (t :white)))
      (ui:text "~D" (counter-count view)))
    (ui:hstack (:gap 12)
      (ui:button (:id "dec-btn"
                  :bg :slate-700
                  :hover (:bg :slate-600)
                  :on-click (lambda (ev)
                              (declare (ignore ev))
                              (decrement view)))
        (ui:text "-~D" (counter-step view)))
      (ui:button (:id "reset-btn"
                  :bg :slate-800
                  :border 1
                  :border-color :slate-600
                  :hover (:bg :slate-700)
                  :on-click (lambda (ev)
                              (declare (ignore ev))
                              (reset view)))
        "Reset")
      (ui:button (:id "inc-btn"
                  :bg :indigo-600
                  :hover (:bg :indigo-500)
                  :on-click (lambda (ev)
                              (declare (ignore ev))
                              (increment view)))
        (ui:text "+~D" (counter-step view))))
    (ui:div (:text-size :xs :color :slate-500)
      "Keys: Up/Down (+/-), R (reset), Esc (quit)")))

(defun main ()
  "Run the interactive counter example."
  (ui:run
   (lambda ()
     (setf *counter* (make-instance 'counter-view :count 0 :step 1))
     (ui:open-window *counter*
                     :title "cl-gpui — Counter"
                     :width 420
                     :height 320))))
