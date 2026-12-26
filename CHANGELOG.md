# Changelog

All notable changes to `cl-gpui` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
(note: during `0.x`, minor versions may track breaking upstream `gpui` updates and
bump `GPUI_FFI_ABI_VERSION`).

## [0.1.0] - 2026-12-26

### Added
- **Layered architecture wrapping GPUI 0.3 (`gpui` + `gpui_platform`):**
  - Panic-safe Rust C-ABI bridge (`rust/`, ABI v3) with pure-scalar FFI (no `cffi-libffi` required).
  - Automatic ABI version handshake (`gpui-abi-version` / `gpui-abi-mismatch`) and hardware floating-point trap masking (`with-gpu-float-traps-masked`) for SBCL and ECL.
- **CLOS reactive views & declarative S-expression DSL:**
  - `defview` reactive slots, `with-batched-updates`, nested cached child views (`mount`), and `div`/`vstack`/`hstack`/`button`/`text`/`styled-text`/`uniform-list`/`anchored`/`img`/`svg`/`spacer`.
  - Linear gradient backgrounds (`linear-gradient`) accepted directly by `:bg` / `:background`.
- **2D GPU canvas & text shaping:**
  - `canvas` with `fill-rect`, `stroke-line`, `draw-text` (cached `ShapedLine`), vector paths (`fill-path`, `stroke-path`, `move-to`, `line-to`, `quad-to`, `cubic-to`, `close-path`), and nested GPU clipping (`clip-rect`).
  - UTF-8-aware `measure-text`, `text-x-for-index`, and `text-index-for-x`.
- **Full input, bidirectional IME, drag-and-drop & desktop primitives:**
  - Mouse, keyboard, capture-phase, scroll, hover, focus/blur, and bounds events with `stop-propagation` and `prevent-default`.
  - Bidirectional `EntityInputHandler` IME hooks (`on-text-input`, `on-text-mark`, `selected-text-range`, `marked-text-range`, `text-for-range`, `bounds-for-range`, `character-index-for-point`).
  - Custom fonts (`load-font-file`, `add-font-bytes`), native menus (`menu`, `menu-item`, `menu-separator`, `set-menus`), async file/save/alert dialogs (`prompt-open-paths`, `prompt-save-path`, `prompt-alert`), external file drop (`:on-file-drop` / `event-paths`), in-app drag-and-drop (`:drag-value` / `:drag-label` / `:on-drop` / `event-drag-value`), live window observers (`on-appearance-change`, `on-window-resize`), and rich clipboard (`clipboard-write` with `:metadata`, `clipboard-read-metadata`, `clipboard-write-image`, `clipboard-read-image`, plus X11/Wayland primary selection).
- **REPL live-reloading, testing, packaging & docs:**
  - Thread-safe `dispatch`, `refresh-all`, timers (`after`, `every`, `cancel-timer`), headless test runner, and 5 example apps (`hello-world`, `counter`, `todo`, `canvas-showcase`, `desktop-demo`).
  - Committed `rust/Cargo.lock`, prebuilt release workflow (`.github/workflows/release.yml`), `script/fetch-prebuilt.sh`, cross-platform CI (Ubuntu SBCL + ECL, macOS SBCL, Windows), `docs/API.md`, and `CONTRIBUTING.md`.
