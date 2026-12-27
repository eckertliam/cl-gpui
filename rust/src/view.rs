//! GPUI view entity (`LispView`) supporting root and nested CLOS views, per-view focus,
//! focus/blur/window-appearance/window-bounds subscriptions, list handle tracking, and OS IME.

use std::collections::{HashMap, HashSet};
use std::ops::Range;

use gpui::{
    App, Bounds, Context, ElementInputHandler, Entity, EntityInputHandler, FocusHandle, Focusable,
    IntoElement, Pixels, Point, Render, Subscription, UTF16Selection, Window, canvas, div, point,
    prelude::*, px, size,
};

use crate::events::{
    GPUI_EVENT_TEXT_INPUT, GPUI_EVENT_TEXT_MARK, callbacks, dispatch_appearance_changed,
    dispatch_bounds_changed, dispatch_focus_change, dispatch_text_input,
};
use crate::node::{GpuiNode, LowerContext};
use crate::{sync_view_lists, unregister_view_entity, with_active_context};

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
    pub on_appearance_cb: Option<u64>,
    pub on_window_bounds_cb: Option<u64>,
    _focus_sub: Option<Subscription>,
    _blur_sub: Option<Subscription>,
    _appearance_sub: Option<Subscription>,
    _bounds_sub: Option<Subscription>,
}

impl LispView {
    pub fn new(view_id: u64, window_id: u64, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let focus_handle = cx.focus_handle();
        window.focus(&focus_handle, cx);
        let mut this = Self::create_inner(view_id, window_id, focus_handle);
        this.install_focus_subscriptions(window, cx);
        this.install_window_observers(window, cx);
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
            on_appearance_cb: None,
            on_window_bounds_cb: None,
            _focus_sub: None,
            _blur_sub: None,
            _appearance_sub: None,
            _bounds_sub: None,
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

    pub fn install_window_observers(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self._appearance_sub.is_none() {
            let weak = cx.weak_entity();
            self._appearance_sub = Some(window.observe_window_appearance(move |window, cx| {
                let appearance = window.appearance();
                let info = weak.upgrade().and_then(|ent| {
                    let v = ent.read(cx);
                    v.on_appearance_cb.map(|cb| (cb, v.view_id, v.window_id))
                });
                if let Some((cb_id, view_id, window_id)) = info {
                    dispatch_appearance_changed(cb_id, view_id, window_id, appearance, window, cx);
                }
            }));
        }
        if self._bounds_sub.is_none() {
            self._bounds_sub = Some(cx.observe_window_bounds(window, |this, window, cx| {
                if let Some(cb_id) = this.on_window_bounds_cb {
                    let b = window.bounds();
                    let view_id = this.view_id;
                    let window_id = this.window_id;
                    dispatch_bounds_changed(
                        cb_id,
                        view_id,
                        window_id,
                        f32::from(b.origin.x),
                        f32::from(b.origin.y),
                        f32::from(b.size.width),
                        f32::from(b.size.height),
                        window,
                        cx,
                    );
                }
            }));
        }
    }

    pub fn trigger_text_input(&mut self, text: &str, window: &mut Window, cx: &mut Context<Self>) {
        self.replace_text_in_range(None, text, window, cx);
    }

    pub fn trigger_text_mark(
        &mut self,
        text: &str,
        range: Option<Range<usize>>,
        selected_range: Option<Range<usize>>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.replace_and_mark_text_in_range(range, text, selected_range, window, cx);
    }
}

impl Focusable for LispView {
    fn focus_handle(&self, _cx: &App) -> FocusHandle {
        self.focus_handle.clone()
    }
}

impl LispView {
    fn invoke_ime_query(
        &self,
        query_kind: u32,
        arg_start: i64,
        arg_end: i64,
        arg_x: f32,
        arg_y: f32,
        arg_w: f32,
        arg_h: f32,
        window: &mut Window,
        cx: &mut App,
    ) -> Option<crate::events::GpuiImeQueryResult> {
        let cb = callbacks().ime_query?;
        let mut res = crate::events::GpuiImeQueryResult::default();
        with_active_context(window, cx, || {
            cb(
                self.view_id,
                query_kind,
                arg_start,
                arg_end,
                arg_x,
                arg_y,
                arg_w,
                arg_h,
                &mut res as *mut crate::events::GpuiImeQueryResult,
            );
        });
        if res.has_value != 0 {
            Some(res)
        } else {
            if !res.text_utf8.is_null() {
                unsafe {
                    drop(std::ffi::CString::from_raw(res.text_utf8));
                }
            }
            None
        }
    }
}

impl EntityInputHandler for LispView {
    fn text_for_range(
        &mut self,
        range: Range<usize>,
        adjusted_range: &mut Option<Range<usize>>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Option<String> {
        if let Some(res) = self.invoke_ime_query(
            crate::events::GPUI_IME_QUERY_TEXT_FOR_RANGE,
            range.start as i64,
            range.end as i64,
            0.0,
            0.0,
            0.0,
            0.0,
            window,
            cx,
        ) {
            if res.start >= 0 && res.end >= res.start {
                *adjusted_range = Some((res.start as usize)..(res.end as usize));
            }
            if !res.text_utf8.is_null() {
                let s = unsafe { std::ffi::CString::from_raw(res.text_utf8) }
                    .to_string_lossy()
                    .into_owned();
                return Some(s);
            }
            return Some(String::new());
        }
        self.marked_text.clone()
    }

    fn selected_text_range(
        &mut self,
        _ignore_disabled_input: bool,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Option<UTF16Selection> {
        if let Some(res) = self.invoke_ime_query(
            crate::events::GPUI_IME_QUERY_SELECTED_RANGE,
            -1,
            -1,
            0.0,
            0.0,
            0.0,
            0.0,
            window,
            cx,
        ) {
            if !res.text_utf8.is_null() {
                unsafe {
                    drop(std::ffi::CString::from_raw(res.text_utf8));
                }
            }
            if res.start >= 0 && res.end >= res.start {
                return Some(UTF16Selection {
                    range: (res.start as usize)..(res.end as usize),
                    reversed: res.reversed != 0,
                });
            }
        }
        Some(UTF16Selection {
            range: 0..0,
            reversed: false,
        })
    }

    fn marked_text_range(
        &self,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Option<Range<usize>> {
        if let Some(cb) = callbacks().ime_query {
            let mut res = crate::events::GpuiImeQueryResult::default();
            with_active_context(window, cx, || {
                cb(
                    self.view_id,
                    crate::events::GPUI_IME_QUERY_MARKED_RANGE,
                    -1,
                    -1,
                    0.0,
                    0.0,
                    0.0,
                    0.0,
                    &mut res as *mut crate::events::GpuiImeQueryResult,
                );
            });
            if !res.text_utf8.is_null() {
                unsafe {
                    drop(std::ffi::CString::from_raw(res.text_utf8));
                }
            }
            if res.has_value != 0 {
                if res.start >= 0 && res.end >= res.start {
                    return Some((res.start as usize)..(res.end as usize));
                }
                return None;
            }
        }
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
                None,
                window,
                cx,
            );
        }
    }

    fn replace_and_mark_text_in_range(
        &mut self,
        range: Option<Range<usize>>,
        new_text: &str,
        new_selected_range: Option<Range<usize>>,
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
                new_selected_range,
                window,
                cx,
            );
        }
    }

