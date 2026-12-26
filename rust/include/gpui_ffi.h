/*
 * gpui_ffi.h — C-ABI interface for cl-gpui (Common Lisp bindings to GPUI).
 *
 * Ownership & lifetime rules:
 *  - Every `GpuiNode*` created with `gpui_node_*` is owned by the caller until:
 *      (a) passed to `gpui_node_child(parent, child)` (transfers ownership),
 *      (b) returned from `render_cb` or `list_item_cb` (transfers ownership), or
 *      (c) freed explicitly via `gpui_node_free(node)`.
 *  - Strings passed into C-ABI functions are UTF-8 NUL-terminated and copied
 *    immediately; the caller retains ownership of its string buffers.
 *  - `const char*` from `gpui_version()` and `gpui_last_error()` are borrowed.
 *  - `char*` from `gpui_clipboard_read()` and `gpui_primary_read()` are owned
 *    and must be freed with `gpui_string_free()`.
 *  - All scalar-argument functions avoid struct-by-value ABI dependencies.
 *  - Every `gpui_*` entrypoint catches Rust panics internally.
 */

#ifndef GPUI_FFI_H
#define GPUI_FFI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GPUI_FFI_ABI_VERSION 3u

typedef struct GpuiNode GpuiNode;
typedef struct GpuiMenu GpuiMenu;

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
    GPUI_CURSOR_NOT_ALLOWED = 5,
    GPUI_CURSOR_CROSSHAIR = 6,
    GPUI_CURSOR_EW_RESIZE = 7,
    GPUI_CURSOR_NS_RESIZE = 8,
    GPUI_CURSOR_COL_RESIZE = 9,
    GPUI_CURSOR_ROW_RESIZE = 10,
    GPUI_CURSOR_NESW_RESIZE = 11,
    GPUI_CURSOR_NWSE_RESIZE = 12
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
    GPUI_ANCHOR_TOP_LEFT = 0,
    GPUI_ANCHOR_TOP_RIGHT = 1,
    GPUI_ANCHOR_BOTTOM_LEFT = 2,
    GPUI_ANCHOR_BOTTOM_RIGHT = 3,
    GPUI_ANCHOR_TOP_CENTER = 4,
    GPUI_ANCHOR_BOTTOM_CENTER = 5
} GpuiAnchor;

typedef enum {
    GPUI_OBJECT_FIT_CONTAIN = 0,
    GPUI_OBJECT_FIT_COVER = 1,
    GPUI_OBJECT_FIT_FILL = 2,
    GPUI_OBJECT_FIT_SCALE_DOWN = 3,
    GPUI_OBJECT_FIT_NONE = 4
} GpuiObjectFit;

typedef enum {
    GPUI_SCROLL_STRATEGY_TOP = 0,
    GPUI_SCROLL_STRATEGY_CENTER = 1,
    GPUI_SCROLL_STRATEGY_BOTTOM = 2,
    GPUI_SCROLL_STRATEGY_NEAREST = 3
} GpuiScrollStrategy;

typedef enum {
    GPUI_EVENT_CLICK = 1,
    GPUI_EVENT_MOUSE_DOWN = 2,
    GPUI_EVENT_MOUSE_UP = 3,
    GPUI_EVENT_HOVER = 4,
    GPUI_EVENT_KEY_DOWN = 5,
    GPUI_EVENT_SCROLL = 6,
    GPUI_EVENT_KEY_UP = 7,
    GPUI_EVENT_MOUSE_MOVE = 8,
    GPUI_EVENT_MODIFIERS_CHANGED = 9,
    GPUI_EVENT_FOCUS_IN = 10,
    GPUI_EVENT_FOCUS_OUT = 11,
    GPUI_EVENT_BOUNDS_CHANGED = 12,
    GPUI_EVENT_TEXT_INPUT = 13,
    GPUI_EVENT_TEXT_MARK = 14,
    GPUI_EVENT_APPEARANCE_CHANGED = 15,
    GPUI_EVENT_FILE_DROP = 16,
    GPUI_EVENT_DROP = 17
} GpuiEventKind;

