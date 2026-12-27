//! FFI element tree representation (`GpuiNode`) and lowering into GPUI `AnyElement`.

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;

use gpui::{
    AnyElement, App, AppContext, Context, ElementId, Entity, ExternalPaths, FocusHandle, Hsla,
    InteractiveElement, IntoElement, MouseButton, ParentElement, Render, SharedString,
    StatefulInteractiveElement, StyleRefinement, Styled, StyledImage, StyledText,
    UniformListScrollHandle, Window, anchored, deferred, div, img, linear_color_stop,
    linear_gradient, point, px, rgba, svg, uniform_list,
};

use crate::canvas::{CanvasNode, lower_canvas_inner};
use crate::events::{
    callbacks, dispatch_bounds_changed, dispatch_click, dispatch_drag_drop, dispatch_file_drop,
    dispatch_hover, dispatch_key_down, dispatch_key_up, dispatch_modifiers_changed,
    dispatch_mouse_down, dispatch_mouse_move, dispatch_mouse_up, dispatch_scroll,
};
use crate::style::{
    Align, FlexDir, GpuiRgba, Justify, NodeStyle, OverflowKind, PositionKind, ShadowKind,
    StateStyle, anchor_from_u32, object_fit_from_u32,
};
use crate::text::{DEFAULT_FONT_FAMILY, StyledRunSpec, build_text_runs};
use crate::view::LispView;
use crate::{
    apply_pending_view_config, register_list_scroll_handle, register_view_entity,
    with_active_context,
};

#[derive(Debug, Clone)]
pub struct LispDragPayload {
    pub payload_id: u64,
    pub label: String,
}

struct DragPreviewView {
    label: String,
}

impl Render for DragPreviewView {
    fn render(&mut self, _window: &mut Window, _cx: &mut Context<Self>) -> impl IntoElement {
        div()
            .px(px(10.0))
            .py(px(4.0))
            .rounded(px(6.0))
            .bg(rgba(0x1e293be6))
            .border_1()
            .border_color(rgba(0x6366f1ff))
            .text_color(rgba(0xf8fafcff))
            .text_size(px(13.0))
            .child(self.label.clone())
    }
}

#[derive(Debug, Default)]
pub struct NodeEvents {
    pub on_click: Option<u64>,
    pub on_mouse_down: Option<u64>,
    pub on_mouse_up: Option<u64>,
    pub on_mouse_move: Option<u64>,
    pub on_hover: Option<u64>,
    pub on_key_down: Option<u64>,
    pub capture_key_down: Option<u64>,
    pub on_key_up: Option<u64>,
    pub on_modifiers_changed: Option<u64>,
    pub on_scroll: Option<u64>,
    pub on_bounds: Option<u64>,
    pub on_file_drop: Option<u64>,
    pub drag_payload: Option<(u64, String)>,
    pub on_drop: Option<u64>,
}

#[derive(Debug, Default)]
pub struct DivNode {
    pub id: Option<String>,
    pub style: NodeStyle,
    pub events: NodeEvents,
    pub children: Vec<GpuiNode>,
}

#[derive(Debug)]
pub struct StyledTextNode {
    pub text: String,
    pub runs: Vec<StyledRunSpec>,
    pub default_family: String,
    pub default_color: GpuiRgba,
}

#[derive(Debug)]
pub struct UniformListNode {
    pub id: String,
    pub item_count: usize,
    pub item_callback_id: u64,
    pub style: NodeStyle,
}

#[derive(Debug)]
pub struct AnchoredNode {
    pub x: f32,
    pub y: f32,
    pub anchor: u32,
    pub deferred_priority: Option<usize>,
    pub child: Option<Box<GpuiNode>>,
}

#[derive(Debug)]
pub struct ImgNode {
    pub source: String,
    pub object_fit: Option<u32>,
    pub style: NodeStyle,
}

#[derive(Debug)]
pub struct SvgNode {
    pub path: String,
    pub style: NodeStyle,
}

#[derive(Debug)]
pub struct ChildViewNode {
    pub view_id: u64,
    pub cached: bool,
    pub style: NodeStyle,
}

#[derive(Debug)]
pub enum GpuiNode {
    Div(Box<DivNode>),
    Text(String),
    StyledText(Box<StyledTextNode>),
    Canvas(Box<CanvasNode>),
    ChildView(Box<ChildViewNode>),
    UniformList(Box<UniformListNode>),
    Anchored(Box<AnchoredNode>),
    Img(Box<ImgNode>),
    Svg(Box<SvgNode>),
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

