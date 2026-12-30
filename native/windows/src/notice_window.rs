//! The notices of Haribol on Windows: a tip near the pointer, a notice in the middle of the screen, and a menu at the pointer.
//! They are layered windows on one own thread. The tip and the notice take no clicks and no focus. A note takes a click, but no focus. The tip follows `AKApp.ToolTip` of the AutoHotkey version, the notice and the note follow `AKBase.ShowInfo` and the settings `Notification...`.

use crate::api::*;
use crate::drag_feedback::Layer;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::paint::Canvas;
use crate::window_api::*;
use crate::workspace_windows::WindowsWorkspaceWindows;
use haribol_core::Rect;
use haribol_core::notice::{short, wrap, Bar, CardLook, Notices};
use std::sync::{mpsc, Arc, Mutex};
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
/// A tip at the text cursor is this far under it.
const CARET_GAP: i32 = 4;
/// The colors of a card.
const CARD_BACK: u32 = 0xFF17_2033;
const CARD_TITLE: u32 = 0xFF7D_D3FC;
const CARD_TEXT: u32 = 0xFFF8_FAFC;
/// The height of a line of a card in heights of its font.
const CARD_LINE: f64 = 1.4;
/// The bar of a note at 96 DPI: its least width, its height and the space above it.
const BAR: (f64, f64, f64) = (240.0, 6.0, 9.0);
const BAR_BACK: u32 = 0xFF40_4040;
const MF_SEPARATOR: u32 = 0x800;
const TPM_RETURNCMD: u32 = 0x100;
/// The space between a card and the edges of the work area, at 96 DPI, and the longest line of a note in letters.
const CORNER: f64 = 12.0;
const LINE_LIMIT: usize = 200;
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
    /// A tip near the pointer.
    Pointer,
    /// A tip under the text cursor, or near the pointer when no text cursor is known.
    Caret,
    /// A card that goes away by itself.
    Info,
    /// A card that takes a click.
    Note,
}

struct Request {
    title: String,
    text: String,
    /// 0: the time of the settings.
    milliseconds: u32,
    place: Place,
    bar: Option<Bar>,
    on_click: Option<Box<dyn FnOnce() + Send>>,
}

fn scale() -> f64 {
    f64::from(unsafe { GetDpiForSystem() }.max(96)) / 96.0
}

