//! The windows of the islands (`core/src/islands.rs`): the clock, the tray, the month or the hidden icons beside them, the text under the pointer, and the icon that the user drags. All of them are on one thread.
//! No window here takes the focus. The clicks on an icon go straight to the window of its program; the main thread only hears what it must save.

use crate::api::*;
use crate::dock_window::{hand, is_full_screen};
use crate::input::InputMessage;
use crate::input_api::*;
use crate::layout::{language_code, WindowsLayouts};
use crate::paint::{Canvas, IconPicture};
use crate::paint_api::{ShowWindow, SS_NOTIFY, SW_HIDE, WS_EX_LAYERED_STYLE, WS_EX_TOPMOST_STYLE, WS_POPUP};
use crate::tray_host::TrayHost;
use crate::tray_icon::{choose, wide, AppendMenuW, CreatePopupMenu, MF_SEPARATOR};
use crate::window_api::{CreateWindowExW, DestroyWindow, GetForegroundWindow, SW_SHOWNOACTIVATE, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW};
use crate::workspace_windows::{is_desktop_or_shell, local_time, process_of, WindowsWorkspaceWindows};
use haribol_core::cron::date_of;
use haribol_core::dock::{bounds_of, monitor_for, Look, Reveal, Spot, Step};
use haribol_core::islands::*;
use haribol_core::text_locale::LayoutControl;
use haribol_core::tray_icons::{Gesture, Picture, TrayIcon};
use haribol_core::workspaces::{Monitor, WorkspaceWindows};
use haribol_core::{Rect, WindowId};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

const FRAME_MS: u32 = 10;
const POLL_MS: u32 = 150;
const FADE_MS: f64 = 140.0;
const PANEL: u32 = 0xF01C_1C22;
const OUTLINE: u32 = 0x40FF_FFFF;
const TEXT: u32 = 0xFFED_EDED;
const DIM: u32 = 0xFFA8_A8B0;
const ACCENT: u32 = 0xFF3D_7EFF;
const HOVER: u32 = 0x20FF_FFFF;
/// The pointer rests on an icon for this time before its text comes.
const REST: Duration = Duration::from_millis(500);
/// The pointer must rest at the edge for this time and the wait of `Reveal` before a hidden island comes. It is longer than for the dock, because the close button of a maximized window can be under the clock.
const EDGE_WAIT: Duration = Duration::from_millis(400);
/// The monitors are read again this often.
const MONITORS_WAIT: Duration = Duration::from_secs(1);
const WM_LBUTTONDBLCLK: u32 = 0x0203;
const WS_EX_TRANSPARENT: u32 = 0x20;
const SETTINGS_LINE: usize = 1;
const HIDE_LINE: usize = 2;
/// The month: the room at the sides, the line with its name, the names of the days, and a day.
const MONTH_PAD: i32 = 12;
const MONTH_TITLE: i32 = 34;
const MONTH_NAMES: i32 = 22;
const MONTH_DAY: (i32, i32) = (36, 30);
/// The text under the pointer has at most this many lines.
const TIP_LINES: usize = 6;
const DATE_LONGDATE: u32 = 2;
const TIME_NOSECONDS: u32 = 2;
const LOCALE_IFIRSTDAYOFWEEK: u32 = 0x100C;
const LOCALE_RETURN_NUMBER: u32 = 0x2000_0000;

#[repr(C)]
#[derive(Default)]
struct SystemTime {
    parts: [u16; 8],
}

#[link(name = "kernel32")]
extern "system" {
    fn GetTimeFormatEx(locale: *const u16, flags: u32, time: *const SystemTime, format: *const u16, text: *mut u16, length: i32) -> i32;
    fn GetDateFormatEx(locale: *const u16, flags: u32, date: *const SystemTime, format: *const u16, text: *mut u16, length: i32, calendar: *const u16) -> i32;
    fn GetLocaleInfoEx(locale: *const u16, kind: u32, value: *mut u16, length: i32) -> i32;
}

#[link(name = "user32")]
extern "system" {
    fn SetCapture(hwnd: Hwnd) -> Hwnd;
    fn ReleaseCapture() -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn AllowSetForegroundWindow(process: u32) -> i32;
    fn SendNotifyMessageW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> i32;
}

fn text_of(buffer: &[u16], length: i32) -> String {
    // The length has the zero at the end.
    String::from_utf16_lossy(&buffer[..(length.max(1) as usize - 1).min(buffer.len())])
}

/// The time now, in the form that the user chose in Windows.
fn time_text(has_seconds: bool) -> String {
    let mut buffer = [0u16; 80];
    let length = unsafe { GetTimeFormatEx(std::ptr::null(), if has_seconds { 0 } else { TIME_NOSECONDS }, std::ptr::null(), std::ptr::null(), buffer.as_mut_ptr(), 80) };
    text_of(&buffer, length)
}

/// A date in the language of the user. No format: the long date of Windows.
fn date_text((year, month, day): (i64, i64, i64), format: Option<&str>) -> String {
    let mut buffer = [0u16; 160];
    let date = SystemTime { parts: [year as u16, month as u16, 0, day as u16, 0, 0, 0, 0] };
    let format = format.map(wide);
    let length = unsafe { GetDateFormatEx(std::ptr::null(), if format.is_none() { DATE_LONGDATE } else { 0 }, &date, format.as_ref().map_or(std::ptr::null(), |format| format.as_ptr()), buffer.as_mut_ptr(), 160, std::ptr::null()) };
    text_of(&buffer, length)
}

/// The first day of a week for the user: 0 is Monday.
fn first_day() -> i64 {
    let mut value = [0u16; 2];
    unsafe { GetLocaleInfoEx(std::ptr::null(), LOCALE_IFIRSTDAYOFWEEK | LOCALE_RETURN_NUMBER, value.as_mut_ptr(), 2) };
    i64::from(value[0]).clamp(0, 6)
}

