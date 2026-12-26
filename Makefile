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
RUST_LIB := $(CURDIR)/rust/target/$(PROFILE)/$(LIB_NAME)

# When explicitly building from source (BUILD_RUST=1/always), point Lisp at the
# freshly compiled rust/target/$(PROFILE) library unless CL_GPUI_LIB_PATH was
# explicitly supplied by the caller.
ifeq ($(filter 1 always,$(BUILD_RUST)),$(BUILD_RUST))
ifndef CL_GPUI_LIB_PATH
LISP_ENV := CL_GPUI_LIB_PATH="$(RUST_LIB)"
endif
else
LISP_ENV :=
endif

.PHONY: all build-rust build-rust-release fetch-prebuilt ensure-lib test-rust test-lisp test-ecl test run-hello run-counter run-todo run-showcase run-desktop-demo clean clean-prebuilt

all: build-rust

build-rust:
	cd rust && $(CARGO) build --lib $(CARGO_FLAGS)

build-rust-release:
	cd rust && $(CARGO) build --lib --release

fetch-prebuilt:
	./script/fetch-prebuilt.sh $(VERSION)

ensure-lib:
	@if [ "$(BUILD_RUST)" = "1" ] || [ "$(BUILD_RUST)" = "always" ]; then \
	  echo "Building $(LIB_NAME) from source (BUILD_RUST=$(BUILD_RUST), PROFILE=$(PROFILE))..."; \
	  (cd rust && $(CARGO) build --lib $(CARGO_FLAGS)); \
	elif [ -n "$$CL_GPUI_LIB_PATH" ] && { [ -f "$$CL_GPUI_LIB_PATH" ] || [ -f "$$CL_GPUI_LIB_PATH/$(LIB_NAME)" ]; }; then \
	  echo "Using libgpui_ffi from CL_GPUI_LIB_PATH=$$CL_GPUI_LIB_PATH"; \
	elif [ -f "$(PREBUILT_LIB)" ]; then \
	  echo "Using installed prebuilt library $(PREBUILT_LIB)"; \
	elif [ "$(BUILD_RUST)" = "0" ] || [ "$(BUILD_RUST)" = "never" ]; then \
	  if [ -f "$(RUST_LIB)" ]; then \
	    echo "Using existing source-built library $(RUST_LIB)"; \
	  else \
	    echo "Error: no prebuilt library found at $(PREBUILT_LIB) and BUILD_RUST=$(BUILD_RUST)." >&2; \
	    echo "Run 'make fetch-prebuilt' to download a release binary, or 'make build-rust' to compile from source." >&2; \
	    exit 1; \
	  fi; \
	elif command -v $(CARGO) >/dev/null 2>&1; then \
	  (cd rust && $(CARGO) build --lib $(CARGO_FLAGS)); \
	else \
	  echo "Error: no installed library at $(PREBUILT_LIB) and '$(CARGO)' was not found." >&2; \
	  echo "Run 'make fetch-prebuilt' to download a prebuilt release library, or install Rust and run 'make build-rust'." >&2; \
	  exit 1; \
	fi

test-rust:
	cd rust && $(CARGO) clippy --all-targets -- -D warnings && $(CARGO) test

test-lisp: ensure-lib
	$(LISP_ENV) $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(asdf:test-system "cl-gpui")'

test-ecl: ensure-lib
	$(LISP_ENV) $(ECL) --norc \
	  --eval '(require :asdf)' \
	  --eval '(asdf:initialize-source-registry (list :source-registry (list :tree "/usr/share/common-lisp/source/") :inherit-configuration))' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(asdf:test-system "cl-gpui")' \
	  --eval '(ext:quit 0)'

test: test-rust
	$(MAKE) BUILD_RUST=1 test-lisp

run-hello: ensure-lib
	$(LISP_ENV) $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/hello-world:main)'

run-counter: ensure-lib
	$(LISP_ENV) $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/counter:main)'

run-todo: ensure-lib
	$(LISP_ENV) $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/todo:main)'

run-showcase: ensure-lib
	$(LISP_ENV) $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/canvas-showcase:main)'

run-desktop-demo: ensure-lib
	$(LISP_ENV) $(SBCL) --non-interactive \
	  --eval '(require :asdf)' \
	  --eval '(asdf:load-asd (truename "cl-gpui.asd"))' \
	  --eval '(asdf:load-system "cl-gpui/examples")' \
	  --eval '(cl-gpui/examples/desktop-demo:main)'

clean:
	cd rust && $(CARGO) clean

clean-prebuilt:
	rm -f "$(PREBUILT_LIB)"
