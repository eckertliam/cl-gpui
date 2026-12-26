/*
 * gpui_ffi.h — C-ABI interface for cl-gpui (Common Lisp bindings to GPUI).
 *
 * Ownership & lifetime rules:
 *  - Every `GpuiNode*` created with `gpui_node_div` or `gpui_node_text` is owned
 *    by the caller until either:
 *      (a) passed to `gpui_node_child(parent, child)` (transfers ownership to parent),
 *      (b) returned from the registered `render_cb` (transfers ownership to Rust), or
 *      (c) freed explicitly via `gpui_node_free(node)` (e.g., on error/unwind).
 *  - All strings passed into C-ABI functions are UTF-8 NUL-terminated and copied
 *    immediately; the caller retains ownership of its string buffers.
 *  - Returned `const char*` pointers from `gpui_version()` and `gpui_last_error()`
 *    are borrowed and must not be freed by the caller.
 *  - Every `gpui_*` entrypoint catches Rust panics internally; panics never unwind
 *    across the FFI boundary.
 */

#ifndef GPUI_FFI_H
#define GPUI_FFI_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct GpuiNode GpuiNode;

typedef struct {
    float r;
    float g;
    float b;
    float a;
} GpuiRgba;

/* Length tag: 0 = Auto, 1 = Px, 2 = Rems, 3 = Relative (0.0..=1.0) */
typedef struct {
    uint8_t tag;
    float value;
} GpuiLength;

typedef enum {
    GPUI_FLEX_ROW = 0,
    GPUI_FLEX_COL = 1,
    GPUI_FLEX_ROW_REVERSE = 2,
    GPUI_FLEX_COL_REVERSE = 3
} GpuiFlexDirection;

typedef enum {
    GPUI_JUSTIFY_START = 0,
    GPUI_JUSTIFY_END = 1,
    GPUI_JUSTIFY_CENTER = 2,
    GPUI_JUSTIFY_BETWEEN = 3,
    GPUI_JUSTIFY_AROUND = 4,
    GPUI_JUSTIFY_EVENLY = 5
} GpuiJustifyContent;

typedef enum {
    GPUI_ALIGN_START = 0,
    GPUI_ALIGN_END = 1,
    GPUI_ALIGN_CENTER = 2,
    GPUI_ALIGN_BASELINE = 3,
    GPUI_ALIGN_STRETCH = 4
} GpuiAlignItems;

typedef enum {
    GPUI_OVERFLOW_VISIBLE = 0,
    GPUI_OVERFLOW_HIDDEN = 1,
    GPUI_OVERFLOW_SCROLL = 2
} GpuiOverflow;

typedef enum {
    GPUI_CURSOR_ARROW = 0,
    GPUI_CURSOR_POINTER = 1,
    GPUI_CURSOR_IBEAM = 2,
    GPUI_CURSOR_GRAB = 3,
    GPUI_CURSOR_GRABBING = 4,
    GPUI_CURSOR_NOT_ALLOWED = 5
} GpuiCursor;

typedef enum {
    GPUI_TEXT_LEFT = 0,
    GPUI_TEXT_CENTER = 1,
    GPUI_TEXT_RIGHT = 2
} GpuiTextAlign;

typedef enum {
    GPUI_POSITION_RELATIVE = 0,
    GPUI_POSITION_ABSOLUTE = 1
} GpuiPosition;

typedef enum {
    GPUI_SHADOW_NONE = 0,
    GPUI_SHADOW_SM = 1,
    GPUI_SHADOW_MD = 2,
    GPUI_SHADOW_LG = 3,
    GPUI_SHADOW_XL = 4,
    GPUI_SHADOW_XXL = 5
} GpuiShadow;

typedef enum {
    GPUI_EVENT_CLICK = 1,
    GPUI_EVENT_MOUSE_DOWN = 2,
    GPUI_EVENT_MOUSE_UP = 3,
    GPUI_EVENT_HOVER = 4,
    GPUI_EVENT_KEY_DOWN = 5,
    GPUI_EVENT_SCROLL = 6
} GpuiEventKind;

/* Modifier bitmask */
#define GPUI_MOD_SHIFT    (1u << 0)
#define GPUI_MOD_CONTROL  (1u << 1)
#define GPUI_MOD_ALT      (1u << 2)
#define GPUI_MOD_PLATFORM (1u << 3)

typedef struct {
    uint32_t kind;
    float x;
    float y;
    float delta_x;
    float delta_y;
    uint32_t button;
    uint32_t click_count;
    uint32_t modifiers;
    uint8_t hovered;
    const char *key;
    const char *key_char;
} GpuiEvent;

typedef struct {
    const char *title;
    float width;
    float height;
    bool centered;
    bool resizable;
    bool show_titlebar;
    bool focus;
    bool is_dialog;
} GpuiWindowOptions;

typedef GpuiNode *(*GpuiRenderCallback)(uint64_t view_id, uint64_t window_id);
typedef void (*GpuiEventCallback)(uint64_t callback_id,
                                  uint64_t view_id,
                                  uint64_t window_id,
                                  const GpuiEvent *event);
