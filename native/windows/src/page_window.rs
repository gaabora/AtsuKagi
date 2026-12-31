//! A normal window with one page of the project, for the parts of Haribol that are written in Svelte. The page and the program talk only through JSON messages.
//! Each window has its own thread, because a web view needs a thread that reads its messages. The overview has its own windows in `overview_window.rs`.

use crate::api::*;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW};
use crate::web_view::{is_project_page, WebView, WebViewSetup, PROJECT_ORIGIN};
use crate::window_api::*;
use haribol_core::json::Json;
use haribol_core::Rect;
use std::cell::{Cell, RefCell};
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::mpsc;
use std::thread::JoinHandle;

const WM_APP: u32 = 0x8000;
const WM_SIZE: u32 = 0x0005;
const WM_ACTIVATE: u32 = 0x0006;
const WM_TIMER: u32 = 0x0113;
const WM_ERASEBKGND: u32 = 0x0014;
const WM_GETMINMAXINFO: u32 = 0x0024;
const WM_WINDOWPOSCHANGED: u32 = 0x0047;
const WM_NCCALCSIZE: u32 = 0x0083;
const WM_NCHITTEST: u32 = 0x0084;
const WM_DPICHANGED: u32 = 0x02E0;
const HTCLIENT: isize = 1;
const HTTOP: isize = 12;
const SW_MINIMIZE: i32 = 6;
const SW_SHOW: i32 = 5;
const SM_CYSIZEFRAME: i32 = 33;
const SM_CXPADDEDBORDER: i32 = 92;
/// The user pulls the top edge of a window without a title by this strip above its page, at 96 DPI.
const TOP_STRIP: i32 = 4;
/// The least size of the page of a `PageKind::Window`, at 96 DPI, as in the AutoHotkey version.
pub(crate) const LEAST_SIZE: (i32, i32) = (480, 320);
const WS_POPUP: u32 = 0x8000_0000;
const SW_HIDE: i32 = 0;
const HWND_TOPMOST: Hwnd = -1;
const SWP_SHOWWINDOW: u32 = 0x40;
/// A short loss of the focus does not count.
const LEAVE_MS: u32 = 120;
/// The timer for the first "ready" of the page. The timer of the panel focus is 1.
const READY_TIMER: usize = 2;
const READY_MS: u32 = 10_000;
const BLACK_BRUSH: i32 = 4;
const IDC_ARROW: usize = 32512;
const WS_EX_TOPMOST: u32 = 0x8;
const WS_EX_TRANSPARENT: u32 = 0x20;
const WDA_NONE: u32 = 0;
const WDA_EXCLUDEFROMCAPTURE: u32 = 0x11;
const SM_CXSCREEN: i32 = 0;
const SM_CYSCREEN: i32 = 1;

/// MINMAXINFO.
#[repr(C)]
struct MinMaxInfo {
    reserved: Point,
    max_size: Point,
    max_place: Point,
    least_size: Point,
    most_size: Point,
}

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
    fn LoadCursorW(instance: isize, name: usize) -> isize;
    fn AdjustWindowRectEx(rect: *mut NativeRect, style: u32, has_menu: i32, ex_style: u32) -> i32;
    fn GetDpiForSystem() -> u32;
    fn GetClientRect(hwnd: Hwnd, rect: *mut NativeRect) -> i32;
    fn ShowWindow(hwnd: Hwnd, command: i32) -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn SetTimer(hwnd: Hwnd, number: usize, milliseconds: u32, callback: isize) -> usize;
    fn KillTimer(hwnd: Hwnd, number: usize) -> i32;
    fn GetDpiForWindow(hwnd: Hwnd) -> u32;
    fn FillRect(context: isize, rect: *const NativeRect, brush: isize) -> i32;
    fn InvalidateRect(hwnd: Hwnd, rect: *const NativeRect, erase: i32) -> i32;
    fn SetWindowDisplayAffinity(hwnd: Hwnd, affinity: u32) -> i32;
}

#[link(name = "gdi32")]
extern "system" {
    fn GetStockObject(object: i32) -> isize;
    fn CreateSolidBrush(color: u32) -> isize;
    fn DeleteObject(object: isize) -> i32;
}

