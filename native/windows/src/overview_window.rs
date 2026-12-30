//! The windows of the workspace overview: a black window with the live pictures of all windows, and above it a transparent window with the page that shows names, frames and menus.
//! They have their own thread, because a web view and its window need a thread that reads messages. The main thread has the switcher: it makes a scene, and it gets each message of the page as JSON text.
//! It follows `plugins/Workspaces/WorkspaceOverview.ahk` and `WorkspaceView.ahk`.
//! In a drag the page does not get the pointer, so the thread of the windows reads it for each frame of the screen and tells the main thread. The rules of a drag are in `haribol_core::map_drag`.

#![allow(non_snake_case)]

use crate::api::*;
use crate::input::InputMessage;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::paint_api::{ShowWindow, SW_HIDE, WS_POPUP};
use crate::thumbnail::{wait_for_frame, Thumbnail};
use crate::web_view::{is_project_page, WebView, WebViewSetup, PROJECT_ORIGIN};
use crate::window_api::{CreateWindowExW, DestroyWindow, GetSystemMetrics, SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW};
use crate::program_search::{ProgramNews, SearchHost};
use crate::workspace_windows::{program_path, WindowsWorkspaceWindows};
use haribol_core::dock::Edge;
use haribol_core::json::{object, Json};
use haribol_core::quick::{Quick, QuickMode};
use haribol_core::map_drag::{picture_at, Desk, Hand, Landing, MapDrag};
use haribol_core::program_search::Choice;
use haribol_core::overview::{items, Camera, Item, Map, MapWindow, FRAME, GAP};
use haribol_core::shape::{part, tile, Magnet, Minimum};
use haribol_core::snap::Edges;
use haribol_core::window_actions::WindowControl;
use haribol_core::workspaces::{Switcher, WorkspaceWindows};
use haribol_core::{Rect, WindowId};
use std::cell::RefCell;
use std::collections::HashMap;
use std::ffi::c_void;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::mpsc;
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

const PAGE: &str = "plugins/Workspaces/ui/dist/index.html";
/// A program needs some time to close or minimize its window.
const REFRESH_MS: u64 = 250;
const WINDOW_BUTTONS: [&str; 6] = ["Move", "Everywhere", "Pin", "Minimize", "Maximize", "Close"];
const WM_APP: u32 = 0x8000;
/// The size of a window icon on the page, in pixels.
const ICON_SIZE: i32 = 32;
const WS_EX_TOPMOST: u32 = 0x0000_0008;
/// The window has no surface of its own, so it is transparent where the page is.
const WS_EX_NOREDIRECTIONBITMAP: u32 = 0x0020_0000;
const SW_SHOWNA: i32 = 8;
const SWP_SHOWWINDOW: u32 = 0x0040;
const BLACK_BRUSH: i32 = 4;
const SM_XVIRTUALSCREEN: i32 = 76;
/// Not 0 when the user changed the left and the right button of the mouse.
const SM_SWAPBUTTON: i32 = 23;
const VK_ESCAPE: i32 = 0x1B;
/// The page tells the Esc key within this time of the key state that stopped a drag.
const ESCAPE_MS: u64 = 400;
/// The page has this much time to show the name of a dropped window. Then the window above the page goes away without its word, because it takes the pointer.
const SETTLE_MS: u64 = 500;

/// WNDCLASSEXW of Windows.
#[repr(C)]
struct WindowClass {
    size: u32,
    style: u32,
    procedure: unsafe extern "system" fn(Hwnd, u32, usize, isize) -> isize,
    class_extra: i32,
    window_extra: i32,
    instance: isize,
    icon: isize,
    cursor: isize,
    background: isize,
    menu_name: *const u16,
    class_name: *const u16,
    small_icon: isize,
}

#[link(name = "user32")]
extern "system" {
    fn RegisterClassExW(class: *const WindowClass) -> u16;
    fn DefWindowProcW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize;
    fn FindWindowW(class: *const u16, title: *const u16) -> Hwnd;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn GetDpiForSystem() -> u32;
}

