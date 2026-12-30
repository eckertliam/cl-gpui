(asdf:defsystem "cl-gpui"
  :description "Idiomatic Common Lisp bindings for GPUI (Zed's GPU-accelerated UI framework)."
  :author "Liam Eckert"
  :license "Apache-2.0"
  :version "0.2.0"
  :homepage "https://github.com/eckertliam/cl-gpui"
  :source-control (:git "https://github.com/eckertliam/cl-gpui.git")
  :encoding :utf-8
  :depends-on ("alexandria"
               "bordeaux-threads"
               "cffi")
  :serial t
  :pathname "src"
  :components ((:file "package")
               (:file "conditions")
               (:module "ffi"
                :serial t
                :components ((:file "library")
                             (:file "bindings")))
               (:file "color")
               (:file "style")
               (:file "text")
               (:file "canvas")
               (:file "node")
               (:file "dsl")
               (:file "view")
               (:file "window")
               (:file "app")
               (:file "text-input"))
  :in-order-to ((asdf:test-op (asdf:test-op "cl-gpui/tests"))))

(asdf:defsystem "cl-gpui/examples"
  :description "Example applications for cl-gpui."
  :author "Liam Eckert"
  :license "Apache-2.0"
  :version "0.2.0"
  :encoding :utf-8
  :depends-on ("cl-gpui")
  :pathname "examples"
  :components ((:file "hello-world")
               (:file "counter")
               (:file "todo")
               (:file "canvas-showcase")
               (:file "desktop-demo")
               (:file "particle-demo")))

(asdf:defsystem "cl-gpui/tests"
  :description "Unit and headless integration test suite for cl-gpui."
  :author "Liam Eckert"
  :license "Apache-2.0"
  :version "0.2.0"
  :encoding :utf-8
  :depends-on ("cl-gpui"
               "fiveam")
  :serial t
  :pathname "tests"
  :components ((:file "package")
               (:file "unit-tests")
               (:file "headless-tests"))
  :perform (asdf:test-op (o c)
             (declare (ignore o c))
             (unless (uiop:symbol-call :cl-gpui/tests :run-tests)
               (error "cl-gpui test suite failed."))))