typedef void (*GpuiDispatchCallback)(uint64_t thunk_id);
typedef void (*GpuiViewDropCallback)(uint64_t view_id);
typedef void (*GpuiWindowCloseCallback)(uint64_t window_id);
typedef void (*GpuiReadyCallback)(void);

/* Diagnostics */
const char *gpui_version(void);
const char *gpui_last_error(void);

/* Lifecycle & runtime */
int32_t gpui_set_callbacks(GpuiRenderCallback render_cb,
                           GpuiEventCallback event_cb,
                           GpuiDispatchCallback dispatch_cb,
                           GpuiViewDropCallback view_drop_cb,
                           GpuiWindowCloseCallback window_close_cb);
int32_t gpui_app_run(bool headless, GpuiReadyCallback on_ready);
int32_t gpui_app_quit(void);

/* Thread-safe commands (safe from UI callbacks AND SLIME/SLY REPL threads) */
uint64_t gpui_open_window(const GpuiWindowOptions *opts, uint64_t view_id);
int32_t gpui_window_close(uint64_t window_id);
int32_t gpui_window_set_title(uint64_t window_id, const char *title);
int32_t gpui_window_focus_view(uint64_t window_id, uint64_t view_id);
int32_t gpui_view_notify(uint64_t view_id);
int32_t gpui_refresh_all(void);
int32_t gpui_dispatch(uint64_t thunk_id);

/* Headless testing & automation helpers */
int32_t gpui_window_dispatch_click(uint64_t window_id, float x, float y, uint32_t button);
int32_t gpui_window_dispatch_key(uint64_t window_id, const char *key, uint32_t modifiers);

/* Element tree builders */
GpuiNode *gpui_node_div(const char *id_or_null);
GpuiNode *gpui_node_text(const char *utf8_text);
void gpui_node_free(GpuiNode *node);
void gpui_node_child(GpuiNode *parent, GpuiNode *child);

/* Layout & Flex */
void gpui_node_flex(GpuiNode *node, bool enabled);
void gpui_node_flex_direction(GpuiNode *node, uint32_t dir);
void gpui_node_flex_wrap(GpuiNode *node, bool wrap);
void gpui_node_flex_grow(GpuiNode *node, float grow);
void gpui_node_flex_shrink(GpuiNode *node, float shrink);
void gpui_node_flex_1(GpuiNode *node);
void gpui_node_justify_content(GpuiNode *node, uint32_t justify);
void gpui_node_align_items(GpuiNode *node, uint32_t align);
void gpui_node_align_self(GpuiNode *node, uint32_t align);
void gpui_node_gap(GpuiNode *node, float px);
void gpui_node_gap_x(GpuiNode *node, float px);
void gpui_node_gap_y(GpuiNode *node, float px);

/* Sizing (tag: 0 = Auto, 1 = Px, 2 = Rems, 3 = Relative 0.0..=1.0) */
void gpui_node_width(GpuiNode *node, uint8_t tag, float value);
void gpui_node_height(GpuiNode *node, uint8_t tag, float value);
void gpui_node_min_width(GpuiNode *node, uint8_t tag, float value);
void gpui_node_max_width(GpuiNode *node, uint8_t tag, float value);
void gpui_node_min_height(GpuiNode *node, uint8_t tag, float value);
void gpui_node_max_height(GpuiNode *node, uint8_t tag, float value);

/* Spacing (px) */
void gpui_node_padding(GpuiNode *node, float top, float right, float bottom, float left);
void gpui_node_margin(GpuiNode *node, float top, float right, float bottom, float left);

/* Positioning */
void gpui_node_position(GpuiNode *node, uint32_t pos);
void gpui_node_inset(GpuiNode *node,
                     bool has_top, float top,
                     bool has_right, float right,
                     bool has_bottom, float bottom,
                     bool has_left, float left);

/* Appearance */
void gpui_node_bg(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_text_color(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_border_width(GpuiNode *node, float top, float right, float bottom, float left);
void gpui_node_border_color(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_border_dashed(GpuiNode *node, bool dashed);
void gpui_node_rounded(GpuiNode *node, float tl, float tr, float br, float bl);
void gpui_node_opacity(GpuiNode *node, float opacity);
void gpui_node_shadow(GpuiNode *node, uint32_t shadow);
void gpui_node_cursor(GpuiNode *node, uint32_t cursor);
void gpui_node_overflow(GpuiNode *node, uint32_t overflow_x, uint32_t overflow_y);

/* Typography */
void gpui_node_text_size(GpuiNode *node, float px);
void gpui_node_font_weight(GpuiNode *node, uint16_t weight);
void gpui_node_font_family(GpuiNode *node, const char *family);
void gpui_node_text_align(GpuiNode *node, uint32_t align);
void gpui_node_line_height(GpuiNode *node, float px);

/* Interactive state style overrides */
void gpui_node_hover_bg(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_hover_text_color(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_hover_border_color(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_active_bg(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_active_opacity(GpuiNode *node, float opacity);

/* Event handlers */
void gpui_node_on_click(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_mouse_down(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_mouse_up(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_hover(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_key_down(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_scroll(GpuiNode *node, uint64_t callback_id);

#ifdef __cplusplus
}
#endif

#endif /* GPUI_FFI_H */
