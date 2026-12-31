//! Receives the icons that other programs put into the tray, for the tray island (`island_window.rs`). `core/src/tray_icons.rs` has the rules.
//! `Shell_NotifyIcon` sends a message to the first window with the class of the taskbar. A hidden window of Haribol with the same class stands above the real one, copies what it needs and passes each message on, so the taskbar of Windows works as before. This way is not documented by Microsoft: an update of Windows can break it, so the tray has its own switch.

#![allow(non_snake_case)]

use crate::api::*;
use crate::input_api::{GetCurrentThreadId, GetModuleHandleW, PostThreadMessageW, WM_QUIT};
use crate::paint::icon_pixels;
use crate::paint_api::{RegisterWindowMessageW, WS_POPUP};
use crate::tray_icon::{wide, SM_CXSMICON};
use crate::window_api::*;
use crate::workspace_windows::{process_of, program_path};
use haribol_core::tray_icons::{Notice, Picture, TrayIcon, TrayIcons, NIF_ICON};
use std::cell::RefCell;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;

/// The class of the taskbar.
pub(crate) const TASKBAR: &str = "Shell_TrayWnd";
const WM_ACTIVATEAPP: u32 = 0x001C;
const WM_COPYDATA: u32 = 0x004A;
const WM_COMMAND: u32 = 0x0111;
const WM_USER: u32 = 0x0400;
/// From here the numbers belong to messages with a name. Programs send them to all windows, so the taskbar gets them itself.
const FIRST_NAMED: u32 = 0xC000;
const MSGFLT_ALLOW: u32 = 1;
const HWND_BROADCAST: Hwnd = 0xFFFF;
/// The kind of a message with an icon.
const KIND_ICON: usize = 1;
/// A longer message is not from the tray.
const LONGEST: u32 = 64 * 1024;
/// How long the taskbar of Windows has for an answer.
const ANSWER_MS: u32 = 2000;
/// Explorer puts its taskbar on top again from time to time, so the window looks this often if it is still the first one.
const LOOK_MS: u32 = 500;

#[repr(C)]
struct CopyData {
    kind: usize,
    size: u32,
    data: *const u8,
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
    fn UnregisterClassW(class: *const u16, instance: isize) -> i32;
    fn DefWindowProcW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize;
    fn FindWindowExW(parent: Hwnd, after: Hwnd, class: *const u16, title: *const u16) -> Hwnd;
    fn SendNotifyMessageW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> i32;
    fn ChangeWindowMessageFilterEx(hwnd: Hwnd, message: u32, action: u32, status: *mut std::ffi::c_void) -> i32;
}

struct Shared {
    icons: Mutex<TrayIcons>,
    version: AtomicU64,
    /// The thread that draws the icons.
    reader: u32,
}

struct Host {
    shared: Arc<Shared>,
    /// The taskbar of Windows, or 0.
    taskbar: Hwnd,
}

thread_local! {
    static HOST: RefCell<Option<Host>> = const { RefCell::new(None) };
}

/// The taskbar of Windows: the first window of this class that belongs to Explorer. A plain search can find the window of this module or of a program that does the same.
pub(crate) fn windows_taskbar() -> Hwnd {
    let class = wide(TASKBAR);
    let mut found = 0;
    // More windows than this are not possible; the limit is for a list that changes meanwhile.
    for _ in 0..32 {
        found = unsafe { FindWindowExW(0, found, class.as_ptr(), std::ptr::null()) };
        if found == 0 || (process_of(found) != std::process::id() && program_path(found).to_ascii_lowercase().ends_with("\\explorer.exe")) {
            break;
        }
    }
    found
}

fn window_of(handle: u32) -> Hwnd {
    // Windows keeps the sign of a handle with 32 bits.
    handle as i32 as isize
}

