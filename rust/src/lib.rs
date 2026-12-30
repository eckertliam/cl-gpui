//! `gpui-ffi` — Panic-safe C-ABI bridge exposing GPUI 0.3 to Common Lisp (`cl-gpui`).
//!
//! Safety contracts for all `extern "C"` entrypoints are documented in `include/gpui_ffi.h`.
#![allow(clippy::missing_safety_doc, clippy::too_many_arguments)]

pub mod canvas;
pub mod events;
#[cfg(target_os = "macos")]
mod mac_headless;
pub mod node;
pub mod style;
pub mod text;
pub mod view;

use std::borrow::Cow;
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::PathBuf;
use std::ptr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, mpsc};
use std::time::Duration;

use async_channel::Sender;
use gpui::{
    Action, AnyWindowHandle, App, AppContext, AsyncApp, Bounds, ClipboardEntry, ClipboardItem,
    EntityInputHandler, Image, ImageFormat, KeyDownEvent, KeyUpEvent, Keystroke, Menu, MenuItem,
    MouseDownEvent, MouseMoveEvent, MouseUpEvent, PathPromptOptions, PlatformInput, PromptLevel,
    ScrollDelta, ScrollEvent, ScrollSource, SharedString, TaskExt, TitlebarOptions, TouchPhase,
    UniformListScrollHandle, WeakEntity, Window, WindowBounds, WindowKind, WindowOptions, point,
    px, size,
};

use crate::canvas::{CanvasCommand, PathOp};
use crate::events::{
    CallbackTable, GpuiDialogCallback, GpuiDispatchCallback, GpuiEventCallback,
    GpuiImeQueryCallback, GpuiListItemCallback, GpuiListRangeBeginCallback, GpuiReadyCallback,
    GpuiRenderCallback, GpuiTimerCallback, GpuiViewDropCallback, GpuiWindowCloseCallback,
    appearance_to_u32, bits_to_modifiers, callbacks, invoke_dialog_callback, set_callbacks,
    set_extra_callbacks, set_ime_query_callback, u32_to_mouse_button,
};
use crate::node::GpuiNode;
use crate::style::{
    Align, Corners, Edges, FlexDir, GpuiLength, GpuiRgba, Inset, Justify, LinearGradientSpec,
    OverflowKind, PositionKind, ShadowKind, cursor_from_u32, font_weight_from_u16,
    scroll_strategy_from_u32, text_align_from_u32,
};
use crate::text::{StyledRunSpec, shape_plain_line};
use crate::view::LispView;

/// Monotonically incremented whenever the C ABI changes incompatibly.
pub const GPUI_FFI_ABI_VERSION: u32 = 4;

static VERSION_CSTR: &[u8] = concat!(env!("CARGO_PKG_VERSION"), "\0").as_bytes();

/// Dynamic GPUI action carrying a Common Lisp callback/action ID for native menus.
#[derive(Clone, PartialEq, Action)]
#[action(namespace = cl_gpui, no_json)]
pub struct LispMenuAction {
    pub action_id: u64,
}

/// Opaque C-ABI builder handle for native application menus (`gpui::Menu`).
pub struct GpuiMenu {
    name: String,
    items: Vec<MenuItem>,
}

thread_local! {
    static LAST_ERROR: RefCell<Option<CString>> = const { RefCell::new(None) };
    static RUNTIME_REGISTRY: RefCell<RuntimeRegistry> = RefCell::new(RuntimeRegistry::default());
    /// Active `(*mut Window, *mut App)` scoped while GPUI invokes a Lisp callback.
    /// Allows synchronous queries (`measure_text`, `clipboard_read`, `window_bounds`, etc.)
    /// called from inside a Lisp render/event callback to execute directly without deadlock.
    static ACTIVE_CTX: Cell<Option<(*mut Window, *mut App)>> = const { Cell::new(None) };
    /// UI-thread `AsyncApp` handle active for the lifetime of `gpui_app_run`.
    /// Allows synchronous queries from UI-thread timers, `dispatch`, menus, and dialogs
    /// to execute directly instead of deadlocking on the command channel.
    static ACTIVE_ASYNC_APP: RefCell<Option<AsyncApp>> = const { RefCell::new(None) };
}

#[derive(Default)]
struct RuntimeRegistry {
    views: HashMap<u64, WeakEntity<LispView>>,
    windows: HashMap<u64, AnyWindowHandle>,
    window_root_views: HashMap<u64, u64>,
    list_scroll_handles: HashMap<String, UniformListScrollHandle>,
    view_lists: HashMap<u64, HashSet<String>>,
    active_timers: HashSet<u64>,
    pending_text_input: HashMap<u64, (bool, Option<u64>)>,
    pending_ime_bounds: HashMap<u64, Bounds<gpui::Pixels>>,
    pending_focus_cbs: HashMap<u64, (Option<u64>, Option<u64>)>,
    pending_window_observers: HashMap<u64, (Option<u64>, Option<u64>)>,
}

static COMMAND_TX: Mutex<Option<Sender<AppCommand>>> = Mutex::new(None);
static NEXT_WINDOW_ID: AtomicU64 = AtomicU64::new(1);

pub(crate) fn with_active_context<R>(
    window: &mut Window,
    cx: &mut App,
    f: impl FnOnce() -> R,
) -> R {
    struct Guard(Option<(*mut Window, *mut App)>);
    impl Drop for Guard {
        fn drop(&mut self) {
            ACTIVE_CTX.with(|c| c.set(self.0));
        }
    }
    let prev = ACTIVE_CTX.with(|c| c.replace(Some((window as *mut Window, cx as *mut App))));
    let _guard = Guard(prev);
    f()
}

pub(crate) fn register_view_entity(view_id: u64, weak: WeakEntity<LispView>) {
    RUNTIME_REGISTRY.with(|reg| {
        reg.borrow_mut().views.insert(view_id, weak);
    });
}

pub(crate) fn unregister_view_entity(view_id: u64) {
    RUNTIME_REGISTRY.with(|reg| {
        let mut reg = reg.borrow_mut();
        reg.views.remove(&view_id);
        reg.pending_text_input.remove(&view_id);
        reg.pending_ime_bounds.remove(&view_id);
        reg.pending_focus_cbs.remove(&view_id);
        if let Some(old_lists) = reg.view_lists.remove(&view_id) {
            evict_unused_list_handles(&mut reg, old_lists);
        }
    });
}

fn evict_unused_list_handles(reg: &mut RuntimeRegistry, candidates: HashSet<String>) {
    for list_id in candidates {
        let still_used = reg.view_lists.values().any(|set| set.contains(&list_id));
        if !still_used {
            reg.list_scroll_handles.remove(&list_id);
        }
    }
}

pub(crate) fn sync_view_lists(view_id: u64, next_lists: HashSet<String>) {
    RUNTIME_REGISTRY.with(|reg| {
        let mut reg = reg.borrow_mut();
        let removed: HashSet<String> = reg
            .view_lists
            .get(&view_id)
            .map(|prev| prev.difference(&next_lists).cloned().collect())
            .unwrap_or_default();
        if next_lists.is_empty() {
            reg.view_lists.remove(&view_id);
        } else {
            reg.view_lists.insert(view_id, next_lists);
        }
        if !removed.is_empty() {
            evict_unused_list_handles(&mut reg, removed);
        }
    });
}

pub(crate) fn register_list_scroll_handle(
    id: &str,
    make: impl FnOnce() -> UniformListScrollHandle,
) -> UniformListScrollHandle {
    RUNTIME_REGISTRY.with(|reg| {
        reg.borrow_mut()
            .list_scroll_handles
            .entry(id.to_owned())
            .or_insert_with(make)
            .clone()
    })
}

pub(crate) fn apply_pending_view_config(view_id: u64, view: &mut LispView) {
    RUNTIME_REGISTRY.with(|reg| {
        let mut reg = reg.borrow_mut();
        if let Some((enabled, cb_id)) = reg.pending_text_input.remove(&view_id) {
            view.text_input_enabled = enabled;
            view.ime_callback_id = cb_id;
        }
        if let Some(bounds) = reg.pending_ime_bounds.remove(&view_id) {
            view.ime_cursor_bounds = bounds;
        }
        if let Some((on_focus, on_blur)) = reg.pending_focus_cbs.remove(&view_id) {
            view.on_focus_cb = on_focus;
            view.on_blur_cb = on_blur;
        }
    });
}

fn apply_pending_window_observers(window_id: u64, view: &mut LispView) {
    RUNTIME_REGISTRY.with(|reg| {
        if let Some((on_app, on_bounds)) =
            reg.borrow_mut().pending_window_observers.remove(&window_id)
        {
            view.on_appearance_cb = on_app;
            view.on_window_bounds_cb = on_bounds;
        }
    });
}

#[cfg(any(target_os = "linux", target_os = "freebsd"))]
fn app_read_primary(app: &App) -> Option<ClipboardItem> {
    app.read_from_primary()
}

#[cfg(not(any(target_os = "linux", target_os = "freebsd")))]
fn app_read_primary(_app: &App) -> Option<ClipboardItem> {
    None
}

#[cfg(any(target_os = "linux", target_os = "freebsd"))]
fn app_write_primary(app: &App, item: ClipboardItem) {
    app.write_to_primary(item);
}

