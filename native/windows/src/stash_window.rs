//! The stash on Windows: windows that wait at a screen edge, each with a small handle that stays at the edge.
//! `haribol_core::stash` decides; this file moves the windows, draws the handles and reads the mouse on them.
//! All of it works on one own thread, so an animation or a wait for a window does not hold the hotkeys back.

use crate::api::*;
use crate::drag_feedback::Layer;
use crate::input_api::{GetAsyncKeyState, GetCurrentThreadId, PostThreadMessageW, WM_LBUTTONDOWN, WM_QUIT, WM_RBUTTONUP};
use crate::paint::Canvas;
use crate::paint_api::{ShowWindow, SS_NOTIFY, WS_EX_LAYERED_STYLE, WS_EX_TOPMOST_STYLE, WS_POPUP};
use crate::window_api::*;
use crate::window_control::WindowsControl;
use crate::workspace_windows::{is_desktop_or_shell, WindowsWorkspaceWindows, AWAY};
use haribol_core::stash::{Border, Edge, HandleSize, Screen, Stash, StashCommand, StashDesk, StashSettings};
use haribol_core::window_actions::{may_change, WindowControl};
use haribol_core::window_color::{brightness, mix, parse_color};
use haribol_core::workspaces::WorkspaceWindows;
use haribol_core::{Rect, WindowId};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::mpsc;
use std::time::{Duration, Instant};

const WM_APP: u32 = 0x8000;
const WM_LBUTTONDBLCLK: u32 = 0x0203;
const SW_MINIMIZE: i32 = 6;
const DWMWA_TRANSITIONS_FORCEDISABLED: u32 = 3;
const SM_SWAPBUTTON: i32 = 23;
const TPM_RETURNCMD: u32 = 0x0100;
const TPM_RIGHTBUTTON: u32 = 0x0002;
/// A minimize or a restore of another program is waited for at most this long.
const STATE_WAIT_MS: u64 = 400;
/// A change of the monitors is used after this quiet time, because Windows tells it in some steps.
const SCREENS_SETTLE_MS: u64 = 250;

#[link(name = "user32")]
extern "system" {
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn CreatePopupMenu() -> isize;
    fn AppendMenuW(menu: isize, flags: u32, id: usize, text: *const u16) -> i32;
    fn TrackPopupMenu(menu: isize, flags: u32, x: i32, y: i32, reserved: i32, hwnd: Hwnd, rect: *const NativeRect) -> i32;
    fn DestroyMenu(menu: isize) -> i32;
}

#[link(name = "dwmapi")]
extern "system" {
    fn DwmSetWindowAttribute(hwnd: Hwnd, attribute: u32, value: *const std::ffi::c_void, size: u32) -> i32;
    fn DwmFlush() -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

/// How a handle looks, from the section `WindowStash` of the config file.
#[derive(Clone, Debug, PartialEq)]
pub struct HandleLook {
    /// True: all handles have `color`. False: a handle has the color of its window.
    pub is_fixed: bool,
    pub color: u32,
    pub grip_color: u32,
    pub opacity: u8,
    /// With `ShowWindowContent` off a colored frame moves in place of the window, and the window comes at the end.
    pub ghost: Option<GhostLook>,
    /// `window-colors.ini`: the colors that the user gave to programs. The AutoHotkey version writes it.
    pub colors_file: PathBuf,
}

/// The colored frame that moves in place of a window.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct GhostLook {
    /// For handles of one fixed color. Else the frame has the color of its window.
    pub color: u32,
    pub opacity: u8,
}

/// All settings of the stash.
#[derive(Clone, Debug, PartialEq)]
pub struct StashOptions {
    pub settings: StashSettings,
    pub look: HandleLook,
    pub poll_ms: u64,
    /// Windows of these classes never go to the stash, for example the desktop and the taskbar.
    pub blocked_classes: Vec<String>,
}