#[link(name = "gdi32")]
extern "system" {
    fn GetStockObject(object: i32) -> isize;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

/// The settings of the overview from the config file.
#[derive(Clone, Debug, PartialEq)]
pub struct OverviewSettings {
    pub gap: i32,
    pub menu_open: String,
    pub middle: String,
    pub shift_middle: String,
    pub quick_key: String,
    pub sticky_key: String,
    /// RRGGBB.
    pub color: String,
    pub pinned: String,
    pub outline: bool,
    /// The buttons on the window under the pointer, in lower case.
    pub buttons: Vec<String>,
    pub animation_ms: u64,
    /// The feel of a drag, from the settings of WinDrag. 0 turns a magnet off.
    pub magnet: Magnet,
    /// Where the quick panel shows, and its items as the JSON text of the setting `QuickItems`.
    pub quick_mode: QuickMode,
    pub quick_items: String,
    /// The settings in the middle of the map, as the list of the page.
    pub options: Json,
}

impl OverviewSettings {
    /// The code of the key of the sticky resize for `GetAsyncKeyState`. 0: no key.
    pub fn sticky_code(&self) -> i32 {
        code_of_name(&self.sticky_key)
    }

    /// The code of the key of the quick position for `GetAsyncKeyState`. 0: no key.
    pub fn quick_code(&self) -> i32 {
        code_of_name(&self.quick_key)
    }

    /// `get` reads one value of the config file by section and key.
    pub fn read(get: impl Fn(&str, &str) -> Option<String>) -> OverviewSettings {
        let text = |section: &str, key: &str, default: &str| get(section, key).map(|value| value.trim().to_string()).filter(|value| !value.is_empty()).unwrap_or_else(|| default.to_string());
        let flag = |key: &str, default: bool| get("Workspaces", key).map_or(default, |value| !matches!(value.trim().to_ascii_lowercase().as_str(), "0" | "false" | ""));
        let drag_number = |key: &str, default: i32| get("WinDrag", key).and_then(|value| value.trim().parse::<i32>().ok()).unwrap_or(default);
        let drag_flag = |key: &str| get("WinDrag", key).is_none_or(|value| !matches!(value.trim().to_ascii_lowercase().as_str(), "0" | "false" | ""));
        let number = |key: &str, default: i32| get("Workspaces", key).and_then(|value| value.trim().parse::<i32>().ok()).unwrap_or(default);
        let color = |section: &str, key: &str, default: &str| {
            let value = text(section, key, default).trim_start_matches('#').trim_start_matches("0x").trim_start_matches("0X").to_uppercase();
            if value.len() == 6 && value.chars().all(|character| character.is_ascii_hexdigit()) {
                value
            } else {
                default.to_string()
            }
        };
        OverviewSettings {
            options: haribol_core::options::for_page(&get),
            gap: number("OverviewGap", GAP).clamp(0, 200),
            menu_open: text("Workspaces", "OverviewMenuOpen", "Click"),
            middle: text("Workspaces", "MiddleClickAction", "close"),
            shift_middle: text("Workspaces", "ShiftMiddleClickAction", "pin"),
            quick_key: state_key(&text("WinDrag", "QuickPositionHotkey", "LCtrl")),
            sticky_key: state_key(&text("WinDrag", "StickyResizeModifier", "LShift")),
            color: color("WinDrag", "OverlayColor", "2080DD"),
            pinned: color("WindowManager", "WindowOnTopBorderColor", "AACCFF"),
            outline: flag("OutlineActiveWindow", false),
            buttons: WINDOW_BUTTONS.iter().filter(|name| flag(&format!("WindowButton{name}"), matches!(**name, "Minimize" | "Maximize" | "Close"))).map(|name| name.to_lowercase()).collect(),
            animation_ms: if text("GENERAL", "Motion", "auto").eq_ignore_ascii_case("off") { 0 } else { number("OverviewAnimationMs", 150).clamp(0, 2000) as u64 },
            quick_mode: QuickMode::from_name(&text("Workspaces", "QuickPanel", "auto")),
            quick_items: text("Workspaces", "QuickItems", haribol_core::quick::DEFAULT),
            magnet: Magnet {
                screen: if drag_flag("EnableSnapping") { f64::from(drag_number("SnappingDistance", 10)) } else { 0.0 },
                windows: if drag_flag("SnapToWindows") { f64::from(drag_number("SnapToWindowsDistance", 20)) } else { 0.0 },
                resistance: f64::from(drag_number("ResizeAxisThreshold", 50)),
            },
        }
    }

    /// The settings object of the page.
    pub fn page_json(&self) -> Json {
        object([
            ("middle", self.middle.as_str().into()),
            ("shiftMiddle", self.shift_middle.as_str().into()),
            ("quickKey", self.quick_key.as_str().into()),
            ("stickyKey", self.sticky_key.as_str().into()),
            ("color", format!("#{}", self.color).into()),
            ("pinned", format!("#{}", self.pinned).into()),
            ("outline", i32::from(self.outline).into()),
            ("buttons", self.buttons.iter().map(|name| name.as_str().into()).collect::<Vec<Json>>().into()),
            ("options", self.options.clone()),
            ("menuOpen", self.menu_open.as_str().into()),
            // The search also finds programs and actions. The AutoHotkey version does not say so, and its page finds only windows.
            ("finds", true.into()),
        ])
    }
}

/// The name of the key that a hotkey of only modifier signs means: `<^` is the left Ctrl key. Another text is a key name already.
fn state_key(hotkey: &str) -> String {
    let side = match hotkey.chars().next() {
        Some('<') => "L",
        Some('>') => "R",
        _ => "",
    };
    let name = match hotkey.trim_start_matches(['<', '>']) {
        "^" => "Ctrl",
        "!" => "Alt",
        "+" => "Shift",
        "#" => return format!("{}Win", if side.is_empty() { "L" } else { side }),
        _ => return hotkey.to_string(),
    };
    format!("{side}{name}")
}

/// The Windows code of a key by its name. 0 for no key.
fn code_of_name(name: &str) -> i32 {
    haribol_core::keys::Key::from_name(name).and_then(crate::key_codes::code_of).map_or(0, |code| i32::from(code.0))
}

/// What the overview shows. The main thread makes it from the switcher.
pub struct OverviewScene {
    pub map: Map,
    /// From the bottom to the top.
    pub items: Vec<Item>,
    /// The state message for the page, as JSON text.
    pub state: String,
    pub active: u8,
    pub animation_ms: u64,
    /// The strip of the quick panel on the map, when it shows.
    pub quick: Option<Rect>,
}

/// What takes room at the edges of the map: the edge and the room of the dock above the map, and the items of the quick panel for the page.
#[derive(Clone, Debug, Default)]
pub struct Sides {
    pub dock: Option<(Edge, i32)>,
    pub quick: Option<Json>,
}

/// The width of the quick panel without a dock, in pixels of a screen with 96 DPI: the dock margin and a panel of 40 pixel icons.
const QUICK_ROOM: f64 = 60.0;

/// All monitors together, as Windows counts them.
fn whole_screen() -> Rect {
    let metric = |place: i32| unsafe { GetSystemMetrics(SM_XVIRTUALSCREEN + place) };
    Rect { left: metric(0), top: metric(1), width: metric(2), height: metric(3) }
}

fn native_rect(hwnd: Hwnd) -> NativeRect {
    let mut rect = NativeRect::default();
    unsafe { GetWindowRect(hwnd, &mut rect) };
    rect
}

/// The invisible borders of a window: how its visible frame differs from its rectangle in left, top, width and height.
pub(crate) fn read_insets(hwnd: Hwnd) -> Option<(i32, i32, i32, i32)> {
    let (outer, mut inner) = (native_rect(hwnd), NativeRect::default());
    (unsafe { DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &mut inner as *mut NativeRect as *mut c_void, std::mem::size_of::<NativeRect>() as u32) } == 0).then(|| (inner.left - outer.left, inner.top - outer.top, (inner.right - inner.left) - (outer.right - outer.left), (inner.bottom - inner.top) - (outer.bottom - outer.top)))
}

/// Reads the windows of all workspaces for the map. `insets` keeps the invisible borders of each window, because a minimized or hidden window does not tell them.
pub fn read_scene(switcher: &mut Switcher, windows: &WindowsWorkspaceWindows, settings: &OverviewSettings, insets: &mut HashMap<WindowId, (i32, i32, i32, i32)>, program_rules: Option<&dyn Fn(WindowId) -> (bool, u8)>, rule: Option<&Json>, sides: Sides) -> OverviewScene {
    let screen = whole_screen();
    let scale = f64::from(unsafe { GetDpiForSystem() }.max(96)) / 96.0;
    // One gap in all directions. The toolbar of a workspace lies in it.
    let gap = (f64::from(settings.gap) * scale).round() as i32;
    let quick_mode = if sides.quick.is_some() { settings.quick_mode } else { QuickMode::Off };
    let (map, quick) = Map::with_rooms(screen, gap, sides.dock, quick_mode, (QUICK_ROOM * scale).round() as i32);
    let monitors: Vec<(i32, i32, i32, i32)> = windows.monitors().iter().filter_map(|monitor| {
        let numbers: Vec<i32> = monitor.bounds.split(',').filter_map(|part| part.trim().parse().ok()).collect();
        (numbers.len() == 4).then(|| (numbers[0], numbers[1], numbers[2], numbers[3]))
    }).collect();
    let list = switcher.read();
    insets.retain(|id, _| list.iter().any(|placed| placed.window.id == *id));
    let map_windows = list.iter().map(|placed| {
        let (window, hwnd) = (&placed.window, placed.window.id as Hwnd);
        if !window.minimized && !window.away {
            // The frame that the user sees is inside the rectangle of the window.
            if let Some(inset) = read_insets(hwnd) {
                insets.insert(window.id, inset);
            }
        }
        let inset = insets.get(&window.id).copied().unwrap_or_default();
        let frame = Rect { left: window.frame.left + inset.0, top: window.frame.top + inset.1, width: window.frame.width + inset.2, height: window.frame.height + inset.3 };
        let middle = (window.frame.left + window.frame.width / 2, window.frame.top + window.frame.height / 2);
        let monitor = monitors.iter().find(|monitor| middle.0 >= monitor.0 && middle.0 < monitor.2 && middle.1 >= monitor.1 && middle.1 < monitor.3);
        let (always, ruled) = program_rules.map_or((false, 0), |program_rules| program_rules(window.root));
        let covers_monitor = monitor.is_some_and(|monitor| window.frame.left <= monitor.0 && window.frame.top <= monitor.1 && window.frame.left + window.frame.width >= monitor.2 && window.frame.top + window.frame.height >= monitor.3);
        MapWindow {
            id: window.id,
            root: window.root,
            workspace: placed.workspace,
            frame,
            minimized: window.minimized,
            maximized: window.maximized,
            everywhere: placed.everywhere,
            always,
            ruled,
            title: windows.title_of(window.id),
            app: windows.app_of(window.id).split('|').next().unwrap_or_default().to_string(),
            full: window.maximized || covers_monitor,
            pinned: unsafe { GetWindowLongPtrW(hwnd, GWL_EXSTYLE) } & WS_EX_TOPMOST as isize != 0,
            focused: switcher.last_focus_of(placed.workspace) == Some(window.id),
        }
    });
    let items = items(map_windows.collect(), screen);
    let looks: Vec<(String, String)> = (1..=8).map(|workspace| {
        let look = switcher.look_of(workspace);
        (look.name, look.color)
    }).collect();
    let state = map.state(&items, &looks, switcher.active(), settings.page_json(), rule, quick.zip(sides.quick)).write();
    OverviewScene { map, items, state, active: switcher.active(), animation_ms: settings.animation_ms, quick }
}

