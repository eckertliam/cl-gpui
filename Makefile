SBCL ?= sbcl
ECL ?= ecl
CARGO ?= cargo
PROFILE ?= debug
BUILD_RUST ?= auto
VERSION ?=

ifeq ($(PROFILE),release)
CARGO_FLAGS := --release
else
CARGO_FLAGS :=
endif

UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
LIB_NAME := libgpui_ffi.dylib
else ifneq (,$(findstring MINGW,$(UNAME_S))$(findstring MSYS,$(UNAME_S))$(findstring CYGWIN,$(UNAME_S)))
LIB_NAME := gpui_ffi.dll
else
LIB_NAME := libgpui_ffi.so
endif

PREBUILT_LIB := $(CURDIR)/lib/$(LIB_NAME)
ENSURE_LIB_CMD := BUILD_RUST="$(BUILD_RUST)" PROFILE="$(PROFILE)" CARGO="$(CARGO)" ./script/ensure-lib.sh

.PHONY: all build-rust build-rust-release fetch-prebuilt ensure-lib test-rust test-lisp test-ecl test run-hello run-counter run-todo run-showcase run-desktop-demo run-signal-studio clean clean-prebuilt

all: build-rust

build-rust:
	cd rust && $(CARGO) build --lib $(CARGO_FLAGS)

build-rust-release:
	cd rust && $(CARGO) build --lib --release

fetch-prebuilt:
	./script/fetch-prebuilt.sh $(VERSION)

ensure-lib:
	@$(ENSURE_LIB_CMD)

test-rust:
	cd rust && $(CARGO) clippy --all-targets -- -D warnings && $(CARGO) test

test-lisp:
	@lib=$$($(ENSURE_LIB_CMD)) && \
	CL_GPUI_LIB_PATH="$$lib" $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(asdf:test-system "cl-gpui")'

test-ecl:
	@lib=$$($(ENSURE_LIB_CMD)) && \
	CL_GPUI_LIB_PATH="$$lib" $(ECL) --norc \
	  --eval '(require :asdf)' \
	  --eval '(asdf:initialize-source-registry (list :source-registry (list :tree "/usr/share/common-lisp/source/") :inherit-configuration))' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(asdf:test-system "cl-gpui")' \
	  --eval '(ext:quit 0)'

test: test-rust
	$(MAKE) BUILD_RUST=1 test-lisp

run-hello:
	@lib=$$($(ENSURE_LIB_CMD)) && \
	CL_GPUI_LIB_PATH="$$lib" $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/hello-world:main)'

run-counter:
	@lib=$$($(ENSURE_LIB_CMD)) && \
	CL_GPUI_LIB_PATH="$$lib" $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/counter:main)'

run-todo:
	@lib=$$($(ENSURE_LIB_CMD)) && \
	CL_GPUI_LIB_PATH="$$lib" $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/todo:main)'

run-showcase:
	@lib=$$($(ENSURE_LIB_CMD)) && \
	CL_GPUI_LIB_PATH="$$lib" $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/canvas-showcase:main)'

run-desktop-demo:
	@lib=$$($(ENSURE_LIB_CMD)) && \
	CL_GPUI_LIB_PATH="$$lib" $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/desktop-demo:main)'

run-signal-studio:
	@lib=$$($(ENSURE_LIB_CMD)) && \
	CL_GPUI_LIB_PATH="$$lib" $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/particle-demo:main)'

clean:
	cd rust && $(CARGO) clean

clean-prebuilt:
	rm -f "$(PREBUILT_LIB)"