/// Shows a card at the place of the settings. `shift` moves it away from the edge, for a second card. The answer is the height of the card with its space.
fn paint_card(layer: &mut Layer, request: &Request, look: &CardLook, shift: i32) -> i32 {
    let scale = scale();
    let pixels = |points: i32| (f64::from(points) * 96.0 / 72.0 * scale).round() as i32;
    let (title_font, text_font) = (pixels(look.title_points), pixels(look.text_points));
    let padding = (f64::from(look.padding.0) * scale, f64::from(look.padding.1) * scale);
    let widest = (f64::from(look.max_width) * scale - 2.0 * padding.0).max(40.0);
    let mut canvas = Canvas::new(1, 1);
    canvas.set_font(&look.font);
    let mut lines: Vec<(String, bool)> = Vec::new();
    for (text, font, is_title) in [(&request.title, title_font, true), (&request.text, text_font, false)] {
        lines.extend(wrap(text, widest, &mut |line| canvas.measure(line, font, is_title)).into_iter().map(|line| (line, is_title)));
    }
    let font_of = |is_title: bool| if is_title { title_font } else { text_font };
    let line_height = |is_title: bool| (f64::from(font_of(is_title)) * CARD_LINE).round();
    let text_width = lines.iter().map(|(line, is_title)| canvas.measure(line, font_of(*is_title), *is_title)).fold(0.0, f64::max).max(if request.bar.is_some() { BAR.0 * scale } else { 0.0 }).min(widest);
    let bar_room = if request.bar.is_some() { (BAR.1 + BAR.2) * scale } else { 0.0 };
    let (width, height) = ((text_width + 2.0 * padding.0 + 2.0).round(), (lines.iter().map(|(_, is_title)| line_height(*is_title)).sum::<f64>() + bar_room + 2.0 * padding.1).round());
    let mut canvas = Canvas::new(width as i32, height as i32);
    canvas.set_font(&look.font);
    canvas.clear();
    let radius = f64::from(look.radius) * scale;
    canvas.fill_round(0.0, 0.0, width, height, radius, CARD_BACK);
    if look.has_border {
        canvas.stroke_round(0.5, 0.5, width - 1.0, height - 1.0, radius, CARD_TITLE, 1.0);
    }
    let mut top = padding.1;
    for (line, is_title) in &lines {
        canvas.draw_text(line, padding.0, top, width - 2.0 * padding.0 + 2.0, line_height(*is_title), if *is_title { CARD_TITLE } else { CARD_TEXT }, font_of(*is_title), false, *is_title);
        top += line_height(*is_title);
    }
    if let Some(bar) = request.bar {
        let (top, height) = (top + BAR.2 * scale, BAR.1 * scale);
        canvas.fill_round(padding.0, top, text_width, height, height / 2.0, BAR_BACK);
        if bar.percent > 0 {
            canvas.fill_round(padding.0, top, (text_width * f64::from(bar.percent.min(100)) / 100.0).max(height), height, height / 2.0, 0xFF00_0000 | bar.urgency.color());
        }
    }
    let screen = unsafe { Rect { left: 0, top: 0, width: GetSystemMetrics(SM_CXSCREEN), height: GetSystemMetrics(SM_CYSCREEN) } };
    let area = WindowsWorkspaceWindows::default().work_area_at(0, 0).unwrap_or(screen);
    let gap = (CORNER * scale).round() as i32;
    let (left, top) = look.place(area, (width as i32, height as i32), gap);
    layer.show(&canvas, left, if look.position.starts_with('b') { top - shift } else { top + shift }, OPACITY);
    height as i32 + gap
}

fn paint(layer: &mut Layer, request: &Request) {
    let scale = scale();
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
    let mut point = Point::default();
    unsafe { GetCursorPos(&mut point) };
    let (mut left, mut top) = (point.x + OFFSET, point.y + OFFSET);
    if let Some((x, y)) = Some(request).filter(|request| request.place == Place::Caret).and_then(|_| crate::layout::caret_place()) {
        point = Point { x, y };
        (left, top) = (x, y + CARET_GAP);
    }
    // At the right or bottom edge of the screen the tip stays inside.
    if let Some(area) = WindowsWorkspaceWindows::default().work_area_at(point.x, point.y) {
        left = left.min(area.left + area.width - width.round() as i32).max(area.left);
        top = top.min(area.top + area.height - height.round() as i32).max(area.top);
    }
    layer.show(&canvas, left, top, OPACITY);
}

