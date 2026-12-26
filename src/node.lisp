(in-package #:cl-gpui)

;;; ---------------------------------------------------------------------------
;;; Events
;;; ---------------------------------------------------------------------------

(defstruct event
  "An input event delivered from GPUI into a Common Lisp handler."
  (kind :unknown :type keyword)
  (x 0.0f0 :type single-float)
  (y 0.0f0 :type single-float)
  (delta-x 0.0f0 :type single-float)
  (delta-y 0.0f0 :type single-float)
  (button :left :type keyword)
  (click-count 0 :type fixnum)
  (modifiers nil :type list)
  (hovered-p nil :type boolean)
  (key nil :type (or null string))
  (key-char nil :type (or null string)))

(defun shift-p (ev) (not (null (member :shift (event-modifiers ev)))))
(defun control-p (ev) (not (null (member :control (event-modifiers ev)))))
(defun alt-p (ev) (not (null (member :alt (event-modifiers ev)))))
(defun platform-p (ev) (not (null (member :platform (event-modifiers ev)))))

(defun %decode-event-kind (code)
  (case code
    (#.cl-gpui.ffi:+event-click+ :click)
    (#.cl-gpui.ffi:+event-mouse-down+ :mouse-down)
    (#.cl-gpui.ffi:+event-mouse-up+ :mouse-up)
    (#.cl-gpui.ffi:+event-hover+ :hover)
    (#.cl-gpui.ffi:+event-key-down+ :key-down)
    (#.cl-gpui.ffi:+event-scroll+ :scroll)
    (otherwise :unknown)))

(defun %decode-button (code)
  (case code
    (0 :left)
    (1 :right)
    (2 :middle)
    (otherwise :navigate)))

(defun %decode-modifiers (bits)
  (let ((mods nil))
    (when (plusp (logand bits cl-gpui.ffi:+mod-shift+)) (push :shift mods))
    (when (plusp (logand bits cl-gpui.ffi:+mod-control+)) (push :control mods))
    (when (plusp (logand bits cl-gpui.ffi:+mod-alt+)) (push :alt mods))
    (when (plusp (logand bits cl-gpui.ffi:+mod-platform+)) (push :platform mods))
    (nreverse mods)))

(defun %encode-modifiers (mods)
  (let ((bits 0))
    (dolist (m mods bits)
      (ecase m
        (:shift (setf bits (logior bits cl-gpui.ffi:+mod-shift+)))
        ((:control :ctrl) (setf bits (logior bits cl-gpui.ffi:+mod-control+)))
        ((:alt :option) (setf bits (logior bits cl-gpui.ffi:+mod-alt+)))
        ((:platform :super :cmd :meta) (setf bits (logior bits cl-gpui.ffi:+mod-platform+)))))))

(defun %read-ffi-event (ptr)
  (cffi:with-foreign-slots ((cl-gpui.ffi::kind
                             cl-gpui.ffi::x
                             cl-gpui.ffi::y
                             cl-gpui.ffi::delta-x
                             cl-gpui.ffi::delta-y
                             cl-gpui.ffi::button
                             cl-gpui.ffi::click-count
                             cl-gpui.ffi::modifiers
                             cl-gpui.ffi::hovered
                             cl-gpui.ffi::key
                             cl-gpui.ffi::key-char)
                            ptr (:struct cl-gpui.ffi:gpui-event-t))
    (make-event
     :kind (%decode-event-kind cl-gpui.ffi::kind)
     :x cl-gpui.ffi::x
     :y cl-gpui.ffi::y
     :delta-x cl-gpui.ffi::delta-x
     :delta-y cl-gpui.ffi::delta-y
     :button (%decode-button cl-gpui.ffi::button)
     :click-count cl-gpui.ffi::click-count
     :modifiers (%decode-modifiers cl-gpui.ffi::modifiers)
     :hovered-p (not (zerop cl-gpui.ffi::hovered))
     :key (unless (cffi:null-pointer-p cl-gpui.ffi::key)
            (cffi:foreign-string-to-lisp cl-gpui.ffi::key :encoding :utf-8))
     :key-char (unless (cffi:null-pointer-p cl-gpui.ffi::key-char)
                 (cffi:foreign-string-to-lisp cl-gpui.ffi::key-char :encoding :utf-8)))))

;;; ---------------------------------------------------------------------------
;;; Pure-Lisp Element Tree Representation
;;; ---------------------------------------------------------------------------

(defstruct element-node
  "Abstract base struct for cl-gpui element tree nodes.")

(defstruct (text-node (:include element-node)
                      (:constructor %make-text-node (content)))
  "A leaf text node."
  (content "" :type string))

(defstruct (div-node (:include element-node)
                     (:constructor %make-div-node (props children)))
  "A styled flex container node."
  (props nil :type list)
  (children nil :type list))

(defun %flatten-children (items)
  "Recursively flatten nested lists of children, omitting NIL and coercing strings/numbers."
  (let ((acc nil))
    (labels ((walk (x)
               (typecase x
                 (null nil)
                 (element-node (push x acc))
                 (string (push (%make-text-node x) acc))
                 (number (push (%make-text-node (princ-to-string x)) acc))
                 (list (dolist (el x) (walk el)))
                 (t (push (%make-text-node (princ-to-string x)) acc)))))
      (dolist (item items) (walk item)))
    (nreverse acc)))

(defun make-text (string-or-format &rest args)
  "Construct a TEXT-NODE. If ARGS are supplied, formats STRING-OR-FORMAT with ARGS."
  (%make-text-node (if args
                       (apply #'format nil string-or-format args)
                       (princ-to-string string-or-format))))

(defun make-div (props &rest children)
  "Construct a DIV-NODE with property list PROPS and flattened CHILDREN."
  (%make-div-node props (%flatten-children children)))

;;; ---------------------------------------------------------------------------
;;; Lowering Pure-Lisp Element Trees to Rust GpuiNode* Pointers
;;; ---------------------------------------------------------------------------

(defun %apply-color-fn (fn ptr spec)
  (when spec
    (let ((c (coerce-color spec)))
      (funcall fn ptr (color-r c) (color-g c) (color-b c) (color-a c)))))

(defun %apply-length-fn (fn ptr spec)
  (when spec
    (let ((len (coerce-length spec)))
      (funcall fn ptr (length-spec-tag len) (length-spec-value len)))))

(defun %apply-div-props (ptr props register-callback)
  (let ((p nil) (px nil) (py nil) (pt nil) (pr nil) (pb nil) (pl nil)
        (m nil) (mx nil) (my nil) (mt nil) (mr nil) (mb nil) (ml nil)
        (bw nil) (bt nil) (br nil) (bb nil) (bl nil)
        (top nil) (right nil) (bottom nil) (left nil)
        (overflow-x nil) (overflow-y nil))
    (loop for (key val) on props by #'cddr
          when val do
            (case key
              (:id nil) ;; handled at node creation
              ;; Flex
              (:flex
               (cond
                 ((eq val t) (cl-gpui.ffi:%gpui-node-flex ptr t))
                 ((eq val :1)
                  (cl-gpui.ffi:%gpui-node-flex ptr t)
                  (cl-gpui.ffi:%gpui-node-flex-1 ptr))
                 (t
                  (cl-gpui.ffi:%gpui-node-flex-direction ptr (%encode-flex-direction val)))))
              (:flex-direction
               (cl-gpui.ffi:%gpui-node-flex-direction ptr (%encode-flex-direction val)))
              (:flex-wrap
               (cl-gpui.ffi:%gpui-node-flex-wrap ptr (not (null val))))
              (:flex-grow
               (cl-gpui.ffi:%gpui-node-flex-grow ptr (%float val)))
              (:flex-shrink
               (cl-gpui.ffi:%gpui-node-flex-shrink ptr (%float val)))
              (:flex-1
               (when val (cl-gpui.ffi:%gpui-node-flex-1 ptr)))
              ((:justify :justify-content)
               (cl-gpui.ffi:%gpui-node-justify-content ptr (%encode-justify val)))
              ((:items :align-items)
               (cl-gpui.ffi:%gpui-node-align-items ptr (%encode-align val)))
              ((:self :align-self)
               (cl-gpui.ffi:%gpui-node-align-self ptr (%encode-align val)))
              (:gap (cl-gpui.ffi:%gpui-node-gap ptr (%float val)))
              (:gap-x (cl-gpui.ffi:%gpui-node-gap-x ptr (%float val)))
              (:gap-y (cl-gpui.ffi:%gpui-node-gap-y ptr (%float val)))

              ;; Sizing
              (:size
               (%apply-length-fn #'cl-gpui.ffi:%gpui-node-width ptr val)
               (%apply-length-fn #'cl-gpui.ffi:%gpui-node-height ptr val))
              ((:w :width) (%apply-length-fn #'cl-gpui.ffi:%gpui-node-width ptr val))
              ((:h :height) (%apply-length-fn #'cl-gpui.ffi:%gpui-node-height ptr val))
              ((:min-w :min-width) (%apply-length-fn #'cl-gpui.ffi:%gpui-node-min-width ptr val))
              ((:max-w :max-width) (%apply-length-fn #'cl-gpui.ffi:%gpui-node-max-width ptr val))
              ((:min-h :min-height) (%apply-length-fn #'cl-gpui.ffi:%gpui-node-min-height ptr val))
              ((:max-h :max-height) (%apply-length-fn #'cl-gpui.ffi:%gpui-node-max-height ptr val))

              ;; Spacing (collected so shorthand + per-side combine cleanly)
              ((:p :padding) (setf p val))
              (:px (setf px val))
              (:py (setf py val))
              (:pt (setf pt val))
              (:pr (setf pr val))
              (:pb (setf pb val))
              (:pl (setf pl val))
              ((:m :margin) (setf m val))
              (:mx (setf mx val))
              (:my (setf my val))
              (:mt (setf mt val))
              (:mr (setf mr val))
              (:mb (setf mb val))
              (:ml (setf ml val))

              ;; Positioning
              (:position (cl-gpui.ffi:%gpui-node-position ptr (%encode-position val)))
              (:top (setf top (%float val)))
              (:right (setf right (%float val)))
              (:bottom (setf bottom (%float val)))
              (:left (setf left (%float val)))

              ;; Appearance
              ((:bg :background) (%apply-color-fn #'cl-gpui.ffi:%gpui-node-bg ptr val))
              ((:color :text-color) (%apply-color-fn #'cl-gpui.ffi:%gpui-node-text-color ptr val))
              ((:border :border-width) (setf bw val))
              (:border-t (setf bt val))
              (:border-r (setf br val))
              (:border-b (setf bb val))
              (:border-l (setf bl val))
              (:border-color (%apply-color-fn #'cl-gpui.ffi:%gpui-node-border-color ptr val))
              (:border-dashed (cl-gpui.ffi:%gpui-node-border-dashed ptr (not (null val))))
              ((:rounded :radius :border-radius)
               (multiple-value-bind (tl tr rbr bl) (%expand-corners val)
                 (cl-gpui.ffi:%gpui-node-rounded ptr tl tr rbr bl)))
              (:opacity (cl-gpui.ffi:%gpui-node-opacity ptr (%float val)))
              (:shadow (cl-gpui.ffi:%gpui-node-shadow ptr (%encode-shadow val)))
              (:cursor (cl-gpui.ffi:%gpui-node-cursor ptr (%encode-cursor val)))
              (:overflow (setf overflow-x val overflow-y val))
              (:overflow-x (setf overflow-x val))
              (:overflow-y (setf overflow-y val))

              ;; Typography
              (:text-size (cl-gpui.ffi:%gpui-node-text-size ptr (%encode-text-size val)))
              (:font-weight (cl-gpui.ffi:%gpui-node-font-weight ptr (%encode-font-weight val)))
              (:font-family (cl-gpui.ffi:%gpui-node-font-family ptr (princ-to-string val)))
              (:text-align (cl-gpui.ffi:%gpui-node-text-align ptr (%encode-text-align val)))
              (:line-height (cl-gpui.ffi:%gpui-node-line-height ptr (%float val)))

              ;; Interactive state styles (nested or flat)
              (:hover
               (loop for (hk hv) on val by #'cddr
                     when hv do
                       (ecase hk
                         ((:bg :background)
                          (%apply-color-fn #'cl-gpui.ffi:%gpui-node-hover-bg ptr hv))
                         ((:color :text-color)
                          (%apply-color-fn #'cl-gpui.ffi:%gpui-node-hover-text-color ptr hv))
                         (:border-color
                          (%apply-color-fn #'cl-gpui.ffi:%gpui-node-hover-border-color ptr hv)))))
              (:hover-bg (%apply-color-fn #'cl-gpui.ffi:%gpui-node-hover-bg ptr val))
              ((:hover-color :hover-text-color)
               (%apply-color-fn #'cl-gpui.ffi:%gpui-node-hover-text-color ptr val))
              (:hover-border-color
               (%apply-color-fn #'cl-gpui.ffi:%gpui-node-hover-border-color ptr val))
              (:active
               (loop for (ak av) on val by #'cddr
                     when av do
                       (ecase ak
                         ((:bg :background)
                          (%apply-color-fn #'cl-gpui.ffi:%gpui-node-active-bg ptr av))
                         (:opacity
                          (cl-gpui.ffi:%gpui-node-active-opacity ptr (%float av))))))
              (:active-bg (%apply-color-fn #'cl-gpui.ffi:%gpui-node-active-bg ptr val))
              (:active-opacity (cl-gpui.ffi:%gpui-node-active-opacity ptr (%float val)))

              ;; Event handlers
              (:on-click
               (cl-gpui.ffi:%gpui-node-on-click ptr (funcall register-callback val)))
              (:on-mouse-down
               (cl-gpui.ffi:%gpui-node-on-mouse-down ptr (funcall register-callback val)))
              (:on-mouse-up
               (cl-gpui.ffi:%gpui-node-on-mouse-up ptr (funcall register-callback val)))
              (:on-hover
               (cl-gpui.ffi:%gpui-node-on-hover ptr (funcall register-callback val)))
              (:on-key-down
               (cl-gpui.ffi:%gpui-node-on-key-down ptr (funcall register-callback val)))
              (:on-scroll
               (cl-gpui.ffi:%gpui-node-on-scroll ptr (funcall register-callback val)))
              (otherwise
               (error 'gpui-error :message (format nil "Unknown element property: ~S" key)))))

    ;; Apply aggregated edge/inset/overflow properties
    (multiple-value-bind (et er eb el) (%resolve-edges p px py pt pr pb pl)
      (when et (cl-gpui.ffi:%gpui-node-padding ptr et er eb el)))
    (multiple-value-bind (et er eb el) (%resolve-edges m mx my mt mr mb ml)
      (when et (cl-gpui.ffi:%gpui-node-margin ptr et er eb el)))
    (multiple-value-bind (et er eb el) (%resolve-edges bw nil nil bt br bb bl)
      (when et (cl-gpui.ffi:%gpui-node-border-width ptr et er eb el)))
    (when (or top right bottom left)
      (cl-gpui.ffi:%gpui-node-inset ptr
                                   (not (null top)) (or top 0.0f0)
                                   (not (null right)) (or right 0.0f0)
                                   (not (null bottom)) (or bottom 0.0f0)
                                   (not (null left)) (or left 0.0f0)))
    (when (or overflow-x overflow-y)
      (cl-gpui.ffi:%gpui-node-overflow ptr
                                      (%encode-overflow overflow-x)
                                      (%encode-overflow overflow-y)))))

(defun %lower-node (node register-callback)
  "Lower a pure-Lisp ELEMENT-NODE tree into an owned Rust GpuiNode* pointer.
Frees any partially constructed subtree automatically on non-local exit."
  (etypecase node
    (null (cffi:null-pointer))
    (string (cl-gpui.ffi:%gpui-node-text node))
    (text-node (cl-gpui.ffi:%gpui-node-text (text-node-content node)))
    (div-node
     (let* ((id (getf (div-node-props node) :id))
            (ptr (if id
                     (cffi:with-foreign-string (cstr (princ-to-string id) :encoding :utf-8)
                       (cl-gpui.ffi:%gpui-node-div cstr))
                     (cl-gpui.ffi:%gpui-node-div (cffi:null-pointer))))
            (transferred nil))
       (unwind-protect
            (progn
              (%apply-div-props ptr (div-node-props node) register-callback)
              (dolist (child (div-node-children node))
                (let ((child-ptr (%lower-node child register-callback)))
                  (unless (cffi:null-pointer-p child-ptr)
                    (cl-gpui.ffi:%gpui-node-child ptr child-ptr))))
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))))
