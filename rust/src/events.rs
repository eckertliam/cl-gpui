//! C-ABI event types and callback trampoline registry.

use std::ffi::{CString, c_char};
use std::ptr;
use std::sync::RwLock;

use gpui::{
    ClickEvent, KeyDownEvent, Modifiers, MouseButton, MouseDownEvent, MouseUpEvent, ScrollDelta,
    ScrollEvent,
};

use crate::node::GpuiNode;

pub const GPUI_EVENT_CLICK: u32 = 1;
pub const GPUI_EVENT_MOUSE_DOWN: u32 = 2;
pub const GPUI_EVENT_MOUSE_UP: u32 = 3;
pub const GPUI_EVENT_HOVER: u32 = 4;
pub const GPUI_EVENT_KEY_DOWN: u32 = 5;
pub const GPUI_EVENT_SCROLL: u32 = 6;

pub const GPUI_MOD_SHIFT: u32 = 1 << 0;
pub const GPUI_MOD_CONTROL: u32 = 1 << 1;
pub const GPUI_MOD_ALT: u32 = 1 << 2;
pub const GPUI_MOD_PLATFORM: u32 = 1 << 3;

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
    pub key: *const c_char,
    pub key_char: *const c_char,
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
            key: ptr::null(),
            key_char: ptr::null(),
        }
    }
}

pub type GpuiRenderCallback = extern "C" fn(view_id: u64, window_id: u64) -> *mut GpuiNode;
pub type GpuiEventCallback =
    extern "C" fn(callback_id: u64, view_id: u64, window_id: u64, event: *const GpuiEvent);
pub type GpuiDispatchCallback = extern "C" fn(thunk_id: u64);
pub type GpuiViewDropCallback = extern "C" fn(view_id: u64);
pub type GpuiWindowCloseCallback = extern "C" fn(window_id: u64);
pub type GpuiReadyCallback = extern "C" fn();

#[derive(Clone, Copy, Default)]
pub struct CallbackTable {
    pub render: Option<GpuiRenderCallback>,
    pub event: Option<GpuiEventCallback>,
    pub dispatch: Option<GpuiDispatchCallback>,
    pub view_drop: Option<GpuiViewDropCallback>,
    pub window_close: Option<GpuiWindowCloseCallback>,
}

static CALLBACKS: RwLock<CallbackTable> = RwLock::new(CallbackTable {
    render: None,
    event: None,
    dispatch: None,
    view_drop: None,
    window_close: None,
});

pub fn set_callbacks(table: CallbackTable) {
    if let Ok(mut guard) = CALLBACKS.write() {
        *guard = table;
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
    bits
}

pub fn bits_to_modifiers(bits: u32) -> Modifiers {
    Modifiers {
        shift: (bits & GPUI_MOD_SHIFT) != 0,
        control: (bits & GPUI_MOD_CONTROL) != 0,
        alt: (bits & GPUI_MOD_ALT) != 0,
        platform: (bits & GPUI_MOD_PLATFORM) != 0,
        function: false,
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

pub fn invoke_event(callback_id: u64, view_id: u64, window_id: u64, event: &GpuiEvent) {
    if let Some(cb) = callbacks().event {
        cb(callback_id, view_id, window_id, event as *const GpuiEvent);
    }
}

pub fn dispatch_click(callback_id: u64, view_id: u64, window_id: u64, ev: &ClickEvent) {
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
    invoke_event(callback_id, view_id, window_id, &ffi_ev);
}

pub fn dispatch_mouse_down(callback_id: u64, view_id: u64, window_id: u64, ev: &MouseDownEvent) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_MOUSE_DOWN,
        x: f32::from(ev.position.x),
        y: f32::from(ev.position.y),
        button: mouse_button_to_u32(ev.button),
        click_count: ev.click_count as u32,
        modifiers: modifiers_to_bits(ev.modifiers),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev);
}

pub fn dispatch_mouse_up(callback_id: u64, view_id: u64, window_id: u64, ev: &MouseUpEvent) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_MOUSE_UP,
        x: f32::from(ev.position.x),
        y: f32::from(ev.position.y),
        button: mouse_button_to_u32(ev.button),
        click_count: ev.click_count as u32,
        modifiers: modifiers_to_bits(ev.modifiers),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev);
}

pub fn dispatch_hover(callback_id: u64, view_id: u64, window_id: u64, hovered: bool) {
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_HOVER,
        hovered: u8::from(hovered),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev);
}

pub fn dispatch_key_down(callback_id: u64, view_id: u64, window_id: u64, ev: &KeyDownEvent) {
    let key_cstr = CString::new(ev.keystroke.key.as_str()).ok();
    let char_cstr = ev
        .keystroke
        .key_char
        .as_deref()
        .and_then(|s| CString::new(s).ok());
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_KEY_DOWN,
        modifiers: modifiers_to_bits(ev.keystroke.modifiers),
        key: key_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        key_char: char_cstr.as_ref().map_or(ptr::null(), |s| s.as_ptr()),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev);
}

pub fn dispatch_scroll(callback_id: u64, view_id: u64, window_id: u64, ev: &ScrollEvent) {
    let (dx, dy) = match ev.delta {
        ScrollDelta::Pixels(p) => (f32::from(p.x), f32::from(p.y)),
        ScrollDelta::Lines(p) => (p.x * 20.0, p.y * 20.0),
    };
    let ffi_ev = GpuiEvent {
        kind: GPUI_EVENT_SCROLL,
        x: f32::from(ev.position.x),
        y: f32::from(ev.position.y),
        delta_x: dx,
        delta_y: dy,
        modifiers: modifiers_to_bits(ev.modifiers),
        ..Default::default()
    };
    invoke_event(callback_id, view_id, window_id, &ffi_ev);
}