typedef enum {
    GPUI_IME_QUERY_SELECTED_RANGE = 1,
    GPUI_IME_QUERY_MARKED_RANGE = 2,
    GPUI_IME_QUERY_TEXT_FOR_RANGE = 3,
    GPUI_IME_QUERY_BOUNDS_FOR_RANGE = 4,
    GPUI_IME_QUERY_CHAR_INDEX_FOR_POINT = 5
} GpuiImeQueryKind;

/* Modifier bitmask */
#define GPUI_MOD_SHIFT    (1u << 0)
#define GPUI_MOD_CONTROL  (1u << 1)
#define GPUI_MOD_ALT      (1u << 2)
#define GPUI_MOD_PLATFORM (1u << 3)
#define GPUI_MOD_FUNCTION (1u << 4)

/* Event callback return bitflags */
#define GPUI_ACTION_STOP_PROPAGATION (1u << 0)
#define GPUI_ACTION_PREVENT_DEFAULT  (1u << 1)

typedef struct {
    uint8_t has_value;
    uint8_t reversed;
    int64_t start;
    int64_t end;
    float bounds_x;
    float bounds_y;
    float bounds_w;
    float bounds_h;
    int64_t char_index;
    char *text_utf8;
} GpuiImeQueryResult;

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
    uint8_t is_held;
    uint8_t prefer_character_input;
    uint8_t scroll_is_lines;
    uint32_t scroll_phase;
    float bounds_x;
    float bounds_y;
    float bounds_w;
    float bounds_h;
    int64_t range_start;
    int64_t range_end;
    uint32_t appearance;
    const char *key;
    const char *key_char;
    const char *text;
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
typedef uint32_t (*GpuiEventCallback)(uint64_t callback_id,
                                      uint64_t view_id,
                                      uint64_t window_id,
                                      const GpuiEvent *event);
typedef void (*GpuiDispatchCallback)(uint64_t thunk_id);
typedef void (*GpuiViewDropCallback)(uint64_t view_id);
typedef void (*GpuiWindowCloseCallback)(uint64_t window_id);
typedef GpuiNode *(*GpuiListItemCallback)(uint64_t callback_id,
                                          uint64_t view_id,
                                          uint64_t window_id,
                                          size_t index);
typedef void (*GpuiListRangeBeginCallback)(uint64_t callback_id);
typedef void (*GpuiTimerCallback)(uint64_t timer_id);
typedef void (*GpuiDialogCallback)(uint64_t request_id,
                                   int32_t status,
                                   int64_t choice_index,
                                   const char *payload_utf8);
typedef void (*GpuiImeQueryCallback)(uint64_t view_id,
                                     uint32_t query_kind,
                                     int64_t arg_start,
                                     int64_t arg_end,
                                     float arg_x,
                                     float arg_y,
                                     float arg_w,
                                     float arg_h,
                                     GpuiImeQueryResult *out_result);
typedef void (*GpuiReadyCallback)(void);

/* Diagnostics & memory */
const char *gpui_version(void);
uint32_t gpui_abi_version(void);
const char *gpui_last_error(void);
char *gpui_alloc_string(const char *s);
void gpui_string_free(char *s);
void gpui_bytes_free(uint8_t *data, size_t len);

/* Lifecycle & runtime */
int32_t gpui_set_callbacks(GpuiRenderCallback render_cb,
                           GpuiEventCallback event_cb,
                           GpuiDispatchCallback dispatch_cb,
                           GpuiViewDropCallback view_drop_cb,
                           GpuiWindowCloseCallback window_close_cb);
int32_t gpui_set_extra_callbacks(GpuiListItemCallback list_item_cb,
                                 GpuiListRangeBeginCallback list_range_begin_cb,
                                 GpuiTimerCallback timer_cb,
                                 GpuiDialogCallback dialog_cb);
