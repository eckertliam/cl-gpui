(in-package #:cl-gpui)

(defstruct (color (:constructor %make-color (r g b a)))
  "An sRGBA color with single-float channels in [0.0, 1.0]."
  (r 0.0f0 :type single-float)
  (g 0.0f0 :type single-float)
  (b 0.0f0 :type single-float)
  (a 1.0f0 :type single-float))

(defun %clamp01 (x)
  (let ((f (coerce x 'single-float)))
    (cond ((< f 0.0f0) 0.0f0)
          ((> f 1.0f0) 1.0f0)
          (t f))))

(defun %normalize-channel (x)
  (if (and (integerp x) (> x 1))
      (%clamp01 (/ x 255.0f0))
      (%clamp01 x)))

(defun rgba (r g b &optional (a 1.0f0))
  "Construct an RGBA color.
Integer R, G, B > 1 are treated as 0..255 bytes; floats in 0.0..1.0 are used directly.
Alpha A is in 0.0..1.0 (or 0..255 if an integer > 1)."
  (%make-color (%normalize-channel r)
               (%normalize-channel g)
               (%normalize-channel b)
               (%normalize-channel a)))

(defun rgb (r g b)
  "Construct an opaque RGB color."
  (rgba r g b 1.0f0))

(defun hsla (h s l &optional (a 1.0f0))
  "Construct a color from H in [0, 360) (or [0, 1] if <= 1.0 and float), S in [0, 1], L in [0, 1]."
  (let* ((h-deg (let ((hf (coerce h 'single-float)))
                  (mod (if (and (<= hf 1.0f0) (>= hf 0.0f0) (floatp h))
                           (* hf 360.0f0)
                           hf)
                       360.0f0)))
         (sf (%clamp01 s))
         (lf (%clamp01 l))
         (c (* (- 1.0f0 (abs (- (* 2.0f0 lf) 1.0f0))) sf))
         (x (* c (- 1.0f0 (abs (- (mod (/ h-deg 60.0f0) 2.0f0) 1.0f0)))))
         (m (- lf (/ c 2.0f0))))
    (multiple-value-bind (r1 g1 b1)
        (cond ((< h-deg 60.0f0)  (values c x 0.0f0))
              ((< h-deg 120.0f0) (values x c 0.0f0))
              ((< h-deg 180.0f0) (values 0.0f0 c x))
              ((< h-deg 240.0f0) (values 0.0f0 x c))
              ((< h-deg 300.0f0) (values x 0.0f0 c))
              (t                 (values c 0.0f0 x)))
      (%make-color (%clamp01 (+ r1 m))
                   (%clamp01 (+ g1 m))
                   (%clamp01 (+ b1 m))
                   (%clamp01 a)))))

(defun hex-color (value &optional (alpha 1.0f0))
  "Create a color from a 24-bit integer #xRRGGBB or a CSS hex string \"#RRGGBB\" / \"#RRGGBBAA\"."
  (etypecase value
    (integer
     (%make-color (/ (ldb (byte 8 16) value) 255.0f0)
                  (/ (ldb (byte 8 8) value) 255.0f0)
                  (/ (ldb (byte 8 0) value) 255.0f0)
                  (%clamp01 alpha)))
    (string
     (let* ((s (string-left-trim "#" value))
            (len (length s)))
       (case len
         (6 (hex-color (parse-integer s :radix 16) alpha))
         (8 (let ((n (parse-integer s :radix 16)))
              (%make-color (/ (ldb (byte 8 24) n) 255.0f0)
                           (/ (ldb (byte 8 16) n) 255.0f0)
                           (/ (ldb (byte 8 8) n) 255.0f0)
                           (/ (ldb (byte 8 0) n) 255.0f0))))
         (3 (let ((r (parse-integer s :start 0 :end 1 :radix 16))
                  (g (parse-integer s :start 1 :end 2 :radix 16))
                  (b (parse-integer s :start 2 :end 3 :radix 16)))
              (%make-color (/ r 15.0f0) (/ g 15.0f0) (/ b 15.0f0) (%clamp01 alpha))))
         (otherwise
          (error 'gpui-error :message (format nil "Invalid hex color string: ~S" value))))))))

(defun with-alpha (color-spec alpha)
  "Return a copy of COLOR-SPEC with its alpha replaced by ALPHA."
  (let ((c (coerce-color color-spec)))
    (%make-color (color-r c) (color-g c) (color-b c) (%clamp01 alpha))))

(defparameter *named-colors*
  (let ((ht (make-hash-table :test 'eq)))
    (loop for (name hex alpha) in
          '((:transparent #x000000 0.0f0)
            (:black       #x000000 1.0f0)
            (:white       #xffffff 1.0f0)
            (:red         #xef4444 1.0f0)
            (:green       #x22c55e 1.0f0)
            (:blue        #x3b82f6 1.0f0)
            (:yellow      #xeab308 1.0f0)
            (:orange      #xf97316 1.0f0)
            (:purple      #xa855f7 1.0f0)
            (:pink        #xec4899 1.0f0)
            (:cyan        #x06b6d4 1.0f0)
            (:gray        #x6b7280 1.0f0)
            (:grey        #x6b7280 1.0f0)
            ;; Tailwind-inspired palette tokens
            (:slate-950   #x020617 1.0f0)
            (:slate-900   #x0f172a 1.0f0)
            (:slate-800   #x1e293b 1.0f0)
            (:slate-700   #x334155 1.0f0)
            (:slate-600   #x475569 1.0f0)
            (:slate-500   #x64748b 1.0f0)
            (:slate-400   #x94a3b8 1.0f0)
            (:slate-300   #xcbd5e1 1.0f0)
            (:slate-200   #xe2e8f0 1.0f0)
            (:slate-100   #xf1f5f9 1.0f0)
            (:slate-50    #xf8fafc 1.0f0)
            (:indigo-700  #x4338ca 1.0f0)
            (:indigo-600  #x4f46e5 1.0f0)
            (:indigo-500  #x6366f1 1.0f0)
            (:indigo-400  #x818cf8 1.0f0)
            (:emerald-600 #x059669 1.0f0)
            (:emerald-500 #x10b981 1.0f0)
            (:rose-600    #xe11d48 1.0f0)
            (:rose-500    #xf43f5e 1.0f0)
            (:amber-500   #xf59e0b 1.0f0))
          do (setf (gethash name ht) (hex-color hex alpha)))
    ht)
  "Registry of named color keywords.")

(defun coerce-color (spec)
  "Coerce SPEC into a COLOR struct.
Accepts a COLOR, a 24-bit integer (#xRRGGBB), a CSS hex string, or a named color keyword."
  (etypecase spec
    (color spec)
    (integer (hex-color spec))
    (string (hex-color spec))
    (keyword
     (or (gethash spec *named-colors*)
         (error 'gpui-error :message (format nil "Unknown color keyword: ~S" spec))))))

(defstruct (linear-gradient-spec (:constructor %make-linear-gradient-spec))
  "A two-stop linear gradient specification for element backgrounds."
  (angle 180.0f0 :type single-float)
  (from (rgb 0 0 0) :type color)
  (from-pct 0.0f0 :type single-float)
  (to (rgb 255 255 255) :type color)
  (to-pct 1.0f0 :type single-float))

(defun linear-gradient (angle from to &key (from-pct 0.0f0) (to-pct 1.0f0))
  "Create a two-stop linear gradient background at ANGLE degrees (0 = bottom-to-top,
90 = left-to-right, 180 = top-to-bottom), interpolating from color FROM at FROM-PCT
to color TO at TO-PCT (both percentages in [0.0, 1.0]). Pass as `:bg` on any container."
  (%make-linear-gradient-spec
   :angle (coerce angle 'single-float)
   :from (coerce-color from)
   :from-pct (%clamp01 from-pct)
   :to (coerce-color to)
   :to-pct (%clamp01 to-pct)))
