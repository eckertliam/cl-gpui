//! General-purpose batched 2D GPU canvas element (`gpui::canvas`).

use gpui::{
    AnyElement, App, BorderStyle, Bounds, ContentMask, Corners, Edges, Hsla, IntoElement,
    PathBuilder, Pixels, Styled, TextAlign, Window, canvas, point, px, quad, size,
};

use crate::events::dispatch_bounds_changed;
use crate::style::{GpuiRgba, NodeStyle};
use crate::text::{StyledRunSpec, shape_single_line_cached};

#[derive(Debug, Clone, Copy)]
pub enum PathOp {
    MoveTo(f32, f32),
    LineTo(f32, f32),
    QuadTo {
        cx: f32,
        cy: f32,
        x: f32,
        y: f32,
    },
    CubicTo {
        c1x: f32,
        c1y: f32,
        c2x: f32,
        c2y: f32,
        x: f32,
        y: f32,
    },
    Close,
}

#[derive(Debug, Clone)]
pub enum CanvasCommand {
    FillRect {
        x: f32,
        y: f32,
        w: f32,
        h: f32,
        color: GpuiRgba,
        border_color: Option<GpuiRgba>,
        border_width: f32,
        corner_radius: f32,
    },
    StrokeLine {
        x1: f32,
        y1: f32,
        x2: f32,
        y2: f32,
        color: GpuiRgba,
        width: f32,
    },
    DrawText {
        x: f32,
        y: f32,
        text: String,
        font_family: String,
        font_size: f32,
        line_height: f32,
        color: GpuiRgba,
        runs: Vec<StyledRunSpec>,
    },
    DrawPath {
        fill: bool,
        stroke_width: f32,
        color: GpuiRgba,
        ops: Vec<PathOp>,
    },
    PushClip {
        x: f32,
        y: f32,
        w: f32,
        h: f32,
    },
    PopClip,
}

#[derive(Debug, Default)]
pub struct CanvasNode {
    pub id: Option<String>,
    pub style: NodeStyle,
    pub commands: Vec<CanvasCommand>,
    pub on_bounds: Option<u64>,
    pub events: crate::node::NodeEvents,
}

fn paint_command_slice(
    commands: &[CanvasCommand],
    idx: &mut usize,
    ox: f32,
    oy: f32,
    window: &mut Window,
    cx: &mut App,
) {
    while *idx < commands.len() {
        let cmd = &commands[*idx];
        *idx += 1;
        match cmd {
            CanvasCommand::PopClip => {
                return;
            }
            CanvasCommand::PushClip { x, y, w, h } => {
                let clip_bounds = Bounds::new(
                    point(px(ox + *x), px(oy + *y)),
                    size(px((*w).max(0.0)), px((*h).max(0.0))),
                );
                window.with_content_mask(
                    Some(ContentMask {
                        bounds: clip_bounds,
                    }),
                    |window| {
                        paint_command_slice(commands, idx, ox, oy, window, cx);
                    },
                );
            }
            CanvasCommand::FillRect {
                x,
                y,
                w,
                h,
                color,
                border_color,
                border_width,
                corner_radius,
            } => {
                let rect = Bounds::new(point(px(ox + *x), px(oy + *y)), size(px(*w), px(*h)));
                let bw = if *border_width > 0.0 {
                    px(*border_width)
                } else {
                    px(0.0)
                };
                let bc = border_color
                    .map(Hsla::from)
                    .unwrap_or_else(gpui::transparent_black);
                window.paint_quad(quad(
                    rect,
                    Corners::all(px(*corner_radius)),
                    Hsla::from(*color),
                    Edges::all(bw),
                    bc,
                    BorderStyle::Solid,
                ));
            }
            CanvasCommand::StrokeLine {
                x1,
                y1,
                x2,
                y2,
                color,
                width,
            } => {
                let mut builder = PathBuilder::stroke(px((*width).max(0.5)));
                builder.move_to(point(px(ox + *x1), px(oy + *y1)));
                builder.line_to(point(px(ox + *x2), px(oy + *y2)));
                if let Ok(path) = builder.build() {
                    window.paint_path(path, Hsla::from(*color));
                }
            }
            CanvasCommand::DrawPath {
                fill,
                stroke_width,
                color,
                ops,
            } => {
                if ops.is_empty() {
                    continue;
                }
                let mut builder = if *fill {
                    PathBuilder::fill()
                } else {
                    PathBuilder::stroke(px((*stroke_width).max(0.5)))
                };
                for op in ops {
                    match *op {
                        PathOp::MoveTo(x, y) => {
                            builder.move_to(point(px(ox + x), px(oy + y)));
                        }
                        PathOp::LineTo(x, y) => {
                            builder.line_to(point(px(ox + x), px(oy + y)));
                        }
                        PathOp::QuadTo { cx, cy, x, y } => {
                            builder.curve_to(
                                point(px(ox + x), px(oy + y)),
                                point(px(ox + cx), px(oy + cy)),
                            );
                        }
                        PathOp::CubicTo {
                            c1x,
                            c1y,
                            c2x,
                            c2y,
                            x,
                            y,
                        } => {
                            builder.cubic_bezier_to(
                                point(px(ox + x), px(oy + y)),
                                point(px(ox + c1x), px(oy + c1y)),
                                point(px(ox + c2x), px(oy + c2y)),
                            );
                        }
                        PathOp::Close => {
                            builder.close();
                        }
                    }
                }
                if let Ok(path) = builder.build() {
                    window.paint_path(path, Hsla::from(*color));
                }
            }
            CanvasCommand::DrawText {
                x,
                y,
                text,
                font_family,
                font_size,
                line_height,
                color,
                runs,
            } => {
                if text.is_empty() {
                    continue;
                }
                let shaped = shape_single_line_cached(
                    window,
                    text,
                    *font_size,
                    runs,
                    font_family,
                    *color,
                );
                let lh = if *line_height > 0.0 {
                    *line_height
                } else {
                    *font_size * 1.3
                };
                let _ = shaped.paint(
                    point(px(ox + *x), px(oy + *y)),
                    px(lh),
                    TextAlign::Left,
                    None,
                    window,
                    cx,
                );
            }
        }
    }
}

pub fn lower_canvas_inner(
    commands: Vec<CanvasCommand>,
    on_bounds: Option<u64>,
    view_id: u64,
    window_id: u64,
) -> AnyElement {
    canvas(
        move |bounds: Bounds<Pixels>, window: &mut Window, cx: &mut App| {
            if let Some(cb_id) = on_bounds {
                dispatch_bounds_changed(
                    cb_id,
                    view_id,
                    window_id,
                    f32::from(bounds.origin.x),
                    f32::from(bounds.origin.y),
                    f32::from(bounds.size.width),
                    f32::from(bounds.size.height),
                    window,
                    cx,
                );
            }
            bounds
        },
        move |bounds: Bounds<Pixels>,
              _prepaint: Bounds<Pixels>,
              window: &mut Window,
              cx: &mut App| {
            let ox = f32::from(bounds.origin.x);
            let oy = f32::from(bounds.origin.y);
            let mut idx = 0usize;
            paint_command_slice(&commands, &mut idx, ox, oy, window, cx);
        },
    )
    .size_full()
    .into_any_element()
}