int32_t gpui_set_ime_query_callback(GpuiImeQueryCallback ime_query_cb);
int32_t gpui_app_run(bool headless, GpuiReadyCallback on_ready);
int32_t gpui_app_quit(void);

/* Fonts, menus & native dialogs */
int32_t gpui_add_font_bytes(const uint8_t *data, size_t len);
int32_t gpui_load_font_file(const char *path);
GpuiMenu *gpui_menu_new(const char *name);
void gpui_menu_add_action(GpuiMenu *menu, const char *name, uint64_t action_id, bool checked, bool disabled);
void gpui_menu_add_separator(GpuiMenu *menu);
void gpui_menu_add_submenu(GpuiMenu *parent, GpuiMenu *submenu);
void gpui_menu_free(GpuiMenu *menu);
int32_t gpui_app_set_menus(GpuiMenu *const *menus, size_t count);
int32_t gpui_prompt_open_paths(uint64_t request_id, bool files, bool directories, bool multiple, const char *prompt);
int32_t gpui_prompt_save_path(uint64_t request_id, const char *directory, const char *suggested_name);
int32_t gpui_window_prompt(uint64_t window_id, uint64_t request_id, uint32_t level,
                           const char *message, const char *detail, const char *buttons_newline_sep);

/* Windows & URLs */
uint64_t gpui_open_window(const GpuiWindowOptions *opts, uint64_t view_id);
int32_t gpui_window_close(uint64_t window_id);
int32_t gpui_window_set_title(uint64_t window_id, const char *title);
int32_t gpui_window_set_observers(uint64_t window_id, uint64_t on_appearance_cb, uint64_t on_bounds_cb);
int32_t gpui_window_toggle_fullscreen(uint64_t window_id);
int32_t gpui_window_minimize(uint64_t window_id);
int32_t gpui_window_zoom(uint64_t window_id);
int32_t gpui_window_bounds(uint64_t window_id, float *out_x, float *out_y, float *out_w, float *out_h);
int32_t gpui_window_appearance(uint64_t window_id);
float gpui_window_scale_factor(uint64_t window_id);
int32_t gpui_open_url(const char *url);

/* Views, focus, IME, dispatch, lists & timers */
int32_t gpui_window_focus_view(uint64_t window_id, uint64_t view_id);
int32_t gpui_view_is_focused(uint64_t window_id, uint64_t view_id);
int32_t gpui_view_set_text_input(uint64_t view_id, bool enabled, uint64_t callback_id);
int32_t gpui_view_set_ime_bounds(uint64_t view_id, float x, float y, float w, float h);
int32_t gpui_view_set_focus_callbacks(uint64_t view_id, uint64_t on_focus_cb, uint64_t on_blur_cb);
int32_t gpui_view_notify(uint64_t view_id);
int32_t gpui_refresh_all(void);
int32_t gpui_dispatch(uint64_t thunk_id);
int32_t gpui_list_scroll_to(const char *list_id, size_t index, uint32_t strategy);
int32_t gpui_timer_start(uint64_t timer_id, uint64_t delay_ms, bool repeating);
int32_t gpui_timer_cancel(uint64_t timer_id);

/* Text measurement & hit-testing */
int32_t gpui_measure_text(uint64_t window_id, const char *text, const char *font_family,
                          float font_size, uint16_t weight, uint32_t style,
                          float *out_width, float *out_ascent, float *out_descent);
int32_t gpui_text_x_for_index(uint64_t window_id, const char *text, const char *font_family,
                              float font_size, uint16_t weight, uint32_t style,
                              size_t byte_index, float *out_x);
int32_t gpui_text_index_for_x(uint64_t window_id, const char *text, const char *font_family,
                              float font_size, uint16_t weight, uint32_t style,
                              float x, size_t *out_byte_index);

/* Clipboard & primary selection */
char *gpui_clipboard_read(void);
int32_t gpui_clipboard_write(const char *text);
int32_t gpui_clipboard_write_with_metadata(const char *text, const char *metadata);
char *gpui_clipboard_read_metadata(void);
int32_t gpui_clipboard_write_image(uint32_t format, const uint8_t *data, size_t len);
uint8_t *gpui_clipboard_read_image(uint32_t *out_format, size_t *out_len);
char *gpui_primary_read(void);
int32_t gpui_primary_write(const char *text);