fn today() -> (i64, i64, i64) {
    date_of(local_time().div_euclid(86400))
}

/// What the islands tell the main thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum IslandEvent {
    /// The user dragged an island to this place. The point is the left top corner of the monitor, as in `DockEvent::Placed`.
    Placed(Kind, Spot, (i32, i32)),
    /// The new value of `HiddenIcons`.
    Hidden(String),
    /// The user hides an island.
    Off(Kind),
    Settings,
}

struct Shared {
    settings: IslandSettings,
    is_new: bool,
}

/// The islands. They go away when this value is dropped, and the programs talk to the taskbar of Windows as before.
pub struct Islands {
    shared: Arc<Mutex<Shared>>,
    thread_id: u32,
    windows: [Hwnd; 3],
    thread: Option<JoinHandle<()>>,
}

impl Islands {
    pub fn start(settings: IslandSettings, sender: mpsc::Sender<InputMessage>) -> Result<Islands, String> {
        Islands::start_for(crate::tray_host::TASKBAR, settings, sender)
    }

    /// `taskbar`: the class of the window that receives the icons. The self test has its own one, so the programs of the user hear nothing.
    pub(crate) fn start_for(taskbar: &'static str, settings: IslandSettings, sender: mpsc::Sender<InputMessage>) -> Result<Islands, String> {
        let shared = Arc::new(Mutex::new(Shared { settings, is_new: true }));
        let (thread_shared, (ready_sender, ready)) = (shared.clone(), mpsc::channel());
        let thread = std::thread::spawn(move || {
            let mut painter = Painter::new(taskbar, thread_shared, sender);
            let windows = [painter.clock.hwnd, painter.tray.hwnd, painter.popup.hwnd];
            let _ = ready_sender.send((unsafe { GetCurrentThreadId() }, windows));
            if !windows.contains(&0) {
                painter.run();
            }
        });
        match ready.recv() {
            Ok((thread_id, windows)) if !windows.contains(&0) => Ok(Islands { shared, thread_id, windows, thread: Some(thread) }),
            _ => Err("Windows made no windows for the islands".to_string()),
        }
    }

    pub fn set(&self, settings: IslandSettings) {
        if let Ok(mut shared) = self.shared.lock() {
            *shared = Shared { settings, is_new: true };
        }
        unsafe { PostThreadMessageW(self.thread_id, 0, 0, 0) };
    }

    /// The clock, the tray and the window beside them, for a check.
    pub fn windows(&self) -> [WindowId; 3] {
        self.windows.map(|window| window as WindowId)
    }
}

impl Drop for Islands {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

/// One window with its picture. It comes and goes with a short fade.
struct Surface {
    hwnd: Hwnd,
    canvas: Canvas,
    place: Rect,
    /// What the picture shows. An equal picture is not drawn again.
    painted: String,
    is_wanted: bool,
    is_visible: bool,
    /// From 0 to 1.
    opacity: f64,
    faded_at: Instant,
}

impl Surface {
    fn new(title: &str, takes_clicks: bool) -> Surface {
        let (style, extra) = if takes_clicks { (WS_POPUP | SS_NOTIFY, 0) } else { (WS_POPUP, WS_EX_TRANSPARENT) };
        let hwnd = unsafe { CreateWindowExW(WS_EX_TOPMOST_STYLE | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED_STYLE | extra, wide("STATIC").as_ptr(), wide(title).as_ptr(), style, 0, 0, 1, 1, 0, 0, 0, std::ptr::null()) };
        Surface { hwnd, canvas: Canvas::new(1, 1), place: Rect { left: 0, top: 0, width: 1, height: 1 }, painted: String::new(), is_wanted: false, is_visible: false, opacity: 0.0, faded_at: Instant::now() }
    }

    fn commit(&self) {
        self.canvas.commit(self.hwnd, self.place.left, self.place.top, (self.opacity * 255.0).round() as u8);
    }

    /// `state` says what `draw` draws.
    fn paint(&mut self, place: Rect, state: String, draw: impl FnOnce(&mut Canvas)) {
        if (self.canvas.width, self.canvas.height) != (place.width, place.height) {
            self.canvas = Canvas::new(place.width, place.height);
            self.painted.clear();
        }
        let is_moved = self.place != place;
        self.place = place;
        if self.painted != state {
            self.canvas.clear();
            let (width, height) = (f64::from(place.width), f64::from(place.height));
            let radius = (height * 0.4).min(14.0);
            self.canvas.fill_round(0.0, 0.0, width, height, radius, PANEL);
            self.canvas.stroke_round(0.5, 0.5, width - 1.0, height - 1.0, radius, OUTLINE, 1.0);
            draw(&mut self.canvas);
            self.painted = state;
        } else if !is_moved {
            return;
        }
        self.commit();
    }

    fn show(&mut self, is_wanted: bool) {
        if self.is_wanted != is_wanted {
            self.is_wanted = is_wanted;
            self.faded_at = Instant::now();
        }
    }

    /// Without a fade.
    fn hide_now(&mut self) {
        self.is_wanted = false;
        self.opacity = 0.0;
        if self.is_visible {
            self.is_visible = false;
            unsafe { ShowWindow(self.hwnd, SW_HIDE) };
        }
    }

    /// One step of the fade. True while it goes on.
    fn fade(&mut self) -> bool {
        let target = if self.is_wanted { 1.0 } else { 0.0 };
        if self.opacity == target {
            return false;
        }
        let change = if crate::motion::is_still() { 1.0 } else { self.faded_at.elapsed().as_secs_f64() * 1000.0 / FADE_MS };
        self.faded_at = Instant::now();
        self.opacity = if self.is_wanted { (self.opacity + change).min(1.0) } else { (self.opacity - change).max(0.0) };
        if self.opacity == 0.0 && !self.is_wanted {
            self.hide_now();
            return false;
        }
        self.commit();
        if !self.is_visible {
            // The first picture is ready before the window shows.
            self.is_visible = true;
            unsafe { ShowWindow(self.hwnd, SW_SHOWNOACTIVATE) };
        }
        self.opacity != target
    }

