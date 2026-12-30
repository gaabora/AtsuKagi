//! The window of the Workspaces dock: a small bar at the edge of the primary monitor with the windows of the active workspace and the requests of other windows.
//! It has its own thread, because Windows gives mouse clicks only to a thread that reads messages. The main thread gives it a scene; it tells the main thread what the user clicked.
//! The window never takes the focus (WS_EX_NOACTIVATE), and its empty pixels let the clicks through.

use crate::api::{DispatchMessageW, GetAncestor, GetWindowLongPtrW, GetWindowRect, Hwnd, IsWindow, GetWindowThreadProcessId, GA_ROOT, GA_ROOTOWNER, IsZoomed, GWL_EXSTYLE, WS_EX_TOPMOST, Message, MsgWaitForMultipleObjects, NativeRect, PeekMessageW, PM_REMOVE, QS_ALLINPUT};
use crate::input::InputMessage;
use crate::input_api::{GetAsyncKeyState, GetCurrentThreadId, PostThreadMessageW, WM_LBUTTONDOWN, WM_MOUSEMOVE, WM_QUIT};
use crate::paint::{Canvas, IconPicture, WorkspacePicture};
use crate::paint_api::*;
use crate::program_icons::{ProgramIcons, APP_END};
use crate::window_api::{CreateWindowExW, DestroyWindow, GetCursorPos, GetForegroundWindow, GetSystemMetrics, Point, PostMessageW, SendMessageTimeoutW, SetWindowPos, WindowFromPoint, HWND_TOPMOST, SMTO_ABORTIFHUNG, SWP_ASYNCWINDOWPOS, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SW_SHOWNOACTIVATE, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW};
use crate::thumbnail::Thumbnail;
use haribol_core::dock::{bounds_of, DockDrag, Spot, MIDDLE, fit_picture, mark_place, put_back_under, PREVIEW_DELAY_MS, menu_lines, DeskColor, MenuChoice, Edge, Entry, Frame, Layout, Look, Reveal, Settings, Step, BOUNCE_MS, LABEL_HEIGHT, LABEL_WIDTH, MARGIN};
use haribol_core::window_color::mix;
use haribol_core::workspaces::{Monitor, WorkspaceWindows};
use haribol_core::WindowId;
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

const SHOW_MS: f64 = 420.0;
const HIDE_ANIMATION_MS: f64 = 180.0;
/// How long the thread waits for a message: while something moves, and while the dock only watches the pointer.
const FRAME_MS: u32 = 10;
const POLL_MS: u32 = 150;
/// While the overview holds the dock, the dock goes above the other windows again after this time.
const RAISE_MS: u64 = 300;
const ACCENT: u32 = 0x3D7EFF;
/// The dark color of the panel.
const PANEL: u32 = 0x1C1C22;
/// After a drag the dock waits this long for a scene with its new place. Without it, for example when the config file cannot be written, it goes back.
const PLACED_WAIT: Duration = Duration::from_secs(3);
const WM_LBUTTONDBLCLK: u32 = 0x0203;
const VK_ESCAPE: i32 = 0x1B;
const SM_SWAPBUTTON: i32 = 23;
/// The cursor with four arrows.
const IDC_SIZEALL: usize = 32646;
const HSHELL_REDRAW: usize = 6;
const HSHELL_FLASH: usize = 0x8006;

const WM_RBUTTONUP: u32 = 0x0205;
const MF_CHECKED: u32 = 0x8;
const MF_POPUP: u32 = 0x10;
const MF_SEPARATOR: u32 = 0x800;
const TPM_RETURNCMD: u32 = 0x100;
const TPM_RIGHTBUTTON: u32 = 0x2;

#[link(name = "user32")]
extern "system" {
    fn CreatePopupMenu() -> isize;
    fn AppendMenuW(menu: isize, flags: u32, id: usize, text: *const u16) -> i32;
    fn TrackPopupMenu(menu: isize, flags: u32, x: i32, y: i32, reserved: i32, hwnd: Hwnd, rect: *const NativeRect) -> i32;
    fn DestroyMenu(menu: isize) -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn SetCapture(hwnd: Hwnd) -> Hwnd;
    fn ReleaseCapture() -> i32;
    fn LoadCursorW(instance: isize, name: usize) -> isize;
    fn SetCursor(cursor: isize) -> isize;
}

/// The pointer on the screen, the main mouse button and Esc.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct Hand {
    pub pointer: (i32, i32),
    pub is_down: bool,
    pub is_escape: bool,
}

/// The self test drags its own dock with this hand and leaves the mouse of the user alone.
pub(crate) static TEST_HAND: Mutex<Option<Hand>> = Mutex::new(None);

pub(crate) fn hand() -> Hand {
    if let Some(hand) = TEST_HAND.lock().ok().and_then(|hand| *hand) {
        return hand;
    }
    let mut point = Point::default();
    unsafe {
        GetCursorPos(&mut point);
        let is_down = |key: i32| GetAsyncKeyState(key) < 0;
        Hand { pointer: (point.x, point.y), is_down: is_down(if GetSystemMetrics(SM_SWAPBUTTON) != 0 { 2 } else { 1 }), is_escape: is_down(VK_ESCAPE) }
    }
}

/// What the dock shows. The main thread makes it from the switcher.
#[derive(Clone)]
pub struct DockScene {
    /// False keeps the dock away.
    pub enabled: bool,
    /// The overview is open and the dock stays above it (`DockInOverview`): it does not hide, also not for a window that fills the screen.
    pub held: bool,
    pub settings: Settings,
    pub entries: Vec<Entry>,
    /// For each entry: the text of its label.
    pub labels: Vec<String>,
    /// The window of the newest request.
    pub newest: Option<WindowId>,
    /// The color that the user gave to the active workspace.
    pub desk_color: Option<u32>,
    pub active: u8,
    /// The colors that the user gave to the eight workspaces.
    pub workspace_colors: Vec<Option<u32>>,
    /// The names that the user gave to the eight workspaces; empty for a workspace without a name.
    pub names: Vec<String>,
    /// For each entry with a window that is no request: its program is in the window list `AllWorkspaces`, and the workspace of its window rule or 0.
    pub program_rules: Vec<Option<(bool, u8)>>,
    /// `window-colors.ini`: the colors that the user gave to programs.
    pub colors_file: std::path::PathBuf,
    /// The dock stays open until this time, and the newest request bounces from `bounce_at`. On the clock of `now`.
    pub open_until: u64,
    pub bounce_at: u64,
    /// The time of the main thread when it made the scene, and the same moment for this thread.
    pub now: u64,
    pub stamp: Instant,
    /// The monitor of the dock.
    pub monitor: Option<Monitor>,
}

impl Default for DockScene {
    fn default() -> Self {
        DockScene { enabled: false, held: false, settings: Settings::default(), entries: Vec::new(), labels: Vec::new(), newest: None, desk_color: None, active: 0, workspace_colors: Vec::new(), names: Vec::new(), program_rules: Vec::new(), colors_file: std::path::PathBuf::new(), open_until: 0, bounce_at: 0, now: 0, stamp: Instant::now(), monitor: None }
    }
}

