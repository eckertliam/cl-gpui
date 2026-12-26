//! GPUI view entity (`LispView`) supporting root and nested CLOS views, per-view focus,
//! focus/blur subscriptions, and OS IME (`EntityInputHandler`).

use std::collections::HashMap;
use std::ops::Range;

use gpui::{
    App, Bounds, Context, ElementInputHandler, Entity, EntityInputHandler, FocusHandle, Focusable,
    IntoElement, Pixels, Point, Render, Subscription, UTF16Selection, Window, canvas, div, point,
    prelude::*, px, size,
};

use crate::events::{
    GPUI_EVENT_TEXT_INPUT, GPUI_EVENT_TEXT_MARK, callbacks, dispatch_focus_change,
    dispatch_text_input,
};
use crate::node::{GpuiNode, LowerContext};
use crate::{unregister_view_entity, with_active_context};

pub struct LispView {
    pub view_id: u64,
    pub window_id: u64,
    pub focus_handle: FocusHandle,
    pub mounted_children: HashMap<u64, Entity<LispView>>,
    pub text_input_enabled: bool,
    pub ime_cursor_bounds: Bounds<Pixels>,
    pub ime_callback_id: Option<u64>,
    pub marked_text: Option<String>,
    pub on_focus_cb: Option<u64>,
    pub on_blur_cb: Option<u64>,
    _focus_sub: Option<Subscription>,
    _blur_sub: Option<Subscription>,
}

impl LispView {
    pub fn new(view_id: u64, window_id: u64, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let focus_handle = cx.focus_handle();
        window.focus(&focus_handle, cx);
        let mut this = Self::create_inner(view_id, window_id, focus_handle);
        this.install_focus_subscriptions(window, cx);
        this
    }

    pub fn new_child(view_id: u64, window_id: u64, cx: &mut Context<Self>) -> Self {
        let focus_handle = cx.focus_handle();
        Self::create_inner(view_id, window_id, focus_handle)
    }

    fn create_inner(view_id: u64, window_id: u64, focus_handle: FocusHandle) -> Self {
        Self {
            view_id,
            window_id,
            focus_handle,
            mounted_children: HashMap::new(),
            text_input_enabled: false,
            ime_cursor_bounds: Bounds::new(point(px(0.0), px(0.0)), size(px(2.0), px(18.0))),
            ime_callback_id: None,
            marked_text: None,
            on_focus_cb: None,
            on_blur_cb: None,
            _focus_sub: None,
            _blur_sub: None,
        }
    }

    pub fn install_focus_subscriptions(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self._focus_sub.is_some() {
            return;
        }
        let fh = self.focus_handle.clone();
        self._focus_sub = Some(cx.on_focus(&fh, window, |this, window, cx| {
            if let Some(cb_id) = this.on_focus_cb {
                let view_id = this.view_id;
                let window_id = this.window_id;
                dispatch_focus_change(cb_id, view_id, window_id, true, window, cx);
            }
        }));
        self._blur_sub = Some(cx.on_blur(&fh, window, |this, window, cx| {
            if let Some(cb_id) = this.on_blur_cb {
                let view_id = this.view_id;
                let window_id = this.window_id;
                dispatch_focus_change(cb_id, view_id, window_id, false, window, cx);
            }
        }));
    }

    pub fn trigger_text_input(&mut self, text: &str, window: &mut Window, cx: &mut Context<Self>) {
        self.replace_text_in_range(None, text, window, cx);
    }
}

impl Focusable for LispView {
    fn focus_handle(&self, _cx: &App) -> FocusHandle {
        self.focus_handle.clone()
    }
}

impl EntityInputHandler for LispView {
    fn text_for_range(
        &mut self,
        _range: Range<usize>,
        _adjusted_range: &mut Option<Range<usize>>,
        _window: &mut Window,
        _cx: &mut Context<Self>,
    ) -> Option<String> {
        self.marked_text.clone()
    }

    fn selected_text_range(
        &mut self,
        _ignore_disabled_input: bool,
        _window: &mut Window,
        _cx: &mut Context<Self>,
    ) -> Option<UTF16Selection> {
        Some(UTF16Selection {
            range: 0..0,
            reversed: false,
        })
    }

    fn marked_text_range(
        &self,
        _window: &mut Window,
        _cx: &mut Context<Self>,
    ) -> Option<Range<usize>> {
        self.marked_text
            .as_ref()
            .map(|s| 0..s.encode_utf16().count())
    }

