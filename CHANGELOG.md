# Changelog

All notable changes to `cl-gpui` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
(note: during `0.x`, minor versions may track breaking upstream `gpui` updates and
bump `GPUI_FFI_ABI_VERSION`).

## [Unreleased]

### Added
- **C-ABI version handshake (`gpui-abi-version` / `gpui-abi-mismatch`):** `load-gpui-library` now checks `gpui_abi_version()` against `cl-gpui.ffi:+expected-abi-version+` (currently `2`) and signals a clear `gpui-abi-mismatch` condition when the shared library is out of date.
- **Prebuilt binary distribution & release automation:**
  - Committed `rust/Cargo.lock` for reproducible builds.
  - Added `.github/workflows/release.yml` to build `libgpui_ffi` for Linux (`x86_64`), macOS (`arm64` & `x86_64`), and Windows (`x86_64`) with `SHA256SUMS.txt` on `v*.*.*` tags.
  - Added `script/fetch-prebuilt.sh` (and `make fetch-prebuilt`) to download and SHA-256-verify prebuilt binaries into `lib/`, which `load-gpui-library` checks automatically.
- **Custom font loading:** `load-font-file` and `add-font-bytes` to register TrueType/OpenType fonts into GPUI's `TextSystem`.
- **Native application menus:** `menu`, `menu-item`, `menu-separator`, and `set-menus` with reusable Lisp action callbacks and nested submenus.
- **Native file & alert dialogs:** asynchronous `prompt-open-paths`, `prompt-save-path`, and `prompt-alert`.
- **External file drag-and-drop:** `:on-file-drop` container handler delivering dropped filesystem paths via `event-paths`.
- **Live window observers:** CLOS generic functions `on-appearance-change` and `on-window-resize` wired to GPUI's `observe_window_appearance` and `observe_window_bounds`.
- **Linear gradient backgrounds:** `linear-gradient` accepted directly by `:bg` / `:background`.
- **Documentation:** `docs/API.md`, `CONTRIBUTING.md`, and `CHANGELOG.md`.
- **Cross-platform CI:** expanded `.github/workflows/ci.yml` to run Rust + SBCL headless integration tests on both Ubuntu and macOS, plus Rust builds/tests on Windows.

### Fixed
- **macOS & Windows build failure:** gated GPUI's Linux/FreeBSD-only `read_from_primary` / `write_to_primary` behind `#[cfg(any(target_os = "linux", target_os = "freebsd"))]`.
- **GPU floating-point trap safety:** wrapped GPUI's event loop in `with-gpu-float-traps-masked` on SBCL and ECL so Metal, Vulkan, and DirectX drivers do not trigger spurious Lisp arithmetic traps.
- **Virtualized `uniform-list` callback leak:** added `list_range_begin` callback notification and range-scoped `*list-row-callbacks*` so row event handlers are freed before each visible range render instead of accumulating across scrolls.
- **`UniformListScrollHandle` lifecycle:** tracked active list IDs per view and evicted unused scroll handles when a list is unmounted or its owning view drops.
- **Pre-mount child view configuration:** called `apply_pending_view_config` inside `LispView::new_child` so `enable-text-input`, `set-ime-cursor-bounds`, and focus hooks configured before mounting take effect immediately.

## [0.1.0] - 2026-12-26

### Added
- Initial release of `cl-gpui` wrapping GPUI 0.3 (`gpui` + `gpui_platform`).
- Layered architecture: panic-safe Rust `gpui-ffi` cdylib, pure-scalar CFFI bindings (`:cl-gpui.ffi`), and idiomatic Common Lisp API (`:cl-gpui`).
- CLOS `defview` reactive views with nested cached child views (`mount`), focus management, and OS IME (`EntityInputHandler`).
- Declarative S-expression UI DSL (`div`, `vstack`, `hstack`, `button`, `text`, `styled-text`, `canvas`, `uniform-list`, `anchored`, `img`, `svg`, `spacer`).
- Batched 2D GPU canvas (`fill-rect`, `stroke-line`, `draw-text`) with cached `ShapedLine` painting and UTF-8-aware text measurement/hit-testing (`measure-text`, `text-x-for-index`, `text-index-for-x`).
- Full mouse, keyboard, capture-phase, scroll, hover, and bounds events with `stop-propagation` and `prevent-default`.
- Clipboard, timers (`after`, `every`, `cancel-timer`), thread-safe REPL `dispatch` / `refresh-all`, headless testing mode, and four example apps (`hello-world`, `counter`, `todo`, `canvas-showcase`).
