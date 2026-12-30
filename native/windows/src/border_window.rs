//! The borders that Haribol draws itself on a Windows that draws no colored window border (Windows 10).
//! `haribol_core::border` decides where a border is and what its rings are. This file paints each border in a layered window that takes no clicks and no focus, on one own thread.
//! The border window is owned by its window, so it stays just above it. Windows refuses that for a window of a program with administrator rights; such a border is above all windows and shows only while its window is active.

use crate::api::*;
use crate::input_api::{GetAsyncKeyState, GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::paint::Canvas;
use crate::paint_api::{ShowWindow, SW_HIDE, WS_EX_LAYERED_STYLE, WS_EX_TOPMOST_STYLE, WS_POPUP};
use crate::window_api::*;
use crate::WindowsReader;
use haribol_core::border::{BorderLook, BorderPainter, OwnBorders, RingShape};
use haribol_core::{Rect, WindowId};
use std::collections::HashMap;
use std::sync::{mpsc, Mutex};
use std::time::Instant;

const WM_APP: u32 = 0x8000;
/// The pointer goes through the window to the window below.
const WS_EX_TRANSPARENT: u32 = 0x0000_0020;
/// How often the borders follow their windows, in milliseconds.
const FOLLOW_MS: u32 = 40;
const VK_LBUTTON: i32 = 1;
const VK_RBUTTON: i32 = 2;

type MonitorCallback = unsafe extern "system" fn(isize, isize, *mut NativeRect, isize) -> i32;

#[link(name = "user32")]
extern "system" {
    fn EnumDisplayMonitors(context: isize, clip: *const NativeRect, callback: MonitorCallback, parameter: isize) -> i32;
}

#[link(name = "dwmapi")]
extern "system" {
    fn DwmGetColorizationColor(color: *mut u32, is_opaque: *mut i32) -> i32;
}

/// The accent color of the Windows theme as 0xRRGGBB.
pub fn accent_color() -> u32 {
    let (mut color, mut is_opaque) = (0x0000_78D7u32, 0i32);
    unsafe { DwmGetColorizationColor(&mut color, &mut is_opaque) };
    color & 0x00FF_FFFF
}

pub(crate) fn monitors() -> Vec<Rect> {
    // Windows gives the rectangle of each monitor to the callback.
    unsafe extern "system" fn add(_monitor: isize, _context: isize, rect: *mut NativeRect, parameter: isize) -> i32 {
        let monitors = &mut *(parameter as *mut Vec<Rect>);
        if let Some(rect) = rect.as_ref() {
            monitors.push(Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top });
        }
        1
    }
    let mut monitors: Vec<Rect> = Vec::new();
    unsafe { EnumDisplayMonitors(0, std::ptr::null(), add, &mut monitors as *mut Vec<Rect> as isize) };
    monitors
}

struct BorderWindow {
    hwnd: Hwnd,
    /// Above all windows, because the window refused an owned window.
    is_above_all: bool,
    /// The core wants the border to show. A border above all windows also waits until its window is active.
    is_wanted: bool,
    is_shown: bool,
}

impl BorderWindow {
    fn refresh(&mut self, id: WindowId) {
        let may_show = self.is_wanted && (!self.is_above_all || unsafe { GetForegroundWindow() } == id as Hwnd);
        if may_show != self.is_shown {
            unsafe { ShowWindow(self.hwnd, if may_show { SW_SHOWNOACTIVATE } else { SW_HIDE }) };
            self.is_shown = may_show;
        }
    }
}

#[derive(Default)]
struct Painter {
    windows: HashMap<WindowId, BorderWindow>,
}

impl Painter {
    fn make(id: WindowId) -> Option<BorderWindow> {
        let class: Vec<u16> = "STATIC".encode_utf16().chain([0]).collect();
        let style = WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED_STYLE | WS_EX_TRANSPARENT;
        unsafe {
            let owned = CreateWindowExW(style, class.as_ptr(), [0u16].as_ptr(), WS_POPUP, 0, 0, 1, 1, id as Hwnd, 0, 0, std::ptr::null());
            if owned != 0 {
                return Some(BorderWindow { hwnd: owned, is_above_all: false, is_wanted: false, is_shown: false });
            }
            let above = CreateWindowExW(style | WS_EX_TOPMOST_STYLE, class.as_ptr(), [0u16].as_ptr(), WS_POPUP, 0, 0, 1, 1, 0, 0, 0, std::ptr::null());
            (above != 0).then_some(BorderWindow { hwnd: above, is_above_all: true, is_wanted: false, is_shown: false })
        }
    }
}

