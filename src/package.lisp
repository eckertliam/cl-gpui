(defpackage #:cl-gpui.ffi
  (:use #:cl)
  (:export
   ;; Library management
   #:libgpui-ffi
   #:*library-loaded-p*
   #:load-gpui-library
   #:find-gpui-library-path
   ;; Event kinds & modifier masks
   #:+event-click+
   #:+event-mouse-down+
   #:+event-mouse-up+
   #:+event-hover+
   #:+event-key-down+
   #:+event-scroll+
   #:+mod-shift+
   #:+mod-control+
   #:+mod-alt+
   #:+mod-platform+
   ;; Foreign structs
   #:gpui-event-t
   #:gpui-window-options-t
   ;; Diagnostics & runtime
   #:%gpui-version
   #:%gpui-last-error
   #:%gpui-set-callbacks
   #:%gpui-app-run
   #:%gpui-app-quit
   #:%gpui-open-window
   #:%gpui-window-close
   #:%gpui-window-set-title
   #:%gpui-window-focus-view
   #:%gpui-view-notify
   #:%gpui-refresh-all
   #:%gpui-dispatch
   #:%gpui-window-dispatch-click
   #:%gpui-window-dispatch-key
   ;; Node builders
   #:%gpui-node-div
   #:%gpui-node-text
   #:%gpui-node-free
   #:%gpui-node-child
   #:%gpui-node-flex
   #:%gpui-node-flex-direction
   #:%gpui-node-flex-wrap
   #:%gpui-node-flex-grow
   #:%gpui-node-flex-shrink
   #:%gpui-node-flex-1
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
   #:%gpui-node-bg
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
   #:%gpui-node-hover-bg
   #:%gpui-node-hover-text-color
   #:%gpui-node-hover-border-color
   #:%gpui-node-active-bg
   #:%gpui-node-active-opacity
   #:%gpui-node-on-click
   #:%gpui-node-on-mouse-down
   #:%gpui-node-on-mouse-up
   #:%gpui-node-on-hover
   #:%gpui-node-on-key-down
   #:%gpui-node-on-scroll))

(defpackage #:cl-gpui
  (:nicknames #:gpui)
  (:use #:cl)
  (:shadow #:shadow)
  (:export
   ;; Conditions
   #:gpui-error
   #:gpui-ffi-error
   #:gpui-library-not-found
   #:gpui-not-running-error
   #:gpui-error-message

   ;; Library & runtime
   #:load-gpui-library
   #:gpui-version
   #:*callback-error-policy*
   #:*last-callback-error*
   #:running-p
   #:run
   #:run-headless
   #:quit
   #:dispatch

   ;; Colors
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

   ;; Events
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
   #:event-key
   #:event-key-char
   #:shift-p
   #:control-p
   #:alt-p
   #:platform-p

   ;; Nodes & Declarative S-expression DSL
   #:element-node
   #:div-node
   #:text-node
   #:make-div
   #:make-text
   #:div
   #:text
   #:vstack
   #:hstack
   #:button
   #:spacer
   #:box

   ;; CLOS Views & Reactive State
   #:view
   #:view-id
   #:view-window-id
   #:view-mounted-p
   #:defview
   #:render
   #:on-mount
   #:on-unmount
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
   #:focus-view
   #:find-window
   #:all-windows
   #:dispatch-click
   #:dispatch-key))