#[cfg(not(any(target_os = "linux", target_os = "freebsd")))]
fn app_write_primary(_app: &App, _item: ClipboardItem) {}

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
    SetWindowObservers {
        window_id: u64,
        on_appearance_cb: Option<u64>,
        on_bounds_cb: Option<u64>,
    },
    WindowToggleFullscreen {
        window_id: u64,
    },
    WindowMinimize {
        window_id: u64,
    },
    WindowZoom {
        window_id: u64,
    },
    OpenUrl {
        url: String,
    },
    AddFonts {
        bytes: Vec<u8>,
        reply: mpsc::Sender<Result<(), String>>,
    },
    SetMenus {
        menus: Vec<Menu>,
    },
    PromptOpenPaths {
        request_id: u64,
        files: bool,
        directories: bool,
        multiple: bool,
        prompt: Option<String>,
    },
    PromptSavePath {
        request_id: u64,
        directory: PathBuf,
        suggested_name: Option<String>,
    },
    WindowPrompt {
        window_id: u64,
        request_id: u64,
        level: u32,
        message: String,
        detail: Option<String>,
        buttons: Vec<String>,
    },
    FocusView {
        window_id: u64,
        view_id: u64,
    },
    ViewSetTextInput {
        view_id: u64,
        enabled: bool,
        callback_id: Option<u64>,
    },
    ViewSetImeBounds {
        view_id: u64,
        x: f32,
        y: f32,
        w: f32,
        h: f32,
    },
    ViewSetFocusCallbacks {
        view_id: u64,
        on_focus_cb: Option<u64>,
        on_blur_cb: Option<u64>,
    },
    NotifyView {
        view_id: u64,
    },
    RefreshAll,
    Dispatch {
        thunk_id: u64,
    },
    ListScrollTo {
        list_id: String,
        index: usize,
        strategy: u32,
    },
    TimerStart {
        timer_id: u64,
        delay_ms: u64,
        repeating: bool,
    },
    TimerCancel {
        timer_id: u64,
    },
    // Synchronous queries
    QueryWindowBounds {
        window_id: u64,
        reply: mpsc::Sender<Option<(f32, f32, f32, f32)>>,
    },
    QueryWindowAppearance {
        window_id: u64,
        reply: mpsc::Sender<Option<u32>>,
    },
    QueryWindowScaleFactor {
        window_id: u64,
        reply: mpsc::Sender<Option<f32>>,
    },
    QueryViewFocused {
        window_id: u64,
        view_id: u64,
        reply: mpsc::Sender<bool>,
    },
    QueryMeasureText {
        window_id: u64,
        text: String,
        font_family: String,
        font_size: f32,
        weight: u16,
        style: u32,
        reply: mpsc::Sender<Option<(f32, f32, f32)>>,
    },
    QueryTextXForIndex {
        window_id: u64,
        text: String,
        font_family: String,
        font_size: f32,
        weight: u16,
        style: u32,
        byte_index: usize,
        reply: mpsc::Sender<Option<f32>>,
    },
    QueryTextIndexForX {
        window_id: u64,
        text: String,
        font_family: String,
        font_size: f32,
        weight: u16,
        style: u32,
        x: f32,
        reply: mpsc::Sender<Option<usize>>,
    },
    ClipboardRead {
        primary: bool,
        reply: mpsc::Sender<Option<String>>,
    },
    ClipboardWrite {
        primary: bool,
        text: String,
    },
    ClipboardWriteWithMetadata {
        text: String,
        metadata: String,
    },
    ClipboardReadMetadata {
        reply: mpsc::Sender<Option<String>>,
    },
    ClipboardWriteImage {
        format: u32,
        bytes: Vec<u8>,
    },
    ClipboardReadImage {
        reply: mpsc::Sender<Option<(u32, Vec<u8>)>>,
    },
    // Headless testing & automation
    DispatchClick {
        window_id: u64,
        x: f32,
        y: f32,
        button: u32,
    },
    DispatchMouseMove {
        window_id: u64,
        x: f32,
        y: f32,
        button: Option<u32>,
        modifiers: u32,
    },
    DispatchScroll {
        window_id: u64,
        x: f32,
        y: f32,
        dx: f32,
        dy: f32,
        is_lines: bool,
        modifiers: u32,
    },
    DispatchKey {
        window_id: u64,
        key: String,
        modifiers: u32,
    },
    DispatchKeyUp {
        window_id: u64,
        key: String,
        modifiers: u32,
    },
    DispatchTextInput {
        window_id: u64,
        view_id: u64,
        text: String,
    },
    DispatchTextMark {
        window_id: u64,
        view_id: u64,
        text: String,
        range: Option<std::ops::Range<usize>>,
        selected_range: Option<std::ops::Range<usize>>,
    },
    ProbeImeQueries {
        window_id: u64,
        view_id: u64,
        reply: mpsc::Sender<Option<String>>,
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

fn lookup_window_handle(window_id: u64) -> Option<AnyWindowHandle> {
    RUNTIME_REGISTRY.with(|reg| {
        let reg = reg.borrow();
        if window_id == 0 {
            reg.windows.values().next().copied()
        } else {
            reg.windows.get(&window_id).copied()
        }
    })
}

fn prompt_level_from_u32(v: u32) -> PromptLevel {
    match v {
        1 => PromptLevel::Warning,
        2 => PromptLevel::Critical,
        _ => PromptLevel::Info,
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
                    let entity = cx.new(|cx| {
                        let mut view = LispView::new(view_id, window_id, window, cx);
                        apply_pending_view_config(view_id, &mut view);
                        apply_pending_window_observers(window_id, &mut view);
                        view
                    });
                    let weak = entity.downgrade();
                    let handle = window.window_handle();
                    RUNTIME_REGISTRY.with(|reg| {
                        let mut reg = reg.borrow_mut();
                        reg.views.insert(view_id, weak);
                        reg.windows.insert(window_id, handle);
                        reg.window_root_views.insert(window_id, view_id);
                    });
                    window.on_window_should_close(cx, move |_window, _cx| {
                        RUNTIME_REGISTRY.with(|reg| {
                            let mut reg = reg.borrow_mut();
                            reg.windows.remove(&window_id);
                            reg.window_root_views.remove(&window_id);
                            reg.pending_window_observers.remove(&window_id);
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
            let handle = RUNTIME_REGISTRY.with(|reg| {
                let mut reg = reg.borrow_mut();
                reg.window_root_views.remove(&window_id);
                reg.pending_window_observers.remove(&window_id);
                reg.windows.remove(&window_id)
            });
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
            if let Some(handle) = lookup_window_handle(window_id) {
                let _ = handle.update(cx, |_, window, _| {
                    window.set_window_title(&title);
                });
            }
            false
        }
        AppCommand::SetWindowObservers {
            window_id,
            on_appearance_cb,
            on_bounds_cb,
        } => {
            let root_weak = RUNTIME_REGISTRY.with(|reg| {
                let reg = reg.borrow();
                reg.window_root_views
                    .get(&window_id)
                    .and_then(|vid| reg.views.get(vid).cloned())
            });
            if let Some(weak) = root_weak {
                let _ = weak.update(cx, |view, _| {
                    view.on_appearance_cb = on_appearance_cb;
                    view.on_window_bounds_cb = on_bounds_cb;
                });
            } else {
                RUNTIME_REGISTRY.with(|reg| {
                    reg.borrow_mut()
                        .pending_window_observers
                        .insert(window_id, (on_appearance_cb, on_bounds_cb));
                });
            }
            false
        }
        AppCommand::WindowToggleFullscreen { window_id } => {
            if let Some(handle) = lookup_window_handle(window_id) {
                let _ = handle.update(cx, |_, window, _| {
                    window.toggle_fullscreen();
                });
            }
            false
        }
        AppCommand::WindowMinimize { window_id } => {
            if let Some(handle) = lookup_window_handle(window_id) {
                let _ = handle.update(cx, |_, window, _| {
                    window.minimize_window();
                });
            }
            false
        }
        AppCommand::WindowZoom { window_id } => {
            if let Some(handle) = lookup_window_handle(window_id) {
                let _ = handle.update(cx, |_, window, _| {
                    window.zoom_window();
                });
            }
            false
        }
        AppCommand::OpenUrl { url } => {
            cx.update(|app| app.open_url(&url));
            false
        }
        AppCommand::AddFonts { bytes, reply } => {
            let res = cx.update(|app| {
                app.text_system()
                    .add_fonts(vec![Cow::Owned(bytes)])
                    .map_err(|e| e.to_string())
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::SetMenus { menus } => {
            cx.update(|app| app.set_menus(menus));
            false
        }
        AppCommand::PromptOpenPaths {
            request_id,
            files,
            directories,
            multiple,
            prompt,
        } => {
            let rx = cx.update(|app| {
                app.prompt_for_paths(PathPromptOptions {
                    files,
                    directories,
                    multiple,
                    prompt: prompt.map(SharedString::from),
                })
            });
            cx.spawn(async move |_cx: &mut AsyncApp| match rx.await {
                Ok(Ok(Some(paths))) => {
                    let joined = paths
                        .into_iter()
                        .map(|p| p.to_string_lossy().into_owned())
                        .collect::<Vec<_>>()
                        .join("\n");
                    invoke_dialog_callback(request_id, 0, -1, Some(&joined));
                }
                Ok(Ok(None)) => {
                    invoke_dialog_callback(request_id, 1, -1, None);
                }
                Ok(Err(err)) => {
                    let msg = err.to_string();
                    invoke_dialog_callback(request_id, -1, -1, Some(&msg));
                }
                Err(_) => {
                    invoke_dialog_callback(request_id, 1, -1, None);
                }
            })
            .detach();
            false
        }
        AppCommand::PromptSavePath {
            request_id,
            directory,
            suggested_name,
        } => {
            let rx = cx
                .update(|app| app.prompt_for_new_path(&directory, suggested_name.as_deref()));
            cx.spawn(async move |_cx: &mut AsyncApp| match rx.await {
                Ok(Ok(Some(path))) => {
                    let s = path.to_string_lossy().into_owned();
                    invoke_dialog_callback(request_id, 0, -1, Some(&s));
                }
                Ok(Ok(None)) => {
                    invoke_dialog_callback(request_id, 1, -1, None);
                }
                Ok(Err(err)) => {
                    let msg = err.to_string();
                    invoke_dialog_callback(request_id, -1, -1, Some(&msg));
                }
                Err(_) => {
                    invoke_dialog_callback(request_id, 1, -1, None);
                }
            })
            .detach();
            false
        }
        AppCommand::WindowPrompt {
            window_id,
            request_id,
            level,
            message,
            detail,
            buttons,
        } => {
            if let Some(handle) = lookup_window_handle(window_id) {
                let rx = handle
                    .update(cx, |_, window, cx| {
                        let answers: Vec<&str> = if buttons.is_empty() {
                            vec!["OK"]
                        } else {
                            buttons.iter().map(String::as_str).collect()
                        };
                        window.prompt(
                            prompt_level_from_u32(level),
                            &message,
                            detail.as_deref(),
                            &answers,
                            cx,
                        )
                    })
                    .ok();
                if let Some(rx) = rx {
                    cx.spawn(async move |_cx: &mut AsyncApp| match rx.await {
                        Ok(choice) => invoke_dialog_callback(request_id, 0, choice as i64, None),
                        Err(_) => invoke_dialog_callback(request_id, 1, -1, None),
                    })
                    .detach();
                } else {
                    invoke_dialog_callback(request_id, -1, -1, Some("Window unavailable"));
                }
            } else {
                invoke_dialog_callback(request_id, -1, -1, Some("Window not found"));
            }
            false
        }
        AppCommand::FocusView { window_id, view_id } => {
            let handle = lookup_window_handle(window_id);
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            if let (Some(handle), Some(weak)) = (handle, weak) {
                let _ = handle.update(cx, |_, window, cx| {
                    if let Some(entity) = weak.upgrade() {
                        let fh = entity.read(cx).focus_handle.clone();
                        window.focus(&fh, cx);
                    }
                });
                if headless {
                    draw_headless_windows(cx);
                }
            }
            false
        }
        AppCommand::ViewSetTextInput {
            view_id,
            enabled,
            callback_id,
        } => {
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            if let Some(weak) = weak {
                let _ = weak.update(cx, |view, cx| {
                    view.text_input_enabled = enabled;
                    view.ime_callback_id = callback_id;
                    cx.notify();
                });
                if headless {
                    draw_headless_windows(cx);
                }
            } else {
                RUNTIME_REGISTRY.with(|reg| {
                    reg.borrow_mut()
                        .pending_text_input
                        .insert(view_id, (enabled, callback_id));
                });
            }
            false
        }
        AppCommand::ViewSetImeBounds {
            view_id,
            x,
            y,
            w,
            h,
        } => {
            let bounds = Bounds::new(point(px(x), px(y)), size(px(w), px(h)));
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            if let Some(weak) = weak {
                let _ = weak.update(cx, |view, _| {
                    view.ime_cursor_bounds = bounds;
                });
            } else {
                RUNTIME_REGISTRY.with(|reg| {
                    reg.borrow_mut().pending_ime_bounds.insert(view_id, bounds);
                });
            }
            false
        }
        AppCommand::ViewSetFocusCallbacks {
            view_id,
            on_focus_cb,
            on_blur_cb,
        } => {
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            if let Some(weak) = weak {
                let _ = weak.update(cx, |view, _| {
                    view.on_focus_cb = on_focus_cb;
                    view.on_blur_cb = on_blur_cb;
                });
            } else {
                RUNTIME_REGISTRY.with(|reg| {
                    reg.borrow_mut()
                        .pending_focus_cbs
                        .insert(view_id, (on_focus_cb, on_blur_cb));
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
        AppCommand::ListScrollTo {
            list_id,
            index,
            strategy,
        } => {
            let handle = RUNTIME_REGISTRY
                .with(|reg| reg.borrow().list_scroll_handles.get(&list_id).cloned());
            if let Some(handle) = handle {
                handle.scroll_to_item(index, scroll_strategy_from_u32(strategy));
                if headless {
                    draw_headless_windows(cx);
                }
            }
            false
        }
        AppCommand::TimerStart {
            timer_id,
            delay_ms,
            repeating,
        } => {
            RUNTIME_REGISTRY.with(|reg| {
                reg.borrow_mut().active_timers.insert(timer_id);
            });
            let duration = Duration::from_millis(delay_ms.max(1));
            cx.spawn(async move |cx: &mut AsyncApp| {
                loop {
                    cx.background_executor().timer(duration).await;
                    let still_active = RUNTIME_REGISTRY
                        .with(|reg| reg.borrow().active_timers.contains(&timer_id));
                    if !still_active {
                        break;
                    }
                    if !repeating {
                        RUNTIME_REGISTRY.with(|reg| {
                            reg.borrow_mut().active_timers.remove(&timer_id);
                        });
                    }
                    if let Some(cb) = callbacks().timer {
                        cb(timer_id);
                    }
                    if !repeating {
                        break;
                    }
                }
            })
            .detach();
            false
        }
        AppCommand::TimerCancel { timer_id } => {
            RUNTIME_REGISTRY.with(|reg| {
                reg.borrow_mut().active_timers.remove(&timer_id);
            });
            false
        }
        AppCommand::QueryWindowBounds { window_id, reply } => {
            let res = lookup_window_handle(window_id).and_then(|h| {
                h.update(cx, |_, window, _| {
                    let b = window.bounds();
                    (
                        f32::from(b.origin.x),
                        f32::from(b.origin.y),
                        f32::from(b.size.width),
                        f32::from(b.size.height),
                    )
                })
                .ok()
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::QueryWindowAppearance { window_id, reply } => {
            let res = lookup_window_handle(window_id).and_then(|h| {
                h.update(cx, |_, window, _| appearance_to_u32(window.appearance()))
                    .ok()
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::QueryWindowScaleFactor { window_id, reply } => {
            let res = lookup_window_handle(window_id)
                .and_then(|h| h.update(cx, |_, window, _| window.scale_factor()).ok());
            let _ = reply.send(res);
            false
        }
        AppCommand::QueryViewFocused {
            window_id,
            view_id,
            reply,
        } => {
            let handle = lookup_window_handle(window_id);
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            let focused = match (handle, weak) {
                (Some(handle), Some(weak)) => handle
                    .update(cx, |_, window, cx| {
                        weak.upgrade()
                            .map(|e| e.read(cx).focus_handle.is_focused(window))
                            .unwrap_or(false)
                    })
                    .unwrap_or(false),
                _ => false,
            };
            let _ = reply.send(focused);
            false
        }
        AppCommand::QueryMeasureText {
            window_id,
            text,
            font_family,
            font_size,
            weight,
            style,
            reply,
        } => {
            let res = lookup_window_handle(window_id).and_then(|h| {
                h.update(cx, |_, window, _| {
                    let shaped =
                        shape_plain_line(window, &text, &font_family, font_size, weight, style);
                    (
                        f32::from(shaped.width()),
                        f32::from(shaped.ascent),
                        f32::from(shaped.descent),
                    )
                })
                .ok()
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::QueryTextXForIndex {
            window_id,
            text,
            font_family,
            font_size,
            weight,
            style,
            byte_index,
            reply,
        } => {
            let res = lookup_window_handle(window_id).and_then(|h| {
                h.update(cx, |_, window, _| {
                    let shaped =
                        shape_plain_line(window, &text, &font_family, font_size, weight, style);
                    let idx = byte_index.min(text.len());
                    f32::from(shaped.x_for_index(idx))
                })
                .ok()
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::QueryTextIndexForX {
            window_id,
            text,
            font_family,
            font_size,
            weight,
            style,
            x,
            reply,
        } => {
            let res = lookup_window_handle(window_id).and_then(|h| {
                h.update(cx, |_, window, _| {
                    let shaped =
                        shape_plain_line(window, &text, &font_family, font_size, weight, style);
                    shaped.closest_index_for_x(px(x))
                })
                .ok()
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::ClipboardRead { primary, reply } => {
            let res = cx.update(|app| {
                let item = if primary {
                    app_read_primary(app)
                } else {
                    app.read_from_clipboard()
                };
                item.and_then(|i| i.text())
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::ClipboardWrite { primary, text } => {
            cx.update(|app| {
                let item = ClipboardItem::new_string(text);
                if primary {
                    app_write_primary(app, item);
                } else {
                    app.write_to_clipboard(item);
                }
            });
            false
        }
        AppCommand::ClipboardWriteWithMetadata { text, metadata } => {
            cx.update(|app| {
                app.write_to_clipboard(ClipboardItem::new_string_with_metadata(text, metadata));
            });
            false
        }
        AppCommand::ClipboardReadMetadata { reply } => {
            let res = cx.update(|app| {
                app.read_from_clipboard()
                    .and_then(|item| item.metadata().cloned())
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::ClipboardWriteImage { format, bytes } => {
            cx.update(|app| {
                let img = Image::from_bytes(image_format_from_u32(format), bytes);
                app.write_to_clipboard(ClipboardItem::new_image(&img));
            });
            false
        }
        AppCommand::ClipboardReadImage { reply } => {
            let res = cx.update(|app| {
                app.read_from_clipboard().and_then(|item| {
                    item.into_entries().find_map(|entry| match entry {
                        ClipboardEntry::Image(img) => {
                            Some((image_format_to_u32(img.format), img.bytes))
                        }
                        _ => None,
                    })
                })
            });
            let _ = reply.send(res);
            false
        }
        AppCommand::DispatchClick {
            window_id,
            x,
            y,
            button,
        } => {
            if let Some(handle) = lookup_window_handle(window_id) {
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
                if headless {
                    draw_headless_windows(cx);
                }
            }
            false
        }
        AppCommand::DispatchMouseMove {
            window_id,
            x,
            y,
            button,
            modifiers,
        } => {
            if let Some(handle) = lookup_window_handle(window_id) {
                let pos = point(px(x), px(y));
                let pressed_button = button.map(u32_to_mouse_button);
                let mods = bits_to_modifiers(modifiers);
                let _ = handle.update(cx, |_, window, cx| {
                    window.dispatch_event(
                        PlatformInput::MouseMove(MouseMoveEvent {
                            position: pos,
                            pressed_button,
                            modifiers: mods,
                        }),
                        cx,
                    );
                });
            }
            false
        }
        AppCommand::DispatchScroll {
            window_id,
            x,
            y,
            dx,
            dy,
            is_lines,
            modifiers,
        } => {
            if let Some(handle) = lookup_window_handle(window_id) {
                let delta = if is_lines {
                    ScrollDelta::Lines(point(dx, dy))
                } else {
                    ScrollDelta::Pixels(point(px(dx), px(dy)))
                };
                let _ = handle.update(cx, |_, window, cx| {
                    window.dispatch_event(
                        PlatformInput::Scroll(ScrollEvent {
                            position: point(px(x), px(y)),
                            delta,
                            modifiers: bits_to_modifiers(modifiers),
                            touch_phase: TouchPhase::Moved,
                            source: ScrollSource::default(),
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
            if let Some(handle) = lookup_window_handle(window_id) {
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
        AppCommand::DispatchKeyUp {
            window_id,
            key,
            modifiers,
        } => {
            if let Some(handle) = lookup_window_handle(window_id) {
                let mods = bits_to_modifiers(modifiers);
                let key_char = if key.chars().count() == 1 {
                    Some(key.clone())
                } else {
                    None
                };
                let _ = handle.update(cx, |_, window, cx| {
                    window.dispatch_event(
                        PlatformInput::KeyUp(KeyUpEvent {
                            keystroke: Keystroke {
                                modifiers: mods,
                                key,
                                key_char,
                            },
                        }),
                        cx,
                    );
                });
            }
            false
        }
        AppCommand::DispatchTextInput {
            window_id,
            view_id,
            text,
        } => {
            let handle = lookup_window_handle(window_id);
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            if let (Some(handle), Some(weak)) = (handle, weak) {
                let _ = handle.update(cx, |_, window, cx| {
                    if let Some(entity) = weak.upgrade() {
                        entity.update(cx, |view, cx| {
                            view.trigger_text_input(&text, window, cx);
                        });
                    }
                });
            }
            false
        }
        AppCommand::DispatchTextMark {
            window_id,
            view_id,
            text,
            range,
            selected_range,
        } => {
            let handle = lookup_window_handle(window_id);
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            if let (Some(handle), Some(weak)) = (handle, weak) {
                let _ = handle.update(cx, |_, window, cx| {
                    if let Some(entity) = weak.upgrade() {
                        entity.update(cx, |view, cx| {
                            view.trigger_text_mark(
                                &text,
                                range.clone(),
                                selected_range.clone(),
                                window,
                                cx,
                            );
                        });
                    }
                });
            }
            false
        }
        AppCommand::ProbeImeQueries {
            window_id,
            view_id,
            reply,
        } => {
            let handle = lookup_window_handle(window_id);
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            let summary = match (handle, weak) {
                (Some(handle), Some(weak)) => handle
                    .update(cx, |_, window, cx| {
                        weak.upgrade().map(|entity| {
                            entity.update(cx, |view, cx| {
                                let sel = view.selected_text_range(false, window, cx);
                                let marked = view.marked_text_range(window, cx);
                                let mut adj = None;
                                let txt = view.text_for_range(0..5, &mut adj, window, cx);
                                let elem_b =
                                    Bounds::new(point(px(0.0), px(0.0)), size(px(100.0), px(20.0)));
                                let b = view.bounds_for_range(0..2, elem_b, window, cx);
                                let ci = view.character_index_for_point(
                                    point(px(42.0), px(12.0)),
                                    window,
                                    cx,
                                );
                                format!(
                                    "sel={:?}|marked={:?}|txt={:?}|adj={:?}|bx={:?}|ci={:?}",
                                    sel.map(|s| (s.range.start, s.range.end, s.reversed)),
                                    marked.map(|r| (r.start, r.end)),
                                    txt,
                                    adj.map(|r| (r.start, r.end)),
                                    b.map(|r| (f32::from(r.origin.x), f32::from(r.origin.y))),
                                    ci
                                )
                            })
                        })
                    })
                    .ok()
                    .flatten(),
                _ => None,
            };
            let _ = reply.send(summary);
            false
        }
        AppCommand::Quit => {
            let window_handles: Vec<AnyWindowHandle> = RUNTIME_REGISTRY.with(|reg| {
                let mut reg = reg.borrow_mut();
                let handles = reg.windows.values().copied().collect();
                reg.views.clear();
                reg.windows.clear();
                reg.window_root_views.clear();
                reg.list_scroll_handles.clear();
                reg.view_lists.clear();
                reg.active_timers.clear();
                reg.pending_text_input.clear();
                reg.pending_ime_bounds.clear();
                reg.pending_focus_cbs.clear();
                reg.pending_window_observers.clear();
                handles
            });
            for handle in window_handles {
                let _ = handle.update(cx, |_, window, _| {
                    window.remove_window();
                });
            }
            cx.update(|app| app.quit());
            true
        }
    }
}

fn image_format_from_u32(v: u32) -> ImageFormat {
    match v {
        1 => ImageFormat::Jpeg,
        2 => ImageFormat::Webp,
        3 => ImageFormat::Gif,
        4 => ImageFormat::Svg,
        5 => ImageFormat::Bmp,
        6 => ImageFormat::Tiff,
        7 => ImageFormat::Ico,
        _ => ImageFormat::Png,
    }
}

fn image_format_to_u32(fmt: ImageFormat) -> u32 {
    match fmt {
        ImageFormat::Png => 0,
        ImageFormat::Jpeg => 1,
        ImageFormat::Webp => 2,
        ImageFormat::Gif => 3,
        ImageFormat::Svg => 4,
        ImageFormat::Bmp => 5,
        ImageFormat::Tiff => 6,
        ImageFormat::Ico => 7,
        _ => 0,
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
pub extern "C" fn gpui_abi_version() -> u32 {
    GPUI_FFI_ABI_VERSION
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_last_error() -> *const c_char {
    LAST_ERROR.with(|slot| match slot.borrow().as_ref() {
        Some(cstr) => cstr.as_ptr(),
        None => ptr::null(),
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_alloc_string(s: *const c_char) -> *mut c_char {
    ffi_guard(ptr::null_mut(), || {
        let Some(rust_str) = (unsafe { cstr_to_string(s) }) else {
            return ptr::null_mut();
        };
        match CString::new(rust_str) {
            Ok(cstr) => cstr.into_raw(),
            Err(_) => ptr::null_mut(),
        }
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_string_free(s: *mut c_char) {
    ffi_guard((), || {
        if !s.is_null() {
            unsafe {
                drop(CString::from_raw(s));
            }
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_bytes_free(data: *mut u8, len: usize) {
    ffi_guard((), || {
        if !data.is_null() && len > 0 {
            unsafe {
                let slice = ptr::slice_from_raw_parts_mut(data, len);
                drop(Box::from_raw(slice));
            }
        }
    });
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
        let existing = callbacks();
        set_callbacks(CallbackTable {
            render: render_cb,
            event: event_cb,
            dispatch: dispatch_cb,
            view_drop: view_drop_cb,
            window_close: window_close_cb,
            list_item: existing.list_item,
            list_range_begin: existing.list_range_begin,
            timer: existing.timer,
            dialog: existing.dialog,
            ime_query: existing.ime_query,
        });
        0
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_set_extra_callbacks(
    list_item_cb: Option<GpuiListItemCallback>,
    list_range_begin_cb: Option<GpuiListRangeBeginCallback>,
    timer_cb: Option<GpuiTimerCallback>,
    dialog_cb: Option<GpuiDialogCallback>,
) -> i32 {
    ffi_guard(-1, || {
        set_extra_callbacks(list_item_cb, list_range_begin_cb, timer_cb, dialog_cb);
        0
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_set_ime_query_callback(ime_query_cb: Option<GpuiImeQueryCallback>) -> i32 {
    ffi_guard(-1, || {
        set_ime_query_callback(ime_query_cb);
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
            #[cfg(target_os = "macos")]
            {
                crate::mac_headless::headless_application()
            }
            #[cfg(not(target_os = "macos"))]
            {
                gpui_platform::headless()
            }
        } else {
            gpui_platform::application()
        };

        app.run(move |cx| {
            ACTIVE_ASYNC_APP.with(|cell| {
                *cell.borrow_mut() = Some(cx.to_async());
            });

            cx.on_action(|action: &LispMenuAction, _cx| {
                if let Some(cb) = callbacks().dispatch {
                    cb(action.action_id);
                }
            });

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
        ACTIVE_ASYNC_APP.with(|cell| {
            *cell.borrow_mut() = None;
        });
        RUNTIME_REGISTRY.with(|reg| {
            let mut reg = reg.borrow_mut();
            reg.views.clear();
            reg.windows.clear();
            reg.window_root_views.clear();
            reg.list_scroll_handles.clear();
            reg.view_lists.clear();
            reg.active_timers.clear();
            reg.pending_text_input.clear();
            reg.pending_ime_bounds.clear();
            reg.pending_focus_cbs.clear();
            reg.pending_window_observers.clear();
        });
        0
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_app_quit() -> i32 {
    ffi_guard(-1, || send_command(AppCommand::Quit))
}

// ---------------------------------------------------------------------------
// Fonts, Menus & Dialogs
// ---------------------------------------------------------------------------

fn register_font_bytes(bytes: Vec<u8>) -> i32 {
    if let Some((_, app_ptr)) = ACTIVE_CTX.with(|c| c.get()) {
        let app = unsafe { &*app_ptr };
        return match app.text_system().add_fonts(vec![Cow::Owned(bytes)]) {
            Ok(()) => 0,
            Err(e) => {
                set_last_error(format!("add_fonts failed: {e}"));
                -1
            }
        };
    }
    let (reply, rx) = mpsc::channel();
    if send_command(AppCommand::AddFonts { bytes, reply }) != 0 {
        return -1;
    }
    match rx.recv_timeout(Duration::from_secs(5)) {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => {
            set_last_error(e);
            -1
        }
        Err(_) => {
            set_last_error("Timed out waiting for font registration");
            -1
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_add_font_bytes(data: *const u8, len: usize) -> i32 {
    ffi_guard(-1, || {
        if data.is_null() || len == 0 {
            set_last_error("gpui_add_font_bytes: empty font buffer");
            return -1;
        }
        let slice = unsafe { std::slice::from_raw_parts(data, len) };
        register_font_bytes(slice.to_vec())
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_load_font_file(path: *const c_char) -> i32 {
    ffi_guard(-1, || {
        let Some(path_str) = (unsafe { cstr_to_string(path) }) else {
            set_last_error("gpui_load_font_file: null or invalid UTF-8 path");
            return -1;
        };
        match std::fs::read(&path_str) {
            Ok(bytes) => register_font_bytes(bytes),
            Err(e) => {
                set_last_error(format!("Failed to read font file {path_str}: {e}"));
                -1
            }
        }
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_menu_new(name: *const c_char) -> *mut GpuiMenu {
    ffi_guard(ptr::null_mut(), || {
        let name = unsafe { cstr_to_string(name) }.unwrap_or_default();
        Box::into_raw(Box::new(GpuiMenu {
            name,
            items: Vec::new(),
        }))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_menu_add_action(
    menu: *mut GpuiMenu,
    name: *const c_char,
    action_id: u64,
    checked: bool,
    disabled: bool,
) {
    ffi_guard((), || {
        if menu.is_null() {
            return;
        }
        let m = unsafe { &mut *menu };
        let label = unsafe { cstr_to_string(name) }.unwrap_or_default();
        m.items.push(MenuItem::Action {
            name: SharedString::from(label),
            action: Box::new(LispMenuAction { action_id }),
            os_action: None,
            checked,
            disabled,
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_menu_add_separator(menu: *mut GpuiMenu) {
    ffi_guard((), || {
        if menu.is_null() {
            return;
        }
        let m = unsafe { &mut *menu };
        m.items.push(MenuItem::Separator);
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_menu_add_submenu(parent: *mut GpuiMenu, submenu: *mut GpuiMenu) {
    ffi_guard((), || {
        if parent.is_null() || submenu.is_null() {
            return;
        }
        let sub = unsafe { Box::from_raw(submenu) };
        let p = unsafe { &mut *parent };
        p.items.push(MenuItem::Submenu(Menu {
            name: SharedString::from(sub.name),
            items: sub.items,
            disabled: false,
        }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_menu_free(menu: *mut GpuiMenu) {
    ffi_guard((), || {
        if !menu.is_null() {
            unsafe {
                drop(Box::from_raw(menu));
            }
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_app_set_menus(menus: *const *mut GpuiMenu, count: usize) -> i32 {
    ffi_guard(-1, || {
        let mut owned = Vec::with_capacity(count);
        if !menus.is_null() {
            let slice = unsafe { std::slice::from_raw_parts(menus, count) };
            for &ptr in slice {
                if !ptr.is_null() {
                    let m = unsafe { Box::from_raw(ptr) };
                    owned.push(Menu {
                        name: SharedString::from(m.name),
                        items: m.items,
                        disabled: false,
                    });
                }
            }
        }
        send_command(AppCommand::SetMenus { menus: owned })
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_prompt_open_paths(
    request_id: u64,
    files: bool,
    directories: bool,
    multiple: bool,
    prompt: *const c_char,
) -> i32 {
    ffi_guard(-1, || {
        let prompt = unsafe { cstr_to_string(prompt) };
        send_command(AppCommand::PromptOpenPaths {
            request_id,
            files,
            directories,
            multiple,
            prompt,
        })
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_prompt_save_path(
    request_id: u64,
    directory: *const c_char,
    suggested_name: *const c_char,
) -> i32 {
    ffi_guard(-1, || {
        let dir = unsafe { cstr_to_string(directory) }
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from("."));
        let suggested_name = unsafe { cstr_to_string(suggested_name) };
        send_command(AppCommand::PromptSavePath {
            request_id,
            directory: dir,
            suggested_name,
        })
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_window_prompt(
    window_id: u64,
    request_id: u64,
    level: u32,
    message: *const c_char,
    detail: *const c_char,
    buttons_newline_sep: *const c_char,
) -> i32 {
    ffi_guard(-1, || {
        let message = unsafe { cstr_to_string(message) }.unwrap_or_default();
        let detail = unsafe { cstr_to_string(detail) };
        let buttons = unsafe { cstr_to_string(buttons_newline_sep) }
            .map(|s| {
                s.split('\n')
                    .filter(|b| !b.is_empty())
                    .map(str::to_owned)
                    .collect()
            })
            .unwrap_or_default();
        send_command(AppCommand::WindowPrompt {
            window_id,
            request_id,
            level,
            message,
            detail,
            buttons,
        })
    })
}

// ---------------------------------------------------------------------------
// Windows, Views, Focus, Lists & Timers
// ---------------------------------------------------------------------------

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
pub extern "C" fn gpui_window_set_observers(
    window_id: u64,
    on_appearance_cb: u64,
    on_bounds_cb: u64,
) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::SetWindowObservers {
            window_id,
            on_appearance_cb: (on_appearance_cb != 0).then_some(on_appearance_cb),
            on_bounds_cb: (on_bounds_cb != 0).then_some(on_bounds_cb),
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_toggle_fullscreen(window_id: u64) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::WindowToggleFullscreen { window_id })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_minimize(window_id: u64) -> i32 {
    ffi_guard(-1, || send_command(AppCommand::WindowMinimize { window_id }))
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_zoom(window_id: u64) -> i32 {
    ffi_guard(-1, || send_command(AppCommand::WindowZoom { window_id }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_open_url(url: *const c_char) -> i32 {
    ffi_guard(-1, || {
        let Some(url) = (unsafe { cstr_to_string(url) }) else {
            set_last_error("gpui_open_url: url is null or invalid UTF-8");
            return -1;
        };
        send_command(AppCommand::OpenUrl { url })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_focus_view(window_id: u64, view_id: u64) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::FocusView { window_id, view_id })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_view_set_text_input(
    view_id: u64,
    enabled: bool,
    callback_id: u64,
) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::ViewSetTextInput {
            view_id,
            enabled,
            callback_id: (callback_id != 0).then_some(callback_id),
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_view_set_ime_bounds(
    view_id: u64,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::ViewSetImeBounds {
            view_id,
            x,
            y,
            w,
            h,
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_view_set_focus_callbacks(
    view_id: u64,
    on_focus_cb: u64,
    on_blur_cb: u64,
) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::ViewSetFocusCallbacks {
            view_id,
            on_focus_cb: (on_focus_cb != 0).then_some(on_focus_cb),
            on_blur_cb: (on_blur_cb != 0).then_some(on_blur_cb),
        })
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
pub unsafe extern "C" fn gpui_list_scroll_to(
    list_id: *const c_char,
    index: usize,
    strategy: u32,
) -> i32 {
    ffi_guard(-1, || {
        let Some(list_id) = (unsafe { cstr_to_string(list_id) }) else {
            return -1;
        };
        send_command(AppCommand::ListScrollTo {
            list_id,
            index,
            strategy,
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_timer_start(timer_id: u64, delay_ms: u64, repeating: bool) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::TimerStart {
            timer_id,
            delay_ms,
            repeating,
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_timer_cancel(timer_id: u64) -> i32 {
    ffi_guard(-1, || send_command(AppCommand::TimerCancel { timer_id }))
}

// ---------------------------------------------------------------------------
// Synchronous Queries (UI-thread direct via ACTIVE_CTX / ACTIVE_ASYNC_APP, or off-thread oneshot)
// ---------------------------------------------------------------------------

/// Execute `f` directly against a window when called on the UI thread.
/// Returns `Some(Ok(val))` on success, `Some(Err(()))` if on the UI thread with no
/// matching window (preventing a self-deadlock on the command channel), or `None`
/// if called from a background thread.
fn query_ui_window<R>(window_id: u64, f: impl FnOnce(&Window, &App) -> R) -> Option<Result<R, ()>> {
    if let Some((win_ptr, app_ptr)) = ACTIVE_CTX.with(|c| c.get()) {
        let win = unsafe { &*win_ptr };
        let app = unsafe { &*app_ptr };
        return Some(Ok(f(win, app)));
    }
    let mut async_app = ACTIVE_ASYNC_APP.with(|cell| cell.borrow().clone())?;
    let Some(handle) = lookup_window_handle(window_id) else {
        return Some(Err(()));
    };
    Some(
        handle
            .update(&mut async_app, |_, window, cx| f(window, cx))
            .map_err(|_| ()),
    )
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_window_bounds(
    window_id: u64,
    out_x: *mut f32,
    out_y: *mut f32,
    out_w: *mut f32,
    out_h: *mut f32,
) -> i32 {
    ffi_guard(-1, || {
        let bounds = match query_ui_window(window_id, |win, _| {
            let b = win.bounds();
            (
                f32::from(b.origin.x),
                f32::from(b.origin.y),
                f32::from(b.size.width),
                f32::from(b.size.height),
            )
        }) {
            Some(res) => res.ok(),
            None => {
                let (reply, rx) = mpsc::channel();
                if send_command(AppCommand::QueryWindowBounds { window_id, reply }) != 0 {
                    return -1;
                }
                rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
            }
        };

        let Some((x, y, w, h)) = bounds else {
            return -1;
        };
        unsafe {
            if !out_x.is_null() {
                *out_x = x;
            }
            if !out_y.is_null() {
                *out_y = y;
            }
            if !out_w.is_null() {
                *out_w = w;
            }
            if !out_h.is_null() {
                *out_h = h;
            }
        }
        0
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_appearance(window_id: u64) -> i32 {
    ffi_guard(-1, || {
        if let Some(res) = query_ui_window(window_id, |win, _| appearance_to_u32(win.appearance()))
        {
            return res.map(|v| v as i32).unwrap_or(-1);
        }
        let (reply, rx) = mpsc::channel();
        if send_command(AppCommand::QueryWindowAppearance { window_id, reply }) != 0 {
            return -1;
        }
        rx.recv_timeout(Duration::from_secs(2))
            .ok()
            .flatten()
            .map(|v| v as i32)
            .unwrap_or(-1)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_scale_factor(window_id: u64) -> f32 {
    ffi_guard(1.0, || {
        if let Some(res) = query_ui_window(window_id, |win, _| win.scale_factor()) {
            return res.unwrap_or(1.0);
        }
        let (reply, rx) = mpsc::channel();
        if send_command(AppCommand::QueryWindowScaleFactor { window_id, reply }) != 0 {
            return 1.0;
        }
        rx.recv_timeout(Duration::from_secs(2))
            .ok()
            .flatten()
            .unwrap_or(1.0)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_view_is_focused(window_id: u64, view_id: u64) -> i32 {
    ffi_guard(0, || {
        if let Some(res) = query_ui_window(window_id, |win, app| {
            let weak = RUNTIME_REGISTRY.with(|reg| reg.borrow().views.get(&view_id).cloned());
            weak.and_then(|w| w.upgrade())
                .map(|e| e.read(app).focus_handle.is_focused(win))
                .unwrap_or(false)
        }) {
            return i32::from(res.unwrap_or(false));
        }
        let (reply, rx) = mpsc::channel();
        if send_command(AppCommand::QueryViewFocused {
            window_id,
            view_id,
            reply,
        }) != 0
        {
            return 0;
        }
        i32::from(rx.recv_timeout(Duration::from_secs(2)).unwrap_or(false))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_measure_text(
    window_id: u64,
    text: *const c_char,
    font_family: *const c_char,
    font_size: f32,
    weight: u16,
    style: u32,
    out_width: *mut f32,
    out_ascent: *mut f32,
    out_descent: *mut f32,
) -> i32 {
    ffi_guard(-1, || {
        let text = unsafe { cstr_to_string(text) }.unwrap_or_default();
        let font_family = unsafe { cstr_to_string(font_family) }.unwrap_or_default();
        let metrics = match query_ui_window(window_id, |win, _| {
            let shaped = shape_plain_line(win, &text, &font_family, font_size, weight, style);
            (
                f32::from(shaped.width()),
                f32::from(shaped.ascent),
                f32::from(shaped.descent),
            )
        }) {
            Some(res) => res.ok(),
            None => {
                let (reply, rx) = mpsc::channel();
                if send_command(AppCommand::QueryMeasureText {
                    window_id,
                    text,
                    font_family,
                    font_size,
                    weight,
                    style,
                    reply,
                }) != 0
                {
                    return -1;
                }
                rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
            }
        };

        let Some((w, asc, desc)) = metrics else {
            return -1;
        };
        unsafe {
            if !out_width.is_null() {
                *out_width = w;
            }
            if !out_ascent.is_null() {
                *out_ascent = asc;
            }
            if !out_descent.is_null() {
                *out_descent = desc;
            }
        }
        0
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_text_x_for_index(
    window_id: u64,
    text: *const c_char,
    font_family: *const c_char,
    font_size: f32,
    weight: u16,
    style: u32,
    byte_index: usize,
    out_x: *mut f32,
) -> i32 {
    ffi_guard(-1, || {
        let text = unsafe { cstr_to_string(text) }.unwrap_or_default();
        let font_family = unsafe { cstr_to_string(font_family) }.unwrap_or_default();
        let x = match query_ui_window(window_id, |win, _| {
            let shaped = shape_plain_line(win, &text, &font_family, font_size, weight, style);
            f32::from(shaped.x_for_index(byte_index.min(text.len())))
        }) {
            Some(res) => res.ok(),
            None => {
                let (reply, rx) = mpsc::channel();
                if send_command(AppCommand::QueryTextXForIndex {
                    window_id,
                    text,
                    font_family,
                    font_size,
                    weight,
                    style,
                    byte_index,
                    reply,
                }) != 0
                {
                    return -1;
                }
                rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
            }
        };

        let Some(x) = x else {
            return -1;
        };
        unsafe {
            if !out_x.is_null() {
                *out_x = x;
            }
        }
        0
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_text_index_for_x(
    window_id: u64,
    text: *const c_char,
    font_family: *const c_char,
    font_size: f32,
    weight: u16,
    style: u32,
    x: f32,
    out_byte_index: *mut usize,
) -> i32 {
    ffi_guard(-1, || {
        let text = unsafe { cstr_to_string(text) }.unwrap_or_default();
        let font_family = unsafe { cstr_to_string(font_family) }.unwrap_or_default();
        let idx = match query_ui_window(window_id, |win, _| {
            let shaped = shape_plain_line(win, &text, &font_family, font_size, weight, style);
            shaped.closest_index_for_x(px(x))
        }) {
            Some(res) => res.ok(),
            None => {
                let (reply, rx) = mpsc::channel();
                if send_command(AppCommand::QueryTextIndexForX {
                    window_id,
                    text,
                    font_family,
                    font_size,
                    weight,
                    style,
                    x,
                    reply,
                }) != 0
                {
                    return -1;
                }
                rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
            }
        };

        let Some(idx) = idx else {
            return -1;
        };
        unsafe {
            if !out_byte_index.is_null() {
                *out_byte_index = idx;
            }
        }
        0
    })
}

fn clipboard_read_impl(primary: bool) -> *mut c_char {
    let text = if let Some((_, app_ptr)) = ACTIVE_CTX.with(|c| c.get()) {
        let app = unsafe { &*app_ptr };
        let item = if primary {
            app_read_primary(app)
        } else {
            app.read_from_clipboard()
        };
        item.and_then(|i| i.text())
    } else {
        let (reply, rx) = mpsc::channel();
        if send_command(AppCommand::ClipboardRead { primary, reply }) != 0 {
            return ptr::null_mut();
        }
        rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
    };

    match text.and_then(|s| CString::new(s).ok()) {
        Some(cstr) => cstr.into_raw(),
        None => ptr::null_mut(),
    }
}

fn clipboard_write_impl(primary: bool, text: String) -> i32 {
    if let Some((_, app_ptr)) = ACTIVE_CTX.with(|c| c.get()) {
        let app = unsafe { &*app_ptr };
        let item = ClipboardItem::new_string(text);
        if primary {
            app_write_primary(app, item);
        } else {
            app.write_to_clipboard(item);
        }
        return 0;
    }
    send_command(AppCommand::ClipboardWrite { primary, text })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_clipboard_read() -> *mut c_char {
    ffi_guard(ptr::null_mut(), || clipboard_read_impl(false))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_clipboard_write(text: *const c_char) -> i32 {
    ffi_guard(-1, || {
        let text = unsafe { cstr_to_string(text) }.unwrap_or_default();
        clipboard_write_impl(false, text)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_primary_read() -> *mut c_char {
    ffi_guard(ptr::null_mut(), || clipboard_read_impl(true))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_primary_write(text: *const c_char) -> i32 {
    ffi_guard(-1, || {
        let text = unsafe { cstr_to_string(text) }.unwrap_or_default();
        clipboard_write_impl(true, text)
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_clipboard_write_with_metadata(
    text: *const c_char,
    metadata: *const c_char,
) -> i32 {
    ffi_guard(-1, || {
        let text = unsafe { cstr_to_string(text) }.unwrap_or_default();
        let metadata = unsafe { cstr_to_string(metadata) }.unwrap_or_default();
        if let Some((_, app_ptr)) = ACTIVE_CTX.with(|c| c.get()) {
            let app = unsafe { &*app_ptr };
            app.write_to_clipboard(ClipboardItem::new_string_with_metadata(text, metadata));
            return 0;
        }
        send_command(AppCommand::ClipboardWriteWithMetadata { text, metadata })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_clipboard_read_metadata() -> *mut c_char {
    ffi_guard(ptr::null_mut(), || {
        let meta = if let Some((_, app_ptr)) = ACTIVE_CTX.with(|c| c.get()) {
            let app = unsafe { &*app_ptr };
            app.read_from_clipboard()
                .and_then(|item| item.metadata().cloned())
        } else {
            let (reply, rx) = mpsc::channel();
            if send_command(AppCommand::ClipboardReadMetadata { reply }) != 0 {
                return ptr::null_mut();
            }
            rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
        };
        match meta.and_then(|s| CString::new(s).ok()) {
            Some(cstr) => cstr.into_raw(),
            None => ptr::null_mut(),
        }
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_clipboard_write_image(
    format: u32,
    data: *const u8,
    len: usize,
) -> i32 {
    ffi_guard(-1, || {
        if data.is_null() || len == 0 {
            set_last_error("gpui_clipboard_write_image: empty image buffer");
            return -1;
        }
        let bytes = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
        if let Some((_, app_ptr)) = ACTIVE_CTX.with(|c| c.get()) {
            let app = unsafe { &*app_ptr };
            let img = Image::from_bytes(image_format_from_u32(format), bytes);
            app.write_to_clipboard(ClipboardItem::new_image(&img));
            return 0;
        }
        send_command(AppCommand::ClipboardWriteImage { format, bytes })
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_clipboard_read_image(
    out_format: *mut u32,
    out_len: *mut usize,
) -> *mut u8 {
    ffi_guard(ptr::null_mut(), || {
        if !out_len.is_null() {
            unsafe {
                *out_len = 0;
            }
        }
        let result = if let Some((_, app_ptr)) = ACTIVE_CTX.with(|c| c.get()) {
            let app = unsafe { &*app_ptr };
            app.read_from_clipboard().and_then(|item| {
                item.into_entries().find_map(|entry| match entry {
                    ClipboardEntry::Image(img) => Some((image_format_to_u32(img.format), img.bytes)),
                    _ => None,
                })
            })
        } else {
            let (reply, rx) = mpsc::channel();
            if send_command(AppCommand::ClipboardReadImage { reply }) != 0 {
                return ptr::null_mut();
            }
            rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
        };
        let Some((fmt, bytes)) = result else {
            return ptr::null_mut();
        };
        if bytes.is_empty() {
            return ptr::null_mut();
        }
        let boxed: Box<[u8]> = bytes.into_boxed_slice();
        let len = boxed.len();
        let raw = Box::into_raw(boxed) as *mut u8;
        if !out_format.is_null() {
            unsafe {
                *out_format = fmt;
            }
        }
        if !out_len.is_null() {
            unsafe {
                *out_len = len;
            }
        }
        raw
    })
}

// ---------------------------------------------------------------------------
// Headless Testing & Automation Helpers
// ---------------------------------------------------------------------------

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
pub extern "C" fn gpui_window_dispatch_mouse_move(
    window_id: u64,
    x: f32,
    y: f32,
    button_or_neg1: i32,
    modifiers: u32,
) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::DispatchMouseMove {
            window_id,
            x,
            y,
            button: if button_or_neg1 < 0 {
                None
            } else {
                Some(button_or_neg1 as u32)
            },
            modifiers,
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_dispatch_scroll(
    window_id: u64,
    x: f32,
    y: f32,
    dx: f32,
    dy: f32,
    is_lines: bool,
    modifiers: u32,
) -> i32 {
    ffi_guard(-1, || {
        send_command(AppCommand::DispatchScroll {
            window_id,
            x,
            y,
            dx,
            dy,
            is_lines,
            modifiers,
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

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_window_dispatch_key_up(
    window_id: u64,
    key: *const c_char,
    modifiers: u32,
) -> i32 {
    ffi_guard(-1, || {
        let Some(key) = (unsafe { cstr_to_string(key) }) else {
            set_last_error("gpui_window_dispatch_key_up: key is null or invalid UTF-8");
            return -1;
        };
        send_command(AppCommand::DispatchKeyUp {
            window_id,
            key,
            modifiers,
        })
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_window_dispatch_text_input(
    window_id: u64,
    view_id: u64,
    text: *const c_char,
) -> i32 {
    ffi_guard(-1, || {
        let text = unsafe { cstr_to_string(text) }.unwrap_or_default();
        send_command(AppCommand::DispatchTextInput {
            window_id,
            view_id,
            text,
        })
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_window_dispatch_text_mark(
    window_id: u64,
    view_id: u64,
    text: *const c_char,
    range_start: i64,
    range_end: i64,
    selected_start: i64,
    selected_end: i64,
) -> i32 {
    ffi_guard(-1, || {
        let text = unsafe { cstr_to_string(text) }.unwrap_or_default();
        let range = if range_start >= 0 && range_end >= range_start {
            Some((range_start as usize)..(range_end as usize))
        } else {
            None
        };
        let selected_range = if selected_start >= 0 && selected_end >= selected_start {
            Some((selected_start as usize)..(selected_end as usize))
        } else {
            None
        };
        send_command(AppCommand::DispatchTextMark {
            window_id,
            view_id,
            text,
            range,
            selected_range,
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_window_probe_ime_queries(window_id: u64, view_id: u64) -> *mut c_char {
    ffi_guard(ptr::null_mut(), || {
        let (reply, rx) = mpsc::channel();
        if send_command(AppCommand::ProbeImeQueries {
            window_id,
            view_id,
            reply,
        }) != 0
        {
            return ptr::null_mut();
        }
        match rx
            .recv_timeout(Duration::from_secs(2))
            .ok()
            .flatten()
            .and_then(|s| CString::new(s).ok())
        {
            Some(cstr) => cstr.into_raw(),
            None => ptr::null_mut(),
        }
    })
}

// ---------------------------------------------------------------------------
// Element Tree Builders
// ---------------------------------------------------------------------------

unsafe fn with_style<F: FnOnce(&mut style::NodeStyle)>(ptr: *mut GpuiNode, f: F) {
    if ptr.is_null() {
        return;
    }
    let node = unsafe { &mut *ptr };
    if let Some(s) = node.style_mut() {
        f(s);
    }
}

unsafe fn with_events<F: FnOnce(&mut node::NodeEvents)>(ptr: *mut GpuiNode, f: F) {
    if ptr.is_null() {
        return;
    }
    let node = unsafe { &mut *ptr };
    if let Some(ev) = node.events_mut() {
        f(ev);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_div(id_or_null: *const c_char) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        let id = unsafe { cstr_to_string(id_or_null) };
        Box::into_raw(Box::new(GpuiNode::new_div(id)))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_text(utf8_text: *const c_char) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        let text = unsafe { cstr_to_string(utf8_text) }.unwrap_or_default();
        Box::into_raw(Box::new(GpuiNode::new_text(text)))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_styled_text(
    utf8_text: *const c_char,
    default_family: *const c_char,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        let text = unsafe { cstr_to_string(utf8_text) }.unwrap_or_default();
        let fam = unsafe { cstr_to_string(default_family) };
        Box::into_raw(Box::new(GpuiNode::new_styled_text(
            text,
            fam,
            GpuiRgba { r, g, b, a },
        )))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_styled_text_add_run(
    node: *mut GpuiNode,
    byte_len: usize,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
    has_bg: bool,
    bg_r: f32,
    bg_g: f32,
    bg_b: f32,
    bg_a: f32,
    font_family: *const c_char,
    font_weight: u16,
    font_style: u32,
    has_underline: bool,
    ul_r: f32,
    ul_g: f32,
    ul_b: f32,
    ul_a: f32,
    ul_wavy: bool,
    ul_thickness: f32,
    has_strikethrough: bool,
    st_r: f32,
    st_g: f32,
    st_b: f32,
    st_a: f32,
    st_thickness: f32,
) {
    ffi_guard((), || {
        if node.is_null() {
            return;
        }
        let n = unsafe { &mut *node };
        if let Some(st) = n.as_styled_text_mut() {
            st.runs.push(StyledRunSpec {
                len: byte_len,
                color: GpuiRgba { r, g, b, a },
                bg: has_bg.then_some(GpuiRgba {
                    r: bg_r,
                    g: bg_g,
                    b: bg_b,
                    a: bg_a,
                }),
                font_family: unsafe { cstr_to_string(font_family) },
                font_weight,
                font_style,
                underline_color: has_underline.then_some(GpuiRgba {
                    r: ul_r,
                    g: ul_g,
                    b: ul_b,
                    a: ul_a,
                }),
                underline_wavy: ul_wavy,
                underline_thickness: ul_thickness,
                strikethrough_color: has_strikethrough.then_some(GpuiRgba {
                    r: st_r,
                    g: st_g,
                    b: st_b,
                    a: st_a,
                }),
                strikethrough_thickness: st_thickness,
            });
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_canvas(id_or_null: *const c_char) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        let id = unsafe { cstr_to_string(id_or_null) };
        Box::into_raw(Box::new(GpuiNode::new_canvas(id)))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_fill_rect(
    node: *mut GpuiNode,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
    has_border: bool,
    br: f32,
    bg: f32,
    bb: f32,
    ba: f32,
    border_width: f32,
    corner_radius: f32,
) {
    ffi_guard((), || {
        if node.is_null() {
            return;
        }
        let n = unsafe { &mut *node };
        if let Some(c) = n.as_canvas_mut() {
            c.commands.push(CanvasCommand::FillRect {
                x,
                y,
                w,
                h,
                color: GpuiRgba { r, g, b, a },
                border_color: has_border.then_some(GpuiRgba {
                    r: br,
                    g: bg,
                    b: bb,
                    a: ba,
                }),
                border_width,
                corner_radius,
            });
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_stroke_line(
    node: *mut GpuiNode,
    x1: f32,
    y1: f32,
    x2: f32,
    y2: f32,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
    width: f32,
) {
    ffi_guard((), || {
        if node.is_null() {
            return;
        }
        let n = unsafe { &mut *node };
        if let Some(c) = n.as_canvas_mut() {
            c.commands.push(CanvasCommand::StrokeLine {
                x1,
                y1,
                x2,
                y2,
                color: GpuiRgba { r, g, b, a },
                width,
            });
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_begin_path(
    node: *mut GpuiNode,
    fill: bool,
    stroke_width: f32,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) {
    ffi_guard((), || {
        if node.is_null() {
            return;
        }
        let n = unsafe { &mut *node };
        if let Some(c) = n.as_canvas_mut() {
            c.commands.push(CanvasCommand::DrawPath {
                fill,
                stroke_width,
                color: GpuiRgba { r, g, b, a },
                ops: Vec::new(),
            });
        }
    });
}

fn push_canvas_path_op(node: *mut GpuiNode, op: PathOp) {
    if node.is_null() {
        return;
    }
    let n = unsafe { &mut *node };
    if let Some(c) = n.as_canvas_mut()
        && let Some(CanvasCommand::DrawPath { ops, .. }) = c.commands.last_mut()
    {
        ops.push(op);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_path_move_to(node: *mut GpuiNode, x: f32, y: f32) {
    ffi_guard((), || push_canvas_path_op(node, PathOp::MoveTo(x, y)));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_path_line_to(node: *mut GpuiNode, x: f32, y: f32) {
    ffi_guard((), || push_canvas_path_op(node, PathOp::LineTo(x, y)));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_path_quad_to(
    node: *mut GpuiNode,
    cx: f32,
    cy: f32,
    x: f32,
    y: f32,
) {
    ffi_guard((), || {
        push_canvas_path_op(node, PathOp::QuadTo { cx, cy, x, y })
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_path_cubic_to(
    node: *mut GpuiNode,
    c1x: f32,
    c1y: f32,
    c2x: f32,
    c2y: f32,
    x: f32,
    y: f32,
) {
    ffi_guard((), || {
        push_canvas_path_op(
            node,
            PathOp::CubicTo {
                c1x,
                c1y,
                c2x,
                c2y,
                x,
                y,
            },
        )
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_path_close(node: *mut GpuiNode) {
    ffi_guard((), || push_canvas_path_op(node, PathOp::Close));
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_push_clip(
    node: *mut GpuiNode,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
) {
    ffi_guard((), || {
        if node.is_null() {
            return;
        }
        let n = unsafe { &mut *node };
        if let Some(c) = n.as_canvas_mut() {
            c.commands.push(CanvasCommand::PushClip { x, y, w, h });
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_pop_clip(node: *mut GpuiNode) {
    ffi_guard((), || {
        if node.is_null() {
            return;
        }
        let n = unsafe { &mut *node };
        if let Some(c) = n.as_canvas_mut() {
            c.commands.push(CanvasCommand::PopClip);
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_draw_text(
    node: *mut GpuiNode,
    x: f32,
    y: f32,
    utf8_text: *const c_char,
    font_family: *const c_char,
    font_size: f32,
    line_height: f32,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) {
    ffi_guard((), || {
        if node.is_null() {
            return;
        }
        let n = unsafe { &mut *node };
        if let Some(c) = n.as_canvas_mut() {
            c.commands.push(CanvasCommand::DrawText {
                x,
                y,
                text: unsafe { cstr_to_string(utf8_text) }.unwrap_or_default(),
                font_family: unsafe { cstr_to_string(font_family) }.unwrap_or_default(),
                font_size,
                line_height,
                color: GpuiRgba { r, g, b, a },
                runs: Vec::new(),
            });
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_canvas_draw_text_add_run(
    node: *mut GpuiNode,
    byte_len: usize,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
    has_bg: bool,
    bg_r: f32,
    bg_g: f32,
    bg_b: f32,
    bg_a: f32,
    font_family: *const c_char,
    font_weight: u16,
    font_style: u32,
    has_underline: bool,
    ul_r: f32,
    ul_g: f32,
    ul_b: f32,
    ul_a: f32,
    ul_wavy: bool,
    ul_thickness: f32,
    has_strikethrough: bool,
    st_r: f32,
    st_g: f32,
    st_b: f32,
    st_a: f32,
    st_thickness: f32,
) {
    ffi_guard((), || {
        if node.is_null() {
            return;
        }
        let n = unsafe { &mut *node };
        if let Some(c) = n.as_canvas_mut()
            && let Some(CanvasCommand::DrawText { runs, .. }) = c.commands.last_mut()
        {
            runs.push(StyledRunSpec {
                len: byte_len,
                color: GpuiRgba { r, g, b, a },
                bg: has_bg.then_some(GpuiRgba {
                    r: bg_r,
                    g: bg_g,
                    b: bg_b,
                    a: bg_a,
                }),
                font_family: unsafe { cstr_to_string(font_family) },
                font_weight,
                font_style,
                underline_color: has_underline.then_some(GpuiRgba {
                    r: ul_r,
                    g: ul_g,
                    b: ul_b,
                    a: ul_a,
                }),
                underline_wavy: ul_wavy,
                underline_thickness: ul_thickness,
                strikethrough_color: has_strikethrough.then_some(GpuiRgba {
                    r: st_r,
                    g: st_g,
                    b: st_b,
                    a: st_a,
                }),
                strikethrough_thickness: st_thickness,
            });
        }
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_node_child_view(view_id: u64) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        Box::into_raw(Box::new(GpuiNode::new_child_view(view_id, false)))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_uniform_list(
    id: *const c_char,
    item_count: usize,
    item_callback_id: u64,
) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        let id = unsafe { cstr_to_string(id) }.unwrap_or_else(|| "cl-gpui-list".to_owned());
        Box::into_raw(Box::new(GpuiNode::new_uniform_list(
            id,
            item_count,
            item_callback_id,
        )))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn gpui_node_anchored(
    x: f32,
    y: f32,
    anchor: u32,
    has_deferred: bool,
    deferred_priority: usize,
) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        Box::into_raw(Box::new(GpuiNode::new_anchored(
            x,
            y,
            anchor,
            has_deferred.then_some(deferred_priority),
        )))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_img(
    source: *const c_char,
    has_object_fit: bool,
    object_fit: u32,
) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        let source = unsafe { cstr_to_string(source) }.unwrap_or_default();
        Box::into_raw(Box::new(GpuiNode::new_img(
            source,
            has_object_fit.then_some(object_fit),
        )))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_svg(path: *const c_char) -> *mut GpuiNode {
    ffi_guard(ptr::null_mut(), || {
        let path = unsafe { cstr_to_string(path) }.unwrap_or_default();
        Box::into_raw(Box::new(GpuiNode::new_svg(path)))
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
        let parent_node = unsafe { &mut *parent };
        parent_node.push_child(child_node);
    });
}

// Layout, Flex & Grid

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex(node: *mut GpuiNode, enabled: bool) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.flex = enabled);
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_direction(node: *mut GpuiNode, dir: u32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| {
            s.flex = true;
            s.flex_dir = Some(FlexDir::from_u32(dir));
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_wrap(node: *mut GpuiNode, wrap: bool) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.flex_wrap = Some(wrap));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_grow(node: *mut GpuiNode, grow: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.flex_grow = Some(grow));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_shrink(node: *mut GpuiNode, shrink: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.flex_shrink = Some(shrink));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_flex_1(node: *mut GpuiNode) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.flex_1 = true);
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_grid(node: *mut GpuiNode, enabled: bool) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.grid = enabled);
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_grid_cols(node: *mut GpuiNode, cols: u16) {
    ffi_guard((), || unsafe {
        with_style(node, |s| {
            s.grid = true;
            s.grid_cols = Some(cols);
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_grid_rows(node: *mut GpuiNode, rows: u16) {
    ffi_guard((), || unsafe {
        with_style(node, |s| {
            s.grid = true;
            s.grid_rows = Some(rows);
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_col_span(node: *mut GpuiNode, span: u16) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.col_span = Some(span));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_row_span(node: *mut GpuiNode, span: u16) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.row_span = Some(span));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_justify_content(node: *mut GpuiNode, justify: u32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.justify = Some(Justify::from_u32(justify)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_align_items(node: *mut GpuiNode, align: u32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.align_items = Some(Align::from_u32(align)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_align_self(node: *mut GpuiNode, align: u32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.align_self = Some(Align::from_u32(align)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_gap(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.gap = Some(px));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_gap_x(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.gap_x = Some(px));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_gap_y(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.gap_y = Some(px));
    });
}

// Sizing

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_width(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.width = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_height(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.height = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_min_width(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.min_width = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_max_width(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.max_width = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_min_height(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.min_height = Some(GpuiLength { tag, value }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_max_height(node: *mut GpuiNode, tag: u8, value: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.max_height = Some(GpuiLength { tag, value }));
    });
}

// Spacing & Positioning

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_padding(
    node: *mut GpuiNode,
    top: f32,
    right: f32,
    bottom: f32,
    left: f32,
) {
    ffi_guard((), || unsafe {
        with_style(node, |s| {
            s.padding = Some(Edges {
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
        with_style(node, |s| {
            s.margin = Some(Edges {
                top,
                right,
                bottom,
                left,
            });
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_position(node: *mut GpuiNode, pos: u32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.position = Some(PositionKind::from_u32(pos)));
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
        with_style(node, |s| {
            s.inset = Some(Inset {
                top: has_top.then_some(top),
                right: has_right.then_some(right),
                bottom: has_bottom.then_some(bottom),
                left: has_left.then_some(left),
            });
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_z_index(node: *mut GpuiNode, priority: usize) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.z_index = Some(priority));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_tab_index(node: *mut GpuiNode, index: isize) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.tab_index = Some(index));
    });
}

// Appearance

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_bg(node: *mut GpuiNode, r: f32, g: f32, b: f32, a: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.bg = Some(GpuiRgba { r, g, b, a }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_bg_gradient(
    node: *mut GpuiNode,
    angle: f32,
    from_r: f32,
    from_g: f32,
    from_b: f32,
    from_a: f32,
    from_pct: f32,
    to_r: f32,
    to_g: f32,
    to_b: f32,
    to_a: f32,
    to_pct: f32,
) {
    ffi_guard((), || unsafe {
        with_style(node, |s| {
            s.bg_gradient = Some(LinearGradientSpec {
                angle,
                from: GpuiRgba {
                    r: from_r,
                    g: from_g,
                    b: from_b,
                    a: from_a,
                },
                from_pct,
                to: GpuiRgba {
                    r: to_r,
                    g: to_g,
                    b: to_b,
                    a: to_a,
                },
                to_pct,
            });
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_text_color(node: *mut GpuiNode, r: f32, g: f32, b: f32, a: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.text_color = Some(GpuiRgba { r, g, b, a }));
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
        with_style(node, |s| {
            s.border_width = Some(Edges {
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
        with_style(node, |s| s.border_color = Some(GpuiRgba { r, g, b, a }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_border_dashed(node: *mut GpuiNode, dashed: bool) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.border_dashed = dashed);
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
        with_style(node, |s| s.rounded = Some(Corners { tl, tr, br, bl }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_opacity(node: *mut GpuiNode, opacity: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.opacity = Some(opacity));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_shadow(node: *mut GpuiNode, shadow: u32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.shadow = Some(ShadowKind::from_u32(shadow)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_cursor(node: *mut GpuiNode, cursor: u32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.cursor = Some(cursor_from_u32(cursor)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_overflow(
    node: *mut GpuiNode,
    overflow_x: u32,
    overflow_y: u32,
) {
    ffi_guard((), || unsafe {
        with_style(node, |s| {
            s.overflow_x = Some(OverflowKind::from_u32(overflow_x));
            s.overflow_y = Some(OverflowKind::from_u32(overflow_y));
        });
    });
}

// Typography

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_text_size(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.text_size = Some(px));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_font_weight(node: *mut GpuiNode, weight: u16) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.font_weight = Some(font_weight_from_u16(weight)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_font_family(node: *mut GpuiNode, family: *const c_char) {
    ffi_guard((), || unsafe {
        if let Some(fam) = cstr_to_string(family) {
            with_style(node, |s| s.font_family = Some(fam));
        }
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_text_align(node: *mut GpuiNode, align: u32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.text_align = Some(text_align_from_u32(align)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_line_height(node: *mut GpuiNode, px: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.line_height = Some(px));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_truncate(node: *mut GpuiNode, enabled: bool) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.truncate = enabled);
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_whitespace_nowrap(node: *mut GpuiNode, enabled: bool) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.whitespace_nowrap = enabled);
    });
}

// Interactive State Styles

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_hover_bg(node: *mut GpuiNode, r: f32, g: f32, b: f32, a: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.hover.bg = Some(GpuiRgba { r, g, b, a }));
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
        with_style(node, |s| {
            s.hover.text_color = Some(GpuiRgba { r, g, b, a })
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
        with_style(node, |s| {
            s.hover.border_color = Some(GpuiRgba { r, g, b, a })
        });
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_active_bg(node: *mut GpuiNode, r: f32, g: f32, b: f32, a: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.active.bg = Some(GpuiRgba { r, g, b, a }));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_active_opacity(node: *mut GpuiNode, opacity: f32) {
    ffi_guard((), || unsafe {
        with_style(node, |s| s.active.opacity = Some(opacity));
    });
}

// Event Handlers

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_click(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_click = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_mouse_down(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_mouse_down = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_mouse_up(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_mouse_up = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_mouse_move(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_mouse_move = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_hover(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_hover = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_key_down(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_key_down = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_capture_key_down(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.capture_key_down = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_key_up(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_key_up = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_modifiers_changed(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_modifiers_changed = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_scroll(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_scroll = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_bounds(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_bounds = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_file_drop(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_file_drop = Some(callback_id));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_drag(
    node: *mut GpuiNode,
    payload_id: u64,
    label: *const c_char,
) {
    ffi_guard((), || unsafe {
        let label_str = cstr_to_string(label).unwrap_or_default();
        with_events(node, |e| e.drag_payload = Some((payload_id, label_str)));
    });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn gpui_node_on_drop(node: *mut GpuiNode, callback_id: u64) {
    ffi_guard((), || unsafe {
        with_events(node, |e| e.on_drop = Some(callback_id));
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    #[test]
    fn version_and_abi_are_valid() {
        let ptr = gpui_version();
        assert!(!ptr.is_null());
        let s = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap();
        assert!(!s.is_empty());
        assert_eq!(gpui_abi_version(), GPUI_FFI_ABI_VERSION);
    }

    #[test]
    fn menu_c_api_roundtrip_and_free() {
        unsafe {
            let file = gpui_menu_new(c"File".as_ptr());
            gpui_menu_add_action(file, c"Open".as_ptr(), 1, false, false);
            gpui_menu_add_separator(file);
            let sub = gpui_menu_new(c"Recent".as_ptr());
            gpui_menu_add_action(sub, c"README.md".as_ptr(), 2, true, false);
            gpui_menu_add_submenu(file, sub);
            gpui_menu_free(file);
        }
    }

    #[test]
    fn node_c_api_roundtrip_and_free() {
        unsafe {
            let root = gpui_node_div(c"root".as_ptr());
            assert!(!root.is_null());
            gpui_node_flex_direction(root, 1);
            gpui_node_gap(root, 12.0);
            gpui_node_bg_gradient(
                root, 90.0, 0.1, 0.2, 0.3, 1.0, 0.0, 0.4, 0.5, 0.6, 1.0, 1.0,
            );
            gpui_node_on_file_drop(root, 99);
            gpui_node_on_drag(root, 77, c"Card".as_ptr());
            gpui_node_on_drop(root, 88);
            gpui_node_width(root, 1, 500.0);

            let st = gpui_node_styled_text(c"hello world".as_ptr(), ptr::null(), 1.0, 1.0, 1.0, 1.0);
            gpui_styled_text_add_run(
                st, 5, 1.0, 0.5, 0.2, 1.0, false, 0.0, 0.0, 0.0, 0.0, ptr::null(), 700, 1, true,
                1.0, 0.0, 0.0, 1.0, true, 1.5, false, 0.0, 0.0, 0.0, 0.0, 0.0,
            );
            gpui_node_child(root, st);

            let cv = gpui_node_canvas(c"cv".as_ptr());
            gpui_canvas_push_clip(cv, 0.0, 0.0, 200.0, 100.0);
            gpui_canvas_fill_rect(
                cv, 0.0, 0.0, 100.0, 50.0, 0.1, 0.2, 0.3, 1.0, false, 0.0, 0.0, 0.0, 0.0, 0.0, 4.0,
            );
            gpui_canvas_stroke_line(cv, 0.0, 0.0, 100.0, 50.0, 1.0, 1.0, 1.0, 1.0, 2.0);
            gpui_canvas_begin_path(cv, true, 0.0, 0.4, 0.6, 1.0, 1.0);
            gpui_canvas_path_move_to(cv, 10.0, 10.0);
            gpui_canvas_path_line_to(cv, 50.0, 10.0);
            gpui_canvas_path_quad_to(cv, 70.0, 30.0, 50.0, 50.0);
            gpui_canvas_path_cubic_to(cv, 40.0, 60.0, 20.0, 60.0, 10.0, 50.0);
            gpui_canvas_path_close(cv);
            gpui_canvas_pop_clip(cv);
            gpui_canvas_draw_text(
                cv,
                4.0,
                4.0,
                c"canvas text".as_ptr(),
                ptr::null(),
                14.0,
                20.0,
                1.0,
                1.0,
                1.0,
                1.0,
            );
            gpui_node_child(root, cv);

            let anch = gpui_node_anchored(10.0, 20.0, 0, true, 5);
            gpui_node_child(anch, gpui_node_text(c"popup".as_ptr()));
            gpui_node_child(root, anch);

            gpui_node_free(root);
        }
    }
}
