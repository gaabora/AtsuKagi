//! The windows of the islands (`core/src/islands.rs`): the clock, the tray with its hidden side, the month beside the clock, the text under the pointer, and the icon that the user drags. All of them are on one thread.
//! No window here takes the focus. The clicks on an icon go straight to the window of its program; the main thread only hears what it must save.

use crate::api::*;
use crate::dock_window::{hand, is_full_screen};
use crate::input::InputMessage;
use crate::input_api::*;
use crate::layout::{language_code, WindowsLayouts};
use crate::paint::{Canvas, IconPicture};
use crate::paint_api::{ShowWindow, SS_NOTIFY, SW_HIDE, WS_EX_LAYERED_STYLE, WS_EX_TOPMOST_STYLE, WS_POPUP};
use crate::tray_host::TrayHost;
use crate::tray_icon::{choose, wide, AppendMenuW, CreatePopupMenu, MF_CHECKED, MF_SEPARATOR};
use crate::window_api::{CreateWindowExW, DestroyWindow, GetForegroundWindow, SW_SHOWNOACTIVATE, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW};
use crate::workspace_windows::{is_desktop_or_shell, local_time, process_of, WindowsWorkspaceWindows};
use haribol_core::cron::date_of;
use haribol_core::dock::{bounds_of, monitor_for, Edge, Look, Reveal, Spot, Step};
use haribol_core::islands::*;
use haribol_core::text_locale::LayoutControl;
use haribol_core::tray_icons::{sides, Gesture, Picture, TrayIcon};
use haribol_core::workspaces::{Monitor, WorkspaceWindows};
use haribol_core::{Rect, WindowId};
use std::collections::HashMap;
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

const FRAME_MS: u32 = 10;
const POLL_MS: u32 = 150;
const FADE_MS: f64 = 140.0;
/// The time in which the tray opens, closes and moves its icons apart.
const GLIDE_MS: f64 = 160.0;
const PANEL: u32 = 0xF01C_1C22;
const OUTLINE: u32 = 0x40FF_FFFF;
const TEXT: u32 = 0xFFED_EDED;
const DIM: u32 = 0xFFA8_A8B0;
const ACCENT: u32 = 0xFF3D_7EFF;
const HOVER: u32 = 0x20FF_FFFF;
/// The gap where a dragged icon lands, the outline of the drop place, and the line before the joined clock.
const GAP_LIGHT: u32 = 0x38FF_FFFF;
const DROP_OUTLINE: u32 = 0x50FF_FFFF;
const FAINT_LINE: u32 = 0x38FF_FFFF;
const DROP_TEXT: &str = "Drag icons here to hide";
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
const JOIN_LINE: usize = 3;
const OPEN_LINE: usize = 4;
/// The shapes in the menu: rows from here, columns ten later.
const SHAPE_LINES: usize = 10;
const MF_POPUP: u32 = 0x10;
/// The hidden side that a drag opened closes after this time.
const AFTER_DROP: Duration = Duration::from_millis(2500);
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
    fn FindWindowExW(parent: Hwnd, after: Hwnd, class: *const u16, title: *const u16) -> Hwnd;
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

/// A menu of any program is open.
fn is_menu_open() -> bool {
    let (class, mut found) = (wide("#32768"), 0);
    // Some programs keep hidden menus. The limit is for a list that changes meanwhile.
    for _ in 0..16 {
        found = unsafe { FindWindowExW(0, found, class.as_ptr(), std::ptr::null()) };
        if found == 0 || unsafe { IsWindowVisible(found) } != 0 {
            break;
        }
    }
    found != 0
}

