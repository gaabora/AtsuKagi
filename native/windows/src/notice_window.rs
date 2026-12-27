//! The notices of Haribol on Windows: a tip near the pointer, a notice in the middle of the screen, and a menu at the pointer.
//! The tip and the notice are layered windows on one own thread; they take no clicks and no focus. A note in the corner takes a click, but no focus. The look follows `AKApp.ToolTip` of the AutoHotkey version.

use crate::api::*;
use crate::drag_feedback::Layer;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::paint::Canvas;
use crate::window_api::*;
use crate::workspace_windows::WindowsWorkspaceWindows;
use haribol_core::notice::{short, Notices};
use std::sync::mpsc;
use std::time::{Duration, Instant};

const WM_APP: u32 = 0x8000;
const OPACITY: u8 = 235;
const BACK: u32 = 0xFF1A_1A2E;
const TEXT: u32 = 0xFFE0_E0E0;
/// Sizes at 96 DPI.
const FONT: f64 = 13.0;
const LINE: f64 = 20.0;
const MARGIN: (f64, f64) = (12.0, 8.0);
/// The tip is this far right of and below the pointer.
const OFFSET: i32 = 16;
/// How long a notice stays.
const INFO_MS: u32 = 4000;
const MF_SEPARATOR: u32 = 0x800;
const TPM_RETURNCMD: u32 = 0x100;
/// The place of a note from the edges of the work area, at 96 DPI, and the longest line in letters.
const CORNER: f64 = 12.0;
const LINE_LIMIT: usize = 90;
const WM_LBUTTONUP: u32 = 0x0202;
/// The window takes clicks.
const SS_NOTIFY: u32 = 0x100;
const SM_CXSCREEN: i32 = 0;
const SM_CYSCREEN: i32 = 1;

#[link(name = "user32")]
extern "system" {
    fn GetDpiForSystem() -> u32;
    fn CreatePopupMenu() -> isize;
    fn AppendMenuW(menu: isize, flags: u32, id: usize, text: *const u16) -> i32;
    fn TrackPopupMenu(menu: isize, flags: u32, x: i32, y: i32, reserved: i32, hwnd: Hwnd, rect: *const NativeRect) -> i32;
    fn DestroyMenu(menu: isize) -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Place {
    Pointer,
    Middle,
    Corner,
}

struct Request {
    text: String,
    milliseconds: u32,
    place: Place,
    on_click: Option<Box<dyn FnOnce() + Send>>,
}

fn paint(layer: &mut Layer, request: &Request) {
    let scale = f64::from(unsafe { GetDpiForSystem() }.max(96)) / 96.0;
    let lines: Vec<&str> = request.text.lines().collect();
    let font = (FONT * scale).round() as i32;
    let mut canvas = Canvas::new(1, 1);
    let text_width = lines.iter().map(|line| canvas.text_width(line, font)).fold(0.0, f64::max);
    let (width, height) = (text_width + 2.0 * MARGIN.0 * scale + 2.0, lines.len().max(1) as f64 * LINE * scale + 2.0 * MARGIN.1 * scale);
    let mut canvas = Canvas::new(width.round() as i32, height.round() as i32);
    canvas.clear();
    canvas.fill_round(0.0, 0.0, width, height, 8.0 * scale, BACK);
    for (place, line) in lines.iter().enumerate() {
        canvas.draw_text(line, 0.0, MARGIN.1 * scale + place as f64 * LINE * scale, width, LINE * scale, TEXT, font, true, false);
    }
    let screen = unsafe { (GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)) };
    let (left, top) = if request.place == Place::Corner {
        // The right bottom corner of the primary monitor, above the taskbar.
        let area = WindowsWorkspaceWindows::default().work_area_at(0, 0).map_or(screen, |area| (area.left + area.width, area.top + area.height));
        let gap = (CORNER * scale).round() as i32;
        (area.0 - width.round() as i32 - gap, area.1 - height.round() as i32 - gap)
    } else if request.place == Place::Pointer {
        let mut point = Point::default();
        unsafe { GetCursorPos(&mut point) };
        // At the right or bottom edge of the screen the tip stays inside.
        let (mut left, mut top) = (point.x + OFFSET, point.y + OFFSET);
        if let Some(area) = WindowsWorkspaceWindows::default().work_area_at(point.x, point.y) {
            left = left.min(area.left + area.width - width.round() as i32).max(area.left);
            top = top.min(area.top + area.height - height.round() as i32).max(area.top);
        }
        (left, top)
    } else {
        ((screen.0 - width.round() as i32) / 2, (screen.1 - height.round() as i32) / 2)
    };
    layer.show(&canvas, left, top, OPACITY);
}

