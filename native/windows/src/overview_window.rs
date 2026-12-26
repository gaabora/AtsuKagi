//! The windows of the workspace overview: a black window with the live pictures of all windows, and above it a transparent window with the page that shows names, frames and menus.
//! They have their own thread, because a web view and its window need a thread that reads messages. The main thread has the switcher: it makes a scene, and it gets each message of the page as JSON text.
//! It follows `plugins/Workspaces/WorkspaceOverview.ahk` and `WorkspaceView.ahk`. Not here yet: drags on the map.

#![allow(non_snake_case)]

use crate::api::*;
use crate::input::InputMessage;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::paint_api::{ShowWindow, SW_HIDE, WS_POPUP};
use crate::thumbnail::{wait_for_frame, Thumbnail};
use crate::web_view::{is_project_page, WebView, WebViewSetup, PROJECT_ORIGIN};
use crate::window_api::{CreateWindowExW, DestroyWindow, GetSystemMetrics, SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW};
use crate::workspace_windows::WindowsWorkspaceWindows;
use haribol_core::json::{object, Json};
use haribol_core::overview::{items, Camera, Item, Map, MapWindow, FRAME, GAP};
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
/// A toolbar of a workspace outside it needs this much room between the rows, in pixels of the page.
const TOOLBAR_ROOM: f64 = 44.0;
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
    pub toolbar: String,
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
}

impl OverviewSettings {
    /// `get` reads one value of the config file by section and key.
    pub fn read(get: impl Fn(&str, &str) -> Option<String>) -> OverviewSettings {
        let text = |section: &str, key: &str, default: &str| get(section, key).map(|value| value.trim().to_string()).filter(|value| !value.is_empty()).unwrap_or_else(|| default.to_string());
        let flag = |key: &str, default: bool| get("Workspaces", key).map_or(default, |value| !matches!(value.trim().to_ascii_lowercase().as_str(), "0" | "false" | ""));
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
            gap: number("OverviewGap", GAP).clamp(0, 200),
            toolbar: text("Workspaces", "OverviewToolbar", "Auto"),
            menu_open: text("Workspaces", "OverviewMenuOpen", "Click"),
            middle: text("Workspaces", "MiddleClickAction", "close"),
            shift_middle: text("Workspaces", "ShiftMiddleClickAction", "pin"),
            quick_key: text("WinDrag", "QuickPositionHotkey", "LCtrl"),
            sticky_key: text("WinDrag", "StickyResizeModifier", "LShift"),
            color: color("WinDrag", "OverlayColor", "2080DD"),
            pinned: color("WindowManager", "WindowOnTopBorderColor", "AACCFF"),
            outline: flag("OutlineActiveWindow", true),
            buttons: WINDOW_BUTTONS.iter().filter(|name| flag(&format!("WindowButton{name}"), matches!(**name, "Minimize" | "Maximize" | "Close"))).map(|name| name.to_lowercase()).collect(),
            animation_ms: number("OverviewAnimationMs", 150).clamp(0, 2000) as u64,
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
            ("options", Vec::new().into()),
            ("toolbar", self.toolbar.as_str().into()),
            ("menuOpen", self.menu_open.as_str().into()),
        ])
    }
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
}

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