    fn is_at(&self, point: (i32, i32)) -> bool {
        self.is_visible && self.is_wanted && holds(&self.place, point)
    }
}

impl Drop for Surface {
    fn drop(&mut self) {
        unsafe { DestroyWindow(self.hwnd) };
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Popup {
    Month(Month),
    Hidden,
}

/// A part of the windows under the pointer.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Target {
    Clock,
    /// The tray between its cells.
    Tray,
    Arrow,
    Layout,
    /// An icon by its place in the list of all icons that can show.
    Icon(usize),
    /// The other month, by the count of months, or 0 for today.
    Turn(i64),
    /// The rest of the popup.
    Popup,
}

impl Target {
    /// The island that a drag from here moves.
    fn island(self) -> Option<Kind> {
        match self {
            Target::Clock => Some(Kind::Clock),
            Target::Tray | Target::Arrow | Target::Layout => Some(Kind::Tray),
            _ => None,
        }
    }
}

/// The main button is down on a part.
struct Press {
    target: Target,
    start: (i32, i32),
    /// For an island.
    drag: Option<IslandDrag>,
    /// The place of the island before the drag, for Esc.
    before: Option<Place>,
    spot: Option<Spot>,
    /// The icon from the start of the press. The list can change meanwhile.
    icon: Option<TrayIcon>,
    is_icon_moving: bool,
    is_double: bool,
}

struct Painter {
    taskbar: &'static str,
    shared: Arc<Mutex<Shared>>,
    sender: mpsc::Sender<InputMessage>,
    settings: IslandSettings,
    monitors: Vec<Monitor>,
    monitors_at: Instant,
    clock: Surface,
    tray: Surface,
    popup: Surface,
    tip: Surface,
    ghost: Surface,
    reveals: [Reveal; 2],
    /// Since when the pointer is at the edge of the clock and of the tray.
    edge_since: [Option<Instant>; 2],
    /// The places of the clock and of the tray for this step.
    wanted: [Rect; 2],
    started: Instant,
    host: Option<TrayHost>,
    /// The start of the host failed for these settings, so it is not tried again and again.
    is_host_broken: bool,
    icons_version: u64,
    icons: Vec<TrayIcon>,
    pictures: Vec<(Arc<Picture>, IconPicture)>,
    opened: Option<Popup>,
    hovered: Option<Target>,
    hovered_since: Instant,
    /// The icon under the pointer knows that the pointer rests on it.
    rested: Option<TrayIcon>,
    has_tip: bool,
    press: Option<Press>,
    was_down: bool,
    layout_text: String,
}

impl Painter {
    fn new(taskbar: &'static str, shared: Arc<Mutex<Shared>>, sender: mpsc::Sender<InputMessage>) -> Painter {
        let settings = shared.lock().map(|shared| shared.settings.clone()).unwrap_or_else(|_| IslandSettings::read(|_| None));
        Painter {
            taskbar,
            shared,
            sender,
            settings,
            monitors: WindowsWorkspaceWindows::default().monitors(),
            monitors_at: Instant::now(),
            clock: Surface::new("Haribol clock", true),
            tray: Surface::new("Haribol tray", true),
            popup: Surface::new("Haribol island list", true),
            tip: Surface::new("Haribol island text", false),
            ghost: Surface::new("Haribol dragged icon", false),
            reveals: Default::default(),
            edge_since: [None; 2],
            wanted: [Rect { left: 0, top: 0, width: 1, height: 1 }; 2],
            started: Instant::now(),
            host: None,
            is_host_broken: false,
            icons_version: 0,
            icons: Vec::new(),
            pictures: Vec::new(),
            opened: None,
            hovered: None,
            hovered_since: Instant::now(),
            rested: None,
            has_tip: false,
            press: None,
            was_down: false,
            layout_text: String::new(),
        }
    }

    fn tell(&self, event: IslandEvent) {
        let _ = self.sender.send(InputMessage::Island(event));
    }

    fn tell_problem(&self, problem: String) {
        let _ = self.sender.send(InputMessage::Tell(SECTION, problem));
    }