pub enum OverviewCommand {
    Open(Box<OverviewScene>),
    /// The windows changed while the map is open.
    Refresh(Box<OverviewScene>),
    /// A JSON message for the page.
    Post(String),
    /// Zoom to this workspace and close.
    Close(u8),
    /// Ask the main thread for a refresh after a short time.
    RefreshSoon,
    /// A button went down on the map. Tell the pointer and the keys for each frame of the screen until the button goes up: the codes of the button, of the quick key and of the sticky key.
    Watch { button: i32, quick: i32, sticky: i32 },
    /// One step of a drag.
    Drag(Box<DragFrame>),
    /// The page drew the frame and the name of the dragged window in its strip below the screen: these parts of the page, and where the middle of the name is from the middle of the window.
    Sprites { frame: Rect, label: Rect, offset: (i32, i32) },
    /// The drag is over. With a scene the windows of the map changed.
    DragEnd { scene: Option<Box<OverviewScene>>, sprite: Option<(Rect, bool)> },
    /// The page shows the name at its new place, so the pictures of the frame and the name go away.
    Settled,
}

/// One step of a drag for the windows of the map.
pub struct DragFrame {
    pub is_first: bool,
    pub window: WindowId,
    pub framed: bool,
    /// The pictures that move: the window, its rectangle on the map, and the workspace that cuts it.
    pub pictures: Vec<(WindowId, Rect, Option<Rect>)>,
    /// Where the dragged window is, and false when it has no picture because it is minimized.
    pub sprite: (Rect, bool),
    /// The `drag` message for the page.
    pub message: String,
}

/// What the overview tells the main thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum OverviewEvent {
    /// A message of the page, as JSON text.
    Page(String),
    /// The time of `RefreshSoon` is over.
    RefreshNow,
    /// The pointer and the keys while a button is down on the map. `is_down`: the button is still down.
    Hand { hand: Hand, is_down: bool, is_escape: bool },
    /// The overview cannot work. The text says why.
    Failed(String),
}

/// The overview. Its windows go away when this value is dropped.
pub struct OverviewWindow {
    commands: mpsc::Sender<OverviewCommand>,
    thread_id: u32,
    thread: Option<JoinHandle<()>>,
}

impl OverviewWindow {
    /// Starts the thread and, in it, the page. The page needs about half a second; a command that comes earlier waits.
    pub fn start(events: mpsc::Sender<InputMessage>, loader: PathBuf, data_folder: PathBuf, project_folder: PathBuf) -> OverviewWindow {
        let (commands, receiver) = mpsc::channel();
        let (ready_sender, ready) = mpsc::channel();
        let thread = std::thread::spawn(move || {
            let _ = ready_sender.send(unsafe { GetCurrentThreadId() });
            if let Err(problem) = run(&events, receiver, loader, data_folder, project_folder) {
                let _ = events.send(InputMessage::Overview(OverviewEvent::Failed(problem)));
            }
        });
        OverviewWindow { commands, thread_id: ready.recv().unwrap_or(0), thread: Some(thread) }
    }

    pub fn send(&self, command: OverviewCommand) {
        let _ = self.commands.send(command);
        // The thread waits for a message of Windows.
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
    }
}

impl Drop for OverviewWindow {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

/// One live picture on the map.
struct Picture {
    /// The window of the picture. 0 for the desktop and the taskbar.
    source: WindowId,
    thumbnail: Thumbnail,
    workspace: u8,
    frame: Rect,
    framed: bool,
    covered: bool,
}

/// The open map.
struct Stage {
    window: Hwnd,
    map: Map,
    pictures: Vec<Picture>,
    animation_ms: u64,
    /// A transparent window above the page, only while a drag needs it. The picture of the dragged window, its frame and its name are there, so the outlines, names and dimming of the page do not cover them. 0 for none.
    lift: Hwnd,
    /// The picture of the dragged window in `lift`, and true when the window has a frame on the map.
    lifted: Option<(WindowId, Thumbnail, bool)>,
    sprites: Option<Sprites>,
    /// Where the dragged window is, and false when it has no picture.
    sprite: (Rect, bool),
}

/// The page draws two or three frames later than Windows moves a picture. So in a drag the name and the frame are pictures too: parts of the page itself. Windows moves them together with the window.
struct Sprites {
    frame: Thumbnail,
    label: Thumbnail,
    frame_source: Rect,
    label_source: Rect,
    offset: (i32, i32),
}

impl Stage {
    fn place_sprites(&self) {
        let Some(sprites) = &self.sprites else { return };
        let (rect, has_picture) = self.sprite;
        if has_picture {
            sprites.frame.show(rect, Some(sprites.frame_source), 1.0);
        } else {
            sprites.frame.hide();
        }
        let label = sprites.label_source;
        let middle = (f64::from(rect.left) + f64::from(rect.width) / 2.0 + f64::from(sprites.offset.0), f64::from(rect.top) + f64::from(rect.height) / 2.0 + f64::from(sprites.offset.1));
        sprites.label.show(Rect { left: (middle.0 - f64::from(label.width) / 2.0).round() as i32, top: (middle.1 - f64::from(label.height) / 2.0).round() as i32, width: label.width, height: label.height }, Some(label), 1.0);
    }

    fn drop_lift(&mut self) {
        self.lifted = None;
        self.sprites = None;
        if self.lift != 0 {
            unsafe { DestroyWindow(self.lift) };
            self.lift = 0;
        }
    }

    /// One step of a drag: the pictures go to their new places.
    fn drag(&mut self, frame: &DragFrame) {
        for (id, rect, clip) in &frame.pictures {
            match (&self.lifted, self.pictures.iter().find(|picture| picture.source == *id)) {
                (Some((lifted, thumbnail, framed)), _) if lifted == id => {
                    picture_at(*rect, *framed, None, (0, 0)).is_some_and(|picture| thumbnail.show(picture.place, None, 1.0))
                }
                (_, Some(picture)) => match picture_at(*rect, picture.framed, *clip, picture.thumbnail.source_size()) {
                    Some(place) => picture.thumbnail.show(place.place, place.source, 1.0),
                    None => picture.thumbnail.hide(),
                },
                _ => false,
            };
        }
        self.sprite = frame.sprite;
        self.place_sprites();
    }

    fn draw(&self, camera: Camera) {
        let frame = self.map.frame_width(camera);
        for picture in &self.pictures {
            match self.map.picture(camera, picture.workspace, picture.frame, picture.framed, true, picture.thumbnail.source_size()) {
                // A covered window is above its cover only on the map, so it fades out with the zoom.
                Some(place) => picture.thumbnail.show(place.place, place.source, if picture.covered { (frame / FRAME).min(1.0) } else { 1.0 }),
                None => picture.thumbnail.hide(),
            };
        }
    }

    fn animate(&self, from: Camera, to: Camera) {
        let started = Instant::now();
        while self.animation_ms > 0 && started.elapsed() < Duration::from_millis(self.animation_ms) {
            self.draw(self.map.camera_between(from, to, started.elapsed().as_secs_f64() * 1000.0 / self.animation_ms as f64));
            wait_for_frame();
        }
        self.draw(to);
        wait_for_frame();
    }
}

impl Drop for Stage {
    fn drop(&mut self) {
        self.pictures.clear();
        self.drop_lift();
        unsafe { DestroyWindow(self.window) };
    }
}

/// The pictures of a scene in a map window: the desktop of each workspace, the windows from the bottom to the top, then the taskbar of each workspace.
fn pictures_of(window: Hwnd, scene: &OverviewScene) -> Vec<Picture> {
    let find = |class: &str| unsafe { FindWindowW(wide(class).as_ptr(), std::ptr::null()) };
    let (desktop, taskbar) = (find("Progman"), crate::tray_host::windows_taskbar());
    let mut pictures = Vec::new();
    let mut add = |source: Hwnd, workspace: u8, frame: Rect, framed: bool, covered: bool| {
        if let Some(thumbnail) = Thumbnail::register(window as WindowId, source as WindowId) {
            let is_window = source != desktop && source != taskbar;
            pictures.push(Picture { source: if is_window { source as WindowId } else { 0 }, thumbnail, workspace, frame, framed, covered });
        }
    };
    for workspace in 1..=8 {
        add(desktop, workspace, scene.map.screen, false, false);
    }
    // Windows has no picture of a minimized window, only a white card. Such a window has only its icon on the page.
    for item in scene.items.iter().filter(|item| !item.window.minimized) {
        add(item.window.id as Hwnd, item.window.workspace, item.window.frame, item.framed, item.covered);
    }
    if taskbar != 0 {
        let rect = native_rect(taskbar);
        for workspace in 1..=8 {
            add(taskbar, workspace, Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top }, false, false);
        }
    }
    pictures
}

