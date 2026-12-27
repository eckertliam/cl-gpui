(in-package #:cl-gpui)

;;; ---------------------------------------------------------------------------
;;; Reusable Single-Line Text Input View
;;; ---------------------------------------------------------------------------

(defvar *next-text-input-id* 0)

(defvar *text-input-clipboard-reader* #'clipboard-read
  "Function of 0 arguments used by TEXT-INPUT to read clipboard text.")

(defvar *text-input-clipboard-writer* #'clipboard-write
  "Function of 1 argument used by TEXT-INPUT to write clipboard text.")

(defgeneric on-change (view value)
  (:documentation "Called when VIEW's editable value changes due to user input."))

(defgeneric on-submit (view value)
  (:documentation "Called when the user submits VIEW (e.g. pressing Enter in a TEXT-INPUT)."))

(defun %sanitize-single-line (text)
  "Strip line-break characters (CR/LF) from TEXT for single-line input."
  (let ((str (if (stringp text) text (princ-to-string text))))
    (if (not (or (find #\Newline str) (find #\Return str)))
        str
        (with-output-to-string (out)
          (loop for ch across str
                unless (or (char= ch #\Newline) (char= ch #\Return))
                  do (write-char ch out))))))

(defun %word-char-p (ch)
  (or (alphanumericp ch) (char= ch #\_)))

(defun %prev-word-boundary (str index)
  (let ((i (max 0 (min index (length str)))))
    (loop while (and (> i 0) (not (%word-char-p (char str (1- i)))))
          do (decf i))
    (loop while (and (> i 0) (%word-char-p (char str (1- i))))
          do (decf i))
    i))

(defun %next-word-boundary (str index)
  (let ((len (length str))
        (i (max 0 (min index (length str)))))
    (loop while (and (< i len) (not (%word-char-p (char str i))))
          do (incf i))
    (loop while (and (< i len) (%word-char-p (char str i)))
          do (incf i))
    i))

(defun %word-range-at (str index)
  "Return (values start end) covering the word (or non-word run) around INDEX."
  (let ((len (length str)))
    (when (zerop len)
      (return-from %word-range-at (values 0 0)))
    (let* ((probe (min (max 0 index) (1- len)))
           (in-word (%word-char-p (char str probe)))
           (start probe)
           (end (1+ probe)))
      (loop while (and (> start 0)
                       (eq in-word (%word-char-p (char str (1- start)))))
            do (decf start))
      (loop while (and (< end len)
                       (eq in-word (%word-char-p (char str end))))
            do (incf end))
      (values start end))))

(defview text-input ()
  ((element-id :initarg :id :initform nil :accessor text-input-id :reactive nil)
   (value :initarg :value :initform "" :reader text-input-value :accessor %text-input-value :reactive nil)
   (placeholder :initarg :placeholder :initform "" :accessor text-input-placeholder)
   (cursor :initarg :cursor :initform nil :reader text-input-cursor :accessor %text-input-cursor :reactive nil)
   (selection-anchor :initarg :selection-anchor :initform nil :accessor %text-input-selection-anchor :reactive nil)
   (marked-range :initform nil :reader text-input-marked-range :accessor %text-input-marked-range :reactive nil)
   (focused-p :initform nil :reader text-input-focused-p :accessor %text-input-focused-p :reactive nil)
   (on-change :initarg :on-change :initform nil :accessor text-input-on-change :reactive nil)
   (on-submit :initarg :on-submit :initform nil :accessor text-input-on-submit :reactive nil)
   ;; Visual & layout options
   (font-size :initarg :font-size :initform 14 :accessor text-input-font-size)
   (font-family :initarg :font-family :initform nil :accessor text-input-font-family)
   (height :initarg :height :initform 36 :accessor text-input-height)
   (padding-x :initarg :padding-x :initform 10 :accessor text-input-padding-x)
   (bg :initarg :bg :initform :slate-900 :accessor text-input-bg)
   (color :initarg :color :initform :slate-100 :accessor text-input-color)
   (placeholder-color :initarg :placeholder-color :initform :slate-500 :accessor text-input-placeholder-color)
   (border-color :initarg :border-color :initform :slate-700 :accessor text-input-border-color)
   (focus-border-color :initarg :focus-border-color :initform :indigo-500 :accessor text-input-focus-border-color)
   (selection-color :initarg :selection-color :initform (with-alpha :indigo-500 0.45) :accessor text-input-selection-color)
   (caret-color :initarg :caret-color :initform :indigo-400 :accessor text-input-caret-color)
   (rounded :initarg :rounded :initform :md :accessor text-input-rounded)
   ;; Internal layout / pointer drag state
   (bounds-x :initform 0.0f0 :accessor %text-input-bounds-x :reactive nil)
   (bounds-y :initform 0.0f0 :accessor %text-input-bounds-y :reactive nil)
   (bounds-w :initform 0.0f0 :accessor %text-input-bounds-w :reactive nil)
   (bounds-h :initform 0.0f0 :accessor %text-input-bounds-h :reactive nil)
   (scroll-x :initform 0.0f0 :accessor %text-input-scroll-x :reactive nil)
   (dragging-p :initform nil :accessor %text-input-dragging-p :reactive nil))
  (:documentation "Reusable single-line editable text input view.
Supports keyboard focus, cursor movement, mouse and keyboard selection,
insertion/deletion, clipboard shortcuts (Copy/Cut/Paste/Select All),
Unicode text, and bidirectional OS IME composition."))

(defmethod initialize-instance :after ((input text-input) &key)
  (unless (text-input-id input)
    (setf (text-input-id input)
          (format nil "cl-gpui-text-input-~D" (incf *next-text-input-id*))))
  (let* ((clean (%sanitize-single-line (or (%text-input-value input) "")))
         (len (length clean)))
    (setf (%text-input-value input) clean
          (%text-input-cursor input)
          (if (integerp (%text-input-cursor input))
              (max 0 (min (%text-input-cursor input) len))
              len))
    (when (integerp (%text-input-selection-anchor input))
      (setf (%text-input-selection-anchor input)
            (max 0 (min (%text-input-selection-anchor input) len))))))

(defun make-text-input (&rest initargs &key id value placeholder on-change on-submit
                                         font-size font-family height padding-x
                                         bg color placeholder-color border-color
                                         focus-border-color selection-color
                                         caret-color rounded)
  "Construct a reusable single-line TEXT-INPUT view."
  (declare (ignore id value placeholder on-change on-submit font-size font-family
                   height padding-x bg color placeholder-color border-color
                   focus-border-color selection-color caret-color rounded))
  (apply #'make-instance 'text-input initargs))

(defmethod on-change ((input text-input) value)
  (when (text-input-on-change input)
    (funcall (text-input-on-change input) value)))

(defmethod on-submit ((input text-input) value)
  (when (text-input-on-submit input)
    (funcall (text-input-on-submit input) value)))

;;; ---------------------------------------------------------------------------
;;; Selection, Value Accessors & Programmatic Editing Helpers
;;; ---------------------------------------------------------------------------

(defun %clamp-index (input idx)
  (max 0 (min idx (length (%text-input-value input)))))

(defun text-input-selection (input)
  "Return (values start end) in Lisp character indices when INPUT has a non-empty
selection, or NIL otherwise."
  (check-type input text-input)
  (let ((anchor (%text-input-selection-anchor input))
        (cursor (%text-input-cursor input)))
    (when (and anchor (/= anchor cursor))
      (values (min anchor cursor) (max anchor cursor)))))

(defun text-input-selected-text (input)
  "Return the currently selected substring of INPUT, or \"\" if no selection is active."
  (check-type input text-input)
  (multiple-value-bind (start end) (text-input-selection input)
    (if start
        (subseq (%text-input-value input) start end)
        "")))

(defun text-input-marked-text (input)
  "Return the currently active IME marked/composing substring of INPUT, or \"\"."
  (check-type input text-input)
  (let ((mr (%text-input-marked-range input)))
    (if mr
        (subseq (%text-input-value input)
                (%clamp-index input (car mr))
                (%clamp-index input (cdr mr)))
        "")))

(defmethod (setf text-input-value) (new-value (input text-input))
  (let* ((clean (%sanitize-single-line (or new-value "")))
         (len (length clean)))
    (setf (%text-input-value input) clean
          (%text-input-cursor input) len
          (%text-input-selection-anchor input) nil
          (%text-input-marked-range input) nil
          (%text-input-scroll-x input) 0.0f0)
    (%sync-text-input-ime-bounds input)
    (notify input)
    clean))

(defun text-input-select-all (input)
  "Select the entire value of INPUT."
  (check-type input text-input)
  (let ((len (length (%text-input-value input))))
    (setf (%text-input-marked-range input) nil
          (%text-input-selection-anchor input) (if (plusp len) 0 nil)
          (%text-input-cursor input) len)
    (%sync-text-input-scroll input)
    (%sync-text-input-ime-bounds input)
    (notify input))
  input)

(defun text-input-clear (input)
  "Clear INPUT's value, selection, and marked IME state."
  (check-type input text-input)
  (setf (text-input-value input) "")
  input)

(defun %replace-char-range (input start end replacement
                            &key mark-p selected-range (fire-change-p t))
  "Splice sanitized single-line REPLACEMENT into [START, END) of INPUT's value.
When SELECTED-RANGE is a cons (SEL-START . SEL-END) of character offsets relative
to REPLACEMENT, position the selection/caret accordingly; otherwise place the
caret at the end of REPLACEMENT with no selection."
  (let* ((old (%text-input-value input))
         (len (length old))
         (s (max 0 (min start len)))
         (e (max s (min end len)))
         (clean (%sanitize-single-line (or replacement "")))
         (clean-len (length clean))
         (new-val (concatenate 'string
                               (subseq old 0 s)
                               clean
                               (subseq old e)))
         (end-pos (+ s clean-len))
         (sel-start (if selected-range
                        (+ s (max 0 (min (car selected-range) clean-len)))
                        end-pos))
         (sel-end (if selected-range
                      (+ s (max (max 0 (min (car selected-range) clean-len))
                                (min (cdr selected-range) clean-len)))
                      end-pos))
         (changed-p (not (string= old new-val))))
    (setf (%text-input-value input) new-val
          (%text-input-cursor input) sel-end
          (%text-input-selection-anchor input) (if (< sel-start sel-end) sel-start nil)
          (%text-input-marked-range input)
          (if (and mark-p (plusp clean-len))
              (cons s end-pos)
              nil))
    (%sync-text-input-scroll input)
    (%sync-text-input-ime-bounds input)
    (notify input)
    (when (and fire-change-p changed-p)
      (on-change input new-val))
    new-val))

(defun text-input-insert (input string)
  "Insert STRING at INPUT's cursor (or replace the active selection/marked range).
Fires ON-CHANGE if the value changes."
  (check-type input text-input)
  (let ((mr (%text-input-marked-range input)))
    (multiple-value-bind (sel-start sel-end) (text-input-selection input)
      (cond
        (mr (%replace-char-range input (car mr) (cdr mr) string))
        (sel-start (%replace-char-range input sel-start sel-end string))
        (t (%replace-char-range input (%text-input-cursor input) (%text-input-cursor input) string))))))

;;; ---------------------------------------------------------------------------
;;; Text Measurement, Scrolling & IME Geometry Helpers
;;; ---------------------------------------------------------------------------

(defun %text-input-measure-x (input char-index)
  "Return horizontal pixel offset of CHAR-INDEX within INPUT's value."
  (let* ((str (%text-input-value input))
         (idx (%clamp-index input char-index))
         (fs (%float (text-input-font-size input))))
    (if (zerop idx)
        0.0f0
        (if (and (running-p) (view-window-id input))
            (handler-case
                (text-x-for-index str idx
                                  :window (view-window-id input)
                                  :font-family (or (text-input-font-family input) "")
                                  :font-size fs)
              (gpui-error () (* (%float idx) fs 0.6f0)))
            (* (%float idx) fs 0.6f0)))))

(defun %text-input-index-for-x (input x)
  "Return Lisp character index in INPUT's value closest to local pixel offset X."
  (let* ((str (%text-input-value input))
         (len (length str))
         (fs (%float (text-input-font-size input))))
    (cond
      ((or (zerop len) (<= x 0.0f0)) 0)
      ((and (running-p) (view-window-id input))
       (handler-case
           (text-index-for-x str x
                             :window (view-window-id input)
                             :font-family (or (text-input-font-family input) "")
                             :font-size fs)
         (gpui-error () (max 0 (min len (round (/ x (* fs 0.6f0))))))))
      (t (max 0 (min len (round (/ x (* fs 0.6f0)))))))))

(defun %text-input-line-height (input)
  (let ((fs (%float (text-input-font-size input))))
    (if (and (running-p) (view-window-id input))
        (handler-case
            (multiple-value-bind (w asc desc lh)
                (measure-text "Mg"
                              :window (view-window-id input)
                              :font-family (or (text-input-font-family input) "")
                              :font-size fs)
              (declare (ignore w asc desc))
              (if (> lh 0.0f0) lh (* fs 1.3f0)))
          (gpui-error () (* fs 1.3f0)))
        (* fs 1.3f0))))

(defun %text-input-viewport-width (input)
  (let ((bw (%text-input-bounds-w input)))
    (if (> bw 0.0f0) bw 0.0f0)))

(defun %sync-text-input-scroll (input)
  (let ((vw (%text-input-viewport-width input)))
    (when (> vw 0.0f0)
      (let* ((cx (%text-input-measure-x input (%text-input-cursor input)))
             (total-w (%text-input-measure-x input (length (%text-input-value input))))
             (sx (%text-input-scroll-x input))
             (margin 4.0f0))
        (cond
          ((<= total-w (- vw margin))
           (setf sx 0.0f0))
          ((< cx sx)
           (setf sx (max 0.0f0 (- cx margin))))
          ((> cx (+ sx (- vw margin)))
           (setf sx (max 0.0f0 (- cx (- vw margin))))))
        (setf (%text-input-scroll-x input) sx)))))

(defun %sync-text-input-ime-bounds (input)
  (when (and (running-p) (%view-id input) (> (%text-input-bounds-h input) 0.0f0))
    (let* ((bx (%text-input-bounds-x input))
           (by (%text-input-bounds-y input))
           (bh (%text-input-bounds-h input))
           (lh (%text-input-line-height input))
           (caret-y (max 0.0f0 (/ (- bh lh) 2.0f0)))
           (cx (- (%text-input-measure-x input (%text-input-cursor input))
                  (%text-input-scroll-x input))))
      (set-ime-cursor-bounds input
                             (+ bx (max 0.0f0 cx))
                             (+ by caret-y)
                             2.0f0
                             lh))))

;;; ---------------------------------------------------------------------------
;;; Cursor Movement, Deletion & Clipboard Actions
;;; ---------------------------------------------------------------------------

(defun %move-cursor (input target-index &key extend-selection)
  (let ((idx (%clamp-index input target-index)))
    (setf (%text-input-marked-range input) nil)
    (if extend-selection
        (unless (%text-input-selection-anchor input)
          (setf (%text-input-selection-anchor input) (%text-input-cursor input)))
        (setf (%text-input-selection-anchor input) nil))
    (setf (%text-input-cursor input) idx)
    (when (and (%text-input-selection-anchor input)
               (= (%text-input-selection-anchor input) (%text-input-cursor input)))
      (setf (%text-input-selection-anchor input) nil))
    (%sync-text-input-scroll input)
    (%sync-text-input-ime-bounds input)
    (notify input)))

(defun %delete-selection-or-range (input start end)
  (multiple-value-bind (sel-start sel-end) (text-input-selection input)
    (if sel-start
        (%replace-char-range input sel-start sel-end "")
        (when (< start end)
          (%replace-char-range input start end "")))))

(defun %read-clipboard-safe ()
  (if (and (eq *text-input-clipboard-reader* #'clipboard-read)
           (not (running-p)))
      nil
      (funcall *text-input-clipboard-reader*)))

(defun %write-clipboard-safe (text)
  (if (and (eq *text-input-clipboard-writer* #'clipboard-write)
           (not (running-p)))
      nil
      (funcall *text-input-clipboard-writer* text)))

(defun %copy-selection (input)
  (let ((sel (text-input-selected-text input)))
    (when (plusp (length sel))
      (%write-clipboard-safe sel)
      t)))

(defun %cut-selection (input)
  (multiple-value-bind (sel-start sel-end) (text-input-selection input)
    (when sel-start
      (%write-clipboard-safe (subseq (%text-input-value input) sel-start sel-end))
      (%replace-char-range input sel-start sel-end "")
      t)))

(defun %paste-clipboard (input)
  (let ((clip (%read-clipboard-safe)))
    (when (and (stringp clip) (plusp (length clip)))
      (text-input-insert input clip)
      t)))

(defun %handle-text-input-key-down (input ev)
  "Handle navigation, editing, selection, clipboard, and submit keys for INPUT.
Returns T (and stops propagation) when handled; returns NIL for printable keys
so GPUI forwards them through EntityInputHandler (IME / Unicode input)."
  (let* ((key (string-downcase (or (event-key ev) "")))
         (shift (shift-p ev))
         (ctrl (control-p ev))
         (alt (alt-p ev))
         (cmd (platform-p ev))
         (shortcut (or cmd #-darwin ctrl))
         (word-mod (or alt #-darwin ctrl))
         (str (%text-input-value input))
         (len (length str))
         (cur (%text-input-cursor input))
         (handled t))
    (cond
      ;; Select All (Cmd+A on all platforms, Ctrl+A on Linux/Windows)
      ((and shortcut (not alt) (string= key "a"))
       (text-input-select-all input))

      ;; Copy (Cmd+C / Ctrl+C)
      ((and shortcut (not alt) (string= key "c"))
       (%copy-selection input))

      ;; Cut (Cmd+X / Ctrl+X)
      ((and shortcut (not alt) (string= key "x"))
       (%cut-selection input))

      ;; Paste (Cmd+V / Ctrl+V)
      ((and shortcut (not alt) (string= key "v"))
       (%paste-clipboard input))

      ;; macOS Emacs-style Control shortcuts (when Cmd is not held)
      #+darwin
      ((and ctrl (not cmd) (not alt) (string= key "a"))
       (%move-cursor input 0 :extend-selection shift))
      #+darwin
      ((and ctrl (not cmd) (not alt) (string= key "e"))
       (%move-cursor input len :extend-selection shift))
      #+darwin
      ((and ctrl (not cmd) (not alt) (string= key "b"))
       (%move-cursor input (1- cur) :extend-selection shift))
      #+darwin
      ((and ctrl (not cmd) (not alt) (string= key "f"))
       (%move-cursor input (1+ cur) :extend-selection shift))
      #+darwin
      ((and ctrl (not cmd) (not alt) (string= key "k"))
       (%delete-selection-or-range input cur len))
      #+darwin
      ((and ctrl (not cmd) (not alt) (string= key "u"))
       (%delete-selection-or-range input 0 cur))
      #+darwin
      ((and ctrl (not cmd) (not alt) (string= key "d"))
       (%delete-selection-or-range input cur (min len (1+ cur))))
      #+darwin
      ((and ctrl (not cmd) (not alt) (string= key "h"))
       (%delete-selection-or-range input (max 0 (1- cur)) cur))

      ;; Left arrow
      ((string= key "left")
       (cond
         (cmd (%move-cursor input 0 :extend-selection shift))
         (word-mod (%move-cursor input (%prev-word-boundary str cur) :extend-selection shift))
         ((and (not shift) (text-input-selection input))
          (multiple-value-bind (sel-start sel-end) (text-input-selection input)
            (declare (ignore sel-end))
            (%move-cursor input sel-start :extend-selection nil)))
         (t (%move-cursor input (1- cur) :extend-selection shift))))

      ;; Right arrow
      ((string= key "right")
       (cond
         (cmd (%move-cursor input len :extend-selection shift))
         (word-mod (%move-cursor input (%next-word-boundary str cur) :extend-selection shift))
         ((and (not shift) (text-input-selection input))
          (multiple-value-bind (sel-start sel-end) (text-input-selection input)
            (declare (ignore sel-start))
            (%move-cursor input sel-end :extend-selection nil)))
         (t (%move-cursor input (1+ cur) :extend-selection shift))))

      ;; Home / End
      ((string= key "home")
       (%move-cursor input 0 :extend-selection shift))
      ((string= key "end")
       (%move-cursor input len :extend-selection shift))

      ;; Backspace
      ((string= key "backspace")
       (cond
         ((text-input-selection input)
          (%delete-selection-or-range input cur cur))
         (cmd
          (%delete-selection-or-range input 0 cur))
         (word-mod
          (%delete-selection-or-range input (%prev-word-boundary str cur) cur))
         (t
          (%delete-selection-or-range input (max 0 (1- cur)) cur))))

      ;; Forward Delete
      ((string= key "delete")
       (cond
         ((text-input-selection input)
          (%delete-selection-or-range input cur cur))
         (cmd
          (%delete-selection-or-range input cur len))
         (word-mod
          (%delete-selection-or-range input cur (%next-word-boundary str cur)))
         (t
          (%delete-selection-or-range input cur (min len (1+ cur))))))

      ;; Enter / Return: commit active IME composition or submit
      ((or (string= key "enter") (string= key "return"))
       (if (%text-input-marked-range input)
           (progn
             (setf (%text-input-marked-range input) nil)
             (notify input))
           (on-submit input (%text-input-value input))))

      ;; Escape: cancel IME composition or clear active selection
      ((string= key "escape")
       (cond
         ((%text-input-marked-range input)
          (let ((mr (%text-input-marked-range input)))
            (%replace-char-range input (car mr) (cdr mr) "")))
         ((text-input-selection input)
          (setf (%text-input-selection-anchor input) nil)
          (notify input))
         (t
          (setf handled nil))))

      (t
       (setf handled nil)))
    (when handled
      (stop-propagation))
    handled))

;;; ---------------------------------------------------------------------------
;;; Lifecycle, Focus, Mouse & Bidirectional OS IME Methods
;;; ---------------------------------------------------------------------------

(defmethod on-mount ((input text-input) window)
  (declare (ignore window))
  (when (running-p)
    (enable-text-input input :enabled t))
  (%sync-text-input-ime-bounds input))

(defmethod on-focus ((input text-input))
  (setf (%text-input-focused-p input) t)
  (%sync-text-input-ime-bounds input)
  (notify input))

(defmethod on-blur ((input text-input))
  (setf (%text-input-focused-p input) nil
        (%text-input-dragging-p input) nil
        (%text-input-marked-range input) nil)
  (notify input))

(defun %ime-target-char-range (input range-start range-end)
  "Resolve an incoming IME UTF-16 range (or NIL) into Lisp char indices (values start end)."
  (let ((str (%text-input-value input))
        (mr (%text-input-marked-range input)))
    (cond
      ((and (integerp range-start) (integerp range-end)
            (>= range-start 0) (>= range-end range-start))
       (values (%utf16-index-to-char-index str range-start)
               (%utf16-index-to-char-index str range-end)))
      (mr
       (values (%clamp-index input (car mr))
               (%clamp-index input (cdr mr))))
      ((text-input-selection input)
       (text-input-selection input))
      (t
       (let ((c (%text-input-cursor input)))
         (values c c))))))

(defmethod on-text-input ((input text-input) text &key range-start range-end)
  (multiple-value-bind (s e) (%ime-target-char-range input range-start range-end)
    (%replace-char-range input s e (or text "") :mark-p nil :fire-change-p t)))

(defmethod on-text-mark ((input text-input) text
                         &key range-start range-end
                              selected-range-start selected-range-end)
  (let ((str (or text "")))
    (if (and (zerop (length str))
             (null range-start) (null range-end)
             (null selected-range-start) (null selected-range-end))
        ;; unmark_text: commit marked span in-place by clearing marked-range
        (when (%text-input-marked-range input)
          (setf (%text-input-marked-range input) nil)
          (notify input))
        (multiple-value-bind (s e) (%ime-target-char-range input range-start range-end)
          (let* ((clean (%sanitize-single-line str))
                 (sel-pair
                   (when (and (integerp selected-range-start)
                              (integerp selected-range-end)
                              (>= selected-range-start 0)
                              (>= selected-range-end selected-range-start))
                     (cons (%utf16-index-to-char-index clean selected-range-start)
                           (%utf16-index-to-char-index clean selected-range-end)))))
            (%replace-char-range input s e clean
                                 :mark-p t
                                 :selected-range sel-pair
                                 :fire-change-p t))))))

(defmethod selected-text-range ((input text-input))
  (let* ((str (%text-input-value input))
         (anchor (%text-input-selection-anchor input))
         (cur (%text-input-cursor input))
         (start-c (if anchor (min anchor cur) cur))
         (end-c (if anchor (max anchor cur) cur))
         (reversed (and anchor (< cur anchor))))
    (values (%char-index-to-utf16-index str start-c)
            (%char-index-to-utf16-index str end-c)
            reversed)))

(defmethod marked-text-range ((input text-input))
  (let ((mr (%text-input-marked-range input)))
    (if mr
        (let ((str (%text-input-value input)))
          (values (%char-index-to-utf16-index str (car mr))
                  (%char-index-to-utf16-index str (cdr mr))
                  t))
        ;; Explicitly report "no marked range" so Rust does not fall back
        ;; to stale native marked_text after Lisp-side cancel/commit/clear.
        (values nil nil t))))

(defmethod text-for-range ((input text-input) start end)
  (let* ((str (%text-input-value input))
         (cs (%utf16-index-to-char-index str (max 0 start)))
         (ce (%utf16-index-to-char-index str (max start end))))
    (values (subseq str cs ce)
            (%char-index-to-utf16-index str cs)
            (%char-index-to-utf16-index str ce))))

(defmethod bounds-for-range ((input text-input) start end element-x element-y element-w element-h)
  (declare (ignore element-w))
  (let* ((str (%text-input-value input))
         (cs (%utf16-index-to-char-index str (max 0 start)))
         (ce (%utf16-index-to-char-index str (max start end)))
         (has-canvas-bounds (> (%text-input-bounds-w input) 0.0f0))
         (bx (if has-canvas-bounds
                 (%text-input-bounds-x input)
                 (+ (%float element-x) (%float (text-input-padding-x input)))))
         (by (if has-canvas-bounds (%text-input-bounds-y input) (%float element-y)))
         (bh (if has-canvas-bounds (%text-input-bounds-h input) (%float element-h)))
         (sx (%text-input-scroll-x input))
         (x1 (- (%text-input-measure-x input cs) sx))
         (x2 (- (%text-input-measure-x input ce) sx))
         (lh (%text-input-line-height input))
         (cy (max 0.0f0 (/ (- bh lh) 2.0f0))))
    (values (+ bx (max 0.0f0 x1))
            (+ by cy)
            (max 2.0f0 (- x2 x1))
            lh)))

(defmethod character-index-for-point ((input text-input) x y)
  (declare (ignore y))
  (let* ((str (%text-input-value input))
         (local-x (+ (- (%float x) (%text-input-bounds-x input))
                     (%text-input-scroll-x input)))
         (char-idx (%text-input-index-for-x input local-x)))
    (%char-index-to-utf16-index str char-idx)))

(defun %handle-text-input-mouse-down (input ev)
  (when (and (running-p) (view-window-id input))
    (focus-view (view-window-id input) input))
  (let* ((local-x (+ (- (%float (event-x ev)) (%text-input-bounds-x input))
                     (%text-input-scroll-x input)))
         (idx (%text-input-index-for-x input local-x))
         (clicks (or (event-click-count ev) 1)))
    (setf (%text-input-marked-range input) nil)
    (cond
      ((>= clicks 3)
       (text-input-select-all input)
       (setf (%text-input-dragging-p input) nil))
      ((= clicks 2)
       (multiple-value-bind (ws we) (%word-range-at (%text-input-value input) idx)
         (setf (%text-input-selection-anchor input) (if (< ws we) ws nil)
               (%text-input-cursor input) we
               (%text-input-dragging-p input) nil)
         (%sync-text-input-scroll input)
         (%sync-text-input-ime-bounds input)
         (notify input)))
      (t
       (setf (%text-input-dragging-p input) t)
       (%move-cursor input idx :extend-selection (shift-p ev))))))

(defun %handle-text-input-mouse-move (input ev)
  (when (and (%text-input-dragging-p input) (eq (event-button ev) :left))
    (let* ((local-x (+ (- (%float (event-x ev)) (%text-input-bounds-x input))
                       (%text-input-scroll-x input)))
           (idx (%text-input-index-for-x input local-x)))
      (%move-cursor input idx :extend-selection t))))

(defun %handle-text-input-mouse-up (input ev)
  (declare (ignore ev))
  (setf (%text-input-dragging-p input) nil))

;;; ---------------------------------------------------------------------------
;;; Rendering (GPU Canvas Inside Styled Container)
;;; ---------------------------------------------------------------------------

(defun %text-input-build-runs (input)
  "Build text-run list highlighting active IME marked composition with an underline."
  (let* ((str (%text-input-value input))
         (len (length str))
         (mr (%text-input-marked-range input))
         (fg (text-input-color input))
         (fam (text-input-font-family input)))
    (when (and mr (plusp len))
      (let* ((ms (%clamp-index input (car mr)))
             (me (%clamp-index input (cdr mr)))
             (runs nil))
        (when (< ms me)
          (when (> ms 0)
            (push (text-run ms :color fg :font-family fam) runs))
          (push (text-run (- me ms) :color fg :font-family fam :underline fg :underline-thickness 1.5)
                runs)
          (when (< me len)
            (push (text-run (- len me) :color fg :font-family fam) runs))
          (nreverse runs))))))

(defmethod render ((input text-input))
  (let* ((str (%text-input-value input))
         (placeholder (text-input-placeholder input))
         (focused (text-input-focused-p input))
         (fs (%float (text-input-font-size input)))
         (fam (text-input-font-family input))
         (pad-x (%float (text-input-padding-x input)))
         (h (if (> (%text-input-bounds-h input) 0.0f0)
                (%text-input-bounds-h input)
                (max 1.0f0 (- (%float (text-input-height input)) 2.0f0))))
         (vw (%text-input-viewport-width input))
         (sx (%text-input-scroll-x input))
         (lh (%text-input-line-height input))
         (text-y (max 0.0f0 (/ (- h lh) 2.0f0)))
         (sel-cmd
           (multiple-value-bind (ss se) (text-input-selection input)
             (when ss
               (let ((x1 (- (%text-input-measure-x input ss) sx))
                     (x2 (- (%text-input-measure-x input se) sx)))
                 (fill-rect x1 text-y (max 2.0f0 (- x2 x1)) lh
                            (text-input-selection-color input) :radius 2)))))
         (text-cmd
           (cond
             ((plusp (length str))
              (draw-text (- sx) 0.0f0 str
                         :font-family fam
                         :font-size fs
                         :line-height h
                         :color (text-input-color input)
                         :runs (%text-input-build-runs input)))
             ((and placeholder (plusp (length placeholder)))
              (draw-text 0.0f0 0.0f0 placeholder
                         :font-family fam
                         :font-size fs
                         :line-height h
                         :color (text-input-placeholder-color input)))))
         (caret-cmd
           (when focused
             (let ((cx (- (%text-input-measure-x input (%text-input-cursor input)) sx)))
               (fill-rect (max 0.0f0 cx) text-y 2.0f0 lh (text-input-caret-color input)))))
         (inner-cmds (remove nil (list sel-cmd text-cmd caret-cmd)))
         (canvas-cmds (if (> vw 0.0f0)
                          (list (make-clip-rect 0.0f0 0.0f0 vw h inner-cmds))
                          inner-cmds)))
    (div (:id (text-input-id input)
          :w :full
          :h (text-input-height input)
          :px pad-x
          :rounded (text-input-rounded input)
          :bg (text-input-bg input)
          :border 1
          :border-color (if focused
                            (text-input-focus-border-color input)
                            (text-input-border-color input))
          :cursor :text
          :overflow :hidden
          :on-mouse-down (lambda (ev) (%handle-text-input-mouse-down input ev))
          :on-mouse-move (lambda (ev) (%handle-text-input-mouse-move input ev))
          :on-mouse-up (lambda (ev) (%handle-text-input-mouse-up input ev))
          :on-key-down (lambda (ev) (%handle-text-input-key-down input ev)))
      (make-canvas (list :size :full
                         :on-bounds (lambda (ev)
                                      (let ((bx (event-bounds-x ev))
                                            (by (event-bounds-y ev))
                                            (bw (event-bounds-width ev))
                                            (bh (event-bounds-height ev))
                                            (old-bw (%text-input-bounds-w input))
                                            (old-bh (%text-input-bounds-h input)))
                                        (unless (and (= bx (%text-input-bounds-x input))
                                                     (= by (%text-input-bounds-y input))
                                                     (= bw old-bw)
                                                     (= bh old-bh))
                                          (setf (%text-input-bounds-x input) bx
                                                (%text-input-bounds-y input) by
                                                (%text-input-bounds-w input) bw
                                                (%text-input-bounds-h input) bh)
                                          (%sync-text-input-scroll input)
                                          (%sync-text-input-ime-bounds input)
                                          (when (or (/= bw old-bw) (/= bh old-bh))
                                            (notify input))))))
                   canvas-cmds))))
