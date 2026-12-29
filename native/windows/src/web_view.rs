//! A WebView2 control inside a window of Haribol, for the pages that are written in Svelte. The COM calls are written by hand, so the build downloads nothing.
//! It follows `lib/WebViewHost.ahk`: the page talks to Haribol through messages only, it gets no host object, and it may open only the pages that its rule allows. Frames, new windows and downloads are always refused.
//! The numbers of the methods are the places in the interfaces of WebView2, the same as in `lib/WebViewToo-main/Lib/WebView2.ahk`. A web view belongs to the thread that made it, and that thread must read its messages.

#![allow(non_snake_case)]

use crate::api::{DispatchMessageW, Hwnd, Message, NativeRect, PeekMessageW, PM_REMOVE};
use std::cell::{Cell, RefCell};
use std::ffi::c_void;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::{Duration, Instant};

/// The pages of the project folder come from this host name.
pub const PROJECT_HOST: &str = "ahk.localhost";
pub const PROJECT_ORIGIN: &str = "https://ahk.localhost/";
/// The loader of WebView2 inside the project folder.
const LOADER: &str = "lib/WebViewToo-main/Lib/64bit/WebView2Loader.dll";
const START_LIMIT: Duration = Duration::from_secs(20);
const E_NOINTERFACE: i32 = 0x8000_4002_u32 as i32;
const APARTMENT_THREADED: u32 = 2;
/// COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_ALLOW.
const ACCESS_ALLOW: i32 = 1;
/// COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC.
const FOCUS_BY_PROGRAM: i32 = 0;

#[repr(C)]
struct Guid(u32, u16, u16, [u8; 8]);

const CONTROLLER_2: Guid = Guid(0xc979903e, 0xd4ca, 0x4228, [0x92, 0xeb, 0x47, 0xee, 0x3f, 0xa9, 0x6e, 0xab]);
const CORE_3: Guid = Guid(0xa0d6df20, 0x3b92, 0x416d, [0xaa, 0x0c, 0x43, 0x7a, 0x9c, 0x72, 0x78, 0x57]);
const CORE_4: Guid = Guid(0x20d02d59, 0x6df2, 0x42dc, [0xbd, 0x06, 0xf9, 0x8a, 0x69, 0x4b, 0x13, 0x02]);
const SETTINGS_9: Guid = Guid(0x0528a73b, 0xe92d, 0x49f4, [0x92, 0x7a, 0xe5, 0x47, 0xdd, 0xda, 0xa3, 0x7d]);
const SETTINGS_3: Guid = Guid(0xfdb5ab74, 0xaf33, 0x4854, [0x84, 0xf0, 0x0a, 0x63, 0x1d, 0xeb, 0x5e, 0xba]);

#[link(name = "ole32")]
extern "system" {
    fn CoInitializeEx(reserved: *const c_void, model: u32) -> i32;
    fn CoTaskMemFree(memory: *mut c_void);
}

#[link(name = "kernel32")]
extern "system" {
    fn LoadLibraryW(name: *const u16) -> isize;
    fn GetProcAddress(module: isize, name: *const u8) -> *const c_void;
}

type Object = *mut c_void;
type CreateEnvironment = unsafe extern "system" fn(*const u16, *const u16, Object, Object) -> i32;
type Put = unsafe extern "system" fn(Object, i32) -> i32;
type PutText = unsafe extern "system" fn(Object, *const u16) -> i32;
type GetText = unsafe extern "system" fn(Object, *mut *mut u16) -> i32;
type GetObject = unsafe extern "system" fn(Object, *mut Object) -> i32;
type AddHandler = unsafe extern "system" fn(Object, Object, *mut i64) -> i32;

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

/// The method at this place of a COM interface.
unsafe fn method<Function: Copy>(object: Object, place: usize) -> Function {
    let table = *(object as *const *const *const c_void);
    std::mem::transmute_copy(&*table.add(place))
}

unsafe fn add_ref(object: Object) {
    method::<unsafe extern "system" fn(Object) -> u32>(object, 1)(object);
}

unsafe fn release(object: Object) {
    if !object.is_null() {
        method::<unsafe extern "system" fn(Object) -> u32>(object, 2)(object);
    }
}

/// Another interface of the same object. The caller releases it. None for an old WebView2 without it.
unsafe fn query(object: Object, interface: &Guid) -> Option<Object> {
    let mut found: Object = std::ptr::null_mut();
    let result = method::<unsafe extern "system" fn(Object, *const Guid, *mut Object) -> i32>(object, 0)(object, interface, &mut found);
    (result >= 0 && !found.is_null()).then_some(found)
}

