//! GPUI root view entity backed by a Common Lisp CLOS `view` instance.

use gpui::{Context, FocusHandle, Focusable, IntoElement, Render, Window, div, prelude::*};

use crate::events::callbacks;
use crate::node::GpuiNode;

pub struct LispView {
    pub view_id: u64,
    pub window_id: u64,
    pub focus_handle: FocusHandle,
}

impl LispView {
    pub fn new(view_id: u64, window_id: u64, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let focus_handle = cx.focus_handle();
        window.focus(&focus_handle, cx);
        Self {
            view_id,
            window_id,
            focus_handle,
        }
    }
}

impl Focusable for LispView {
    fn focus_handle(&self, _cx: &gpui::App) -> FocusHandle {
        self.focus_handle.clone()
    }
}

impl Render for LispView {
    fn render(&mut self, _window: &mut Window, _cx: &mut Context<Self>) -> impl IntoElement {
        let Some(render_cb) = callbacks().render else {
            return div().into_any_element();
        };

        let raw_node: *mut GpuiNode = render_cb(self.view_id, self.window_id);
        if raw_node.is_null() {
            return div().size_full().track_focus(&self.focus_handle).into_any_element();
        }

        // SAFETY: `raw_node` was heap-allocated via `Box::into_raw` by `gpui_node_div`
        // or `gpui_node_text` and ownership was transferred to Rust by `render_cb`.
        let node = unsafe { Box::from_raw(raw_node) };
        let mut auto_id_counter = 0u64;
        node.into_any_element(
            self.view_id,
            self.window_id,
            Some(&self.focus_handle),
            &mut auto_id_counter,
        )
    }
}

impl Drop for LispView {
    fn drop(&mut self) {
        if let Some(cb) = callbacks().view_drop {
            cb(self.view_id);
        }
    }
}
