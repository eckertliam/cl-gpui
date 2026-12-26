//! Rich multi-span styled text, font construction, and cached line shaping/measurement.

use std::cell::RefCell;
use std::collections::HashMap;
use std::hash::{Hash, Hasher};

use gpui::{
    Font, FontFeatures, Hsla, ShapedLine, SharedString, StrikethroughStyle, TextRun,
    UnderlineStyle, Window, px,
};

use crate::style::{GpuiRgba, font_style_from_u32, font_weight_from_u16};

pub const DEFAULT_FONT_FAMILY: &str = ".SystemUIFont";

#[derive(Debug, Clone)]
pub struct StyledRunSpec {
    pub len: usize,
    pub color: GpuiRgba,
    pub bg: Option<GpuiRgba>,
    pub font_family: Option<String>,
    pub font_weight: u16,
    pub font_style: u32,
    pub underline_color: Option<GpuiRgba>,
    pub underline_wavy: bool,
    pub underline_thickness: f32,
    pub strikethrough_color: Option<GpuiRgba>,
    pub strikethrough_thickness: f32,
}

impl StyledRunSpec {
    fn cache_hash<H: Hasher>(&self, h: &mut H) {
        self.len.hash(h);
        self.color.to_bits().hash(h);
        self.bg.map(GpuiRgba::to_bits).hash(h);
        self.font_family.hash(h);
        self.font_weight.hash(h);
        self.font_style.hash(h);
        self.underline_color.map(GpuiRgba::to_bits).hash(h);
        self.underline_wavy.hash(h);
        self.underline_thickness.to_bits().hash(h);
        self.strikethrough_color.map(GpuiRgba::to_bits).hash(h);
        self.strikethrough_thickness.to_bits().hash(h);
    }
}

pub fn make_font(family: &str, weight: u16, style: u32) -> Font {
    Font {
        family: SharedString::from(family.to_owned()),
        features: FontFeatures::default(),
        fallbacks: None,
        weight: font_weight_from_u16(weight),
        style: font_style_from_u32(style),
    }
}

/// Convert `StyledRunSpec` descriptors into valid GPUI `TextRun` slices that never exceed
/// `text.len()` and always stay on UTF-8 char boundaries.
pub fn build_text_runs(
    text: &str,
    runs: &[StyledRunSpec],
    default_family: &str,
    default_color: GpuiRgba,
) -> Vec<TextRun> {
    let total = text.len();
    if total == 0 {
        return Vec::new();
    }

    let family = if default_family.is_empty() {
        DEFAULT_FONT_FAMILY
    } else {
        default_family
    };

    if runs.is_empty() {
        return vec![TextRun {
            len: total,
            font: make_font(family, 400, 0),
            color: Hsla::from(default_color),
            background_color: None,
            underline: None,
            strikethrough: None,
        }];
    }

    let mut out = Vec::with_capacity(runs.len() + 1);
    let mut offset = 0usize;

    for r in runs {
        if offset >= total {
            break;
        }
        let mut end = offset.saturating_add(r.len).min(total);
        // Clamp to a valid UTF-8 char boundary so GPUI text shaping can never panic.
        while end > offset && !text.is_char_boundary(end) {
            end -= 1;
        }
        let clamped_len = end - offset;
        if clamped_len == 0 {
            continue;
        }
        let run_family = r.font_family.as_deref().unwrap_or(family);
        let underline = r.underline_color.map(|c| UnderlineStyle {
            thickness: px(if r.underline_thickness > 0.0 {
                r.underline_thickness
            } else {
                1.0
            }),
            color: Some(Hsla::from(c)),
            wavy: r.underline_wavy,
        });
        let strikethrough = r.strikethrough_color.map(|c| StrikethroughStyle {
            thickness: px(if r.strikethrough_thickness > 0.0 {
                r.strikethrough_thickness
            } else {
                1.0
            }),
            color: Some(Hsla::from(c)),
        });

        out.push(TextRun {
            len: clamped_len,
            font: make_font(run_family, r.font_weight, r.font_style),
            color: Hsla::from(r.color),
            background_color: r.bg.map(Hsla::from),
            underline,
            strikethrough,
        });
        offset = end;
    }

    if offset < total {
        out.push(TextRun {
            len: total - offset,
            font: make_font(family, 400, 0),
            color: Hsla::from(default_color),
            background_color: None,
            underline: None,
            strikethrough: None,
        });
    }

    out
}

