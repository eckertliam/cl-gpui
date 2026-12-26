(defpackage #:cl-gpui.ffi
  (:use #:cl)
  (:export
   ;; Library management
   #:libgpui-ffi
   #:+expected-abi-version+
   #:*library-loaded-p*
   #:with-gpu-float-traps-masked
   #:load-gpui-library
   #:find-gpui-library-path
   ;; Event kinds, modifier masks & action flags
   #:+event-click+
   #:+event-mouse-down+
   #:+event-mouse-up+
   #:+event-hover+
   #:+event-key-down+
   #:+event-scroll+
   #:+event-key-up+
   #:+event-mouse-move+
   #:+event-modifiers-changed+
   #:+event-focus-in+
   #:+event-focus-out+
   #:+event-bounds-changed+
   #:+event-text-input+
   #:+event-text-mark+
   #:+event-appearance-changed+
   #:+event-file-drop+
   #:+event-drop+
   #:+ime-query-selected-range+
   #:+ime-query-marked-range+
   #:+ime-query-text-for-range+
   #:+ime-query-bounds-for-range+
   #:+ime-query-char-index-for-point+
   #:+mod-shift+
   #:+mod-control+
   #:+mod-alt+
   #:+mod-platform+
   #:+mod-function+
   #:+action-stop-propagation+
   #:+action-prevent-default+
   ;; Foreign structs
   #:gpui-event-t
   #:gpui-ime-query-result-t
   #:gpui-window-options-t
   ;; Diagnostics & runtime
   #:%gpui-version
   #:%gpui-abi-version
   #:%gpui-last-error
   #:%gpui-alloc-string
   #:%gpui-string-free
   #:%gpui-bytes-free
   #:%gpui-set-callbacks
   #:%gpui-set-extra-callbacks
   #:%gpui-set-ime-query-callback
   #:%gpui-app-run
   #:%gpui-app-quit
   ;; Fonts, menus & native dialogs
   #:%gpui-add-font-bytes
   #:%gpui-load-font-file
   #:%gpui-menu-new
   #:%gpui-menu-add-action
   #:%gpui-menu-add-separator
   #:%gpui-menu-add-submenu
   #:%gpui-menu-free
   #:%gpui-app-set-menus
   #:%gpui-prompt-open-paths
   #:%gpui-prompt-save-path
   #:%gpui-window-prompt
   ;; Windows & URLs
   #:%gpui-open-window
   #:%gpui-window-close
   #:%gpui-window-set-title
   #:%gpui-window-set-observers
   #:%gpui-window-toggle-fullscreen
   #:%gpui-window-minimize
   #:%gpui-window-zoom
   #:%gpui-window-bounds
   #:%gpui-window-appearance
   #:%gpui-window-scale-factor
   #:%gpui-open-url
   ;; Views, focus, IME, dispatch, lists & timers
   #:%gpui-window-focus-view
   #:%gpui-view-is-focused
   #:%gpui-view-set-text-input
   #:%gpui-view-set-ime-bounds
   #:%gpui-view-set-focus-callbacks
   #:%gpui-view-notify
   #:%gpui-refresh-all
   #:%gpui-dispatch
   #:%gpui-list-scroll-to
   #:%gpui-timer-start
   #:%gpui-timer-cancel
   ;; Text measurement & hit-testing
   #:%gpui-measure-text
   #:%gpui-text-x-for-index
   #:%gpui-text-index-for-x
   ;; Clipboard
   #:%gpui-clipboard-read
   #:%gpui-clipboard-write
   #:%gpui-clipboard-write-with-metadata
   #:%gpui-clipboard-read-metadata
   #:%gpui-clipboard-write-image
   #:%gpui-clipboard-read-image
   #:%gpui-primary-read
   #:%gpui-primary-write
   ;; Headless test dispatchers
   #:%gpui-window-dispatch-click
   #:%gpui-window-dispatch-mouse-move
   #:%gpui-window-dispatch-scroll
   #:%gpui-window-dispatch-key
   #:%gpui-window-dispatch-key-up
   #:%gpui-window-dispatch-text-input
   #:%gpui-window-probe-ime-queries
   ;; Element constructors
   #:%gpui-node-div
   #:%gpui-node-text
   #:%gpui-node-styled-text
   #:%gpui-styled-text-add-run
   #:%gpui-node-canvas
   #:%gpui-canvas-fill-rect
   #:%gpui-canvas-stroke-line
   #:%gpui-canvas-begin-path
   #:%gpui-canvas-path-move-to
   #:%gpui-canvas-path-line-to
   #:%gpui-canvas-path-quad-to
   #:%gpui-canvas-path-cubic-to
   #:%gpui-canvas-path-close
   #:%gpui-canvas-push-clip
   #:%gpui-canvas-pop-clip
   #:%gpui-canvas-draw-text
   #:%gpui-canvas-draw-text-add-run
   #:%gpui-node-child-view
   #:%gpui-node-uniform-list
   #:%gpui-node-anchored
   #:%gpui-node-img
   #:%gpui-node-svg
   #:%gpui-node-free
   #:%gpui-node-child
   ;; Style & event setters
   #:%gpui-node-flex
   #:%gpui-node-flex-direction
   #:%gpui-node-flex-wrap
   #:%gpui-node-flex-grow
   #:%gpui-node-flex-shrink
   #:%gpui-node-flex-1
   #:%gpui-node-grid
   #:%gpui-node-grid-cols
   #:%gpui-node-grid-rows
   #:%gpui-node-col-span
   #:%gpui-node-row-span
   #:%gpui-node-justify-content
   #:%gpui-node-align-items
   #:%gpui-node-align-self
   #:%gpui-node-gap
   #:%gpui-node-gap-x
   #:%gpui-node-gap-y
   #:%gpui-node-width
   #:%gpui-node-height
   #:%gpui-node-min-width
   #:%gpui-node-max-width
   #:%gpui-node-min-height
   #:%gpui-node-max-height
   #:%gpui-node-padding
   #:%gpui-node-margin
   #:%gpui-node-position
   #:%gpui-node-inset
   #:%gpui-node-z-index
   #:%gpui-node-tab-index
   #:%gpui-node-bg
   #:%gpui-node-bg-gradient
   #:%gpui-node-text-color
   #:%gpui-node-border-width
   #:%gpui-node-border-color
   #:%gpui-node-border-dashed
   #:%gpui-node-rounded
   #:%gpui-node-opacity
   #:%gpui-node-shadow
   #:%gpui-node-cursor
   #:%gpui-node-overflow
   #:%gpui-node-text-size
   #:%gpui-node-font-weight
   #:%gpui-node-font-family
   #:%gpui-node-text-align
   #:%gpui-node-line-height
   #:%gpui-node-truncate
   #:%gpui-node-whitespace-nowrap
   #:%gpui-node-hover-bg
   #:%gpui-node-hover-text-color
   #:%gpui-node-hover-border-color
   #:%gpui-node-active-bg
   #:%gpui-node-active-opacity
   #:%gpui-node-on-click
   #:%gpui-node-on-mouse-down
   #:%gpui-node-on-mouse-up
   #:%gpui-node-on-mouse-move
   #:%gpui-node-on-hover
   #:%gpui-node-on-key-down
   #:%gpui-node-capture-key-down
   #:%gpui-node-on-key-up
   #:%gpui-node-on-modifiers-changed
   #:%gpui-node-on-scroll
   #:%gpui-node-on-bounds
   #:%gpui-node-on-file-drop
   #:%gpui-node-on-drag
   #:%gpui-node-on-drop))

(defpackage #:cl-gpui
  (:nicknames #:gpui)
  (:use #:cl)
  (:shadow #:shadow #:every)
  (:export
   ;; Conditions
   #:gpui-error
   #:gpui-ffi-error
   #:gpui-library-not-found
   #:gpui-abi-mismatch
   #:gpui-abi-expected
   #:gpui-abi-actual
   #:gpui-not-running-error
   #:gpui-error-message

   ;; Library & runtime
   #:load-gpui-library
   #:gpui-version
   #:gpui-abi-version
   #:*callback-error-policy*
   #:*last-callback-error*
   #:running-p
   #:run
   #:run-headless
   #:start-in-background
   #:quit
   #:dispatch
   #:after
   #:every
   #:cancel-timer
   #:open-url

   ;; Custom fonts, native menus & dialogs
   #:load-font-file
   #:add-font-bytes
   #:menu
   #:menu-item
   #:menu-separator
   #:set-menus
   #:prompt-open-paths
   #:prompt-save-path
   #:prompt-alert

   ;; Clipboard & primary selection
   #:clipboard-read
   #:clipboard-write
   #:clipboard-read-metadata
   #:clipboard-write-image
   #:clipboard-read-image
   #:primary-selection-read
   #:primary-selection-write

   ;; Colors & gradients
   #:color
   #:color-p
   #:color-r
   #:color-g
   #:color-b
   #:color-a
   #:rgb
   #:rgba
   #:hsla
   #:hex-color
   #:with-alpha
   #:coerce-color
   #:linear-gradient

   ;; Units & style helpers
   #:length-spec
   #:length-spec-p
   #:length-spec-tag
   #:length-spec-value
   #:px
   #:rems
   #:pct
   #:auto
   #:coerce-length

   ;; Rich text & text measurement
   #:text-run-spec
   #:text-run
   #:styled-text-node
   #:styled-text
   #:measure-text
   #:text-x-for-index
   #:text-index-for-x

   ;; 2D GPU Canvas
   #:canvas-command
   #:fill-rect
   #:stroke-line
   #:draw-text
   #:move-to
   #:line-to
   #:quad-to
   #:cubic-to
   #:close-path
   #:fill-path
   #:stroke-path
   #:make-clip-rect
   #:clip-rect
   #:canvas-node
   #:make-canvas
   #:canvas

   ;; Events & propagation
   #:event
   #:event-p
   #:event-kind
   #:event-x
   #:event-y
   #:event-delta-x
   #:event-delta-y
   #:event-button
   #:event-click-count
   #:event-modifiers
   #:event-hovered-p
   #:event-is-held-p
   #:event-prefer-character-input-p
   #:event-scroll-is-lines-p
   #:event-scroll-phase
   #:event-bounds-x
   #:event-bounds-y
   #:event-bounds-width
   #:event-bounds-height
   #:event-range-start
   #:event-range-end
   #:event-appearance
   #:event-key
   #:event-key-char
   #:event-text
   #:event-paths
   #:event-drag-value
   #:shift-p
   #:control-p
   #:alt-p
   #:platform-p
   #:function-p
   #:stop-propagation
   #:prevent-default

   ;; Nodes & Declarative S-expression DSL
   #:element-node
   #:div-node
   #:text-node
   #:child-view-node
   #:uniform-list-node
   #:anchored-node
   #:img-node
   #:svg-node
   #:make-div
   #:make-text
   #:make-uniform-list
   #:make-anchored
   #:make-img
   #:make-svg
   #:mount
   #:div
   #:text
   #:vstack
   #:hstack
   #:button
   #:spacer
   #:box
   #:uniform-list
   #:scroll-to-item
   #:anchored
   #:img
   #:svg

   ;; CLOS Views, Focus, IME & Reactive State
   #:view
   #:view-id
   #:view-window-id
   #:view-mounted-p
   #:defview
   #:render
   #:on-mount
   #:on-unmount
   #:on-focus
   #:on-blur
   #:on-text-input
   #:on-text-mark
   #:selected-text-range
   #:marked-text-range
   #:text-for-range
   #:bounds-for-range
   #:character-index-for-point
   #:on-appearance-change
   #:on-window-resize
   #:enable-text-input
   #:set-ime-cursor-bounds
   #:notify
   #:refresh-all
   #:find-view
   #:all-views
   #:with-batched-updates

   ;; Windows
   #:window
   #:window-id
   #:window-view
   #:open-window
   #:close-window
   #:set-window-title
   #:window-bounds
   #:window-appearance
   #:window-scale-factor
   #:toggle-fullscreen
   #:minimize-window
   #:zoom-window
   #:focus-view
   #:view-focused-p
   #:find-window
   #:all-windows
   #:dispatch-click
   #:dispatch-mouse-move
   #:dispatch-scroll
   #:dispatch-key
   #:dispatch-key-up
   #:dispatch-text-input

   ;; Reusable Components
   #:text-input
   #:make-text-input
   #:text-input-value
   #:text-input-placeholder
   #:text-input-cursor
   #:text-input-selection
   #:text-input-selected-text
   #:text-input-marked-range
   #:text-input-marked-text
   #:text-input-focused-p
   #:text-input-on-change
   #:text-input-on-submit
   #:text-input-insert
   #:text-input-select-all
   #:text-input-clear
   #:on-change
   #:on-submit))
