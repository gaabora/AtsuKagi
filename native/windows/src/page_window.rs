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
const WS_POPUP: u32 = 0x8000_0000;
const SW_HIDE: i32 = 0;
const HWND_TOPMOST: Hwnd = -1;
const SWP_SHOWWINDOW: u32 = 0x40;
/// A short loss of the focus does not count.
const LEAVE_MS: u32 = 120;
const BLACK_BRUSH: i32 = 4;
const IDC_ARROW: usize = 32512;
const WS_EX_TOPMOST: u32 = 0x8;
const SM_CXSCREEN: i32 = 0;
const SM_CYSCREEN: i32 = 1;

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
}

#[link(name = "gdi32")]
extern "system" {
    fn GetStockObject(object: i32) -> isize;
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
}

enum Command {
    Post(String),
    Show(Rect),
    Hide,
    Focus,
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
    /// The panel lost the focus, and its owner does not know it yet.
    static HAS_LEFT: Cell<bool> = const { Cell::new(false) };
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn fit(hwnd: Hwnd) {
    // The view is not borrowed while it changes its place: that can bring the next message here.
    if let Some(view) = VIEW.with_borrow(Clone::clone) {
        let mut client = NativeRect::default();
        unsafe { GetClientRect(hwnd, &mut client) };
        view.set_bounds(client.right, client.bottom);
    }
}

unsafe extern "system" fn on_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize {
    match message {
        WM_SIZE => {
            fit(hwnd);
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
        let scaled = |value: i32| value * GetDpiForSystem().max(96) as i32 / 96;
        let (style, ex_style) = match look.kind {
            PageKind::Tool => (WS_OVERLAPPEDWINDOW, WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE),
            PageKind::Panel => (WS_POPUP, WS_EX_TOPMOST | WS_EX_TOOLWINDOW),
        };
        let mut outer = NativeRect { left: 0, top: 0, right: scaled(look.size.0), bottom: scaled(look.size.1) };
        AdjustWindowRectEx(&mut outer, style, 0, ex_style);
        let (width, height) = (outer.right - outer.left, outer.bottom - outer.top);
        CreateWindowExW(ex_style, class_name.as_ptr(), wide(look.title).as_ptr(), style, (GetSystemMetrics(SM_CXSCREEN) - width) / 2, (GetSystemMetrics(SM_CYSCREEN) - height) / 2, width, height, 0, 0, 0, std::ptr::null())
    };
    IS_PANEL.set(look.kind == PageKind::Panel);
    let _ = started.send((unsafe { GetCurrentThreadId() }, hwnd));
    if hwnd == 0 {
        return Err(format!("Windows made no window for {}", look.title));
    }
    if look.is_shown {
        unsafe { ShowWindow(hwnd, SW_SHOWNOACTIVATE) };
    }
    let is_ready = Rc::new(Cell::new(false));
    let (ready_inside, tell_inside) = (is_ready.clone(), tell.clone());
    let view = WebView::create(WebViewSetup {
        parent: hwnd,
        loader: places.loader,
        data_folder: places.data_folder,
        project_folder: Some(places.project_folder),
        allows_page: Box::new(is_project_page),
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
    view.navigate(&format!("{PROJECT_ORIGIN}{}", look.page));
    let (mut waiting, mut message, mut is_dropped) = (Vec::new(), Message::default(), false);
    while !IS_CLOSED.get() && !is_dropped {
        unsafe {
            while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                DispatchMessageW(&message);
            }
        }
        loop {
            match commands.try_recv() {
                Ok(Command::Post(text)) => waiting.push(text),
                Ok(Command::Show(place)) => unsafe {
                    SetWindowPos(hwnd, HWND_TOPMOST, place.left, place.top, place.width, place.height, SWP_SHOWWINDOW);
                    SetForegroundWindow(hwnd);
                    view.focus_page();
                },
                Ok(Command::Focus) => unsafe {
                    SetForegroundWindow(hwnd);
                    view.focus_page();
                },
                Ok(Command::Hide) => {
                    unsafe { ShowWindow(hwnd, SW_HIDE) };
                }
                Err(problem) => {
                    is_dropped = problem == mpsc::TryRecvError::Disconnected;
                    break;
                }
            }
        }
        // The page starts after the window, so early messages wait.
        if is_ready.get() {
            for text in waiting.drain(..) {
                view.post(&text);
            }
        }
        if HAS_LEFT.take() {
            tell(PageEvent::Left);
        }
        if !IS_CLOSED.get() && !is_dropped {
            unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, u32::MAX, QS_ALLINPUT) };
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

    pub fn focus(&self) {
        self.send(Command::Focus);
    }
}

impl Drop for PageWindow {
    fn drop(&mut self) {
        self.commands = None;
        self.wake();
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}