impl StashOptions {
    /// `get` reads a key of the section `WindowStash`. A missing or wrong value gives the default of the AutoHotkey version.
    pub fn read(get: impl Fn(&str) -> Option<String>, colors_file: PathBuf) -> StashOptions {
        let number = |name: &str, default: i32, low: i32, high: i32| get(name).and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(default).clamp(low, high);
        let flag = |name: &str, default: bool| get(name).map_or(default, |text| !matches!(text.trim(), "0" | "false" | ""));
        let color = |name: &str, default: u32| get(name).and_then(|text| parse_color(&text)).unwrap_or(default);
        let settings = StashSettings {
            hover_tolerance: number("HoverTolerance", 15, 0, 64),
            shift_focus: flag("ShiftFocusWhenStashed", true),
            restore_position: flag("RestorePositionOnUnstash", false),
            edge_offset: number("WindowEdgeOffset", 0, 0, 200),
            animation_ms: if flag("AnimateTransitions", true) { number("AnimationDuration", 180, 0, 2000) as u64 } else { 0 },
            settle_ms: number("RestoreSettleDelay", 200, 0, 2000) as u64,
            handle: HandleSize { thickness: number("HandleThickness", 14, 2, 200), length: number("HandleLength", 72, 4, 4000), drag_distance: number("HandleDragDistance", 120, 1, 4000) },
            lock_pull_axis: flag("LockHandleDragAxis", false),
        };
        let look = HandleLook {
            is_fixed: get("HandleColorSource").is_some_and(|text| text.trim().eq_ignore_ascii_case("fixed")),
            color: color("HandleColor", 0xFF2D55),
            grip_color: color("HandleGripColor", 0x202020),
            opacity: number("HandleOpacity", 245, 0, 255) as u8,
            ghost: (!flag("ShowWindowContent", true)).then(|| GhostLook { color: color("OverlayColor", 0x6B8AFD), opacity: number("OverlayOpacity", 210, 20, 255) as u8 }),
            colors_file,
        };
        StashOptions { settings, look, poll_ms: number("PollInterval", 50, 20, 250) as u64, blocked_classes: Vec::new() }
    }
}

struct Handle {
    hwnd: Hwnd,
    color: u32,
    /// The frame and the opacity of the last picture.
    shown: Option<(Rect, u8)>,
}

/// The window of the colored frame, with the size and the color of its last picture.
struct Ghost {
    layer: Layer,
    shown: Option<(i32, i32, u32)>,
}

/// The desktop of the stash. It lives on the stash thread.
struct Desk {
    look: RefCell<HandleLook>,
    size: Cell<HandleSize>,
    windows: WindowsWorkspaceWindows,
    handles: RefCell<HashMap<WindowId, Handle>>,
    ghost: RefCell<Option<Ghost>>,
    /// The opacity that a window had before it became unseen.
    seen: RefCell<HashMap<WindowId, Option<u8>>>,
    started: Instant,
}

fn wait_until(is_done: impl Fn() -> bool) {
    let started = Instant::now();
    while !is_done() && started.elapsed() < Duration::from_millis(STATE_WAIT_MS) {
        std::thread::sleep(Duration::from_millis(5));
    }
}

impl Desk {
    fn new(look: HandleLook, size: HandleSize) -> Desk {
        Desk { look: RefCell::new(look), size: Cell::new(size), windows: WindowsWorkspaceWindows::default(), handles: RefCell::default(), ghost: RefCell::default(), seen: RefCell::default(), started: Instant::now() }
    }

    fn color_of(&self, id: WindowId) -> u32 {
        let look = self.look.borrow();
        if look.is_fixed {
            return look.color;
        }
        crate::window_colors::color_of(&look.colors_file, id)
    }