/// What a page window tells its user, on the thread of the window.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PageEvent {
    /// The page runs and takes messages.
    Ready,
    /// A message of the page as JSON text.
    Message(String),
    /// The user closed the window.
    Closed,
    /// Another window got the focus, or the user wants to close the panel. Only a panel sends it, and it stays open until `hide`.
    Left,
    /// The window cannot work. The text says why.
    Failed(String),
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum PageKind {
    /// The window stays above the others and never takes the focus, so sent keys reach the window that the user works in.
    Tool,
    /// A window without a title above the others that comes and goes with `show` and `hide` and has the focus while it is open.
    Panel,
    /// A normal window of the program with a button in the taskbar. The page draws the title, and `PageLook::app` has the rest.
    App,
    /// A window without a title above the others that never takes the focus, also at `show`: the menu of a hotkey mode. The keys stay with the window of the user.
    Overlay,
    /// An `Overlay` that is only a picture: clicks and the wheel go through it to the window below. The key hints use it.
    Picture,
    /// A normal window with the title of Windows and a button in the taskbar, not above the others: the screenshot editor. It comes with `show`, takes the focus, and the user can change its size.
    Window,
}

/// What a window of the kind `App` needs more.
pub struct AppLook {
    /// The place on the screen at the start.
    pub place: Rect,
    /// Runs in the page before its own scripts. It must send `{type:"ready"}`.
    pub start_script: &'static str,
    /// The last place of the window goes into this file when it closes.
    pub bounds_file: Option<PathBuf>,
}

/// Where WebView2 and the pages are.
#[derive(Clone)]
pub struct PagePlaces {
    pub loader: PathBuf,
    pub data_folder: PathBuf,
    pub project_folder: PathBuf,
}

pub struct PageLook {
    pub title: &'static str,
    /// The page inside the project folder.
    pub page: &'static str,
    /// The size of the page at 96 DPI.
    pub size: (i32, i32),
    pub kind: PageKind,
    /// True when the window shows at the start. A panel waits for `show`.
    pub is_shown: bool,
    pub app: Option<AppLook>,
}

enum Command {
    Post(String),
    Show(Rect),
    Hide,
    Focus,
    Minimize,
    /// The page has unsaved changes, so it asks the user before the window closes.
    Guard(bool),
    /// The color of the window around the page, as 0xBBGGRR.
    Background(u32),
    HideFromCapture(bool),
    DeveloperTools,
    /// For the self test: does WebView2 draw the page now?
    AskVisible(mpsc::Sender<bool>),
    /// The owner dropped the window. A poster can still hold the channel open.
    End,
}

/// Sends messages to the page from another thread. A message to a closed window goes nowhere.
#[derive(Clone)]
pub struct PagePoster {
    commands: mpsc::Sender<Command>,
    thread_id: u32,
}

impl PagePoster {
    pub fn post(&self, message: &Json) {
        let _ = self.commands.send(Command::Post(message.write()));
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
    }
}

/// The window. It closes when this value is dropped.
pub struct PageWindow {
    commands: Option<mpsc::Sender<Command>>,
    thread_id: u32,
    hwnd: Hwnd,
    thread: Option<JoinHandle<()>>,
}

