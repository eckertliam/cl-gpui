//! C-ABI event types, propagation action flags, and callback trampoline registry.

use std::ffi::{CString, c_char};
use std::ptr;
use std::sync::RwLock;

use gpui::{
    App, ClickEvent, KeyDownEvent, KeyUpEvent, Modifiers, ModifiersChangedEvent, MouseButton,
    MouseDownEvent, MouseMoveEvent, MouseUpEvent, ScrollDelta, ScrollEvent, TouchPhase, Window,
    WindowAppearance,
};

use crate::node::GpuiNode;
use crate::with_active_context;

pub const GPUI_EVENT_CLICK: u32 = 1;
pub const GPUI_EVENT_MOUSE_DOWN: u32 = 2;
pub const GPUI_EVENT_MOUSE_UP: u32 = 3;
pub const GPUI_EVENT_HOVER: u32 = 4;
pub const GPUI_EVENT_KEY_DOWN: u32 = 5;
pub const GPUI_EVENT_SCROLL: u32 = 6;
pub const GPUI_EVENT_KEY_UP: u32 = 7;
pub const GPUI_EVENT_MOUSE_MOVE: u32 = 8;
pub const GPUI_EVENT_MODIFIERS_CHANGED: u32 = 9;
pub const GPUI_EVENT_FOCUS_IN: u32 = 10;
pub const GPUI_EVENT_FOCUS_OUT: u32 = 11;
pub const GPUI_EVENT_BOUNDS_CHANGED: u32 = 12;
pub const GPUI_EVENT_TEXT_INPUT: u32 = 13;
pub const GPUI_EVENT_TEXT_MARK: u32 = 14;
pub const GPUI_EVENT_APPEARANCE_CHANGED: u32 = 15;
pub const GPUI_EVENT_FILE_DROP: u32 = 16;
pub const GPUI_EVENT_DROP: u32 = 17;

pub const GPUI_IME_QUERY_SELECTED_RANGE: u32 = 1;
pub const GPUI_IME_QUERY_MARKED_RANGE: u32 = 2;
pub const GPUI_IME_QUERY_TEXT_FOR_RANGE: u32 = 3;
pub const GPUI_IME_QUERY_BOUNDS_FOR_RANGE: u32 = 4;
pub const GPUI_IME_QUERY_CHAR_INDEX_FOR_POINT: u32 = 5;

pub const GPUI_MOD_SHIFT: u32 = 1 << 0;
pub const GPUI_MOD_CONTROL: u32 = 1 << 1;
pub const GPUI_MOD_ALT: u32 = 1 << 2;
pub const GPUI_MOD_PLATFORM: u32 = 1 << 3;
pub const GPUI_MOD_FUNCTION: u32 = 1 << 4;

/// Bitflags returned by `GpuiEventCallback`.
pub const GPUI_ACTION_STOP_PROPAGATION: u32 = 1 << 0;
pub const GPUI_ACTION_PREVENT_DEFAULT: u32 = 1 << 1;

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct GpuiImeQueryResult {
    pub has_value: u8,
    pub reversed: u8,
    pub start: i64,
    pub end: i64,
    pub bounds_x: f32,
    pub bounds_y: f32,
    pub bounds_w: f32,
    pub bounds_h: f32,
    pub char_index: i64,
    /// Owned UTF-8 C string allocated via `gpui_alloc_string` (or NULL). Rust reclaims it.
    pub text_utf8: *mut c_char,
}