/// What the page told before the loop could look.
#[derive(Default)]
struct PageLink {
    is_ready: bool,
    /// Messages for the page that wait for its start.
    waiting: Vec<String>,
}

fn run(events: &mpsc::Sender<InputMessage>, commands: mpsc::Receiver<OverviewCommand>, loader: PathBuf, data_folder: PathBuf, project_folder: PathBuf) -> Result<(), String> {
    let class_name = wide("HaribolOverview");
    let class = WindowClass { size: std::mem::size_of::<WindowClass>() as u32, style: 0, procedure: DefWindowProcW, class_extra: 0, window_extra: 0, instance: 0, icon: 0, cursor: 0, background: unsafe { GetStockObject(BLACK_BRUSH) }, menu_name: std::ptr::null(), class_name: class_name.as_ptr(), small_icon: 0 };
    if unsafe { RegisterClassExW(&class) } == 0 {
        return Err("Windows refused the window class of the overview".to_string());
    }
    let make = |title: &str, style: u32, owner: Hwnd| unsafe { CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | style, class_name.as_ptr(), wide(title).as_ptr(), WS_POPUP, 0, 0, 640, 480, owner, 0, 0, std::ptr::null()) };
    let page_window = make("Haribol workspace map", WS_EX_NOREDIRECTIONBITMAP, 0);
    if page_window == 0 {
        return Err("Windows made no window for the page of the overview".to_string());
    }
    let link: Rc<RefCell<PageLink>> = Rc::default();
    let (link_inside, events_inside) = (link.clone(), events.clone());
    let view = WebView::create(WebViewSetup {
        parent: page_window,
        loader,
        data_folder,
        project_folder: Some(project_folder),
        allows_page: Box::new(is_project_page),
        start_script: None,
        is_app: false,
        on_message: Box::new(move |text| {
            if Json::parse(&text).is_ok_and(|message| message.text_of("type") == "ready") {
                link_inside.borrow_mut().is_ready = true;
            } else {
                let _ = events_inside.send(InputMessage::Overview(OverviewEvent::Page(text)));
            }
        }),
    });
    let view = match view {
        Ok(view) => view,
        Err(problem) => {
            unsafe { DestroyWindow(page_window) };
            return Err(problem);
        }
    };
    view.navigate(&format!("{PROJECT_ORIGIN}{PAGE}"));
    let post = |text: String| link.borrow_mut().waiting.push(text);
    let take_focus = |stage: &Stage| unsafe {
        // Both windows of the map go above all others, the page on top.
        SetWindowPos(stage.window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        SetWindowPos(page_window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        SetForegroundWindow(page_window);
        view.focus_page();
    };
    let mut stage: Option<Stage> = None;
    let mut refresh_at: Option<Instant> = None;
    // The codes of the button and the two keys of a drag, and what the main thread knows already.
    let mut watch: Option<([i32; 3], Option<OverviewEvent>)> = None;
    let mut settle_at: Option<Instant> = None;
    let mut message = Message::default();
    loop {
        unsafe {
            if watch.is_some() {
                // One look at the pointer for each picture of the screen.
                wait_for_frame();
            } else {
                MsgWaitForMultipleObjects(0, std::ptr::null(), 0, 50, QS_ALLINPUT);
            }
            while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                if message.message == WM_QUIT {
                    drop(stage);
                    drop(view);
                    DestroyWindow(page_window);
                    return Ok(());
                }
                DispatchMessageW(&message);
            }
        }
        for command in commands.try_iter() {
            match command {
                OverviewCommand::Open(scene) if stage.is_none() => {
                    let screen = scene.map.screen;
                    let window = make("Haribol workspaces", WS_EX_NOACTIVATE, 0);
                    if window == 0 {
                        continue;
                    }
                    let opened = Stage { window, map: scene.map, pictures: pictures_of(window, &scene), animation_ms: scene.animation_ms, lift: 0, lifted: None, sprites: None, sprite: (screen, false) };
                    let (from, to) = (opened.map.camera_of(scene.active), opened.map.map_camera());
                    opened.draw(from);
                    unsafe {
                        SetWindowPos(window, HWND_TOPMOST, screen.left, screen.top, screen.width, screen.height, SWP_NOACTIVATE);
                        ShowWindow(window, SW_SHOWNA);
                        // Below the screen is a strip that nobody sees, unless a monitor is there. The page draws the name and the frame of a dragged window there.
                        SetWindowPos(page_window, HWND_TOPMOST, screen.left, screen.top, screen.width, screen.height * 3 / 2, SWP_NOACTIVATE | SWP_SHOWWINDOW);
                    }
                    view.set_bounds(screen.width, screen.height * 3 / 2);
                    view.set_visible(true);
                    take_focus(&opened);
                    // The page places the labels while the map still zooms.
                    post(scene.state);
                    opened.animate(from, to);
                    post(object([("type", "show".into())]).write());
                    stage = Some(opened);
                }
                OverviewCommand::Open(_) => {}
                OverviewCommand::Refresh(scene) => {
                    if let Some(old) = stage.as_mut() {
                        // The new pictures come before the old ones go, so nothing blinks.
                        let new_pictures = pictures_of(old.window, &scene);
                        let old_pictures = std::mem::replace(&mut old.pictures, new_pictures);
                        old.map = scene.map;
                        old.draw(old.map.map_camera());
                        drop(old_pictures);
                        take_focus(old);
                        post(scene.state);
                    }
                }
                OverviewCommand::Post(text) => post(text),
                OverviewCommand::Close(workspace) => {
                    if let Some(open) = stage.take() {
                        post(object([("type", "hide".into())]).write());
                        if link.borrow().is_ready {
                            for text in std::mem::take(&mut link.borrow_mut().waiting) {
                                view.post(&text);
                            }
                        }
                        open.animate(open.map.map_camera(), open.map.camera_of(workspace));
                        unsafe { ShowWindow(page_window, SW_HIDE) };
                        refresh_at = None;
                        watch = None;
                    }
                }
                OverviewCommand::RefreshSoon => refresh_at = Some(Instant::now() + Duration::from_millis(REFRESH_MS)),
                OverviewCommand::Watch { button, quick, sticky } => {
                    // Windows tells the state of the real buttons.
                    let button = if unsafe { GetSystemMetrics(SM_SWAPBUTTON) } != 0 { 3 - button } else { button };
                    watch = stage.is_some().then_some(([button, quick, sticky], None));
                }
                OverviewCommand::Drag(frame) => {
                    let Some(open) = stage.as_mut() else { continue };
                    if frame.is_first {
                        settle_at = None;
                        open.sprites = None;
                        if open.lift == 0 {
                            // It takes the pointer, so it is there only while a drag needs it.
                            open.lift = make("Haribol dragged window", WS_EX_NOACTIVATE | WS_EX_NOREDIRECTIONBITMAP, page_window);
                            let screen = open.map.screen;
                            unsafe { SetWindowPos(open.lift, HWND_TOPMOST, screen.left, screen.top, screen.width, screen.height, SWP_NOACTIVATE | SWP_SHOWWINDOW) };
                        }
                        // Windows draws a new picture above the others, so the dragged window is on top.
                        open.lifted = if frame.sprite.1 { Thumbnail::register(open.lift as WindowId, frame.window).map(|thumbnail| (frame.window, thumbnail, frame.framed)) } else { None };
                        if open.lifted.is_some() {
                            if let Some(picture) = open.pictures.iter().find(|picture| picture.source == frame.window) {
                                picture.thumbnail.hide();
                            }
                        }
                    }
                    open.drag(&frame);
                    post(frame.message);
                }
                OverviewCommand::Sprites { frame, label, offset } => {
                    let Some(open) = stage.as_mut().filter(|open| open.lift != 0) else { continue };
                    let picture = || Thumbnail::register(open.lift as WindowId, page_window as WindowId);
                    open.sprites = picture().zip(picture()).map(|(frame_picture, label_picture)| Sprites { frame: frame_picture, label: label_picture, frame_source: frame, label_source: label, offset });
                    open.place_sprites();
                }
                OverviewCommand::DragEnd { scene, sprite } => {
                    watch = None;
                    let Some(open) = stage.as_mut() else { continue };
                    let state = scene.map(|scene| {
                        // The new pictures come before the old ones go, so nothing blinks. The picture of the dragged window is below the page again, so the page shows the name and the outline above it.
                        let new_pictures = pictures_of(open.window, &scene);
                        let old_pictures = std::mem::replace(&mut open.pictures, new_pictures);
                        open.map = scene.map;
                        open.draw(open.map.map_camera());
                        drop(old_pictures);
                        scene.state
                    });
                    open.lifted = None;
                    // The pictures of the frame and the name stay above until the page has them.
                    match sprite.filter(|_| open.sprites.is_some()) {
                        Some(sprite) => {
                            open.sprite = sprite;
                            open.place_sprites();
                            settle_at = Some(Instant::now() + Duration::from_millis(SETTLE_MS));
                        }
                        None => open.drop_lift(),
                    }
                    post(object([("type", "drag".into()), ("drag", 0.into())]).write());
                    if let Some(state) = state {
                        post(state);
                    }
                }
                OverviewCommand::Settled => {
                    if let Some(open) = stage.as_mut().filter(|_| watch.is_none()) {
                        open.drop_lift();
                        settle_at = None;
                    }
                }
            }
        }
        // The page starts after the window, so early messages wait.
        if link.borrow().is_ready {
            let waiting = std::mem::take(&mut link.borrow_mut().waiting);
            for text in waiting {
                view.post(&text);
            }
        }
        if let (Some(open), Some((codes, seen))) = (stage.as_ref(), watch.as_mut()) {
            let is_down = |code: i32| code != 0 && unsafe { crate::input_api::GetAsyncKeyState(code) } < 0;
            let mut point = crate::window_api::Point::default();
            unsafe { crate::window_api::GetCursorPos(&mut point) };
            let hand = Hand { pointer: (point.x - open.map.screen.left, point.y - open.map.screen.top), quick: is_down(codes[1]), sticky: is_down(codes[2]) };
            let now = OverviewEvent::Hand { hand, is_down: is_down(codes[0]), is_escape: is_down(VK_ESCAPE) };
            // The keys change the mode of a drag, also while the pointer rests.
            if seen.as_ref() != Some(&now) {
                let _ = events.send(InputMessage::Overview(now.clone()));
                let is_over = matches!(now, OverviewEvent::Hand { is_down, is_escape, .. } if !is_down || is_escape);
                *seen = Some(now);
                if is_over {
                    watch = None;
                }
            }
        }
        if settle_at.is_some_and(|at| Instant::now() >= at) {
            settle_at = None;
            if let Some(open) = stage.as_mut().filter(|_| watch.is_none()) {
                open.drop_lift();
            }
        }
        if stage.is_some() && refresh_at.is_some_and(|at| Instant::now() >= at) {
            refresh_at = None;
            let _ = events.send(InputMessage::Overview(OverviewEvent::RefreshNow));
        }
    }
}

