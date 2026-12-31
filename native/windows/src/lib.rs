//! The Windows backend: it reads the windows and receives their events, runs the input hooks, and sends keys.
//! `window_control.rs` is the only place that changes a window, and only for an action that the user starts.

mod api;
pub mod app_icon;
pub mod automations;
pub mod border_window;
pub mod brightness;
pub mod click_circles;
pub mod clipboard;
pub mod clipboard_image;
pub mod color_pick_window;
pub mod config_watch;
pub mod data_protection;
pub mod device_input;
pub mod device_order;
pub mod device_page;
pub mod dock_window;
pub mod drag_feedback;
pub mod drive_volumes;
pub mod fake_screensaver;
mod gamepad;
pub mod guard;
mod hid_api;
pub mod hint_window;
pub mod history_window;
pub mod hot_corners;
mod icon_window;
pub mod input;
mod input_api;
pub mod island_window;
pub mod key_codes;
pub mod launch;
pub mod layout;
pub mod layout_watch;
pub mod metrics;
pub mod mode_menu;
pub mod motion;
pub mod notice_window;
pub mod overview_window;
mod own_keys;
pub mod page_window;
pub mod password_focus;
mod program_icons;
pub mod program_search;
pub mod programs;
mod programs_host;
pub mod quick_panel;
pub mod region_select;
mod paint;
mod paint_api;
pub mod resize_dialog;
pub mod selftest;
pub mod settings_host;
pub mod sound;
pub mod sound_player;
pub mod sqlite;
pub mod stash_window;
pub mod speaker;
pub mod surface_page;
pub mod text_selection;
pub mod thumbnail;
pub mod touch;
mod tray_host;
pub mod tray_icon;
pub mod web_view;
mod window_api;
pub mod window_colors;
pub mod window_control;
pub mod workspace_events;
pub mod workspace_windows;

use api::*;
use haribol_core::{Rect, WindowId, WindowReader, WindowState};
use std::cell::RefCell;
use std::time::{Duration, Instant};

/// Use real pixels on every monitor. Call it once, before the first read.
pub fn use_real_pixels() {
    unsafe { SetProcessDpiAwarenessContext(PER_MONITOR_AWARE_V2) };
}

pub struct WindowsReader;

impl WindowReader for WindowsReader {
    fn read_all(&self) -> Vec<WindowState> {
        list_windows().into_iter().filter_map(|id| self.read_window(id)).collect()
    }

    fn read_window(&self, id: WindowId) -> Option<WindowState> {
        let hwnd = id as Hwnd;
        unsafe {
            if IsWindow(hwnd) == 0 {
                return None;
            }
            let mut process_id = 0;
            GetWindowThreadProcessId(hwnd, &mut process_id);
            let mut text = [0u16; 512];
            let length = GetWindowTextW(hwnd, text.as_mut_ptr(), text.len() as i32).max(0) as usize;
            let mut cloaked = 0u32;
            DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, (&mut cloaked as *mut u32).cast(), 4);
            Some(WindowState {
                id,
                owner: GetWindow(hwnd, GW_OWNER) as WindowId,
                root_owner: GetAncestor(hwnd, GA_ROOTOWNER) as WindowId,
                process_id,
                title: String::from_utf16_lossy(&text[..length]),
                frame: read_frame(hwnd),
                visible: IsWindowVisible(hwnd) != 0,
                minimized: IsIconic(hwnd) != 0,
                maximized: IsZoomed(hwnd) != 0,
                topmost: GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST != 0,
                cloaked: cloaked != 0,
                responsive: IsHungAppWindow(hwnd) == 0,
            })
        }
    }
}

/// The visible frame without the invisible resize border. Some windows have only a plain rectangle.
unsafe fn read_frame(hwnd: Hwnd) -> Option<Rect> {
    let mut rect = NativeRect::default();
    let size = std::mem::size_of::<NativeRect>() as u32;
    let has_frame = DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, (&mut rect as *mut NativeRect).cast(), size) == 0;
    if !has_frame && GetWindowRect(hwnd, &mut rect) == 0 {
        return None;
    }
    Some(Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top })
}

/// The top-level windows, the top one first.
pub fn list_windows() -> Vec<WindowId> {
    unsafe extern "system" fn add(hwnd: Hwnd, list: isize) -> i32 {
        (*(list as *mut Vec<WindowId>)).push(hwnd as WindowId);
        1
    }
    let mut windows: Vec<WindowId> = Vec::with_capacity(512);
    unsafe { EnumWindows(add, &mut windows as *mut Vec<WindowId> as isize) };
    windows
}

pub fn is_top_level(id: WindowId) -> bool {
    unsafe { GetAncestor(id as Hwnd, GA_ROOT) == id as Hwnd }
}

/// Foreground; minimize start and end; create, destroy, show, hide; state, place, name; cloaked and uncloaked.
const EVENT_RANGES: [(u32, u32); 5] = [(0x0003, 0x0003), (0x0016, 0x0017), (0x8000, 0x8003), (0x800A, 0x800C), (0x8017, 0x8018)];

thread_local! {
    static PENDING: RefCell<Vec<WindowId>> = const { RefCell::new(Vec::new()) };
}

unsafe extern "system" fn on_event(_hook: isize, _event: u32, hwnd: Hwnd, object: i32, child: i32, _thread: u32, _time: u32) {
    // Only the window itself, not its scroll bars, text cursor or list items.
    if hwnd != 0 && object == 0 && child == 0 {
        PENDING.with(|pending| pending.borrow_mut().push(hwnd as WindowId));
    }
}

/// The window events of all programs. Windows delivers them only while this thread calls `wait`.
pub struct WindowEvents {
    hooks: Vec<isize>,
}

impl WindowEvents {
    pub fn subscribe() -> Self {
        // 0 = out of context: Windows sends the events to this thread and loads nothing into other programs.
        let hooks = EVENT_RANGES.iter().map(|(first, last)| unsafe { SetWinEventHook(*first, *last, 0, on_event, 0, 0, 0) }).collect();
        Self { hooks }
    }

    pub fn is_complete(&self) -> bool {
        self.hooks.iter().all(|hook| *hook != 0)
    }

    /// Wait for events, at most this long. Returns one entry for each event, in order.
    pub fn wait(&self, limit: Duration) -> Vec<WindowId> {
        let deadline = Instant::now() + limit;
        loop {
            unsafe {
                let mut message = Message::default();
                while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                    DispatchMessageW(&message);
                }
            }
            let events = PENDING.with(|pending| std::mem::take(&mut *pending.borrow_mut()));
            let left = deadline.saturating_duration_since(Instant::now());
            if !events.is_empty() || left.is_zero() {
                return events;
            }
            unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, left.as_millis().max(1) as u32, QS_ALLINPUT) };
        }
    }
}

impl Drop for WindowEvents {
    fn drop(&mut self) {
        for hook in &self.hooks {
            unsafe { UnhookWinEvent(*hook) };
        }
    }
}