/// Reads a call of a program. None: the message has no icon.
fn read_notice(data: &CopyData) -> Option<bool> {
    if data.kind != KIND_ICON || data.data.is_null() || data.size > LONGEST {
        return None;
    }
    // Windows copied these bytes into this program for the time of the message.
    let notice = Notice::parse(unsafe { std::slice::from_raw_parts(data.data, data.size as usize) })?;
    let picture = (notice.flags & NIF_ICON != 0 && notice.icon != 0).then(|| {
        let side = unsafe { GetSystemMetrics(SM_CXSMICON) }.max(16);
        icon_pixels(window_of(notice.icon), side).map(|pixels| Arc::new(Picture { side, pixels }))
    });
    let path = program_path(window_of(notice.window));
    let program = path.rsplit('\\').next().unwrap_or_default();
    let shared = HOST.with(|host| host.borrow().as_ref().map(|host| host.shared.clone()))?;
    let is_done = shared.icons.lock().ok()?.apply(&notice, picture.flatten(), program);
    shared.tell();
    Some(is_done)
}

impl Shared {
    fn tell(&self) {
        self.version.fetch_add(1, Ordering::Release);
        // An empty message ends the wait of the thread.
        unsafe { PostThreadMessageW(self.reader, 0, 0, 0) };
    }
}

unsafe extern "system" fn on_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize {
    let is_for_taskbar = matches!(message, WM_COPYDATA | WM_ACTIVATEAPP | WM_COMMAND) || (WM_USER..FIRST_NAMED).contains(&message);
    if !is_for_taskbar {
        return DefWindowProcW(hwnd, message, wparam, lparam);
    }
    let is_done = message == WM_COPYDATA && lparam != 0 && read_notice(&*(lparam as *const CopyData)).unwrap_or(false);
    // Another message can come while this one waits for its answer, so nothing is borrowed here.
    let taskbar = HOST.with(|host| host.borrow().as_ref().map_or(0, |host| host.taskbar));
    let mut answer = 0usize;
    if taskbar != 0 {
        SendMessageTimeoutW(taskbar, message, wparam, lparam, SMTO_ABORTIFHUNG, ANSWER_MS, &mut answer);
    }
    if answer == 0 && is_done { 1 } else { answer as isize }
}

/// The icons of the tray while this value lives. Afterwards the programs talk to the taskbar of Windows as before.
pub(crate) struct TrayHost {
    shared: Arc<Shared>,
    thread_id: u32,
    thread: Option<JoinHandle<()>>,
}

impl TrayHost {
    /// `reader`: the thread that draws the icons; a message wakes it after each change. Another class than `TASKBAR` is for the self test: such a window gets only its messages, passes nothing on and asks no program for its icons.
    pub fn start(class: &'static str, reader: u32) -> Result<TrayHost, String> {
        let shared = Arc::new(Shared { icons: Mutex::default(), version: AtomicU64::new(0), reader });
        let (thread_shared, (ready_sender, ready)) = (shared.clone(), mpsc::channel::<Option<u32>>());
        let thread = std::thread::spawn(move || unsafe { run(class, thread_shared, &ready_sender) });
        match ready.recv() {
            Ok(Some(thread_id)) => Ok(TrayHost { shared, thread_id, thread: Some(thread) }),
            _ => Err("Windows made no window for the tray icons".to_string()),
        }
    }

    /// Changes with each change of the icons.
    pub fn version(&self) -> u64 {
        self.shared.version.load(Ordering::Acquire)
    }

    pub fn icons(&self) -> Vec<TrayIcon> {
        self.shared.icons.lock().map(|icons| icons.shown()).unwrap_or_default()
    }
}

