# `cl-gpui` API Reference

Package: `#:cl-gpui` (nickname `#:gpui`; examples use local nickname `#:ui`).
Low-level CFFI bindings live in `#:cl-gpui.ffi`.

---

## 1. Runtime & Library Lifecycle

### `(load-gpui-library &optional path)`
Load the `libgpui_ffi` shared library and verify its C-ABI version against `cl-gpui.ffi:+expected-abi-version+`. Signals `gpui-library-not-found` if no matching binary can be located, or `gpui-abi-mismatch` if the loaded library's ABI version differs.

Search order (when `path` is omitted):
1. `CL_GPUI_LIB_PATH` environment variable (file or directory)
2. `<system-root>/lib/` (populated by `./script/fetch-prebuilt.sh`)
3. `<system-root>/rust/target/release/`
4. `<system-root>/rust/target/debug/`
5. Standard OS shared library search paths

### `(gpui-version)` → `string`
Return the semantic version string of the loaded `libgpui_ffi` library.

### `(gpui-abi-version)` → `integer`
Return the integer C-ABI version reported by `gpui_abi_version()`.

### `(running-p)` → `boolean`
Return `T` while a GPUI application loop is running.

### `(run on-ready &key (headless nil))` → `t`
Start the GPUI application event loop and invoke zero-argument function `on-ready` once initialized. Blocks until `(quit)` is called or the platform exits. Masks hardware floating-point traps (SBCL/ECL) around the GPU loop so Metal, Vulkan, and DirectX drivers cannot raise spurious Lisp arithmetic conditions.

Pass `:headless t` to run without a display server or GPU (for tests and CI).

### `(run-headless on-ready)` → `t`
Shorthand for `(run on-ready :headless t)`.

### `(start-in-background on-ready &key (headless nil))` → `bt:thread`
Launch `(run on-ready :headless headless)` on a dedicated thread (useful from SLIME/SLY on Linux). On macOS, AppKit requires GPUI to run on OS thread 0 — use `trivial-main-thread:call-in-main-thread` with `run` instead.

### `(quit)` → `t`
Gracefully shut down the running GPUI application loop.

### `(dispatch fn)` → `t`
Schedule zero-argument function `fn` to run on the GPUI UI thread. Safe to call from background REPL threads.

### `(after delay-ms fn)` → `timer-id`
Invoke `fn` once on the UI thread after `delay-ms` milliseconds.

### `(every interval-ms fn)` → `timer-id`
Invoke `fn` repeatedly on the UI thread every `interval-ms` milliseconds.

### `(cancel-timer timer-id)` → `t`
Cancel a timer returned by `after` or `every`.

### `(open-url url)` → `t`
Ask the OS to open `url` in the default browser or handler.

### `*callback-error-policy*`
Controls unhandled Lisp conditions inside C-invoked callbacks:
- `:render-error-view` (default) — log to `*error-output*` and render a red fallback banner in the view while keeping the app alive.
- `:warn` — log to `*error-output*` and return a safe default.
- `:record` — silently record into `*last-callback-error*` (useful in tests).

### `*last-callback-error*`
Most recent condition caught at a CFFI callback boundary (reset on `run`).

---

## 2. Conditions

- `gpui-error` (reader `gpui-error-message`) — base error condition for all `cl-gpui` errors.
- `gpui-ffi-error` — signals a Rust FFI call failure (carries `operation` and `gpui-error-message`).
- `gpui-library-not-found` — `libgpui_ffi` could not be located.
- `gpui-abi-mismatch` (readers `gpui-abi-expected`, `gpui-abi-actual`) — loaded shared library ABI does not match the Lisp bindings.
- `gpui-not-running-error` — operation requires an active `run` loop.

---

## 3. CLOS Views & Reactive State

### `view` (CLOS class)
Base class for all GPUI views. Readers: `view-id`, `view-window-id`, `view-mounted-p`.

Any `view` instance can be mounted either as a window root via `open-window` or embedded inside another view's render tree (directly as a child or via `mount`).

### `(defview name superclasses slots &rest options)`
Macro defining a CLOS subclass of `view`. Every slot with `:accessor` or `:writer` automatically generates an `:after` method that calls `(notify view)` whenever mutated while mounted, unless `:reactive nil` is specified on that slot.

