//! `gpui-ffi` — Panic-safe C-ABI bridge exposing GPUI 0.3 to Common Lisp (`cl-gpui`).
//!
//! Safety contracts for all `extern "C"` entrypoints are documented in `include/gpui_ffi.h`.
#![allow(clippy::missing_safety_doc, clippy::too_many_arguments)]

pub mod events;
pub mod node;
pub mod style;
pub mod view;

use std::cell::RefCell;
use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;

use async_channel::Sender;
use gpui::{
    AnyWindowHandle, AppContext, AsyncApp, Bounds, KeyDownEvent, Keystroke, MouseDownEvent,
    MouseUpEvent, PlatformInput, TaskExt, TitlebarOptions, WeakEntity, WindowBounds, WindowKind,
    WindowOptions, point, px, size,
};

use crate::events::{
    CallbackTable, GpuiDispatchCallback, GpuiEventCallback, GpuiReadyCallback, GpuiRenderCallback,
    GpuiViewDropCallback, GpuiWindowCloseCallback, bits_to_modifiers, callbacks, set_callbacks,
    u32_to_mouse_button,
};
use crate::node::GpuiNode;
use crate::style::{
    Align, Corners, Edges, FlexDir, GpuiLength, GpuiRgba, Inset, Justify, OverflowKind,
    PositionKind, ShadowKind, cursor_from_u32, font_weight_from_u16, text_align_from_u32,
};
use crate::view::LispView;

static VERSION_CSTR: &[u8] = concat!(env!("CARGO_PKG_VERSION"), "\0").as_bytes();

thread_local! {
    static LAST_ERROR: RefCell<Option<CString>> = const { RefCell::new(None) };
    static RUNTIME_REGISTRY: RefCell<RuntimeRegistry> = RefCell::new(RuntimeRegistry::default());
}

#[derive(Default)]
struct RuntimeRegistry {
    views: HashMap<u64, WeakEntity<LispView>>,
    windows: HashMap<u64, AnyWindowHandle>,
}

static COMMAND_TX: Mutex<Option<Sender<AppCommand>>> = Mutex::new(None);
static NEXT_WINDOW_ID: AtomicU64 = AtomicU64::new(1);

#[derive(Debug)]
struct OwnedWindowOptions {
    title: Option<String>,
    width: f32,
    height: f32,
    centered: bool,
    resizable: bool,
    show_titlebar: bool,
    focus: bool,
    is_dialog: bool,
}

enum AppCommand {
    OpenWindow {
        window_id: u64,
        view_id: u64,
        opts: OwnedWindowOptions,
    },
    CloseWindow {
        window_id: u64,
    },
    SetWindowTitle {
        window_id: u64,
        title: String,
    },
    FocusView {
        window_id: u64,
        view_id: u64,
    },
    NotifyView {
        view_id: u64,
    },
    RefreshAll,
    Dispatch {
        thunk_id: u64,
    },
    DispatchClick {
        window_id: u64,
        x: f32,
        y: f32,
        button: u32,
    },
    DispatchKey {
        window_id: u64,
        key: String,
        modifiers: u32,
    },
    Quit,
}

#[repr(C)]
pub struct GpuiWindowOptions {
    pub title: *const c_char,
    pub width: f32,
    pub height: f32,
    pub centered: bool,
    pub resizable: bool,
    pub show_titlebar: bool,
    pub focus: bool,
    pub is_dialog: bool,
}

fn set_last_error(msg: impl Into<String>) {
    let s = msg.into().replace('\0', " ");
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = CString::new(s).ok();
    });
}

fn clear_last_error() {
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = None;
    });
}

fn ffi_guard<T, F>(default: T, f: F) -> T
where
    F: FnOnce() -> T,
{
    clear_last_error();
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(val) => val,
        Err(payload) => {
            let msg = if let Some(s) = payload.downcast_ref::<&str>() {
                format!("Rust panic: {s}")
            } else if let Some(s) = payload.downcast_ref::<String>() {
                format!("Rust panic: {s}")
            } else {
                "Rust panic (non-string payload)".to_string()
            };
            set_last_error(msg);
            default
        }
    }
}