    fn bounds_for_range(
        &mut self,
        range_utf16: Range<usize>,
        element_bounds: Bounds<Pixels>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Option<Bounds<Pixels>> {
        if let Some(res) = self.invoke_ime_query(
            crate::events::GPUI_IME_QUERY_BOUNDS_FOR_RANGE,
            range_utf16.start as i64,
            range_utf16.end as i64,
            f32::from(element_bounds.origin.x),
            f32::from(element_bounds.origin.y),
            f32::from(element_bounds.size.width),
            f32::from(element_bounds.size.height),
            window,
            cx,
        ) {
            if !res.text_utf8.is_null() {
                unsafe {
                    drop(std::ffi::CString::from_raw(res.text_utf8));
                }
            }
            return Some(Bounds::new(
                point(px(res.bounds_x), px(res.bounds_y)),
                size(px(res.bounds_w), px(res.bounds_h)),
            ));
        }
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
        pt: Point<Pixels>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Option<usize> {
        if let Some(res) = self.invoke_ime_query(
            crate::events::GPUI_IME_QUERY_CHAR_INDEX_FOR_POINT,
            -1,
            -1,
            f32::from(pt.x),
            f32::from(pt.y),
            0.0,
            0.0,
            window,
            cx,
        ) {
            if !res.text_utf8.is_null() {
                unsafe {
                    drop(std::ffi::CString::from_raw(res.text_utf8));
                }
            }
            if res.char_index >= 0 {
                return Some(res.char_index as usize);
            }
        }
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
            sync_view_lists(view_id, HashSet::new());
            return div()
                .size_full()
                .track_focus(&self.focus_handle)
                .into_any_element();
        }

        // SAFETY: `raw_node` was heap-allocated via `Box::into_raw` by `gpui_node_*`
        // and ownership was transferred to Rust by `render_cb`.
        let node = unsafe { Box::from_raw(raw_node) };
        let fill_height = !matches!(
            &*node,
            GpuiNode::Div(d) if matches!(d.style.height, Some(h) if h.tag == 1 || h.tag == 2)
        );
        let mut next_children = HashMap::new();
        let mut next_lists = HashSet::new();
        let focus_handle = self.focus_handle.clone();

        let rendered = {
            let mut lctx = LowerContext {
                view_id,
                window_id,
                auto_id_counter: 0,
                existing_children: &mut self.mounted_children,
                next_children: &mut next_children,
                next_lists: &mut next_lists,
                window,
                cx,
            };
            node.into_any_element(&mut lctx, Some(&focus_handle))
        };

        // Drop unmounted children (firing `LispView::drop`) and evict unused list handles.
        self.mounted_children = next_children;
        sync_view_lists(view_id, next_lists);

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
            )
            .absolute()
            .inset_0();
            let mut wrapper = div().relative().w_full();
            if fill_height {
                wrapper = wrapper.h_full();
            }
            wrapper.child(rendered).child(ime_hook).into_any_element()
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
