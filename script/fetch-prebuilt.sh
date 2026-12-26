#!/usr/bin/env sh
# Fetch a prebuilt libgpui_ffi shared library from GitHub Releases into ./lib/
# and verify its SHA-256 checksum.
#
# Usage:
#   ./script/fetch-prebuilt.sh              # fetch latest release
#   ./script/fetch-prebuilt.sh v0.1.0       # fetch a specific release tag
#
# Environment variables:
#   CL_GPUI_REPO    GitHub owner/repo (default: eckertliam/cl-gpui)
#   CL_GPUI_LIBDIR  Destination directory (default: <repo-root>/lib)

set -eu

REPO="${CL_GPUI_REPO:-eckertliam/cl-gpui}"
VERSION="${1:-latest}"

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)
DEST_DIR="${CL_GPUI_LIBDIR:-$REPO_ROOT/lib}"

UNAME_S=$(uname -s)
UNAME_M=$(uname -m)

case "$UNAME_S" in
  Linux*)
    OS="linux"
    EXT="so"
    LOCAL_NAME="libgpui_ffi.so"
    ;;
  Darwin*)
    OS="macos"
    EXT="dylib"
    LOCAL_NAME="libgpui_ffi.dylib"
    ;;
  MINGW*|MSYS*|CYGWIN*)
    OS="windows"
    EXT="dll"
    LOCAL_NAME="gpui_ffi.dll"
    ;;
  *)
    echo "Unsupported OS: $UNAME_S" >&2
    exit 1
    ;;
esac

case "$UNAME_M" in
  x86_64|amd64)
    ARCH="x86_64"
    ;;
  arm64|aarch64)
    ARCH="arm64"
    ;;
  *)
    echo "Unsupported architecture: $UNAME_M" >&2
    exit 1
    ;;
esac

ASSET="libgpui_ffi-${OS}-${ARCH}.${EXT}"

if [ "$VERSION" = "latest" ]; then
  BASE_URL="https://github.com/${REPO}/releases/latest/download"
else
  BASE_URL="https://github.com/${REPO}/releases/download/${VERSION}"
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

echo "Downloading ${ASSET} from ${BASE_URL}..."
curl -fsSL "${BASE_URL}/${ASSET}" -o "${TMP_DIR}/${ASSET}"
curl -fsSL "${BASE_URL}/SHA256SUMS.txt" -o "${TMP_DIR}/SHA256SUMS.txt"

EXPECTED=$(awk -v f="$ASSET" '$2 == f { print $1 }' "${TMP_DIR}/SHA256SUMS.txt")
if [ -z "$EXPECTED" ]; then
  echo "Error: ${ASSET} not listed in SHA256SUMS.txt" >&2
  exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
  ACTUAL=$(sha256sum "${TMP_DIR}/${ASSET}" | awk '{ print $1 }')
elif command -v shasum >/dev/null 2>&1; then
  ACTUAL=$(shasum -a 256 "${TMP_DIR}/${ASSET}" | awk '{ print $1 }')
else
  echo "Error: neither sha256sum nor shasum found to verify download" >&2
  exit 1
fi

if [ "$EXPECTED" != "$ACTUAL" ]; then
  echo "Checksum mismatch for ${ASSET}!" >&2
  echo "  expected: ${EXPECTED}" >&2
  echo "  actual:   ${ACTUAL}" >&2
  exit 1
fi

mkdir -p "$DEST_DIR"
mv "${TMP_DIR}/${ASSET}" "${DEST_DIR}/${LOCAL_NAME}"
chmod 755 "${DEST_DIR}/${LOCAL_NAME}" 2>/dev/null || true

echo "Verified SHA-256 (${ACTUAL}) and installed ${DEST_DIR}/${LOCAL_NAME}"