unsafe fn cstr_to_string(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .ok()
        .map(str::to_owned)
}

fn send_command(cmd: AppCommand) -> i32 {
    let tx = COMMAND_TX.lock().ok().and_then(|g| g.clone());
    match tx {
        Some(sender) => match sender.try_send(cmd) {
            Ok(()) => 0,
            Err(err) => {
                set_last_error(format!("Failed to enqueue command: {err}"));
                -1
            }
        },
        None => {
            set_last_error("GPUI application is not currently running");
            -1
        }
    }
}

fn draw_headless_windows(cx: &mut AsyncApp) {
    let handles: Vec<AnyWindowHandle> = RUNTIME_REGISTRY
        .with(|reg| reg.borrow().windows.values().copied().collect());
    for handle in handles {
        let _ = handle.update(cx, |_, window, cx| {
            window.draw(cx).clear(cx);
        });
    }
}

fn handle_command(cmd: AppCommand, cx: &mut AsyncApp, headless: bool) -> bool {
    match cmd {
        AppCommand::OpenWindow {
            window_id,
            view_id,
            opts,
        } => {
            cx.update(|app| {
                let sz = size(px(opts.width.max(1.0)), px(opts.height.max(1.0)));
                let bounds = if opts.centered {
                    Bounds::centered(None, sz, app)
                } else {
                    Bounds::new(point(px(100.0), px(100.0)), sz)
                };

                let titlebar = if opts.show_titlebar {
                    Some(TitlebarOptions {
                        title: opts.title.clone().map(Into::into),
                        ..Default::default()
                    })
                } else {
                    None
                };

                let win_opts = WindowOptions {
                    window_bounds: Some(WindowBounds::Windowed(bounds)),
                    titlebar,
                    focus: opts.focus,
                    is_resizable: opts.resizable,
                    kind: if opts.is_dialog {
                        WindowKind::Dialog
                    } else {
                        WindowKind::Normal
                    },
                    ..Default::default()
                };

                app.open_window(win_opts, move |window, cx| {
                    let entity = cx.new(|cx| LispView::new(view_id, window_id, window, cx));
                    let weak = entity.downgrade();
                    let handle = window.window_handle();
                    RUNTIME_REGISTRY.with(|reg| {
                        let mut reg = reg.borrow_mut();
                        reg.views.insert(view_id, weak);
                        reg.windows.insert(window_id, handle);
                    });
                    window.on_window_should_close(cx, move |_window, _cx| {
                        RUNTIME_REGISTRY.with(|reg| {
                            reg.borrow_mut().windows.remove(&window_id);
                        });
                        if let Some(cb) = callbacks().window_close {
                            cb(window_id);
                        }
                        true
                    });
                    entity
                })
                .detach_and_log_err(app);
            });
            false
        }
        AppCommand::CloseWindow { window_id } => {
            let handle = RUNTIME_REGISTRY.with(|reg| reg.borrow_mut().windows.remove(&window_id));
            if let Some(handle) = handle {
                let _ = handle.update(cx, |_, window, _| {
                    window.remove_window();
                });
                if let Some(cb) = callbacks().window_close {
                    cb(window_id);
                }
            }
            false
        }
        AppCommand::SetWindowTitle { window_id, title } => {
            let handle = RUNTIME_REGISTRY.with(|reg| reg.borrow().windows.get(&window_id).copied());
            if let Some(handle) = handle {
                let _ = handle.update(cx, |_, window, _| {
                    window.set_window_title(&title);
                });
            }
            false
        }
        AppCommand::FocusView { window_id, view_id } => {
            let (handle, weak) = RUNTIME_REGISTRY.with(|reg| {
                let reg = reg.borrow();
                (
                    reg.windows.get(&window_id).copied(),
                    reg.views.get(&view_id).cloned(),
                )
            });
            if let (Some(handle), Some(weak)) = (handle, weak) {
                let _ = handle.update(cx, |_, window, cx| {
                    if let Some(entity) = weak.upgrade() {
                        let fh = entity.read(cx).focus_handle.clone();
                        window.focus(&fh, cx);
                    }
                });
            }
            false
        }
        AppCommand::NotifyView { view_id } => {
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            if let Some(weak) = weak {
                if weak.update(cx, |_, cx| cx.notify()).is_err() {
                    RUNTIME_REGISTRY.with(|reg| {
                        reg.borrow_mut().views.remove(&view_id);
                    });
                } else if headless {
                    draw_headless_windows(cx);
                }
            }
            false
        }
        AppCommand::RefreshAll => {
            let all_views: Vec<(u64, WeakEntity<LispView>)> = RUNTIME_REGISTRY.with(|reg| {
                reg.borrow()
                    .views
                    .iter()
                    .map(|(k, v)| (*k, v.clone()))
                    .collect()
            });
            let mut dead = Vec::new();
            for (id, weak) in all_views {
                if weak.update(cx, |_, cx| cx.notify()).is_err() {
                    dead.push(id);
                }
            }
            if !dead.is_empty() {
                RUNTIME_REGISTRY.with(|reg| {
                    let mut reg = reg.borrow_mut();
                    for id in dead {
                        reg.views.remove(&id);
                    }
                });
            }
            if headless {
                draw_headless_windows(cx);
            }
            false
        }
        AppCommand::Dispatch { thunk_id } => {
            if let Some(cb) = callbacks().dispatch {
                cb(thunk_id);
            }
            false
        }
        AppCommand::DispatchClick {
            window_id,
            x,
            y,
            button,
        } => {
            let handle = RUNTIME_REGISTRY.with(|reg| reg.borrow().windows.get(&window_id).copied());
            if let Some(handle) = handle {
                let btn = u32_to_mouse_button(button);
                let pos = point(px(x), px(y));
                let _ = handle.update(cx, |_, window, cx| {
                    window.dispatch_event(
                        PlatformInput::MouseDown(MouseDownEvent {
                            button: btn,
                            position: pos,
                            modifiers: Default::default(),
                            click_count: 1,
                            first_mouse: false,
                        }),
                        cx,
                    );
                    window.dispatch_event(
                        PlatformInput::MouseUp(MouseUpEvent {
                            button: btn,
                            position: pos,
                            modifiers: Default::default(),
                            click_count: 1,
                        }),
                        cx,
                    );
                });
            }
            false
        }
        AppCommand::DispatchKey {
            window_id,
            key,
            modifiers,
        } => {
            let handle = RUNTIME_REGISTRY.with(|reg| reg.borrow().windows.get(&window_id).copied());
            if let Some(handle) = handle {
                let mods = bits_to_modifiers(modifiers);
                let key_char = if key.chars().count() == 1 {
                    Some(key.clone())
                } else {
                    None
                };
                let _ = handle.update(cx, |_, window, cx| {
                    window.dispatch_event(
                        PlatformInput::KeyDown(KeyDownEvent {
                            keystroke: Keystroke {
                                modifiers: mods,
                                key,
                                key_char,
                            },
                            is_held: false,
                            prefer_character_input: false,
                        }),
                        cx,
                    );
                });
            }
            false
        }
        AppCommand::Quit => {
            RUNTIME_REGISTRY.with(|reg| {
                let mut reg = reg.borrow_mut();
                reg.views.clear();
                reg.windows.clear();
            });
            cx.update(|app| app.quit());
            true
        }
    }
}