thread_local! {
    static VIEW: RefCell<Option<Rc<WebView>>> = const { RefCell::new(None) };
    static IS_CLOSED: Cell<bool> = const { Cell::new(false) };
    static IS_PANEL: Cell<bool> = const { Cell::new(false) };
    static IS_OVERLAY: Cell<bool> = const { Cell::new(false) };
    static IS_APP: Cell<bool> = const { Cell::new(false) };
    static HAS_LEAST_SIZE: Cell<bool> = const { Cell::new(false) };
    static IS_GUARDED: Cell<bool> = const { Cell::new(false) };
    /// The user wants to close the window, and the page asks first.
    static HAS_CLOSE_WISH: Cell<bool> = const { Cell::new(false) };
    static BACKGROUND: Cell<u32> = const { Cell::new(0) };
    /// The last place of the window while it was neither minimized nor maximized.
    static NORMAL_PLACE: Cell<Option<Rect>> = const { Cell::new(None) };
    /// The panel lost the focus, and its owner does not know it yet.
    static HAS_LEFT: Cell<bool> = const { Cell::new(false) };
    /// The time for the first "ready" of the page is over.
    static IS_READY_LATE: Cell<bool> = const { Cell::new(false) };
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn fit(hwnd: Hwnd) {
    // The view is not borrowed while it changes its place: that can bring the next message here.
    if let Some(view) = VIEW.with_borrow(Clone::clone) {
        let mut client = NativeRect::default();
        unsafe { GetClientRect(hwnd, &mut client) };
        client.top = top_strip(hwnd);
        view.set_area(client);
    }
}

/// WebView2 draws the page only while the window shows. A web view that starts in a hidden window does not draw until it is told, and the window stayed black (the clipboard panel, the menu of a hotkey mode). It also saves work while the window is hidden or minimized.
fn sync_visible(hwnd: Hwnd) {
    if let Some(view) = VIEW.with_borrow(Clone::clone) {
        let is_shown = unsafe { IsWindowVisible(hwnd) != 0 && IsIconic(hwnd) == 0 };
        if view.is_visible() != is_shown {
            view.set_visible(is_shown);
        }
    }
}

fn scaled_for(hwnd: Hwnd, value: i32) -> i32 {
    value * unsafe { GetDpiForWindow(hwnd) }.max(96) as i32 / 96
}

/// The height of the strip above the page. A maximized window has none.
fn top_strip(hwnd: Hwnd) -> i32 {
    if IS_APP.get() && unsafe { IsZoomed(hwnd) } == 0 { scaled_for(hwnd, TOP_STRIP) } else { 0 }
}

/// The messages of a window without the title of Windows. None: Windows handles the message.
unsafe fn on_app_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> Option<isize> {
    match message {
        // The invisible borders at the sides and below stay, so the user can change the size there. Only the title goes away.
        WM_NCCALCSIZE if wparam != 0 => {
            let rect = lparam as *mut NativeRect;
            let top = (*rect).top;
            let result = DefWindowProcW(hwnd, message, wparam, lparam);
            // A maximized window is larger than the screen by its border.
            let border = if IsZoomed(hwnd) != 0 { GetSystemMetrics(SM_CYSIZEFRAME) + GetSystemMetrics(SM_CXPADDEDBORDER) } else { 0 };
            (*rect).top = top + border;
            Some(result)
        }
        WM_NCHITTEST => {
            let hit = DefWindowProcW(hwnd, message, wparam, lparam);
            // The page covers the rest of the window, so this can only be the strip.
            Some(if hit == HTCLIENT { HTTOP } else { hit })
        }
        WM_ERASEBKGND => {
            let mut client = NativeRect::default();
            GetClientRect(hwnd, &mut client);
            let brush = CreateSolidBrush(BACKGROUND.get());
            FillRect(wparam as isize, &client, brush);
            DeleteObject(brush);
            Some(1)
        }
        WM_DPICHANGED => {
            let place = &*(lparam as *const NativeRect);
            SetWindowPos(hwnd, 0, place.left, place.top, place.right - place.left, place.bottom - place.top, SWP_NOZORDER | SWP_NOACTIVATE);
            Some(0)
        }
        WM_WINDOWPOSCHANGED => {
            let mut rect = NativeRect::default();
            if IsIconic(hwnd) == 0 && IsZoomed(hwnd) == 0 && GetWindowRect(hwnd, &mut rect) != 0 {
                NORMAL_PLACE.set(Some(Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top }));
            }
            // Windows makes WM_SIZE of it.
            None
        }
        WM_CLOSE if IS_GUARDED.get() => {
            HAS_CLOSE_WISH.set(true);
            Some(0)
        }
        _ => None,
    }
}