    /// Shows the colored frame of a window here. False when the window itself moves.
    fn show_ghost(&self, id: WindowId, frame: Rect) -> bool {
        let Some(look) = self.look.borrow().ghost else { return false };
        if frame.width <= 0 || frame.height <= 0 {
            return true;
        }
        let mut ghost = self.ghost.borrow_mut();
        let ghost = ghost.get_or_insert_with(|| Ghost { layer: Layer::new(), shown: None });
        // The color is read once for each move: it is in a file.
        if let Some((width, height, _)) = ghost.shown {
            if (width, height) == (frame.width, frame.height) {
                unsafe { SetWindowPos(ghost.layer.hwnd, HWND_TOPMOST, frame.left, frame.top, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE) };
                return true;
            }
        }
        let color = ghost.shown.map_or_else(|| if self.look.borrow().is_fixed { look.color } else { self.color_of(id) }, |shown| shown.2);
        let canvas = Canvas::new(frame.width, frame.height);
        canvas.clear();
        canvas.fill_round(0.0, 0.0, f64::from(frame.width), f64::from(frame.height), 8.0, 0xFF00_0000 | color);
        ghost.layer.show(&canvas, frame.left, frame.top, look.opacity);
        ghost.shown = Some((frame.width, frame.height, color));
        true
    }

    fn hide_ghost(&self) {
        if let Some(ghost) = self.ghost.borrow_mut().as_mut() {
            ghost.layer.hide();
            ghost.shown = None;
        }
    }

    fn window_of(&self, handle: Hwnd) -> Option<WindowId> {
        self.handles.borrow().iter().find(|(_, entry)| entry.hwnd == handle).map(|(id, _)| *id)
    }

    /// A round tab in the color of the window: lighter on the side away from the screen edge, a thin light rim, and a grip line in the middle of the visible part.
    fn paint(&self, hwnd: Hwnd, frame: Rect, edge: Edge, color: u32, opacity: u8) {
        let (width, height, thickness) = (f64::from(frame.width.max(1)), f64::from(frame.height.max(1)), f64::from(self.size.get().thickness));
        let radius = thickness.min((width.min(height) / 2.0).floor()).max(2.0);
        let lighter = mix(color, 0xFFFFFF, 0.3);
        let canvas = Canvas::new(frame.width, frame.height);
        canvas.clear();
        let (first, second) = if matches!(edge, Edge::Right | Edge::Bottom) { (lighter, color) } else { (color, lighter) };
        canvas.fill_round_blend(0.0, 0.0, width, height, radius, 0xFF00_0000 | first, 0xFF00_0000 | second, !edge.is_side());
        canvas.stroke_round(0.5, 0.5, width - 1.0, height - 1.0, radius, 0x55FF_FFFF, 1.0);
        let grip_thickness = (thickness / 3.0).floor().clamp(2.0, 4.0);
        let grip_length = ((if edge.is_side() { height } else { width }) * 0.42).round().max(8.0);
        let (grip_left, grip_top, grip_width, grip_height) = if edge.is_side() {
            let grip_height = grip_length.min(height - 4.0);
            ((if edge == Edge::Left { width - thickness / 2.0 } else { thickness / 2.0 }) - grip_thickness / 2.0, (height - grip_height) / 2.0, grip_thickness, grip_height)
        } else {
            let grip_width = grip_length.min(width - 4.0);
            ((width - grip_width) / 2.0, (if edge == Edge::Top { height - thickness / 2.0 } else { thickness / 2.0 }) - grip_thickness / 2.0, grip_width, grip_thickness)
        };
        let grip_color = if self.look.borrow().is_fixed {
            0xFF00_0000 | self.look.borrow().grip_color
        } else if brightness(color) > 160 {
            0x9900_0000
        } else {
            0xC0FF_FFFF
        };
        canvas.fill_round(grip_left, grip_top, grip_width, grip_height, grip_thickness / 2.0, grip_color);
        canvas.commit(hwnd, frame.left, frame.top, opacity);
    }
}

impl StashDesk for Desk {
    fn exists(&self, id: WindowId) -> bool {
        unsafe { IsWindow(id as Hwnd) != 0 }
    }

    fn active(&self) -> Option<WindowId> {
        Some(unsafe { GetForegroundWindow() }).filter(|hwnd| *hwnd != 0).map(|hwnd| hwnd as WindowId)
    }