/// What the dock tells the main thread.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DockEvent {
    /// The dock comes: its scene must be fresh.
    Shown,
    /// A click on a window of the active workspace.
    Window(WindowId),
    /// Stage view: a click on the picture of a window. The window gets the focus and is never minimized.
    Focus(WindowId),
    /// A click on a request.
    Request(WindowId),
    Overview,
    /// A choice in the menu of the icon of a window.
    Menu(WindowId, MenuChoice),
    /// A window flashes on the taskbar: it wants the user.
    Flash(WindowId),
    /// The user dragged the dock to this place. The number of the monitor in `Spot` is not used here; the point is the left top corner of the monitor.
    Placed(Spot, (i32, i32)),
}

struct Shared {
    scene: DockScene,
    version: u64,
    /// The edge of the dock and its room there, in pixels of the screen, when the dock has a layout.
    room: Option<(Edge, i32)>,
}

/// The dock. It goes away when this value is dropped.
pub struct DockWindow {
    shared: Arc<Mutex<Shared>>,
    thread_id: u32,
    hwnd: Hwnd,
    thread: Option<JoinHandle<()>>,
}

impl DockWindow {
    pub fn start(sender: mpsc::Sender<InputMessage>) -> Result<DockWindow, String> {
        let shared = Arc::new(Mutex::new(Shared { scene: DockScene::default(), version: 0, room: None }));
        let (thread_shared, (ready_sender, ready)) = (shared.clone(), mpsc::channel::<Option<(u32, Hwnd)>>());
        let thread = std::thread::spawn(move || unsafe {
            let (class, title) = (wide("STATIC"), wide("Haribol dock (Rust)"));
            // SS_NOTIFY: the window takes the clicks on its own pixels.
            let hwnd = CreateWindowExW(WS_EX_TOPMOST_STYLE | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED_STYLE, class.as_ptr(), title.as_ptr(), WS_POPUP | SS_NOTIFY, 0, 0, 1, 1, 0, 0, 0, std::ptr::null());
            let _ = ready_sender.send((hwnd != 0).then(|| (GetCurrentThreadId(), hwnd)));
            if hwnd == 0 {
                return;
            }
            let shell_message = RegisterWindowMessageW(wide("SHELLHOOK").as_ptr());
            RegisterShellHookWindow(hwnd);
            Painter::new(hwnd, thread_shared, sender, shell_message).run();
            DeregisterShellHookWindow(hwnd);
            DestroyWindow(hwnd);
        });
        match ready.recv() {
            Ok(Some((thread_id, hwnd))) => Ok(DockWindow { shared, thread_id, hwnd, thread: Some(thread) }),
            _ => Err("Windows made no window for the dock".to_string()),
        }
    }

    /// The window of the dock, for a check.
    pub fn window(&self) -> WindowId {
        self.hwnd as WindowId
    }

    /// The room of the dock at its edge, for the overview. None before the first layout.
    pub fn room(&self) -> Option<(Edge, i32)> {
        self.shared.lock().ok().and_then(|shared| shared.room)
    }

    pub fn set_scene(&self, scene: DockScene) {
        if let Ok(mut shared) = self.shared.lock() {
            shared.scene = scene;
            shared.version += 1;
        }
    }
}