unsafe extern "system" fn on_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize {
    if IS_APP.get() {
        if let Some(answer) = on_app_message(hwnd, message, wparam, lparam) {
            return answer;
        }
    }
    match message {
        WM_SIZE => {
            fit(hwnd);
            sync_visible(hwnd);
            0
        }
        WM_GETMINMAXINFO if HAS_LEAST_SIZE.get() => {
            let mut outer = NativeRect { left: 0, top: 0, right: scaled_for(hwnd, LEAST_SIZE.0), bottom: scaled_for(hwnd, LEAST_SIZE.1) };
            AdjustWindowRectEx(&mut outer, WS_OVERLAPPEDWINDOW, 0, 0);
            (*(lparam as *mut MinMaxInfo)).least_size = Point { x: outer.right - outer.left, y: outer.bottom - outer.top };
            0
        }
        WM_CLOSE if IS_PANEL.get() => {
            HAS_LEFT.set(true);
            0
        }
        // The loop of the thread takes the page away first and then the window.
        WM_CLOSE => {
            IS_CLOSED.set(true);
            0
        }
        WM_ACTIVATE if IS_PANEL.get() && wparam & 0xFFFF == 0 => {
            SetTimer(hwnd, 1, LEAVE_MS, 0);
            0
        }
        WM_TIMER if wparam == READY_TIMER => {
            KillTimer(hwnd, READY_TIMER);
            IS_READY_LATE.set(true);
            0
        }
        WM_TIMER => {
            KillTimer(hwnd, 1);
            HAS_LEFT.set(IsWindowVisible(hwnd) != 0 && GetForegroundWindow() != hwnd);
            0
        }
        _ => DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

/// Runs until the user closes the window (true) or the program drops it (false).
fn run(look: &PageLook, places: PagePlaces, tell: &Rc<dyn Fn(PageEvent)>, started: &mpsc::Sender<(u32, Hwnd)>, commands: &mpsc::Receiver<Command>) -> Result<bool, String> {
    let class_name = wide("HaribolPage");
    let class = WindowClass { size: std::mem::size_of::<WindowClass>() as u32, style: 0, procedure: on_message, class_extra: 0, window_extra: 0, instance: 0, icon: 0, cursor: unsafe { LoadCursorW(0, IDC_ARROW) }, background: unsafe { GetStockObject(BLACK_BRUSH) }, menu_name: std::ptr::null(), class_name: class_name.as_ptr(), small_icon: 0 };
    let hwnd = unsafe {
        // The second window finds the class registered; that is no error.
        RegisterClassExW(&class);
        IS_APP.set(look.kind == PageKind::App);
        HAS_LEAST_SIZE.set(look.kind == PageKind::Window);
        let scaled = |value: i32| value * GetDpiForSystem().max(96) as i32 / 96;
        let (style, ex_style) = match look.kind {
            PageKind::Tool => (WS_OVERLAPPEDWINDOW, WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE),
            PageKind::Panel => (WS_POPUP, WS_EX_TOPMOST | WS_EX_TOOLWINDOW),
            PageKind::App => (WS_OVERLAPPEDWINDOW, 0),
            PageKind::Overlay => (WS_POPUP, WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE),
            PageKind::Picture => (WS_POPUP, WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED as u32 | WS_EX_TRANSPARENT),
            PageKind::Window => (WS_OVERLAPPEDWINDOW, 0),
        };
        let mut outer = NativeRect { left: 0, top: 0, right: scaled(look.size.0), bottom: scaled(look.size.1) };
        AdjustWindowRectEx(&mut outer, style, 0, ex_style);
        let (width, height) = (outer.right - outer.left, outer.bottom - outer.top);
        let middle = Rect { left: (GetSystemMetrics(SM_CXSCREEN) - width) / 2, top: (GetSystemMetrics(SM_CYSCREEN) - height) / 2, width, height };
        let place = look.app.as_ref().map_or(middle, |app| app.place);
        CreateWindowExW(ex_style, class_name.as_ptr(), wide(look.title).as_ptr(), style, place.left, place.top, place.width, place.height, 0, 0, 0, std::ptr::null())
    };
    IS_PANEL.set(look.kind == PageKind::Panel);
    IS_OVERLAY.set(matches!(look.kind, PageKind::Overlay | PageKind::Picture));
    let _ = started.send((unsafe { GetCurrentThreadId() }, hwnd));
    if hwnd == 0 {
        return Err(format!("Windows made no window for {}", look.title));
    }
    if look.kind == PageKind::Picture {
        // Windows shows a layered window only after it knows its opacity.
        unsafe { SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA) };
    }
    if look.kind == PageKind::App {
        // Windows asks for the size of the page again, now without the title.
        unsafe { SetWindowPos(hwnd, 0, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED) };
    }
    if look.is_shown {
        unsafe {
            ShowWindow(hwnd, if look.kind == PageKind::App { SW_SHOW } else { SW_SHOWNOACTIVATE });
            if look.kind == PageKind::App {
                SetForegroundWindow(hwnd);
            }
        }
    }
    let is_ready = Rc::new(Cell::new(false));
    let (ready_inside, tell_inside) = (is_ready.clone(), tell.clone());
    let view = WebView::create(WebViewSetup {
        parent: hwnd,
        loader: places.loader,
        data_folder: places.data_folder,
        project_folder: Some(places.project_folder),
        allows_page: Box::new(is_project_page),
        start_script: look.app.as_ref().map(|app| app.start_script),
        is_app: look.kind == PageKind::App,
        on_message: Box::new(move |text| {
            let is_start = Json::parse(&text).is_ok_and(|message| message.text_of("type") == "ready");
            if is_start {
                ready_inside.set(true);
            }
            tell_inside(if is_start { PageEvent::Ready } else { PageEvent::Message(text) });
        }),
    });
    let view = match view {
        Ok(view) => Rc::new(view),
        Err(problem) => {
            unsafe { DestroyWindow(hwnd) };
            return Err(problem);
        }
    };
    VIEW.set(Some(view.clone()));
    fit(hwnd);
    sync_visible(hwnd);
    view.navigate(&format!("{PROJECT_ORIGIN}{}", look.page));
    unsafe { SetTimer(hwnd, READY_TIMER, READY_MS, 0) };
    let (mut waiting, mut message, mut is_dropped, mut is_reloaded) = (Vec::new(), Message::default(), false, false);
    while !IS_CLOSED.get() && !is_dropped {
        unsafe {
            while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                DispatchMessageW(&message);
            }
        }
        loop {
            match commands.try_recv() {
                Ok(Command::Post(text)) => waiting.push(text),
                Ok(Command::Show(place)) if IS_OVERLAY.get() => unsafe {
                    SetWindowPos(hwnd, HWND_TOPMOST, place.left, place.top, place.width, place.height, SWP_SHOWWINDOW | SWP_NOACTIVATE);
                },
                // The top of the normal windows, not above them for all time.
                Ok(Command::Show(place)) if look.kind == PageKind::Window => unsafe {
                    SetWindowPos(hwnd, 0, place.left, place.top, place.width, place.height, SWP_SHOWWINDOW);
                    SetForegroundWindow(hwnd);
                    view.focus_page();
                },
                Ok(Command::Show(place)) => unsafe {
                    SetWindowPos(hwnd, HWND_TOPMOST, place.left, place.top, place.width, place.height, SWP_SHOWWINDOW);
                    SetForegroundWindow(hwnd);
                    view.focus_page();
                },
                Ok(Command::Minimize) => {
                    unsafe { ShowWindow(hwnd, SW_MINIMIZE) };
                }
                Ok(Command::Guard(is_on)) => IS_GUARDED.set(is_on),
                Ok(Command::Background(color)) => {
                    BACKGROUND.set(color);
                    unsafe { InvalidateRect(hwnd, std::ptr::null(), 1) };
                }
                Ok(Command::HideFromCapture(is_hidden)) => {
                    if unsafe { SetWindowDisplayAffinity(hwnd, if is_hidden { WDA_EXCLUDEFROMCAPTURE } else { WDA_NONE }) } == 0 {
                        haribol_core::log::warning("core", &format!("Windows cannot keep the window \"{}\" out of screenshots and streams. It needs Windows 10 version 2004 or later", look.title));
                    }
                }
                Ok(Command::DeveloperTools) => {
                    view.open_developer_tools();
                }
                Ok(Command::AskVisible(answer)) => {
                    let _ = answer.send(view.is_visible());
                }
                Ok(Command::Focus) => unsafe {
                    if IsIconic(hwnd) != 0 {
                        ShowWindow(hwnd, SW_RESTORE);
                    }
                    SetForegroundWindow(hwnd);
                    view.focus_page();
                },
                Ok(Command::Hide) => {
                    unsafe { ShowWindow(hwnd, SW_HIDE) };
                }
                Ok(Command::End) | Err(mpsc::TryRecvError::Disconnected) => {
                    is_dropped = true;
                    break;
                }
                Err(mpsc::TryRecvError::Empty) => break,
            }
        }
        sync_visible(hwnd);
        // A page that does not say "ready" in time loads once more, so the window does not stay empty. The log tells it.
        if IS_READY_LATE.take() && !is_ready.get() {
            if is_reloaded {
                haribol_core::log::warning("core", &format!("the page {} is still not ready after a second load", look.page));
            } else {
                haribol_core::log::warning("core", &format!("the page {} did not say ready in {} s, so it loads again", look.page, READY_MS / 1000));
                is_reloaded = true;
                view.navigate(&format!("{PROJECT_ORIGIN}{}", look.page));
                unsafe { SetTimer(hwnd, READY_TIMER, READY_MS, 0) };
            }
        }
        // The page starts after the window, so early messages wait.
        if is_ready.get() {
            for text in waiting.drain(..) {
                view.post(&text);
            }
        }
        if HAS_CLOSE_WISH.take() {
            view.post(&haribol_core::settings_window::bridge("requestClose", Vec::new()).write());
        }
        if HAS_LEFT.take() {
            tell(PageEvent::Left);
        }
        if !IS_CLOSED.get() && !is_dropped {
            unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, u32::MAX, QS_ALLINPUT) };
        }
    }
    if let (Some(file), Some(place)) = (look.app.as_ref().and_then(|app| app.bounds_file.as_ref()), NORMAL_PLACE.get()) {
        let text = format!("[SettingsWindow]\r\nBounds={}\r\n", haribol_core::settings_window::bounds_text(place));
        if let Err(problem) = std::fs::write(file, text) {
            haribol_core::log::warning("core", &format!("cannot write {}: {problem}", file.display()));
        }
    }
    VIEW.set(None);
    drop(view);
    unsafe { DestroyWindow(hwnd) };
    Ok(!is_dropped)
}

