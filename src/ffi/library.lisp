(in-package #:cl-gpui.ffi)

(defvar *library-loaded-p* nil
  "Non-NIL once libgpui_ffi has been loaded into the Lisp image.")

(defun %platform-library-name ()
  #+darwin "libgpui_ffi.dylib"
  #+(or win32 windows) "gpui_ffi.dll"
  #-(or darwin win32 windows) "libgpui_ffi.so")

(defun %candidate-library-paths ()
  (let* ((lib-name (%platform-library-name))
         (env-path (uiop:getenv "CL_GPUI_LIB_PATH"))
         (sys-dir (ignore-errors (asdf:system-source-directory "cl-gpui")))
         (candidates nil))
    (when (and env-path (plusp (length env-path)))
      (let ((p (pathname env-path)))
        (if (uiop:directory-pathname-p p)
            (push (merge-pathnames lib-name p) candidates)
            (push p candidates))))
    (when sys-dir
      (push (merge-pathnames (format nil "rust/target/release/~A" lib-name) sys-dir) candidates)
      (push (merge-pathnames (format nil "rust/target/debug/~A" lib-name) sys-dir) candidates))
    (push (pathname lib-name) candidates)
    (nreverse candidates)))

(defun find-gpui-library-path ()
  "Return the first existing pathname for libgpui_ffi, or NIL."
  (loop for candidate in (%candidate-library-paths)
        when (and (pathname-directory candidate) (probe-file candidate))
          return (truename candidate)))

(cffi:define-foreign-library libgpui-ffi
  (:darwin (:or "libgpui_ffi.dylib"))
  (:unix (:or "libgpui_ffi.so"))
  (:windows (:or "gpui_ffi.dll"))
  (t (:default "libgpui_ffi")))

(defun load-gpui-library (&optional path)
  "Load the Rust gpui-ffi shared library.
If PATH is provided, load directly from PATH; otherwise search CL_GPUI_LIB_PATH,
the repository's rust/target/{release,debug}/ directories, and system library paths."
  (when (and *library-loaded-p* (null path))
    (return-from load-gpui-library t))
  (let ((resolved (or path (find-gpui-library-path))))
    (handler-case
        (progn
          (if resolved
              (cffi:load-foreign-library resolved)
              (cffi:use-foreign-library libgpui-ffi))
          (setf *library-loaded-p* t)
          t)
      (cffi:load-foreign-library-error ()
        (error 'cl-gpui:gpui-library-not-found
               :searched-paths (if path
                                   (list path)
                                   (%candidate-library-paths)))))))