impl Drop for DockWindow {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

fn lighter(color: u32) -> u32 {
    let part = |shift: u32| {
        let value = f64::from((color >> shift) & 0xFF);
        ((value + (255.0 - value) * 0.35).round() as u32) << shift
    };
    part(16) | part(8) | part(0)
}

/// The window covers its whole monitor and is not maximized: a game, a video, a presentation. Not the desktop.
pub(crate) fn is_full_screen(hwnd: Hwnd, monitor: (i32, i32, i32, i32)) -> bool {
    if hwnd == 0 || unsafe { IsZoomed(hwnd) } != 0 || crate::workspace_windows::is_desktop_or_shell(hwnd) {
        return false;
    }
    let mut rect = NativeRect::default();
    unsafe { GetWindowRect(hwnd, &mut rect) != 0 && rect.left <= monitor.0 && rect.top <= monitor.1 && rect.right >= monitor.2 && rect.bottom >= monitor.3 }
}

/// A window of Haribol that is above all others is at this point: the dock or the handle of a stashed window. The settings window is not above all others.
pub(crate) fn is_own_bar_at(x: i32, y: i32) -> bool {
    let mut process = 0;
    unsafe {
        let window = GetAncestor(WindowFromPoint(Point { x, y }), GA_ROOT);
        GetWindowThreadProcessId(window, &mut process);
        process == std::process::id() && is_pinned(window as WindowId)
    }
}

/// The icon of a window, or a tile of the window color with the first letter of the title. A minimized window is pale.
fn draw_window_icon(canvas: &mut Canvas, picture: Option<&IconPicture>, is_minimized: bool, icon: &haribol_core::dock::Box, grown: f64, title: &str, color: u32) {
    if let Some(picture) = picture {
        canvas.draw_image(if is_minimized && picture.pale != 0 { picture.pale } else { picture.image }, icon.left, icon.top, icon.width, icon.height);
        return;
    }
    let alpha = if is_minimized { 0x7300_0000 } else { 0xFF00_0000 };
    canvas.fill_round_gradient(icon.left, icon.top, icon.width, icon.height, grown * 0.22, alpha | lighter(color), alpha | color);
    let letter: String = title.chars().take(1).collect();
    canvas.draw_text(&letter, icon.left, icon.top, icon.width, icon.height, alpha | 0xFF_FFFF, (grown * 0.5).round() as i32, true, true);
}

/// On top of all windows.
fn is_pinned(window: WindowId) -> bool {
    unsafe { GetWindowLongPtrW(window as Hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST != 0 }
}

/// Directly under `above` in the order of the windows, or above the other windows for 0. Without a focus change, a move or a new size. A program that does not answer is never waited for.
fn put_under(window: WindowId, above: Hwnd) {
    unsafe {
        // An empty message tells if the program answers now. IsHungAppWindow says so only after 5 seconds, and the dock would stand still so long.
        let mut result = 0usize;
        let answers = SendMessageTimeoutW(window as Hwnd, 0, 0, 0, SMTO_ABORTIFHUNG, 50, &mut result) != 0;
        let flags = SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | if answers { 0 } else { SWP_ASYNCWINDOWPOS };
        SetWindowPos(window as Hwnd, above, 0, 0, 0, 0, flags);
    }
}

/// The windows under the windows on top of all, the top one first. Hidden windows too, so a window can go back exactly under the window that was above it.
fn z_order() -> Vec<WindowId> {
    // One list from Windows: a walk with GetWindow stops at a window that closes in the meantime.
    crate::list_windows().into_iter().filter(|window| !is_pinned(*window)).collect()
}

pub(crate) fn icon_of(window: WindowId) -> isize {
    let mut icon = 0usize;
    unsafe {
        // A program that does not answer is not waited for.
        SendMessageTimeoutW(window as Hwnd, WM_GETICON, ICON_BIG, 0, SMTO_ABORTIFHUNG, 30, &mut icon);
        if icon == 0 {
            icon = GetClassLongPtrW(window as Hwnd, GCLP_HICON);
        }
    }
    icon as isize
}

/// Goes a little past 1 and comes back, like a spring.
fn spring(progress: f64) -> f64 {
    let (back, rest) = (1.2, progress - 1.0);
    1.0 + (back + 1.0) * rest.powi(3) + back * rest.powi(2)
}

/// Some jumps that get smaller. `progress` is from 0 to 1.
fn bounce(progress: f64) -> f64 {
    (progress * std::f64::consts::PI * 3.0).sin().abs() * (1.0 - progress)
}

struct Slide {
    from: f64,
    to: f64,
    start: Instant,
    duration_ms: f64,
}

impl Slide {
    fn progress(&self) -> f64 {
        if self.duration_ms > 0.0 {
            (self.start.elapsed().as_secs_f64() * 1000.0 / self.duration_ms).min(1.0)
        } else {
            1.0
        }
    }

    fn value(&self) -> f64 {
        let progress = self.progress();
        self.from + (self.to - self.from) * if self.to > self.from { spring(progress) } else { progress * progress }
    }
}

struct Painter {
    hwnd: Hwnd,
    shared: Arc<Mutex<Shared>>,
    sender: mpsc::Sender<InputMessage>,
    shell_message: u32,
    scene: DockScene,
    version: u64,
    reveal: Reveal,
    layout: Option<Layout>,
    canvas: Option<Canvas>,
    frame: Option<Frame>,
    icons: HashMap<WindowId, Rc<IconPicture>>,
    programs: ProgramIcons,
    /// The apps of the Store by their windows.
    store_apps: HashMap<WindowId, String>,
    /// The colors of the windows of the scene.
    colors: HashMap<WindowId, u32>,
    slide: Slide,
    /// From 0 to 1: how far the icons have grown under the pointer.
    hover: f64,
    is_visible: bool,
    /// What the last picture showed. An equal frame is not drawn again.
    painted: String,
    /// The small strip at the edge while requests wait and the dock is away, and what it shows now.
    mark: Hwnd,
    marked: Option<(i32, i32, u32)>,
    /// The entry under the pointer and since when.
    hovered: Option<usize>,
    hovered_since: Instant,
    card: Option<Card>,
    /// Stage view: the live picture of each window on the dock while the dock is open.
    thumbnails: HashMap<WindowId, Thumbnail>,
    /// Stage view: the window that came above the others, and the order of the windows from before the first one, the top one first.
    peek: Option<WindowId>,
    stack: Vec<WindowId>,
    /// The user holds the dock with the mouse, and the monitors from the start of it.
    drag: Option<(DockDrag, Vec<Monitor>)>,
    /// The place of a dragged dock, and the time of its release. It goes before the scene until a scene has it.
    moved: Option<(Spot, Monitor, Option<Instant>)>,
    /// The release of the button belongs to a drag that ended already.
    skips_click: bool,
    /// When the dock last went above the windows of the overview. None while the overview does not hold it.
    raised_at: Option<Instant>,
}

/// The card with the title and the live picture of a window, next to its icon. A drop takes it away.
struct Card {
    hwnd: Hwnd,
    /// The window that the card shows, and if it was minimized then.
    window: WindowId,
    minimized: bool,
    _picture: Option<Thumbnail>,
}

impl Drop for Card {
    fn drop(&mut self) {
        // The picture goes first: it lives in the window.
        self._picture = None;
        unsafe { DestroyWindow(self.hwnd) };
    }
}

impl Painter {
    fn new(hwnd: Hwnd, shared: Arc<Mutex<Shared>>, sender: mpsc::Sender<InputMessage>, shell_message: u32) -> Painter {
        let slide = Slide { from: 0.0, to: 0.0, start: Instant::now(), duration_ms: 0.0 };
        Painter { hwnd, shared, sender, shell_message, scene: DockScene::default(), version: 0, reveal: Reveal::default(), layout: None, canvas: None, frame: None, icons: HashMap::new(), programs: ProgramIcons::start(unsafe { GetCurrentThreadId() }), store_apps: HashMap::new(), colors: HashMap::new(), slide, hover: 0.0, is_visible: false, painted: String::new(), mark: 0, marked: None, hovered: None, hovered_since: Instant::now(), card: None, thumbnails: HashMap::new(), peek: None, stack: Vec::new(), drag: None, moved: None, skips_click: false, raised_at: None }
    }

    fn tell(&self, event: DockEvent) {
        let _ = self.sender.send(InputMessage::Dock(event));
    }

    unsafe fn run(&mut self) {
        let mut message = Message::default();
        let mut wait = POLL_MS;
        loop {
            MsgWaitForMultipleObjects(0, std::ptr::null(), 0, wait, QS_ALLINPUT);
            while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                if message.message == WM_QUIT {
                    self.end_peek(false);
                    if self.mark != 0 {
                        DestroyWindow(self.mark);
                    }
                    return;
                }
                let point = (i32::from(message.lparam as u16 as i16), i32::from((message.lparam >> 16) as u16 as i16));
                if message.hwnd == self.hwnd && matches!(message.message, WM_LBUTTONDOWN | WM_LBUTTONDBLCLK) {
                    self.on_press(point.0, point.1);
                } else if message.hwnd == self.hwnd && message.message == WM_MOUSEMOVE {
                    // The empty parts of the dock are its handle. The icons keep the arrow, but a longer drag of an icon moves the dock too.
                    if self.is_dragged() || self.entry_at(point.0, point.1).is_none() {
                        SetCursor(LoadCursorW(0, IDC_SIZEALL));
                    }
                } else if message.hwnd == self.hwnd && message.message == WM_RBUTTONUP {
                    self.on_menu(point.0, point.1);
                } else if message.hwnd == self.hwnd && message.message == WM_LBUTTONUP {
                    // The place is in the low and the high half of the value, with a sign.
                    self.on_release(point.0, point.1);
                } else if message.hwnd == self.hwnd && message.message == self.shell_message && self.shell_message != 0 {
                    if message.wparam == HSHELL_FLASH {
                        self.tell(DockEvent::Flash(message.lparam as WindowId));
                    } else if message.wparam == HSHELL_REDRAW {
                        let _ = self.sender.send(InputMessage::TitleChanged(message.lparam as WindowId));
                    }
                } else {
                    DispatchMessageW(&message);
                }
            }
            wait = if self.step() { FRAME_MS } else { POLL_MS };
        }
    }

    fn now(&self) -> u64 {
        self.scene.now + self.scene.stamp.elapsed().as_millis() as u64
    }

    /// Takes a new scene of the main thread. The window and the icons follow it.
    fn read_scene(&mut self) {
        let Ok(shared) = self.shared.lock() else {
            return;
        };
        if shared.version == self.version {
            return;
        }
        self.version = shared.version;
        self.scene = shared.scene.clone();
        drop(shared);
        self.place_moved();
        if !self.make_layout() {
            return;
        }
        let used: Vec<WindowId> = self.scene.entries.iter().filter_map(|entry| entry.window).collect();
        self.icons.retain(|window, _| used.contains(window));
        self.colors = used.iter().map(|window| (*window, crate::window_colors::color_of(&self.scene.colors_file, *window))).collect();
        self.read_icons();
        self.sync_thumbnails();
    }

    /// The icon of each window: the one of its program in the size of the dock, or the one that the window tells. An icon that is not ready comes with `take_ready`.
    fn read_icons(&mut self) {
        // As large as an icon gets under the pointer.
        let Some(side) = self.layout.as_ref().map(|layout| (f64::from(layout.size) * layout.grow).ceil() as i32) else {
            return;
        };
        let used: Vec<WindowId> = self.scene.entries.iter().filter_map(|entry| entry.window).collect();
        self.store_apps.retain(|window, _| used.contains(window));
        for window in used {
            let path = self.icon_path(window);
            if let Some(picture) = Some(&path).filter(|path| !path.is_empty()).and_then(|path| self.programs.of(path, side)) {
                self.icons.insert(window, picture);
                continue;
            }
            // With a new size the old icon of the program stays until the new one is ready.
            if self.icons.get(&window).is_some_and(|picture| picture.icon == 0) {
                continue;
            }
            let icon = icon_of(window);
            if self.icons.get(&window).is_none_or(|picture| picture.icon != icon) {
                match IconPicture::new(icon) {
                    Some(picture) => self.icons.insert(window, Rc::new(picture)),
                    None => self.icons.remove(&window),
                };
            }
        }
    }

    /// The program whose icon a window gets, as `program_icons::load` wants it. Empty when only the window has an icon.
    fn icon_path(&mut self, window: WindowId) -> String {
        if let Some(app) = self.store_apps.get(&window) {
            return app.clone();
        }
        let path = crate::workspace_windows::program_path(window as Hwnd);
        let lower = path.to_ascii_lowercase();
        // ApplicationFrameHost holds the windows of many apps, and its own icon is none of them.
        let is_host = lower.ends_with("\\applicationframehost.exe");
        if !is_host && !lower.contains("\\windowsapps\\") {
            return path;
        }
        let file = if is_host { String::new() } else { path };
        // A new window can get the name of its app a moment later, so without a name the next scene asks again.
        let Some(app) = crate::programs::store_app_of(window as Hwnd) else {
            return file;
        };
        let text = format!("{app}{APP_END}{file}");
        self.store_apps.insert(window, text.clone());
        text
    }

    /// Makes the layout of the scene and a canvas of its size. False without a monitor.
    fn make_layout(&mut self) -> bool {
        self.painted.clear();
        self.layout = self.scene.monitor.as_ref().map(|monitor| Layout::new(&self.scene.settings, &self.scene.entries, monitor));
        let bounds = self.monitor_bounds();
        if let Ok(mut shared) = self.shared.lock() {
            // The map of the overview covers all monitors together, so it makes room only for a dock at an outer edge.
            let whole = unsafe { (GetSystemMetrics(76), GetSystemMetrics(77), GetSystemMetrics(76) + GetSystemMetrics(78), GetSystemMetrics(77) + GetSystemMetrics(79)) };
            let is_outer = |edge: Edge| bounds.is_some_and(|bounds| match edge {
                Edge::Left => bounds.0 <= whole.0,
                Edge::Top => bounds.1 <= whole.1,
                Edge::Right => bounds.2 >= whole.2,
                Edge::Bottom => bounds.3 >= whole.3,
            });
            shared.room = self.layout.as_ref().filter(|layout| is_outer(layout.edge)).map(|layout| (layout.edge, MARGIN + layout.thickness));
        }
        let Some(layout) = &self.layout else {
            return false;
        };
        if self.canvas.as_ref().is_none_or(|canvas| (canvas.width, canvas.height) != (layout.place.2, layout.place.3)) {
            self.canvas = Some(Canvas::new(layout.place.2, layout.place.3));
        }
        true
    }

    /// The place of a dragged dock goes before the one of the scene, until the scene has the same or the wait is over.
    fn place_moved(&mut self) {
        let Some((spot, monitor, released_at)) = &self.moved else {
            return;
        };
        let is_known = self.scene.settings.edge == spot.edge && self.scene.settings.place == spot.place && self.scene.monitor.as_ref().is_some_and(|known| known.name == monitor.name);
        if released_at.is_some_and(|at| is_known || at.elapsed() >= PLACED_WAIT) {
            self.moved = None;
            return;
        }
        (self.scene.settings.edge, self.scene.settings.place, self.scene.monitor) = (spot.edge, spot.place, Some(monitor.clone()));
    }

    fn is_dragged(&self) -> bool {
        self.drag.as_ref().is_some_and(|(drag, _)| drag.is_moving)
    }

    /// The button went down on the dock. A click acts at the release, so a drag can start on an icon too.
    fn on_press(&mut self, canvas_x: i32, canvas_y: i32) {
        self.skips_click = false;
        let is_on_icon = self.entry_at(canvas_x, canvas_y).is_some();
        if let Some(layout) = self.layout.as_ref().filter(|_| self.reveal.shown) {
            let drag = DockDrag::new(hand().pointer, is_on_icon, layout);
            self.drag = Some((drag, crate::workspace_windows::WindowsWorkspaceWindows::default().monitors()));
            unsafe { SetCapture(self.hwnd) };
        }
    }

    fn on_release(&mut self, canvas_x: i32, canvas_y: i32) {
        // A fast drag can end before the first step saw it.
        self.follow_drag(hand().pointer);
        if self.is_dragged() {
            self.end_drag(true);
        } else if !std::mem::take(&mut self.skips_click) {
            self.end_drag(false);
            self.on_click(canvas_x, canvas_y);
        }
        self.skips_click = false;
    }

    /// The dock itself goes with the pointer, along its edge and from edge to edge, so the user sees where it will be.
    fn follow_drag(&mut self, pointer: (i32, i32)) {
        let Some((drag, monitors)) = self.drag.as_mut() else {
            return;
        };
        let was_moving = drag.is_moving;
        let (settings, entries) = (self.scene.settings, &self.scene.entries);
        // The place does not change the length.
        let spot = drag.follow(pointer, monitors, |monitor, edge| Layout::new(&Settings { edge, place: MIDDLE, ..settings }, entries, &monitors[monitor]).panel.1 as i32);
        let monitor = spot.map(|spot| monitors[spot.monitor].clone());
        if !was_moving && self.is_dragged() {
            (self.card, self.hovered) = (None, None);
            self.end_peek(false);
            unsafe { SetCursor(LoadCursorW(0, IDC_SIZEALL)) };
        }
        if let (Some(spot), Some(monitor)) = (spot, monitor) {
            if self.moved.as_ref().is_none_or(|(old, _, released_at)| *old != spot || released_at.is_some()) {
                self.moved = Some((spot, monitor, None));
                self.place_moved();
                self.make_layout();
            }
        }
    }

    /// The end of a press. `is_kept` false after a drag: the dock goes back to its old place.
    fn end_drag(&mut self, is_kept: bool) {
        let was_dragged = self.is_dragged();
        if self.drag.take().is_none() {
            return;
        }
        unsafe { ReleaseCapture() };
        if !was_dragged {
            return;
        }
        match self.moved.as_mut().filter(|_| is_kept) {
            Some((spot, monitor, released_at)) => {
                *released_at = Some(Instant::now());
                let event = bounds_of(monitor).map(|bounds| DockEvent::Placed(*spot, (bounds.0, bounds.1)));
                if let Some(event) = event {
                    self.tell(event);
                }
            }
            None => self.moved = None,
        }
        // The scene is read again, with its own place or the new one.
        self.version = u64::MAX;
    }

    /// Follows a press on the dock. Without the release message, for example when another program took the mouse, the drag ends here.
    fn look_at_drag(&mut self, hand: Hand) {
        if self.drag.is_none() {
            // The wait for the saved place is over.
            if self.moved.as_ref().is_some_and(|(_, _, released_at)| released_at.is_some_and(|at| at.elapsed() >= PLACED_WAIT)) {
                self.version = u64::MAX;
                self.read_scene();
            }
            return;
        }
        let was_dragged = self.is_dragged();
        if hand.is_down && !(was_dragged && hand.is_escape) {
            self.follow_drag(hand.pointer);
            return;
        }
        self.skips_click = was_dragged;
        self.end_drag(!hand.is_escape);
        self.read_scene();
    }

    /// Stage view: each window has its live picture on the dock while the dock is open. Windows has no picture of a minimized window.
    fn sync_thumbnails(&mut self) {
        if !self.scene.settings.is_stage || self.slide.to == 0.0 {
            self.thumbnails.clear();
            self.end_peek(false);
            return;
        }
        let used: Vec<WindowId> = self.scene.entries.iter().filter(|entry| !entry.minimized).filter_map(|entry| entry.window).collect();
        self.thumbnails.retain(|window, _| used.contains(window));
        for window in used {
            if !self.thumbnails.contains_key(&window) {
                if let Some(picture) = Thumbnail::register(self.hwnd as WindowId, window) {
                    self.thumbnails.insert(window, picture);
                }
            }
        }
    }

    /// Stage view: the window under the pointer comes above the other windows after the pointer rests on its picture; after that the next one comes at once, so nothing blinks between them.
    fn update_peek(&mut self, hovered: Option<Entry>) {
        let Some(window) = hovered.filter(|entry| !entry.request && !entry.minimized).and_then(|entry| entry.window) else {
            self.end_peek(false);
            return;
        };
        if Some(window) != self.peek && (self.peek.is_some() || self.hovered_since.elapsed().as_millis() as u64 >= self.scene.settings.stage_delay_ms) {
            let previous = self.peek;
            if self.stack.is_empty() {
                self.stack = z_order();
            }
            // The new one comes first, so the windows below never show between the two. A window on top of all stays where it is.
            if !is_pinned(window) {
                put_under(window, 0);
            }
            self.peek = Some(window);
            if let Some(previous) = previous {
                self.put_back(previous);
            }
        }
    }

    /// `is_kept`: the user clicked the window, so it stays in front. A window that got the focus in the meantime stays too.
    fn end_peek(&mut self, is_kept: bool) {
        if let Some(window) = self.peek {
            if !is_kept && unsafe { GetForegroundWindow() } != window as Hwnd {
                self.put_back(window);
            }
        }
        self.peek = None;
        self.stack.clear();
    }

    fn put_back(&self, window: WindowId) {
        let is_usable = |id: WindowId| unsafe { IsWindow(id as Hwnd) } != 0 && !is_pinned(id);
        if !is_usable(window) {
            return;
        }
        // The dialogs and hidden windows of a window come forward with it. Under one of them the window would stay in front.
        let is_free = |id: WindowId| {
            let root = unsafe { GetAncestor(id as Hwnd, GA_ROOTOWNER) } as WindowId;
            is_usable(id) && root != window && Some(root) != self.peek
        };
        if let Some(above) = put_back_under(&self.stack, window, self.peek, is_free) {
            put_under(window, above as Hwnd);
        }
    }

    fn start_slide(&mut self, target: f64, immediate: bool) {
        let immediate = immediate || crate::motion::is_still();
        let from = if immediate { target } else { self.slide.value() };
        self.slide = Slide { from, to: target, start: Instant::now(), duration_ms: if immediate { 0.0 } else if target > 0.0 { SHOW_MS } else { HIDE_ANIMATION_MS } };
        self.painted.clear();
    }

    fn monitor_bounds(&self) -> Option<(i32, i32, i32, i32)> {
        bounds_of(self.scene.monitor.as_ref()?)
    }

    /// One look at the pointer and one frame. Answers true while something moves.
    fn step(&mut self) -> bool {
        self.read_scene();
        if self.programs.take_ready() {
            self.read_icons();
            self.painted.clear();
        }
        let hand = hand();
        self.look_at_drag(hand);
        let is_dragged = self.is_dragged();
        let (Some(layout), Some(bounds)) = (self.layout.clone(), self.monitor_bounds()) else {
            return false;
        };
        let pointer = hand.pointer;
        let point = layout.point_of(pointer.0, pointer.1);
        let panel = self.frame.as_ref().map_or(layout.panel, |frame| frame.panel);
        let is_inside = self.reveal.shown && !is_dragged && layout.is_inside(panel, point, self.hover);
        let now = self.now();
        // Above the overview the dock stays open, and the map that fills the screen does not keep it away.
        let held = self.scene.enabled && self.scene.held;
        let look = Look { now, blocked: !self.scene.enabled || (!held && is_full_screen(unsafe { GetForegroundWindow() }, bounds)), at_edge: layout.is_at_edge(pointer, bounds), inside: is_inside || is_dragged, menu_open: false };
        if !held {
            self.raised_at = None;
        } else if self.raised_at.is_none_or(|at| at.elapsed() >= Duration::from_millis(RAISE_MS)) {
            // The windows of the overview come later and are on top of all windows too, so the dock goes above them again. Its cards belong to it and follow.
            unsafe { SetWindowPos(self.hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE) };
            self.raised_at = Some(Instant::now());
        }
        match self.reveal.look(look, self.scene.settings.auto_hide, if held { u64::MAX } else { self.scene.open_until }) {
            Step::Show => {
                self.tell(DockEvent::Shown);
                self.start_slide(1.0, false);
                self.sync_thumbnails();
            }
            Step::Hide => self.start_slide(0.0, false),
            Step::HideNow => self.start_slide(0.0, true),
            Step::Stay => {}
        }
        self.update_mark(!self.reveal.shown && !look.blocked, &layout, bounds);
        let is_sliding = self.slide.progress() < 1.0;
        if !is_sliding && self.slide.to == 0.0 {
            if self.is_visible {
                unsafe { ShowWindow(self.hwnd, SW_HIDE) };
                self.is_visible = false;
            }
            self.hover = 0.0;
            self.frame = None;
            (self.hovered, self.card) = (None, None);
            self.sync_thumbnails();
            return false;
        }
        let target = if is_inside && layout.grow > 1.0 { 1.0 } else { 0.0 };
        self.hover = if (target - self.hover).abs() < 0.03 { target } else { self.hover + (target - self.hover) * 0.3 };
        let bounce_age = now.saturating_sub(self.scene.bounce_at);
        let jump = if self.scene.newest.is_some() && bounce_age < BOUNCE_MS { bounce(bounce_age as f64 / BOUNCE_MS as f64) } else { 0.0 };
        let frame = layout.frame(&self.scene.entries, self.slide.value(), self.hover, (self.hover > 0.0).then_some(point.0));
        let hovered = if is_inside { frame.cell_at(point.0, layout.gap) } else { None };
        // A new request shows its label also without the pointer.
        let newest = if hovered.is_none() && !is_dragged && now < self.scene.open_until { self.scene.entries.iter().position(|entry| entry.request && entry.window == self.scene.newest && entry.window.is_some()) } else { None };
        // The card goes when its request ends, or when its window closes, changes its place in the dock or is minimized.
        let wanted = hovered.or(newest).and_then(|place| self.scene.entries.get(place)).map(|entry| (entry.window, entry.minimized));
        if self.card.as_ref().is_some_and(|card| wanted != Some((Some(card.window), card.minimized))) {
            self.card = None;
        }
        if hovered != self.hovered {
            (self.hovered, self.hovered_since, self.card) = (hovered, Instant::now(), None);
        } else if self.card.is_none() && !is_sliding && !layout.is_stage {
            // The pointer rests on the icon of a window: a card with its live picture comes. A new request shows its card also without the pointer.
            let rested = hovered.filter(|_| self.hovered_since.elapsed().as_millis() as u64 >= PREVIEW_DELAY_MS).map(|place| (place, false));
            if let Some((place, is_auto)) = rested.or(newest.map(|place| (place, true))) {
                self.show_card(&layout, &frame, place, is_auto, bounds);
            }
        }
        if layout.is_stage {
            self.update_peek(hovered.and_then(|place| self.scene.entries.get(place).copied()));
        }
        let label = hovered.or(newest).filter(|_| self.card.is_none());
        let key = format!("{:.3}|{:.2}|{}|{:.2}|{:?}", self.slide.value(), self.hover, if self.hover > 0.0 { point.0.round() } else { -1.0 }, jump, label);
        if key != self.painted {
            self.paint(&layout, &frame, jump, label);
            self.painted = key;
        }
        self.frame = Some(frame);
        is_sliding || is_inside || self.drag.is_some() || self.hover != 0.0 || jump != 0.0
    }

    fn paint(&mut self, layout: &Layout, frame: &Frame, jump: f64, label: Option<usize>) {
        let Some(canvas) = self.canvas.as_mut() else {
            return;
        };
        let (size, pad, thickness) = (f64::from(layout.size), f64::from(layout.pad), f64::from(layout.thickness));
        canvas.clear();
        let panel = layout.canvas_box(frame.panel.0, frame.away, frame.panel.1, thickness);
        let radius = f64::from(layout.radius);
        canvas.shadow(panel.left, panel.top, panel.width, panel.height, radius, 8, 70.0);
        // DeskColor Dock: a light tint and the rim of the panel in the color of the active workspace. The tint stays dark, so the white text stays readable.
        let desk_color = self.scene.desk_color.filter(|_| self.scene.settings.desk_color == DeskColor::Dock);
        canvas.fill_round(panel.left, panel.top, panel.width, panel.height, radius, 0xEB00_0000 | desk_color.map_or(PANEL, |color| mix(PANEL, color, 0.18)));
        canvas.stroke_round(panel.left + 0.5, panel.top + 0.5, panel.width - 1.0, panel.height - 1.0, radius, desk_color.map_or(0x40FF_FFFF, |color| 0xB000_0000 | color), if desk_color.is_some() { 1.5 } else { 1.0 });
        let tile_color = self.scene.desk_color.filter(|_| self.scene.settings.desk_color == DeskColor::Icon).unwrap_or(ACCENT);
        for line in &frame.lines {
            let line = layout.canvas_box(*line, frame.away + pad, 1.0, thickness - 2.0 * pad);
            canvas.fill_round(line.left, line.top, line.width, line.height, 0.0, 0x50FF_FFFF);
        }
        let mut label_place = None;
        for (place, (entry, (start, grown))) in self.scene.entries.iter().zip(&frame.icons).enumerate() {
            let lift = if entry.request && entry.window == self.scene.newest { jump * size * 0.6 } else { 0.0 };
            // A picture of the Stage view is longer and wider than an icon. The overview button among the pictures is in the middle across the panel.
            let is_picture = layout.is_stage && entry.window.is_some();
            let across = if is_picture { f64::from(layout.picture.1) } else { *grown };
            let offset = if layout.is_stage { (f64::from(layout.picture.1) - across) / 2.0 } else { 0.0 };
            let icon = layout.canvas_box(*start, frame.away + pad + lift + offset, *grown, across);
            let text = self.scene.labels.get(place).map(String::as_str).unwrap_or_default();
            let color = entry.window.and_then(|window| self.colors.get(&window)).copied().unwrap_or(ACCENT);
            match entry.window {
                None => canvas.draw_workspace_picture(WorkspacePicture::OverviewButton, entry.workspace, tile_color, icon.left, icon.top, *grown),
                Some(window) if is_picture => {
                    // A dark card with the live picture of the window, a light rim for the active one. A minimized window, or one without a picture, has its icon there.
                    canvas.fill_round(icon.left, icon.top, icon.width, icon.height, 6.0, 0xFF2A_2A31);
                    canvas.stroke_round(icon.left + 0.5, icon.top + 0.5, icon.width - 1.0, icon.height - 1.0, 6.0, if entry.focused { 0xB0FF_FFFF } else { 0x30FF_FFFF }, 1.0);
                    let place = self.thumbnails.get(&window).and_then(|picture| Some((picture, fit_picture(picture.source_size(), (icon.left + 3.0, icon.top + 3.0, icon.width - 6.0, icon.height - 6.0))?)));
                    let is_shown = place.is_some_and(|(picture, (left, top, width, height))| picture.show(haribol_core::Rect { left, top, width, height }, None, frame.fade));
                    if !is_shown {
                        let side = icon.width.min(icon.height) * 0.55;
                        let middle = haribol_core::dock::Box { left: icon.left + (icon.width - side) / 2.0, top: icon.top + (icon.height - side) / 2.0, width: side, height: side };
                        draw_window_icon(canvas, self.icons.get(&window).map(Rc::as_ref), entry.minimized, &middle, side, text, color);
                    }
                }
                Some(window) => draw_window_icon(canvas, self.icons.get(&window).map(Rc::as_ref), entry.minimized, &icon, *grown, text, color),
            }
            if entry.focused {
                let dot = layout.canvas_box(start + grown / 2.0 - 2.5, frame.away + pad / 2.0 - 2.5, 5.0, 5.0);
                canvas.fill_round(dot.left, dot.top, 5.0, 5.0, 2.5, 0xFF00_0000 | lighter(color));
            }
            if label == Some(place) {
                label_place = Some((start + grown / 2.0, frame.away + pad + lift + across + 8.0, text.to_string(), entry.request.then_some(color)));
            }
        }
        if self.scene.entries.is_empty() {
            canvas.draw_text("No windows", panel.left, panel.top, panel.width, panel.height, 0xC0FF_FFFF, 13, true, false);
        }
        if let Some((along, away, text, request_color)) = label_place {
            let is_request = request_color.is_some();
            // A round label next to the icon, away from the edge. A request has a dot in front.
            let (height, dot_room) = (f64::from(LABEL_HEIGHT), if is_request { 14.0 } else { 0.0 });
            let text = if text.is_empty() { "Window".to_string() } else { text };
            let width = f64::from(LABEL_WIDTH).min(canvas.text_width(&text, 13) + 22.0 + dot_room);
            let (along_length, away_length) = if layout.edge.is_vertical() { (height, width) } else { (width, height) };
            let along = (along - along_length / 2.0).min(f64::from(layout.along) - along_length - 2.0).max(2.0);
            let place = layout.canvas_box(along, away, along_length, away_length);
            canvas.shadow(place.left, place.top, place.width, place.height, height / 2.0, 5, 60.0);
            canvas.fill_round(place.left, place.top, place.width, place.height, height / 2.0, 0xEE26_262C);
            canvas.stroke_round(place.left + 0.5, place.top + 0.5, place.width - 1.0, place.height - 1.0, height / 2.0, 0x38FF_FFFF, 1.0);
            if let Some(color) = request_color {
                canvas.fill_round(place.left + 11.0, place.top + height / 2.0 - 4.0, 8.0, 8.0, 4.0, 0xFF00_0000 | color);
            }
            canvas.draw_text(&text, place.left + 11.0 + dot_room, place.top, place.width - 22.0 - dot_room, place.height, 0xFFED_EDED, 13, false, false);
        }
        canvas.commit(self.hwnd, layout.place.0, layout.place.1, (255.0 * frame.fade).round() as u8);
        if !self.is_visible {
            // The first picture is ready before the window shows, so nothing blinks.
            unsafe { ShowWindow(self.hwnd, SW_SHOWNOACTIVATE) };
            self.is_visible = true;
        }
    }

    fn show_card(&mut self, layout: &Layout, frame: &Frame, place: usize, is_auto: bool, bounds: (i32, i32, i32, i32)) {
        let (Some(entry), Some((start, grown))) = (self.scene.entries.get(place).copied(), frame.icons.get(place).copied()) else {
            return;
        };
        // A request that is minimized has no picture, so it keeps its label.
        let Some(window) = entry.window.filter(|_| !(is_auto && entry.minimized)) else {
            return;
        };
        // The card belongs to the dock, so it stays above it. It takes no focus, and clicks go through it.
        let hwnd = unsafe { CreateWindowExW(WS_EX_TOPMOST_STYLE | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED_STYLE | 0x20, wide("STATIC").as_ptr(), wide("Haribol dock preview (Rust)").as_ptr(), WS_POPUP, 0, 0, 1, 1, self.hwnd, 0, 0, std::ptr::null()) };
        if hwnd == 0 {
            return;
        }
        // Windows has no picture of a minimized window, only a white card.
        let picture = if entry.minimized { None } else { Thumbnail::register(hwnd as WindowId, window) };
        let preview = layout.preview(start + grown / 2.0, picture.as_ref().map(Thumbnail::source_size), is_auto, bounds);
        let (left, top, width, height) = preview.card;
        let mut canvas = Canvas::new(width, height);
        canvas.clear();
        canvas.fill_round(0.0, 0.0, f64::from(width), f64::from(height), 8.0, 0xFF00_0000 | PANEL);
        canvas.stroke_round(0.5, 0.5, f64::from(width) - 1.0, f64::from(height) - 1.0, 8.0, 0x38FF_FFFF, 1.0);
        let title = self.scene.labels.get(place).map(String::as_str).filter(|title| !title.is_empty()).unwrap_or("Window");
        canvas.draw_text(title, 10.0, 8.0, f64::from(width - 20), 18.0, 0xFFED_EDED, 12, false, false);
        canvas.commit(hwnd, left, top, 255);
        if let (Some(picture), Some((picture_left, picture_top, picture_width, picture_height))) = (&picture, preview.picture) {
            picture.show(haribol_core::Rect { left: picture_left, top: picture_top, width: picture_width, height: picture_height }, None, 1.0);
        }
        unsafe { ShowWindow(hwnd, SW_SHOWNOACTIVATE) };
        self.card = Some(Card { hwnd, window, minimized: entry.minimized, _picture: picture });
        self.painted.clear();
    }

    /// The mark has the color of the workspace of the newest request, else of its window.
    fn update_mark(&mut self, is_away: bool, layout: &Layout, bounds: (i32, i32, i32, i32)) {
        let request = self.scene.entries.iter().find(|entry| entry.request && entry.window == self.scene.newest && entry.window.is_some()).filter(|_| is_away);
        let wanted = request.map(|entry| {
            let desk = self.scene.workspace_colors.get(usize::from(entry.workspace).wrapping_sub(1)).copied().flatten().filter(|_| self.scene.settings.desk_color != DeskColor::Off);
            let place = mark_place(layout.edge, bounds, layout.middle_on_screen());
            (place.0, place.1, desk.or_else(|| entry.window.and_then(|window| self.colors.get(&window)).copied()).unwrap_or(ACCENT))
        });
        if wanted == self.marked {
            return;
        }
        self.marked = wanted;
        let Some((left, top, color)) = wanted else {
            if self.mark != 0 {
                unsafe { ShowWindow(self.mark, SW_HIDE) };
            }
            return;
        };
        if self.mark == 0 {
            // Clicks go through it: WS_EX_TRANSPARENT.
            self.mark = unsafe { CreateWindowExW(WS_EX_TOPMOST_STYLE | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED_STYLE | 0x20, wide("STATIC").as_ptr(), wide("Haribol dock mark (Rust)").as_ptr(), WS_POPUP, 0, 0, 1, 1, 0, 0, 0, std::ptr::null()) };
        }
        let place = mark_place(layout.edge, bounds, layout.middle_on_screen());
        let canvas = Canvas::new(place.2, place.3);
        canvas.clear();
        canvas.fill_round(0.0, 0.0, f64::from(place.2), f64::from(place.3), 2.5, 0xF000_0000 | color);
        canvas.commit(self.mark, left, top, 255);
        unsafe { ShowWindow(self.mark, SW_SHOWNOACTIVATE) };
    }

    fn entry_at(&self, canvas_x: i32, canvas_y: i32) -> Option<Entry> {
        let (layout, frame) = (self.layout.as_ref()?, self.frame.as_ref()?);
        let point = layout.point_of(layout.place.0 + canvas_x, layout.place.1 + canvas_y);
        frame.cell_at(point.0, layout.gap).and_then(|place| self.scene.entries.get(place)).copied()
    }

    /// A right click on the icon of a window: a menu at the pointer. The main thread does the chosen command.
    fn on_menu(&mut self, canvas_x: i32, canvas_y: i32) {
        let Some((entry, window)) = self.entry_at(canvas_x, canvas_y).and_then(|entry| entry.window.map(|window| (entry, window))) else {
            return;
        };
        let is_on_top = unsafe { crate::api::GetWindowLongPtrW(window as Hwnd, crate::api::GWL_EXSTYLE) & crate::api::WS_EX_TOPMOST != 0 };
        self.card = None;
        // The menu stops the steps of the dock, so the window goes back first.
        self.end_peek(false);
        let program = self.scene.entries.iter().position(|other| other.window == Some(window) && other.request == entry.request).and_then(|place| self.scene.program_rules.get(place).copied().flatten());
        let auto_color = (!entry.request).then(|| crate::window_colors::is_auto(&self.scene.colors_file, window));
        let lines = menu_lines(&entry, is_on_top, self.scene.active, &self.scene.names, program, auto_color);
        let chosen = unsafe {
            let menu = CreatePopupMenu();
            // The lists `Move to` and `Color`. Windows destroys a list together with the menu that has it.
            let mut lists: Vec<(&str, isize)> = Vec::new();
            for (place, line) in lines.iter().enumerate() {
                // An "&" in a name is not a key mark.
                let text: Vec<u16> = line.text.replace('&', "&&").encode_utf16().chain([0]).collect();
                let target = match line.list {
                    None => menu,
                    Some(name) => match lists.iter().find(|list| list.0 == name) {
                        Some(list) => list.1,
                        None => {
                            let list = CreatePopupMenu();
                            AppendMenuW(menu, MF_POPUP, list as usize, wide(name).as_ptr());
                            lists.push((name, list));
                            list
                        }
                    },
                };
                match line.choice {
                    Some(_) => AppendMenuW(target, if line.checked { MF_CHECKED } else { 0 }, place + 1, text.as_ptr()),
                    None => AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null()),
                };
            }
            let (before, mut point) = (GetForegroundWindow(), Point::default());
            GetCursorPos(&mut point);
            // Without the focus the menu does not close at a click beside it.
            SetForegroundWindow(self.hwnd);
            let chosen = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, point.x, point.y, 0, self.hwnd, std::ptr::null());
            // An empty message ends the menu mode, as in the other menus.
            PostMessageW(self.hwnd, 0, 0, 0);
            DestroyMenu(menu);
            // The focus goes back to the window that had it.
            if GetForegroundWindow() == self.hwnd && before != 0 && crate::api::IsWindowVisible(before) != 0 {
                SetForegroundWindow(before);
            }
            chosen
        };
        if let Some(choice) = usize::try_from(chosen).ok().and_then(|line| lines.get(line.wrapping_sub(1))).and_then(|line| line.choice) {
            self.tell(DockEvent::Menu(window, choice));
        }
        self.painted.clear();
    }

    /// Like a button of the taskbar. The main thread does the work, because it has the switcher.
    fn on_click(&mut self, canvas_x: i32, canvas_y: i32) {
        let Some(entry) = self.entry_at(canvas_x, canvas_y) else {
            return;
        };
        match entry.window {
            None => self.tell(DockEvent::Overview),
            Some(window) if entry.request => self.tell(DockEvent::Request(window)),
            Some(window) if self.scene.settings.is_stage => {
                // The window that came forward stays there and gets the focus.
                self.end_peek(self.peek == Some(window));
                self.tell(DockEvent::Focus(window));
            }
            Some(window) => self.tell(DockEvent::Window(window)),
        }
        if entry.window.is_none() || entry.request {
            self.reveal.set_shown(false);
            self.start_slide(0.0, false);
        }
    }
}