impl PageWindow {
    /// Opens the window. Its page needs about half a second; a message that comes earlier waits. `tell` runs on the thread of the window.
    pub fn open(look: PageLook, places: PagePlaces, tell: impl Fn(PageEvent) + Send + 'static) -> PageWindow {
        let (commands, receiver) = mpsc::channel();
        let (started_sender, started) = mpsc::channel();
        let thread = std::thread::spawn(move || {
            let tell: Rc<dyn Fn(PageEvent)> = Rc::new(tell);
            match run(&look, places, &tell, &started_sender, &receiver) {
                Ok(false) => {}
                Ok(true) => tell(PageEvent::Closed),
                Err(problem) => tell(PageEvent::Failed(problem)),
            }
        });
        let (thread_id, hwnd) = started.recv().unwrap_or((0, 0));
        PageWindow { commands: Some(commands), thread_id, hwnd, thread: Some(thread) }
    }

    fn send(&self, command: Command) {
        if let Some(commands) = &self.commands {
            let _ = commands.send(command);
            self.wake();
        }
    }

    fn wake(&self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
    }

    pub fn hwnd(&self) -> Hwnd {
        self.hwnd
    }

    /// Sends a message to the page.
    pub fn post(&self, message: &Json) {
        self.send(Command::Post(message.write()));
    }