/// The workspace in a direction: up 1, right 2, down 4, left 8. Two bits name a corner.
pub fn workspace_in(direction: u32) -> Option<u8> {
    [(1, 1), (3, 2), (2, 3), (6, 4), (4, 5), (12, 6), (8, 7), (9, 8)].into_iter().find(|(bits, _)| *bits == direction).map(|(_, workspace)| workspace)
}

/// For a window: its program is on all workspaces by a list, and the workspace of its window rule or 0.
pub type ProgramRules = Box<dyn Fn(WindowId) -> (bool, u8)>;

/// Reads a boolean setting by plugin and key.
pub type ReadFlag = Box<dyn Fn(&str, &str) -> bool>;

/// The side of the overview in the main thread: it opens and closes the map and does what the page asks.
pub struct OverviewHost {
    window: OverviewWindow,
    pub settings: OverviewSettings,
    insets: HashMap<WindowId, (i32, i32, i32, i32)>,
    /// The windows of the map as the page knows them.
    items: Vec<Item>,
    /// The windows whose icon the page has. The page keeps the icons, so only a new window costs time.
    icons: std::collections::HashSet<WindowId>,
    screen: Rect,
    map: Option<Map>,
    /// The press of a button on the map, until the button goes up.
    drag: Option<MapDrag>,
    /// The sizes that real windows got in this drag: width and height of the whole window.
    sizes: HashMap<WindowId, (i32, i32)>,
    /// The smallest sizes that the programs told in this drag. A program can take 100 ms for its answer.
    minimums: RefCell<HashMap<WindowId, Minimum>>,
    started: Instant,
    /// When Esc stopped a drag. The page tells the same key as `close` a moment before or after.
    escaped_at: Option<Instant>,
    pub is_open: bool,
    /// The overview cannot work, and why.
    problem: Option<String>,
    /// For a window: its program is in the window list `AllWorkspaces`, and the workspace of its window rule or 0.
    pub program_rules: Option<ProgramRules>,
    /// The card "Make a rule" while it is open: `recent`, `pick`, `matches`, `problem`. The program fills it; a close of the map takes it away.
    pub rule: Option<Json>,
    /// The edge and the room of the dock while it stays above the map (`DockInOverview`). The program sets it before the map opens.
    pub dock_room: Option<(Edge, i32)>,
    /// The items of the quick panel, and the function that reads a boolean setting by plugin and key for its switches.
    pub quick: Quick,
    pub is_on: Option<ReadFlag>,
    quick_rect: Option<Rect>,
    /// The items of the quick panel whose icon the page has.
    quick_icons: std::collections::HashSet<usize>,
    /// The search for programs and actions.
    pub search: Option<SearchHost>,
}

/// What a drag asks the desktop.
struct HostDesk<'a> {
    windows: &'a WindowsWorkspaceWindows,
    control: &'a dyn WindowControl,
    insets: &'a HashMap<WindowId, (i32, i32, i32, i32)>,
    minimums: &'a RefCell<HashMap<WindowId, Minimum>>,
    screen: Rect,
}

impl Desk for HostDesk<'_> {
    fn work_area_at(&self, x: i32, y: i32) -> Edges {
        Edges::of(self.windows.work_area_at(x, y).unwrap_or(self.screen))
    }

    fn minimum_of(&self, id: WindowId) -> Minimum {
        *self.minimums.borrow_mut().entry(id).or_insert_with(|| {
            // The program tells the size of the whole window. The visible frame is smaller by the invisible border.
            let (size, inset) = (self.control.min_size(id), self.insets.get(&id).copied().unwrap_or_default());
            Minimum { width: f64::from((size.0 + inset.2).max(80)), height: f64::from((size.1 + inset.3).max(30)) }
        })
    }
}