### View Generic Functions
- `(render view)` → `element-node` — return the element tree for `view`.
- `(on-mount view window)` — called when `view` is mounted in `window`.
- `(on-unmount view)` — called when GPUI drops `view`.
- `(on-focus view)` — called when `view`'s `FocusHandle` gains keyboard focus.
- `(on-blur view)` — called when `view`'s `FocusHandle` loses keyboard focus.
- `(on-text-input view text &key range-start range-end)` — called when OS IME/text input commits `text`.
- `(on-text-mark view text &key range-start range-end)` — called when OS IME updates marked/composing `text`.
- `(selected-text-range view)` → `(values start end reversed-p)` or `nil` — report active UTF-16 selection range to OS IME (`EntityInputHandler`).
- `(marked-text-range view)` → `(values start end)` or `nil` — report active UTF-16 IME composition range.
- `(text-for-range view start end)` → `(values string adjusted-start adjusted-end)` or `nil` — supply surrounding buffer text to OS IME.
- `(bounds-for-range view start end element-x element-y element-w element-h)` → `(values x y w h)` or `nil` — supply window-space glyph bounds for IME candidate placement.
- `(character-index-for-point view x y)` → `integer` or `nil` — hit-test a window point to a UTF-16 character index for OS IME.
- `(on-appearance-change view appearance)` — called on a window's root view when OS light/dark appearance changes (`:light`, `:vibrant-light`, `:dark`, `:vibrant-dark`).
- `(on-window-resize view width height)` — called on a window's root view when logical window bounds change.

### Reactivity, Lookup & IME
- `(notify view)` → `view` — mark `view` dirty and schedule a scoped redraw of only `view`'s entity subtree.
- `(refresh-all)` → `t` — re-render every live view across all windows (ideal after redefining `render` in SLIME/SLY).
- `(with-batched-updates &body body)` — coalesce all `notify` calls inside `body` into one redraw per dirty view.
- `(find-view view-id)` → `view` or `nil`
- `(all-views)` → `list`
- `(enable-text-input view &key (enabled t) on-input)` → `view` — enable/disable OS IME (`EntityInputHandler`) on `view` (can be called before or after mounting).
- `(set-ime-cursor-bounds view x y width height)` → `view` — report window-space cursor rectangle to OS IME candidate windows.

---

## 4. Windows

### `(open-window view &key (title "cl-gpui") (width 800) (height 600) (centered t) (resizable t) (show-titlebar t) (focus t) (dialog nil))` → `window`
Open a native GPUI window hosting `view` as its root view. Readers on `window`: `window-id`, `window-view`.

### Window Controls & Queries
- `(close-window window-or-id)` → `t`
- `(set-window-title window-or-id title)` → `title`
- `(toggle-fullscreen window-or-id)` → `t`
- `(minimize-window window-or-id)` → `t`
- `(zoom-window window-or-id)` → `t`
- `(window-bounds window-or-id)` → `(values x y width height)`
- `(window-appearance window-or-id)` → `:light | :vibrant-light | :dark | :vibrant-dark`
- `(window-scale-factor window-or-id)` → `single-float`
- `(focus-view window-or-id view)` → `view`
- `(view-focused-p window-or-id view)` → `boolean`
- `(find-window window-id)` → `window` or `nil`
- `(all-windows)` → `list`

---

## 5. Custom Fonts, Native Menus, Dialogs & Clipboard

### Custom Fonts
- `(load-font-file path)` → `t` — read a TrueType/OpenType font file and register it with GPUI's `TextSystem`.
- `(add-font-bytes octets)` → `t` — register raw TTF/OTF `(unsigned-byte 8)` bytes with GPUI's `TextSystem`.

### Native Application Menus
- `(menu name &rest items)` — create a menu or nested submenu containing `menu-item`s, `menu-separator`s, nested `menu`s, lists, or `nil`.
- `(menu-item name on-action &key checked disabled)` — create a clickable item invoking zero-argument `on-action`.
- `(menu-separator)` — create a menu separator line.
- `(set-menus &rest menus)` → `t` — install the top-level native application menu bar, replacing any previous menus.