/// Reads the windows of all workspaces for the map. `insets` keeps the invisible borders of each window, because a minimized or hidden window does not tell them.
pub fn read_scene(switcher: &mut Switcher, windows: &WindowsWorkspaceWindows, settings: &OverviewSettings, insets: &mut HashMap<WindowId, (i32, i32, i32, i32)>) -> OverviewScene {
    let screen = whole_screen();
    let is_toolbar_outside = settings.toolbar != "Inside";
    let scale = f64::from(unsafe { GetDpiForSystem() }.max(96)) / 96.0;
    let map = Map { screen, gap_x: settings.gap, gap_y: if is_toolbar_outside { settings.gap.max((TOOLBAR_ROOM * scale).round() as i32) } else { settings.gap } };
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
            let (outer, mut inner) = (native_rect(hwnd), NativeRect::default());
            if unsafe { DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &mut inner as *mut NativeRect as *mut c_void, std::mem::size_of::<NativeRect>() as u32) } == 0 {
                insets.insert(window.id, (inner.left - outer.left, inner.top - outer.top, (inner.right - inner.left) - (outer.right - outer.left), (inner.bottom - inner.top) - (outer.bottom - outer.top)));
            }
        }
        let inset = insets.get(&window.id).copied().unwrap_or_default();
        let frame = Rect { left: window.frame.left + inset.0, top: window.frame.top + inset.1, width: window.frame.width + inset.2, height: window.frame.height + inset.3 };
        let middle = (window.frame.left + window.frame.width / 2, window.frame.top + window.frame.height / 2);
        let monitor = monitors.iter().find(|monitor| middle.0 >= monitor.0 && middle.0 < monitor.2 && middle.1 >= monitor.1 && middle.1 < monitor.3);
        let covers_monitor = monitor.is_some_and(|monitor| window.frame.left <= monitor.0 && window.frame.top <= monitor.1 && window.frame.left + window.frame.width >= monitor.2 && window.frame.top + window.frame.height >= monitor.3);
        MapWindow {
            id: window.id,
            root: window.root,
            workspace: placed.workspace,
            frame,
            minimized: window.minimized,
            maximized: window.maximized,
            everywhere: placed.everywhere,
            always: false,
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
    let state = map.state(&items, &looks, switcher.active(), settings.page_json()).write();
    OverviewScene { map, items, state, active: switcher.active(), animation_ms: settings.animation_ms }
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
}

/// What the overview tells the main thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum OverviewEvent {
    /// A message of the page, as JSON text.
    Page(String),
    /// The time of `RefreshSoon` is over.
    RefreshNow,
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
}

impl Stage {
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
        unsafe { DestroyWindow(self.window) };
    }
}