    fn pointer(&self) -> (i32, i32) {
        let mut point = Point::default();
        unsafe { GetCursorPos(&mut point) };
        (point.x, point.y)
    }

    fn frame(&self, id: WindowId) -> Option<Rect> {
        let mut rect = NativeRect::default();
        (unsafe { GetWindowRect(id as Hwnd, &mut rect) } != 0).then(|| Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top })
    }

    fn is_minimized(&self, id: WindowId) -> bool {
        unsafe { IsIconic(id as Hwnd) != 0 }
    }

    fn is_maximized(&self, id: WindowId) -> bool {
        unsafe { IsZoomed(id as Hwnd) != 0 }
    }

    fn minimize(&self, id: WindowId) {
        crate::guard::note(id);
        unsafe { ShowWindowAsync(id as Hwnd, SW_MINIMIZE) };
        wait_until(|| self.is_minimized(id) || !self.exists(id));
    }

    fn maximize(&self, id: WindowId) {
        crate::guard::note(id);
        unsafe { ShowWindowAsync(id as Hwnd, SW_MAXIMIZE) };
    }

    fn restore(&self, id: WindowId) {
        crate::guard::note(id);
        unsafe { ShowWindowAsync(id as Hwnd, SW_RESTORE) };
        wait_until(|| !(self.is_minimized(id) || self.is_maximized(id)) || !self.exists(id));
    }

    fn move_to(&self, id: WindowId, frame: Rect) {
        crate::guard::note(id);
        // A program that does not answer is not waited for.
        let flags = SWP_NOZORDER | SWP_NOACTIVATE | if unsafe { IsHungAppWindow(id as Hwnd) } != 0 { SWP_ASYNCWINDOWPOS } else { 0 };
        unsafe { SetWindowPos(id as Hwnd, 0, frame.left, frame.top, frame.width, frame.height, flags) };
    }

    fn glide(&self, id: WindowId, frame: Rect, milliseconds: u64) {
        let Some(start) = self.frame(id) else { return };
        let milliseconds = if crate::motion::is_still() { 0 } else { milliseconds };
        let (began, between) = (Instant::now(), |from: i32, to: i32, share: f64| from + (f64::from(to - from) * share).round() as i32);
        loop {
            let share = (began.elapsed().as_secs_f64() * 1000.0 / milliseconds.max(1) as f64).min(1.0);
            // Fast at the start and slow at the end.
            let eased = 1.0 - (1.0 - share).powi(3);
            let step = Rect { left: between(start.left, frame.left, eased), top: between(start.top, frame.top, eased), width: between(start.width, frame.width, eased), height: between(start.height, frame.height, eased) };
            let is_ghost = self.show_ghost(id, step);
            if !is_ghost {
                self.move_to(id, step);
            }
            if share >= 1.0 || !self.exists(id) {
                if is_ghost {
                    self.move_to(id, frame);
                    self.hide_ghost();
                }
                return;
            }
            // One step for each picture of the screen.
            if unsafe { DwmFlush() } != 0 {
                std::thread::sleep(Duration::from_millis(8));
            }
        }
    }

    fn drag_to(&self, id: WindowId, frame: Rect) {
        if !self.show_ghost(id, frame) {
            self.move_to(id, frame);
        }
    }

    fn end_drag(&self) {
        self.hide_ghost();
    }

    fn border(&self, id: WindowId, frame: Rect) -> Border {
        let mut visible = NativeRect::default();
        if unsafe { DwmGetWindowAttribute(id as Hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, (&mut visible as *mut NativeRect).cast(), std::mem::size_of::<NativeRect>() as u32) } != 0 {
            return Border::default();
        }
        Border { left: (visible.left - frame.left).max(0), top: (visible.top - frame.top).max(0), right: (frame.left + frame.width - visible.right).max(0), bottom: (frame.top + frame.height - visible.bottom).max(0) }
    }

    fn screens(&self) -> (Vec<Screen>, usize) {
        let monitors = self.windows.monitors();
        let primary = monitors.iter().position(|monitor| monitor.primary).unwrap_or(0);
        let screens = monitors.iter().enumerate().map(|(place, monitor)| {
            let sides: Vec<i32> = monitor.bounds.split(',').filter_map(|side| side.parse().ok()).collect();
            let full = if sides.len() == 4 { Rect { left: sides[0], top: sides[1], width: sides[2] - sides[0], height: sides[3] - sides[1] } } else { monitor.work_area };
            Screen { index: place + 1, work: monitor.work_area, full }
        });
        (screens.collect(), primary)
    }

    fn set_unseen(&self, id: WindowId, unseen: bool) {
        crate::guard::note(id);
        let hwnd = id as Hwnd;
        let _ = if unseen {
            let opacity = WindowsControl.opacity(id);
            // A layered window without an opacity draws its own transparency. An opacity from here would break its pictures, so it only blinks.
            if opacity.is_none() && unsafe { GetWindowLongPtrW(hwnd, GWL_EXSTYLE) } & WS_EX_LAYERED != 0 {
                return;
            }
            self.seen.borrow_mut().entry(id).or_insert(opacity);
            WindowsControl.set_opacity(id, Some(0))
        } else {
            match self.seen.borrow_mut().remove(&id) {
                // Directly: `set_opacity` refuses a window that does not answer, and the window would stay fully transparent.
                Some(Some(alpha)) if unsafe { SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA) } != 0 => Ok(()),
                Some(opacity) => WindowsControl.set_opacity(id, opacity),
                None => Ok(()),
            }
        };
    }

    fn set_still(&self, id: WindowId, still: bool) {
        crate::guard::note(id);
        let value = i32::from(still);
        unsafe { DwmSetWindowAttribute(id as Hwnd, DWMWA_TRANSITIONS_FORCEDISABLED, (&value as *const i32).cast(), 4) };
    }

    fn activate(&self, id: WindowId) {
        if self.is_minimized(id) {
            self.restore(id);
        }
        unsafe { SetForegroundWindow(id as Hwnd) };
    }

    fn focus_other(&self, skipped: &[WindowId]) {
        let handles: Vec<Hwnd> = self.handles.borrow().values().map(|handle| handle.hwnd).collect();
        for id in crate::list_windows() {
            let hwnd = id as Hwnd;
            let is_candidate = unsafe {
                let mut title = [0u16; 4];
                let (mut rect, mut cloaked) = (NativeRect::default(), 0u32);
                DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, (&mut cloaked as *mut u32).cast(), 4);
                // Not a window that Workspaces keeps far to the right, and not a panel that never takes the focus.
                !skipped.contains(&id) && !handles.contains(&hwnd) && IsWindowVisible(hwnd) != 0 && IsIconic(hwnd) == 0 && cloaked == 0 && GetWindowTextW(hwnd, title.as_mut_ptr(), 4) > 0 && GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_NOACTIVATE as isize == 0 && GetWindowRect(hwnd, &mut rect) != 0 && rect.left < AWAY / 2
            };
            if is_candidate {
                unsafe { SetForegroundWindow(hwnd) };
                return;
            }
        }
    }

    fn show_handle(&self, id: WindowId, frame: Rect, edge: Edge, pulled: f64) {
        let opacity = (f64::from(self.look.borrow().opacity) * (1.0 - pulled).powi(2)).round() as u8;
        let is_new = !self.handles.borrow().contains_key(&id);
        if is_new {
            // SS_NOTIFY: the window takes the clicks on its own pixels. No title: the stash never gives the focus to a window without one.
            let hwnd = unsafe { CreateWindowExW(WS_EX_TOPMOST_STYLE | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED_STYLE, wide("STATIC").as_ptr(), wide("").as_ptr(), WS_POPUP | SS_NOTIFY, frame.left, frame.top, frame.width, frame.height, 0, 0, 0, std::ptr::null()) };
            if hwnd == 0 {
                return;
            }
            self.handles.borrow_mut().insert(id, Handle { hwnd, color: self.color_of(id), shown: None });
        }
        let mut handles = self.handles.borrow_mut();
        let Some(handle) = handles.get_mut(&id) else { return };
        if handle.shown != Some((frame, opacity)) {
            self.paint(handle.hwnd, frame, edge, handle.color, opacity);
            handle.shown = Some((frame, opacity));
        }
        if is_new {
            unsafe {
                ShowWindow(handle.hwnd, SW_SHOWNOACTIVATE);
                SetWindowPos(handle.hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            }
        }
    }

    fn drop_handle(&self, id: WindowId) {
        if let Some(handle) = self.handles.borrow_mut().remove(&id) {
            unsafe { DestroyWindow(handle.hwnd) };
        }
    }

    fn sleep(&self, milliseconds: u64) {
        std::thread::sleep(Duration::from_millis(milliseconds));
    }

    fn now_ms(&self) -> u64 {
        self.started.elapsed().as_millis() as u64
    }
}