/// The settings of the dock from the texts of the config section Workspaces.
pub fn settings_of(get: impl Fn(&str) -> Option<String>) -> Settings {
    let number = |name: &str, default: i32, least: i32, most: i32| get(name).and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(default).clamp(least, most);
    let place = get("DockPlace").and_then(|text| text.trim().parse::<f64>().ok()).filter(|percent| percent.is_finite()).map_or(MIDDLE, |percent| (percent * 10.0).round().clamp(0.0, 1000.0) as i32);
    let flag = |name: &str, default: bool| get(name).map_or(default, |text| !matches!(text.trim().to_ascii_lowercase().as_str(), "0" | "false" | ""));
    Settings { edge: Edge::from_name(&get("DockEdge").unwrap_or_default()), place, size: number("DockIconSize", 40, 16, 64), auto_hide: flag("DockAutoHide", true), magnify: number("DockMagnify", 150, 100, 300), overview_button: flag("DockOverviewButton", true), is_stage: get("DockView").is_some_and(|view| view.trim().eq_ignore_ascii_case("Stage")), stage_size: number("DockStageSize", 160, 80, 320), stage_delay_ms: number("DockStageDelay", 200, 0, 1000) as u64, desk_color: DeskColor::from_name(&get("DockDeskColor").unwrap_or_default()) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_slide_ends_in_place_and_the_bounce_ends_at_rest() {
        assert!(spring(0.0).abs() < 1e-9 && (spring(1.0) - 1.0).abs() < 1e-9);
        assert!(spring(0.8) > 1.0, "a little past the place");
        assert_eq!((bounce(0.0), bounce(1.0)), (0.0, 0.0));
        assert_eq!(lighter(0x000000), 0x595959);
    }

    #[test]
    fn the_settings_come_from_the_config_texts() {
        let settings = settings_of(|name| match name {
            "DockEdge" => Some("Bottom".to_string()),
            "DockIconSize" => Some("200".to_string()),
            "DockPlace" => Some("12.6".to_string()),
            "DockAutoHide" => Some("0".to_string()),
            "DockView" => Some("stage".to_string()),
            "DockStageSize" => Some("40".to_string()),
            _ => None,
        });
        assert_eq!(settings, Settings { edge: Edge::Bottom, place: 126, size: 64, auto_hide: false, magnify: 150, overview_button: true, desk_color: DeskColor::Icon, is_stage: true, stage_size: 80, stage_delay_ms: 200 });
    }
}
