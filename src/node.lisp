(in-package #:cl-gpui)

;;; ---------------------------------------------------------------------------
;;; Events & Propagation Control
;;; ---------------------------------------------------------------------------

(defvar *current-event-actions* nil
  "Bound dynamically during an event handler call to collect propagation flags.")

(defun stop-propagation ()
  "Prevent the current event from bubbling further up the GPUI element tree."
  (when *current-event-actions*
    (setf (car *current-event-actions*)
          (logior (car *current-event-actions*) cl-gpui.ffi:+action-stop-propagation+)))
  t)

(defun prevent-default ()
  "Prevent GPUI's default handling for the current event."
  (when *current-event-actions*
    (setf (car *current-event-actions*)
          (logior (car *current-event-actions*) cl-gpui.ffi:+action-prevent-default+)))
  t)

(defstruct event
  "An input or lifecycle event delivered from GPUI into a Common Lisp handler."
  (kind :unknown :type keyword)
  (x 0.0f0 :type single-float)
  (y 0.0f0 :type single-float)
  (delta-x 0.0f0 :type single-float)
  (delta-y 0.0f0 :type single-float)
  (button :left :type (or null keyword))
  (click-count 0 :type fixnum)
  (modifiers nil :type list)
  (hovered-p nil :type boolean)
  (is-held-p nil :type boolean)
  (prefer-character-input-p nil :type boolean)
  (scroll-is-lines-p nil :type boolean)
  (scroll-phase :moved :type keyword)
  (bounds-x 0.0f0 :type single-float)
  (bounds-y 0.0f0 :type single-float)
  (bounds-width 0.0f0 :type single-float)
  (bounds-height 0.0f0 :type single-float)
  (range-start nil :type (or null integer))
  (range-end nil :type (or null integer))
  (selected-range-start nil :type (or null integer))
  (selected-range-end nil :type (or null integer))
  (appearance :light :type keyword)
  (key nil :type (or null string))
  (key-char nil :type (or null string))
  (text nil :type (or null string))
  (paths nil :type list)
  (drag-value nil))

(defvar *drag-lock* (bt:make-lock "cl-gpui-drag-payloads"))
(defvar *drag-payloads* (make-hash-table :test 'eql))
(defvar *next-drag-payload-id* 0)

(defun %register-drag-payload (value)
  (bt:with-lock-held (*drag-lock*)
    (let ((id (incf *next-drag-payload-id*)))
      ;; Keep drag payload table bounded for long-running sessions.
      (when (> (hash-table-count *drag-payloads*) 512)
        (let ((cutoff (- id 256)))
          (maphash (lambda (k v)
                     (declare (ignore v))
                     (when (< k cutoff)
                       (remhash k *drag-payloads*)))
                   *drag-payloads*)))
      (setf (gethash id *drag-payloads*) value)
      id)))

(defun %lookup-drag-payload (id)
  (bt:with-lock-held (*drag-lock*)
    (gethash id *drag-payloads*)))

(defun %clear-drag-payloads ()
  (bt:with-lock-held (*drag-lock*)
    (clrhash *drag-payloads*)))

(defun shift-p (ev) (not (null (member :shift (event-modifiers ev)))))
(defun control-p (ev) (not (null (member :control (event-modifiers ev)))))
(defun alt-p (ev) (not (null (member :alt (event-modifiers ev)))))
(defun platform-p (ev) (not (null (member :platform (event-modifiers ev)))))
(defun function-p (ev) (not (null (member :function (event-modifiers ev)))))

(defun %split-nonempty-lines (text)
  (when (and text (plusp (length text)))
    (let ((result nil)
          (start 0)
          (len (length text)))
      (loop for i from 0 to len
            when (or (= i len) (char= (char text i) #\Newline))
              do (when (> i start)
                   (push (subseq text start i) result))
                 (setf start (1+ i)))
      (nreverse result))))

(defun %decode-event-kind (code)
  (case code
    (#.cl-gpui.ffi:+event-click+ :click)
    (#.cl-gpui.ffi:+event-mouse-down+ :mouse-down)
    (#.cl-gpui.ffi:+event-mouse-up+ :mouse-up)
    (#.cl-gpui.ffi:+event-hover+ :hover)
    (#.cl-gpui.ffi:+event-key-down+ :key-down)
    (#.cl-gpui.ffi:+event-scroll+ :scroll)
    (#.cl-gpui.ffi:+event-key-up+ :key-up)
    (#.cl-gpui.ffi:+event-mouse-move+ :mouse-move)
    (#.cl-gpui.ffi:+event-modifiers-changed+ :modifiers-changed)
    (#.cl-gpui.ffi:+event-focus-in+ :focus-in)
    (#.cl-gpui.ffi:+event-focus-out+ :focus-out)
    (#.cl-gpui.ffi:+event-bounds-changed+ :bounds-changed)
    (#.cl-gpui.ffi:+event-text-input+ :text-input)
    (#.cl-gpui.ffi:+event-text-mark+ :text-mark)
    (#.cl-gpui.ffi:+event-appearance-changed+ :appearance-changed)
    (#.cl-gpui.ffi:+event-file-drop+ :file-drop)
    (#.cl-gpui.ffi:+event-drop+ :drop)
    (otherwise :unknown)))

(defun %decode-button (code)
  (case code
    (0 :left)
    (1 :right)
    (2 :middle)
    (3 :navigate)
    (otherwise nil)))

(defun %decode-scroll-phase (code)
  (case code
    (0 :started)
    (1 :moved)
    (2 :ended)
    (3 :cancelled)
    (otherwise :moved)))

(defun %decode-appearance (code)
  (case code
    (0 :light)
    (1 :vibrant-light)
    (2 :dark)
    (3 :vibrant-dark)
    (otherwise :light)))

(defun %decode-modifiers (bits)
  (let ((mods nil))
    (when (plusp (logand bits cl-gpui.ffi:+mod-shift+)) (push :shift mods))
    (when (plusp (logand bits cl-gpui.ffi:+mod-control+)) (push :control mods))
    (when (plusp (logand bits cl-gpui.ffi:+mod-alt+)) (push :alt mods))
    (when (plusp (logand bits cl-gpui.ffi:+mod-platform+)) (push :platform mods))
    (when (plusp (logand bits cl-gpui.ffi:+mod-function+)) (push :function mods))
    (nreverse mods)))

(defun %encode-modifiers (mods)
  (let ((bits 0))
    (dolist (m mods bits)
      (ecase m
        (:shift (setf bits (logior bits cl-gpui.ffi:+mod-shift+)))
        ((:control :ctrl) (setf bits (logior bits cl-gpui.ffi:+mod-control+)))
        ((:alt :option) (setf bits (logior bits cl-gpui.ffi:+mod-alt+)))
        ((:platform :super :cmd :meta) (setf bits (logior bits cl-gpui.ffi:+mod-platform+)))
        ((:function :fn) (setf bits (logior bits cl-gpui.ffi:+mod-function+)))))))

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
                             cl-gpui.ffi::is-held
                             cl-gpui.ffi::prefer-character-input
                             cl-gpui.ffi::scroll-is-lines
                             cl-gpui.ffi::scroll-phase
                             cl-gpui.ffi::bounds-x
                             cl-gpui.ffi::bounds-y
                             cl-gpui.ffi::bounds-w
                             cl-gpui.ffi::bounds-h
                             cl-gpui.ffi::range-start
                             cl-gpui.ffi::range-end
                             cl-gpui.ffi::selected-range-start
                             cl-gpui.ffi::selected-range-end
                             cl-gpui.ffi::appearance
                             cl-gpui.ffi::key
                             cl-gpui.ffi::key-char
                             cl-gpui.ffi::text)
                            ptr (:struct cl-gpui.ffi:gpui-event-t))
    (let* ((kind (%decode-event-kind cl-gpui.ffi::kind))
           (text (unless (cffi:null-pointer-p cl-gpui.ffi::text)
                   (cffi:foreign-string-to-lisp cl-gpui.ffi::text :encoding :utf-8))))
      (make-event
       :kind kind
       :x cl-gpui.ffi::x
       :y cl-gpui.ffi::y
       :delta-x cl-gpui.ffi::delta-x
       :delta-y cl-gpui.ffi::delta-y
       :button (%decode-button cl-gpui.ffi::button)
       :click-count cl-gpui.ffi::click-count
       :modifiers (%decode-modifiers cl-gpui.ffi::modifiers)
       :hovered-p (not (zerop cl-gpui.ffi::hovered))
       :is-held-p (not (zerop cl-gpui.ffi::is-held))
       :prefer-character-input-p (not (zerop cl-gpui.ffi::prefer-character-input))
       :scroll-is-lines-p (not (zerop cl-gpui.ffi::scroll-is-lines))
       :scroll-phase (%decode-scroll-phase cl-gpui.ffi::scroll-phase)
       :bounds-x cl-gpui.ffi::bounds-x
       :bounds-y cl-gpui.ffi::bounds-y
       :bounds-width cl-gpui.ffi::bounds-w
       :bounds-height cl-gpui.ffi::bounds-h
       :range-start (unless (minusp cl-gpui.ffi::range-start) cl-gpui.ffi::range-start)
       :range-end (unless (minusp cl-gpui.ffi::range-end) cl-gpui.ffi::range-end)
       :selected-range-start (unless (minusp cl-gpui.ffi::selected-range-start)
                               cl-gpui.ffi::selected-range-start)
       :selected-range-end (unless (minusp cl-gpui.ffi::selected-range-end)
                             cl-gpui.ffi::selected-range-end)
       :appearance (%decode-appearance cl-gpui.ffi::appearance)
       :key (unless (cffi:null-pointer-p cl-gpui.ffi::key)
              (cffi:foreign-string-to-lisp cl-gpui.ffi::key :encoding :utf-8))
       :key-char (unless (cffi:null-pointer-p cl-gpui.ffi::key-char)
                   (cffi:foreign-string-to-lisp cl-gpui.ffi::key-char :encoding :utf-8))
       :text text
       :paths (when (eq kind :file-drop)
                (%split-nonempty-lines text))
       :drag-value (when (and (eq kind :drop) (not (minusp cl-gpui.ffi::range-start)))
                     (%lookup-drag-payload cl-gpui.ffi::range-start))))))

;;; ---------------------------------------------------------------------------
;;; Pure-Lisp Element Tree Representation
;;; ---------------------------------------------------------------------------

(defstruct element-node
  "Abstract base struct for cl-gpui element tree nodes.")

(defstruct (text-node (:include element-node)
                      (:constructor %make-text-node (content)))
  "A leaf text node."
  (content "" :type string))

(defstruct (styled-text-node (:include element-node)
                             (:constructor %make-styled-text-node))
  "A multi-span styled text node."
  (content "" :type string)
  (runs nil :type list)
  (font-family nil :type (or null string))
  (color :white))

(defstruct (div-node (:include element-node)
                     (:constructor %make-div-node (props children)))
  "A styled flex/grid container node."
  (props nil :type list)
  (children nil :type list))

(defstruct (canvas-node (:include element-node)
                        (:constructor %make-canvas-node (props commands)))
  "A batched 2D GPU canvas node."
  (props nil :type list)
  (commands nil :type list))

(defstruct (child-view-node (:include element-node)
                            (:constructor %make-child-view-node (view &optional props)))
  "A mounted nested CLOS VIEW entity.
When PROPS are supplied (e.g. `:flex-1 t :h :full`), GPUI caches the child view's
subtree via `Entity::cached` and skips re-rendering it until it notifies."
  (view nil)
  (props nil :type list))

(defstruct (uniform-list-node (:include element-node)
                              (:constructor %make-uniform-list-node))
  "A virtualized uniform-height scrollable list."
  (id "cl-gpui-list" :type string)
  (count 0 :type fixnum)
  (item-fn nil)
  (props nil :type list))

(defstruct (anchored-node (:include element-node)
                          (:constructor %make-anchored-node))
  "An overlay positioned relative to window coordinates with automatic viewport fitting."
  (x 0.0f0 :type single-float)
  (y 0.0f0 :type single-float)
  (anchor :top-left :type keyword)
  (deferred-p t :type boolean)
  (priority 1 :type fixnum)
  (child nil))

(defstruct (img-node (:include element-node)
                     (:constructor %make-img-node))
  "An image element loaded from a file path or URL."
  (source "" :type string)
  (object-fit nil :type (or null keyword))
  (props nil :type list))

(defstruct (svg-node (:include element-node)
                     (:constructor %make-svg-node))
  "An SVG vector icon element."
  (path "" :type string)
  (props nil :type list))

(defun %view-p (x)
  (let ((cls (find-class 'view nil)))
    (and cls (typep x cls))))

(defun %flatten-children (items)
  "Recursively flatten nested lists of children, omitting NIL, mounting VIEWs, and coercing text."
  (let ((acc nil))
    (labels ((walk (x)
               (cond
                 ((null x) nil)
                 ((typep x 'element-node) (push x acc))
                 ((%view-p x) (push (%make-child-view-node x) acc))
                 ((stringp x) (push (%make-text-node x) acc))
                 ((numberp x) (push (%make-text-node (princ-to-string x)) acc))
                 ((listp x) (dolist (el x) (walk el)))
                 (t (push (%make-text-node (princ-to-string x)) acc)))))
      (dolist (item items) (walk item)))
    (nreverse acc)))

(defun make-text (string-or-format &rest args)
  "Construct a TEXT-NODE. If ARGS are supplied, formats STRING-OR-FORMAT with ARGS."
  (%make-text-node (if args
                       (apply #'format nil string-or-format args)
                       (princ-to-string string-or-format))))

(defun styled-text (text &key runs font-family (color :white))
  "Construct a STYLED-TEXT-NODE with optional TEXT-RUN-SPEC list RUNS."
  (%make-styled-text-node
   :content (princ-to-string text)
   :runs runs
   :font-family font-family
   :color color))

(defun make-div (props &rest children)
  "Construct a DIV-NODE with property list PROPS and flattened CHILDREN."
  (%make-div-node props (%flatten-children children)))

(defun make-canvas (props &rest commands)
  "Construct a CANVAS-NODE with layout/event PROPS and flattened 2D draw COMMANDS."
  (%make-canvas-node props (%flatten-canvas-commands commands)))

(defun mount (view &rest style-props)
  "Explicitly mount a nested CLOS VIEW instance.
If STYLE-PROPS are provided (e.g. `:flex-1 t :h :full`), enables GPUI `Entity::cached`
subtree caching so unchanged sibling views are skipped during parent redraws."
  (%make-child-view-node view style-props))

(defun make-uniform-list (props item-fn)
  "Construct a UNIFORM-LIST-NODE. PROPS should include :ID and :COUNT plus style props."
  (let ((id (or (getf props :id) "cl-gpui-list"))
        (count (or (getf props :count) 0))
        (style-props (alexandria:remove-from-plist props :id :count)))
    (%make-uniform-list-node
     :id (princ-to-string id)
     :count count
     :item-fn item-fn
     :props style-props)))

(defun make-anchored (props &optional child)
  "Construct an ANCHORED-NODE overlay positioned at (:X :Y) with optional :ANCHOR and :PRIORITY."
  (%make-anchored-node
   :x (%float (or (getf props :x) 0.0f0))
   :y (%float (or (getf props :y) 0.0f0))
   :anchor (or (getf props :anchor) :top-left)
   :deferred-p (getf props :deferred t)
   :priority (or (getf props :priority) 1)
   :child (first (%flatten-children (list child)))))

(defun make-img (props)
  "Construct an IMG-NODE from PROPS containing :SRC (or :SOURCE) and optional :FIT plus style props."
  (let ((src (or (getf props :src) (getf props :source) ""))
        (fit (or (getf props :fit) (getf props :object-fit)))
        (style-props (alexandria:remove-from-plist props :src :source :fit :object-fit)))
    (%make-img-node :source (princ-to-string src)
                    :object-fit fit
                    :props style-props)))

(defun make-svg (props)
  "Construct an SVG-NODE from PROPS containing :PATH plus style props."
  (let ((path (or (getf props :path) ""))
        (style-props (alexandria:remove-from-plist props :path)))
    (%make-svg-node :path (princ-to-string path)
                    :props style-props)))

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
        (overflow-x nil) (overflow-y nil)
        (drag-value-p nil) (drag-value nil) (drag-label nil))
    (loop for (key val) on props by #'cddr
          when val do
            (case key
              (:id nil)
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

              ;; Grid
              (:grid (cl-gpui.ffi:%gpui-node-grid ptr (not (null val))))
              (:grid-cols (cl-gpui.ffi:%gpui-node-grid-cols ptr val))
              (:grid-rows (cl-gpui.ffi:%gpui-node-grid-rows ptr val))
              (:col-span (cl-gpui.ffi:%gpui-node-col-span ptr val))
              (:row-span (cl-gpui.ffi:%gpui-node-row-span ptr val))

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

              ;; Spacing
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

              ;; Positioning & Layering
              (:position (cl-gpui.ffi:%gpui-node-position ptr (%encode-position val)))
              (:top (setf top (%float val)))
              (:right (setf right (%float val)))
              (:bottom (setf bottom (%float val)))
              (:left (setf left (%float val)))
              (:z-index (cl-gpui.ffi:%gpui-node-z-index ptr val))
              (:tab-index (cl-gpui.ffi:%gpui-node-tab-index ptr val))

              ;; Appearance
              ((:bg :background)
               (if (typep val 'linear-gradient-spec)
                   (let ((from (linear-gradient-spec-from val))
                         (to (linear-gradient-spec-to val)))
                     (cl-gpui.ffi:%gpui-node-bg-gradient
                      ptr
                      (linear-gradient-spec-angle val)
                      (color-r from) (color-g from) (color-b from) (color-a from)
                      (linear-gradient-spec-from-pct val)
                      (color-r to) (color-g to) (color-b to) (color-a to)
                      (linear-gradient-spec-to-pct val)))
                   (%apply-color-fn #'cl-gpui.ffi:%gpui-node-bg ptr val)))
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
              (:truncate (cl-gpui.ffi:%gpui-node-truncate ptr (not (null val))))
              (:whitespace
               (cl-gpui.ffi:%gpui-node-whitespace-nowrap ptr (eq val :nowrap)))

              ;; Interactive state styles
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

              ;; Event handlers & Drag-and-Drop
              (:on-click
               (cl-gpui.ffi:%gpui-node-on-click ptr (funcall register-callback val)))
              (:on-mouse-down
               (cl-gpui.ffi:%gpui-node-on-mouse-down ptr (funcall register-callback val)))
              (:on-mouse-up
               (cl-gpui.ffi:%gpui-node-on-mouse-up ptr (funcall register-callback val)))
              (:on-mouse-move
               (cl-gpui.ffi:%gpui-node-on-mouse-move ptr (funcall register-callback val)))
              (:on-hover
               (cl-gpui.ffi:%gpui-node-on-hover ptr (funcall register-callback val)))
              (:on-key-down
               (cl-gpui.ffi:%gpui-node-on-key-down ptr (funcall register-callback val)))
              (:capture-key-down
               (cl-gpui.ffi:%gpui-node-capture-key-down ptr (funcall register-callback val)))
              (:on-key-up
               (cl-gpui.ffi:%gpui-node-on-key-up ptr (funcall register-callback val)))
              (:on-modifiers-changed
               (cl-gpui.ffi:%gpui-node-on-modifiers-changed ptr (funcall register-callback val)))
              (:on-scroll
               (cl-gpui.ffi:%gpui-node-on-scroll ptr (funcall register-callback val)))
              (:on-bounds
               (cl-gpui.ffi:%gpui-node-on-bounds ptr (funcall register-callback val)))
              (:on-file-drop
               (cl-gpui.ffi:%gpui-node-on-file-drop ptr (funcall register-callback val)))
              (:drag-value
               (setf drag-value-p t drag-value val))
              (:drag-label
               (setf drag-label (princ-to-string val)))
              (:on-drop
               (cl-gpui.ffi:%gpui-node-on-drop ptr (funcall register-callback val)))
              (otherwise
               (error 'gpui-error :message (format nil "Unknown element property: ~S" key)))))

    (when drag-value-p
      (let ((pid (%register-drag-payload drag-value)))
        (cl-gpui.ffi:%gpui-node-on-drag ptr pid (or drag-label (princ-to-string drag-value)))))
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

(defun %lower-node (node register-callback &key window-id register-list-callback)
  "Lower a pure-Lisp ELEMENT-NODE tree into an owned Rust GpuiNode* pointer.
Frees any partially constructed subtree automatically on non-local exit."
  (etypecase node
    (null (cffi:null-pointer))
    (string (cl-gpui.ffi:%gpui-node-text node))
    (text-node (cl-gpui.ffi:%gpui-node-text (text-node-content node)))
    (styled-text-node
     (let* ((fg (coerce-color (styled-text-node-color node)))
            (fam (styled-text-node-font-family node))
            (ptr (if fam
                     (cffi:with-foreign-string (c-fam fam :encoding :utf-8)
                       (cl-gpui.ffi:%gpui-node-styled-text
                        (styled-text-node-content node) c-fam
                        (color-r fg) (color-g fg) (color-b fg) (color-a fg)))
                     (cl-gpui.ffi:%gpui-node-styled-text
                      (styled-text-node-content node) (cffi:null-pointer)
                      (color-r fg) (color-g fg) (color-b fg) (color-a fg))))
            (transferred nil))
       (unwind-protect
            (progn
              (%emit-text-runs #'cl-gpui.ffi:%gpui-styled-text-add-run
                               ptr
                               (styled-text-node-content node)
                               (styled-text-node-runs node))
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))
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
                (let ((child-ptr (%lower-node child register-callback
                                              :window-id window-id
                                              :register-list-callback register-list-callback)))
                  (unless (cffi:null-pointer-p child-ptr)
                    (cl-gpui.ffi:%gpui-node-child ptr child-ptr))))
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))
    (canvas-node
     (let* ((id (getf (canvas-node-props node) :id))
            (ptr (if id
                     (cffi:with-foreign-string (cstr (princ-to-string id) :encoding :utf-8)
                       (cl-gpui.ffi:%gpui-node-canvas cstr))
                     (cl-gpui.ffi:%gpui-node-canvas (cffi:null-pointer))))
            (transferred nil))
       (unwind-protect
            (progn
              (%apply-div-props ptr (canvas-node-props node) register-callback)
              (%emit-canvas-commands ptr (canvas-node-commands node))
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))
    (child-view-node
     (let* ((child-view (child-view-node-view node))
            (child-id (%ensure-child-view-mounted child-view window-id))
            (ptr (cl-gpui.ffi:%gpui-node-child-view child-id))
            (props (child-view-node-props node))
            (transferred nil))
       (unwind-protect
            (progn
              (when props
                (%apply-div-props ptr props register-callback))
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))
    (uniform-list-node
     (let* ((cb-id (if register-list-callback
                       (funcall register-list-callback (uniform-list-node-item-fn node))
                       0))
            (ptr (cl-gpui.ffi:%gpui-node-uniform-list
                  (uniform-list-node-id node)
                  (uniform-list-node-count node)
                  cb-id))
            (transferred nil))
       (unwind-protect
            (progn
              (%apply-div-props ptr (uniform-list-node-props node) register-callback)
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))
    (anchored-node
     (let* ((ptr (cl-gpui.ffi:%gpui-node-anchored
                  (anchored-node-x node)
                  (anchored-node-y node)
                  (%encode-anchor (anchored-node-anchor node))
                  (anchored-node-deferred-p node)
                  (anchored-node-priority node)))
            (transferred nil))
       (unwind-protect
            (progn
              (when (anchored-node-child node)
                (let ((child-ptr (%lower-node (anchored-node-child node) register-callback
                                              :window-id window-id
                                              :register-list-callback register-list-callback)))
                  (unless (cffi:null-pointer-p child-ptr)
                    (cl-gpui.ffi:%gpui-node-child ptr child-ptr))))
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))
    (img-node
     (let* ((fit (img-node-object-fit node))
            (ptr (cl-gpui.ffi:%gpui-node-img
                  (img-node-source node)
                  (not (null fit))
                  (if fit (%encode-object-fit fit) 0)))
            (transferred nil))
       (unwind-protect
            (progn
              (%apply-div-props ptr (img-node-props node) register-callback)
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))
    (svg-node
     (let* ((ptr (cl-gpui.ffi:%gpui-node-svg (svg-node-path node)))
            (transferred nil))
       (unwind-protect
            (progn
              (%apply-div-props ptr (svg-node-props node) register-callback)
              (setf transferred t)
              ptr)
         (unless transferred
           (cl-gpui.ffi:%gpui-node-free ptr)))))))