    fn run(&mut self) {
        let mut message = Message::default();
        loop {
            let wait = if self.step() { FRAME_MS } else { POLL_MS };
            unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, wait, QS_ALLINPUT) };
            while unsafe { PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) } != 0 {
                if message.message == WM_QUIT {
                    return;
                }
                if ![self.clock.hwnd, self.tray.hwnd, self.popup.hwnd].contains(&message.hwnd) || !self.on_mouse(&message) {
                    unsafe { DispatchMessageW(&message) };
                }
            }
        }
    }

    /// False: the message is not for this module.
    fn on_mouse(&mut self, message: &Message) -> bool {
        let place = if message.hwnd == self.clock.hwnd { self.clock.place } else if message.hwnd == self.tray.hwnd { self.tray.place } else { self.popup.place };
        // The place is in the low and the high half of the value, with a sign.
        let point = (place.left + i32::from(message.lparam as u16 as i16), place.top + i32::from((message.lparam >> 16) as u16 as i16));
        match message.message {
            WM_LBUTTONDOWN | WM_LBUTTONDBLCLK => self.on_press(point, message.message == WM_LBUTTONDBLCLK),
            WM_LBUTTONUP => self.on_release(point),
            WM_RBUTTONUP => self.on_menu(point),
            WM_MBUTTONUP => {
                if let Some(icon) = self.icon_at(point) {
                    self.send(&icon, Gesture::MiddleClick, point);
                }
            }
            WM_MOUSEMOVE => {
                if let Some(icon) = self.icon_at(point).filter(|_| self.press.is_none()) {
                    self.send(&icon, Gesture::Move, point);
                }
            }
            WM_MOUSEWHEEL => {
                if let Some(Popup::Month(month)) = self.opened {
                    self.opened = Some(Popup::Month(month.moved(if (message.wparam >> 16) as u16 as i16 > 0 { -1 } else { 1 })));
                }
            }
            _ => return false,
        }
        true
    }

    /// The icons of the tray and the ones behind the arrow, by their place in the list.
    fn sides(&self) -> (Vec<usize>, Vec<usize>) {
        (0..self.icons.len()).partition(|place| !self.settings.hidden.has(&self.icons[*place]))
    }

    fn cells(&self) -> (i32, Vec<(Cell, i32, i32)>) {
        let (shown, hidden) = self.sides();
        tray_cells(shown.len(), !hidden.is_empty(), self.settings.shows_layout, self.settings.height)
    }

    fn target_at(&self, point: (i32, i32)) -> Option<Target> {
        if let Some(opened) = self.opened.filter(|_| self.popup.is_at(point)) {
            let (x, y) = (point.0 - self.popup.place.left, point.1 - self.popup.place.top);
            return Some(match opened {
                Popup::Hidden => {
                    let hidden = self.sides().1;
                    list_cell_at(hidden.len(), x, y).map_or(Target::Popup, |place| Target::Icon(hidden[place]))
                }
                Popup::Month(_) if y < MONTH_PAD + MONTH_TITLE => {
                    let right = self.popup.place.width - MONTH_PAD;
                    if x >= right - 32 { Target::Turn(1) } else if x >= right - 64 { Target::Turn(-1) } else { Target::Turn(0) }
                }
                Popup::Month(_) => Target::Popup,
            });
        }
        if self.clock.is_at(point) {
            return Some(Target::Clock);
        }
        if !self.tray.is_at(point) {
            return None;
        }
        let x = point.0 - self.tray.place.left;
        let cell = self.cells().1.into_iter().find(|(_, left, width)| x >= *left && x < left + width);
        Some(match cell {
            Some((Cell::Arrow, ..)) => Target::Arrow,
            Some((Cell::Layout, ..)) => Target::Layout,
            Some((Cell::Icon(place), ..)) => Target::Icon(self.sides().0[place]),
            None => Target::Tray,
        })
    }

    fn icon_at(&self, point: (i32, i32)) -> Option<TrayIcon> {
        match self.target_at(point) {
            Some(Target::Icon(place)) => self.icons.get(place).cloned(),
            _ => None,
        }
    }

    fn send(&self, icon: &TrayIcon, gesture: Gesture, point: (i32, i32)) {
        let window = icon.window as i32 as isize;
        unsafe {
            if !matches!(gesture, Gesture::Move | Gesture::Rest | Gesture::Leave) {
                // The program may open its window or its menu in front. Only the program that got the last click can allow it.
                AllowSetForegroundWindow(process_of(window));
            }
            for (message, wparam, lparam) in icon.messages(gesture, point) {
                SendNotifyMessageW(window, message, wparam, lparam);
            }
        }
    }

    fn on_press(&mut self, point: (i32, i32), is_double: bool) {
        let Some(target) = self.target_at(point) else {
            return;
        };
        self.leave_icon(point);
        let island = target.island();
        let drag = island.map(|kind| IslandDrag::new(point, &self.surface(kind).place, self.settings.place(kind).edge));
        let icon = if let Target::Icon(place) = target { self.icons.get(place).cloned() } else { None };
        self.press = Some(Press { target, start: point, drag, before: island.map(|kind| self.settings.place(kind).clone()), spot: None, icon, is_icon_moving: false, is_double });
        unsafe { SetCapture(match target {
            Target::Clock => self.clock.hwnd,
            _ if self.popup.is_at(point) => self.popup.hwnd,
            _ => self.tray.hwnd,
        }) };
    }

    fn surface(&self, kind: Kind) -> &Surface {
        if kind == Kind::Clock { &self.clock } else { &self.tray }
    }

    /// Follows the pointer while the button is down.
    fn follow(&mut self, pointer: (i32, i32), is_escape: bool) {
        let Some(mut press) = self.press.take() else {
            return;
        };
        if let (Some(kind), Some(drag)) = (press.target.island(), &mut press.drag) {
            if is_escape && drag.is_moving {
                if let Some(before) = press.before.take() {
                    *self.settings.place_mut(kind) = before;
                }
                unsafe { ReleaseCapture() };
                return;
            }
            let size = (self.surface(kind).place.width, self.surface(kind).place.height);
            if let Some(spot) = drag.follow(pointer, &self.monitors, size) {
                self.opened = None;
                let monitor = self.monitors[spot.monitor].name.clone();
                let place = self.settings.place_mut(kind);
                (place.edge, place.along, place.monitor) = (spot.edge, spot.place, monitor);
                press.spot = Some(spot);
            }
        } else if press.icon.is_some() {
            if is_escape {
                self.ghost.show(false);
                unsafe { ReleaseCapture() };
                return;
            }
            press.is_icon_moving |= (pointer.0 - press.start.0).abs().max((pointer.1 - press.start.1).abs()) >= DRAG_START;
            if press.is_icon_moving {
                // The list opens as the place for the icon.
                self.opened = Some(Popup::Hidden);
            }
        }
        self.press = Some(press);
    }

    fn on_release(&mut self, point: (i32, i32)) {
        unsafe { ReleaseCapture() };
        let Some(press) = self.press.take() else {
            return;
        };
        if let (Some(kind), Some(spot)) = (press.target.island(), press.spot) {
            let corner = self.monitors.get(spot.monitor).and_then(bounds_of).map(|bounds| (bounds.0, bounds.1));
            if let Some(corner) = corner {
                self.tell(IslandEvent::Placed(kind, spot, corner));
            }
            return;
        }
        if press.is_icon_moving {
            self.ghost.show(false);
            let Some(icon) = press.icon else {
                return;
            };
            let is_hidden = self.popup.is_at(point);
            if (is_hidden || self.tray.is_at(point)) && is_hidden != self.settings.hidden.has(&icon) {
                self.settings.hidden.set(&icon, is_hidden);
                self.tell(IslandEvent::Hidden(self.settings.hidden.text()));
            }
            return;
        }
        // The release beside the part is no click.
        if self.target_at(point) != Some(press.target) {
            return;
        }
        match press.target {
            Target::Clock => {
                let (year, month, _) = today();
                self.opened = if matches!(self.opened, Some(Popup::Month(_))) { None } else { Some(Popup::Month(Month { year, month })) };
            }
            Target::Arrow => self.opened = if self.opened == Some(Popup::Hidden) { None } else { Some(Popup::Hidden) },
            Target::Layout => {
                if let Err(problem) = WindowsLayouts.next() {
                    self.tell_problem(problem);
                }
            }
            Target::Icon(_) => {
                if let Some(icon) = press.icon {
                    self.send(&icon, if press.is_double { Gesture::DoubleClick } else { Gesture::Click }, point);
                }
            }
            Target::Turn(months) => {
                if let Some(Popup::Month(month)) = self.opened {
                    let (year, now, _) = today();
                    self.opened = Some(Popup::Month(if months == 0 { Month { year, month: now } } else { month.moved(months) }));
                }
            }
            Target::Tray | Target::Popup => {}
        }
    }

    fn on_menu(&mut self, point: (i32, i32)) {
        if let Some(icon) = self.icon_at(point) {
            self.leave_icon(point);
            self.send(&icon, Gesture::RightClick, point);
            return;
        }
        let Some(kind) = self.target_at(point).and_then(Target::island) else {
            return;
        };
        self.opened = None;
        self.popup.hide_now();
        let chosen = unsafe {
            let menu = CreatePopupMenu();
            AppendMenuW(menu, 0, SETTINGS_LINE, wide("Settings").as_ptr());
            AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null());
            AppendMenuW(menu, 0, HIDE_LINE, wide(if kind == Kind::Clock { "Hide the clock" } else { "Hide the tray" }).as_ptr());
            let (before, own) = (GetForegroundWindow(), self.surface(kind).hwnd);
            let chosen = choose(own, menu);
            // The focus goes back to the window that had it.
            if GetForegroundWindow() == own && before != 0 && IsWindowVisible(before) != 0 {
                SetForegroundWindow(before);
            }
            chosen
        };
        match chosen {
            SETTINGS_LINE => self.tell(IslandEvent::Settings),
            HIDE_LINE => {
                self.settings.place_mut(kind).is_on = false;
                self.tell(IslandEvent::Off(kind));
            }
            _ => {}
        }
    }

    fn leave_icon(&mut self, point: (i32, i32)) {
        if let Some(icon) = self.rested.take() {
            self.send(&icon, Gesture::Leave, point);
        }
        self.has_tip = false;
    }

    /// Takes the new settings and icons.
    fn read_state(&mut self) {
        // A drag changes the place itself until the button is up.
        if self.press.is_none() {
            let fresh = self.shared.lock().ok().and_then(|mut shared| std::mem::take(&mut shared.is_new).then(|| shared.settings.clone()));
            if let Some(fresh) = fresh {
                self.settings = fresh;
                self.is_host_broken = false;
            }
        }
        if !self.settings.tray.is_on {
            self.host = None;
        } else if self.host.is_none() && !self.is_host_broken {
            match TrayHost::start(self.taskbar, unsafe { GetCurrentThreadId() }) {
                Ok(host) => self.host = Some(host),
                Err(problem) => {
                    self.is_host_broken = true;
                    self.tell_problem(problem);
                }
            }
            self.icons_version = u64::MAX;
        }
        let version = self.host.as_ref().map_or(0, TrayHost::version);
        if version != self.icons_version {
            self.icons_version = version;
            let keys: Vec<String> = self.icons.iter().map(TrayIcon::key).collect();
            self.icons = self.host.as_ref().map(TrayHost::icons).unwrap_or_default();
            // Many programs change the picture of their icon all the time. Only another list has new places.
            if keys != self.icons.iter().map(TrayIcon::key).collect::<Vec<_>>() {
                self.hovered = None;
            }
            let icons = &self.icons;
            self.pictures.retain(|(known, _)| icons.iter().any(|icon| icon.picture.as_ref().is_some_and(|picture| Arc::ptr_eq(picture, known))));
            for picture in self.icons.iter().filter_map(|icon| icon.picture.as_ref()) {
                if !self.pictures.iter().any(|(known, _)| Arc::ptr_eq(known, picture)) {
                    if let Some(image) = IconPicture::from_pixels(picture.pixels.clone(), picture.side, picture.side) {
                        self.pictures.push((picture.clone(), image));
                    }
                }
            }
        }
        if self.monitors_at.elapsed() >= MONITORS_WAIT && !self.press.as_ref().is_some_and(|press| press.spot.is_some()) {
            self.monitors_at = Instant::now();
            self.monitors = WindowsWorkspaceWindows::default().monitors();
        }
        if self.settings.tray.is_on && self.settings.shows_layout {
            if let Some(layout) = WindowsLayouts.current() {
                self.layout_text = language_code(layout);
            }
        }
    }

    /// One look at the world. True while something moves.
    fn step(&mut self) -> bool {
        self.read_state();
        let hand = hand();
        if self.press.is_some() {
            self.follow(hand.pointer, hand.is_escape);
            // The release went to another window, for example at a change of the desktop.
            if !hand.is_down && self.press.as_ref().is_some_and(|press| press.start != hand.pointer) {
                self.on_release(hand.pointer);
            }
        } else {
            self.close_popup(hand.pointer, hand.is_down, hand.is_escape);
        }
        self.was_down = hand.is_down;
        self.place_islands(hand.pointer);
        self.draw_popup();
        self.hover(hand.pointer);
        self.draw_clock();
        self.draw_tray();
        self.draw_ghost(hand.pointer);
        let mut is_moving = self.press.is_some();
        for surface in [&mut self.clock, &mut self.tray, &mut self.popup, &mut self.tip, &mut self.ghost] {
            is_moving |= surface.fade();
        }
        is_moving
    }

    /// A click beside the popup or Esc closes it. The popup never has the focus, so no message tells about them.
    fn close_popup(&mut self, pointer: (i32, i32), is_down: bool, is_escape: bool) {
        if self.opened.is_none() {
            return;
        }
        let is_pressed = (is_down && !self.was_down) || [2, 4].into_iter().any(|key| unsafe { GetAsyncKeyState(key) } < 0);
        let is_own = self.popup.is_at(pointer) || self.clock.is_at(pointer) || self.tray.is_at(pointer);
        if is_escape || (is_pressed && !is_own) {
            self.opened = None;
        }
    }

    fn size_of(&mut self, kind: Kind) -> (i32, i32) {
        let height = self.settings.height;
        if kind == Kind::Tray {
            return (self.cells().0, height);
        }
        let (time, date) = self.clock_texts();
        let (_, date_left, width) = clock_columns(&mut self.clock.canvas, &time, &date, height);
        (if date.is_empty() { date_left } else { width }, height)
    }

    fn clock_texts(&self) -> (String, String) {
        (time_text(self.settings.shows_seconds), if self.settings.shows_date { date_text(today(), Some("ddd, d MMM")) } else { String::new() })
    }

    /// Finds the places of the islands and decides if each one shows.
    fn place_islands(&mut self, pointer: (i32, i32)) {
        let sizes = Kind::ALL.map(|kind| self.size_of(kind));
        let foreground = unsafe { GetForegroundWindow() };
        let is_own = process_of(foreground) == std::process::id() && unsafe { GetWindowLongPtrW(foreground, GWL_EXSTYLE) } & WS_EX_TOOLWINDOW as isize != 0;
        let frame = if foreground == 0 || is_own || is_desktop_or_shell(foreground) || unsafe { IsWindowVisible(foreground) == 0 || IsIconic(foreground) != 0 } { None } else { unsafe { crate::read_frame(foreground) } };
        let mut fixed: Option<Rect> = None;
        for (index, kind) in Kind::ALL.into_iter().enumerate() {
            let settings = self.settings.place(kind);
            let found = monitor_for(&self.monitors, &settings.monitor).cloned().and_then(|monitor| Some((bounds_of(&monitor)?, monitor))).filter(|_| settings.is_on);
            let edge = settings.edge;
            let Some((bounds, monitor)) = found else {
                self.reveals[index].set_shown(false);
                if kind == Kind::Clock { self.clock.show(false) } else { self.tray.show(false) }
                continue;
            };
            let mut place = place_on(&monitor.work_area, edge, settings.along, sizes[index]);
            if let Some(fixed) = &fixed {
                place = beside(fixed, place, &monitor.work_area, edge);
            }
            fixed = Some(place);
            let is_held = self.press.as_ref().is_some_and(|press| press.is_icon_moving || press.target.island() == Some(kind));
            let is_opener = match self.opened {
                Some(Popup::Month(_)) => kind == Kind::Clock,
                Some(Popup::Hidden) => kind == Kind::Tray,
                None => false,
            };
            let is_covered = frame.as_ref().is_some_and(|frame| overlap(frame, &place));
            let hides = match self.settings.hiding {
                Hiding::Never => false,
                Hiding::Covered => is_covered,
                Hiding::Always => true,
            };
            let is_shown = self.reveals[index].shown;
            // The gap between the island and the edge belongs to the island.
            let zone = Rect { left: place.left - GAP, top: place.top - GAP, width: place.width + 2 * GAP, height: place.height + 2 * GAP };
            // A click there belongs to the window at the edge, and the wait starts again.
            let since = (is_at_edge(&place, edge, bounds, pointer) && !hand().is_down).then(|| self.edge_since[index].unwrap_or_else(Instant::now));
            self.edge_since[index] = since;
            let look = Look {
                now: self.started.elapsed().as_millis() as u64,
                blocked: !is_held && is_full_screen(foreground, bounds),
                at_edge: since.is_some_and(|since| since.elapsed() >= EDGE_WAIT),
                inside: is_shown && holds(&zone, pointer),
                menu_open: is_held || is_opener,
            };
            let step = self.reveals[index].look(look, hides, 0);
            let is_shown = self.reveals[index].shown;
            let surface = if kind == Kind::Clock { &mut self.clock } else { &mut self.tray };
            surface.show(is_shown);
            if step == Step::HideNow {
                surface.hide_now();
            }
            if step == Step::HideNow && is_opener {
                self.opened = None;
            }
            self.wanted[index] = place;
        }
    }

    /// The part under the pointer, its text and the messages to its program.
    fn hover(&mut self, pointer: (i32, i32)) {
        let target = self.target_at(pointer).filter(|_| self.press.is_none());
        if target != self.hovered {
            self.leave_icon(pointer);
            self.hovered = target;
            self.hovered_since = Instant::now();
        }
        if self.hovered_since.elapsed() >= REST && !self.has_tip {
            self.has_tip = true;
            if let Some(Target::Icon(place)) = target {
                if let Some(icon) = self.icons.get(place).cloned() {
                    self.send(&icon, Gesture::Rest, pointer);
                    self.rested = Some(icon);
                }
            }
        }
        let text = match target.filter(|_| self.has_tip) {
            Some(Target::Icon(place)) => self.icons.get(place).and_then(TrayIcon::tip).unwrap_or_default().to_string(),
            Some(Target::Clock) if self.opened.is_none() => date_text(today(), None),
            _ => String::new(),
        };
        if text.is_empty() {
            self.tip.show(false);
            return;
        }
        let is_popup = self.popup.is_at(pointer);
        let (kind, island) = if self.clock.is_at(pointer) { (Kind::Clock, self.clock.place) } else { (Kind::Tray, self.tray.place) };
        let Some(area) = monitor_for(&self.monitors, &self.settings.place(kind).monitor).map(|monitor| monitor.work_area) else {
            return;
        };
        let lines: Vec<&str> = text.lines().map(str::trim).filter(|line| !line.is_empty()).take(TIP_LINES).collect();
        let width = lines.iter().map(|line| self.tip.canvas.text_width(line, 12)).fold(0.0, f64::max).min(420.0) as i32 + 22;
        let height = lines.len() as i32 * 17 + 12;
        // Beside the part under the pointer and not beside the whole island.
        let anchor = if is_popup { Rect { left: pointer.0, top: pointer.1 - 12, width: 1, height: 24 } } else { Rect { left: pointer.0, width: 1, ..island } };
        let place = popup_place(&anchor, (width, height), self.settings.place(kind).edge, &area);
        self.tip.paint(place, text.clone(), |canvas| {
            for (row, line) in lines.iter().enumerate() {
                canvas.draw_text(line, 9.0, 6.0 + row as f64 * 17.0, f64::from(width) - 14.0, 17.0, TEXT, 12, false, false);
            }
        });
        self.tip.show(true);
    }

    fn draw_clock(&mut self) {
        let (time, date) = self.clock_texts();
        let (place, height) = (self.wanted[0], self.settings.height);
        let is_lit = self.hovered == Some(Target::Clock) || matches!(self.opened, Some(Popup::Month(_)));
        self.clock.paint(place, format!("{time}|{date}|{is_lit}"), |canvas| {
            let (time_left, date_left, width) = clock_columns(canvas, &time, &date, height);
            if is_lit {
                draw_light(canvas, place.width, height);
            }
            let sizes = clock_fonts(height);
            canvas.draw_text(&time, f64::from(time_left), 0.0, f64::from(date_left), f64::from(height), TEXT, sizes.0, false, true);
            canvas.draw_text(&date, f64::from(date_left), 0.0, f64::from(width), f64::from(height), DIM, sizes.1, false, false);
        });
    }

    fn draw_tray(&mut self) {
        let (cells, shown) = (self.cells().1, self.sides().0);
        let (place, height, is_open) = (self.wanted[1], self.settings.height, self.opened == Some(Popup::Hidden));
        let edge = self.settings.tray.edge;
        let state = format!("{cells:?}|{:?}|{:?}|{is_open}|{edge:?}|{}", self.hovered, shown.iter().map(|place| self.icons[*place].picture.as_ref().map(Arc::as_ptr)).collect::<Vec<_>>(), self.layout_text);
        let (icons, pictures, hovered, layout) = (&self.icons, &self.pictures, self.hovered, &self.layout_text);
        self.tray.paint(place, state, |canvas| {
            let side = (f64::from(height) * 16.0 / 38.0).round();
            for (cell, left, width) in cells {
                let (left, width, middle) = (f64::from(left), f64::from(width), f64::from(height) / 2.0);
                let target = match cell {
                    Cell::Arrow => Target::Arrow,
                    Cell::Layout => Target::Layout,
                    Cell::Icon(place) => Target::Icon(shown[place]),
                };
                if hovered == Some(target) || (cell == Cell::Arrow && is_open) {
                    canvas.fill_round(left, middle - width / 2.0, width, width, 7.0, HOVER);
                }
                match cell {
                    // To the side where the list opens, and back while it is open.
                    Cell::Arrow => draw_arrow(canvas, left + width / 2.0, middle, (edge == haribol_core::dock::Edge::Top) == is_open),
                    Cell::Layout => canvas.draw_text(layout, left, 0.0, width, f64::from(height), TEXT, height * 13 / 38, true, false),
                    Cell::Icon(place) => draw_icon(canvas, pictures, &icons[shown[place]], left + (width - side) / 2.0, (middle - side / 2.0).round(), side),
                }
            }
        });
    }

    fn draw_popup(&mut self) {
        let Some(opened) = self.opened else {
            self.popup.show(false);
            return;
        };
        let kind = if opened == Popup::Hidden { Kind::Tray } else { Kind::Clock };
        let settings = self.settings.place(kind);
        let Some(area) = monitor_for(&self.monitors, &settings.monitor).map(|monitor| monitor.work_area).filter(|_| settings.is_on) else {
            self.opened = None;
            return;
        };
        let (edge, anchor) = (settings.edge, self.wanted[kind as usize]);
        let hidden = self.sides().1;
        let size = if opened == Popup::Hidden { list_size(hidden.len()) } else { (2 * MONTH_PAD + 7 * MONTH_DAY.0, 2 * MONTH_PAD + MONTH_TITLE + MONTH_NAMES + 6 * MONTH_DAY.1) };
        let mut place = popup_place(&anchor, size, edge, &area);
        if !edge.is_vertical() {
            // At the side of the arrow for the tray, and at the end of the island for an island in the right half.
            let is_right = 2 * anchor.left + anchor.width > 2 * area.left + area.width;
            let left = if is_right { anchor.left + anchor.width - size.0 } else { anchor.left };
            place.left = left.min(area.left + area.width - GAP - size.0).max(area.left + GAP);
        }
        let (now, hovered) = (today(), self.hovered);
        let state = format!("{opened:?}|{now:?}|{hovered:?}|{:?}", hidden.iter().map(|place| (self.icons[*place].name().to_string(), self.icons[*place].picture.as_ref().map(Arc::as_ptr))).collect::<Vec<_>>());
        let (icons, pictures) = (&self.icons, &self.pictures);
        self.popup.paint(place, state, |canvas| match opened {
            Popup::Month(month) => draw_month(canvas, month, now, hovered),
            Popup::Hidden => {
                if hidden.is_empty() {
                    canvas.draw_text("Drag icons here", 0.0, 0.0, f64::from(size.0), f64::from(size.1), DIM, 13, true, false);
                }
                for (index, icon) in hidden.iter().enumerate() {
                    let (left, top) = list_cell(index);
                    let (left, top, width) = (f64::from(left), f64::from(top), f64::from(LIST_CELL.0));
                    if hovered == Some(Target::Icon(*icon)) {
                        canvas.fill_round(left + 2.0, top + 2.0, width - 4.0, f64::from(LIST_CELL.1) - 4.0, 8.0, HOVER);
                    }
                    draw_icon(canvas, pictures, &icons[*icon], left + width / 2.0 - 12.0, top + 9.0, 24.0);
                    canvas.draw_text(icons[*icon].name(), left + 4.0, top + 37.0, width - 8.0, 20.0, TEXT, 12, true, false);
                }
            }
        });
        self.popup.show(true);
    }

    fn draw_ghost(&mut self, pointer: (i32, i32)) {
        let Some(icon) = self.press.as_ref().filter(|press| press.is_icon_moving).and_then(|press| press.icon.as_ref()) else {
            self.ghost.show(false);
            return;
        };
        let place = Rect { left: pointer.0 - 18, top: pointer.1 - 18, width: 36, height: 36 };
        let pictures = &self.pictures;
        self.ghost.paint(place, icon.key(), |canvas| draw_icon(canvas, pictures, icon, 10.0, 10.0, 16.0));
        self.ghost.show(true);
    }
}