### Native File & Alert Dialogs (Asynchronous)
- `(prompt-open-paths &key (files t) (directories nil) (multiple nil) prompt on-result)` → `t` — open a native file/directory picker; `on-result` receives a list of path strings or `nil` if cancelled.
- `(prompt-save-path directory &key suggested-name on-result)` → `t` — open a native save dialog; `on-result` receives the chosen path string or `nil` if cancelled.
- `(prompt-alert window-or-id message &key (level :info) detail (buttons '("OK")) on-result)` → `t` — display a native modal alert (`:info`, `:warning`, `:critical`); `on-result` receives the 0-based clicked button index or `nil`.

### Clipboard & Primary Selection
- `(clipboard-read)` → `string` or `nil`
- `(clipboard-write text &key metadata)` → `text` — writes `text`, optionally attaching a string `metadata` tag.
- `(clipboard-read-metadata)` → `string` or `nil` — reads metadata attached to the current clipboard text item.
- `(clipboard-write-image octets &key (format :png))` → `t` — writes encoded image bytes (`:png`, `:jpeg`, `:webp`, `:gif`, `:svg`, `:bmp`, `:tiff`, `:ico`).
- `(clipboard-read-image)` → `(values octets format-keyword)` or `(values nil nil)`
- `(primary-selection-read)` → `string` or `nil` (Linux/FreeBSD X11/Wayland; returns `nil` on macOS/Windows)
- `(primary-selection-write text)` → `text` (no-op on macOS/Windows)

---

## 6. Colors, Gradients & Units

- `(rgb r g b)`, `(rgba r g b &optional (a 1.0f0))` — integers `> 1` are normalized `0..255`; floats are used in `0.0..1.0`.
- `(hsla h s l &optional (a 1.0f0))`
- `(hex-color value &optional (alpha 1.0f0))` — accepts `#xRRGGBB`, `"#RGB"`, `"#RRGGBB"`, or `"#RRGGBBAA"`.
- `(with-alpha color-spec alpha)`
- `(coerce-color spec)` — accepts `color`, integer, hex string, or named keyword (`:white`, `:black`, `:transparent`, `:red`, `:green`, `:blue`, `:slate-950`..`:slate-50`, `:indigo-700`..`:indigo-400`, `:emerald-600`, `:emerald-500`, `:rose-600`, `:rose-500`, `:amber-500`, etc.).
- `(linear-gradient angle from to &key (from-pct 0.0f0) (to-pct 1.0f0))` — pass directly to `:bg` / `:background` on any container (`angle` in degrees: `0` bottom-to-top, `90` left-to-right, `180` top-to-bottom).
- Units: `(px n)`, `(rems n)`, `(pct n)` (`0..100` or `0.0..1.0`), `(auto)`, `:full`, `:half`, `:auto`, `(coerce-length spec)`.

---

## 7. Declarative Element DSL

All container children automatically skip `nil`, flatten nested lists, coerce strings/numbers to text nodes, and mount embedded `view` instances.

