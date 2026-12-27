(defpackage #:cl-gpui/examples/particle-demo
  (:use #:cl)
  (:local-nicknames (#:ui #:cl-gpui))
  (:export #:main))

(in-package #:cl-gpui/examples/particle-demo)

;; Five-by-seven glyphs sampled into luminous particles.
(defparameter *glyphs*
  '((#\A "01110" "10001" "10001" "11111" "10001" "10001" "10001")
      (#\B "11110" "10001" "10001" "11110" "10001" "10001" "11110")
      (#\C "01110" "10001" "10000" "10000" "10000" "10001" "01110")
      (#\D "11110" "10001" "10001" "10001" "10001" "10001" "11110")
      (#\E "11111" "10000" "10000" "11110" "10000" "10000" "11111")
      (#\F "11111" "10000" "10000" "11110" "10000" "10000" "10000")
      (#\G "01110" "10001" "10000" "10111" "10001" "10001" "01110")
      (#\H "10001" "10001" "10001" "11111" "10001" "10001" "10001")
      (#\I "11111" "00100" "00100" "00100" "00100" "00100" "11111")
      (#\J "00111" "00010" "00010" "00010" "10010" "10010" "01100")
      (#\K "10001" "10010" "10100" "11000" "10100" "10010" "10001")
      (#\L "10000" "10000" "10000" "10000" "10000" "10000" "11111")
      (#\M "10001" "11011" "10101" "10101" "10001" "10001" "10001")
      (#\N "10001" "11001" "10101" "10011" "10001" "10001" "10001")
      (#\O "01110" "10001" "10001" "10001" "10001" "10001" "01110")
      (#\P "11110" "10001" "10001" "11110" "10000" "10000" "10000")
      (#\Q "01110" "10001" "10001" "10001" "10101" "10010" "01101")
      (#\R "11110" "10001" "10001" "11110" "10100" "10010" "10001")
      (#\S "01111" "10000" "10000" "01110" "00001" "00001" "11110")
      (#\T "11111" "00100" "00100" "00100" "00100" "00100" "00100")
      (#\U "10001" "10001" "10001" "10001" "10001" "10001" "01110")
      (#\V "10001" "10001" "10001" "10001" "10001" "01010" "00100")
      (#\W "10001" "10001" "10001" "10101" "10101" "10101" "01010")
      (#\X "10001" "10001" "01010" "00100" "01010" "10001" "10001")
      (#\Y "10001" "10001" "01010" "00100" "00100" "00100" "00100")
      (#\Z "11111" "00001" "00010" "00100" "01000" "10000" "11111")
      (#\0 "01110" "10001" "10011" "10101" "11001" "10001" "01110")
      (#\1 "00100" "01100" "00100" "00100" "00100" "00100" "01110")
      (#\2 "01110" "10001" "00001" "00010" "00100" "01000" "11111")
      (#\3 "11110" "00001" "00001" "01110" "00001" "00001" "11110")
      (#\4 "00010" "00110" "01010" "10010" "11111" "00010" "00010")
      (#\5 "11111" "10000" "10000" "11110" "00001" "00001" "11110")
      (#\6 "01110" "10000" "10000" "11110" "10001" "10001" "01110")
      (#\7 "11111" "00001" "00010" "00100" "01000" "01000" "01000")
      (#\8 "01110" "10001" "10001" "01110" "10001" "10001" "01110")
      (#\9 "01110" "10001" "10001" "01111" "00001" "00001" "01110")
      (#\- "00000" "00000" "00000" "11111" "00000" "00000" "00000")
      (#\! "00100" "00100" "00100" "00100" "00100" "00000" "00100")
      (#\? "01110" "10001" "00001" "00010" "00100" "00000" "00100")
      (#\. "00000" "00000" "00000" "00000" "00000" "00110" "00110")))

(defun rand01 (n)
  (mod (* 43758.5453 (sin (* n 12.9898))) 1.0))

(defun make-targets (signal)
  (let* ((signal (string-upcase (string-trim '(#\Space #\Tab #\Newline) signal)))
         (signal (if (zerop (length signal)) "CL-GPUI" signal))
         (step (min 15.0 (/ 600.0 (max 1 (- (* 6 (length signal)) 1)))))
         (left (- 450.0 (/ (* step (- (* 6 (length signal)) 2)) 2.0)))
         (top (- 281.0 (* step 3)))
         (index 0)
         (points nil))
    (loop for char across signal for base from 0 by 6
          for glyph = (unless (char= char #\Space)
                              (cdr (or (assoc char *glyphs*) (assoc #\? *glyphs*))))
          do (loop for row in glyph for y from 0 do
               (loop for bit across row for x from 0
                     when (char= bit #\1) do
                       (dotimes (k 7)
                         (push (list (+ left (* step (+ base x))
                                        (* (/ step 1.5) (- (rand01 (+ index 1)) 0.5)))
                                     (+ top (* step y)
                                        (* (/ step 1.5) (- (rand01 (+ index 7)) 0.5)))
                                     index)
                               points)
                         (incf index)))))
    (nreverse points)))
(defparameter *targets* (make-targets "CL-GPUI"))

(defun smoothstep (x)
  (let ((v (max 0.0 (min 1.0 x))))
    (* v v (- 3.0 (* 2.0 v)))))

(defun gather-amount (seconds)
  (let ((phase (mod seconds 9.0)))
    (cond ((< phase 1.2) 0.0)
          ((< phase 3.0) (smoothstep (/ (- phase 1.2) 1.8)))
          ((< phase 6.0) 1.0)
          ((< phase 7.5) (- 1.0 (smoothstep (/ (- phase 6.0) 1.5))))
          (t 0.0))))

(defun particle-color (i alpha)
  (case (mod i 4)
    (0 (ui:rgba 1.0 0.72 0.42 alpha))
    (1 (ui:rgba 1.0 0.42 0.38 alpha))
    (2 (ui:rgba 0.72 0.52 1.0 alpha))
    (3 (ui:rgba 1.0 0.49 0.78 alpha))))

(defun starfield (seconds)
  (loop for i from 0 below 85
        for x = (+ 22 (* 856 (rand01 (+ i 400))))
        for y = (+ 38 (* 504 (rand01 (+ i 800))))
        for size = (+ 0.8 (* 1.3 (rand01 (+ i 99))))
        for alpha = (+ 0.08 (* 0.16 (+ 0.5 (* 0.5 (sin (+ (* seconds 0.7) i))))))
        collect (ui:fill-rect x y size size (ui:rgba 0.65 0.78 1.0 alpha) :radius (/ size 2))))

(defun particles (seconds)
  (let ((phase seconds))
    (loop for (tx ty i) in *targets*
          for seed = (rand01 (+ i 31)) for g = (gather-amount (+ phase (* 1.2 (- (/ tx 900.0) 0.5)) (* 0.3 (- seed 0.5))))
          for angle = (+ (* i 2.399963) (* seconds (+ 0.65 (* seed 0.9))) (* 0.4 (sin (+ (* 1.3 seconds) (* seed 6.28)))))
          for radius = (+ 92 (* 300 (rand01 (+ i 53))) (* 36 (sin (+ (* seconds 1.6) (* seed 6.28)))))
          for fx = (+ 450 (* radius (cos angle)))
          for fy = (+ 285 (* 0.52 radius (sin angle)))
          for x = (+ (* (- 1 g) fx) (* g (+ tx (* 1.6 (sin (+ (* 2 seconds) i))))) (* 45 (sin (* pi g)) (sin (+ angle (* seed 4)))))
          for y = (+ (* (- 1 g) fy) (* g (+ ty (* 1.6 (cos (+ (* 2 seconds) i))))) (* 35 (sin (* pi g)) (cos (+ angle (* seed 4)))))
          for size = (+ 2.3 (* 1.8 seed))
          append (list
                  (ui:stroke-line (+ x (* 28 (- 1 g) (sin angle)) (* 0.08 (- fx tx) (sin (* pi g)))) (- y (* 15 (- 1 g) (cos angle)) (* 0.08 (- ty fy) (sin (* pi g)))) x y (particle-color i 0.3) :width 1.1)
                  (ui:fill-rect (- x 5) (- y 5) 10 10
                                (particle-color i 0.10) :radius 5)
                  (ui:fill-rect (- x (/ size 2)) (- y (/ size 2)) size size
                                (particle-color i 0.93) :radius (/ size 2))))))

(ui:defview particle-view () ((frame :initform 0 :accessor frame) (timer :initform nil :accessor timer :reactive nil) (playing :initform t :accessor playing) (message :initform "EXPRESSIONS IN MOTION" :accessor message)))

(defmethod ui:on-mount ((view particle-view) window)
  (declare (ignore window))
  (setf (timer view)
        (ui:every 33 (lambda () (when (playing view) (incf (frame view)))))))

(defmethod ui:on-unmount ((view particle-view))
  (when (timer view)
    (ui:cancel-timer (timer view))
    (setf (timer view) nil)))

(defmethod ui:render ((view particle-view))
  (let ((seconds (/ (frame view) 30.0)))
    (ui:canvas (:size :full)
      (ui:fill-rect 0 0 900 600 "#080b19")
      (loop for r from 230 downto 30 by 20 collect (ui:fill-rect (- 450 r) (- 285 r) (* 2 r) (* 2 r) (ui:rgba 0.22 0.26 0.70 0.012) :radius r))

      (starfield seconds)
      (ui:stroke-path (ui:rgba 0.37 0.60 1.0 0.16) 1
        (ui:move-to 62 320)
        (ui:cubic-to 180 130 680 100 838 286)
        (ui:cubic-to 730 445 256 458 62 320))
      (ui:stroke-path (ui:rgba 0.70 0.43 1.0 0.12) 1
        (ui:move-to 99 252)
        (ui:cubic-to 265 422 690 436 810 225))
      (particles seconds)
      (ui:draw-text 38 30 "CL / GPUI" :font-size 15 :color "#e1eaff")
      (ui:draw-text 38 52 "COMMON LISP  /  GPU INTERFACE" :font-size 10 :color "#7586a8")
      (ui:draw-text 744 32 "01  /  MOTION" :font-size 11 :color "#91a6c7")
      (ui:draw-text (- 450 (* 4 (length (message view)))) 380 (message view)
                    :font-size 16 :color "#dbc7d9")
      (ui:stroke-line 38 524 862 524 (ui:rgba 0.55 0.67 0.9 0.22) :width 1)
      (ui:draw-text 38 542 "PARTICLE STUDY" :font-size 11 :color "#b4c5e6")
      (ui:draw-text 38 561 "Built with Common Lisp + GPUI" :font-size 10 :color "#7081a3")
      (ui:draw-text 742 548 "LIVE  /  2026" :font-size 11 :color "#8095b8"))))

(ui:defview showcase-app ()
((particle :initform (make-instance 'particle-view) :accessor particle :reactive nil)
(input :initform nil :accessor input :reactive nil)))

(defun set-signal (app s)
  (let* ((clean (string-upcase (string-trim '(#\Space #\Tab #\Newline) s)))
         (signal (if (zerop (length clean)) "CL-GPUI" clean))
         (view (particle app)))
    (setf *targets* (make-targets signal)
          (message view) signal
          (playing view) t
          (frame view) 0)))

                    (defmethod initialize-instance :after ((app showcase-app) &key)
            (setf (input app)
                    (ui:make-text-input
                             :id "signal-input" :placeholder "Type a signal..."
                                      :height 42 :font-size 14 :rounded :md
                                               :bg "#201929" :color "#fff1e8"
                                                        :placeholder-color "#a495a6" :border-color "#534454"
                                                                 :focus-border-color "#efab8f" :caret-color "#ffc298"
                                                                          :on-submit (lambda (s) (set-signal app s)))))

(defmethod ui:render ((app showcase-app))
  (ui:hstack (:size :full :bg "#0b0b19")
    (ui:mount (particle app) :w 900 :h :full)
    (ui:vstack (:w 300 :h :full :bg "#15111e" :p 24 :gap 14)
      (ui:div (:text-size :xs :color "#e9a88b") "CL / GPUI   •   01")
      (ui:div (:text-size :2xl :font-weight :bold :color "#fff3ed") "Signal studio")
      (ui:div (:text-size :sm :color "#b8abba") "Particles, type & reactive views.")
      (ui:div (:w :full :h 1 :bg "#48374a"))
      (ui:div (:text-size :xs :color "#e9a88b") "SEND A SIGNAL")
      (ui:mount (input app) :w :full :h 42)
      (ui:button (:id "signal-set" :w :full :px 14 :py 9 :bg "#e9a88b" :color "#22131d" :rounded :md :on-click (lambda (ev) (declare (ignore ev)) (set-signal app (ui:text-input-value (input app))))) "Launch signal")
      (ui:div (:text-size :xs :color "#e9a88b") "MOTION")
      (ui:hstack (:gap 8 :w :full)
        (ui:button (:id "orbit" :px 14 :py 8 :bg "#34253a" :color "#f7d0bb" :rounded :md :on-click (lambda (ev) (declare (ignore ev)) (setf (frame (particle app)) 0 (playing (particle app)) t) (ui:notify app))) "Orbit")
        (ui:button (:id "form" :px 14 :py 8 :bg "#34253a" :color "#f7d0bb" :rounded :md :on-click (lambda (ev) (declare (ignore ev)) (setf (frame (particle app)) 120 (playing (particle app)) t) (ui:notify app))) "Form"))
      (ui:button (:id "play" :w :full :px 14 :py 8 :bg "#2a2030" :color "#f4d9ca" :rounded :md :on-click (lambda (ev) (declare (ignore ev)) (setf (playing (particle app)) (not (playing (particle app)))) (ui:notify app))) (if (playing (particle app)) "Pause" "Resume"))
      (ui:div (:flex-1 t))
      (ui:div (:text-size :xs :color "#aa96aa") "GPU CANVAS  /  TEXT INPUT")
      (ui:div (:text-size :xs :color "#e9a88b") "REACTIVE STATE   /   LIVE"))))

(defun main () (ui:run (lambda () (ui:open-window (make-instance 'showcase-app) :title "cl-gpui / Signal Studio" :width 1200 :height 600))))
