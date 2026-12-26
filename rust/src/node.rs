//! FFI element tree representation (`GpuiNode`) and lowering into GPUI `AnyElement`.

use gpui::{
    AnyElement, ElementId, FocusHandle, InteractiveElement, IntoElement, MouseButton, ParentElement,
    StatefulInteractiveElement, StyleRefinement, Styled, div, px,
};

use crate::events::{
    dispatch_click, dispatch_hover, dispatch_key_down, dispatch_mouse_down, dispatch_mouse_up,
    dispatch_scroll,
};
use crate::style::{
    Align, FlexDir, Justify, NodeStyle, OverflowKind, PositionKind, ShadowKind, StateStyle,
};

#[derive(Debug, Default)]
pub struct NodeEvents {
    pub on_click: Option<u64>,
    pub on_mouse_down: Option<u64>,
    pub on_mouse_up: Option<u64>,
    pub on_hover: Option<u64>,
    pub on_key_down: Option<u64>,
    pub on_scroll: Option<u64>,
}

#[derive(Debug, Default)]
pub struct DivNode {
    pub id: Option<String>,
    pub style: NodeStyle,
    pub events: NodeEvents,
    pub children: Vec<GpuiNode>,
}

#[derive(Debug)]
pub enum GpuiNode {
    Div(Box<DivNode>),
    Text(String),
}

impl GpuiNode {
    pub fn new_div(id: Option<String>) -> Self {
        Self::Div(Box::new(DivNode {
            id,
            ..Default::default()
        }))
    }

    pub fn new_text(text: String) -> Self {
        Self::Text(text)
    }

    pub fn as_div_mut(&mut self) -> Option<&mut DivNode> {
        match self {
            Self::Div(d) => Some(d.as_mut()),
            Self::Text(_) => None,
        }
    }

    pub fn into_any_element(
        self,
        view_id: u64,
        window_id: u64,
        root_focus: Option<&FocusHandle>,
        auto_id_counter: &mut u64,
    ) -> AnyElement {
        match self {
            Self::Text(text) => text.into_any_element(),
            Self::Div(div_node) => {
                lower_div(*div_node, view_id, window_id, root_focus, auto_id_counter)
            }
        }
    }
}

fn apply_state_style(mut s: StyleRefinement, st: &StateStyle) -> StyleRefinement {
    if let Some(bg) = st.bg {
        s = s.bg(bg);
    }
    if let Some(tc) = st.text_color {
        s = s.text_color(tc);
    }
    if let Some(bc) = st.border_color {
        s = s.border_color(bc);
    }
    if let Some(op) = st.opacity {
        s = s.opacity(op);
    }
    s
}

fn has_state_style(st: &StateStyle) -> bool {
    st.bg.is_some() || st.text_color.is_some() || st.border_color.is_some() || st.opacity.is_some()
}