/// The sizes of the letters of the time and of the date.
fn clock_fonts(height: i32) -> (i32, i32) {
    (height * 17 / 38, height * 13 / 38)
}

/// The left side of the time, the left side of the date and the width of the clock. Without a date its left side is the width.
fn clock_columns(canvas: &mut Canvas, time: &str, date: &str, height: i32) -> (i32, i32, i32) {
    let ((time_size, date_size), pad) = (clock_fonts(height), height * 10 / 38);
    let date_left = pad + canvas.measure(time, time_size, true) as i32 + if date.is_empty() { pad } else { height * 3 / 38 };
    let width = date_left + canvas.measure(date, date_size, false) as i32 + pad;
    (pad, date_left, width)
}

fn draw_light(canvas: &Canvas, width: i32, height: i32) {
    canvas.fill_round(4.0, 4.0, f64::from(width) - 8.0, f64::from(height) - 8.0, 10.0, HOVER);
}

fn draw_arrow(canvas: &Canvas, x: f64, y: f64, is_up: bool) {
    let rise = if is_up { 2.5 } else { -2.5 };
    canvas.stroke_line(&[(x - 5.0, y + rise), (x, y - rise), (x + 5.0, y + rise)], TEXT, 1.6);
}

fn draw_icon(canvas: &Canvas, pictures: &[(Arc<Picture>, IconPicture)], icon: &TrayIcon, left: f64, top: f64, side: f64) {
    if let Some((_, image)) = pictures.iter().find(|(known, _)| icon.picture.as_ref().is_some_and(|picture| Arc::ptr_eq(picture, known))) {
        canvas.draw_image(image.image, left, top, side, side);
    }
}