/* Headless testing & automation helpers */
int32_t gpui_window_dispatch_click(uint64_t window_id, float x, float y, uint32_t button);
int32_t gpui_window_dispatch_mouse_move(uint64_t window_id, float x, float y, int32_t button_or_neg1, uint32_t modifiers);
int32_t gpui_window_dispatch_scroll(uint64_t window_id, float x, float y, float dx, float dy, bool is_lines, uint32_t modifiers);
int32_t gpui_window_dispatch_key(uint64_t window_id, const char *key, uint32_t modifiers);
int32_t gpui_window_dispatch_key_up(uint64_t window_id, const char *key, uint32_t modifiers);
int32_t gpui_window_dispatch_text_input(uint64_t window_id, uint64_t view_id, const char *text);
char *gpui_window_probe_ime_queries(uint64_t window_id, uint64_t view_id);

/* Element constructors */
GpuiNode *gpui_node_div(const char *id_or_null);
GpuiNode *gpui_node_text(const char *utf8_text);
GpuiNode *gpui_node_styled_text(const char *utf8_text, const char *default_family, float r, float g, float b, float a);
void gpui_styled_text_add_run(GpuiNode *node, size_t byte_len,
                              float r, float g, float b, float a,
                              bool has_bg, float bg_r, float bg_g, float bg_b, float bg_a,
                              const char *font_family, uint16_t font_weight, uint32_t font_style,
                              bool has_underline, float ul_r, float ul_g, float ul_b, float ul_a, bool ul_wavy, float ul_thickness,
                              bool has_strikethrough, float st_r, float st_g, float st_b, float st_a, float st_thickness);
GpuiNode *gpui_node_canvas(const char *id_or_null);
void gpui_canvas_fill_rect(GpuiNode *node, float x, float y, float w, float h,
                           float r, float g, float b, float a,
                           bool has_border, float br, float bg, float bb, float ba,
                           float border_width, float corner_radius);
void gpui_canvas_stroke_line(GpuiNode *node, float x1, float y1, float x2, float y2,
                             float r, float g, float b, float a, float width);
void gpui_canvas_begin_path(GpuiNode *node, bool fill, float stroke_width,
                            float r, float g, float b, float a);
void gpui_canvas_path_move_to(GpuiNode *node, float x, float y);
void gpui_canvas_path_line_to(GpuiNode *node, float x, float y);
void gpui_canvas_path_quad_to(GpuiNode *node, float cx, float cy, float x, float y);
void gpui_canvas_path_cubic_to(GpuiNode *node, float c1x, float c1y, float c2x, float c2y, float x, float y);
void gpui_canvas_path_close(GpuiNode *node);
void gpui_canvas_push_clip(GpuiNode *node, float x, float y, float w, float h);
void gpui_canvas_pop_clip(GpuiNode *node);
void gpui_canvas_draw_text(GpuiNode *node, float x, float y, const char *utf8_text,
                           const char *font_family, float font_size, float line_height,
                           float r, float g, float b, float a);
void gpui_canvas_draw_text_add_run(GpuiNode *node, size_t byte_len,
                                   float r, float g, float b, float a,
                                   bool has_bg, float bg_r, float bg_g, float bg_b, float bg_a,
                                   const char *font_family, uint16_t font_weight, uint32_t font_style,
                                   bool has_underline, float ul_r, float ul_g, float ul_b, float ul_a, bool ul_wavy, float ul_thickness,
                                   bool has_strikethrough, float st_r, float st_g, float st_b, float st_a, float st_thickness);
