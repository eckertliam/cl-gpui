(in-package #:cl-gpui.ffi)

(defconstant +expected-abi-version+ 3
  "C-ABI version expected from libgpui_ffi.")

(defvar *library-loaded-p* nil
  "Non-NIL once libgpui_ffi has been loaded and ABI-verified.")

(defmacro with-gpu-float-traps-masked (&body body)
  "Execute BODY with hardware floating-point exception traps masked.
GPU drivers (Metal, Vulkan/wgpu, DirectX) routinely perform operations that raise
masked IEEE-754 flags; unmasking them on SBCL/CCL/ECL can cause spurious crashes."
  #+sbcl
  `(sb-int:with-float-traps-masked (:invalid :divide-by-zero :overflow :underflow :inexact)
     ,@body)
  #+ecl
  `(let ((prev-fpe (ext:trap-fpe t nil)))
     (unwind-protect
          (progn ,@body)
       (ext:trap-fpe prev-fpe t)))
  #-(or sbcl ecl)
  `(progn ,@body))

(defun %platform-library-name ()
  #+darwin "libgpui_ffi.dylib"
  #+(or win32 windows) "gpui_ffi.dll"
  #-(or darwin win32 windows) "libgpui_ffi.so")

(defun %resolve-library-override (path-designator lib-name)
  "Normalize PATH-DESIGNATOR (file path or directory path with/without trailing slash)
into a candidate shared library pathname."
  (let ((p (pathname path-designator)))
    (cond
      ((uiop:directory-pathname-p p)
       (merge-pathnames lib-name p))
      ((uiop:directory-exists-p p)
       (merge-pathnames lib-name (uiop:ensure-directory-pathname p)))
      (t p))))

(defun %candidate-library-paths ()
  (let* ((lib-name (%platform-library-name))
         (env-path (uiop:getenv "CL_GPUI_LIB_PATH"))
         (sys-dir (ignore-errors (asdf:system-source-directory "cl-gpui")))
         (candidates nil))
    (when (and env-path (plusp (length env-path)))
      (push (%resolve-library-override env-path lib-name) candidates))
    (when sys-dir
      (push (merge-pathnames (format nil "lib/~A" lib-name) sys-dir) candidates)
      (push (merge-pathnames (format nil "rust/target/release/~A" lib-name) sys-dir) candidates)
      (push (merge-pathnames (format nil "rust/target/debug/~A" lib-name) sys-dir) candidates))
    (push (pathname lib-name) candidates)
    (nreverse candidates)))

(defun find-gpui-library-path ()
  "Return the first existing file pathname for libgpui_ffi, or NIL."
  (loop for candidate in (%candidate-library-paths)
        when (and (pathname-directory candidate) (uiop:file-exists-p candidate))
          return (truename candidate)))

(cffi:define-foreign-library libgpui-ffi
  (:darwin (:or "libgpui_ffi.dylib"))
  (:unix (:or "libgpui_ffi.so"))
  (:windows (:or "gpui_ffi.dll"))
  (t (:default "libgpui_ffi")))

(defun %verify-abi-version ()
  (let ((actual (cffi:foreign-funcall "gpui_abi_version" :uint32)))
    (unless (= actual +expected-abi-version+)
      (error 'cl-gpui:gpui-abi-mismatch
             :expected +expected-abi-version+
             :actual actual))
    actual))

(defun load-gpui-library (&optional path)
  "Load the Rust gpui-ffi shared library and verify its ABI version.
If PATH is provided, load directly from PATH; otherwise search CL_GPUI_LIB_PATH,
`lib/` (prebuilt binaries), `rust/target/{release,debug}/`, and system library paths."
  (when (and *library-loaded-p* (null path))
    (return-from load-gpui-library t))
  (let ((resolved (if path
                      (%resolve-library-override path (%platform-library-name))
                      (find-gpui-library-path))))
    (handler-case
        (progn
          (if resolved
              (cffi:load-foreign-library
               (if (pathnamep resolved)
                   (uiop:native-namestring resolved)
                   resolved))
              (cffi:use-foreign-library libgpui-ffi))
          (%verify-abi-version)
          (setf *library-loaded-p* t)
          t)
      (cffi:load-foreign-library-error (err)
        (error 'cl-gpui:gpui-library-not-found
               :searched-paths (if path
                                   (list path)
                                   (%candidate-library-paths))
               :cause (princ-to-string err))))))