// ---------------------------------------------------------------------------
// Diagnostics & Lifecycle
// ---------------------------------------------------------------------------

#[unsafe(no_mangle)]
pub extern "C" fn gpui_version() -> *const c_char {
    VERSION_CSTR.as_ptr().cast::<c_char>()
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_last_error() -> *const c_char {
    LAST_ERROR.with(|slot| match slot.borrow().as_ref() {
        Some(cstr) => cstr.as_ptr(),
        None => std::ptr::null(),
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_set_callbacks(
    render_cb: Option<GpuiRenderCallback>,
    event_cb: Option<GpuiEventCallback>,
    dispatch_cb: Option<GpuiDispatchCallback>,
    view_drop_cb: Option<GpuiViewDropCallback>,
    window_close_cb: Option<GpuiWindowCloseCallback>,
) -> i32 {
    ffi_guard(-1, || {
        set_callbacks(CallbackTable {
            render: render_cb,
            event: event_cb,
            dispatch: dispatch_cb,
            view_drop: view_drop_cb,
            window_close: window_close_cb,
        });
        0
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_app_run(headless: bool, on_ready: Option<GpuiReadyCallback>) -> i32 {
    ffi_guard(-1, || {
        let (tx, rx) = async_channel::unbounded::<AppCommand>();
        if let Ok(mut guard) = COMMAND_TX.lock() {
            *guard = Some(tx);
        }

        let app = if headless {
            gpui_platform::headless()
        } else {
            gpui_platform::application()
        };

        app.run(move |cx| {
            cx.spawn(async move |cx: &mut AsyncApp| {
                while let Ok(cmd) = rx.recv().await {
                    if handle_command(cmd, cx, headless) {
                        break;
                    }
                }
            })
            .detach();

            if let Some(cb) = on_ready {
                cb();
            }

            if !headless {
                cx.activate(true);
            }
        });

        if let Ok(mut guard) = COMMAND_TX.lock() {
            *guard = None;
        }
        RUNTIME_REGISTRY.with(|reg| {
            let mut reg = reg.borrow_mut();
            reg.views.clear();
            reg.windows.clear();
        });
        0
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_app_quit() -> i32 {
    ffi_guard(-1, || send_command(AppCommand::Quit))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_open_window(opts: *const GpuiWindowOptions, view_id: u64) -> u64 {
    ffi_guard(0, || {
        let owned = if opts.is_null() {
            OwnedWindowOptions {
                title: Some("cl-gpui".to_string()),
                width: 800.0,
                height: 600.0,
                centered: true,
                resizable: true,
                show_titlebar: true,
                focus: true,
                is_dialog: false,
            }
        } else {
            let o = unsafe { &*opts };
            OwnedWindowOptions {
                title: unsafe { cstr_to_string(o.title) },
                width: o.width,
                height: o.height,
                centered: o.centered,
                resizable: o.resizable,
                show_titlebar: o.show_titlebar,
                focus: o.focus,
                is_dialog: o.is_dialog,
            }
        };

        let window_id = NEXT_WINDOW_ID.fetch_add(1, Ordering::Relaxed);
        if send_command(AppCommand::OpenWindow {
            window_id,
            view_id,
            opts: owned,
        }) == 0
        {
            window_id
        } else {
            0
        }
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_close(window_id: u64) -> i32 {
    ffi_guard(-1, || send_command(AppCommand::CloseWindow { window_id }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_window_set_title(window_id: u64, title: *const c_char) -> i32 {
    ffi_guard(-1, || {
        let title = unsafe { cstr_to_string(title) }.unwrap_or_default();
        send_command(AppCommand::SetWindowTitle { window_id, title })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_focus_view(window_id: u64, view_id: u64) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::FocusView { window_id, view_id })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_view_notify(view_id: u64) -> i32 {
    ffi_guard(-1, || send_command(AppCommand::NotifyView { view_id }))
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_refresh_all() -> i32 {
    ffi_guard(-1, || send_command(AppCommand::RefreshAll))
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_dispatch(thunk_id: u64) -> i32 {
    ffi_guard(-1, || send_command(AppCommand::Dispatch { thunk_id }))
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_dispatch_click(
    window_id: u64,
    x: f32,
    y: f32,
    button: u32,
) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::DispatchClick {
            window_id,
            x,
            y,
            button,
        })
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_window_dispatch_key(
    window_id: u64,
    key: *const c_char,
    modifiers: u32,
) -> i32 {
    ffi_guard(-1, || {
        let Some(key) = (unsafe { cstr_to_string(key) }) else {
            set_last_error("gpui_window_dispatch_key: key is null or invalid UTF-8");
            return -1;
        };
        send_command(AppCommand::DispatchKey {
            window_id,
            key,
            modifiers,
        })
    })
}

// ---------------------------------------------------------------------------
// Element Tree Builders
// ---------------------------------------------------------------------------

unsafe fn with_div<F: FnOnce(&mut node::DivNode)>(ptr: *mut GpuiNode, f: F) {
    if ptr.is_null() {
        return;
    }
    let node = unsafe { &mut *ptr };
    if let Some(d) = node.as_div_mut() {
        f(d);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_div(id_or_null: *const c_char) -> *mut GpuiNode {
    ffi_guard(std::ptr::null_mut(), || {
        let id = unsafe { cstr_to_string(id_or_null) };
        Box::into_raw(Box::new(GpuiNode::new_div(id)))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_text(utf8_text: *const c_char) -> *mut GpuiNode {
    ffi_guard(std::ptr::null_mut(), || {
        let text = unsafe { cstr_to_string(utf8_text) }.unwrap_or_default();
        Box::into_raw(Box::new(GpuiNode::new_text(text)))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_free(node: *mut GpuiNode) {
    ffi_guard((), || {
        if !node.is_null() {
            unsafe {
                drop(Box::from_raw(node));
            }
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_child(parent: *mut GpuiNode, child: *mut GpuiNode) {
    ffi_guard((), || {
        if parent.is_null() || child.is_null() {
            return;
        }
        let child_node = unsafe { *Box::from_raw(child) };
        unsafe {
            with_div(parent, |d| d.children.push(child_node));
        }
    });
}

// Layout & Flex

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex(node: *mut GpuiNode, enabled: bool) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.flex = enabled);
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_direction(node: *mut GpuiNode, dir: u32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| {
            d.style.flex = true;
            d.style.flex_dir = Some(FlexDir::from_u32(dir));
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_wrap(node: *mut GpuiNode, wrap: bool) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.flex_wrap = Some(wrap));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_grow(node: *mut GpuiNode, grow: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.flex_grow = Some(grow));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_shrink(node: *mut GpuiNode, shrink: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.flex_shrink = Some(shrink));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_1(node: *mut GpuiNode) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.flex_1 = true);
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_justify_content(node: *mut GpuiNode, justify: u32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.justify = Some(Justify::from_u32(justify)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_align_items(node: *mut GpuiNode, align: u32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.align_items = Some(Align::from_u32(align)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_align_self(node: *mut GpuiNode, align: u32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.align_self = Some(Align::from_u32(align)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_gap(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.gap = Some(px));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_gap_x(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.gap_x = Some(px));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_gap_y(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.gap_y = Some(px));
    });
}

// Sizing

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_width(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.width = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_height(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.height = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_min_width(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.min_width = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_max_width(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.max_width = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_min_height(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.min_height = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_max_height(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.max_height = Some(GpuiLength { tag, value }));
    });
}

// Spacing

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_padding(
    node: *mut GpuiNode,
    top: f32,
    right: f32,
    bottom: f32,
    left: f32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| {
            d.style.padding = Some(Edges {
                top,
                right,
                bottom,
                left,
            });
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_margin(
    node: *mut GpuiNode,
    top: f32,
    right: f32,
    bottom: f32,
    left: f32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| {
            d.style.margin = Some(Edges {
                top,
                right,
                bottom,
                left,
            });
        });
    });
}

// Positioning

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_position(node: *mut GpuiNode, pos: u32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.position = Some(PositionKind::from_u32(pos)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_inset(
    node: *mut GpuiNode,
    has_top: bool,
    top: f32,
    has_right: bool,
    right: f32,
    has_bottom: bool,
    bottom: f32,
    has_left: bool,
    left: f32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| {
            d.style.inset = Some(Inset {
                top: has_top.then_some(top),
                right: has_right.then_some(right),
                bottom: has_bottom.then_some(bottom),
                left: has_left.then_some(left),
            });
        });
    });
}

// Appearance

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_bg(node: *mut GpuiNode, r: f32, g: f32, b: f32, a: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.bg = Some(GpuiRgba { r, g, b, a }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_text_color(node: *mut GpuiNode, r: f32, g: f32, b: f32, a: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.text_color = Some(GpuiRgba { r, g, b, a }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_border_width(
    node: *mut GpuiNode,
    top: f32,
    right: f32,
    bottom: f32,
    left: f32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| {
            d.style.border_width = Some(Edges {
                top,
                right,
                bottom,
                left,
            });
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_border_color(
    node: *mut GpuiNode,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.border_color = Some(GpuiRgba { r, g, b, a }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_border_dashed(node: *mut GpuiNode, dashed: bool) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.border_dashed = dashed);
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_rounded(
    node: *mut GpuiNode,
    tl: f32,
    tr: f32,
    br: f32,
    bl: f32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.rounded = Some(Corners { tl, tr, br, bl }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_opacity(node: *mut GpuiNode, opacity: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.opacity = Some(opacity));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_shadow(node: *mut GpuiNode, shadow: u32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.shadow = Some(ShadowKind::from_u32(shadow)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_cursor(node: *mut GpuiNode, cursor: u32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.cursor = Some(cursor_from_u32(cursor)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_overflow(
    node: *mut GpuiNode,
    overflow_x: u32,
    overflow_y: u32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| {
            d.style.overflow_x = Some(OverflowKind::from_u32(overflow_x));
            d.style.overflow_y = Some(OverflowKind::from_u32(overflow_y));
        });
    });
}

// Typography

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_text_size(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.text_size = Some(px));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_font_weight(node: *mut GpuiNode, weight: u16) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.font_weight = Some(font_weight_from_u16(weight)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_font_family(node: *mut GpuiNode, family: *const c_char) {
    ffi_guard((), || unsafe {
        if let Some(fam) = cstr_to_string(family) {
            with_div(node, |d| d.style.font_family = Some(fam));
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_text_align(node: *mut GpuiNode, align: u32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.text_align = Some(text_align_from_u32(align)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_line_height(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.line_height = Some(px));
    });
}

// Interactive State Styles

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_hover_bg(node: *mut GpuiNode, r: f32, g: f32, b: f32, a: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.hover.bg = Some(GpuiRgba { r, g, b, a }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_hover_text_color(
    node: *mut GpuiNode,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| {
            d.style.hover.text_color = Some(GpuiRgba { r, g, b, a })
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_hover_border_color(
    node: *mut GpuiNode,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) {
    ffi_guard((), || unsafe {
        with_div(node, |d| {
            d.style.hover.border_color = Some(GpuiRgba { r, g, b, a })
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_active_bg(node: *mut GpuiNode, r: f32, g: f32, b: f32, a: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.active.bg = Some(GpuiRgba { r, g, b, a }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_active_opacity(node: *mut GpuiNode, opacity: f32) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.style.active.opacity = Some(opacity));
    });
}

// Event Handlers

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_click(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.events.on_click = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_mouse_down(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.events.on_mouse_down = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_mouse_up(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.events.on_mouse_up = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_hover(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.events.on_hover = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_key_down(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.events.on_key_down = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_scroll(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_div(node, |d| d.events.on_scroll = Some(callback_id));
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    #[test]
    fn version_is_valid_utf8() {
        let ptr = gpui_version();
        assert!(!ptr.is_null());
        let s = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap();
        assert!(!s.is_empty());
    }

    #[test]
    fn node_c_api_roundtrip_and_free() {
        unsafe {
            let root = gpui_node_div(c"root".as_ptr());
            assert!(!root.is_null());
            gpui_node_flex_direction(root, 1);
            gpui_node_gap(root, 12.0);
            gpui_node_bg(root, 0.2, 0.3, 0.4, 1.0);
            gpui_node_width(root, 1, 500.0);
            let child = gpui_node_text(c"hello".as_ptr());
            gpui_node_child(root, child);
            gpui_node_free(root);
        }
    }
}