impl BorderPainter for Painter {
    fn show(&mut self, id: WindowId, place: Rect, shapes: Option<&[RingShape]>, color: u32, alpha: u8) -> bool {
        let window = match self.windows.entry(id) {
            std::collections::hash_map::Entry::Occupied(entry) => entry.into_mut(),
            std::collections::hash_map::Entry::Vacant(entry) => {
                let Some(window) = Painter::make(id) else { return false };
                entry.insert(window)
            }
        };
        match shapes {
            Some(shapes) => {
                let canvas = Canvas::new(place.width.max(1), place.height.max(1));
                canvas.clear();
                for shape in shapes {
                    canvas.fill_ring(shape.outer, shape.outer_radii, shape.hole, shape.hole_radii, u32::from(shape.alpha) << 24 | color & 0x00FF_FFFF);
                }
                canvas.commit(window.hwnd, place.left, place.top, alpha);
            }
            None => unsafe {
                SetWindowPos(window.hwnd, 0, place.left, place.top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            },
        }
        window.is_wanted = true;
        window.refresh(id);
        true
    }

    fn hide(&mut self, id: WindowId) {
        if let Some(window) = self.windows.get_mut(&id) {
            window.is_wanted = false;
            window.refresh(id);
        }
    }

    fn remove(&mut self, id: WindowId) {
        if let Some(window) = self.windows.remove(&id) {
            unsafe { DestroyWindow(window.hwnd) };
        }
    }
}

type Change = (WindowId, Option<u32>);

/// The way to the border thread, for `set`. None: no border thread runs.
static CHANGES: Mutex<Option<(mpsc::Sender<Change>, u32)>> = Mutex::new(None);

/// Gives a window a border that Haribol draws, or takes it away. Nothing happens when no border thread runs.
pub fn set(id: WindowId, color: Option<u32>) {
    if let Some((changes, thread_id)) = CHANGES.lock().unwrap_or_else(|poison| poison.into_inner()).as_ref() {
        let _ = changes.send((id, color));
        unsafe { PostThreadMessageW(*thread_id, WM_APP, 0, 0) };
    }
}

/// The thread of the border windows. A drop takes all borders away and ends it.
pub struct OwnBorderWindows {
    thread_id: u32,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl OwnBorderWindows {
    pub fn start(look: BorderLook) -> OwnBorderWindows {
        let (changes, receiver) = mpsc::channel::<Change>();
        let (ready_sender, ready) = mpsc::channel::<u32>();
        let thread = std::thread::spawn(move || unsafe {
            let (mut borders, mut painter, started) = (OwnBorders::new(look), Painter::default(), Instant::now());
            let mut message = Message::default();
            // The first read of the message queue makes it, so a wake before the first wait is not lost.
            PeekMessageW(&mut message, 0, 0, 0, 0);
            let _ = ready_sender.send(GetCurrentThreadId());
            'run: loop {
                MsgWaitForMultipleObjects(0, std::ptr::null(), 0, if borders.is_empty() { 60_000 } else { FOLLOW_MS }, QS_ALLINPUT);
                while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                    if message.message == WM_QUIT {
                        break 'run;
                    }
                    DispatchMessageW(&message);
                }
                for (id, color) in receiver.try_iter() {
                    borders.set(id, color, &mut painter);
                }
                if !borders.is_empty() {
                    let is_button_down = GetAsyncKeyState(VK_LBUTTON) < 0 || GetAsyncKeyState(VK_RBUTTON) < 0;
                    borders.update(&WindowsReader, &monitors(), is_button_down, started.elapsed().as_millis() as u64, &mut painter);
                    // A border above all windows shows only while its window is active.
                    for (id, window) in painter.windows.iter_mut().filter(|(_, window)| window.is_above_all) {
                        window.refresh(*id);
                    }
                }
            }
            borders.clear(&mut painter);
        });
        let thread_id = ready.recv().unwrap_or(0);
        *CHANGES.lock().unwrap_or_else(|poison| poison.into_inner()) = Some((changes, thread_id));
        OwnBorderWindows { thread_id, thread: Some(thread) }
    }
}

impl Drop for OwnBorderWindows {
    fn drop(&mut self) {
        *CHANGES.lock().unwrap_or_else(|poison| poison.into_inner()) = None;
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}