impl OverviewHost {
    pub fn new(window: OverviewWindow, settings: OverviewSettings) -> OverviewHost {
        let quick = Quick::load(&settings.quick_items);
        OverviewHost { window, settings, insets: HashMap::new(), items: Vec::new(), icons: std::collections::HashSet::new(), screen: Rect { left: 0, top: 0, width: 0, height: 0 }, map: None, drag: None, sizes: HashMap::new(), minimums: RefCell::default(), started: Instant::now(), escaped_at: None, is_open: false, problem: None, program_rules: None, rule: None, dock_room: None, quick, is_on: None, quick_rect: None, quick_icons: std::collections::HashSet::new(), search: None }
    }

    /// The items of the quick panel as the page shows them. None while the panel is off.
    fn quick_page(&self) -> Option<Json> {
        let is_on = |plugin: &str, key: &str| self.is_on.as_ref().is_some_and(|is_on| is_on(plugin, key));
        (self.settings.quick_mode != QuickMode::Off).then(|| self.quick.for_page(&is_on))
    }

    /// The settings changed, here or in the config file. An open map shows them at once, but keeps its gaps until the next refresh.
    pub fn set_settings(&mut self, settings: OverviewSettings, switcher: &Switcher) {
        let quick = Quick::load(&settings.quick_items);
        self.settings = settings;
        if quick.text() == self.quick.text() {
            self.post_state(switcher);
        } else {
            self.quick = quick;
            self.quick_changed(switcher);
        }
    }

    /// The list of the quick panel changed, so the numbers of its items are new: the page gets its state and all icons again.
    pub fn quick_changed(&mut self, switcher: &Switcher) {
        self.icons.clear();
        self.quick_icons.clear();
        self.post_state(switcher);
        if self.is_open {
            self.post_icons();
        }
    }

    fn scene(&mut self, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows) -> Box<OverviewScene> {
        let sides = Sides { dock: self.dock_room, quick: self.quick_page() };
        let scene = read_scene(switcher, windows, &self.settings, &mut self.insets, self.program_rules.as_deref(), self.rule.as_ref(), sides);
        self.quick_rect = scene.quick;
        self.items = scene.items.clone();
        self.screen = scene.map.screen;
        self.map = Some(scene.map);
        Box::new(scene)
    }

    /// The scene from the windows as the map has them now, without a new look at the desktop: a real window needs some time for its new place.
    fn scene_of_items(&self, map: Map, switcher: &Switcher) -> Box<OverviewScene> {
        let looks: Vec<(String, String)> = (1..=8).map(|workspace| {
            let look = switcher.look_of(workspace);
            (look.name, look.color)
        }).collect();
        let state = map.state(&self.items, &looks, switcher.active(), self.settings.page_json(), self.rule.as_ref(), self.quick_rect.zip(self.quick_page())).write();
        Box::new(OverviewScene { map, items: self.items.clone(), state, active: switcher.active(), animation_ms: self.settings.animation_ms, quick: self.quick_rect })
    }

    /// Sends the page its state again without a new look at the desktop, for a change of the rule card. The focus stays where it is.
    pub fn post_state(&self, switcher: &Switcher) {
        if let Some(map) = self.map.filter(|_| self.is_open) {
            self.window.send(OverviewCommand::Post(self.scene_of_items(map, switcher).state));
        }
    }

    /// Gives the real window the new size at once, so its live picture is right. A window that only moves keeps its size, so nothing happens.
    fn resize_window(&mut self, id: WindowId, rect: &Edges, windows: &WindowsWorkspaceWindows) {
        let Some(item) = self.items.iter_mut().find(|item| item.window.id == id) else { return };
        let size_for = |inset: (i32, i32, i32, i32)| (rect.width().round() as i32 - inset.2, rect.height().round() as i32 - inset.3);
        let inset = self.insets.get(&id).copied().unwrap_or_default();
        let mut size = size_for(inset);
        let is_same = match self.sizes.get(&id) {
            Some(old) => *old == size,
            None => (item.window.frame.width - inset.2, item.window.frame.height - inset.3) == size,
        };
        if is_same {
            return;
        }
        if item.window.maximized {
            // A maximized window must become a normal one before it can get another size.
            windows.unmaximize(id);
            item.window.maximized = false;
            if let Some(inset) = read_insets(id as Hwnd) {
                self.insets.insert(id, inset);
                size = size_for(inset);
            }
        }
        self.sizes.insert(id, size);
        windows.resize(id, size.0, size.1);
    }

    /// Puts a real window where its picture is. A maximized window that only changes the workspace stays maximized.
    fn land(&mut self, landing: Landing, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows) {
        let mut frame = None;
        if let Some(rect) = landing.rect {
            self.resize_window(landing.window, &rect, windows);
            let inset = self.insets.get(&landing.window).copied().unwrap_or_default();
            if let Some(item) = self.items.iter_mut().find(|item| item.window.id == landing.window && !item.window.maximized) {
                item.window.frame = rect.rect();
                frame = Some(Rect { left: item.window.frame.left - inset.0, top: item.window.frame.top - inset.1, width: item.window.frame.width - inset.2, height: item.window.frame.height - inset.3 });
            }
        }
        self.sizes.remove(&landing.window);
        switcher.move_window(landing.window, landing.workspace, frame);
        // Dialogs follow their owner.
        if let Some(root) = self.items.iter().find(|item| item.window.id == landing.window).map(|item| item.window.root) {
            for other in self.items.iter_mut().filter(|other| other.window.root == root) {
                other.window.workspace = landing.workspace;
            }
        }
        if landing.raise {
            // The map shows it above the others, so the desktop must too.
            windows.raise(landing.window);
        }
    }

    /// The pointer or a key of the drag changed.
    fn on_hand(&mut self, hand: Hand, is_down: bool, is_escape: bool, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows, control: &dyn WindowControl) -> Result<(), String> {
        let (Some(map), Some(mut drag)) = (self.map, self.drag.take()) else { return Ok(()) };
        if is_down && !is_escape {
            let now = self.started.elapsed().as_millis() as u64;
            let step = drag.on_move(&map, &self.items, hand, self.settings.magnet, now, &HostDesk { windows, control, insets: &self.insets, minimums: &self.minimums, screen: self.screen });
            if let Some(step) = step {
                for (id, rect) in &step.sizes {
                    self.resize_window(*id, rect, windows);
                }
                let dragged = drag.window.and_then(|id| self.items.iter().find(|item| item.window.id == id));
                if let Some(item) = dragged {
                    self.window.send(OverviewCommand::Drag(Box::new(DragFrame { is_first: step.is_first, window: item.window.id, framed: item.framed, pictures: step.pictures, sprite: (step.sprite, !item.window.minimized), message: step.message.write() })));
                }
            }
            self.drag = Some(drag);
            return Ok(());
        }
        if is_escape {
            self.escaped_at = Some(Instant::now());
        }
        let window = drag.window.and_then(|id| self.items.iter().find(|item| item.window.id == id)).map(|item| item.window.clone());
        if !drag.moved {
            // A click. Esc only stops it.
            return match (is_escape, drag.is_resize, window, drag.workspace) {
                (true, ..) => Ok(()),
                (_, true, window, Some(workspace)) => {
                    let menu = object([("type", "menu".into()), ("left", hand.pointer.0.into()), ("top", hand.pointer.1.into()), ("id", window.map_or(0, |window| window.id).into()), ("workspace", workspace.into())]);
                    self.window.send(OverviewCommand::Post(menu.write()));
                    Ok(())
                }
                (_, false, Some(window), _) if window.minimized => self.run_on_window("restore", &window, None, switcher, windows, control),
                (_, false, Some(window), _) => {
                    self.close(switcher, window.workspace, Some(window.id));
                    Ok(())
                }
                (_, false, None, Some(workspace)) => {
                    self.close(switcher, workspace, None);
                    Ok(())
                }
                _ => Ok(()),
            };
        }
        let sizes = self.sizes.clone();
        let landings = drag.landings(&map, &self.items, is_escape, map.workspace_at(hand.pointer.0, hand.pointer.1), &|id| sizes.contains_key(&id));
        for landing in landings {
            self.land(landing, switcher, windows);
        }
        self.sizes.clear();
        // The map shows the dragged window above the others.
        let mut sprite = None;
        if let Some(place) = self.items.iter().position(|item| Some(item.window.id) == drag.window) {
            let mut item = self.items.remove(place);
            item.covered = false;
            sprite = Some((map.on_map(item.window.workspace, &Edges::of(item.window.frame)), !item.window.minimized));
            self.items.push(item);
        }
        self.window.send(OverviewCommand::DragEnd { scene: Some(self.scene_of_items(map, switcher)), sprite });
        Ok(())
    }

