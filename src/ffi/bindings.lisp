(in-package #:cl-gpui.ffi)

(defconstant +event-click+ 1)
(defconstant +event-mouse-down+ 2)
(defconstant +event-mouse-up+ 3)
(defconstant +event-hover+ 4)
(defconstant +event-key-down+ 5)
(defconstant +event-scroll+ 6)

(defconstant +mod-shift+ 1)
(defconstant +mod-control+ 2)
(defconstant +mod-alt+ 4)
(defconstant +mod-platform+ 8)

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
  (key :pointer)
  (key-char :pointer))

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
(cffi:defcfun ("gpui_last_error" %gpui-last-error) :string)

(cffi:defcfun ("gpui_set_callbacks" %gpui-set-callbacks) :int32
  (render-cb :pointer)
  (event-cb :pointer)
  (dispatch-cb :pointer)
  (view-drop-cb :pointer)
  (window-close-cb :pointer))

(cffi:defcfun ("gpui_app_run" %gpui-app-run) :int32
  (headless :bool)
  (on-ready :pointer))

(cffi:defcfun ("gpui_app_quit" %gpui-app-quit) :int32)

(cffi:defcfun ("gpui_open_window" %gpui-open-window) :uint64
  (opts :pointer)
  (view-id :uint64))

(cffi:defcfun ("gpui_window_close" %gpui-window-close) :int32
  (window-id :uint64))

(cffi:defcfun ("gpui_window_set_title" %gpui-window-set-title) :int32
  (window-id :uint64)
  (title :string))

(cffi:defcfun ("gpui_window_focus_view" %gpui-window-focus-view) :int32
  (window-id :uint64)
  (view-id :uint64))

(cffi:defcfun ("gpui_view_notify" %gpui-view-notify) :int32
  (view-id :uint64))

(cffi:defcfun ("gpui_refresh_all" %gpui-refresh-all) :int32)

(cffi:defcfun ("gpui_dispatch" %gpui-dispatch) :int32
  (thunk-id :uint64))

(cffi:defcfun ("gpui_window_dispatch_click" %gpui-window-dispatch-click) :int32
  (window-id :uint64)
  (x :float)
  (y :float)
  (button :uint32))

(cffi:defcfun ("gpui_window_dispatch_key" %gpui-window-dispatch-key) :int32
  (window-id :uint64)
  (key :string)
  (modifiers :uint32))

;; Node builders

(cffi:defcfun ("gpui_node_div" %gpui-node-div) :pointer
  (id-or-null :pointer))

(cffi:defcfun ("gpui_node_text" %gpui-node-text) :pointer
  (utf8-text :string))

(cffi:defcfun ("gpui_node_free" %gpui-node-free) :void
  (node :pointer))

(cffi:defcfun ("gpui_node_child" %gpui-node-child) :void
  (parent :pointer)
  (child :pointer))

;; Layout & Flex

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

;; Sizing (tag: 0=Auto, 1=Px, 2=Rems, 3=Relative)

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

;; Spacing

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

;; Positioning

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

;; Appearance (pure scalar RGBA floats — no libffi struct-by-value required)

(cffi:defcfun ("gpui_node_bg" %gpui-node-bg) :void
  (node :pointer)
  (r :float)
  (g :float)
  (b :float)
  (a :float))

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

(cffi:defcfun ("gpui_node_on_hover" %gpui-node-on-hover) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_key_down" %gpui-node-on-key-down) :void
  (node :pointer)
  (callback-id :uint64))

(cffi:defcfun ("gpui_node_on_scroll" %gpui-node-on-scroll) :void
  (node :pointer)
  (callback-id :uint64))
