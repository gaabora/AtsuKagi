//! A normal window with one page of the project, for the parts of Haribol that are written in Svelte. The page and the program talk only through JSON messages.
//! Each window has its own thread, because a web view needs a thread that reads its messages. The overview has its own windows in `overview_window.rs`.

use crate::api::*;
use crate::input::InputMessage;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW};
use crate::web_view::{is_project_page, WebView, WebViewSetup, PROJECT_ORIGIN};
use crate::window_api::*;
use haribol_core::json::Json;
use std::cell::{Cell, RefCell};
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::mpsc;
use std::thread::JoinHandle;

const WM_APP: u32 = 0x8000;
const WM_SIZE: u32 = 0x0005;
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
}

#[link(name = "gdi32")]
extern "system" {
    fn GetStockObject(object: i32) -> isize;
}

/// What a page window tells the main thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PageEvent {
    /// The page runs and takes messages.
    Ready,
    /// A message of the page as JSON text.
    Message(String),
    /// The user closed the window.
    Closed,
    /// The window cannot work. The text says why.
    Failed(String),
}

/// Where WebView2 and the pages are.
#[derive(Clone)]
pub struct PagePlaces {
    pub loader: PathBuf,
    pub data_folder: PathBuf,
    pub project_folder: PathBuf,
}

pub struct PageLook {
    /// The name of the window in `InputMessage::Page`.
    pub name: &'static str,
    pub title: &'static str,
    /// The page inside the project folder.
    pub page: &'static str,
    /// The size of the page at 96 DPI.
    pub size: (i32, i32),
    /// The window stays above the others and never takes the focus, so sent keys reach the window that the user works in.
    pub is_tool: bool,
    /// False only in the self test.
    pub is_shown: bool,
}

/// The window. It closes when this value is dropped.
pub struct PageWindow {
    messages: Option<mpsc::Sender<String>>,
    thread_id: u32,
    thread: Option<JoinHandle<()>>,
}

thread_local! {
    static VIEW: RefCell<Option<Rc<WebView>>> = const { RefCell::new(None) };
    static IS_CLOSED: Cell<bool> = const { Cell::new(false) };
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
        // The loop of the thread takes the page away first and then the window.
        WM_CLOSE => {
            IS_CLOSED.set(true);
            0
        }
        _ => DefWindowProcW(hwnd, message, wparam, lparam),
    }
}

/// Runs until the user closes the window (true) or the program drops it (false).
fn run(look: &PageLook, places: PagePlaces, events: &mpsc::Sender<InputMessage>, messages: &mpsc::Receiver<String>) -> Result<bool, String> {
    let class_name = wide("HaribolPage");
    let class = WindowClass { size: std::mem::size_of::<WindowClass>() as u32, style: 0, procedure: on_message, class_extra: 0, window_extra: 0, instance: 0, icon: 0, cursor: unsafe { LoadCursorW(0, IDC_ARROW) }, background: unsafe { GetStockObject(BLACK_BRUSH) }, menu_name: std::ptr::null(), class_name: class_name.as_ptr(), small_icon: 0 };
    let hwnd = unsafe {
        // The second window finds the class registered; that is no error.
        RegisterClassExW(&class);
        let scaled = |value: i32| value * GetDpiForSystem().max(96) as i32 / 96;
        let ex_style = if look.is_tool { WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE } else { 0 };
        let mut outer = NativeRect { left: 0, top: 0, right: scaled(look.size.0), bottom: scaled(look.size.1) };
        AdjustWindowRectEx(&mut outer, WS_OVERLAPPEDWINDOW, 0, ex_style);
        let (width, height) = (outer.right - outer.left, outer.bottom - outer.top);
        CreateWindowExW(ex_style, class_name.as_ptr(), wide(look.title).as_ptr(), WS_OVERLAPPEDWINDOW, (GetSystemMetrics(SM_CXSCREEN) - width) / 2, (GetSystemMetrics(SM_CYSCREEN) - height) / 2, width, height, 0, 0, 0, std::ptr::null())
    };
    if hwnd == 0 {
        return Err(format!("Windows made no window for {}", look.title));
    }
    if look.is_shown {
        unsafe { ShowWindow(hwnd, SW_SHOWNOACTIVATE) };
    }
    let is_ready = Rc::new(Cell::new(false));
    let (ready_inside, events_inside, name) = (is_ready.clone(), events.clone(), look.name);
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
            let _ = events_inside.send(InputMessage::Page(name, if is_start { PageEvent::Ready } else { PageEvent::Message(text) }));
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
            match messages.try_recv() {
                Ok(text) => waiting.push(text),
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
    /// Opens the window. Its page needs about half a second; a message that comes earlier waits.
    pub fn open(look: PageLook, places: PagePlaces, events: mpsc::Sender<InputMessage>) -> PageWindow {
        let (messages, receiver) = mpsc::channel();
        let (id_sender, id) = mpsc::channel();
        let thread = std::thread::spawn(move || {
            let _ = id_sender.send(unsafe { GetCurrentThreadId() });
            let event = match run(&look, places, &events, &receiver) {
                Ok(false) => return,
                Ok(true) => PageEvent::Closed,
                Err(problem) => PageEvent::Failed(problem),
            };
            let _ = events.send(InputMessage::Page(look.name, event));
        });
        PageWindow { messages: Some(messages), thread_id: id.recv().unwrap_or(0), thread: Some(thread) }
    }

    /// Sends a message to the page.
    pub fn post(&self, message: &Json) {
        if let Some(messages) = &self.messages {
            let _ = messages.send(message.write());
            unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
        }
    }
}

impl Drop for PageWindow {
    fn drop(&mut self) {
        self.messages = None;
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}