    /// Windows on the same monitor share it.
    fn tile(&mut self, workspace: u8, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows) {
        let mut groups: Vec<(Rect, Vec<WindowId>)> = Vec::new();
        for window in self.windows_of(workspace).into_iter().filter(|window| !window.minimized) {
            let area = windows.work_area_at(window.frame.left + window.frame.width / 2, window.frame.top + window.frame.height / 2).unwrap_or(self.screen);
            match groups.iter_mut().find(|group| group.0 == area) {
                Some(group) => group.1.push(window.id),
                None => groups.push((area, vec![window.id])),
            }
        }
        for (area, group) in groups {
            for (window, rect) in group.iter().zip(tile(group.len(), &Edges::of(area))) {
                self.land(Landing { window: *window, workspace, rect: Some(rect), raise: false }, switcher, windows);
            }
        }
        self.window.send(OverviewCommand::RefreshSoon);
    }

    /// Sends the icons of the windows that the page does not have yet. A slow program can take 30 ms for its answer.
    fn post_icons(&mut self) {
        let labelled: Vec<WindowId> = self.items.iter().filter(|item| item.labelled).map(|item| item.window.id).collect();
        // Windows can use the number of a closed window again.
        self.icons.retain(|id| labelled.contains(id));
        for id in labelled {
            if !self.icons.insert(id) {
                continue;
            }
            let address = crate::paint::icon_pixels(crate::dock_window::icon_of(id), ICON_SIZE).and_then(|pixels| haribol_core::png::png_address(ICON_SIZE as u32, ICON_SIZE as u32, &pixels));
            if let Some(address) = address {
                self.window.send(OverviewCommand::Post(object([("type", "icon".into()), ("id", id.into()), ("url", address.into())]).write()));
            }
        }
        // An item of the quick panel has the number -1, -2 and so on (`quickIconId` of the page). Without an icon of its own the page draws a sign.
        if self.quick_rect.is_none() {
            return;
        }
        for place in 0..self.quick.count() {
            if self.quick_icons.contains(&place) {
                continue;
            }
            self.quick_icons.insert(place);
            // The page keeps the icon of a number. An empty address takes away the one of the item that had this number before.
            let address = self.quick.path_of(place, &crate::quick_panel::variable).and_then(|path| crate::quick_panel::icon_address(&path, ICON_SIZE)).unwrap_or_default();
            self.window.send(OverviewCommand::Post(object([("type", "icon".into()), ("id", Json::Number(-(place as f64) - 1.0)), ("url", address.into())]).write()));
        }
    }

    /// Opens the map, or closes it and stays on the active workspace.
    pub fn toggle(&mut self, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows) -> Result<(), String> {
        if let Some(problem) = &self.problem {
            return Err(format!("the overview cannot open: {problem}"));
        }
        if self.is_open {
            let active = switcher.active();
            self.close(switcher, active, None);
        } else {
            switcher.remember_focus();
            if let Some(search) = self.search.as_mut() {
                search.on_open();
            }
            let scene = self.scene(switcher, windows);
            self.window.send(OverviewCommand::Open(scene));
            self.is_open = true;
            self.post_icons();
        }
        Ok(())
    }

    /// Closes the map and goes to a workspace. The windows move behind the map while it zooms.
    pub fn close(&mut self, switcher: &mut Switcher, workspace: u8, focus: Option<WindowId>) {
        if !self.is_open {
            return;
        }
        switcher.switch(workspace, focus);
        self.window.send(OverviewCommand::Close(switcher.active()));
        self.is_open = false;
        self.rule = None;
        self.drag = None;
    }

    /// The main windows of the map with the path of their program, the top window first.
    fn window_paths(&self, windows: &WindowsWorkspaceWindows) -> Vec<(WindowId, String)> {
        let main = self.items.iter().rev().map(|item| &item.window).filter(|window| window.root == window.id && windows.exists(window.id));
        main.map(|window| (window.id, program_path(window.id as Hwnd))).collect()
    }

    /// The page searches for programs and actions.
    pub fn find(&mut self, query: &str, number: f64, windows: &WindowsWorkspaceWindows) {
        let paths = self.window_paths(windows);
        if let Some(search) = self.search.as_mut().filter(|_| self.is_open) {
            self.window.send(OverviewCommand::Post(search.find(query, number, &paths).write()));
        }
    }

    /// The thread of the programs has a new list or an icon.
    pub fn on_programs(&mut self, news: ProgramNews, windows: &WindowsWorkspaceWindows) {
        let Some(search) = self.search.as_mut() else { return };
        match news {
            ProgramNews::List(programs) => {
                if let Some((query, number)) = search.set_programs(programs) {
                    self.find(&query, number, windows);
                }
            }
            ProgramNews::Icon(id, address) => {
                search.has_icon(id);
                self.window.send(OverviewCommand::Post(object([("type", "foundIcon".into()), ("id", id.into()), ("url", address.into())]).write()));
            }
        }
    }

    /// The user chose a program or an action. The map closes first, so a new window comes above the desktop. The answer is what the program must start or run.
    pub fn choose(&mut self, id: u64, is_new: bool, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows) -> Option<Choice> {
        let choice = self.search.as_ref().filter(|_| self.is_open)?.choose(id, is_new, &self.window_paths(windows))?;
        let active = switcher.active();
        if let Choice::Window(id) = choice {
            let workspace = self.items.iter().find(|item| item.window.id == id).map_or(active, |item| item.window.workspace);
            self.close(switcher, workspace, Some(id));
            return None;
        }
        self.close(switcher, active, None);
        Some(choice)
    }

    /// The main windows of a workspace. Dialogs follow their owner.
    fn windows_of(&self, workspace: u8) -> Vec<MapWindow> {
        self.items.iter().rev().filter(|item| item.window.workspace == workspace && item.window.root == item.window.id).map(|item| item.window.clone()).collect()
    }

    fn run_on_window(&mut self, command: &str, window: &MapWindow, value: Option<&Json>, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows, control: &dyn WindowControl) -> Result<(), String> {
        match command {
            "open" => {
                self.close(switcher, window.workspace, Some(window.id));
                return Ok(());
            }
            "move" => {
                if let Some(workspace) = value.and_then(Json::number).filter(|number| (1.0..=8.0).contains(number)) {
                    switcher.move_window(window.id, workspace as u8, None);
                }
            }
            "pin" => control.set_topmost(window.id, !control.is_topmost(window.id))?,
            "everywhere" => switcher.set_everywhere(window.id, !window.everywhere),
            "maximize" if window.maximized => control.restore(window.id)?,
            "maximize" => control.maximize(window.id)?,
            "close" => control.close(window.id)?,
            "minimize" | "restore" if window.minimized => control.restore(window.id)?,
            "minimize" | "restore" => control.minimize(window.id)?,
            "place" => {
                // A part of the work area: four shares from 0 to 1.
                let shares: Vec<f64> = value.and_then(Json::list).map(|list| list.iter().filter_map(Json::number).collect()).unwrap_or_default();
                if let [left, top, right, bottom] = shares[..] {
                    let area = windows.work_area_at(window.frame.left + window.frame.width / 2, window.frame.top + window.frame.height / 2).unwrap_or(self.screen);
                    self.land(Landing { window: window.id, workspace: window.workspace, rect: Some(part(&Edges::of(area), left, top, right, bottom)), raise: false }, switcher, windows);
                }
            }
            // The program handles the commands of the window rules before this function: "everywhereProgram", "workspaceProgram" and the rule card.
            _ => return Ok(()),
        }
        self.window.send(OverviewCommand::RefreshSoon);
        Ok(())
    }