/// Bounded thread-local cache of shaped lines for high-FPS canvas text drawing.
const MAX_SHAPED_CACHE_ENTRIES: usize = 2048;

#[derive(Clone, PartialEq, Eq, Hash)]
struct ShapeCacheKey {
    text: String,
    font_size_bits: u32,
    default_family: String,
    default_color_bits: [u32; 4],
    runs_fingerprint: u64,
}

thread_local! {
    static SHAPED_LINE_CACHE: RefCell<HashMap<ShapeCacheKey, ShapedLine>> =
        RefCell::new(HashMap::new());
}

fn fingerprint_runs(runs: &[StyledRunSpec]) -> u64 {
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    runs.len().hash(&mut hasher);
    for r in runs {
        r.cache_hash(&mut hasher);
    }
    hasher.finish()
}

pub fn shape_single_line_cached(
    window: &Window,
    text: &str,
    font_size: f32,
    runs: &[StyledRunSpec],
    default_family: &str,
    default_color: GpuiRgba,
) -> ShapedLine {
    // GPUI's `shape_line` asserts single-line input without `\n`.
    let sanitized: std::borrow::Cow<'_, str> = if text.contains('\n') {
        std::borrow::Cow::Owned(text.replace('\n', " "))
    } else {
        std::borrow::Cow::Borrowed(text)
    };

    let key = ShapeCacheKey {
        text: sanitized.as_ref().to_owned(),
        font_size_bits: font_size.to_bits(),
        default_family: default_family.to_owned(),
        default_color_bits: default_color.to_bits(),
        runs_fingerprint: fingerprint_runs(runs),
    };

    if let Some(cached) = SHAPED_LINE_CACHE.with(|c| c.borrow().get(&key).cloned()) {
        return cached;
    }

    let text_runs = build_text_runs(sanitized.as_ref(), runs, default_family, default_color);
    let shaped = window.text_system().shape_line(
        SharedString::from(sanitized.into_owned()),
        px(font_size.max(1.0)),
        &text_runs,
        None,
    );

    SHAPED_LINE_CACHE.with(|c| {
        let mut map = c.borrow_mut();
        if map.len() >= MAX_SHAPED_CACHE_ENTRIES {
            map.clear();
        }
        map.insert(key, shaped.clone());
    });

    shaped
}

pub fn shape_plain_line(
    window: &Window,
    text: &str,
    font_family: &str,
    font_size: f32,
    weight: u16,
    style: u32,
) -> ShapedLine {
    let run = StyledRunSpec {
        len: text.len(),
        color: GpuiRgba::WHITE,
        bg: None,
        font_family: Some(if font_family.is_empty() {
            DEFAULT_FONT_FAMILY.to_owned()
        } else {
            font_family.to_owned()
        }),
        font_weight: weight,
        font_style: style,
        underline_color: None,
        underline_wavy: false,
        underline_thickness: 1.0,
        strikethrough_color: None,
        strikethrough_thickness: 1.0,
    };
    shape_single_line_cached(window, text, font_size, &[run], font_family, GpuiRgba::WHITE)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clamps_runs_on_multibyte_utf8_boundaries() {
        let s = "λ→α"; // 2 + 3 + 2 = 7 bytes
        let runs = vec![StyledRunSpec {
            len: 3, // lands inside '→' (bytes 2..5)
            color: GpuiRgba::WHITE,
            bg: None,
            font_family: None,
            font_weight: 400,
            font_style: 0,
            underline_color: None,
            underline_wavy: false,
            underline_thickness: 1.0,
            strikethrough_color: None,
            strikethrough_thickness: 1.0,
        }];
        let built = build_text_runs(s, &runs, DEFAULT_FONT_FAMILY, GpuiRgba::WHITE);
        let sum: usize = built.iter().map(|r| r.len).sum();
        assert_eq!(sum, s.len());
        assert_eq!(built[0].len, 2); // clamped cleanly back to 'λ'
        assert_eq!(built[1].len, 5); // remaining '→α'
    }
}
