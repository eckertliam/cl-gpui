# Contributing to `cl-gpui`

Thank you for your interest in contributing to `cl-gpui`!

`cl-gpui` is designed to stay a **general-purpose, idiomatic Common Lisp wrapper around GPUI**. New primitives should mirror GPUI's clean desktop/UI abstractions rather than hardcoding domain-specific logic for a single application.

---

## Development Setup

### Prerequisites
- **Rust (`stable`)** with `clippy` (`rustup component add clippy`)
- **Platform GPUI system libraries** (see [README.md](README.md#prerequisites--building))
- **SBCL** (or another CFFI-compatible Common Lisp) with `cffi`, `alexandria`, `bordeaux-threads`, and `fiveam`

### Build & Test Locally

```sh
# Build the Rust C-ABI bridge and run clippy, Rust tests, example load, and SBCL headless tests:
make test
```

All PRs must pass:
- `cargo clippy --all-targets -- -D warnings` (zero warnings)
- `cargo test`
- Clean SBCL compilation of `cl-gpui`, `cl-gpui/examples`, and `cl-gpui/tests` (zero warnings/style-warnings)
- Full FiveAM unit + headless GPUI test suite (`(asdf:test-system "cl-gpui")`)

---

## Architecture & Coding Guidelines

1. **Pure-scalar C ABI:** Keep `extern "C"` functions in `rust/src/` using scalars, pointers, and out-pointers (avoid passing C structs by value) so core `cffi` works without `cffi-libffi` / `libffi-dev`.
2. **Panic safety at the FFI boundary:** Wrap every `extern "C"` entrypoint in `ffi_guard(...)` so Rust panics never unwind into Lisp, and catch Lisp conditions inside every `cffi:defcallback` trampoline so Lisp restarts never unwind into Rust.
3. **Header & ABI parity:**
   - Keep `rust/include/gpui_ffi.h`, `rust/src/lib.rs`, and `src/ffi/bindings.lisp` strictly in sync.
   - Whenever you make a breaking change to any existing `extern "C"` signature, struct layout, or callback signature, bump **both** `GPUI_FFI_ABI_VERSION` in `rust/src/lib.rs` (and `rust/include/gpui_ffi.h`) and `+expected-abi-version+` in `src/ffi/library.lisp`.
4. **Cross-platform gating:** GPUI has platform-specific APIs (for example, `read_from_primary`/`write_to_primary` only exist on Linux/FreeBSD). Guard platform-specific calls with `#[cfg(...)]` so Ubuntu, macOS, and Windows CI builds all remain green.
5. **Memory & callback lifecycle:** Ensure every owned C pointer is freed on non-local exits via `unwind-protect`, and every dynamic Lisp callback has a deterministic release point (per-frame render, list range begin, view unmount, or menu replacement).
6. **Tests for every primitive:** Add unit tests in `tests/unit-tests.lisp` and headless integration tests in `tests/headless-tests.lisp` for any new feature or bug fix.

---

## Cutting a Release

1. Update `:version` in `cl-gpui.asd`, `version` in `rust/Cargo.toml`, and `CHANGELOG.md`.
2. Ensure `rust/Cargo.lock` is up to date (`cd rust && cargo check`).
3. Tag and push a semantic version tag (`git tag v0.2.0 && git push origin v0.2.0`).
4. `.github/workflows/release.yml` automatically builds release binaries for Linux (`x86_64`), macOS (`arm64` & `x86_64`), and Windows (`x86_64`), computes `SHA256SUMS.txt`, and publishes the GitHub Release.