    pub fn new_styled_text(
        text: String,
        default_family: Option<String>,
        default_color: GpuiRgba,
    ) -> Self {
        Self::StyledText(Box::new(StyledTextNode {
            text,
            runs: Vec::new(),
            default_family: default_family.unwrap_or_else(|| DEFAULT_FONT_FAMILY.to_owned()),
            default_color,
        }))
    }

    pub fn new_canvas(id: Option<String>) -> Self {
        Self::Canvas(Box::new(CanvasNode {
            id,
            ..Default::default()
        }))
    }

    pub fn new_child_view(view_id: u64, cached: bool) -> Self {
        Self::ChildView(Box::new(ChildViewNode {
            view_id,
            cached,
            style: NodeStyle::default(),
        }))
    }

    pub fn new_uniform_list(id: String, item_count: usize, item_callback_id: u64) -> Self {
        Self::UniformList(Box::new(UniformListNode {
            id,
            item_count,
            item_callback_id,
            style: NodeStyle::default(),
        }))
    }

    pub fn new_anchored(x: f32, y: f32, anchor: u32, deferred_priority: Option<usize>) -> Self {
        Self::Anchored(Box::new(AnchoredNode {
            x,
            y,
            anchor,
            deferred_priority,
            child: None,
        }))
    }

    pub fn new_img(source: String, object_fit: Option<u32>) -> Self {
        Self::Img(Box::new(ImgNode {
            source,
            object_fit,
            style: NodeStyle::default(),
        }))
    }

    pub fn new_svg(path: String) -> Self {
        Self::Svg(Box::new(SvgNode {
            path,
            style: NodeStyle::default(),
        }))
    }

    pub fn style_mut(&mut self) -> Option<&mut NodeStyle> {
        match self {
            Self::Div(d) => Some(&mut d.style),
            Self::Canvas(c) => Some(&mut c.style),
            Self::ChildView(cv) => {
                cv.cached = true;
                Some(&mut cv.style)
            }
            Self::UniformList(u) => Some(&mut u.style),
            Self::Img(i) => Some(&mut i.style),
            Self::Svg(s) => Some(&mut s.style),
            _ => None,
        }
    }

    pub fn events_mut(&mut self) -> Option<&mut NodeEvents> {
        match self {
            Self::Div(d) => Some(&mut d.events),
            Self::Canvas(c) => Some(&mut c.events),
            _ => None,
        }
    }

    pub fn as_div_mut(&mut self) -> Option<&mut DivNode> {
        match self {
            Self::Div(d) => Some(d.as_mut()),
            _ => None,
        }
    }

    pub fn as_styled_text_mut(&mut self) -> Option<&mut StyledTextNode> {
        match self {
            Self::StyledText(st) => Some(st.as_mut()),
            _ => None,
        }
    }

    pub fn as_canvas_mut(&mut self) -> Option<&mut CanvasNode> {
        match self {
            Self::Canvas(c) => Some(c.as_mut()),
            _ => None,
        }
    }

    pub fn push_child(&mut self, child: GpuiNode) {
        match self {
            Self::Div(d) => d.children.push(child),
            Self::Anchored(a) => a.child = Some(Box::new(child)),
            _ => {}
        }
    }
}

pub struct LowerContext<'a> {
    pub view_id: u64,
    pub window_id: u64,
    pub auto_id_counter: u64,
    pub existing_children: &'a mut HashMap<u64, Entity<LispView>>,
    pub next_children: &'a mut HashMap<u64, Entity<LispView>>,
    pub next_lists: &'a mut HashSet<String>,
    pub window: &'a mut Window,
    pub cx: &'a mut App,
}