/// The user holds a handle: the stash follows the pointer until the button is up.
fn follow_pull(stash: &mut Stash, desk: &Desk, id: WindowId) {
    // Windows tells the state of the real buttons, also when the user swapped them.
    let button = if unsafe { GetSystemMetrics(SM_SWAPBUTTON) } != 0 { 2 } else { 1 };
    if !stash.press(id, desk.pointer()) {
        return;
    }
    while unsafe { GetAsyncKeyState(button) } < 0 {
        stash.pull_to(desk.pointer());
        std::thread::sleep(Duration::from_millis(10));
    }
    stash.release();
}

const MF_GRAYED: u32 = 0x1;
const MF_CHECKED: u32 = 0x8;
const MF_POPUP: u32 = 0x10;

/// A right click on a handle: a small menu at the pointer. Returns 1 for `Unstash`, 2 for the color of the icon, 3 for an own color, 4 for a color picked from the window, 0 for nothing.
/// `auto_color`: the color of the program comes from its icon. None: all handles have one color, so the menu has no color lines. `can_pick`: the window has a picture now; a minimized window has none.
fn ask_handle(handle: Hwnd, pointer: (i32, i32), auto_color: Option<bool>, can_pick: bool) -> i32 {
    unsafe {
        let menu = CreatePopupMenu();
        AppendMenuW(menu, 0, 1, wide("Unstash").as_ptr());
        if let Some(is_auto) = auto_color {
            let colors = CreatePopupMenu();
            AppendMenuW(colors, if is_auto { MF_CHECKED } else { 0 }, 2, wide("Auto (from the icon)").as_ptr());
            AppendMenuW(colors, if can_pick { 0 } else { MF_GRAYED }, 4, wide("Pick from the window...").as_ptr());
            AppendMenuW(colors, 0, 3, wide("Own color...").as_ptr());
            AppendMenuW(menu, MF_POPUP, colors as usize, wide("Color").as_ptr());
        }
        // Without the focus the menu does not close at a click beside it.
        SetForegroundWindow(handle);
        let chosen = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, pointer.0, pointer.1, 0, handle, std::ptr::null());
        PostMessageW(handle, 0, 0, 0);
        DestroyMenu(menu);
        chosen
    }
}

