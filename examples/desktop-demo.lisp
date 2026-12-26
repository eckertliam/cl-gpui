(defpackage #:cl-gpui/examples/desktop-demo
  (:use #:cl)
  (:local-nicknames (#:ui #:cl-gpui))
  (:export #:main))

(in-package #:cl-gpui/examples/desktop-demo)

(ui:defview desktop-demo-view ()
  ((window :initform nil :accessor dd-window :reactive nil)
   (status :initform "Ready — test menus, dialogs, drag-and-drop, file drops, and vector canvas."
           :accessor dd-status)
   (appearance :initform :dark :accessor dd-appearance)
   (dims :initform "900 × 640" :accessor dd-dims)
   (dropped-items :initform nil :accessor dd-dropped-items)))

(defmethod ui:on-mount ((v desktop-demo-view) win)
  (setf (dd-window v) win
        (dd-appearance v) (ui:window-appearance win)))

(defmethod ui:on-appearance-change ((v desktop-demo-view) appearance)
  (setf (dd-appearance v) appearance
        (dd-status v) (format nil "OS appearance changed to ~S" appearance)))

(defmethod ui:on-window-resize ((v desktop-demo-view) width height)
  (setf (dd-dims v) (format nil "~D × ~D" (round width) (round height))))

(defmethod ui:render ((v desktop-demo-view))
  (ui:vstack (:size :full
              :bg (ui:linear-gradient 165 :slate-950 :slate-900)
              :color :slate-100
              :p 20
              :gap 16)
    ;; Header bar
    (ui:hstack (:justify :between :items :center)
      (ui:vstack (:gap 2)
        (ui:div (:text-size :2xl :font-weight :bold :color :white)
          "cl-gpui Desktop Feature Showcase")
        (ui:div (:text-size :sm :color :slate-400)
          (ui:text "Appearance: ~A · Window: ~A" (dd-appearance v) (dd-dims v))))
      (ui:hstack (:gap 8)
        (ui:button (:bg :indigo-600
                    :on-click (lambda (ev)
                                (declare (ignore ev))
                                (ui:prompt-open-paths
                                 :files t :multiple t :prompt "Select files"
                                 :on-result (lambda (paths)
                                              (setf (dd-status v)
                                                    (if paths
                                                        (format nil "Selected ~D file(s): ~{~A~^, ~}"
                                                                (length paths) paths)
                                                        "Open dialog cancelled"))))))
          "Open File...")
        (ui:button (:bg :slate-700
                    :on-click (lambda (ev)
                                (declare (ignore ev))
                                (ui:prompt-save-path
                                 (user-homedir-pathname)
                                 :suggested-name "demo.txt"
                                 :on-result (lambda (path)
                                              (setf (dd-status v)
                                                    (if path
                                                        (format nil "Save target: ~A" path)
                                                        "Save dialog cancelled"))))))
          "Save As...")
        (ui:button (:bg :amber-500 :color :slate-950
                    :on-click (lambda (ev)
                                (declare (ignore ev))
                                (when (dd-window v)
                                  (ui:prompt-alert
                                   (dd-window v) "Native Alert Dialog"
                                   :level :info
                                   :detail "Click a button to confirm async dialog callback delivery."
                                   :buttons '("Awesome" "Cancel")
                                   :on-result (lambda (idx)
                                                (setf (dd-status v)
                                                      (format nil "Alert button index: ~S" idx)))))))
          "Alert")))

    ;; Status banner
    (ui:div (:px 12 :py 8 :rounded :md :bg :slate-800 :border 1 :border-color :slate-700
             :text-size :sm :color :emerald-500)
      (dd-status v))

    ;; Main two-column area: Vector Canvas + Drag-and-Drop / File Drop
    (ui:hstack (:flex-1 t :gap 16)
      ;; Vector Canvas with Bezier paths & clipping
      (ui:vstack (:flex-1 t :gap 8 :p 12 :rounded :lg :bg :slate-900 :border 1 :border-color :slate-700)
        (ui:div (:text-size :sm :font-weight :semibold :color :slate-300)
          "2D GPU Canvas — Vector Paths, Bézier Curves & Clipping")
        (ui:canvas (:id "desktop-demo-canvas" :flex-1 t :w :full :bg :slate-950 :rounded :md)
          (ui:clip-rect (12 12 360 220)
            (ui:fill-rect 0 0 400 260 #x0b1220)
            ;; Filled triangle / polygon
            (ui:fill-path (ui:with-alpha :indigo-500 0.45)
              (ui:move-to 40 190)
              (ui:line-to 140 40)
              (ui:line-to 240 190)
              (ui:close-path))
            ;; Smooth quadratic + cubic Bézier wave
            (ui:stroke-path :emerald-500 3.0
              (ui:move-to 24 140)
              (ui:quad-to 100 30 180 140)
              (ui:cubic-to 230 210 290 40 345 120))
            (ui:draw-text 24 18 "PathBuilder + ContentMask Clip"
              :font-size 14 :color :slate-200))))

      ;; In-app drag-and-drop & OS external file drop
      (ui:vstack (:w 320 :gap 12)
        (ui:vstack (:gap 8 :p 12 :rounded :lg :bg :slate-900 :border 1 :border-color :slate-700)
          (ui:div (:text-size :sm :font-weight :semibold :color :slate-300)
            "In-App Drag Sources")
          (ui:hstack (:gap 8)
            (ui:div (:id "drag-chip-1" :px 10 :py 6 :rounded :md :bg :indigo-600 :cursor :grab
                     :drag-value '(:card 1 "Alpha") :drag-label "Card: Alpha")
              "Drag Alpha")
            (ui:div (:id "drag-chip-2" :px 10 :py 6 :rounded :md :bg :emerald-600 :cursor :grab
                     :drag-value '(:card 2 "Beta") :drag-label "Card: Beta")
              "Drag Beta")))

        (ui:vstack (:id "drop-target"
                    :flex-1 t
                    :gap 6
                    :p 12
                    :rounded :lg
                    :bg (ui:linear-gradient 135 :slate-800 :slate-900)
                    :border 2
                    :border-dashed t
                    :border-color :indigo-400
                    :on-drop (lambda (ev)
                               (let ((val (ui:event-drag-value ev)))
                                 (push (format nil "In-app drop: ~S" val) (dd-dropped-items v))
                                 (setf (dd-status v) (format nil "Dropped in-app payload: ~S" val))))
                    :on-file-drop (lambda (ev)
                                    (dolist (p (ui:event-paths ev))
                                      (push (format nil "File: ~A" p) (dd-dropped-items v)))
                                    (setf (dd-status v)
                                          (format nil "Dropped ~D OS file(s)" (length (ui:event-paths ev))))))
          (ui:div (:text-size :sm :font-weight :semibold :color :indigo-400)
            "Drop Zone (Drag cards or OS files here)")
          (loop for item in (subseq (dd-dropped-items v) 0 (min 8 (length (dd-dropped-items v))))
                collect (ui:div (:text-size :xs :color :slate-300) item)))))))

(defun main ()
  (let ((view (make-instance 'desktop-demo-view)))
    (ui:run
     (lambda ()
       (ui:set-menus
        (ui:menu "Demo"
          (ui:menu-item "Copy Status + Metadata"
            (lambda ()
              (ui:clipboard-write (dd-status view) :metadata "cl-gpui/desktop-demo")
              (setf (dd-status view)
                    (format nil "Copied with metadata: ~S" (ui:clipboard-read-metadata)))))
          (ui:menu-separator)
          (ui:menu-item "Quit" #'ui:quit)))
       (ui:open-window view
                       :title "cl-gpui Desktop Demo"
                       :width 900
                       :height 640)))))