fn apply_style<T: Styled>(mut el: T, style: &NodeStyle) -> T {
    if style.flex || style.flex_dir.is_some() {
        el = el.flex();
    }
    if let Some(dir) = style.flex_dir {
        el = match dir {
            FlexDir::Row => el.flex_row(),
            FlexDir::Col => el.flex_col(),
            FlexDir::RowReverse => el.flex_row_reverse(),
            FlexDir::ColReverse => el.flex_col_reverse(),
        };
    }
    if let Some(wrap) = style.flex_wrap {
        el = if wrap {
            el.flex_wrap()
        } else {
            el.flex_nowrap()
        };
    }
    if style.flex_1 {
        el = el.flex_1();
    }
    if let Some(grow) = style.flex_grow {
        el = el.flex_grow(grow);
    }
    if let Some(shrink) = style.flex_shrink {
        el = el.flex_shrink(shrink);
    }
    if let Some(j) = style.justify {
        el = match j {
            Justify::Start => el.justify_start(),
            Justify::End => el.justify_end(),
            Justify::Center => el.justify_center(),
            Justify::Between => el.justify_between(),
            Justify::Around => el.justify_around(),
            Justify::Evenly => el.justify_evenly(),
        };
    }
    if let Some(a) = style.align_items {
        el = match a {
            Align::Start => el.items_start(),
            Align::End => el.items_end(),
            Align::Center => el.items_center(),
            Align::Baseline => el.items_baseline(),
            Align::Stretch => el.items_stretch(),
        };
    }
    if let Some(a) = style.align_self {
        el = match a {
            Align::Start => el.self_start(),
            Align::End => el.self_end(),
            Align::Center => el.self_center(),
            Align::Baseline => el.self_baseline(),
            Align::Stretch => el.self_stretch(),
        };
    }
    if let Some(g) = style.gap {
        el = el.gap(px(g));
    }
    if let Some(gx) = style.gap_x {
        el = el.gap_x(px(gx));
    }
    if let Some(gy) = style.gap_y {
        el = el.gap_y(px(gy));
    }

    if let Some(w) = style.width {
        el = el.w(w.into_length());
    }
    if let Some(h) = style.height {
        el = el.h(h.into_length());
    }
    if let Some(w) = style.min_width {
        el = el.min_w(w.into_length());
    }
    if let Some(w) = style.max_width {
        el = el.max_w(w.into_length());
    }
    if let Some(h) = style.min_height {
        el = el.min_h(h.into_length());
    }
    if let Some(h) = style.max_height {
        el = el.max_h(h.into_length());
    }

    if let Some(p) = style.padding {
        el = el.pt(px(p.top)).pr(px(p.right)).pb(px(p.bottom)).pl(px(p.left));
    }
    if let Some(m) = style.margin {
        el = el.mt(px(m.top)).mr(px(m.right)).mb(px(m.bottom)).ml(px(m.left));
    }

    if let Some(pos) = style.position {
        el = match pos {
            PositionKind::Relative => el.relative(),
            PositionKind::Absolute => el.absolute(),
        };
    }
    if let Some(ins) = style.inset {
        if let Some(t) = ins.top {
            el = el.top(px(t));
        }
        if let Some(r) = ins.right {
            el = el.right(px(r));
        }
        if let Some(b) = ins.bottom {
            el = el.bottom(px(b));
        }
        if let Some(l) = ins.left {
            el = el.left(px(l));
        }
    }

    if let Some(bg) = style.bg {
        el = el.bg(bg);
    }
    if let Some(tc) = style.text_color {
        el = el.text_color(tc);
    }
    if let Some(bw) = style.border_width {
        el = el
            .border_t(px(bw.top))
            .border_r(px(bw.right))
            .border_b(px(bw.bottom))
            .border_l(px(bw.left));
    }
    if let Some(bc) = style.border_color {
        el = el.border_color(bc);
    }
    if style.border_dashed {
        el = el.border_dashed();
    }
    if let Some(r) = style.rounded {
        el = el
            .rounded_tl(px(r.tl))
            .rounded_tr(px(r.tr))
            .rounded_br(px(r.br))
            .rounded_bl(px(r.bl));
    }
    if let Some(op) = style.opacity {
        el = el.opacity(op);
    }
    if let Some(sh) = style.shadow {
        el = match sh {
            ShadowKind::None => el,
            ShadowKind::Sm => el.shadow_sm(),
            ShadowKind::Md => el.shadow_md(),
            ShadowKind::Lg => el.shadow_lg(),
            ShadowKind::Xl => el.shadow_xl(),
            ShadowKind::Xxl => el.shadow_2xl(),
        };
    }
    if let Some(cursor) = style.cursor {
        el = el.cursor(cursor);
    }
    if matches!(style.overflow_x, Some(OverflowKind::Hidden)) {
        el = el.overflow_x_hidden();
    }
    if matches!(style.overflow_y, Some(OverflowKind::Hidden)) {
        el = el.overflow_y_hidden();
    }

    if let Some(ts) = style.text_size {
        el = el.text_size(px(ts));
    }
    if let Some(fw) = style.font_weight {
        el = el.font_weight(fw);
    }
    if let Some(ref fam) = style.font_family {
        el = el.font_family(fam.clone());
    }
    if let Some(ta) = style.text_align {
        el = el.text_align(ta);
    }
    if let Some(lh) = style.line_height {
        el = el.line_height(px(lh));
    }

    el
}