GpuiNode *gpui_node_child_view(uint64_t view_id);
GpuiNode *gpui_node_uniform_list(const char *id, size_t item_count, uint64_t item_callback_id);
GpuiNode *gpui_node_anchored(float x, float y, uint32_t anchor, bool has_deferred, size_t deferred_priority);
GpuiNode *gpui_node_img(const char *source, bool has_object_fit, uint32_t object_fit);
GpuiNode *gpui_node_svg(const char *path);
void gpui_node_free(GpuiNode *node);
void gpui_node_child(GpuiNode *parent, GpuiNode *child);

/* Layout, Flex & Grid */
void gpui_node_flex(GpuiNode *node, bool enabled);
void gpui_node_flex_direction(GpuiNode *node, uint32_t dir);
void gpui_node_flex_wrap(GpuiNode *node, bool wrap);
void gpui_node_flex_grow(GpuiNode *node, float grow);
void gpui_node_flex_shrink(GpuiNode *node, float shrink);
void gpui_node_flex_1(GpuiNode *node);
void gpui_node_grid(GpuiNode *node, bool enabled);
void gpui_node_grid_cols(GpuiNode *node, uint16_t cols);
void gpui_node_grid_rows(GpuiNode *node, uint16_t rows);
void gpui_node_col_span(GpuiNode *node, uint16_t span);
void gpui_node_row_span(GpuiNode *node, uint16_t span);
void gpui_node_justify_content(GpuiNode *node, uint32_t justify);
void gpui_node_align_items(GpuiNode *node, uint32_t align);
void gpui_node_align_self(GpuiNode *node, uint32_t align);
void gpui_node_gap(GpuiNode *node, float px);
void gpui_node_gap_x(GpuiNode *node, float px);
void gpui_node_gap_y(GpuiNode *node, float px);

/* Sizing */
void gpui_node_width(GpuiNode *node, uint8_t tag, float value);
void gpui_node_height(GpuiNode *node, uint8_t tag, float value);
void gpui_node_min_width(GpuiNode *node, uint8_t tag, float value);
void gpui_node_max_width(GpuiNode *node, uint8_t tag, float value);
void gpui_node_min_height(GpuiNode *node, uint8_t tag, float value);
void gpui_node_max_height(GpuiNode *node, uint8_t tag, float value);

/* Spacing & Positioning */
void gpui_node_padding(GpuiNode *node, float top, float right, float bottom, float left);
void gpui_node_margin(GpuiNode *node, float top, float right, float bottom, float left);
void gpui_node_position(GpuiNode *node, uint32_t pos);
void gpui_node_inset(GpuiNode *node,
                     bool has_top, float top,
                     bool has_right, float right,
                     bool has_bottom, float bottom,
                     bool has_left, float left);
void gpui_node_z_index(GpuiNode *node, size_t priority);
void gpui_node_tab_index(GpuiNode *node, ptrdiff_t index);

/* Appearance */
void gpui_node_bg(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_bg_gradient(GpuiNode *node, float angle,
                           float from_r, float from_g, float from_b, float from_a, float from_pct,
                           float to_r, float to_g, float to_b, float to_a, float to_pct);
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
void gpui_node_truncate(GpuiNode *node, bool enabled);
void gpui_node_whitespace_nowrap(GpuiNode *node, bool enabled);

/* Interactive state styles */
void gpui_node_hover_bg(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_hover_text_color(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_hover_border_color(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_active_bg(GpuiNode *node, float r, float g, float b, float a);
void gpui_node_active_opacity(GpuiNode *node, float opacity);

/* Event handlers */
void gpui_node_on_click(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_mouse_down(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_mouse_up(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_mouse_move(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_hover(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_key_down(GpuiNode *node, uint64_t callback_id);
void gpui_node_capture_key_down(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_key_up(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_modifiers_changed(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_scroll(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_bounds(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_file_drop(GpuiNode *node, uint64_t callback_id);
void gpui_node_on_drag(GpuiNode *node, uint64_t payload_id, const char *label);
void gpui_node_on_drop(GpuiNode *node, uint64_t callback_id);

#ifdef __cplusplus
}
#endif

#endif /* GPUI_FFI_H */