/// A text that WebView2 gave. Its memory is given back.
unsafe fn take_text(text: *mut u16) -> String {
    if text.is_null() {
        return String::new();
    }
    let length = (0..).take_while(|place| *text.add(*place) != 0).count();
    let result = String::from_utf16_lossy(std::slice::from_raw_parts(text, length));
    CoTaskMemFree(text as *mut c_void);
    result
}

/// The callback object that WebView2 calls: when a start step is complete (an error number and the result) or for an event (the sender and the arguments).
#[repr(C)]
struct Handler {
    table: *const HandlerTable,
    count: Cell<u32>,
    invoke: Box<dyn Fn(usize, Object) -> i32>,
}

#[repr(C)]
struct HandlerTable {
    query_interface: unsafe extern "system" fn(*mut Handler, *const Guid, *mut Object) -> i32,
    add_ref: unsafe extern "system" fn(*mut Handler) -> u32,
    release: unsafe extern "system" fn(*mut Handler) -> u32,
    invoke: unsafe extern "system" fn(*mut Handler, usize, Object) -> i32,
}

unsafe extern "system" fn handler_query(_handler: *mut Handler, _interface: *const Guid, found: *mut Object) -> i32 {
    if !found.is_null() {
        *found = std::ptr::null_mut();
    }
    E_NOINTERFACE
}

unsafe extern "system" fn handler_add_ref(handler: *mut Handler) -> u32 {
    (*handler).count.set((*handler).count.get() + 1);
    (*handler).count.get()
}

unsafe extern "system" fn handler_release(handler: *mut Handler) -> u32 {
    let count = (*handler).count.get() - 1;
    (*handler).count.set(count);
    if count == 0 {
        drop(Box::from_raw(handler));
    }
    count
}

unsafe extern "system" fn handler_invoke(handler: *mut Handler, first: usize, second: Object) -> i32 {
    ((*handler).invoke)(first, second)
}

static HANDLER_TABLE: HandlerTable = HandlerTable { query_interface: handler_query, add_ref: handler_add_ref, release: handler_release, invoke: handler_invoke };

/// A new callback object with one reference, which the caller releases after it gave the object to WebView2.
fn handler(invoke: impl Fn(usize, Object) -> i32 + 'static) -> *mut Handler {
    Box::into_raw(Box::new(Handler { table: &HANDLER_TABLE, count: Cell::new(1), invoke: Box::new(invoke) }))
}

/// Finds the loader of WebView2: in this folder or in one of the folders above it.
pub fn find_loader(start: &Path) -> Option<PathBuf> {
    start.ancestors().map(|folder| folder.join(LOADER)).find(|path| path.is_file())
}