/// What the stash thread gets from the main thread.
enum Order {
    Command(StashCommand),
    Options(Box<StashOptions>),
}

fn run(mut options: StashOptions, orders: mpsc::Receiver<Order>) {
    let desk = Rc::new(Desk::new(options.look.clone(), options.settings.handle));
    let mut stash = Stash::new(desk.clone(), options.settings);
    let (mut screens, mut screens_changed_at) = (desk.screens().0, None::<Instant>);
    let mut message = Message::default();
    let mut color_changes = crate::window_colors::CHANGES.load(std::sync::atomic::Ordering::Relaxed);
    'run: loop {
        // A new color of a program shows at once on the handles of its windows.
        let changes = crate::window_colors::CHANGES.load(std::sync::atomic::Ordering::Relaxed);
        if changes != color_changes {
            color_changes = changes;
            let ids: Vec<WindowId> = desk.handles.borrow().keys().copied().collect();
            for id in ids {
                let color = desk.color_of(id);
                if let Some(handle) = desk.handles.borrow_mut().get_mut(&id) {
                    (handle.color, handle.shown) = (color, None);
                }
            }
        }
        // Without stashed windows there is nothing to look at.
        unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, if stash.is_empty() { 60_000 } else { options.poll_ms as u32 }, QS_ALLINPUT) };
        while unsafe { PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) } != 0 {
            match (message.message, desk.window_of(message.hwnd)) {
                (WM_QUIT, _) => break 'run,
                // A fast second click comes as a double click.
                (WM_LBUTTONDOWN | WM_LBUTTONDBLCLK, Some(id)) => follow_pull(&mut stash, &desk, id),
                (WM_RBUTTONUP, Some(id)) => {
                    let look = desk.look.borrow().clone();
                    let colors_file = &look.colors_file;
                    let auto_color = (!look.is_fixed).then(|| crate::window_colors::is_auto(colors_file, id));
                    match ask_handle(message.hwnd, desk.pointer(), auto_color, unsafe { IsIconic(id as Hwnd) } == 0) {
                        1 => {
                            stash.unstash(id, true);
                        }
                        2 => {
                            if let Err(problem) = crate::window_colors::set(colors_file, id, None) {
                                haribol_core::log::warning("WindowStash", &problem);
                            }
                        }
                        3 => crate::window_colors::choose(colors_file, id, || {}),
                        4 => crate::color_pick_window::pick(colors_file, id, || {}),
                        _ => {}
                    }
                }
                _ => {
                    unsafe { DispatchMessageW(&message) };
                }
            }
        }
        for order in orders.try_iter() {
            let command = match order {
                Order::Command(command) => command,
                // The open handles get the new look at the next change of the loop.
                Order::Options(fresh) => {
                    options = *fresh;
                    desk.look.replace(options.look.clone());
                    desk.size.set(options.settings.handle);
                    stash.settings = options.settings;
                    color_changes = u64::MAX;
                    stash.on_screens_changed();
                    unsafe { PostThreadMessageW(GetCurrentThreadId(), WM_APP, 0, 0) };
                    continue;
                }
            };
            match command {
                StashCommand::Stash(edge) => {
                    // Not the desktop, the taskbar or a handle.
                    let target = desk.active().filter(|id| !is_desktop_or_shell(*id as Hwnd) && desk.window_of(*id as Hwnd).is_none() && may_change(&WindowsControl, &options.blocked_classes, *id));
                    if let Some(Err(problem)) = target.map(|id| stash.stash(Some(id), edge)) {
                        haribol_core::log::warning("WindowStash", &problem);
                    }
                }
                StashCommand::Unstash => {
                    stash.unstash_window(None);
                }
                StashCommand::UnstashHovered => {
                    stash.unstash_hovered();
                }
                StashCommand::RestoreAll => stash.restore_all(),
            }
        }
        if !stash.is_empty() {
            let now = desk.screens().0;
            if now != screens {
                (screens, screens_changed_at) = (now, Some(Instant::now()));
            }
            if screens_changed_at.is_some_and(|at| at.elapsed() >= Duration::from_millis(SCREENS_SETTLE_MS)) {
                screens_changed_at = None;
                stash.on_screens_changed();
            }
            stash.poll();
        }
        crate::guard::keep_only(|id| stash.windows().iter().any(|info| info.window == id));
    }
    // Every window comes back to the screen at the end of the program.
    stash.restore_all();
}