impl Drop for TrayHost {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

unsafe fn run(class: &'static str, shared: Arc<Shared>, ready: &mpsc::Sender<Option<u32>>) {
    let (is_real, instance, class) = (class == TASKBAR, GetModuleHandleW(std::ptr::null()), wide(class));
    let description = WindowClass { size: std::mem::size_of::<WindowClass>() as u32, style: 0, procedure: on_message, class_extra: 0, window_extra: 0, instance, icon: 0, cursor: 0, background: 0, menu_name: std::ptr::null(), class_name: class.as_ptr(), small_icon: 0 };
    RegisterClassExW(&description);
    HOST.with(|host| host.replace(Some(Host { shared: shared.clone(), taskbar: if is_real { windows_taskbar() } else { 0 } })));
    let hwnd = CreateWindowExW(WS_EX_TOPMOST as u32 | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, class.as_ptr(), std::ptr::null(), WS_POPUP, 0, 0, 1, 1, 0, 0, instance, std::ptr::null());
    if hwnd == 0 {
        let _ = ready.send(None);
        return;
    }
    // Programs with fewer rights than Haribol have icons too.
    ChangeWindowMessageFilterEx(hwnd, WM_COPYDATA, MSGFLT_ALLOW, std::ptr::null_mut());
    if is_real {
        stay_first(hwnd, &class);
    }
    let _ = ready.send(Some(GetCurrentThreadId()));
    if is_real {
        // The programs hear that there is a new taskbar and send their icons again.
        SendNotifyMessageW(HWND_BROADCAST, RegisterWindowMessageW(wide("TaskbarCreated").as_ptr()), 0, 0);
    }
    let mut message = Message::default();
    let mut looked_at = std::time::Instant::now();
    'life: loop {
        MsgWaitForMultipleObjects(0, std::ptr::null(), 0, LOOK_MS, QS_ALLINPUT);
        while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
            if message.message == WM_QUIT {
                break 'life;
            }
            DispatchMessageW(&message);
        }
        if looked_at.elapsed().as_millis() < u128::from(LOOK_MS) {
            continue;
        }
        looked_at = std::time::Instant::now();
        if is_real {
            stay_first(hwnd, &class);
        }
        let is_changed = shared.icons.lock().is_ok_and(|mut icons| icons.forget_closed(|window| IsWindow(window_of(window)) != 0));
        if is_changed {
            shared.tell();
        }
    }
    DestroyWindow(hwnd);
    UnregisterClassW(class.as_ptr(), instance);
    HOST.with(|host| host.replace(None));
}

/// Finds the taskbar of Windows again, for example after a new start of Explorer, takes its place on the screen, because programs ask for it, and goes above it.
unsafe fn stay_first(hwnd: Hwnd, class: &[u16]) {
    let taskbar = windows_taskbar();
    HOST.with(|host| {
        if let Some(host) = host.borrow_mut().as_mut() {
            host.taskbar = taskbar;
        }
    });
    let (mut place, mut own) = (NativeRect::default(), NativeRect::default());
    if taskbar != 0 && GetWindowRect(taskbar, &mut place) != 0 && GetWindowRect(hwnd, &mut own) != 0 && (place.left, place.top, place.right, place.bottom) != (own.left, own.top, own.right, own.bottom) {
        SetWindowPos(hwnd, 0, place.left, place.top, place.right - place.left, place.bottom - place.top, SWP_NOZORDER | SWP_NOACTIVATE);
    }
    if FindWindowExW(0, 0, class.as_ptr(), std::ptr::null()) != hwnd {
        SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
}

/// The message of `Shell_NotifyIcon` that adds an icon, for tests.
pub(crate) fn test_message(owner: u32, id: u32, callback: u32, icon: u32, tip: &str) -> Vec<u8> {
    let mut bytes = vec![0u8; 8 + 956];
    for (place, value) in [(0, 0x3475_3423u32), (4, 0), (8, 956), (12, owner), (16, id), (20, 7), (24, callback), (28, icon)] {
        bytes[place..place + 4].copy_from_slice(&value.to_le_bytes());
    }
    for (place, unit) in tip.encode_utf16().take(127).enumerate() {
        bytes[32 + place * 2..34 + place * 2].copy_from_slice(&unit.to_le_bytes());
    }
    bytes
}

/// Adds an icon to the window of this class, for the self test.
pub(crate) fn send_test_icon(class: &str, owner: Hwnd, id: u32, callback: u32, tip: &str) -> bool {
    let icon = unsafe { crate::paint_api::LoadIconW(0, crate::paint_api::IDI_APPLICATION) };
    let bytes = test_message(owner as u32, id, callback, icon as u32, tip);
    let data = CopyData { kind: KIND_ICON, size: bytes.len() as u32, data: bytes.as_ptr() };
    let mut answer = 0usize;
    unsafe {
        let host = FindWindowExW(0, 0, wide(class).as_ptr(), std::ptr::null());
        if host != 0 {
            SendMessageTimeoutW(host, WM_COPYDATA, owner as usize, &data as *const CopyData as isize, SMTO_ABORTIFHUNG, ANSWER_MS, &mut answer);
        }
    }
    answer != 0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_native_structures_have_the_sizes_of_windows() {
        assert_eq!((std::mem::size_of::<CopyData>(), std::mem::size_of::<WindowClass>()), (24, 80));
    }
}