    fn unmark_text(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.marked_text = None;
        if let Some(cb_id) = self.ime_callback_id {
            dispatch_text_input(
                cb_id,
                self.view_id,
                self.window_id,
                GPUI_EVENT_TEXT_MARK,
                "",
                None,
                window,
                cx,
            );
        }
    }

    fn replace_text_in_range(
        &mut self,
        range: Option<Range<usize>>,
        text: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.marked_text = None;
        if let Some(cb_id) = self.ime_callback_id {
            dispatch_text_input(
                cb_id,
                self.view_id,
                self.window_id,
                GPUI_EVENT_TEXT_INPUT,
                text,
                range,
                window,
                cx,
            );
        }
    }

    fn replace_and_mark_text_in_range(
        &mut self,
        range: Option<Range<usize>>,
        new_text: &str,
        _new_selected_range: Option<Range<usize>>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.marked_text = if new_text.is_empty() {
            None
        } else {
            Some(new_text.to_owned())
        };
        if let Some(cb_id) = self.ime_callback_id {
            dispatch_text_input(
                cb_id,
                self.view_id,
                self.window_id,
                GPUI_EVENT_TEXT_MARK,
                new_text,
                range,
                window,
                cx,
            );
        }
    }

    fn bounds_for_range(
        &mut self,
        _range_utf16: Range<usize>,
        element_bounds: Bounds<Pixels>,
        _window: &mut Window,
        _cx: &mut Context<Self>,
    ) -> Option<Bounds<Pixels>> {
        if f32::from(self.ime_cursor_bounds.size.width) > 0.0
            && f32::from(self.ime_cursor_bounds.size.height) > 0.0
        {
            Some(self.ime_cursor_bounds)
        } else {
            Some(element_bounds)
        }
    }

    fn character_index_for_point(
        &mut self,
        _point: Point<Pixels>,
        _window: &mut Window,
        _cx: &mut Context<Self>,
    ) -> Option<usize> {
        Some(0)
    }
}

impl Render for LispView {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        self.install_focus_subscriptions(window, cx);

        let Some(render_cb) = callbacks().render else {
            return div().into_any_element();
        };

        let view_id = self.view_id;
        let window_id = self.window_id;
        let raw_node: *mut GpuiNode =
            with_active_context(window, cx, || render_cb(view_id, window_id));

        if raw_node.is_null() {
            self.mounted_children.clear();
            return div()
                .size_full()
                .track_focus(&self.focus_handle)
                .into_any_element();
        }

        // SAFETY: `raw_node` was heap-allocated via `Box::into_raw` by `gpui_node_*`
        // and ownership was transferred to Rust by `render_cb`.
        let node = unsafe { Box::from_raw(raw_node) };
        let mut next_children = HashMap::new();
        let focus_handle = self.focus_handle.clone();

        let rendered = {
            let mut lctx = LowerContext {
                view_id,
                window_id,
                auto_id_counter: 0,
                existing_children: &mut self.mounted_children,
                next_children: &mut next_children,
                window,
                cx,
            };
            node.into_any_element(&mut lctx, Some(&focus_handle))
        };

        // Any child views no longer in `next_children` are dropped here,
        // firing `LispView::drop` -> `view_drop_cb` -> Lisp `on-unmount`.
        self.mounted_children = next_children;

        if self.text_input_enabled {
            let entity = cx.entity();
            let fh = self.focus_handle.clone();
            let ime_bounds = self.ime_cursor_bounds;
            let ime_hook = canvas(
                |bounds, _, _| bounds,
                move |bounds, _, window, cx| {
                    let target = if f32::from(ime_bounds.origin.x) > 0.0
                        || f32::from(ime_bounds.origin.y) > 0.0
                    {
                        ime_bounds
                    } else {
                        bounds
                    };
                    window.handle_input(&fh, ElementInputHandler::new(target, entity), cx);
                },
            );
            div()
                .size_full()
                .child(rendered)
                .child(ime_hook)
                .into_any_element()
        } else {
            rendered
        }
    }
}

impl Drop for LispView {
    fn drop(&mut self) {
        unregister_view_entity(self.view_id);
        if let Some(cb) = callbacks().view_drop {
            cb(self.view_id);
        }
    }
}