    /// Shows the window at this place of the screen and gives the focus to its page.
    pub fn show(&self, place: Rect) {
        self.send(Command::Show(place));
    }

    pub fn hide(&self) {
        self.send(Command::Hide);
    }

    /// Hides the window before this returns, so a screenshot that comes next does not have it. True when the window was on the screen.
    pub fn hide_now(&self) -> bool {
        let was_shown = unsafe { IsWindowVisible(self.hwnd) != 0 };
        if was_shown {
            unsafe { ShowWindow(self.hwnd, SW_HIDE) };
        }
        // A `show` that still waits must not bring the window back, and the thread of the window turns the drawing of its page off.
        self.send(Command::Hide);
        was_shown
    }

    pub fn focus(&self) {
        self.send(Command::Focus);
    }

    pub fn minimize(&self) {
        self.send(Command::Minimize);
    }

    /// With the guard on, a wish to close the window goes to the page (`SettingsPageBridge.requestClose`).
    pub fn set_guard(&self, is_on: bool) {
        self.send(Command::Guard(is_on));
    }

    /// The color around the page, as 0xBBGGRR.
    pub fn set_background(&self, color: u32) {
        self.send(Command::Background(color));
    }

    /// Screenshots, recordings and streams do not get the window, but the user sees it.
    pub fn hide_from_capture(&self, is_hidden: bool) {
        self.send(Command::HideFromCapture(is_hidden));
    }

    pub fn open_developer_tools(&self) {
        self.send(Command::DeveloperTools);
    }

    /// True when WebView2 draws the page. None when the window does not answer in time.
    pub fn is_page_visible(&self) -> Option<bool> {
        let (answer, receiver) = mpsc::channel();
        self.send(Command::AskVisible(answer));
        receiver.recv_timeout(std::time::Duration::from_secs(2)).ok()
    }

    /// For an answer that another thread makes. None after the end.
    pub fn poster(&self) -> Option<PagePoster> {
        self.commands.as_ref().map(|commands| PagePoster { commands: commands.clone(), thread_id: self.thread_id })
    }
}

impl Drop for PageWindow {
    fn drop(&mut self) {
        self.send(Command::End);
        self.commands = None;
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}