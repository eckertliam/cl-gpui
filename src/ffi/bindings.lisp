(in-package #:cl-gpui.ffi)

(defconstant +event-click+ 1)
(defconstant +event-mouse-down+ 2)
(defconstant +event-mouse-up+ 3)
(defconstant +event-hover+ 4)
(defconstant +event-key-down+ 5)
(defconstant +event-scroll+ 6)
(defconstant +event-key-up+ 7)
(defconstant +event-mouse-move+ 8)
(defconstant +event-modifiers-changed+ 9)
(defconstant +event-focus-in+ 10)
(defconstant +event-focus-out+ 11)
(defconstant +event-bounds-changed+ 12)
(defconstant +event-text-input+ 13)
(defconstant +event-text-mark+ 14)
(defconstant +event-appearance-changed+ 15)
(defconstant +event-file-drop+ 16)
(defconstant +event-drop+ 17)

(defconstant +ime-query-selected-range+ 1)
(defconstant +ime-query-marked-range+ 2)
(defconstant +ime-query-text-for-range+ 3)
(defconstant +ime-query-bounds-for-range+ 4)
(defconstant +ime-query-char-index-for-point+ 5)

(defconstant +mod-shift+ 1)
(defconstant +mod-control+ 2)
(defconstant +mod-alt+ 4)
(defconstant +mod-platform+ 8)
(defconstant +mod-function+ 16)

(defconstant +action-stop-propagation+ 1)
(defconstant +action-prevent-default+ 2)

(cffi:defcstruct gpui-ime-query-result-t
  (has-value :uint8)
  (reversed :uint8)
  (start :int64)
  (end :int64)
  (bounds-x :float)
  (bounds-y :float)
  (bounds-w :float)
  (bounds-h :float)
  (char-index :int64)
  (text-utf8 :pointer))

(cffi:defcstruct gpui-event-t
  (kind :uint32)
  (x :float)
  (y :float)
  (delta-x :float)
  (delta-y :float)
  (button :uint32)
  (click-count :uint32)
  (modifiers :uint32)
  (hovered :uint8)
  (is-held :uint8)
  (prefer-character-input :uint8)
  (scroll-is-lines :uint8)
  (scroll-phase :uint32)
  (bounds-x :float)
  (bounds-y :float)
  (bounds-w :float)
  (bounds-h :float)
  (range-start :int64)
  (range-end :int64)
  (selected-range-start :int64)
  (selected-range-end :int64)
  (appearance :uint32)
  (key :pointer)
  (key-char :pointer)
  (text :pointer))

(cffi:defcstruct gpui-window-options-t
  (title :pointer)
  (width :float)
  (height :float)
  (centered :bool)
  (resizable :bool)
  (show-titlebar :bool)
  (focus :bool)
  (is-dialog :bool))

;; Diagnostics & runtime

(cffi:defcfun ("gpui_version" %gpui-version) :string)
(cffi:defcfun ("gpui_abi_version" %gpui-abi-version) :uint32)
(cffi:defcfun ("gpui_last_error" %gpui-last-error) :string)
(cffi:defcfun ("gpui_alloc_string" %gpui-alloc-string) :pointer (s :string))
(cffi:defcfun ("gpui_string_free" %gpui-string-free) :void (s :pointer))
(cffi:defcfun ("gpui_bytes_free" %gpui-bytes-free) :void (data :pointer) (len :size))

(cffi:defcfun ("gpui_set_callbacks" %gpui-set-callbacks) :int32
  (render-cb :pointer)
  (event-cb :pointer)
  (dispatch-cb :pointer)
  (view-drop-cb :pointer)
  (window-close-cb :pointer))

(cffi:defcfun ("gpui_set_extra_callbacks" %gpui-set-extra-callbacks) :int32
  (list-item-cb :pointer)
  (list-range-begin-cb :pointer)
  (timer-cb :pointer)
  (dialog-cb :pointer))

(cffi:defcfun ("gpui_set_ime_query_callback" %gpui-set-ime-query-callback) :int32
  (ime-query-cb :pointer))

(cffi:defcfun ("gpui_app_run" %gpui-app-run) :int32
  (headless :bool)
  (on-ready :pointer))

(cffi:defcfun ("gpui_app_quit" %gpui-app-quit) :int32)

;; Fonts, menus & native dialogs

(cffi:defcfun ("gpui_add_font_bytes" %gpui-add-font-bytes) :int32
  (data :pointer)
  (len :size))

(cffi:defcfun ("gpui_load_font_file" %gpui-load-font-file) :int32
  (path :string))

(cffi:defcfun ("gpui_menu_new" %gpui-menu-new) :pointer
  (name :string))

(cffi:defcfun ("gpui_menu_add_action" %gpui-menu-add-action) :void
  (menu :pointer)
  (name :string)
  (action-id :uint64)
  (checked :bool)
  (disabled :bool))

(cffi:defcfun ("gpui_menu_add_separator" %gpui-menu-add-separator) :void
  (menu :pointer))

(cffi:defcfun ("gpui_menu_add_submenu" %gpui-menu-add-submenu) :void
  (parent :pointer)
  (submenu :pointer))

(cffi:defcfun ("gpui_menu_free" %gpui-menu-free) :void
  (menu :pointer))

(cffi:defcfun ("gpui_app_set_menus" %gpui-app-set-menus) :int32
  (menus :pointer)
  (count :size))

(cffi:defcfun ("gpui_prompt_open_paths" %gpui-prompt-open-paths) :int32
  (request-id :uint64)
  (files :bool)
  (directories :bool)
  (multiple :bool)
  (prompt :pointer))

(cffi:defcfun ("gpui_prompt_save_path" %gpui-prompt-save-path) :int32
  (request-id :uint64)
  (directory :string)
  (suggested-name :pointer))

(cffi:defcfun ("gpui_window_prompt" %gpui-window-prompt) :int32
  (window-id :uint64)
  (request-id :uint64)
  (level :uint32)
  (message :string)
  (detail :pointer)
  (buttons-newline-sep :string))

;; Windows & URLs

(cffi:defcfun ("gpui_open_window" %gpui-open-window) :uint64
  (opts :pointer)
  (view-id :uint64))

(cffi:defcfun ("gpui_window_close" %gpui-window-close) :int32
  (window-id :uint64))

(cffi:defcfun ("gpui_window_set_title" %gpui-window-set-title) :int32
  (window-id :uint64)
  (title :string))

(cffi:defcfun ("gpui_window_set_observers" %gpui-window-set-observers) :int32
  (window-id :uint64)
  (on-appearance-cb :uint64)
  (on-bounds-cb :uint64))

(cffi:defcfun ("gpui_window_toggle_fullscreen" %gpui-window-toggle-fullscreen) :int32
  (window-id :uint64))

(cffi:defcfun ("gpui_window_minimize" %gpui-window-minimize) :int32
  (window-id :uint64))

(cffi:defcfun ("gpui_window_zoom" %gpui-window-zoom) :int32
  (window-id :uint64))

(cffi:defcfun ("gpui_window_bounds" %gpui-window-bounds) :int32
  (window-id :uint64)
  (out-x :pointer)
  (out-y :pointer)
  (out-w :pointer)
  (out-h :pointer))

(cffi:defcfun ("gpui_window_appearance" %gpui-window-appearance) :int32
  (window-id :uint64))

(cffi:defcfun ("gpui_window_scale_factor" %gpui-window-scale-factor) :float
  (window-id :uint64))

(cffi:defcfun ("gpui_open_url" %gpui-open-url) :int32
  (url :string))

;; Views, focus, IME, dispatch, lists & timers

(cffi:defcfun ("gpui_window_focus_view" %gpui-window-focus-view) :int32
  (window-id :uint64)
  (view-id :uint64))

(cffi:defcfun ("gpui_view_is_focused" %gpui-view-is-focused) :int32
  (window-id :uint64)
  (view-id :uint64))

(cffi:defcfun ("gpui_view_set_text_input" %gpui-view-set-text-input) :int32
  (view-id :uint64)
  (enabled :bool)
  (callback-id :uint64))

(cffi:defcfun ("gpui_view_set_ime_bounds" %gpui-view-set-ime-bounds) :int32
  (view-id :uint64)
  (x :float)
  (y :float)
  (w :float)
  (h :float))

(cffi:defcfun ("gpui_view_set_focus_callbacks" %gpui-view-set-focus-callbacks) :int32
  (view-id :uint64)
  (on-focus-cb :uint64)
  (on-blur-cb :uint64))

(cffi:defcfun ("gpui_view_notify" %gpui-view-notify) :int32
  (view-id :uint64))

(cffi:defcfun ("gpui_refresh_all" %gpui-refresh-all) :int32)

(cffi:defcfun ("gpui_dispatch" %gpui-dispatch) :int32
  (thunk-id :uint64))

(cffi:defcfun ("gpui_list_scroll_to" %gpui-list-scroll-to) :int32
  (list-id :string)
  (index :size)
  (strategy :uint32))

(cffi:defcfun ("gpui_timer_start" %gpui-timer-start) :int32
  (timer-id :uint64)
  (delay-ms :uint64)
  (repeating :bool))

(cffi:defcfun ("gpui_timer_cancel" %gpui-timer-cancel) :int32
  (timer-id :uint64))

;; Text measurement & hit-testing

(cffi:defcfun ("gpui_measure_text" %gpui-measure-text) :int32
  (window-id :uint64)
  (text :string)
  (font-family :string)
  (font-size :float)
  (weight :uint16)
  (style :uint32)
  (out-width :pointer)
  (out-ascent :pointer)
  (out-descent :pointer))

(cffi:defcfun ("gpui_text_x_for_index" %gpui-text-x-for-index) :int32
  (window-id :uint64)
  (text :string)
  (font-family :string)
  (font-size :float)
  (weight :uint16)
  (style :uint32)
  (byte-index :size)
  (out-x :pointer))

(cffi:defcfun ("gpui_text_index_for_x" %gpui-text-index-for-x) :int32
  (window-id :uint64)
  (text :string)
  (font-family :string)
  (font-size :float)
  (weight :uint16)
  (style :uint32)
  (x :float)
  (out-byte-index :pointer))

;; Clipboard & primary selection

(cffi:defcfun ("gpui_clipboard_read" %gpui-clipboard-read) :pointer)
(cffi:defcfun ("gpui_clipboard_write" %gpui-clipboard-write) :int32 (text :string))
(cffi:defcfun ("gpui_clipboard_write_with_metadata" %gpui-clipboard-write-with-metadata) :int32
  (text :string)
  (metadata :string))
(cffi:defcfun ("gpui_clipboard_read_metadata" %gpui-clipboard-read-metadata) :pointer)
(cffi:defcfun ("gpui_clipboard_write_image" %gpui-clipboard-write-image) :int32
  (format :uint32)
  (data :pointer)
  (len :size))
(cffi:defcfun ("gpui_clipboard_read_image" %gpui-clipboard-read-image) :pointer
  (out-format :pointer)
  (out-len :pointer))
(cffi:defcfun ("gpui_primary_read" %gpui-primary-read) :pointer)
(cffi:defcfun ("gpui_primary_write" %gpui-primary-write) :int32 (text :string))

;; Headless test dispatchers

(cffi:defcfun ("gpui_window_dispatch_click" %gpui-window-dispatch-click) :int32
  (window-id :uint64)
  (x :float)
  (y :float)
  (button :uint32))

(cffi:defcfun ("gpui_window_dispatch_mouse_move" %gpui-window-dispatch-mouse-move) :int32
  (window-id :uint64)
  (x :float)
  (y :float)
  (button-or-neg1 :int32)
  (modifiers :uint32))

(cffi:defcfun ("gpui_window_dispatch_scroll" %gpui-window-dispatch-scroll) :int32
  (window-id :uint64)
  (x :float)
  (y :float)
  (dx :float)
  (dy :float)
  (is-lines :bool)
  (modifiers :uint32))

(cffi:defcfun ("gpui_window_dispatch_key" %gpui-window-dispatch-key) :int32
  (window-id :uint64)
  (key :string)
  (modifiers :uint32))

(cffi:defcfun ("gpui_window_dispatch_key_up" %gpui-window-dispatch-key-up) :int32
  (window-id :uint64)
  (key :string)
  (modifiers :uint32))

(cffi:defcfun ("gpui_window_dispatch_text_input" %gpui-window-dispatch-text-input) :int32
  (window-id :uint64)
  (view-id :uint64)
  (text :string))

(cffi:defcfun ("gpui_window_dispatch_text_mark" %gpui-window-dispatch-text-mark) :int32
  (window-id :uint64)
  (view-id :uint64)
  (text :string)
  (range-start :int64)
  (range-end :int64)
  (selected-start :int64)
  (selected-end :int64))

(cffi:defcfun ("gpui_window_probe_ime_queries" %gpui-window-probe-ime-queries) :pointer
  (window-id :uint64)
  (view-id :uint64))

;; Element constructors

(cffi:defcfun ("gpui_node_div" %gpui-node-div) :pointer
  (id-or-null :pointer))

(cffi:defcfun ("gpui_node_text" %gpui-node-text) :pointer
  (utf8-text :string))

(cffi:defcfun ("gpui_node_styled_text" %gpui-node-styled-text) :pointer
  (utf8-text :string)
  (default-family :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_styled_text_add_run" %gpui-styled-text-add-run) :void
  (node :pointer)
  (byte-len :size)
  (r :float)
  (g :float)
  (b :float)
  (a :float)
  (has-bg :bool)
  (bg-r :float)
  (bg-g :float)
  (bg-b :float)
  (bg-a :float)
  (font-family :pointer)
  (font-weight :uint16)
  (font-style :uint32)
  (has-underline :bool)
  (ul-r :float)
  (ul-g :float)
  (ul-b :float)
  (ul-a :float)
  (ul-wavy :bool)
  (ul-thickness :float)
  (has-strikethrough :bool)
  (st-r :float)
  (st-g :float)
  (st-b :float)
  (st-a :float)
  (st-thickness :float))

(cffi:defcfun ("gpui_node_canvas" %gpui-node-canvas) :pointer
  (id-or-null :pointer))

(cffi:defcfun ("gpui_canvas_fill_rect" %gpui-canvas-fill-rect) :void
  (node :pointer)
  (x :float)
  (y :float)
  (w :float)
  (h :float)
  (r :float)
  (g :float)
  (b :float)
  (a :float)
  (has-border :bool)
  (br :float)
  (bg :float)
  (bb :float)
  (ba :float)
  (border-width :float)
  (corner-radius :float))

(cffi:defcfun ("gpui_canvas_stroke_line" %gpui-canvas-stroke-line) :void
  (node :pointer)
  (x1 :float)
  (y1 :float)
  (x2 :float)
  (y2 :float)
  (r :float)
  (g :float)
  (b :float)
  (a :float)
  (width :float))

(cffi:defcfun ("gpui_canvas_begin_path" %gpui-canvas-begin-path) :void
  (node :pointer)
  (fill :bool)
  (stroke-width :float)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_canvas_path_move_to" %gpui-canvas-path-move-to) :void
  (node :pointer)
  (x :float)
  (y :float))

(cffi:defcfun ("gpui_canvas_path_line_to" %gpui-canvas-path-line-to) :void
  (node :pointer)
  (x :float)
  (y :float))

(cffi:defcfun ("gpui_canvas_path_quad_to" %gpui-canvas-path-quad-to) :void
  (node :pointer)
  (cx :float)
  (cy :float)
  (x :float)
  (y :float))

(cffi:defcfun ("gpui_canvas_path_cubic_to" %gpui-canvas-path-cubic-to) :void
  (node :pointer)
  (c1x :float)
  (c1y :float)
  (c2x :float)
  (c2y :float)
  (x :float)
  (y :float))

(cffi:defcfun ("gpui_canvas_path_close" %gpui-canvas-path-close) :void
  (node :pointer))

(cffi:defcfun ("gpui_canvas_push_clip" %gpui-canvas-push-clip) :void
  (node :pointer)
  (x :float)
  (y :float)
  (w :float)
  (h :float))

(cffi:defcfun ("gpui_canvas_pop_clip" %gpui-canvas-pop-clip) :void
  (node :pointer))

(cffi:defcfun ("gpui_canvas_draw_text" %gpui-canvas-draw-text) :void
  (node :pointer)
  (x :float)
  (y :float)
  (utf8-text :string)
  (font-family :pointer)
  (font-size :float)
  (line-height :float)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_canvas_draw_text_add_run" %gpui-canvas-draw-text-add-run) :void
  (node :pointer)
  (byte-len :size)
  (r :float)
  (g :float)
  (b :float)
  (a :float)
  (has-bg :bool)
  (bg-r :float)
  (bg-g :float)
  (bg-b :float)
  (bg-a :float)
  (font-family :pointer)
  (font-weight :uint16)
  (font-style :uint32)
  (has-underline :bool)
  (ul-r :float)
  (ul-g :float)
  (ul-b :float)
  (ul-a :float)
  (ul-wavy :bool)
  (ul-thickness :float)
  (has-strikethrough :bool)
  (st-r :float)
  (st-g :float)
  (st-b :float)
  (st-a :float)
  (st-thickness :float))

(cffi:defcfun ("gpui_node_child_view" %gpui-node-child-view) :pointer
  (view-id :uint64))

(cffi:defcfun ("gpui_node_uniform_list" %gpui-node-uniform-list) :pointer
  (id :string)
  (item-count :size)
  (item-callback-id :uint64))

(cffi:defcfun ("gpui_node_anchored" %gpui-node-anchored) :pointer
  (x :float)
  (y :float)
  (anchor :uint32)
  (has-deferred :bool)
  (deferred-priority :size))

(cffi:defcfun ("gpui_node_img" %gpui-node-img) :pointer
  (source :string)
  (has-object-fit :bool)
  (object-fit :uint32))

(cffi:defcfun ("gpui_node_svg" %gpui-node-svg) :pointer
  (path :string))

(cffi:defcfun ("gpui_node_free" %gpui-node-free) :void
  (node :pointer))

(cffi:defcfun ("gpui_node_child" %gpui-node-child) :void
  (parent :pointer)
  (child :pointer))

;; Layout, Flex & Grid

(cffi:defcfun ("gpui_node_flex" %gpui-node-flex) :void
  (node :pointer)
  (enabled :bool))

(cffi:defcfun ("gpui_node_flex_direction" %gpui-node-flex-direction) :void
  (node :pointer)
  (dir :uint32))

(cffi:defcfun ("gpui_node_flex_wrap" %gpui-node-flex-wrap) :void
  (node :pointer)
  (wrap :bool))

(cffi:defcfun ("gpui_node_flex_grow" %gpui-node-flex-grow) :void
  (node :pointer)
  (grow :float))

(cffi:defcfun ("gpui_node_flex_shrink" %gpui-node-flex-shrink) :void
  (node :pointer)
  (shrink :float))

(cffi:defcfun ("gpui_node_flex_1" %gpui-node-flex-1) :void
  (node :pointer))

(cffi:defcfun ("gpui_node_grid" %gpui-node-grid) :void
  (node :pointer)
  (enabled :bool))

(cffi:defcfun ("gpui_node_grid_cols" %gpui-node-grid-cols) :void
  (node :pointer)
  (cols :uint16))

(cffi:defcfun ("gpui_node_grid_rows" %gpui-node-grid-rows) :void
  (node :pointer)
  (rows :uint16))

(cffi:defcfun ("gpui_node_col_span" %gpui-node-col-span) :void
  (node :pointer)
  (span :uint16))

(cffi:defcfun ("gpui_node_row_span" %gpui-node-row-span) :void
  (node :pointer)
  (span :uint16))

(cffi:defcfun ("gpui_node_justify_content" %gpui-node-justify-content) :void
  (node :pointer)
  (justify :uint32))

(cffi:defcfun ("gpui_node_align_items" %gpui-node-align-items) :void
  (node :pointer)
  (align :uint32))

(cffi:defcfun ("gpui_node_align_self" %gpui-node-align-self) :void
  (node :pointer)
  (align :uint32))

(cffi:defcfun ("gpui_node_gap" %gpui-node-gap) :void
  (node :pointer)
  (px :float))

(cffi:defcfun ("gpui_node_gap_x" %gpui-node-gap-x) :void
  (node :pointer)
  (px :float))

(cffi:defcfun ("gpui_node_gap_y" %gpui-node-gap-y) :void
  (node :pointer)
  (px :float))

;; Sizing

(cffi:defcfun ("gpui_node_width" %gpui-node-width) :void
  (node :pointer)
  (tag :uint8)
  (value :float))

(cffi:defcfun ("gpui_node_height" %gpui-node-height) :void
  (node :pointer)
  (tag :uint8)
  (value :float))

(cffi:defcfun ("gpui_node_min_width" %gpui-node-min-width) :void
  (node :pointer)
  (tag :uint8)
  (value :float))

(cffi:defcfun ("gpui_node_max_width" %gpui-node-max-width) :void
  (node :pointer)
  (tag :uint8)
  (value :float))

(cffi:defcfun ("gpui_node_min_height" %gpui-node-min-height) :void
  (node :pointer)
  (tag :uint8)
  (value :float))

(cffi:defcfun ("gpui_node_max_height" %gpui-node-max-height) :void
  (node :pointer)
  (tag :uint8)
  (value :float))

;; Spacing & Positioning

(cffi:defcfun ("gpui_node_padding" %gpui-node-padding) :void
  (node :pointer)
  (top :float)
  (right :float)
  (bottom :float)
  (left :float))

(cffi:defcfun ("gpui_node_margin" %gpui-node-margin) :void
  (node :pointer)
  (top :float)
  (right :float)
  (bottom :float)
  (left :float))

(cffi:defcfun ("gpui_node_position" %gpui-node-position) :void
  (node :pointer)
  (pos :uint32))

(cffi:defcfun ("gpui_node_inset" %gpui-node-inset) :void
  (node :pointer)
  (has-top :bool)
  (top :float)
  (has-right :bool)
  (right :float)
  (has-bottom :bool)
  (bottom :float)
  (has-left :bool)
  (left :float))

(cffi:defcfun ("gpui_node_z_index" %gpui-node-z-index) :void
  (node :pointer)
  (priority :size))

(cffi:defcfun ("gpui_node_tab_index" %gpui-node-tab-index) :void
  (node :pointer)
  (index :ssize))

;; Appearance

(cffi:defcfun ("gpui_node_bg" %gpui-node-bg) :void
  (node :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_node_bg_gradient" %gpui-node-bg-gradient) :void
  (node :pointer)
  (angle :float)
  (from-r :float)
  (from-g :float)
  (from-b :float)
  (from-a :float)
  (from-pct :float)
  (to-r :float)
  (to-g :float)
  (to-b :float)
  (to-a :float)
  (to-pct :float))

(cffi:defcfun ("gpui_node_text_color" %gpui-node-text-color) :void
  (node :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_node_border_width" %gpui-node-border-width) :void
  (node :pointer)
  (top :float)
  (right :float)
  (bottom :float)
  (left :float))

(cffi:defcfun ("gpui_node_border_color" %gpui-node-border-color) :void
  (node :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_node_border_dashed" %gpui-node-border-dashed) :void
  (node :pointer)
  (dashed :bool))

(cffi:defcfun ("gpui_node_rounded" %gpui-node-rounded) :void
  (node :pointer)
  (tl :float)
  (tr :float)
  (br :float)
  (bl :float))

(cffi:defcfun ("gpui_node_opacity" %gpui-node-opacity) :void
  (node :pointer)
  (opacity :float))

(cffi:defcfun ("gpui_node_shadow" %gpui-node-shadow) :void
  (node :pointer)
  (shadow :uint32))

(cffi:defcfun ("gpui_node_cursor" %gpui-node-cursor) :void
  (node :pointer)
  (cursor :uint32))

(cffi:defcfun ("gpui_node_overflow" %gpui-node-overflow) :void
  (node :pointer)
  (overflow-x :uint32)
  (overflow-y :uint32))

;; Typography

(cffi:defcfun ("gpui_node_text_size" %gpui-node-text-size) :void
  (node :pointer)
  (px :float))

(cffi:defcfun ("gpui_node_font_weight" %gpui-node-font-weight) :void
  (node :pointer)
  (weight :uint16))

(cffi:defcfun ("gpui_node_font_family" %gpui-node-font-family) :void
  (node :pointer)
  (family :string))

(cffi:defcfun ("gpui_node_text_align" %gpui-node-text-align) :void
  (node :pointer)
  (align :uint32))

(cffi:defcfun ("gpui_node_line_height" %gpui-node-line-height) :void
  (node :pointer)
  (px :float))

(cffi:defcfun ("gpui_node_truncate" %gpui-node-truncate) :void
  (node :pointer)
  (enabled :bool))

(cffi:defcfun ("gpui_node_whitespace_nowrap" %gpui-node-whitespace-nowrap) :void
  (node :pointer)
  (enabled :bool))

;; Interactive state styles

(cffi:defcfun ("gpui_node_hover_bg" %gpui-node-hover-bg) :void
  (node :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_node_hover_text_color" %gpui-node-hover-text-color) :void
  (node :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_node_hover_border_color" %gpui-node-hover-border-color) :void
  (node :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_node_active_bg" %gpui-node-active-bg) :void
  (node :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

(cffi:defcfun ("gpui_node_active_opacity" %gpui-node-active-opacity) :void
  (node :pointer)
  (opacity :float))

;; Event handlers

(cffi:defcfun ("gpui_node_on_click" %gpui-node-on-click) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_mouse_down" %gpui-node-on-mouse-down) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_mouse_up" %gpui-node-on-mouse-up) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_mouse_move" %gpui-node-on-mouse-move) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_hover" %gpui-node-on-hover) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_key_down" %gpui-node-on-key-down) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_capture_key_down" %gpui-node-capture-key-down) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_key_up" %gpui-node-on-key-up) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_modifiers_changed" %gpui-node-on-modifiers-changed) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_scroll" %gpui-node-on-scroll) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_bounds" %gpui-node-on-bounds) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_file_drop" %gpui-node-on-file-drop) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_drag" %gpui-node-on-drag) :void
  (node :pointer)
  (payload-id :uint64)
  (label :string))

(cffi:defcfun ("gpui_node_on_drop" %gpui-node-on-drop) :void
  (node :pointer)
  (callback-id :uint64))