/// What the islands tell the main thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum IslandEvent {
    /// The user dragged an island to this place. The point is the left top corner of the monitor, as in `DockEvent::Placed`.
    Placed(Kind, Spot, (i32, i32)),
    /// The new values of `HiddenIcons` and `IconOrder`.
    Icons(String, String),
    /// The new value of `JoinClock`.
    Joined(bool),
    /// The new values of `TrayShape` and `TrayLines`.
    Shape(TrayShape, usize),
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

    /// `state` says what `draw` draws. `radius` is the one of the panel behind it. None: no panel.
    fn paint(&mut self, place: Rect, radius: Option<f64>, state: String, draw: impl FnOnce(&mut Canvas)) {
        if (self.canvas.width, self.canvas.height) != (place.width, place.height) {
            self.canvas = Canvas::new(place.width, place.height);
            self.painted.clear();
        }
        let is_moved = self.place != place;
        self.place = place;
        if self.painted != state {
            self.canvas.clear();
            let (width, height) = (f64::from(place.width), f64::from(place.height));
            if let Some(radius) = radius {
                self.canvas.fill_round(0.0, 0.0, width, height, radius, PANEL);
                self.canvas.stroke_round(0.5, 0.5, width - 1.0, height - 1.0, radius, OUTLINE, 1.0);
            }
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

/// The corners of a panel. For an island `height` is the one of a row, so more rows do not change them.
fn radius_of(height: i32) -> Option<f64> {
    Some((f64::from(height) * 0.4).min(14.0))
}

/// Numbers that go to new values in a short time.
struct Glide<const N: usize> {
    from: [f64; N],
    to: [f64; N],
    since: Instant,
}

impl<const N: usize> Glide<N> {
    fn new(at: [f64; N]) -> Glide<N> {
        Glide { from: at, to: at, since: Instant::now() }
    }

    fn aim(&mut self, to: [f64; N], is_at_once: bool) {
        if is_at_once {
            (self.from, self.to) = (to, to);
        } else if self.to != to {
            (self.from, self.to, self.since) = (self.now(), to, Instant::now());
        }
    }

    fn is_moving(&self) -> bool {
        self.from != self.to && self.since.elapsed().as_secs_f64() * 1000.0 < GLIDE_MS
    }

    fn now(&self) -> [f64; N] {
        let rest = (1.0 - self.since.elapsed().as_secs_f64() * 1000.0 / GLIDE_MS).clamp(0.0, 1.0).powi(3);
        std::array::from_fn(|place| self.to[place] + (self.from[place] - self.to[place]) * rest)
    }
}

/// The joined clock: its lines and its size.
#[derive(Clone, Debug, Default, PartialEq)]
struct ClockFace {
    /// The time and the date are beside each other.
    is_flat: bool,
    times: Vec<String>,
    dates: Vec<String>,
    size: (i32, i32),
}

/// A part of the windows under the pointer.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Target {
    /// Also the clock that is joined with the tray.
    Clock,
    /// The tray between its cells.
    Tray,
    Arrow,
    Layout,
    /// The hidden side without icons.
    DropPlace,
    /// An icon by its place in the list of all icons that can show.
    Icon(usize),
    /// The other month, by the count of months, or 0 for today.
    Turn(i64),
    /// The rest of the popup.
    Popup,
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
    /// The side of the icon (true for the hidden one) and its place there, before the drag and if the button goes up now. None: the pointer is not on the island.
    origin: (bool, usize),
    landing: Option<(bool, usize)>,
    is_double: bool,
}

const NOWHERE: Rect = Rect { left: 0, top: 0, width: 1, height: 1 };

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
    month: Option<Month>,
    /// The hidden side of the tray is open.
    is_open: bool,
    /// A drag opened it, so it closes soon after the drop.
    is_open_for_drag: bool,
    /// The last time when the open side had a reason to stay.
    used_at: Instant,
    /// The icons on both sides by their place in `icons`. None is the gap of the dragged icon.
    away: Vec<Option<usize>>,
    stay: Vec<Option<usize>>,
    plan: TrayPlan,
    face: ClockFace,
    /// The tray when it is open.
    open_place: Rect,
    /// The tray when it is closed.
    rest_place: Rect,
    tray_area: Rect,
    /// Left, top, right and bottom of the tray.
    tray_glide: Glide<4>,
    /// The icons and the arrow, from the right lower corner of the tray, or from the left upper one of a mirrored tray.
    slots: HashMap<String, Glide<2>>,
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
            wanted: [NOWHERE; 2],
            started: Instant::now(),
            host: None,
            is_host_broken: false,
            icons_version: 0,
            icons: Vec::new(),
            pictures: Vec::new(),
            month: None,
            is_open: false,
            is_open_for_drag: false,
            used_at: Instant::now(),
            away: Vec::new(),
            stay: Vec::new(),
            plan: tray_plan(&TrayParts { height: 38, shape: TrayShape::Rows, lines: 1, hidden: 0, shown: 0, has_layout: false, drop_place: None, is_mirrored: false }, None),
            face: ClockFace::default(),
            open_place: NOWHERE,
            rest_place: NOWHERE,
            tray_area: NOWHERE,
            tray_glide: Glide::new([0.0; 4]),
            slots: HashMap::new(),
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
                if let Some(month) = self.month {
                    self.month = Some(month.moved(if (message.wparam >> 16) as u16 as i16 > 0 { -1 } else { 1 }));
                }
            }
            _ => return false,
        }
        true
    }

    /// The keys of the icons, and their places on the hidden side and on the other one.
    fn icon_sides(&self) -> (Vec<String>, Vec<usize>, Vec<usize>) {
        let keys: Vec<String> = self.icons.iter().map(TrayIcon::key).collect();
        let (hidden, shown) = sides(&keys, &self.settings.hidden, &self.settings.order);
        (keys, hidden, shown)
    }

    /// The icons of both sides as they show now: during a drag the icon is out, and its gap is where it lands.
    fn read_sides(&mut self) {
        let (_, hidden, shown) = self.icon_sides();
        let mut both = [hidden, shown].map(|side| side.into_iter().map(Some).collect::<Vec<_>>());
        if let Some((press, icon)) = self.press.as_ref().filter(|press| press.is_icon_moving).and_then(|press| Some((press, press.icon.as_ref()?))) {
            // The program can take its icon away meanwhile. Then there is no gap.
            if let Some(dragged) = self.icons.iter().position(|known| known.window == icon.window && known.key() == icon.key()) {
                both.iter_mut().for_each(|side| side.retain(|place| *place != Some(dragged)));
                let (is_hidden, place) = press.landing.unwrap_or(press.origin);
                let side = &mut both[usize::from(!is_hidden)];
                side.insert(place.min(side.len()), None);
            }
        }
        [self.away, self.stay] = both;
    }

    /// The places in the tray for its icons, on this work area.
    fn plan_tray(&mut self, area: &Rect) {
        self.read_sides();
        let settings = &self.settings;
        let (height, shape) = (settings.height, settings.shape);
        let is_dragged = self.press.as_ref().is_some_and(|press| press.is_icon_moving);
        let is_free = self.away.iter().all(Option::is_none);
        let canvas = &mut self.clock.canvas;
        // A column has a sign and no text.
        let drop_length = if shape == TrayShape::Rows { canvas.text_width(DROP_TEXT, drop_font(height)) as i32 + 16 } else { cell_side(height) };
        let mut parts = TrayParts {
            height,
            shape,
            lines: settings.lines,
            hidden: self.away.len(),
            // A place for a drop, also when all icons are hidden.
            shown: self.stay.len().max(usize::from(is_dragged)),
            has_layout: settings.shows_layout,
            drop_place: is_free.then_some(drop_length),
            is_mirrored: is_mirrored(settings.tray.edge, settings.tray.along, shape),
        };
        let (is_joined, has_date, has_seconds) = (settings.is_joined(), settings.shows_date, settings.shows_seconds);
        let mut face = |lines: usize| is_joined.then(|| clock_face(canvas, has_date, has_seconds, shape, lines, height));
        parts.lines = lines_that_fit(&parts, area, |lines| face(lines).map(|face| face.size));
        let face = face(parts.lines);
        self.plan = tray_plan(&parts, face.as_ref().map(|face| face.size));
        self.face = face.unwrap_or_default();
    }

    /// A cell of the tray on the screen.
    fn on_screen(&self, cell: &Rect) -> Rect {
        let tray = &self.tray.place;
        let (left, top) = if self.plan.is_mirrored { (0, 0) } else { (tray.width - self.plan.size.0, tray.height - self.plan.size.1) };
        Rect { left: tray.left + left + cell.left, top: tray.top + top + cell.top, ..*cell }
    }

    /// Where a list or a text beside a part of the tray goes away from: the part along the island, the whole island across it, and the edge for `popup_place`.
    fn beside_cell(&self, cell: &Rect, area: &Rect) -> (Rect, Edge) {
        let (cell, tray) = (self.on_screen(cell), self.tray.place);
        let anchor = if self.plan.shape == TrayShape::Rows { Rect { left: cell.left, width: cell.width, ..tray } } else { Rect { top: cell.top, height: cell.height, ..tray } };
        (anchor, popup_edge(self.settings.tray.edge, self.plan.shape, &tray, area))
    }

    /// The island that a drag from here moves.
    fn island_of(&self, target: Target) -> Option<Kind> {
        match target {
            Target::Clock if !self.settings.is_joined() => Some(Kind::Clock),
            Target::Clock | Target::Tray | Target::Arrow | Target::Layout | Target::DropPlace => Some(Kind::Tray),
            _ => None,
        }
    }

    fn target_at(&self, point: (i32, i32)) -> Option<Target> {
        if self.month.is_some() && self.popup.is_at(point) {
            let (x, y) = (point.0 - self.popup.place.left, point.1 - self.popup.place.top);
            let right = self.popup.place.width - MONTH_PAD;
            return Some(if y >= MONTH_PAD + MONTH_TITLE {
                Target::Popup
            } else {
                Target::Turn(if x >= right - 32 { 1 } else if x >= right - 64 { -1 } else { 0 })
            });
        }
        if self.clock.is_at(point) {
            return Some(Target::Clock);
        }
        if !self.tray.is_at(point) {
            return None;
        }
        let corner = self.on_screen(&Rect { left: 0, top: 0, width: 0, height: 0 });
        let inside = (point.0 - corner.left, point.1 - corner.top);
        Some(match self.plan.cell_at(inside) {
            Some(Cell::Clock) => Target::Clock,
            Some(Cell::Arrow) => Target::Arrow,
            Some(Cell::Layout) => Target::Layout,
            Some(Cell::Icon(place)) => self.stay.get(place).copied().flatten().map_or(Target::Tray, Target::Icon),
            Some(Cell::Hidden(place)) if self.is_open => self.away.get(place).copied().flatten().map_or(Target::Tray, Target::Icon),
            None if self.is_open && self.plan.drop_place.is_some_and(|place| holds(&place, inside)) => Target::DropPlace,
            _ => Target::Tray,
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
        let island = self.island_of(target);
        // The hidden side opens and closes, so the place of the tray is the one of the closed island.
        let drag = island.map(|kind| IslandDrag::new(point, if kind == Kind::Clock { &self.clock.place } else { &self.rest_place }, self.settings.place(kind).edge));
        let mut origin = (false, 0);
        let icon = if let Target::Icon(place) = target {
            let side = |side: &[Option<usize>]| side.iter().position(|known| *known == Some(place));
            origin = side(&self.away).map(|at| (true, at)).or(side(&self.stay).map(|at| (false, at))).unwrap_or_default();
            self.icons.get(place).cloned()
        } else {
            None
        };
        self.press = Some(Press { target, start: point, drag, before: island.map(|kind| self.settings.place(kind).clone()), spot: None, icon, is_icon_moving: false, origin, landing: None, is_double });
        let owner = [&self.popup, &self.clock].into_iter().find(|surface| surface.is_at(point)).unwrap_or(&self.tray);
        unsafe { SetCapture(owner.hwnd) };
    }

    fn surface(&self, kind: Kind) -> &Surface {
        if kind == Kind::Clock { &self.clock } else { &self.tray }
    }

    /// Follows the pointer while the button is down.
    fn follow(&mut self, pointer: (i32, i32), is_escape: bool) {
        let Some(mut press) = self.press.take() else {
            return;
        };
        if let (Some(kind), Some(drag)) = (self.island_of(press.target), &mut press.drag) {
            if is_escape && drag.is_moving {
                if let Some(before) = press.before.take() {
                    *self.settings.place_mut(kind) = before;
                }
                unsafe { ReleaseCapture() };
                return;
            }
            let size = if kind == Kind::Clock { (self.clock.place.width, self.clock.place.height) } else { self.plan.closed };
            if let Some(spot) = drag.follow(pointer, &self.monitors, size) {
                self.month = None;
                let monitor = self.monitors[spot.monitor].name.clone();
                let place = self.settings.place_mut(kind);
                (place.edge, place.along, place.monitor) = (spot.edge, spot.place, monitor);
                press.spot = Some(spot);
            }
        } else if press.icon.is_some() {
            if is_escape {
                self.ghost.hide_now();
                unsafe { ReleaseCapture() };
                return;
            }
            let way = (pointer.0 - press.start.0).abs().max((pointer.1 - press.start.1).abs());
            press.is_icon_moving |= way >= DRAG_START;
            if press.is_icon_moving {
                if !self.is_open {
                    (self.is_open, self.is_open_for_drag) = (true, true);
                }
                let (cell, tray) = (cell_side(self.settings.height), self.open_place);
                // A little beside the island counts too, because the island changes its size under the pointer.
                let near = Rect { left: tray.left - cell, top: tray.top - cell, width: tray.width + 2 * cell, height: tray.height + 2 * cell };
                let old = press.landing.unwrap_or(press.origin);
                press.landing = if !holds(&near, pointer) {
                    None
                } else if way < cell / 2 {
                    // The island opens under the pointer, so a very short drag changes nothing.
                    Some(press.origin)
                } else {
                    Some(self.plan.landing((pointer.0 - tray.left, pointer.1 - tray.top), old.0).unwrap_or(old))
                };
            }
        }
        self.press = Some(press);
    }

    fn on_release(&mut self, point: (i32, i32)) {
        unsafe { ReleaseCapture() };
        let Some(press) = self.press.take() else {
            return;
        };
        if let (Some(kind), Some(spot)) = (self.island_of(press.target), press.spot) {
            let corner = self.monitors.get(spot.monitor).and_then(bounds_of).map(|bounds| (bounds.0, bounds.1));
            if let Some(corner) = corner {
                self.tell(IslandEvent::Placed(kind, spot, corner));
            }
            return;
        }
        if press.is_icon_moving {
            self.ghost.hide_now();
            self.used_at = Instant::now();
            if let (Some(icon), Some(landing)) = (press.icon, press.landing.filter(|landing| *landing != press.origin)) {
                self.drop_icon(&icon, landing);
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
                self.month = if self.month.is_some() { None } else { Some(Month { year, month }) };
            }
            Target::Arrow => self.turn_open(),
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
                if let Some(month) = self.month {
                    let (year, now, _) = today();
                    self.month = Some(if months == 0 { Month { year, month: now } } else { month.moved(months) });
                }
            }
            Target::Tray | Target::DropPlace | Target::Popup => {}
        }
    }

    /// Gives an icon its new side and place.
    fn drop_icon(&mut self, icon: &TrayIcon, (is_hidden, place): (bool, usize)) {
        let (keys, hidden, shown) = self.icon_sides();
        let Some(dragged) = self.icons.iter().position(|known| known.window == icon.window && known.key() == icon.key()) else {
            return;
        };
        let mut both = [hidden, shown].map(|side| side.into_iter().filter(|known| *known != dragged).collect::<Vec<_>>());
        let side = &mut both[usize::from(!is_hidden)];
        let place = place.min(side.len());
        side.insert(place, dragged);
        let [hidden, shown] = both.map(|side| side.into_iter().map(|known| keys[known].clone()).collect::<Vec<_>>());
        self.settings.hidden.set(&keys[dragged], is_hidden);
        self.settings.order.arrange(&hidden, &shown, (is_hidden, place));
        self.tell(IslandEvent::Icons(self.settings.hidden.text(), self.settings.order.text()));
    }

    fn turn_open(&mut self) {
        (self.is_open, self.is_open_for_drag, self.used_at) = (!self.is_open, false, Instant::now());
    }

    fn on_menu(&mut self, point: (i32, i32)) {
        if let Some(icon) = self.icon_at(point) {
            self.leave_icon(point);
            self.send(&icon, Gesture::RightClick, point);
            return;
        }
        let Some((target, kind)) = self.target_at(point).and_then(|target| Some((target, self.island_of(target)?))) else {
            return;
        };
        self.month = None;
        self.popup.hide_now();
        let (is_joined, is_clock) = (self.settings.is_joined(), target == Target::Clock);
        let shape = (self.settings.shape, self.settings.lines);
        let chosen = unsafe {
            let menu = CreatePopupMenu();
            let add = |menu: isize, line: usize, text: &str, is_checked: bool| AppendMenuW(menu, if is_checked { MF_CHECKED } else { 0 }, line, wide(text).as_ptr());
            if kind == Kind::Tray {
                add(menu, OPEN_LINE, if self.is_open { "Hide icons" } else { "Show hidden icons" }, false);
                let shapes = CreatePopupMenu();
                for lines in 1..=3 {
                    add(shapes, SHAPE_LINES + lines, &format!("{lines} row{}", if lines == 1 { "" } else { "s" }), shape == (TrayShape::Rows, lines));
                }
                for lines in 1..=3 {
                    add(shapes, SHAPE_LINES + 10 + lines, &format!("{lines} column{}", if lines == 1 { "" } else { "s" }), shape == (TrayShape::Columns, lines));
                }
                AppendMenuW(menu, MF_POPUP, shapes as usize, wide("Shape").as_ptr());
            }
            if self.settings.tray.is_on && self.settings.clock.is_on {
                add(menu, JOIN_LINE, if is_joined { "Separate the clock" } else if is_clock { "Join with the tray" } else { "Join with the clock" }, false);
            }
            AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null());
            add(menu, SETTINGS_LINE, "Settings", false);
            add(menu, HIDE_LINE, if is_clock { "Hide the clock" } else { "Hide the tray" }, false);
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
                let kind = if is_clock { Kind::Clock } else { Kind::Tray };
                self.settings.place_mut(kind).is_on = false;
                self.tell(IslandEvent::Off(kind));
            }
            JOIN_LINE => {
                self.settings.joins_clock = !is_joined;
                self.tell(IslandEvent::Joined(!is_joined));
            }
            OPEN_LINE => self.turn_open(),
            line if line > SHAPE_LINES => {
                let shape = if line > SHAPE_LINES + 10 { (TrayShape::Columns, line - SHAPE_LINES - 10) } else { (TrayShape::Rows, line - SHAPE_LINES) };
                (self.settings.shape, self.settings.lines) = shape;
                self.tell(IslandEvent::Shape(shape.0, shape.1));
            }
            _ => {}
        }
        self.used_at = Instant::now();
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
        self.close_side(hand.pointer);
        self.was_down = hand.is_down;
        self.place_islands(hand.pointer);
        self.draw_popup();
        self.hover(hand.pointer);
        self.draw_clock();
        self.draw_tray();
        self.draw_ghost(hand.pointer);
        let mut is_moving = self.press.is_some() || self.tray_glide.is_moving() || self.slots.values().any(Glide::is_moving);
        for surface in [&mut self.clock, &mut self.tray, &mut self.popup, &mut self.tip, &mut self.ghost] {
            is_moving |= surface.fade();
        }
        is_moving
    }

    /// A click beside the popup or Esc closes it. The popup never has the focus, so no message tells about them.
    fn close_popup(&mut self, pointer: (i32, i32), is_down: bool, is_escape: bool) {
        if self.month.is_none() {
            return;
        }
        let is_pressed = (is_down && !self.was_down) || [2, 4].into_iter().any(|key| unsafe { GetAsyncKeyState(key) } < 0);
        let is_own = self.popup.is_at(pointer) || self.clock.is_at(pointer) || self.tray.is_at(pointer);
        if is_escape || (is_pressed && !is_own) {
            self.month = None;
        }
    }

    /// The hidden icons go away again after some time without the pointer.
    fn close_side(&mut self, pointer: (i32, i32)) {
        if !self.is_open {
            return;
        }
        if self.press.is_some() || self.tray.is_at(pointer) || self.month.is_some() || is_menu_open() {
            self.used_at = Instant::now();
        }
        let wait = if self.is_open_for_drag { AFTER_DROP } else { Duration::from_secs(self.settings.hide_again) };
        if !wait.is_zero() && self.used_at.elapsed() >= wait {
            self.is_open = false;
        }
    }

    fn clock_size(&mut self) -> (i32, i32) {
        let height = self.settings.height;
        let (time, date) = self.clock_texts();
        let (_, date_left, width) = clock_columns(&mut self.clock.canvas, &time, &date, height);
        (if date.is_empty() { date_left } else { width }, height)
    }

    /// The place of the tray for this step. It goes to a new size in a short time.
    fn place_tray(&mut self, area: &Rect, clock: Option<Rect>) -> Rect {
        let was_mirrored = self.plan.is_mirrored;
        self.plan_tray(area);
        let (edge, along) = (self.settings.tray.edge, self.settings.tray.along);
        let mut rest = place_on(area, edge, along, self.plan.closed);
        if let Some(clock) = &clock {
            rest = beside(clock, rest, area, edge);
        }
        (self.rest_place, self.open_place) = (rest, opened(&rest, self.plan.size, area, self.plan.is_mirrored));
        let target = if self.is_open { self.open_place } else { rest };
        let is_at_once = !self.tray.is_visible || self.tray_area != *area || self.plan.is_mirrored != was_mirrored || self.press.as_ref().is_some_and(|press| press.spot.is_some()) || crate::motion::is_still();
        self.tray_area = *area;
        self.tray_glide.aim([target.left, target.top, target.left + target.width, target.top + target.height].map(f64::from), is_at_once);
        let [left, top, right, bottom] = self.tray_glide.now().map(|side| side.round() as i32);
        self.move_slots(is_at_once);
        Rect { left, top, width: (right - left).max(1), height: (bottom - top).max(1) }
    }

    /// The icons and the arrow go to their places.
    fn move_slots(&mut self, is_at_once: bool) {
        let mut slots = HashMap::new();
        for (cell, rect) in &self.plan.cells {
            let name = match cell {
                Cell::Arrow => "arrow".to_string(),
                Cell::Hidden(_) | Cell::Icon(_) => match self.icon_of(*cell) {
                    Some(place) => self.slot_name(place),
                    None => continue,
                },
                _ => continue,
            };
            let to = if self.plan.is_mirrored { [rect.left, rect.top] } else { [self.plan.size.0 - rect.left, self.plan.size.1 - rect.top] }.map(f64::from);
            let mut slot = self.slots.remove(&name).unwrap_or_else(|| Glide::new(to));
            slot.aim(to, is_at_once);
            slots.insert(name, slot);
        }
        self.slots = slots;
    }

    fn slot_name(&self, icon: usize) -> String {
        format!("{}@{}", self.icons[icon].key(), self.icons[icon].window)
    }

    /// The icon in a cell. None for the gap.
    fn icon_of(&self, cell: Cell) -> Option<usize> {
        match cell {
            Cell::Hidden(place) => self.away.get(place).copied().flatten(),
            Cell::Icon(place) => self.stay.get(place).copied().flatten(),
            _ => None,
        }
    }

    fn clock_texts(&self) -> (String, String) {
        (time_text(self.settings.shows_seconds), if self.settings.shows_date { date_text(today(), Some("ddd, d MMM")) } else { String::new() })
    }

    /// Finds the places of the islands and decides if each one shows.
    fn place_islands(&mut self, pointer: (i32, i32)) {
        let is_joined = self.settings.is_joined();
        // The bounds and the work area of the monitor of each island that shows.
        let spots = Kind::ALL.map(|kind| {
            let settings = self.settings.place(kind);
            let monitor = monitor_for(&self.monitors, &settings.monitor).filter(|_| settings.is_on && !(is_joined && kind == Kind::Clock))?;
            Some((bounds_of(monitor)?, monitor.work_area))
        });
        let mut places = [self.clock.place, self.tray.place];
        let clock_size = self.clock_size();
        if let Some((_, area)) = &spots[0] {
            places[0] = place_on(area, self.settings.clock.edge, self.settings.clock.along, clock_size);
        }
        if let Some((_, area)) = &spots[1] {
            places[1] = self.place_tray(area, spots[0].is_some().then_some(places[0]));
            // The open tray moves a clock aside.
            if let Some((_, area)) = spots[0].as_ref().filter(|_| self.is_open || self.tray_glide.is_moving()) {
                places[0] = beside(&places[1], places[0], area, self.settings.clock.edge);
            }
        }
        let foreground = unsafe { GetForegroundWindow() };
        let is_own = process_of(foreground) == std::process::id() && unsafe { GetWindowLongPtrW(foreground, GWL_EXSTYLE) } & WS_EX_TOOLWINDOW as isize != 0;
        let frame = if foreground == 0 || is_own || is_desktop_or_shell(foreground) || unsafe { IsWindowVisible(foreground) == 0 || IsIconic(foreground) != 0 } { None } else { unsafe { crate::read_frame(foreground) } };
        for (index, kind) in Kind::ALL.into_iter().enumerate() {
            let (edge, place) = (self.settings.place(kind).edge, places[index]);
            let Some((bounds, _)) = spots[index] else {
                self.reveals[index].set_shown(false);
                if kind == Kind::Clock { self.clock.show(false) } else { self.tray.show(false) }
                continue;
            };
            let is_held = self.press.as_ref().is_some_and(|press| press.is_icon_moving || self.island_of(press.target) == Some(kind));
            let is_opener = self.month.is_some() && (kind == Kind::Clock || is_joined);
            // The hidden side is open only for a short time, so it does not count.
            let is_covered = frame.as_ref().is_some_and(|frame| overlap(frame, if kind == Kind::Tray { &self.rest_place } else { &place }));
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
                self.month = None;
            }
            if kind == Kind::Tray && matches!(step, Step::Hide | Step::HideNow) {
                self.is_open = false;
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
            Some(Target::Clock) if self.month.is_none() => date_text(today(), None),
            Some(Target::Arrow) => format!("Hidden icons. Drag an icon {} the line to hide it", match (self.plan.shape, self.plan.is_mirrored) {
                (TrayShape::Rows, false) => "to the left of",
                (TrayShape::Rows, true) => "to the right of",
                (TrayShape::Columns, false) => "above",
                (TrayShape::Columns, true) => "below",
            }),
            Some(Target::DropPlace) => "Drag an icon here to hide it".to_string(),
            _ => String::new(),
        };
        if text.is_empty() {
            self.tip.show(false);
            return;
        }
        let is_clock = self.clock.is_at(pointer);
        let Some(area) = monitor_for(&self.monitors, &self.settings.place(if is_clock { Kind::Clock } else { Kind::Tray }).monitor).map(|monitor| monitor.work_area) else {
            return;
        };
        // Beside the part under the pointer and not beside the whole island.
        let cell = self.plan.cells.iter().map(|(cell, rect)| (Some(*cell), *rect)).chain(self.plan.drop_place.map(|place| (None, place))).find(|(cell, _)| match (cell, target) {
            (Some(Cell::Arrow), Some(Target::Arrow)) | (Some(Cell::Clock), Some(Target::Clock)) | (None, Some(Target::DropPlace)) => true,
            (Some(cell), Some(Target::Icon(place))) => self.icon_of(*cell) == Some(place),
            _ => false,
        });
        let (anchor, edge) = match cell.filter(|_| !is_clock) {
            Some((_, rect)) => self.beside_cell(&rect, &area),
            None => (self.clock.place, self.settings.clock.edge),
        };
        let lines: Vec<&str> = text.lines().map(str::trim).filter(|line| !line.is_empty()).take(TIP_LINES).collect();
        let width = lines.iter().map(|line| self.tip.canvas.text_width(line, 12)).fold(0.0, f64::max).min(420.0) as i32 + 22;
        let height = lines.len() as i32 * 17 + 12;
        let place = popup_place(&anchor, (width, height), edge, &area);
        self.tip.paint(place, radius_of(height), text.clone(), |canvas| {
            for (row, line) in lines.iter().enumerate() {
                canvas.draw_text(line, 9.0, 6.0 + row as f64 * 17.0, f64::from(width) - 14.0, 17.0, TEXT, 12, false, false);
            }
        });
        self.tip.show(true);
    }

    fn draw_clock(&mut self) {
        let (time, date) = self.clock_texts();
        let (place, height) = (self.wanted[0], self.settings.height);
        let is_lit = self.hovered == Some(Target::Clock) || self.month.is_some();
        self.clock.paint(place, radius_of(height), format!("{time}|{date}|{is_lit}"), |canvas| {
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
        let (place, height, hovered) = (self.wanted[1], self.settings.height, self.hovered);
        // The picture is the open island. The window shows as much of its right or lower end as there is room, or of the left or upper end of a mirrored one.
        let (over_x, over_y) = (f64::from(place.width), f64::from(place.height));
        let is_mirrored = self.plan.is_mirrored;
        let (left, top) = if is_mirrored { (0.0, 0.0) } else { (over_x - f64::from(self.plan.size.0), over_y - f64::from(self.plan.size.1)) };
        let is_rows = self.plan.shape == TrayShape::Rows;
        let pad = f64::from(tray_pad(height));
        // A part of the hidden side shows when it is whole in the window.
        let end = if is_rows { over_x } else { over_y } - pad;
        let is_free = |[x, y, width, long]: [f64; 4]| {
            let (start, length) = if is_rows { (x, width) } else { (y, long) };
            if is_mirrored { start + length < end + 1.0 } else { start > pad - 1.0 }
        };
        let move_to = |rect: &Rect| [f64::from(rect.left) + left, f64::from(rect.top) + top, f64::from(rect.width), f64::from(rect.height)];
        let slot = |name: &str, rect: &Rect| self.slots.get(name).map_or(move_to(rect), |slot| {
            let [x, y] = slot.now();
            let [x, y] = if is_mirrored { [x, y] } else { [over_x - x, over_y - y] };
            [x.round(), y.round(), f64::from(rect.width), f64::from(rect.height)]
        });
        let is_dragged = self.press.as_ref().is_some_and(|press| press.is_icon_moving);
        let mut arrow = [0.0; 4];
        let mut drawn = Vec::new();
        for (cell, rect) in &self.plan.cells {
            let icon = self.icon_of(*cell);
            let at = match cell {
                Cell::Arrow => slot("arrow", rect),
                Cell::Hidden(_) | Cell::Icon(_) => icon.map_or(move_to(rect), |icon| slot(&self.slot_name(icon), rect)),
                _ => move_to(rect),
            };
            if *cell == Cell::Arrow {
                arrow = at;
            }
            // The clock and its room go up to the end of the island and always show.
            if *cell == Cell::Clock || is_free(at) {
                drawn.push((*cell, icon, at));
            }
        }
        // The line goes with the arrow.
        let (line_width, line_height) = (f64::from(self.plan.line.width), f64::from(self.plan.line.height));
        let line = if is_rows {
            [if is_mirrored { arrow[0] + arrow[2] } else { arrow[0] - line_width }, arrow[1], line_width, arrow[3]]
        } else {
            [arrow[0], if is_mirrored { arrow[1] + arrow[3] } else { arrow[1] - line_height }, arrow[2], line_height]
        };
        let line = Some(line).filter(|line| is_free(*line));
        let drop_place = self.plan.drop_place.map(|rect| move_to(&rect)).filter(|_| line.is_some());
        let clock_line = self.plan.clock_line.map(|rect| move_to(&rect));
        let is_landing_there = is_dragged && self.away.contains(&None);
        let (is_open, is_month) = (self.is_open, self.month.is_some());
        let pictures_now: Vec<_> = drawn.iter().map(|(_, icon, _)| icon.and_then(|icon| self.icons[icon].picture.as_ref().map(Arc::as_ptr))).collect();
        let state = format!("{drawn:?}|{line:?}|{drop_place:?}|{clock_line:?}|{hovered:?}|{pictures_now:?}|{is_open}|{is_month}|{is_dragged}|{is_landing_there}|{height}|{}|{:?}", self.layout_text, self.face);
        let (icons, pictures, layout, face) = (&self.icons, &self.pictures, &self.layout_text, &self.face);
        self.tray.paint(place, radius_of(height), state, |canvas| {
            let side = icon_side(height);
            let scale = f64::from(height) / 38.0;
            if let Some([x, y, width, long]) = drop_place {
                // It grows with the island, and its text comes when there is room.
                let (start, length) = if is_rows { (x, width) } else { (y, long) };
                // Some free room before the line.
                let free = if is_rows { 3.0 } else { 1.0 };
                let (from, to) = if is_mirrored { (start + free, (start + length).min(end)) } else { (start.max(pad), start + length - free) };
                let is_whole = if is_mirrored { to == start + length } else { from == start };
                let [x, y, width, long] = if is_rows { [from, y, to - from, long] } else { [x, from, width, to - from] };
                if is_landing_there {
                    canvas.fill_round(x, y, width, long, 7.0, HOVER);
                }
                canvas.stroke_round(x + 0.5, y + 0.5, width - 1.0, long - 1.0, 7.0, if is_landing_there { ACCENT } else { DROP_OUTLINE }, 1.0);
                if is_whole && !is_landing_there {
                    if is_rows {
                        canvas.draw_text(DROP_TEXT, x, y, width, long, DIM, drop_font(height), true, false);
                    } else {
                        draw_closed_eye(canvas, x + width / 2.0, y + long / 2.0, scale);
                    }
                }
            }
            for (cell, icon, [x, y, width, long]) in &drawn {
                let (x, y, width, long) = (*x, *y, *width, *long);
                let target = match cell {
                    Cell::Arrow => Some(Target::Arrow),
                    Cell::Layout => Some(Target::Layout),
                    Cell::Clock => Some(Target::Clock),
                    Cell::Hidden(_) | Cell::Icon(_) => icon.map(Target::Icon),
                };
                let is_lit = target.is_some() && hovered == target;
                if *cell == Cell::Clock {
                    // Up to the free room at the end of the island.
                    let end = f64::from((height - cell_side(height)) / 2);
                    let (before, after) = if is_mirrored { (end, 2.0) } else { (2.0, end) };
                    let [x, y, width, long] = if is_rows { [x + before, y, width - before - after, long] } else { [x, y + before, width, long - before - after] };
                    if is_lit || is_month {
                        canvas.fill_round(x, y, width, long, 7.0, HOVER);
                    }
                    draw_face(canvas, face, [x, y, width, long], height);
                    continue;
                }
                if is_lit {
                    canvas.fill_round(x, y, width, long, 7.0, HOVER);
                }
                match (cell, icon) {
                    // To the hidden icons, and back while they show.
                    (Cell::Arrow, _) => {
                        let way = if is_open != is_mirrored { 1.0 } else { -1.0 };
                        draw_arrow(canvas, x + width / 2.0, y + long / 2.0, if is_rows { (way, 0.0) } else { (0.0, way) }, scale, if is_lit { TEXT } else { DIM });
                    }
                    (Cell::Layout, _) => canvas.draw_text(layout, x, y, width, long, TEXT, height * 13 / 38, true, false),
                    (_, Some(icon)) => draw_icon(canvas, pictures, &icons[*icon], x + ((width - side) / 2.0).floor(), y + ((long - side) / 2.0).floor(), side),
                    // The gap. The drop place has its own light, and a place that is only there for a drop has none.
                    _ if is_dragged && if matches!(cell, Cell::Hidden(_)) { drop_place.is_none() } else { !is_landing_there } => canvas.fill_round(x + 2.0, y + 2.0, width - 4.0, long - 4.0, 6.0, GAP_LIGHT),
                    _ => {}
                }
            }
            // As long as the icons beside it.
            let short = ((f64::from(cell_side(height)) - side) / 2.0).floor();
            for (rect, color) in line.map(|line| (line, DIM)).into_iter().chain(clock_line.map(|line| (line, FAINT_LINE))) {
                let [x, y, width, long] = rect;
                if is_rows {
                    canvas.fill_round((x + width / 2.0).floor(), y + short, 1.0, long - 2.0 * short, 0.0, color);
                } else {
                    canvas.fill_round(x + short, (y + long / 2.0).floor(), width - 2.0 * short, 1.0, 0.0, color);
                }
            }
        });
    }

    fn draw_popup(&mut self) {
        let Some(month) = self.month else {
            self.popup.show(false);
            return;
        };
        let is_joined = self.settings.is_joined();
        let settings = self.settings.place(if is_joined { Kind::Tray } else { Kind::Clock });
        let Some(area) = monitor_for(&self.monitors, &settings.monitor).map(|monitor| monitor.work_area).filter(|_| settings.is_on) else {
            self.month = None;
            return;
        };
        let (anchor, edge) = match self.plan.cell(Cell::Clock).filter(|_| is_joined) {
            Some(cell) => self.beside_cell(&cell, &area),
            None => (self.wanted[0], settings.edge),
        };
        let size = (2 * MONTH_PAD + 7 * MONTH_DAY.0, 2 * MONTH_PAD + MONTH_TITLE + MONTH_NAMES + 6 * MONTH_DAY.1);
        let mut place = popup_place(&anchor, size, edge, &area);
        if !edge.is_vertical() {
            // At the end of the clock for a clock in the right half.
            let is_right = 2 * anchor.left + anchor.width > 2 * area.left + area.width;
            let left = if is_right { anchor.left + anchor.width - size.0 } else { anchor.left };
            place.left = left.min(area.left + area.width - GAP - size.0).max(area.left + GAP);
        }
        let (now, hovered) = (today(), self.hovered);
        self.popup.paint(place, radius_of(size.1), format!("{month:?}|{now:?}|{hovered:?}"), |canvas| draw_month(canvas, month, now, hovered));
        self.popup.show(true);
    }

    fn draw_ghost(&mut self, pointer: (i32, i32)) {
        let Some(icon) = self.press.as_ref().filter(|press| press.is_icon_moving).and_then(|press| press.icon.as_ref()) else {
            self.ghost.show(false);
            return;
        };
        let place = Rect { left: pointer.0 - 18, top: pointer.1 - 18, width: 36, height: 36 };
        let pictures = &self.pictures;
        let side = icon_side(self.settings.height);
        self.ghost.paint(place, None, icon.key(), |canvas| draw_icon(canvas, pictures, icon, (18.0 - side / 2.0).floor(), (18.0 - side / 2.0).floor(), side));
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

/// The side of an icon of the tray, in whole and even pixels.
fn icon_side(height: i32) -> f64 {
    f64::from((height * 8 + 19) / 38 * 2)
}

fn drop_font(height: i32) -> i32 {
    height * 12 / 38
}

/// The heights of a line of the time and of the date.
fn face_lines(height: i32) -> (i32, i32) {
    let (time, date) = clock_fonts(height);
    (time * 5 / 4, date * 4 / 3)
}

/// The clock inside the tray: in one row as the clock alone, in more rows the time above the date, in columns as wide as they are.
fn clock_face(canvas: &mut Canvas, has_date: bool, has_seconds: bool, shape: TrayShape, lines: usize, height: i32) -> ClockFace {
    let time = time_text(has_seconds);
    let day = |form: &str| date_text(today(), Some(form));
    let dates = if has_date { vec![vec![day("ddd, d MMM")], vec![day("ddd"), day("d MMM")], vec![day("ddd"), day("d")]] } else { Vec::new() };
    let (fonts, (time_line, date_line), breadth) = (clock_fonts(height), face_lines(height), tray_breadth(height, lines));
    if shape == TrayShape::Rows {
        let date = dates.into_iter().next().unwrap_or_default();
        let text = date.first().cloned().unwrap_or_default();
        if lines == 1 {
            let (_, date_left, width) = clock_columns(canvas, &time, &text, height);
            return ClockFace { is_flat: true, times: vec![time], dates: date, size: (if text.is_empty() { date_left } else { width }, height) };
        }
        let width = canvas.measure(&time, fonts.0, true).max(canvas.measure(&text, fonts.1, false)) as i32;
        return ClockFace { is_flat: false, times: vec![time], dates: date, size: (width + 2 * (height * 8 / 38), breadth) };
    }
    let room = f64::from(breadth - 4);
    let (times, dates) = column_clock(&time, &dates, |text, is_time| if is_time { canvas.measure(text, fonts.0, true) <= room } else { canvas.measure(text, fonts.1, false) <= room });
    let long = times.len() as i32 * time_line + dates.len() as i32 * date_line + 2 * (height * 7 / 38);
    ClockFace { is_flat: false, times, dates, size: (breadth, long) }
}

fn draw_face(canvas: &mut Canvas, face: &ClockFace, [x, y, width, long]: [f64; 4], height: i32) {
    let (fonts, (time_line, date_line)) = (clock_fonts(height), face_lines(height));
    if face.is_flat {
        let (time, date) = (face.times.concat(), face.dates.concat());
        let (time_left, date_left, end) = clock_columns(canvas, &time, &date, height);
        let whole = if date.is_empty() { date_left } else { end };
        let left = x + ((width - f64::from(whole)) / 2.0).round();
        canvas.draw_text(&time, left + f64::from(time_left), y, f64::from(date_left), long, TEXT, fonts.0, false, true);
        canvas.draw_text(&date, left + f64::from(date_left), y, f64::from(end), long, DIM, fonts.1, false, false);
        return;
    }
    let whole = face.times.len() as i32 * time_line + face.dates.len() as i32 * date_line;
    let mut top = y + ((long - f64::from(whole)) / 2.0).round();
    // The text may use the free room beside the light.
    for (text, is_time) in face.times.iter().map(|text| (text, true)).chain(face.dates.iter().map(|text| (text, false))) {
        let line = f64::from(if is_time { time_line } else { date_line });
        canvas.draw_text(text, x - 5.0, top, width + 10.0, line, if is_time { TEXT } else { DIM }, if is_time { fonts.0 } else { fonts.1 }, true, is_time);
        top += line;
    }
}

/// `way`: where the arrow points, for example (-1, 0) for the left.
fn draw_arrow(canvas: &Canvas, x: f64, y: f64, way: (f64, f64), scale: f64, color: u32) {
    let (long, wide) = (2.5 * scale, 5.0 * scale);
    let end = |side: f64| (x - way.0 * long + way.1 * wide * side, y - way.1 * long + way.0 * wide * side);
    canvas.stroke_line(&[end(-1.0), (x + way.0 * long, y + way.1 * long), end(1.0)], color, 1.6 * scale);
}

/// An eye with a line through it: the drop place for hidden icons in a column.
fn draw_closed_eye(canvas: &Canvas, x: f64, y: f64, scale: f64) {
    let lid = |side: f64| (0..=12).map(|step| {
        let part = f64::from(step) / 6.0 - 1.0;
        (x + part * 7.5 * scale, y + side * (1.0 - part * part) * 5.0 * scale)
    }).collect::<Vec<_>>();
    canvas.stroke_line(&lid(-1.0), DIM, 1.3 * scale);
    canvas.stroke_line(&lid(1.0), DIM, 1.3 * scale);
    canvas.fill_round(x - 2.0 * scale, y - 2.0 * scale, 4.0 * scale, 4.0 * scale, 2.0 * scale, DIM);
    canvas.stroke_line(&[(x - 6.0 * scale, y + 6.0 * scale), (x + 6.0 * scale, y - 6.0 * scale)], DIM, 1.3 * scale);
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

#[cfg(test)]
mod tests {
    use super::*;
    use haribol_core::tray_icons::{Notice, TrayIcons};

    const AREA: Rect = Rect { left: 0, top: 0, width: 1600, height: 900 };

    #[test]
    fn a_glide_ends_at_its_aim() {
        let mut glide = Glide::new([10.0]);
        glide.aim([20.0], false);
        assert!(glide.is_moving() && glide.now()[0] < 20.0);
        glide.since -= Duration::from_millis(200);
        assert_eq!((glide.is_moving(), glide.now()), (false, [20.0]));
        glide.aim([5.0], true);
        assert_eq!((glide.is_moving(), glide.now()), (false, [5.0]));
    }

    /// An invented icon: a disk of this color.
    fn invented(color: u32) -> Arc<Picture> {
        let pixels = (0..32 * 32).flat_map(|place| {
            let (x, y) = (f64::from(place % 32) - 15.5, f64::from(place / 32) - 15.5);
            let cover = (15.5 - (x * x + y * y).sqrt()).clamp(0.0, 1.0);
            [(color >> 16) as u8, (color >> 8) as u8, color as u8, (cover * 255.0) as u8]
        }).collect();
        Arc::new(Picture { side: 32, pixels })
    }

    /// Draws the islands with invented icons in windows that never show and writes them as pictures. Only with HARIBOL_ISLAND_PICTURES, the folder for the pictures.
    #[test]
    fn the_islands_as_pictures() {
        let Some(folder) = std::env::var_os("HARIBOL_ISLAND_PICTURES").map(std::path::PathBuf::from) else {
            return;
        };
        crate::motion::configure("off");
        let mut icons = TrayIcons::default();
        for (id, color) in [0xE5484D, 0x46A758, 0x3E63DD, 0xF5A623, 0x8E4EC6, 0x12A594, 0xE93D82].into_iter().enumerate() {
            let notice = Notice::parse(&crate::tray_host::test_message(5, id as u32, 1, 1, "Invented")).unwrap();
            icons.apply(&notice, Some(invented(color)), "a.exe");
        }
        let save = |name: &str, config: &[(&str, &str)], change: &dyn Fn(&mut Painter)| {
            let settings = IslandSettings::read(|key| config.iter().find(|(known, _)| *known == key).map(|(_, text)| text.to_string()));
            let shared = Arc::new(Mutex::new(Shared { settings, is_new: false }));
            let mut painter = Painter::new("HaribolPictures", shared, mpsc::channel().0);
            painter.monitors = vec![Monitor { name: "one".into(), bounds: "0,0,1600,900".into(), work_area: AREA, primary: true }];
            painter.icons = icons.shown();
            for icon in &painter.icons {
                let picture = icon.picture.clone().unwrap();
                painter.pictures.push((picture.clone(), IconPicture::from_pixels(picture.pixels.clone(), 32, 32).unwrap()));
            }
            painter.layout_text = "EN".to_string();
            change(&mut painter);
            for _ in 0..3 {
                painter.place_islands((800, 450));
            }
            painter.draw_tray();
            painter.draw_clock();
            for (part, surface) in [("tray", &painter.tray), ("clock", &painter.clock)] {
                if part == "clock" && name != "1-closed" {
                    continue;
                }
                // On a grey ground, four times as large, so each pixel can be seen.
                let (width, height, pixels) = (surface.canvas.width as usize, surface.canvas.height as usize, surface.canvas.pixels());
                let (margin, zoom) = (6, 4);
                let (wide, high) = ((width + 2 * margin) * zoom, (height + 2 * margin) * zoom);
                let picture: Vec<u8> = (0..wide * high).flat_map(|place| {
                    let (x, y) = ((place % wide / zoom).wrapping_sub(margin), (place / wide / zoom).wrapping_sub(margin));
                    let pixel = if x < width && y < height { pixels[(y * width + x) * 4..][..4].try_into().unwrap() } else { [0u8; 4] };
                    let on_ground = |color: u8| (u32::from(color) + 0x70 * (255 - u32::from(pixel[3])) / 255).min(255) as u8;
                    [on_ground(pixel[2]), on_ground(pixel[1]), on_ground(pixel[0]), 255]
                }).collect();
                std::fs::write(folder.join(format!("{name}-{part}.png")), haribol_core::png::png(wide as u32, high as u32, &picture).unwrap()).unwrap();
            }
        };
        const HIDDEN: (&str, &str) = ("HiddenIcons", "a.exe#0|a.exe#1|a.exe#2");
        let open = |painter: &mut Painter| painter.is_open = true;
        let drag = |painter: &mut Painter| {
            painter.is_open = true;
            let icon = painter.icons[4].clone();
            painter.press = Some(Press { target: Target::Icon(4), start: (0, 0), drag: None, before: None, spot: None, icon: Some(icon), is_icon_moving: true, origin: (false, 1), landing: Some((true, 1)), is_double: false });
        };
        let lit = |painter: &mut Painter| {
            painter.is_open = true;
            painter.hovered = Some(Target::Clock);
        };
        let icon_lit = |painter: &mut Painter| {
            painter.is_open = true;
            painter.hovered = Some(Target::Icon(3));
        };
        let joined = ("JoinClock", "1");
        let columns = ("TrayShape", "columns");
        save("1-closed", &[HIDDEN], &|_| {});
        save("2-open", &[HIDDEN], &icon_lit);
        save("3-empty", &[], &open);
        save("4-drag", &[HIDDEN], &drag);
        save("4-drag-to-empty", &[], &drag);
        save("5-2-rows", &[HIDDEN, ("TrayLines", "2")], &open);
        save("5-2-rows-empty", &[("TrayLines", "2")], &open);
        save("6-1-column", &[HIDDEN, columns], &open);
        save("6-1-column-empty", &[columns], &open);
        save("6-1-column-closed", &[HIDDEN, columns], &|_| {});
        save("7-2-columns", &[HIDDEN, columns, ("TrayLines", "2")], &open);
        save("8-joined-1-row", &[HIDDEN, joined], &lit);
        save("9-joined-2-rows", &[HIDDEN, joined, ("TrayLines", "2")], &lit);
        save("10-joined-1-column", &[HIDDEN, joined, columns], &lit);
        save("10-joined-2-columns", &[HIDDEN, joined, columns, ("TrayLines", "2")], &lit);
        let left = ("TrayPlace", "0");
        save("13-left-closed", &[HIDDEN, left], &|_| {});
        save("13-left-open", &[HIDDEN, left, joined], &lit);
        save("13-left-empty", &[left], &open);
        save("14-top-2-columns", &[HIDDEN, joined, columns, ("TrayLines", "2"), ("TrayEdge", "top")], &lit);
        save("11-high-row", &[HIDDEN, joined, ("IslandHeight", "56")], &open);
        save("12-low-row", &[HIDDEN, joined, ("IslandHeight", "28")], &open);
    }
}