fn draw_month(canvas: &mut Canvas, month: Month, today: (i64, i64, i64), hovered: Option<Target>) {
    let (pad, right, title) = (f64::from(MONTH_PAD), f64::from(canvas.width - MONTH_PAD), f64::from(MONTH_TITLE));
    let name = date_text((month.year, month.month, 1), Some("MMMM yyyy"));
    canvas.draw_text(&name, pad + 4.0, pad - 4.0, right - 64.0 - pad, title, TEXT, 15, false, true);
    for (months, left) in [(-1, right - 64.0), (1, right - 32.0)] {
        if hovered == Some(Target::Turn(months)) {
            canvas.fill_round(left + 1.0, pad - 2.0, 30.0, 30.0, 8.0, HOVER);
        }
        let (x, y, side) = (left + 16.0, pad + 13.0, 2.5 * months as f64);
        canvas.stroke_line(&[(x - side, y - 5.0), (x + side, y), (x - side, y + 5.0)], TEXT, 1.6);
    }
    let first = first_day();
    let (width, height, names_top) = (f64::from(MONTH_DAY.0), f64::from(MONTH_DAY.1), pad + title);
    for column in 0..7 {
        let name = date_text(Month::date_of_weekday((first + column) % 7), Some("ddd"));
        canvas.draw_text(&name, pad + column as f64 * width, names_top, width, f64::from(MONTH_NAMES), DIM, 12, true, false);
    }
    let (empty, count) = month.days(first);
    for day in 1..=count {
        let cell = empty + day - 1;
        let (left, top) = (pad + (cell % 7) as f64 * width, names_top + f64::from(MONTH_NAMES) + (cell / 7) as f64 * height);
        let is_today = today == (month.year, month.month, day as i64);
        if is_today {
            canvas.fill_round(left + 4.0, top + 1.0, width - 8.0, height - 2.0, 8.0, ACCENT);
        }
        let is_free = matches!((first + (cell % 7) as i64) % 7, 5 | 6);
        canvas.draw_text(&day.to_string(), left, top, width, height, if is_today { 0xFFFF_FFFF } else if is_free { DIM } else { TEXT }, 14, true, is_today);
    }
}