/// The stash thread. A drop gives all windows back and ends the thread.
pub struct StashWindows {
    orders: mpsc::Sender<Order>,
    thread_id: u32,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl StashWindows {
    pub fn start(options: StashOptions) -> StashWindows {
        let (orders, receiver) = mpsc::channel::<Order>();
        let (ready_sender, ready) = mpsc::channel::<u32>();
        let thread = std::thread::spawn(move || {
            // The first read of the message queue makes it, so a wake before the first wait is not lost.
            let mut message = Message::default();
            unsafe { PeekMessageW(&mut message, 0, 0, 0, 0) };
            let _ = ready_sender.send(unsafe { GetCurrentThreadId() });
            run(options, receiver);
        });
        StashWindows { orders, thread_id: ready.recv().unwrap_or(0), thread: Some(thread) }
    }

    /// New settings. Stashed windows stay where they are.
    pub fn set(&self, options: StashOptions) {
        let _ = self.orders.send(Order::Options(Box::new(options)));
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
    }

    /// A function for the actions: it sends a command and wakes the thread.
    pub fn sender(&self) -> impl Fn(StashCommand) + 'static {
        let (orders, thread_id) = (self.orders.clone(), self.thread_id);
        move |command| {
            let _ = orders.send(Order::Command(command));
            unsafe { PostThreadMessageW(thread_id, WM_APP, 0, 0) };
        }
    }
}

