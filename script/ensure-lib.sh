#!/usr/bin/env sh
# Resolve (and build if needed) the libgpui_ffi shared library path for Makefile
# targets. Logs status to stderr and prints the exact resolved library file path
# to stdout so Make and Lisp always load the same native library.
#
# Environment variables:
#   BUILD_RUST       auto (default), 1|always (force Cargo build), 0|never (no Cargo)
#   PROFILE          debug (default) or release
#   CARGO            Cargo binary name/path (default: cargo)
#   CL_GPUI_LIB_PATH Explicit file or directory override

set -eu

BUILD_RUST="${BUILD_RUST:-auto}"
PROFILE="${PROFILE:-debug}"
CARGO="${CARGO:-cargo}"

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)

case "$(uname -s)" in
  Darwin*)
    LIB_NAME="libgpui_ffi.dylib"
    ;;
  MINGW*|MSYS*|CYGWIN*)
    LIB_NAME="gpui_ffi.dll"
    ;;
  *)
    LIB_NAME="libgpui_ffi.so"
    ;;
esac

if [ "$PROFILE" = "release" ]; then
  CARGO_FLAGS="--release"
else
  CARGO_FLAGS=""
fi

PREBUILT_LIB="${REPO_ROOT}/lib/${LIB_NAME}"
RUST_LIB="${REPO_ROOT}/rust/target/${PROFILE}/${LIB_NAME}"

abs_file_path() {
  target="$1"
  dir=$(CDPATH='' cd -- "$(dirname -- "$target")" && pwd)
  printf '%s/%s\n' "$dir" "$(basename -- "$target")"
}

resolve_override() {
  raw="$1"
  if [ -d "$raw" ]; then
    trimmed="${raw%/}"
    candidate="${trimmed}/${LIB_NAME}"
    if [ -f "$candidate" ]; then
      abs_file_path "$candidate"
      return 0
    fi
    echo "Error: CL_GPUI_LIB_PATH directory '${raw}' does not contain ${LIB_NAME}." >&2
    return 1
  elif [ -f "$raw" ]; then
    abs_file_path "$raw"
    return 0
  else
    echo "Error: CL_GPUI_LIB_PATH='${raw}' does not exist." >&2
    return 1
  fi
}

build_from_source() {
  echo "Building ${LIB_NAME} from source (BUILD_RUST=${BUILD_RUST}, PROFILE=${PROFILE})..." >&2
  # shellcheck disable=SC2086
  (cd "${REPO_ROOT}/rust" && "$CARGO" build --lib $CARGO_FLAGS >&2)
  if [ ! -f "$RUST_LIB" ]; then
    echo "Error: expected source-built library at ${RUST_LIB} after Cargo build." >&2
    exit 1
  fi
  printf '%s\n' "$RUST_LIB"
}

if [ "$BUILD_RUST" = "1" ] || [ "$BUILD_RUST" = "always" ]; then
  if [ -n "${CL_GPUI_LIB_PATH:-}" ]; then
    resolved=$(resolve_override "$CL_GPUI_LIB_PATH")
    build_from_source >/dev/null
    echo "Using explicit CL_GPUI_LIB_PATH=${resolved}" >&2
    printf '%s\n' "$resolved"
  else
    build_from_source
  fi
  exit 0
fi

if [ -n "${CL_GPUI_LIB_PATH:-}" ]; then
  resolved=$(resolve_override "$CL_GPUI_LIB_PATH")
  echo "Using libgpui_ffi from CL_GPUI_LIB_PATH=${resolved}" >&2
  printf '%s\n' "$resolved"
  exit 0
fi

if [ -f "$PREBUILT_LIB" ]; then
  echo "Using installed prebuilt library ${PREBUILT_LIB}" >&2
  printf '%s\n' "$PREBUILT_LIB"
  exit 0
fi

if [ "$BUILD_RUST" = "0" ] || [ "$BUILD_RUST" = "never" ]; then
  if [ -f "$RUST_LIB" ]; then
    echo "Using existing source-built library ${RUST_LIB}" >&2
    printf '%s\n' "$RUST_LIB"
    exit 0
  fi
  echo "Error: no prebuilt library found at ${PREBUILT_LIB}, no ${PROFILE} build at ${RUST_LIB}, and BUILD_RUST=${BUILD_RUST}." >&2
  echo "Run 'make fetch-prebuilt' to download a release binary, or 'make build-rust' to compile from source." >&2
  exit 1
fi

if command -v "$CARGO" >/dev/null 2>&1; then
  build_from_source
  exit 0
fi

echo "Error: no installed library at ${PREBUILT_LIB} and '${CARGO}' was not found." >&2
echo "Run 'make fetch-prebuilt' to download a prebuilt release library, or install Rust and run 'make build-rust'." >&2
exit 1