    /// Does what the page asks, or what the overview thread tells.
    pub fn on_event(&mut self, event: OverviewEvent, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows, control: &dyn WindowControl) -> Result<(), String> {
        let text = match event {
            OverviewEvent::Failed(problem) => {
                self.is_open = false;
                self.problem = Some(problem.clone());
                return Err(format!("the overview does not work: {problem}"));
            }
            OverviewEvent::RefreshNow => {
                if self.is_open {
                    // A restored window of another workspace came to the screen.
                    switcher.arrange();
                    let scene = self.scene(switcher, windows);
                    self.window.send(OverviewCommand::Refresh(scene));
                    self.post_icons();
                }
                return Ok(());
            }
            OverviewEvent::Hand { hand, is_down, is_escape } => {
                return if self.is_open { self.on_hand(hand, is_down, is_escape, switcher, windows, control) } else { Ok(()) };
            }
            OverviewEvent::Page(text) => text,
        };
        if !self.is_open {
            return Ok(());
        }
        let message = Json::parse(&text)?;
        let number = |name: &str| message.number_of(name).filter(|number| *number >= 0.0).map(|number| number as u64).unwrap_or(0);
        let workspace = Some(number("workspace")).filter(|workspace| (1..=8).contains(workspace)).map(|workspace| workspace as u8);
        let window = self.items.iter().find(|item| item.window.id == number("id") && number("id") != 0).map(|item| item.window.clone());
        match message.text_of("type") {
            // Esc during a drag only stops the drag.
            "close" if self.drag.is_some() || self.escaped_at.is_some_and(|at| at.elapsed() < Duration::from_millis(ESCAPE_MS)) => {}
            "close" => {
                let active = switcher.active();
                self.close(switcher, active, None);
            }
            // Only one key: a corner needs two keys at the same time, and that is not here yet.
            "direction" => {
                if let Some(workspace) = workspace_in(number("bit") as u32) {
                    self.close(switcher, workspace, None);
                }
            }
            "press" => match (number("button"), window, workspace) {
                (1, Some(window), _) => {
                    let is_shift = unsafe { crate::input_api::GetAsyncKeyState(0x10) } < 0;
                    let action = if is_shift { self.settings.shift_middle.clone() } else { self.settings.middle.clone() };
                    self.run_on_window(&action, &window, None, switcher, windows, control)?;
                }
                // The left button moves a window, the right button resizes it. The page only tells that a button went down: from there the thread of the map reads the pointer. Without a move it is a click: a window or a workspace opens, a minimized window comes back, the right button opens the menu.
                (button @ (0 | 2), window, workspace) if self.drag.is_none() => {
                    let mut point = crate::window_api::Point::default();
                    unsafe { crate::window_api::GetCursorPos(&mut point) };
                    self.minimums.borrow_mut().clear();
                    self.sizes.clear();
                    let mut drag = MapDrag::new((point.x - self.screen.left, point.y - self.screen.top), window.map(|window| window.id), workspace, button == 2);
                    drag.centered = message.get("row").and_then(Json::bool).unwrap_or(false);
                    self.drag = Some(drag);
                    self.window.send(OverviewCommand::Watch { button: if button == 2 { 2 } else { 1 }, quick: code_of_name(&self.settings.quick_key), sticky: code_of_name(&self.settings.sticky_key) });
                }
                _ => {}
            },
            "command" => {
                let (name, value) = (message.text_of("name"), message.get("value"));
                let target = value.and_then(Json::number).filter(|number| (1.0..=8.0).contains(number)).map(|number| number as u8);
                match (name, workspace) {
                    ("look", Some(workspace)) => {
                        switcher.set_look(workspace, value.and_then(Json::text).unwrap_or_default(), message.text_of("color"));
                        let scene = self.scene(switcher, windows);
                        self.window.send(OverviewCommand::Post(scene.state));
                    }
                    ("swap", Some(workspace)) => {
                        if let Some(other) = target {
                            switcher.swap(workspace, other);
                            let scene = self.scene(switcher, windows);
                            self.window.send(OverviewCommand::Refresh(scene));
                        }
                    }
                    ("move-all" | "minimize-all" | "restore-all", Some(workspace)) => {
                        for other in self.windows_of(workspace) {
                            match (name, target) {
                                ("move-all", Some(target)) => switcher.move_window(other.id, target, None),
                                ("minimize-all", _) => control.minimize(other.id)?,
                                ("restore-all", _) if other.minimized => control.restore(other.id)?,
                                _ => {}
                            }
                        }
                        self.window.send(OverviewCommand::RefreshSoon);
                    }
                    ("tile", Some(workspace)) => self.tile(workspace, switcher, windows),
                    _ => {
                        if let Some(window) = window {
                            self.run_on_window(name, &window, value, switcher, windows, control)?;
                        }
                    }
                }
            }
            "sprites" => {
                let rect_of = |name: &str| message.get(name).map(|rect| {
                    let number = |side: &str| rect.number_of(side).unwrap_or(0.0).round() as i32;
                    Rect { left: number("left"), top: number("top"), width: number("width"), height: number("height") }
                });
                let is_dragged = self.drag.as_ref().is_some_and(|drag| drag.moved && drag.window == Some(number("id")));
                if let (true, Some(frame), Some(label)) = (is_dragged, rect_of("frame"), rect_of("label")) {
                    let offset = |name: &str| message.number_of(name).unwrap_or(0.0).round() as i32;
                    self.window.send(OverviewCommand::Sprites { frame, label, offset: (offset("offsetX"), offset("offsetY")) });
                }
            }
            // The page shows the name at its new place.
            "settled" if self.drag.is_none() => self.window.send(OverviewCommand::Settled),
            // "setting" and "settings" need the config file, so the program answers them before this.
            _ => {}
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_settings_come_from_the_config_and_go_to_the_page() {
        assert_eq!(std::mem::size_of::<WindowClass>(), 80);
        let settings = OverviewSettings::read(|section, key| match (section, key) {
            ("Workspaces", "OverviewGap") => Some("24".to_string()),
            ("Workspaces", "WindowButtonPin") => Some("1".to_string()),
            ("Workspaces", "WindowButtonClose") => Some("0".to_string()),
            ("WindowManager", "WindowOnTopBorderColor") => Some("0xaaccff".to_string()),
            ("WinDrag", "OverlayColor") => Some("not a color".to_string()),
            ("WinDrag", "QuickPositionHotkey") => Some("<^".to_string()),
            _ => None,
        });
        assert_eq!((settings.gap, settings.middle.as_str(), settings.animation_ms), (24, "close", 150));
        assert_eq!(settings.buttons, ["pin", "minimize", "maximize"]);
        assert_eq!(settings.magnet, Magnet { screen: 10.0, windows: 20.0, resistance: 50.0 });
        assert_eq!((settings.quick_key.as_str(), state_key(">!"), state_key("+"), state_key("#"), state_key("CapsLock")), ("LCtrl", "RAlt".to_string(), "Shift".to_string(), "LWin".to_string(), "CapsLock".to_string()));
        assert_eq!((code_of_name("LCtrl"), code_of_name("LShift"), code_of_name("no key")), (0xA2, 0xA0, 0));
        assert_eq!((workspace_in(1), workspace_in(3), workspace_in(9), workspace_in(5)), (Some(1), Some(2), Some(8), None));
        let page = settings.page_json();
        let gap = page.get("options").and_then(Json::list).and_then(|options| options.iter().find(|option| option.text_of("key") == "OverviewGap")).and_then(|option| option.number_of("value"));
        assert_eq!(gap, Some(24.0));
        assert_eq!((page.text_of("pinned"), page.text_of("color"), page.get("toolbar"), page.number_of("outline")), ("#AACCFF", "#2080DD", None, Some(1.0)));
    }
}