impl Drop for StashWindows {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

/// For the self test, with `ShowWindowContent` off: a pull shows the colored frame and leaves the window, and a move ends with the window at its new place and without the frame. The text says what was wrong.
pub(crate) fn check_ghost(id: WindowId, frame: Rect) -> Result<(), String> {
    let options = StashOptions::read(|name| (name == "ShowWindowContent").then(|| "0".to_string()), PathBuf::new());
    let desk = Desk::new(options.look, options.settings.handle);
    let before = desk.frame(id);
    let ghost_place = || desk.ghost.borrow().as_ref().filter(|ghost| unsafe { IsWindowVisible(ghost.layer.hwnd) } != 0).and_then(|ghost| desk.frame(ghost.layer.hwnd as WindowId));
    for step in [Rect { top: frame.top + 20, ..frame }, frame] {
        desk.drag_to(id, step);
        if ghost_place() != Some(step) || desk.frame(id) != before {
            return Err(format!("a pull to {step:?}: the frame is at {:?}, the window at {:?}", ghost_place(), desk.frame(id)));
        }
    }
    desk.end_drag();
    let left = ghost_place();
    desk.glide(id, frame, 120);
    if left.is_some() || ghost_place().is_some() || desk.frame(id) != Some(frame) {
        return Err(format!("after the pull the frame is at {left:?}; after the move it is at {:?}, the window at {:?}", ghost_place(), desk.frame(id)));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_config_gives_the_settings_of_the_stash() {
        let get = |name: &str| match name {
            "AnimationDuration" => Some("90".to_string()),
            "HandleColor" => Some("0xED3DF8".to_string()),
            "HandleColorSource" => Some("window".to_string()),
            "HandleLength" => Some("160".to_string()),
            "PollInterval" => Some("100".to_string()),
            "LockHandleDragAxis" => Some("0".to_string()),
            "HoverTolerance" => Some("900".to_string()),
            _ => None,
        };
        let options = StashOptions::read(get, PathBuf::from("window-colors.ini"));
        assert_eq!((options.settings.animation_ms, options.settings.handle.length, options.settings.handle.thickness, options.poll_ms), (90, 160, 14, 100));
        assert_eq!((options.look.is_fixed, options.look.color, options.look.grip_color, options.look.opacity), (false, 0xED3DF8, 0x202020, 245));
        assert_eq!((options.settings.hover_tolerance, options.settings.lock_pull_axis, options.settings.shift_focus, options.settings.settle_ms), (64, false, true, 200));
        // Without the content of the window a colored frame moves, with the defaults of the AutoHotkey version.
        assert_eq!(options.look.ghost, None);
        let ghost = StashOptions::read(|name| (name == "ShowWindowContent").then(|| "0".to_string()), PathBuf::new()).look.ghost;
        assert_eq!(ghost, Some(GhostLook { color: 0x6B8AFD, opacity: 210 }));
        let still = StashOptions::read(|name| (name == "AnimateTransitions").then(|| "0".to_string()), PathBuf::new());
        assert_eq!(still.settings.animation_ms, 0);
    }
}