| Macro / Function | Purpose |
|---|---|
| `(div (&rest props) &body children)` / `make-div` | Styled flex/grid container |
| `(vstack (&rest props) &body children)` | Flex column (`:flex :col`) |
| `(hstack (&rest props) &body children)` | Flex row (`:flex :row`) |
| `(box (&rest props) &body children)` | Alias for `div` |
| `(button (&rest props) &body children)` | Interactive button with pointer cursor & hover/active defaults |
| `(spacer &rest props)` | Flexible spacer (`:flex-1 t`) |
| `(text fmt &rest args)` / `make-text` | Plain text node |
| `(styled-text text &key runs font-family (color :white))` | Multi-span styled text |
| `(text-run length &key color bg font-family font-weight font-style underline underline-wavy underline-thickness strikethrough strikethrough-thickness)` | Character-length run specification (translated to UTF-8 bytes automatically) |
| `(canvas (&rest props) &body commands)` / `make-canvas` | Batched 2D GPU canvas |
| `(fill-rect x y w h color &key border-color border-width radius)` | Canvas filled/bordered rounded rectangle |
| `(stroke-line x1 y1 x2 y2 color &key (width 1.0))` | Canvas anti-aliased line stroke |
| `(fill-path color &rest ops)` / `(stroke-path color width &rest ops)` | Canvas filled/stroked vector paths (`move-to`, `line-to`, `quad-to`, `cubic-to`, `close-path`) |
| `(clip-rect (x y w h) &body commands)` / `make-clip-rect` | Nested GPU `ContentMask` clip region around canvas commands |
| `(draw-text x y text &key font-family (font-size 14.0) line-height (color :white) runs)` | Canvas shaped multi-span text |
| `(uniform-list (&rest props) item-fn)` / `make-uniform-list` | Virtualized uniform-height scrollable list (`:id`, `:count`, plus style props) |
| `(scroll-to-item list-id index &key (strategy :nearest))` | Scroll a `uniform-list` (`:top`, `:center`, `:bottom`, `:nearest`) |
| `(anchored (&rest props) child)` / `make-anchored` | Viewport-clamped deferred overlay (`:x`, `:y`, `:anchor`, `:deferred`, `:priority`) |
| `(img (&rest props))` / `make-img` | Raster image (`:src`, `:fit` `:fill`/`:contain`/`:cover`/`:scale-down`/`:none`, plus style props) |
| `(svg (&rest props))` / `make-svg` | Vector SVG icon (`:path`, plus style props) |
| `(mount child-view &rest style-props)` | Mount a nested CLOS `view` (supplying `style-props` enables GPUI `Entity::cached` subtree caching) |

### Supported Container Properties
- **Identity:** `:id`
- **Flex & Grid:** `:flex` (`t`, `:1`, `:row`, `:col`, `:row-reverse`, `:col-reverse`), `:flex-direction`, `:flex-wrap`, `:flex-grow`, `:flex-shrink`, `:flex-1`, `:grid`, `:grid-cols`, `:grid-rows`, `:col-span`, `:row-span`, `:justify` / `:justify-content`, `:items` / `:align-items`, `:self` / `:align-self`, `:gap`, `:gap-x`, `:gap-y`
- **Sizing & Spacing:** `:size`, `:w`/`:width`, `:h`/`:height`, `:min-w`, `:max-w`, `:min-h`, `:max-h`, `:p`/`:padding`, `:px`, `:py`, `:pt`, `:pr`, `:pb`, `:pl`, `:m`/`:margin`, `:mx`, `:my`, `:mt`, `:mr`, `:mb`, `:ml`
- **Positioning & Layering:** `:position` (`:relative`, `:absolute`), `:top`, `:right`, `:bottom`, `:left`, `:z-index`, `:tab-index`
- **Appearance:** `:bg`/`:background` (color or `linear-gradient`), `:color`/`:text-color`, `:border`/`:border-width`, `:border-t`/`:border-r`/`:border-b`/`:border-l`, `:border-color`, `:border-dashed`, `:rounded`/`:radius`/`:border-radius` (number, `:none`..`:full`, or 4-element list), `:opacity`, `:shadow` (`:none`, `:sm`, `:md`, `:lg`, `:xl`, `:2xl`), `:cursor`, `:overflow`, `:overflow-x`, `:overflow-y` (`:visible`, `:hidden`, `:scroll`)
- **Typography:** `:text-size`, `:font-weight` (`:thin`..`:black` or `100..900`), `:font-family`, `:text-align` (`:left`, `:center`, `:right`), `:line-height`, `:truncate`, `:whitespace` (`:nowrap`)
- **Interactive States:** `:hover (:bg ... :color ... :border-color ...)`, `:hover-bg`, `:hover-color`, `:hover-border-color`, `:active (:bg ... :opacity ...)`, `:active-bg`, `:active-opacity`
- **Events & Drag-and-Drop:** `:on-click`, `:on-mouse-down`, `:on-mouse-up`, `:on-mouse-move`, `:on-hover`, `:on-key-down`, `:capture-key-down`, `:on-key-up`, `:on-modifiers-changed`, `:on-scroll`, `:on-bounds`, `:on-file-drop`, `:drag-value`, `:drag-label`, `:on-drop`

---

## 8. Text Measurement & Hit-Testing

All character indices are Common Lisp character offsets (translated automatically to/from UTF-8 byte offsets):