/// The folder of a file as a plain full path. WebView2 does not take the long form that begins with `\\?\`.
pub fn plain_folder(file: &Path) -> PathBuf {
    let full = file.canonicalize().unwrap_or_else(|_| file.to_path_buf());
    let folder = full.parent().unwrap_or(Path::new(".")).to_string_lossy().into_owned();
    PathBuf::from(folder.strip_prefix(r"\\?\").unwrap_or(&folder))
}

/// True for a page of the project folder.
pub fn is_project_page(uri: &str) -> bool {
    uri.starts_with(PROJECT_ORIGIN)
}

/// What a new web view needs.
pub struct WebViewSetup {
    /// The window that the page fills.
    pub parent: Hwnd,
    pub loader: PathBuf,
    /// WebView2 keeps its browser data here.
    pub data_folder: PathBuf,
    /// The folder that `PROJECT_HOST` shows. None for a page without files.
    pub project_folder: Option<PathBuf>,
    /// True for a page that the window may open. Each other navigation is cancelled.
    pub allows_page: Box<dyn Fn(&str) -> bool>,
    /// Runs in each document before its own scripts.
    pub start_script: Option<&'static str>,
    /// The page of a normal window without a title of Windows: it moves the window with `app-region: drag`, and the zoom and the developer tools work.
    pub is_app: bool,
    /// Gets each message of the page as JSON text.
    pub on_message: Box<dyn Fn(String)>,
}

pub struct WebView {
    controller: Object,
    core: Object,
}

/// Reads the messages of this thread until the value is there or the time is over.
fn wait_for<Value>(slot: &Rc<RefCell<Option<Result<Value, String>>>>) -> Result<Value, String> {
    let deadline = Instant::now() + START_LIMIT;
    loop {
        if let Some(result) = slot.borrow_mut().take() {
            return result;
        }
        if Instant::now() > deadline {
            return Err("WebView2 did not start in time".to_string());
        }
        unsafe {
            let mut message = Message::default();
            while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                DispatchMessageW(&message);
            }
        }
        std::thread::sleep(Duration::from_millis(5));
    }
}

impl WebView {
    /// Starts WebView2 inside the window. This takes about half a second, and the messages of the thread are read in that time.
    pub fn create(setup: WebViewSetup) -> Result<WebView, String> {
        unsafe {
            CoInitializeEx(std::ptr::null(), APARTMENT_THREADED);
            let module = LoadLibraryW(wide(&setup.loader.to_string_lossy()).as_ptr());
            let start = if module == 0 { std::ptr::null() } else { GetProcAddress(module, c"CreateCoreWebView2EnvironmentWithOptions".as_ptr() as *const u8) };
            if start.is_null() {
                return Err(format!("cannot load the WebView2 loader {}", setup.loader.display()));
            }
            let start: CreateEnvironment = std::mem::transmute(start);
            std::fs::create_dir_all(&setup.data_folder).map_err(|error| format!("cannot make {}: {error}", setup.data_folder.display()))?;

            // Step 1: the environment. Step 2: the controller of one control in the window.
            let slot: Rc<RefCell<Option<Result<Object, String>>>> = Rc::default();
            let (controller_slot, parent) = (slot.clone(), setup.parent);
            let on_environment = handler(move |error, environment| {
                if environment.is_null() {
                    *controller_slot.borrow_mut() = Some(Err(format!("WebView2 gave no environment: error {error:#x}. Is the WebView2 runtime installed?")));
                    return 0;
                }
                let controller_slot = controller_slot.clone();
                let on_controller = handler(move |error, controller| {
                    *controller_slot.borrow_mut() = Some(if controller.is_null() {
                        Err(format!("WebView2 gave no control: error {error:#x}"))
                    } else {
                        add_ref(controller);
                        Ok(controller)
                    });
                    0
                });
                let result = method::<unsafe extern "system" fn(Object, Hwnd, Object) -> i32>(environment, 3)(environment, parent, on_controller as Object);
                handler_release(on_controller);
                result
            });
            let result = start(std::ptr::null(), wide(&setup.data_folder.to_string_lossy()).as_ptr(), std::ptr::null_mut(), on_environment as Object);
            handler_release(on_environment);
            if result < 0 {
                return Err(format!("WebView2 did not start: error {result:#x}. Is the WebView2 runtime installed?"));
            }
            let controller = wait_for(&slot)?;
            let mut core: Object = std::ptr::null_mut();
            method::<GetObject>(controller, 25)(controller, &mut core);
            if core.is_null() {
                release(controller);
                return Err("WebView2 gave no page object".to_string());
            }
            let view = WebView { controller, core };
            view.limit(setup);
            Ok(view)
        }
    }

    /// The browser features that a page of Haribol does not need are off, and the page can only send messages.
    unsafe fn limit(&self, setup: WebViewSetup) {
        let core = self.core;
        let mut settings: Object = std::ptr::null_mut();
        method::<GetObject>(core, 3)(core, &mut settings);
        if !settings.is_null() {
            // Script dialogs, the status bar, the developer tools, the context menus, host objects, the zoom.
            for place in [8, 10, 12, 14, 16, 18] {
                method::<Put>(settings, place)(settings, i32::from(setup.is_app && matches!(place, 12 | 18)));
            }
            if let Some(newer) = query(settings, &SETTINGS_3) {
                // The keys of the browser, such as Ctrl+F and F5.
                method::<Put>(newer, 24)(newer, 0);
                release(newer);
            }
            if setup.is_app {
                if let Some(newer) = query(settings, &SETTINGS_9) {
                    method::<Put>(newer, 38)(newer, 1);
                    release(newer);
                }
            }
            release(settings);
        }
        if let Some(script) = setup.start_script {
            method::<unsafe extern "system" fn(Object, *const u16, Object) -> i32>(core, 27)(core, wide(script).as_ptr(), std::ptr::null_mut());
        }
        if let (Some(folder), Some(newer)) = (&setup.project_folder, query(core, &CORE_3)) {
            method::<unsafe extern "system" fn(Object, *const u16, *const u16, i32) -> i32>(newer, 71)(newer, wide(PROJECT_HOST).as_ptr(), wide(&folder.to_string_lossy()).as_ptr(), ACCESS_ALLOW);
            release(newer);
        }
        // The window is transparent where the page is.
        if let Some(newer) = query(self.controller, &CONTROLLER_2) {
            method::<unsafe extern "system" fn(Object, u32) -> i32>(newer, 27)(newer, 0);
            release(newer);
        }
        let mut token = 0i64;
        let add = |place: usize, object: Object, callback: *mut Handler, token: &mut i64| {
            method::<AddHandler>(object, place)(object, callback as Object, token);
            handler_release(callback);
        };
        let allows_page = setup.allows_page;
        let on_navigation = handler(move |_sender, arguments| {
            let mut uri: *mut u16 = std::ptr::null_mut();
            method::<GetText>(arguments, 3)(arguments, &mut uri);
            if !allows_page(&take_text(uri)) {
                method::<Put>(arguments, 8)(arguments, 1);
            }
            0
        });
        add(7, core, on_navigation, &mut token);
        // A frame never loads.
        add(17, core, handler(|_sender, arguments| method::<Put>(arguments, 8)(arguments, 1)), &mut token);
        // A new window is "handled": nothing opens.
        add(44, core, handler(|_sender, arguments| method::<Put>(arguments, 6)(arguments, 1)), &mut token);
        if let Some(newer) = query(core, &CORE_4) {
            let on_download = handler(|_sender, arguments| {
                method::<Put>(arguments, 5)(arguments, 1);
                method::<Put>(arguments, 9)(arguments, 1)
            });
            add(75, newer, on_download, &mut token);
            release(newer);
        }
        let on_message = setup.on_message;
        let on_web_message = handler(move |_sender, arguments| {
            let mut text: *mut u16 = std::ptr::null_mut();
            method::<GetText>(arguments, 4)(arguments, &mut text);
            on_message(take_text(text));
            0
        });
        add(34, core, on_web_message, &mut token);
    }

    pub fn navigate(&self, uri: &str) -> bool {
        unsafe { method::<PutText>(self.core, 5)(self.core, wide(uri).as_ptr()) >= 0 }
    }

    /// Shows this HTML text as the page. Its address is not a project page, so the rule of the window must allow it.
    pub fn navigate_to_text(&self, html: &str) -> bool {
        unsafe { method::<PutText>(self.core, 6)(self.core, wide(html).as_ptr()) >= 0 }
    }

    /// Sends a message to the page. `json` is JSON text.
    pub fn post(&self, json: &str) -> bool {
        unsafe { method::<PutText>(self.core, 32)(self.core, wide(json).as_ptr()) >= 0 }
    }

    pub fn open_developer_tools(&self) -> bool {
        unsafe { method::<unsafe extern "system" fn(Object) -> i32>(self.core, 51)(self.core) >= 0 }
    }

    /// The size of the page inside its window.
    pub fn set_bounds(&self, width: i32, height: i32) -> bool {
        self.set_area(NativeRect { left: 0, top: 0, right: width, bottom: height })
    }

    /// The place of the page inside its window.
    pub fn set_area(&self, bounds: NativeRect) -> bool {
        // On 64 bit Windows a rectangle goes to a function as its address.
        unsafe { method::<unsafe extern "system" fn(Object, *const NativeRect) -> i32>(self.controller, 6)(self.controller, &bounds) >= 0 }
    }

    /// WebView2 draws the page only while this is on. A web view that starts in a hidden window starts with it off.
    pub fn set_visible(&self, visible: bool) -> bool {
        unsafe { method::<Put>(self.controller, 4)(self.controller, i32::from(visible)) >= 0 }
    }

    pub fn is_visible(&self) -> bool {
        let mut visible = 0i32;
        unsafe { method::<unsafe extern "system" fn(Object, *mut i32) -> i32>(self.controller, 3)(self.controller, &mut visible) };
        visible != 0
    }

    /// Keys go to the page. The window itself must be active before this.
    pub fn focus_page(&self) -> bool {
        unsafe { method::<Put>(self.controller, 12)(self.controller, FOCUS_BY_PROGRAM) >= 0 }
    }
}

impl Drop for WebView {
    fn drop(&mut self) {
        unsafe {
            method::<unsafe extern "system" fn(Object) -> i32>(self.controller, 24)(self.controller);
            release(self.core);
            release(self.controller);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_pages_of_the_project_host_are_project_pages() {
        assert!(is_project_page("https://ahk.localhost/plugins/Workspaces/ui/dist/index.html"));
        assert!(!is_project_page("https://ahk.localhost.example.com/") && !is_project_page("http://ahk.localhost/") && !is_project_page("about:blank"));
        assert_eq!(std::mem::size_of::<Guid>(), 16);
    }

    #[test]
    fn a_callback_object_lives_until_its_last_release() {
        let alive = Rc::new(());
        let kept = alive.clone();
        let callback = handler(move |first, _second| {
            let _ = &kept;
            first as i32 + 1
        });
        unsafe {
            assert_eq!(handler_add_ref(callback), 2);
            assert_eq!(((*(*callback).table).invoke)(callback, 41, std::ptr::null_mut()), 42);
            assert_eq!(handler_release(callback), 1);
            assert_eq!(Rc::strong_count(&alive), 2);
            assert_eq!(handler_release(callback), 0);
        }
        assert_eq!(Rc::strong_count(&alive), 1, "the last release frees the object and what it keeps");
    }
}
