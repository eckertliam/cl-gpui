(in-package #:cl-gpui/tests)

(in-suite headless-suite)

(defun wait-until (predicate &key (timeout 5.0) (interval 0.02))
  "Poll PREDICATE until it returns non-NIL or TIMEOUT seconds elapse."
  (let ((deadline (+ (get-internal-real-time)
                     (* timeout internal-time-units-per-second))))
    (loop
      (when (funcall predicate)
        (return t))
      (when (>= (get-internal-real-time) deadline)
        (return nil))
      (sleep interval))))

(defun with-watchdog (timeout-seconds thunk)
  "Run THUNK and guarantee GPUI quits if TIMEOUT-SECONDS elapses."
  (let* ((done nil)
         (watchdog (bt:make-thread
                    (lambda ()
                      (let ((deadline (+ (get-internal-real-time)
                                         (* timeout-seconds internal-time-units-per-second))))
                        (loop while (and (not done)
                                         (< (get-internal-real-time) deadline))
                              do (sleep 0.05))
                        (when (and (not done) (ui:running-p))
                          (ui:quit))))
                    :name "cl-gpui-test-watchdog")))
    (unwind-protect
         (funcall thunk)
      (setf done t)
      (ignore-errors (bt:join-thread watchdog)))))

(test library-loads-and-reports-version
  (is (ui:load-gpui-library))
  (let ((ver (ui:gpui-version)))
    (is (stringp ver))
    (is (plusp (length ver)))))

(ui:defview headless-counter-view ()
  ((count :initarg :count :initform 0 :accessor hc-count)
   (renders :initform nil :accessor hc-renders :reactive nil)))

(defmethod ui:render ((view headless-counter-view))
  (push (hc-count view) (hc-renders view))
  (ui:vstack (:size :full :bg :slate-900 :color :white :p 16)
    (ui:text "Count: ~D" (hc-count view))))

(test headless-window-render-and-reactive-notify
  (let ((view (make-instance 'headless-counter-view :count 1))
        (driver-thread nil))
    (with-watchdog 8.0
      (lambda ()
        (ui:run-headless
         (lambda ()
           (ui:open-window view :title "Headless Reactive Test" :width 320 :height 200)
           (setf driver-thread
                 (bt:make-thread
                  (lambda ()
                    (unwind-protect
                         (progn
                           ;; Wait for initial render frame
                           (when (wait-until (lambda () (member 1 (hc-renders view)))
                                             :timeout 4.0)
                             ;; Mutate reactive slot from a background thread (like SLIME/SLY!)
                             (setf (hc-count view) 42)
                             (wait-until (lambda () (member 42 (hc-renders view)))
                                         :timeout 4.0)))
                      (ui:quit)))
                  :name "headless-reactive-driver"))))))
    (when driver-thread
      (bt:join-thread driver-thread))
    (is (member 1 (hc-renders view)))
    (is (member 42 (hc-renders view)))
    (is (null ui:*last-callback-error*))))

(ui:defview headless-interactive-view ()
  ((clicks :initform nil :accessor hi-clicks :reactive nil)
   (keys :initform nil :accessor hi-keys :reactive nil)
   (rendered-p :initform nil :accessor hi-rendered-p :reactive nil)))

(defmethod ui:render ((view headless-interactive-view))
  (setf (hi-rendered-p view) t)
  (ui:div (:id "interactive-root"
           :size :full
           :bg :slate-800
           :on-click (lambda (ev)
                       (push ev (hi-clicks view)))
           :on-key-down (lambda (ev)
                          (push ev (hi-keys view))))
    "Click or press key"))

(test headless-click-and-key-events
  (let ((view (make-instance 'headless-interactive-view))
        (driver-thread nil))
    (with-watchdog 8.0
      (lambda ()
        (ui:run-headless
         (lambda ()
           (let ((win (ui:open-window view :title "Headless Input Test" :width 300 :height 200)))
             (setf driver-thread
                   (bt:make-thread
                    (lambda ()
                      (unwind-protect
                           (when (wait-until (lambda () (hi-rendered-p view)) :timeout 4.0)
                             ;; Allow layout/prepaint pass to settle on headless timer
                             (sleep 0.1)
                             (ui:dispatch-click win 150 100 :button :left)
                             (ui:dispatch-key win "a" :modifiers '(:shift))
                             (wait-until (lambda ()
                                           (and (hi-clicks view) (hi-keys view)))
                                         :timeout 4.0))
                        (ui:quit)))
                    :name "headless-input-driver")))))))
    (when driver-thread
      (bt:join-thread driver-thread))
    (is (= 1 (length (hi-clicks view))))
    (let ((click-ev (first (hi-clicks view))))
      (is (eq :click (ui:event-kind click-ev)))
      (is (eq :left (ui:event-button click-ev))))
    (is (= 1 (length (hi-keys view))))
    (let ((key-ev (first (hi-keys view))))
      (is (eq :key-down (ui:event-kind key-ev)))
      (is (string= "a" (ui:event-key key-ev)))
      (is (ui:shift-p key-ev)))))

(ui:defview failing-view ()
  ((should-fail-p :initarg :should-fail-p :initform t :accessor fv-should-fail-p)))

(defmethod ui:render ((view failing-view))
  (when (fv-should-fail-p view)
    (error "Intentional render boom"))
  (ui:div (:size :full) "Recovered"))

(test headless-dispatch-and-error-boundary
  (let ((view (make-instance 'failing-view :should-fail-p t))
        (dispatched-ran nil)
        (driver-thread nil)
        (ui:*callback-error-policy* :record))
    (with-watchdog 8.0
      (lambda ()
        (ui:run-headless
         (lambda ()
           (ui:open-window view :title "Error Boundary Test" :width 300 :height 200)
           (setf driver-thread
                 (bt:make-thread
                  (lambda ()
                    (unwind-protect
                         (progn
                           (wait-until (lambda () (not (null ui:*last-callback-error*)))
                                       :timeout 4.0)
                           (ui:dispatch (lambda ()
                                          (setf dispatched-ran t)))
                           (wait-until (lambda () dispatched-ran) :timeout 4.0))
                      (ui:quit)))
                  :name "headless-dispatch-driver"))))))
    (when driver-thread
      (bt:join-thread driver-thread))
    (is-true dispatched-ran)
    (is (typep ui:*last-callback-error* 'error))))