- `(measure-text text &key window font-family (font-size 14.0) (font-weight :normal) (font-style :normal))` → `(values width ascent descent line-height)`
- `(text-x-for-index text char-index &key window font-family (font-size 14.0) (font-weight :normal) (font-style :normal))` → `single-float`
- `(text-index-for-x text x &key window font-family (font-size 14.0) (font-weight :normal) (font-style :normal))` → `fixnum`

---

## 9. Events & Propagation

`event` struct accessors:
- `event-kind`: `:click`, `:mouse-down`, `:mouse-up`, `:mouse-move`, `:hover`, `:key-down`, `:key-up`, `:modifiers-changed`, `:scroll`, `:focus-in`, `:focus-out`, `:bounds-changed`, `:text-input`, `:text-mark`, `:appearance-changed`, `:file-drop`, `:drop`
- Pointer: `event-x`, `event-y`, `event-button`, `event-click-count`, `event-hovered-p`
- Scroll: `event-delta-x`, `event-delta-y`, `event-scroll-is-lines-p`, `event-scroll-phase`
- Keyboard: `event-key`, `event-key-char`, `event-modifiers`, `event-is-held-p`, `event-prefer-character-input-p`, plus predicates `shift-p`, `control-p`, `alt-p`, `platform-p`, `function-p`
- Bounds & IME: `event-bounds-x`, `event-bounds-y`, `event-bounds-width`, `event-bounds-height`, `event-range-start`, `event-range-end`, `event-selected-range-start`, `event-selected-range-end`, `event-text`
- Appearance & Drag/Drop: `event-appearance`, `event-paths` (dropped OS file paths on `:file-drop`), `event-drag-value` (dropped Lisp object on `:drop`)
- Propagation control (call inside any event handler, or return `:stop` / `:prevent-default`): `(stop-propagation)`, `(prevent-default)`.

---

## 10. Headless Testing Dispatchers

For automated integration tests inside `(run-headless ...)`:
- `(dispatch-click window-or-id x y &key (button :left))`
- `(dispatch-mouse-move window-or-id x y &key button modifiers)`
- `(dispatch-scroll window-or-id x y dx dy &key (lines nil) modifiers)`
- `(dispatch-key window-or-id key &key modifiers)`
- `(dispatch-key-up window-or-id key &key modifiers)`
- `(dispatch-text-input window-or-id view text)`
- `(dispatch-text-mark window-or-id view text &key range-start range-end selected-range-start selected-range-end)`

---

## 11. Reusable Components

### Single-Line Text Input (`text-input`)

`text-input` is a reusable CLOS `view` subclass for single-line editable text. Embed it inside any parent view with `(mount input ...)`.

- `(make-text-input &key id value placeholder on-change on-submit font-size font-family height padding-x bg color placeholder-color border-color focus-border-color selection-color caret-color rounded)`
- Accessors & queries:
  - `(text-input-value input)` / `(setf (text-input-value input) string)` — current single-line value (CR/LF stripped)
  - `(text-input-placeholder input)` / `(setf (text-input-placeholder input) string)`
  - `(text-input-cursor input)` — current Lisp character offset
  - `(text-input-selection input)` → `(values start end)` or `nil`
  - `(text-input-selected-text input)` → selected substring or `""`
  - `(text-input-marked-range input)` → `(start . end)` or `nil` (active IME composition range)
  - `(text-input-marked-text input)` → active composing substring or `""`
  - `(text-input-focused-p input)` → boolean
- Programmatic editing:
  - `(text-input-insert input string)` — insert or replace active selection / marked range (fires `on-change`)
  - `(text-input-select-all input)`
  - `(text-input-clear input)`
- Events (slot callbacks `:on-change` / `:on-submit` or CLOS methods):
  - `(on-change input value)` — invoked when user edits change the value
  - `(on-submit input value)` — invoked on Enter/Return (when not committing an active IME composition)
- Built-in interactions: click/drag/double-click/triple-click selection, keyboard cursor & word navigation (`Left`/`Right`/`Home`/`End` + `Shift` selection), `Backspace`/`Delete` (character, word, selection), clipboard shortcuts (`Cmd`/`Ctrl` + `A`/`C`/`X`/`V`), Unicode input, and bidirectional OS IME composition.
