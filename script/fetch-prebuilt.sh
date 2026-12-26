#!/usr/bin/env sh
# Fetch a prebuilt libgpui_ffi shared library from GitHub Releases into ./lib/
# and verify its SHA-256 checksum.
#
# Usage:
#   ./script/fetch-prebuilt.sh                  # fetch tag matching cl-gpui.asd (e.g. v0.1.0)
#   ./script/fetch-prebuilt.sh v0.1.0           # fetch a specific release tag
#   ./script/fetch-prebuilt.sh latest           # fetch latest GitHub Release
#   ./script/fetch-prebuilt.sh --dry-run [tag]  # validate target & print resolved download URL
#
# Environment variables:
#   CL_GPUI_REPO     GitHub owner/repo (default: eckertliam/cl-gpui)
#   CL_GPUI_VERSION  Release tag override (default: v<version> from cl-gpui.asd)
#   CL_GPUI_LIBDIR   Destination directory (default: <repo-root>/lib)
#   CL_GPUI_UNAME_S  Override `uname -s` (for testing)
#   CL_GPUI_UNAME_M  Override `uname -m` (for testing)

set -eu

DRY_RUN=0
VERSION_ARG=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
    *)
      if [ -n "$VERSION_ARG" ]; then
        echo "Unexpected extra argument: $1" >&2
        exit 1
      fi
      VERSION_ARG="$1"
      shift
      ;;
  esac
done

REPO="${CL_GPUI_REPO:-eckertliam/cl-gpui}"

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)
DEST_DIR="${CL_GPUI_LIBDIR:-$REPO_ROOT/lib}"

resolve_default_version() {
  asd_file="$REPO_ROOT/cl-gpui.asd"
  if [ ! -f "$asd_file" ]; then
    echo "Error: cannot determine default release tag (missing ${asd_file}); pass a tag explicitly." >&2
    exit 1
  fi
  asd_ver=$(sed -n 's/^[[:space:]]*:version[[:space:]]*"\([^"]*\)".*/\1/p' "$asd_file" | head -n 1)
  if [ -z "$asd_ver" ]; then
    echo "Error: could not parse :version from ${asd_file}; pass a release tag explicitly." >&2
    exit 1
  fi
  printf 'v%s\n' "$asd_ver"
}

if [ -n "$VERSION_ARG" ]; then
  VERSION="$VERSION_ARG"
elif [ -n "${CL_GPUI_VERSION:-}" ]; then
  VERSION="$CL_GPUI_VERSION"
else
  VERSION=$(resolve_default_version)
fi

UNAME_S="${CL_GPUI_UNAME_S:-$(uname -s)}"
UNAME_M="${CL_GPUI_UNAME_M:-$(uname -m)}"

case "$UNAME_S" in
  Linux*)
    OS="linux"
    ;;
  Darwin*)
    OS="macos"
    ;;
  MINGW*|MSYS*|CYGWIN*)
    OS="windows"
    ;;
  *)
    echo "Unsupported OS: ${UNAME_S}. Build from source with 'make build-rust'." >&2
    exit 1
    ;;
esac

case "$UNAME_M" in
  x86_64|amd64|AMD64)
    ARCH="x86_64"
    ;;
  arm64|aarch64|ARM64)
    ARCH="arm64"
    ;;
  *)
    echo "Unsupported architecture: ${UNAME_M}. Build from source with 'make build-rust'." >&2
    exit 1
    ;;
esac

TARGET="${OS}-${ARCH}"

case "$TARGET" in
  linux-x86_64)
    ASSET="libgpui_ffi-linux-x86_64.so"
    LOCAL_NAME="libgpui_ffi.so"
    ;;
  macos-arm64)
    ASSET="libgpui_ffi-macos-arm64.dylib"
    LOCAL_NAME="libgpui_ffi.dylib"
    ;;
  macos-x86_64)
    ASSET="libgpui_ffi-macos-x86_64.dylib"
    LOCAL_NAME="libgpui_ffi.dylib"
    ;;
  windows-x86_64)
    ASSET="libgpui_ffi-windows-x86_64.dll"
    LOCAL_NAME="gpui_ffi.dll"
    ;;
  *)
    echo "Error: no prebuilt release binary is published for ${TARGET}." >&2
    echo "Supported prebuilt targets: linux-x86_64, macos-arm64, macos-x86_64, windows-x86_64." >&2
    echo "Build from source instead with: make build-rust" >&2
    exit 1
    ;;
esac

if [ "$VERSION" = "latest" ]; then
  BASE_URL="https://github.com/${REPO}/releases/latest/download"
else
  BASE_URL="https://github.com/${REPO}/releases/download/${VERSION}"
fi

if [ "$DRY_RUN" -eq 1 ]; then
  echo "VERSION=${VERSION}"
  echo "TARGET=${TARGET}"
  echo "ASSET=${ASSET}"
  echo "URL=${BASE_URL}/${ASSET}"
  echo "DEST=${DEST_DIR}/${LOCAL_NAME}"
  exit 0
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

echo "Downloading ${ASSET} (${VERSION}) from ${BASE_URL}..."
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