/// The thread of the notice window. A drop ends it.
pub struct NoticeWindows {
    look: Arc<Mutex<CardLook>>,
    requests: mpsc::Sender<Request>,
    thread_id: u32,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl NoticeWindows {
    pub fn start() -> NoticeWindows {
        let (requests, receiver) = mpsc::channel::<Request>();
        let (ready_sender, ready) = mpsc::channel::<u32>();
        let look = Arc::new(Mutex::new(CardLook::read(|_| None)));
        let cards = look.clone();
        let thread = std::thread::spawn(move || unsafe {
            let mut layer = Layer::new();
            let mut hide_at: Option<Instant> = None;
            // A notice and a note have their own windows, so a tip does not take their place. A notice stands beside an open note.
            let mut card = Layer::new();
            let mut card_until: Option<Instant> = None;
            let mut note_height = 0;
            let mut note = Layer::with_clicks(SS_NOTIFY);
            let mut note_until: Option<Instant> = None;
            let mut on_click: Option<Box<dyn FnOnce() + Send>> = None;
            let mut message = Message::default();
            // The first read of the message queue makes it, so a wake before the first wait is not lost.
            PeekMessageW(&mut message, 0, 0, 0, 0);
            let _ = ready_sender.send(GetCurrentThreadId());
            'run: loop {
                let wait = hide_at.into_iter().chain(note_until).chain(card_until).min().map_or(60_000, |time| time.saturating_duration_since(Instant::now()).as_millis().min(60_000) as u32);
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
                // Only the newest text of each kind counts.
                let (mut new_note, mut new_card, mut new_tip) = (None, None, None);
                for request in receiver.try_iter() {
                    match request.place {
                        Place::Note => new_note = Some(request),
                        Place::Info => new_card = Some(request),
                        Place::Pointer | Place::Caret => new_tip = Some(request),
                    }
                }
                let look = cards.lock().unwrap_or_else(|poison| poison.into_inner()).clone();
                let until = |request: &Request| Some(Instant::now() + Duration::from_millis(u64::from(if request.milliseconds == 0 { look.milliseconds } else { request.milliseconds })));
                if let Some(request) = new_note {
                    note_height = paint_card(&mut note, &request, &look, 0);
                    note_until = until(&request);
                    on_click = request.on_click;
                }
                if let Some(request) = new_card {
                    paint_card(&mut card, &request, &look, if note_until.is_some() { note_height } else { 0 });
                    card_until = until(&request);
                }
                if let Some(request) = new_tip {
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
                if card_until.is_some_and(|time| time <= Instant::now()) {
                    card.hide();
                    card_until = None;
                }
                if note_until.is_some_and(|time| time <= Instant::now()) {
                    note.hide();
                    (note_until, on_click) = (None, None);
                }
            }
            DestroyWindow(card.hwnd);
            DestroyWindow(note.hwnd);
            DestroyWindow(layer.hwnd);
        });
        NoticeWindows { look, requests, thread_id: ready.recv().unwrap_or(0), thread: Some(thread) }
    }

    /// The look of the next notices and notes.
    pub fn set_look(&self, look: CardLook) {
        *self.look.lock().unwrap_or_else(|poison| poison.into_inner()) = look;
    }

    fn send_note(&self, title: &str, text: &str, milliseconds: u32, bar: Option<Bar>, on_click: Option<Box<dyn FnOnce() + Send>>) {
        let lines: Vec<String> = text.lines().map(|line| short(line, LINE_LIMIT)).collect();
        self.send(Request { title: short(title, LINE_LIMIT), text: lines.join("\n"), milliseconds, place: Place::Note, bar, on_click });
    }

    fn send(&self, request: Request) {
        let _ = self.requests.send(request);
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
    }
}

impl Notices for NoticeWindows {
    fn tip(&self, text: &str, milliseconds: u32) {
        self.send(Request { title: String::new(), text: text.to_string(), milliseconds, place: Place::Pointer, bar: None, on_click: None });
    }

    fn tip_at_caret(&self, text: &str, milliseconds: u32) {
        self.send(Request { title: String::new(), text: text.to_string(), milliseconds, place: Place::Caret, bar: None, on_click: None });
    }

    fn info(&self, text: &str) {
        self.send(Request { title: String::new(), text: text.to_string(), milliseconds: 0, place: Place::Info, bar: None, on_click: None });
    }

    fn note(&self, title: &str, text: &str, milliseconds: u32, on_click: Box<dyn FnOnce() + Send>) {
        self.send_note(title, text, milliseconds, None, Some(on_click));
    }

    fn note_with_bar(&self, title: &str, text: &str, milliseconds: u32, bar: Bar) {
        self.send_note(title, text, milliseconds, Some(bar), None);
    }

    fn choose(&self, lines: &[&str]) -> Option<usize> {
        choose_at_pointer(lines)
    }
}

/// Shows a menu at the pointer. It runs on the thread of the caller and comes back when the user chooses a line or closes the menu.
/// Windows closes a menu on a click outside only when the window of the menu is the foreground window, so the program of the user gets the focus back after it.
pub fn choose_at_pointer(lines: &[&str]) -> Option<usize> {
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

impl Drop for NoticeWindows {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}
