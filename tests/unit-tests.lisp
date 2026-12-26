(in-package #:cl-gpui/tests)

(in-suite unit-suite)

(defun approx= (a b &optional (eps 1.0e-3))
  (< (abs (- a b)) eps))

(test color-coercion
  (let ((c1 (ui:coerce-color #xff8000)))
    (is (approx= (ui:color-r c1) 1.0f0))
    (is (approx= (ui:color-g c1) (/ 128.0f0 255.0f0)))
    (is (approx= (ui:color-b c1) 0.0f0))
    (is (approx= (ui:color-a c1) 1.0f0)))
  (let ((c2 (ui:coerce-color "#11223380")))
    (is (approx= (ui:color-r c2) (/ #x11 255.0f0)))
    (is (approx= (ui:color-g c2) (/ #x22 255.0f0)))
    (is (approx= (ui:color-b c2) (/ #x33 255.0f0)))
    (is (approx= (ui:color-a c2) (/ #x80 255.0f0))))
  (let ((c3 (ui:coerce-color :indigo-600)))
    (is (ui:color-p c3))
    (is (approx= (ui:color-a c3) 1.0f0)))
  (let ((c4 (ui:with-alpha :white 0.25)))
    (is (approx= (ui:color-r c4) 1.0f0))
    (is (approx= (ui:color-a c4) 0.25f0)))
  (let ((c5 (ui:hsla 0 1.0 0.5)))
    (is (approx= (ui:color-r c5) 1.0f0))
    (is (approx= (ui:color-g c5) 0.0f0))
    (is (approx= (ui:color-b c5) 0.0f0)))
  (signals ui:gpui-error
    (ui:coerce-color :not-a-real-color)))

(test length-coercion
  (let ((l-px (ui:coerce-length 42))
        (l-rem (ui:coerce-length (ui:rems 1.5)))
        (l-pct (ui:coerce-length (ui:pct 50)))
        (l-full (ui:coerce-length :full))
        (l-auto (ui:coerce-length :auto)))
    (is (= 1 (ui:length-spec-tag l-px)))
    (is (approx= 42.0f0 (ui:length-spec-value l-px)))
    (is (= 2 (ui:length-spec-tag l-rem)))
    (is (approx= 1.5f0 (ui:length-spec-value l-rem)))
    (is (= 3 (ui:length-spec-tag l-pct)))
    (is (approx= 0.5f0 (ui:length-spec-value l-pct)))
    (is (= 3 (ui:length-spec-tag l-full)))
    (is (approx= 1.0f0 (ui:length-spec-value l-full)))
    (is (= 0 (ui:length-spec-tag l-auto)))))

(test dsl-tree-construction-and-flattening
  (let* ((items '("alpha" "beta"))
         (tree (ui:vstack (:id "root" :gap 8 :bg :slate-900)
                 (ui:text "Header ~D" 1)
                 nil
                 (loop for item in items
                       collect (ui:div (:p 4) item))
                 (ui:spacer)
                 (ui:button (:bg :emerald-500) "Go"))))
    (is (typep tree 'ui:div-node))
    (is (eq :col (getf (cl-gpui::div-node-props tree) :flex)))
    (is (string= "root" (getf (cl-gpui::div-node-props tree) :id)))
    ;; nil omitted, 2 loop items flattened -> 1 header + 2 items + 1 spacer + 1 button = 5 children
    (is (= 5 (length (cl-gpui::div-node-children tree))))
    (is (string= "Header 1"
                 (cl-gpui::text-node-content (first (cl-gpui::div-node-children tree)))))
    ;; button override took precedence over default :bg :indigo-600
    (let ((btn (fifth (cl-gpui::div-node-children tree))))
      (is (eq :emerald-500 (getf (cl-gpui::div-node-props btn) :bg)))
      (is (eq :pointer (getf (cl-gpui::div-node-props btn) :cursor))))))

(ui:defview sample-reactive-view ()
  ((count :initarg :count :initform 0 :accessor sample-count)
   (internal :initform 0 :accessor sample-internal :reactive nil)))

(test defview-reactive-batching
  (let ((v (make-instance 'sample-reactive-view :count 10))
        (notify-count 0))
    (is (typep v 'ui:view))
    ;; Simulate mounted state and observe batching
    (setf (cl-gpui::%view-id v) 999
          (cl-gpui::%view-mounted-p v) t)
    ;; Inside with-batched-updates, multiple mutations coalesce into a single entry
    (let ((cl-gpui::*batching-updates-p* t)
          (cl-gpui::*batched-views* nil))
      (incf (sample-count v))
      (incf (sample-count v))
      (incf (sample-internal v))
      (is (= 12 (sample-count v)))
      (is (= 1 (sample-internal v)))
      (setf notify-count (length cl-gpui::*batched-views*))
      (is (= 1 notify-count)))))
