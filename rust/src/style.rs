//! C-ABI style structs, enums, and conversions into GPUI types.

use gpui::{
    Anchor, CursorStyle, DefiniteLength, Fill, FontStyle, FontWeight, Hsla, Length, ObjectFit,
    Rgba, ScrollStrategy, TextAlign, px, relative, rems,
};

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GpuiRgba {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

impl GpuiRgba {
    pub const WHITE: Self = Self {
        r: 1.0,
        g: 1.0,
        b: 1.0,
        a: 1.0,
    };
    pub const TRANSPARENT: Self = Self {
        r: 0.0,
        g: 0.0,
        b: 0.0,
        a: 0.0,
    };

    pub fn to_bits(self) -> [u32; 4] {
        [
            self.r.to_bits(),
            self.g.to_bits(),
            self.b.to_bits(),
            self.a.to_bits(),
        ]
    }
}

impl From<GpuiRgba> for Hsla {
    fn from(c: GpuiRgba) -> Self {
        Rgba {
            r: c.r.clamp(0.0, 1.0),
            g: c.g.clamp(0.0, 1.0),
            b: c.b.clamp(0.0, 1.0),
            a: c.a.clamp(0.0, 1.0),
        }
        .into()
    }
}

impl From<GpuiRgba> for Fill {
    fn from(c: GpuiRgba) -> Self {
        Hsla::from(c).into()
    }
}

/// Tag values: 0 = Auto, 1 = Px, 2 = Rems, 3 = Relative (0.0..=1.0).
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GpuiLength {
    pub tag: u8,
    pub value: f32,
}

impl GpuiLength {
    pub fn into_length(self) -> Length {
        match self.tag {
            1 => Length::Definite(DefiniteLength::Absolute(px(self.value).into())),
            2 => Length::Definite(DefiniteLength::Absolute(rems(self.value).into())),
            3 => Length::Definite(relative(self.value)),
            _ => Length::Auto,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FlexDir {
    Row,
    Col,
    RowReverse,
    ColReverse,
}

impl FlexDir {
    pub fn from_u32(v: u32) -> Self {
        match v {
            1 => Self::Col,
            2 => Self::RowReverse,
            3 => Self::ColReverse,
            _ => Self::Row,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Justify {
    Start,
    End,
    Center,
    Between,
    Around,
    Evenly,
}

impl Justify {
    pub fn from_u32(v: u32) -> Self {
        match v {
            1 => Self::End,
            2 => Self::Center,
            3 => Self::Between,
            4 => Self::Around,
            5 => Self::Evenly,
            _ => Self::Start,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Align {
    Start,
    End,
    Center,
    Baseline,
    Stretch,
}

impl Align {
    pub fn from_u32(v: u32) -> Self {
        match v {
            1 => Self::End,
            2 => Self::Center,
            3 => Self::Baseline,
            4 => Self::Stretch,
            _ => Self::Start,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OverflowKind {
    Visible,
    Hidden,
    Scroll,
}

impl OverflowKind {
    pub fn from_u32(v: u32) -> Self {
        match v {
            1 => Self::Hidden,
            2 => Self::Scroll,
            _ => Self::Visible,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PositionKind {
    Relative,
    Absolute,
}

impl PositionKind {
    pub fn from_u32(v: u32) -> Self {
        match v {
            1 => Self::Absolute,
            _ => Self::Relative,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShadowKind {
    None,
    Sm,
    Md,
    Lg,
    Xl,
    Xxl,
}

impl ShadowKind {
    pub fn from_u32(v: u32) -> Self {
        match v {
            1 => Self::Sm,
            2 => Self::Md,
            3 => Self::Lg,
            4 => Self::Xl,
            5 => Self::Xxl,
            _ => Self::None,
        }
    }
}

pub fn cursor_from_u32(v: u32) -> CursorStyle {
    match v {
        1 => CursorStyle::PointingHand,
        2 => CursorStyle::IBeam,
        3 => CursorStyle::OpenHand,
        4 => CursorStyle::ClosedHand,
        5 => CursorStyle::OperationNotAllowed,
        6 => CursorStyle::Crosshair,
        7 => CursorStyle::ResizeLeftRight,
        8 => CursorStyle::ResizeUpDown,
        9 => CursorStyle::ResizeColumn,
        10 => CursorStyle::ResizeRow,
        11 => CursorStyle::ResizeUpLeftDownRight,
        12 => CursorStyle::ResizeUpRightDownLeft,
        _ => CursorStyle::Arrow,
    }
}

pub fn font_weight_from_u16(w: u16) -> FontWeight {
    match w {
        0..=150 => FontWeight::THIN,
        151..=250 => FontWeight::EXTRA_LIGHT,
        251..=350 => FontWeight::LIGHT,
        351..=450 => FontWeight::NORMAL,
        451..=550 => FontWeight::MEDIUM,
        551..=650 => FontWeight::SEMIBOLD,
        651..=750 => FontWeight::BOLD,
        751..=850 => FontWeight::EXTRA_BOLD,
        _ => FontWeight::BLACK,
    }
}

pub fn font_style_from_u32(v: u32) -> FontStyle {
    match v {
        1 => FontStyle::Italic,
        2 => FontStyle::Oblique,
        _ => FontStyle::Normal,
    }
}

pub fn text_align_from_u32(v: u32) -> TextAlign {
    match v {
        1 => TextAlign::Center,
        2 => TextAlign::Right,
        _ => TextAlign::Left,
    }
}

pub fn anchor_from_u32(v: u32) -> Anchor {
    match v {
        1 => Anchor::TopRight,
        2 => Anchor::BottomLeft,
        3 => Anchor::BottomRight,
        4 => Anchor::TopCenter,
        5 => Anchor::BottomCenter,
        _ => Anchor::TopLeft,
    }
}

pub fn object_fit_from_u32(v: u32) -> ObjectFit {
    match v {
        1 => ObjectFit::Cover,
        2 => ObjectFit::Fill,
        3 => ObjectFit::ScaleDown,
        4 => ObjectFit::None,
        _ => ObjectFit::Contain,
    }
}

pub fn scroll_strategy_from_u32(v: u32) -> ScrollStrategy {
    match v {
        1 => ScrollStrategy::Center,
        2 => ScrollStrategy::Bottom,
        3 => ScrollStrategy::Nearest,
        _ => ScrollStrategy::Top,
    }
}

#[derive(Debug, Clone, Copy, Default)]
pub struct Edges {
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
    pub left: f32,
}

#[derive(Debug, Clone, Copy, Default)]
pub struct Corners {
    pub tl: f32,
    pub tr: f32,
    pub br: f32,
    pub bl: f32,
}

#[derive(Debug, Clone, Copy, Default)]
pub struct Inset {
    pub top: Option<f32>,
    pub right: Option<f32>,
    pub bottom: Option<f32>,
    pub left: Option<f32>,
}

#[derive(Debug, Clone, Copy)]
pub struct LinearGradientSpec {
    pub angle: f32,
    pub from: GpuiRgba,
    pub from_pct: f32,
    pub to: GpuiRgba,
    pub to_pct: f32,
}

#[derive(Debug, Clone, Default)]
pub struct StateStyle {
    pub bg: Option<GpuiRgba>,
    pub text_color: Option<GpuiRgba>,
    pub border_color: Option<GpuiRgba>,
    pub opacity: Option<f32>,
}

#[derive(Debug, Clone, Default)]
pub struct NodeStyle {
    pub flex: bool,
    pub flex_dir: Option<FlexDir>,
    pub flex_wrap: Option<bool>,
    pub flex_grow: Option<f32>,
    pub flex_shrink: Option<f32>,
    pub flex_1: bool,
    pub justify: Option<Justify>,
    pub align_items: Option<Align>,
    pub align_self: Option<Align>,
    pub gap: Option<f32>,
    pub gap_x: Option<f32>,
    pub gap_y: Option<f32>,

    pub grid: bool,
    pub grid_cols: Option<u16>,
    pub grid_rows: Option<u16>,
    pub col_span: Option<u16>,
    pub row_span: Option<u16>,

    pub width: Option<GpuiLength>,
    pub height: Option<GpuiLength>,
    pub min_width: Option<GpuiLength>,
    pub max_width: Option<GpuiLength>,
    pub min_height: Option<GpuiLength>,
    pub max_height: Option<GpuiLength>,

    pub padding: Option<Edges>,
    pub margin: Option<Edges>,

    pub position: Option<PositionKind>,
    pub inset: Option<Inset>,

    pub bg: Option<GpuiRgba>,
    pub bg_gradient: Option<LinearGradientSpec>,
    pub text_color: Option<GpuiRgba>,
    pub border_width: Option<Edges>,
    pub border_color: Option<GpuiRgba>,
    pub border_dashed: bool,
    pub rounded: Option<Corners>,
    pub opacity: Option<f32>,
    pub shadow: Option<ShadowKind>,
    pub cursor: Option<CursorStyle>,
    pub overflow_x: Option<OverflowKind>,
    pub overflow_y: Option<OverflowKind>,

    pub text_size: Option<f32>,
    pub font_weight: Option<FontWeight>,
    pub font_family: Option<String>,
    pub text_align: Option<TextAlign>,
    pub line_height: Option<f32>,
    pub truncate: bool,
    pub whitespace_nowrap: bool,

    pub tab_index: Option<isize>,
    pub z_index: Option<usize>,

    pub hover: StateStyle,
    pub active: StateStyle,
}