impl GpuiNode {
    pub fn into_any_element(
        self,
        lctx: &mut LowerContext<'_>,
        root_focus: Option<&FocusHandle>,
    ) -> AnyElement {
        match self {
            Self::Text(text) => text.into_any_element(),
            Self::StyledText(st) => {
                let runs = build_text_runs(&st.text, &st.runs, &st.default_family, st.default_color);
                StyledText::new(SharedString::from(st.text))
                    .with_runs(runs)
                    .into_any_element()
            }
            Self::Div(div_node) => lower_div(*div_node, lctx, root_focus),
            Self::Canvas(canvas_node) => lower_canvas(*canvas_node, lctx, root_focus),
            Self::ChildView(cv) => {
                let child_view_id = cv.view_id;
                let entity = if let Some(existing) = lctx.existing_children.remove(&child_view_id) {
                    existing
                } else {
                    let window_id = lctx.window_id;
                    let ent = lctx.cx.new(|cx| {
                        let mut view = LispView::new_child(child_view_id, window_id, cx);
                        apply_pending_view_config(child_view_id, &mut view);
                        view
                    });
                    register_view_entity(child_view_id, ent.downgrade());
                    ent
                };
                let can_cache = cv.cached
                    && ((cv.style.width.is_some() && cv.style.height.is_some())
                        || (cv.style.height.is_some()
                            && (cv.style.flex_1 || cv.style.flex_grow.is_some()))
                        || (cv.style.width.is_some()
                            && (cv.style.flex_1 || cv.style.flex_grow.is_some())));
                let el = if can_cache {
                    let refinement = apply_style(StyleRefinement::default(), &cv.style);
                    entity.clone().cached(refinement).into_any_element()
                } else if cv.cached {
                    apply_style(div(), &cv.style)
                        .child(entity.clone())
                        .into_any_element()
                } else {
                    entity.clone().into_any_element()
                };
                lctx.next_children.insert(child_view_id, entity);
                el
            }
            Self::UniformList(list_node) => lower_uniform_list(*list_node, lctx),
            Self::Anchored(anch_node) => {
                let mut a = anchored()
                    .position(point(px(anch_node.x), px(anch_node.y)))
                    .anchor(anchor_from_u32(anch_node.anchor));
                if let Some(child) = anch_node.child {
                    let child_el = child.into_any_element(lctx, None);
                    a = a.child(child_el);
                }
                if let Some(prio) = anch_node.deferred_priority {
                    deferred(a).with_priority(prio).into_any_element()
                } else {
                    a.into_any_element()
                }
            }
            Self::Img(img_node) => {
                let mut el = if img_node.source.starts_with("http://")
                    || img_node.source.starts_with("https://")
                {
                    img(SharedString::from(img_node.source))
                } else {
                    img(PathBuf::from(img_node.source))
                };
                if let Some(fit) = img_node.object_fit {
                    el = el.object_fit(object_fit_from_u32(fit));
                }
                apply_style(el, &img_node.style).into_any_element()
            }
            Self::Svg(svg_node) => {
                let el = svg().path(SharedString::from(svg_node.path));
                apply_style(el, &svg_node.style).into_any_element()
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

pub fn apply_style<T: Styled>(mut el: T, style: &NodeStyle) -> T {
    if style.grid || style.grid_cols.is_some() || style.grid_rows.is_some() {
        el = el.grid();
        if let Some(cols) = style.grid_cols {
            el = el.grid_cols(cols);
        }
        if let Some(rows) = style.grid_rows {
            el = el.grid_rows(rows);
        }
    } else if style.flex || style.flex_dir.is_some() {
        el = el.flex();
    }

    if let Some(span) = style.col_span {
        el = el.col_span(span);
    }
    if let Some(span) = style.row_span {
        el = el.row_span(span);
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

    if let Some(grad) = style.bg_gradient {
        el = el.bg(linear_gradient(
            grad.angle,
            linear_color_stop(Hsla::from(grad.from), grad.from_pct),
            linear_color_stop(Hsla::from(grad.to), grad.to_pct),
        ));
    } else if let Some(bg) = style.bg {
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
    if style.truncate {
        el = el.truncate();
    }
    if style.whitespace_nowrap {
        el = el.whitespace_nowrap();
    }

    el
}

fn wire_div_events(
    mut d: gpui::Div,
    events: &NodeEvents,
    style: &NodeStyle,
    view_id: u64,
    window_id: u64,
    root_focus: Option<&FocusHandle>,
) -> gpui::Div {
    if let Some(fh) = root_focus {
        d = d.track_focus(fh);
    }
    if let Some(idx) = style.tab_index {
        d = d.tab_index(idx);
    }

    if has_state_style(&style.hover) {
        let hover = style.hover.clone();
        d = d.hover(move |s| apply_state_style(s, &hover));
    }

    if let Some(cb_id) = events.on_mouse_down {
        for btn in [MouseButton::Left, MouseButton::Right, MouseButton::Middle] {
            d = d.on_mouse_down(btn, move |ev, window, cx| {
                dispatch_mouse_down(cb_id, view_id, window_id, ev, window, cx);
            });
        }
    }
    if let Some(cb_id) = events.on_mouse_up {
        for btn in [MouseButton::Left, MouseButton::Right, MouseButton::Middle] {
            d = d.on_mouse_up(btn, move |ev, window, cx| {
                dispatch_mouse_up(cb_id, view_id, window_id, ev, window, cx);
            });
        }
    }
    if let Some(cb_id) = events.on_mouse_move {
        d = d.on_mouse_move(move |ev, window, cx| {
            dispatch_mouse_move(cb_id, view_id, window_id, ev, window, cx);
        });
    }
    if let Some(cb_id) = events.capture_key_down {
        d = d.capture_key_down(move |ev, window, cx| {
            dispatch_key_down(cb_id, view_id, window_id, ev, window, cx);
        });
    }
    if let Some(cb_id) = events.on_key_down {
        d = d.on_key_down(move |ev, window, cx| {
            dispatch_key_down(cb_id, view_id, window_id, ev, window, cx);
        });
    }
    if let Some(cb_id) = events.on_key_up {
        d = d.on_key_up(move |ev, window, cx| {
            dispatch_key_up(cb_id, view_id, window_id, ev, window, cx);
        });
    }
    if let Some(cb_id) = events.on_modifiers_changed {
        d = d.on_modifiers_changed(move |ev, window, cx| {
            dispatch_modifiers_changed(cb_id, view_id, window_id, ev, window, cx);
        });
    }
    if let Some(cb_id) = events.on_scroll {
        d = d.on_scroll(move |ev, window, cx| {
            dispatch_scroll(cb_id, view_id, window_id, ev, window, cx);
        });
    }
    if let Some(cb_id) = events.on_file_drop {
        d = d.on_drop::<ExternalPaths>(move |paths, window, cx| {
            let joined = paths
                .paths()
                .iter()
                .map(|p| p.to_string_lossy())
                .collect::<Vec<_>>()
                .join("\n");
            dispatch_file_drop(cb_id, view_id, window_id, &joined, window, cx);
        });
    }
    if let Some(cb_id) = events.on_drop {
        d = d.on_drop::<LispDragPayload>(move |payload, window, cx| {
            dispatch_drag_drop(
                cb_id,
                view_id,
                window_id,
                payload.payload_id,
                &payload.label,
                window,
                cx,
            );
        });
    }
    d
}

fn finalize_div_with_children(
    id: Option<String>,
    style: NodeStyle,
    events: NodeEvents,
    children: Vec<AnyElement>,
    view_id: u64,
    window_id: u64,
    root_focus: Option<&FocusHandle>,
    auto_id_counter: &mut u64,
) -> AnyElement {
    let needs_stateful = id.is_some()
        || events.on_click.is_some()
        || events.on_hover.is_some()
        || events.drag_payload.is_some()
        || has_state_style(&style.active)
        || matches!(style.overflow_x, Some(OverflowKind::Scroll))
        || matches!(style.overflow_y, Some(OverflowKind::Scroll));

    let z_index = style.z_index;
    let on_bounds = events.on_bounds;

    let d = apply_style(div(), &style);
    let mut d = wire_div_events(d, &events, &style, view_id, window_id, root_focus);

    if let Some(cb_id) = on_bounds {
        d = d.on_children_prepainted(move |child_bounds, window, cx| {
            if let Some(first) = child_bounds.first() {
                dispatch_bounds_changed(
                    cb_id,
                    view_id,
                    window_id,
                    f32::from(first.origin.x),
                    f32::from(first.origin.y),
                    f32::from(first.size.width),
                    f32::from(first.size.height),
                    window,
                    cx,
                );
            }
        });
    }

    let built = if needs_stateful {
        let element_id: ElementId = match id {
            Some(s) => ElementId::Name(s.into()),
            None => {
                *auto_id_counter += 1;
                ElementId::Name(format!("cl-gpui-auto-{view_id}-{}", *auto_id_counter).into())
            }
        };
        let mut s = d.id(element_id);

        if matches!(style.overflow_x, Some(OverflowKind::Scroll)) {
            s = s.overflow_x_scroll();
        }
        if matches!(style.overflow_y, Some(OverflowKind::Scroll)) {
            s = s.overflow_y_scroll();
        }
        if has_state_style(&style.active) {
            let active = style.active.clone();
            s = s.active(move |st| apply_state_style(st, &active));
        }
        if let Some(cb_id) = events.on_hover {
            s = s.on_hover(move |hovered, window, cx| {
                dispatch_hover(cb_id, view_id, window_id, *hovered, window, cx);
            });
        }
        if let Some(cb_id) = events.on_click {
            s = s.on_click(move |ev, window, cx| {
                dispatch_click(cb_id, view_id, window_id, ev, window, cx);
            });
        }
        if let Some((payload_id, label)) = events.drag_payload {
            let drag_value = LispDragPayload {
                payload_id,
                label: label.clone(),
            };
            s = s.on_drag(drag_value, move |drag, _pos, _window, cx| {
                let text = drag.label.clone();
                cx.new(|_| DragPreviewView { label: text })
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
    };

    if let Some(prio) = z_index {
        deferred(built).with_priority(prio).into_any_element()
    } else {
        built
    }
}

fn lower_div(
    node: DivNode,
    lctx: &mut LowerContext<'_>,
    root_focus: Option<&FocusHandle>,
) -> AnyElement {
    let view_id = lctx.view_id;
    let window_id = lctx.window_id;
    let children: Vec<AnyElement> = node
        .children
        .into_iter()
        .map(|child| child.into_any_element(lctx, None))
        .collect();
    finalize_div_with_children(
        node.id,
        node.style,
        node.events,
        children,
        view_id,
        window_id,
        root_focus,
        &mut lctx.auto_id_counter,
    )
}

fn lower_canvas(
    node: CanvasNode,
    lctx: &mut LowerContext<'_>,
    root_focus: Option<&FocusHandle>,
) -> AnyElement {
    let view_id = lctx.view_id;
    let window_id = lctx.window_id;
    let bounds_cb = node.on_bounds.or(node.events.on_bounds);
    let inner = lower_canvas_inner(node.commands, bounds_cb, view_id, window_id);
    let mut events = node.events;
    events.on_bounds = None;
    finalize_div_with_children(
        node.id,
        node.style,
        events,
        vec![inner],
        view_id,
        window_id,
        root_focus,
        &mut lctx.auto_id_counter,
    )
}

fn lower_uniform_list(node: UniformListNode, lctx: &mut LowerContext<'_>) -> AnyElement {
    let view_id = lctx.view_id;
    let window_id = lctx.window_id;
    let cb_id = node.item_callback_id;
    lctx.next_lists.insert(node.id.clone());
    let scroll_handle = register_list_scroll_handle(&node.id, UniformListScrollHandle::new);

    let list = uniform_list(
        ElementId::Name(SharedString::from(node.id)),
        node.item_count,
        move |range, window, cx| {
            let cbs = callbacks();
            let Some(item_cb) = cbs.list_item else {
                return Vec::new();
            };
            if let Some(range_begin_cb) = cbs.list_range_begin {
                range_begin_cb(cb_id);
            }
            let mut out = Vec::with_capacity(range.len());
            let mut dummy_existing = HashMap::new();
            let mut dummy_next = HashMap::new();
            let mut dummy_lists = HashSet::new();
            for idx in range {
                let raw = with_active_context(window, cx, || item_cb(cb_id, view_id, window_id, idx));
                if !raw.is_null() {
                    let child_node = unsafe { Box::from_raw(raw) };
                    let mut sub_ctx = LowerContext {
                        view_id,
                        window_id,
                        auto_id_counter: (idx as u64).wrapping_mul(1024),
                        existing_children: &mut dummy_existing,
                        next_children: &mut dummy_next,
                        next_lists: &mut dummy_lists,
                        window,
                        cx,
                    };
                    out.push(child_node.into_any_element(&mut sub_ctx, None));
                }
            }
            out
        },
    )
    .track_scroll(&scroll_handle);

    apply_style(list, &node.style).into_any_element()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::style::GpuiLength;

    #[test]
    fn builds_node_descriptors_cleanly() {
        let mut root = GpuiNode::new_div(Some("root".into()));
        if let Some(style) = root.style_mut() {
            style.flex = true;
            style.flex_dir = Some(FlexDir::Col);
            style.bg = Some(GpuiRgba {
                r: 0.1,
                g: 0.1,
                b: 0.2,
                a: 1.0,
            });
            style.width = Some(GpuiLength {
                tag: 1,
                value: 400.0,
            });
        }
        root.push_child(GpuiNode::new_text("Hello Lisp".into()));
        assert!(root.as_div_mut().is_some());
    }
}