/// The pictures of a scene in a map window: the desktop of each workspace, the windows from the bottom to the top, then the taskbar of each workspace.
fn pictures_of(window: Hwnd, scene: &OverviewScene) -> Vec<Picture> {
    let find = |class: &str| unsafe { FindWindowW(wide(class).as_ptr(), std::ptr::null()) };
    let (desktop, taskbar) = (find("Progman"), find("Shell_TrayWnd"));
    let mut pictures = Vec::new();
    let mut add = |source: Hwnd, workspace: u8, frame: Rect, framed: bool, covered: bool| {
        if let Some(thumbnail) = Thumbnail::register(window as WindowId, source as WindowId) {
            pictures.push(Picture { thumbnail, workspace, frame, framed, covered });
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
    let make = |title: &str, style: u32| unsafe { CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | style, class_name.as_ptr(), wide(title).as_ptr(), WS_POPUP, 0, 0, 640, 480, 0, 0, 0, std::ptr::null()) };
    let page_window = make("Haribol workspace map", WS_EX_NOREDIRECTIONBITMAP);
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
    let mut message = Message::default();
    loop {
        unsafe {
            MsgWaitForMultipleObjects(0, std::ptr::null(), 0, 50, QS_ALLINPUT);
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
                    let window = make("Haribol workspaces", WS_EX_NOACTIVATE);
                    if window == 0 {
                        continue;
                    }
                    let opened = Stage { window, map: scene.map, pictures: pictures_of(window, &scene), animation_ms: scene.animation_ms };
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
                    }
                }
                OverviewCommand::RefreshSoon => refresh_at = Some(Instant::now() + Duration::from_millis(REFRESH_MS)),
            }
        }
        // The page starts after the window, so early messages wait.
        if link.borrow().is_ready {
            let waiting = std::mem::take(&mut link.borrow_mut().waiting);
            for text in waiting {
                view.post(&text);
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

/// The side of the overview in the main thread: it opens and closes the map and does what the page asks.
pub struct OverviewHost {
    window: OverviewWindow,
    settings: OverviewSettings,
    insets: HashMap<WindowId, (i32, i32, i32, i32)>,
    /// The windows of the map as the page knows them.
    items: Vec<Item>,
    /// The windows whose icon the page has. The page keeps the icons, so only a new window costs time.
    icons: std::collections::HashSet<WindowId>,
    screen: Rect,
    pub is_open: bool,
    /// The overview cannot work, and why.
    problem: Option<String>,
}

impl OverviewHost {
    pub fn new(window: OverviewWindow, settings: OverviewSettings) -> OverviewHost {
        OverviewHost { window, settings, insets: HashMap::new(), items: Vec::new(), icons: std::collections::HashSet::new(), screen: Rect { left: 0, top: 0, width: 0, height: 0 }, is_open: false, problem: None }
    }

    fn scene(&mut self, switcher: &mut Switcher, windows: &WindowsWorkspaceWindows) -> Box<OverviewScene> {
        let scene = read_scene(switcher, windows, &self.settings, &mut self.insets);
        self.items = scene.items.clone();
        self.screen = scene.map.screen;
        Box::new(scene)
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
    }

    /// The main windows of a workspace. Dialogs follow their owner.
    fn windows_of(&self, workspace: u8) -> Vec<MapWindow> {
        self.items.iter().rev().filter(|item| item.window.workspace == workspace && item.window.root == item.window.id).map(|item| item.window.clone()).collect()
    }

    fn run_on_window(&mut self, command: &str, window: &MapWindow, value: Option<&Json>, switcher: &mut Switcher, control: &dyn WindowControl) -> Result<(), String> {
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
            // Not here yet: "place" and "everywhereProgram".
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
                // A click: a minimized window comes back, another window or a workspace opens.
                (0, Some(window), _) if window.minimized => self.run_on_window("restore", &window, None, switcher, control)?,
                (0, Some(window), _) => self.close(switcher, window.workspace, Some(window.id)),
                (0, None, Some(workspace)) => self.close(switcher, workspace, None),
                (1, Some(window), _) => {
                    let is_shift = unsafe { crate::input_api::GetAsyncKeyState(0x10) } < 0;
                    let action = if is_shift { self.settings.shift_middle.clone() } else { self.settings.middle.clone() };
                    self.run_on_window(&action, &window, None, switcher, control)?;
                }
                (2, window, Some(workspace)) => {
                    // The right button opens the menu at the pointer.
                    let mut point = crate::window_api::Point::default();
                    unsafe { crate::window_api::GetCursorPos(&mut point) };
                    let menu = object([("type", "menu".into()), ("left", (point.x - self.screen.left).into()), ("top", (point.y - self.screen.top).into()), ("id", window.map_or(0, |window| window.id).into()), ("workspace", workspace.into())]);
                    self.window.send(OverviewCommand::Post(menu.write()));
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
                    // Not here yet: "tile".
                    _ => {
                        if let Some(window) = window {
                            self.run_on_window(name, &window, value, switcher, control)?;
                        }
                    }
                }
            }
            // Not here yet: "setting" and "settings" (the core does not write the config file), "sprites" and "settled" (drags).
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
            _ => None,
        });
        assert_eq!((settings.gap, settings.middle.as_str(), settings.animation_ms), (24, "close", 150));
        assert_eq!(settings.buttons, ["pin", "minimize", "maximize"]);
        assert_eq!((workspace_in(1), workspace_in(3), workspace_in(9), workspace_in(5)), (Some(1), Some(2), Some(8), None));
        let page = settings.page_json();
        assert_eq!((page.text_of("pinned"), page.text_of("color"), page.text_of("toolbar"), page.number_of("outline")), ("#AACCFF", "#2080DD", "Auto", Some(1.0)));
    }
}