impl Default for GpuiImeQueryResult {
    fn default() -> Self {
        Self {
            has_value: 0,
            reversed: 0,
            start: -1,
            end: -1,
            bounds_x: 0.0,
            bounds_y: 0.0,
            bounds_w: 0.0,
            bounds_h: 0.0,
            char_index: -1,
            text_utf8: ptr::null_mut(),
        }
    }
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct GpuiEvent {
    pub kind: u32,
    pub x: f32,
    pub y: f32,
    pub delta_x: f32,
    pub delta_y: f32,
    pub button: u32,
    pub click_count: u32,
    pub modifiers: u32,
    pub hovered: u8,
    pub is_held: u8,
    pub prefer_character_input: u8,
    pub scroll_is_lines: u8,
    pub scroll_phase: u32,
    pub bounds_x: f32,
    pub bounds_y: f32,
    pub bounds_w: f32,
    pub bounds_h: f32,
    pub range_start: i64,
    pub range_end: i64,
    pub selected_range_start: i64,
    pub selected_range_end: i64,
    pub appearance: u32,
    pub key: *const c_char,
    pub key_char: *const c_char,
    pub text: *const c_char,
}

impl Default for GpuiEvent {
    fn default() -> Self {
        Self {
            kind: 0,
            x: 0.0,
            y: 0.0,
            delta_x: 0.0,
            delta_y: 0.0,
            button: 0,
            click_count: 0,
            modifiers: 0,
            hovered: 0,
            is_held: 0,
            prefer_character_input: 0,
            scroll_is_lines: 0,
            scroll_phase: 1,
            bounds_x: 0.0,
            bounds_y: 0.0,
            bounds_w: 0.0,
            bounds_h: 0.0,
            range_start: -1,
            range_end: -1,
            selected_range_start: -1,
            selected_range_end: -1,
            appearance: 0,
            key: ptr::null(),
            key_char: ptr::null(),
            text: ptr::null(),
        }
    }
}

pub type GpuiRenderCallback = extern "C" fn(view_id: u64, window_id: u64) -> *mut GpuiNode;
pub type GpuiEventCallback =
    extern "C" fn(callback_id: u64, view_id: u64, window_id: u64, event: *const GpuiEvent) -> u32;
pub type GpuiDispatchCallback = extern "C" fn(thunk_id: u64);
pub type GpuiViewDropCallback = extern "C" fn(view_id: u64);
pub type GpuiWindowCloseCallback = extern "C" fn(window_id: u64);
pub type GpuiListItemCallback =
    extern "C" fn(callback_id: u64, view_id: u64, window_id: u64, index: usize) -> *mut GpuiNode;
pub type GpuiListRangeBeginCallback = extern "C" fn(callback_id: u64);
pub type GpuiTimerCallback = extern "C" fn(timer_id: u64);
pub type GpuiDialogCallback =
    extern "C" fn(request_id: u64, status: i32, choice_index: i64, payload_utf8: *const c_char);
pub type GpuiImeQueryCallback = extern "C" fn(
    view_id: u64,
    query_kind: u32,
    arg_start: i64,
    arg_end: i64,
    arg_x: f32,
    arg_y: f32,
    arg_w: f32,
    arg_h: f32,
    out_result: *mut GpuiImeQueryResult,
);
pub type GpuiReadyCallback = extern "C" fn();

#[derive(Clone, Copy, Default)]
pub struct CallbackTable {
    pub render: Option<GpuiRenderCallback>,
    pub event: Option<GpuiEventCallback>,
    pub dispatch: Option<GpuiDispatchCallback>,
    pub view_drop: Option<GpuiViewDropCallback>,
    pub window_close: Option<GpuiWindowCloseCallback>,
    pub list_item: Option<GpuiListItemCallback>,
    pub list_range_begin: Option<GpuiListRangeBeginCallback>,
    pub timer: Option<GpuiTimerCallback>,
    pub dialog: Option<GpuiDialogCallback>,
    pub ime_query: Option<GpuiImeQueryCallback>,
}

static CALLBACKS: RwLock<CallbackTable> = RwLock::new(CallbackTable {
    render: None,
    event: None,
    dispatch: None,
    view_drop: None,
    window_close: None,
    list_item: None,
    list_range_begin: None,
    timer: None,
    dialog: None,
    ime_query: None,
});

pub fn set_callbacks(table: CallbackTable) {
    if let Ok(mut guard) = CALLBACKS.write() {
        *guard = table;
    }
}

pub fn set_extra_callbacks(
    list_item: Option<GpuiListItemCallback>,
    list_range_begin: Option<GpuiListRangeBeginCallback>,
    timer: Option<GpuiTimerCallback>,
    dialog: Option<GpuiDialogCallback>,
) {
    if let Ok(mut guard) = CALLBACKS.write() {
        guard.list_item = list_item;
        guard.list_range_begin = list_range_begin;
        guard.timer = timer;
        guard.dialog = dialog;
    }
}

pub fn set_ime_query_callback(ime_query: Option<GpuiImeQueryCallback>) {
    if let Ok(mut guard) = CALLBACKS.write() {
        guard.ime_query = ime_query;
    }
}

pub fn callbacks() -> CallbackTable {
    CALLBACKS.read().map(|g| *g).unwrap_or_default()
}

pub fn modifiers_to_bits(m: Modifiers) -> u32 {
    let mut bits = 0u32;
    if m.shift {
        bits |= GPUI_MOD_SHIFT;
    }
    if m.control {
        bits |= GPUI_MOD_CONTROL;
    }
    if m.alt {
        bits |= GPUI_MOD_ALT;
    }
    if m.platform {
        bits |= GPUI_MOD_PLATFORM;
    }
    if m.function {
        bits |= GPUI_MOD_FUNCTION;
    }
    bits
}

pub fn bits_to_modifiers(bits: u32) -> Modifiers {
    Modifiers {
        shift: (bits & GPUI_MOD_SHIFT) != 0,
        control: (bits & GPUI_MOD_CONTROL) != 0,
        alt: (bits & GPUI_MOD_ALT) != 0,
        platform: (bits & GPUI_MOD_PLATFORM) != 0,
        function: (bits & GPUI_MOD_FUNCTION) != 0,
    }
}

pub fn mouse_button_to_u32(b: MouseButton) -> u32 {
    match b {
        MouseButton::Left => 0,
        MouseButton::Right => 1,
        MouseButton::Middle => 2,
        MouseButton::Navigate(_) => 3,
    }
}

pub fn u32_to_mouse_button(v: u32) -> MouseButton {
    match v {
        1 => MouseButton::Right,
        2 => MouseButton::Middle,
        _ => MouseButton::Left,
    }
}

pub fn touch_phase_to_u32(phase: TouchPhase) -> u32 {
    match phase {
        TouchPhase::Started => 0,
        TouchPhase::Moved => 1,
        TouchPhase::Ended => 2,
        TouchPhase::Cancelled => 3,
    }
}

pub fn appearance_to_u32(a: WindowAppearance) -> u32 {
    match a {
        WindowAppearance::Light => 0,
        WindowAppearance::VibrantLight => 1,
        WindowAppearance::Dark => 2,
        WindowAppearance::VibrantDark => 3,
    }
}

fn apply_event_actions(actions: u32, window: &mut Window, cx: &mut App) {
    if (actions & GPUI_ACTION_STOP_PROPAGATION) != 0 {
        cx.stop_propagation();
    }
    if (actions & GPUI_ACTION_PREVENT_DEFAULT) != 0 {
        window.prevent_default();
    }
}

pub fn invoke_event(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    event: &GpuiEvent,
    window: &mut Window,
    cx: &mut App,
) {
    if let Some(cb) = callbacks().event {
        let actions = with_active_context(window, cx, || {
            cb(callback_id, view_id, window_id, event as *const GpuiEvent)
        });
        apply_event_actions(actions, window, cx);
    }
}

pub fn dispatch_click(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    ev: &ClickEvent,
    window: &mut Window,
    cx: &mut App,
) {
    let pos = ev.position();
    let (button, click_count, modifiers) = match ev {
        ClickEvent::Mouse(m) => (
            mouse_button_to_u32(m.down.button),
            m.up.click_count as u32,
            modifiers_to_bits(m.up.modifiers),
        ),
        ClickEvent::Keyboard(_) | ClickEvent::Touch(_) => (0, 1, 0),
    };
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_CLICK,
        x: f32::from(pos.x),
        y: f32::from(pos.y),
        button,
        click_count,
        modifiers,
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_mouse_down(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    ev: &MouseDownEvent,
    window: &mut Window,
    cx: &mut App,
) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_MOUSE_DOWN,
        x: f32::from(ev.position.x),
        y: f32::from(ev.position.y),
        button: mouse_button_to_u32(ev.button),
        click_count: ev.click_count as u32,
        modifiers: modifiers_to_bits(ev.modifiers),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_mouse_up(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    ev: &MouseUpEvent,
    window: &mut Window,
    cx: &mut App,
) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_MOUSE_UP,
        x: f32::from(ev.position.x),
        y: f32::from(ev.position.y),
        button: mouse_button_to_u32(ev.button),
        click_count: ev.click_count as u32,
        modifiers: modifiers_to_bits(ev.modifiers),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_mouse_move(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    ev: &MouseMoveEvent,
    window: &mut Window,
    cx: &mut App,
) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_MOUSE_MOVE,
        x: f32::from(ev.position.x),
        y: f32::from(ev.position.y),
        button: ev.pressed_button.map(mouse_button_to_u32).unwrap_or(u32::MAX),
        modifiers: modifiers_to_bits(ev.modifiers),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_hover(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    hovered: bool,
    window: &mut Window,
    cx: &mut App,
) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_HOVER,
        hovered: u8::from(hovered),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_key_down(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    ev: &KeyDownEvent,
    window: &mut Window,
    cx: &mut App,
) {
    let key_cstr = CString::new(ev.keystroke.key.as_str()).ok();
    let char_cstr = ev
        .keystroke
        .key_char
        .as_deref()
        .and_then(|s| CString::new(s).ok());
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_KEY_DOWN,
        modifiers: modifiers_to_bits(ev.keystroke.modifiers),
        is_held: u8::from(ev.is_held),
        prefer_character_input: u8::from(ev.prefer_character_input),
        key: key_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        key_char: char_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_key_up(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    ev: &KeyUpEvent,
    window: &mut Window,
    cx: &mut App,
) {
    let key_cstr = CString::new(ev.keystroke.key.as_str()).ok();
    let char_cstr = ev
        .keystroke
        .key_char
        .as_deref()
        .and_then(|s| CString::new(s).ok());
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_KEY_UP,
        modifiers: modifiers_to_bits(ev.keystroke.modifiers),
        key: key_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        key_char: char_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_modifiers_changed(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    ev: &ModifiersChangedEvent,
    window: &mut Window,
    cx: &mut App,
) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_MODIFIERS_CHANGED,
        modifiers: modifiers_to_bits(ev.modifiers),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_scroll(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    ev: &ScrollEvent,
    window: &mut Window,
    cx: &mut App,
) {
    let (dx, dy, is_lines) = match ev.delta {
        ScrollDelta::Pixels(p) => (f32::from(p.x), f32::from(p.y), 0u8),
        ScrollDelta::Lines(p) => (p.x, p.y, 1u8),
    };
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_SCROLL,
        x: f32::from(ev.position.x),
        y: f32::from(ev.position.y),
        delta_x: dx,
        delta_y: dy,
        modifiers: modifiers_to_bits(ev.modifiers),
        scroll_is_lines: is_lines,
        scroll_phase: touch_phase_to_u32(ev.touch_phase),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_focus_change(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    focused: bool,
    window: &mut Window,
    cx: &mut App,
) {
    let ffi_ev = GpuiEvent {
        kind: if focused {
            GPUI_EVENT_FOCUS_IN
        } else {
            GPUI_EVENT_FOCUS_OUT
        },
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

#[allow(clippy::too_many_arguments)]
pub fn dispatch_bounds_changed(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    window: &mut Window,
    cx: &mut App,
) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_BOUNDS_CHANGED,
        bounds_x: x,
        bounds_y: y,
        bounds_w: w,
        bounds_h: h,
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_appearance_changed(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    appearance: WindowAppearance,
    window: &mut Window,
    cx: &mut App,
) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_APPEARANCE_CHANGED,
        appearance: appearance_to_u32(appearance),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_file_drop(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    paths_joined: &str,
    window: &mut Window,
    cx: &mut App,
) {
    let text_cstr = CString::new(paths_joined).ok();
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_FILE_DROP,
        text: text_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn dispatch_drag_drop(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    payload_id: u64,
    label: &str,
    window: &mut Window,
    cx: &mut App,
) {
    let text_cstr = CString::new(label).ok();
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_DROP,
        range_start: payload_id as i64,
        text: text_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}

pub fn invoke_dialog_callback(
    request_id: u64,
    status: i32,
    choice_index: i64,
    payload: Option<&str>,
) {
    if let Some(cb) = callbacks().dialog {
        let payload_cstr = payload.and_then(|s| CString::new(s).ok());
        cb(
            request_id,
            status,
            choice_index,
            payload_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        );
    }
}

#[allow(clippy::too_many_arguments)]
pub fn dispatch_text_input(
    callback_id: u64,
    view_id: u64,
    window_id: u64,
    kind: u32,
    text: &str,
    range: Option<std::ops::Range<usize>>,
    selected_range: Option<std::ops::Range<usize>>,
    window: &mut Window,
    cx: &mut App,
) {
    let text_cstr = CString::new(text).ok();
    let (range_start, range_end) = match range {
        Some(r) => (r.start as i64, r.end as i64),
        None => (-1, -1),
    };
    let (selected_range_start, selected_range_end) = match selected_range {
        Some(r) => (r.start as i64, r.end as i64),
        None => (-1, -1),
    };
    let ffi_ev = GpuiEvent {
        kind,
        range_start,
        range_end,
        selected_range_start,
        selected_range_end,
        text: text_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev, window, cx);
}