fn lower_div(
    node: DivNode,
    view_id: u64,
    window_id: u64,
    root_focus: Option<&FocusHandle>,
    auto_id_counter: &mut u64,
) -> AnyElement {
    let needs_stateful = node.id.is_some()
        || node.events.on_click.is_some()
        || node.events.on_hover.is_some()
        || has_state_style(&node.style.active)
        || matches!(node.style.overflow_x, Some(OverflowKind::Scroll))
        || matches!(node.style.overflow_y, Some(OverflowKind::Scroll));

    let mut d = apply_style(div(), &node.style);

    if let Some(fh) = root_focus {
        d = d.track_focus(fh);
    }

    if has_state_style(&node.style.hover) {
        let hover = node.style.hover.clone();
        d = d.hover(move |s| apply_state_style(s, &hover));
    }

    if let Some(cb_id) = node.events.on_mouse_down {
        for btn in [MouseButton::Left, MouseButton::Right, MouseButton::Middle] {
            d = d.on_mouse_down(btn, move |ev, _window, _cx| {
                dispatch_mouse_down(cb_id, view_id, window_id, ev);
            });
        }
    }
    if let Some(cb_id) = node.events.on_mouse_up {
        for btn in [MouseButton::Left, MouseButton::Right, MouseButton::Middle] {
            d = d.on_mouse_up(btn, move |ev, _window, _cx| {
                dispatch_mouse_up(cb_id, view_id, window_id, ev);
            });
        }
    }
    if let Some(cb_id) = node.events.on_key_down {
        d = d.on_key_down(move |ev, _window, _cx| {
            dispatch_key_down(cb_id, view_id, window_id, ev);
        });
    }
    if let Some(cb_id) = node.events.on_scroll {
        d = d.on_scroll(move |ev, _window, _cx| {
            dispatch_scroll(cb_id, view_id, window_id, ev);
        });
    }

    let children: Vec<AnyElement> = node
        .children
        .into_iter()
        .map(|child| child.into_any_element(view_id, window_id, None, auto_id_counter))
        .collect();

    if needs_stateful {
        let element_id: ElementId = match node.id {
            Some(s) => ElementId::Name(s.into()),
            None => {
                *auto_id_counter += 1;
                ElementId::Name(format!("cl-gpui-auto-{view_id}-{}", *auto_id_counter).into())
            }
        };
        let mut s = d.id(element_id);

        if matches!(node.style.overflow_x, Some(OverflowKind::Scroll)) {
            s = s.overflow_x_scroll();
        }
        if matches!(node.style.overflow_y, Some(OverflowKind::Scroll)) {
            s = s.overflow_y_scroll();
        }
        if has_state_style(&node.style.active) {
            let active = node.style.active.clone();
            s = s.active(move |st| apply_state_style(st, &active));
        }
        if let Some(cb_id) = node.events.on_hover {
            s = s.on_hover(move |hovered, _window, _cx| {
                dispatch_hover(cb_id, view_id, window_id, *hovered);
            });
        }
        if let Some(cb_id) = node.events.on_click {
            s = s.on_click(move |ev, _window, _cx| {
                dispatch_click(cb_id, view_id, window_id, ev);
            });
        }
        for child in children {
            s = s.child(child);
        }
        s.into_any_element()
    } else {
        for child in children {
            d = d.child(child);
        }
        d.into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::style::{GpuiLength, GpuiRgba};

    #[test]
    fn builds_nested_node_tree() {
        let mut root = GpuiNode::new_div(Some("root".into()));
        if let Some(d) = root.as_div_mut() {
            d.style.flex = true;
            d.style.flex_dir = Some(FlexDir::Col);
            d.style.bg = Some(GpuiRgba {
                r: 0.1,
                g: 0.1,
                b: 0.2,
                a: 1.0,
            });
            d.style.width = Some(GpuiLength {
                tag: 1,
                value: 400.0,
            });
            d.children.push(GpuiNode::new_text("Hello Lisp".into()));
        }
        let mut counter = 0;
        let _el = root.into_any_element(1, 1, None, &mut counter);
    }
}
