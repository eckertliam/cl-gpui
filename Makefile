SBCL ?= sbcl
CARGO ?= cargo
PROFILE ?= debug

ifeq ($(PROFILE),release)
CARGO_FLAGS := --release
else
CARGO_FLAGS :=
endif

.PHONY: all build-rust build-rust-release fetch-prebuilt test-rust test-lisp test run-hello run-counter run-todo run-showcase clean

all: build-rust

build-rust:
	cd rust && $(CARGO) build --lib $(CARGO_FLAGS)

build-rust-release:
	cd rust && $(CARGO) build --lib --release

fetch-prebuilt:
	./script/fetch-prebuilt.sh

test-rust:
	cd rust && $(CARGO) clippy --all-targets -- -D warnings && $(CARGO) test

test-lisp: build-rust
	$(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(asdf:test-system "cl-gpui")'

test: test-rust test-lisp

run-hello: build-rust
	$(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/hello-world:main)'

run-counter: build-rust
	$(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/counter:main)'

run-todo: build-rust
	$(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/todo:main)'

run-showcase: build-rust
	$(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/canvas-showcase:main)'

clean:
	cd rust && $(CARGO) clean