/// The thread of the notice window. A drop ends it.
pub struct NoticeWindows {
    requests: mpsc::Sender<Request>,
    thread_id: u32,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl NoticeWindows {
    pub fn start() -> NoticeWindows {
        let (requests, receiver) = mpsc::channel::<Request>();
        let (ready_sender, ready) = mpsc::channel::<u32>();
        let thread = std::thread::spawn(move || unsafe {
            let mut layer = Layer::new();
            let mut hide_at: Option<Instant> = None;
            // A note has its own window, so a tip does not take its place.
            let mut note = Layer::with_clicks(SS_NOTIFY);
            let mut note_until: Option<Instant> = None;
            let mut on_click: Option<Box<dyn FnOnce() + Send>> = None;
            let mut message = Message::default();
            // The first read of the message queue makes it, so a wake before the first wait is not lost.
            PeekMessageW(&mut message, 0, 0, 0, 0);
            let _ = ready_sender.send(GetCurrentThreadId());
            'run: loop {
                let wait = hide_at.into_iter().chain(note_until).min().map_or(60_000, |time| time.saturating_duration_since(Instant::now()).as_millis().min(60_000) as u32);
                MsgWaitForMultipleObjects(0, std::ptr::null(), 0, wait, QS_ALLINPUT);
                while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                    if message.message == WM_QUIT {
                        break 'run;
                    }
                    if message.message == WM_LBUTTONUP && message.hwnd == note.hwnd {
                        note_until = Some(Instant::now());
                        if let Some(run) = on_click.take() {
                            run();
                        }
                    }
                    DispatchMessageW(&message);
                }
                let (notes, texts): (Vec<Request>, Vec<Request>) = receiver.try_iter().partition(|request| request.place == Place::Corner);
                if let Some(request) = notes.into_iter().last() {
                    paint(&mut note, &request);
                    note_until = Some(Instant::now() + Duration::from_millis(u64::from(request.milliseconds)));
                    on_click = request.on_click;
                }
                // Only the newest text counts.
                if let Some(request) = texts.into_iter().last() {
                    if request.text.trim().is_empty() {
                        hide_at = Some(Instant::now());
                    } else {
                        paint(&mut layer, &request);
                        hide_at = Some(Instant::now() + Duration::from_millis(u64::from(request.milliseconds)));
                    }
                }
                if hide_at.is_some_and(|time| time <= Instant::now()) {
                    layer.hide();
                    hide_at = None;
                }
                if note_until.is_some_and(|time| time <= Instant::now()) {
                    note.hide();
                    (note_until, on_click) = (None, None);
                }
            }
            DestroyWindow(note.hwnd);
            DestroyWindow(layer.hwnd);
        });
        NoticeWindows { requests, thread_id: ready.recv().unwrap_or(0), thread: Some(thread) }
    }

    fn send(&self, request: Request) {
        let _ = self.requests.send(request);
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
    }
}

impl Notices for NoticeWindows {
    fn tip(&self, text: &str, milliseconds: u32) {
        self.send(Request { text: text.to_string(), milliseconds, place: Place::Pointer, on_click: None });
    }

    fn info(&self, text: &str) {
        self.send(Request { text: text.to_string(), milliseconds: INFO_MS, place: Place::Middle, on_click: None });
    }

    fn note(&self, title: &str, text: &str, milliseconds: u32, on_click: Box<dyn FnOnce() + Send>) {
        let lines: Vec<String> = std::iter::once(title).chain(text.lines()).map(|line| short(line, LINE_LIMIT)).collect();
        self.send(Request { text: lines.join("\n"), milliseconds, place: Place::Corner, on_click: Some(on_click) });
    }

    /// The menu runs on the thread of the caller and comes back when the user chooses a line or closes the menu.
    /// Windows closes a menu on a click outside only when the window of the menu is the foreground window, so the program of the user gets the focus back after it.
    fn choose(&self, lines: &[&str]) -> Option<usize> {
        unsafe {
            let class = wide("STATIC");
            let owner = CreateWindowExW(WS_EX_TOOLWINDOW, class.as_ptr(), [0u16].as_ptr(), 0x8000_0000, 0, 0, 1, 1, 0, 0, 0, std::ptr::null());
            if owner == 0 {
                return None;
            }
            let menu = CreatePopupMenu();
            for (place, line) in lines.iter().enumerate() {
                if line.is_empty() {
                    AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null());
                } else {
                    AppendMenuW(menu, 0, place + 1, wide(line).as_ptr());
                }
            }
            let mut point = Point::default();
            GetCursorPos(&mut point);
            let before = GetForegroundWindow();
            SetForegroundWindow(owner);
            let chosen = TrackPopupMenu(menu, TPM_RETURNCMD, point.x, point.y, 0, owner, std::ptr::null());
            DestroyMenu(menu);
            // A click on another window closes the menu, and that window keeps the focus.
            if before != 0 && GetForegroundWindow() == owner {
                SetForegroundWindow(before);
                // The program needs a moment to take the keyboard before it gets the paste keys.
                std::thread::sleep(Duration::from_millis(80));
            }
            DestroyWindow(owner);
            // Without the focus in the same program the changed text would go into another window.
            (chosen > 0 && GetForegroundWindow() == before).then(|| chosen as usize - 1)
        }
    }
}

impl Drop for NoticeWindows {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}
