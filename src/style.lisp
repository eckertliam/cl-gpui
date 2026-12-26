(in-package #:cl-gpui)

(defstruct (length-spec (:constructor %make-length-spec (tag value)))
  "A GPUI CSS length value. Tag: 0=auto, 1=px, 2=rems, 3=relative."
  (tag 0 :type (unsigned-byte 8))
  (value 0.0f0 :type single-float))

(defun auto ()
  "Return an automatic layout length."
  (%make-length-spec 0 0.0f0))

(defun px (n)
  "Return a pixel length."
  (%make-length-spec 1 (coerce n 'single-float)))

(defun rems (n)
  "Return a rem length."
  (%make-length-spec 2 (coerce n 'single-float)))

(defun pct (percent)
  "Return a relative length given PERCENT in 0..100."
  (%make-length-spec 3 (coerce (/ percent 100.0f0) 'single-float)))

(defun coerce-length (spec)
  "Coerce SPEC into a LENGTH-SPEC.
Accepts LENGTH-SPEC, a real number (pixels), :auto, :full, or :half."
  (etypecase spec
    (length-spec spec)
    (real (px spec))
    (keyword
     (ecase spec
       (:auto (auto))
       (:full (%make-length-spec 3 1.0f0))
       (:half (%make-length-spec 3 0.5f0))))))

(defun %float (x)
  (coerce x 'single-float))

(defun %expand-edges (value)
  "Expand a scalar or 2/4-element list into (values top right bottom left) as single-floats."
  (etypecase value
    (real (let ((f (%float value))) (values f f f f)))
    (list
     (case (length value)
       (1 (let ((f (%float (first value)))) (values f f f f)))
       (2 (let ((v (%float (first value)))
                (h (%float (second value))))
            (values v h v h)))
       (4 (values (%float (first value))
                  (%float (second value))
                  (%float (third value))
                  (%float (fourth value))))
       (otherwise
        (error 'gpui-error :message (format nil "Expected 1, 2, or 4 edge values, got ~S" value)))))))

(defun %resolve-edges (all x y top right bottom left)
  "Combine shorthand and per-side edge props into (values top right bottom left), or NIL if none set."
  (when (or all x y top right bottom left)
    (multiple-value-bind (et er eb el)
        (if all (%expand-edges all) (values 0.0f0 0.0f0 0.0f0 0.0f0))
      (when x
        (let ((fx (%float x)))
          (setf er fx el fx)))
      (when y
        (let ((fy (%float y)))
          (setf et fy eb fy)))
      (when top (setf et (%float top)))
      (when right (setf er (%float right)))
      (when bottom (setf eb (%float bottom)))
      (when left (setf el (%float left)))
      (values et er eb el))))

(defun %coerce-radius-token (value)
  (etypecase value
    (real (%float value))
    (keyword
     (ecase value
       (:none 0.0f0)
       (:sm 4.0f0)
       (:md 6.0f0)
       (:lg 8.0f0)
       (:xl 12.0f0)
       (:2xl 16.0f0)
       (:full 9999.0f0)))))

(defun %expand-corners (value)
  (etypecase value
    ((or real keyword)
     (let ((r (%coerce-radius-token value)))
       (values r r r r)))
    (list
     (case (length value)
       (4 (values (%coerce-radius-token (first value))
                  (%coerce-radius-token (second value))
                  (%coerce-radius-token (third value))
                  (%coerce-radius-token (fourth value))))
       (otherwise
        (error 'gpui-error :message (format nil "Expected radius scalar or 4-list, got ~S" value)))))))

(defun %encode-flex-direction (kw)
  (ecase kw
    (:row 0)
    ((:col :column) 1)
    (:row-reverse 2)
    ((:col-reverse :column-reverse) 3)))

(defun %encode-justify (kw)
  (ecase kw
    ((:start :flex-start) 0)
    ((:end :flex-end) 1)
    (:center 2)
    ((:between :space-between) 3)
    ((:around :space-around) 4)
    ((:evenly :space-evenly) 5)))

(defun %encode-align (kw)
  (ecase kw
    ((:start :flex-start) 0)
    ((:end :flex-end) 1)
    (:center 2)
    (:baseline 3)
    (:stretch 4)))

(defun %encode-overflow (kw)
  (ecase kw
    ((nil :visible) 0)
    (:hidden 1)
    ((:scroll :auto) 2)))

(defun %encode-cursor (kw)
  (ecase kw
    ((:arrow :default) 0)
    ((:pointer :hand) 1)
    ((:ibeam :text) 2)
    (:grab 3)
    (:grabbing 4)
    (:not-allowed 5)
    (:crosshair 6)
    (:ew-resize 7)
    (:ns-resize 8)
    (:col-resize 9)
    (:row-resize 10)
    (:nesw-resize 11)
    (:nwse-resize 12)))

(defun %encode-font-weight (spec)
  (etypecase spec
    (null 400)
    (integer (max 100 (min 900 spec)))
    (keyword
     (ecase spec
       (:thin 100)
       (:extra-light 200)
       (:light 300)
       ((:normal :regular) 400)
       (:medium 500)
       ((:semibold :semi-bold) 600)
       (:bold 700)
       (:extra-bold 800)
       (:black 900)))))

(defun %encode-font-style (kw)
  (ecase (or kw :normal)
    (:normal 0)
    (:italic 1)
    (:oblique 2)))

(defun %encode-text-align (kw)
  (ecase kw
    (:left 0)
    (:center 1)
    (:right 2)))

(defun %encode-position (kw)
  (ecase kw
    (:relative 0)
    (:absolute 1)))

(defun %encode-shadow (kw)
  (ecase kw
    ((nil :none) 0)
    (:sm 1)
    (:md 2)
    (:lg 3)
    (:xl 4)
    (:2xl 5)))

(defun %encode-anchor (kw)
  (ecase (or kw :top-left)
    (:top-left 0)
    (:top-right 1)
    (:bottom-left 2)
    (:bottom-right 3)
    (:top-center 4)
    (:bottom-center 5)))

(defun %encode-object-fit (kw)
  (ecase kw
    (:contain 0)
    (:cover 1)
    (:fill 2)
    (:scale-down 3)
    (:none 4)))

(defun %encode-scroll-strategy (kw)
  (ecase (or kw :nearest)
    (:top 0)
    (:center 1)
    (:bottom 2)
    (:nearest 3)))

(defun %encode-text-size (spec)
  (etypecase spec
    (real (%float spec))
    (keyword
     (ecase spec
       (:xs 12.0f0)
       (:sm 14.0f0)
       (:base 16.0f0)
       (:lg 18.0f0)
       (:xl 20.0f0)
       (:2xl 24.0f0)
       (:3xl 30.0f0)
       (:4xl 36.0f0)))))
