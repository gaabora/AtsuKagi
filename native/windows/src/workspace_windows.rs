//! The Windows part of Workspaces: lists, hides, shows and focuses the windows of programs. It follows `plugins/Workspaces/WorkspaceWindows.ahk`.
//! A hidden window keeps its size and goes `AWAY` pixels to the right, outside every monitor. The place is known from the number alone, so a window is never lost, also after a crash.
//! Windows refuses to move the windows of programs that run as administrator, so a helper with administrator rights moves them (`move_as_admin`, `bin/admin_mover.rs`).

#![allow(non_snake_case)]

use crate::api::*;
use crate::window_api::{GetClassNameW, GetCursorPos, GetForegroundWindow, GetWindowPlacement, Placement, Point, SetWindowPos, ShowWindowAsync, WindowFromPoint, SWP_FRAMECHANGED, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SW_RESTORE};
use haribol_core::workspaces::{Monitor, SpaceWindow, WorkspaceWindows};
use haribol_core::{Rect, WindowId};
use std::cell::Cell;
use std::ffi::c_void;
use std::time::{Duration, Instant};

pub const AWAY: i32 = 20_000;
/// NOZORDER, NOACTIVATE, NOOWNERZORDER, NOSENDCHANGING and ASYNCWINDOWPOS: the call never waits for a slow program.
const MOVE_FLAGS: u32 = 0x4614;
const ASYNC: u32 = 0x4000;
const WS_EX_TOOLWINDOW: isize = 0x80;
const WS_EX_APPWINDOW: isize = 0x40000;
const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;
const MONITORINFOF_PRIMARY: u32 = 1;

/// The windows of Windows itself, by class. They are on all workspaces. The same lists are in `includes/WindowLists.ahk`.
const DESKTOP: [&str; 2] = ["Progman", "WorkerW"];
const TASKBAR: [&str; 3] = ["Shell_TrayWnd", "Shell_SecondaryTrayWnd", "TaskListThumbnailWnd"];
const TRAY: [&str; 2] = ["NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland"];
const START_MENU: [&str; 2] = ["DV2ControlHost", "Windows.UI.Core.CoreWindow"];
const WINDOW_SWITCHER: [&str; 4] = ["MultitaskingViewFrame", "XamlExplorerHostIslandWindow", "TaskSwitcherWnd", "ForegroundStaging"];
/// Ghost is the copy of a window that does not answer, which Windows shows.
const SKIPPED: [&str; 2] = ["Button", "Ghost"];

/// MONITORINFOEXW of Windows.
#[repr(C)]
struct MonitorInfo {
    size: u32,
    monitor: NativeRect,
    work: NativeRect,
    flags: u32,
    device: [u16; 32],
}

type MonitorCallback = unsafe extern "system" fn(isize, isize, *mut NativeRect, isize) -> i32;

#[link(name = "user32")]
extern "system" {
    fn GetWindowTextLengthW(hwnd: Hwnd) -> i32;
    fn SetWindowPlacement(hwnd: Hwnd, placement: *const Placement) -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn FindWindowW(class: *const u16, title: *const u16) -> Hwnd;
    fn GetShellWindow() -> Hwnd;
    fn EnumDisplayMonitors(context: isize, clip: *const NativeRect, callback: MonitorCallback, parameter: isize) -> i32;
    fn GetMonitorInfoW(monitor: isize, info: *mut MonitorInfo) -> i32;
    fn MonitorFromWindow(hwnd: Hwnd, flags: u32) -> isize;
}

#[link(name = "shcore")]
extern "system" {
    fn GetDpiForMonitor(monitor: isize, kind: i32, dpi_x: *mut u32, dpi_y: *mut u32) -> i32;
}

/// The work area of the monitor of a window (the nearest one), in pixels of the screen, and the DPI of that monitor (96 when Windows does not tell it).
pub fn monitor_of(window: Hwnd) -> (Rect, u32) {
    unsafe {
        // MONITOR_DEFAULTTONEAREST: a window off all screens still gets a monitor.
        let monitor = MonitorFromWindow(window, 2);
        let mut info: MonitorInfo = std::mem::zeroed();
        info.size = std::mem::size_of::<MonitorInfo>() as u32;
        GetMonitorInfoW(monitor, &mut info);
        let (mut dpi_x, mut dpi_y) = (96, 96);
        // MDT_EFFECTIVE_DPI.
        if GetDpiForMonitor(monitor, 0, &mut dpi_x, &mut dpi_y) != 0 {
            dpi_x = 96;
        }
        (rect_of(&info.work), dpi_x.max(96))
    }
}

#[link(name = "kernel32")]
extern "system" {
    fn OpenProcess(access: u32, inherit: i32, process_id: u32) -> isize;
    fn QueryFullProcessImageNameW(process: isize, flags: u32, name: *mut u16, size: *mut u32) -> i32;
    fn CloseHandle(handle: isize) -> i32;
    fn GetCurrentProcessId() -> u32;
    fn WritePrivateProfileStringW(section: *const u16, key: *const u16, text: *const u16, file: *const u16) -> i32;
    fn GetLocalTime(time: *mut SystemTime);
    fn GetProcessTimes(process: isize, creation: *mut u64, exit: *mut u64, kernel: *mut u64, user: *mut u64) -> i32;
    fn WideCharToMultiByte(code_page: u32, flags: u32, text: *const u16, length: i32, bytes: *mut u8, size: i32, default: *const u8, used_default: *mut i32) -> i32;
    fn MultiByteToWideChar(code_page: u32, flags: u32, bytes: *const u8, size: i32, text: *mut u16, length: i32) -> i32;
}

#[link(name = "ntdll")]
extern "system" {
    fn NtQueryInformationProcess(process: isize, class: i32, information: *mut c_void, length: u32, returned: *mut u32) -> i32;
}

/// The parent number and the creation time of a process, zeros when they are not readable. One handle, no list of all processes.
fn process_info(process_id: u32) -> (u32, u64) {
    unsafe {
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, process_id);
        if process == 0 {
            return (0, 0);
        }
        // PROCESS_BASIC_INFORMATION has six values of pointer size; the last one is the number of the parent.
        let mut basic = [0usize; 6];
        let parent = if NtQueryInformationProcess(process, 0, basic.as_mut_ptr() as *mut c_void, std::mem::size_of_val(&basic) as u32, std::ptr::null_mut()) == 0 { basic[5] as u32 } else { 0 };
        let mut times = [0u64; 4];
        let start = if GetProcessTimes(process, &mut times[0], &mut times[1], &mut times[2], &mut times[3]) != 0 { times[0] } else { 0 };
        CloseHandle(process);
        (parent, start)
    }
}

/// When the process started, 0 when it is not readable.
pub(crate) fn start_time_of(process_id: u32) -> u64 {
    process_info(process_id).1
}

fn class_of(hwnd: Hwnd) -> String {
    let mut text = [0u16; 256];
    let length = unsafe { GetClassNameW(hwnd, text.as_mut_ptr(), text.len() as i32) }.max(0) as usize;
    String::from_utf16_lossy(&text[..length])
}

fn is_class_in(hwnd: Hwnd, lists: &[&[&str]]) -> bool {
    let class = class_of(hwnd);
    lists.iter().any(|list| list.contains(&class.as_str()))
}

/// The file name of the program of the active window in lower case, or an empty text.
pub fn active_program() -> String {
    let hwnd = unsafe { GetForegroundWindow() };
    haribol_core::window_patterns::WindowReader::program(&WindowsReader, hwnd as WindowId).to_lowercase()
}

/// The taskbar, or the window with the icons that do not fit in it.
pub fn is_taskbar_window(id: WindowId) -> bool {
    is_class_in(id as Hwnd, &[&TASKBAR, &TRAY])
}

fn root_of(hwnd: Hwnd) -> Hwnd {
    // The owner question is cheap. Most windows have no owner and are their own root.
    unsafe {
        if GetWindow(hwnd, GW_OWNER) != 0 {
            GetAncestor(hwnd, GA_ROOTOWNER)
        } else {
            hwnd
        }
    }
}

fn is_shell(hwnd: Hwnd) -> bool {
    let lists: [&[&str]; 4] = [&TASKBAR, &TRAY, &START_MENU, &WINDOW_SWITCHER];
    hwnd != 0 && (is_class_in(hwnd, &lists) || is_class_in(root_of(hwnd), &lists))
}

/// The desktop, the taskbar and the other windows of Windows itself.
pub(crate) fn is_desktop_or_shell(hwnd: Hwnd) -> bool {
    is_shell(hwnd) || is_class_in(hwnd, &[&DESKTOP])
}

/// True for a window that can show the border of the active window: not a part of Windows itself, not a menu, and not a tool window such as a palette or the workspace overview.
pub fn can_show_active_border(id: WindowId) -> bool {
    let hwnd = id as Hwnd;
    !is_desktop_or_shell(hwnd) && !is_class_in(hwnd, &[&["#32768"]]) && unsafe { GetWindowLongPtrW(hwnd, GWL_EXSTYLE) } & WS_EX_TOOLWINDOW == 0
}

fn is_launcher(root: Hwnd) -> bool {
    unsafe {
        let owner = GetWindow(root, GW_OWNER);
        owner != 0 && IsWindowVisible(owner) == 0 && GetWindowLongPtrW(root, GWL_EXSTYLE) & WS_EX_APPWINDOW == 0
    }
}

pub(crate) fn process_of(hwnd: Hwnd) -> u32 {
    let mut process_id = 0u32;
    unsafe { GetWindowThreadProcessId(hwnd, &mut process_id) };
    process_id
}

/// The full path of the program of a window. Empty for a closed window and for a program that Windows does not let read.
pub(crate) fn program_path(hwnd: Hwnd) -> String {
    let process_id = process_of(hwnd);
    if process_id == 0 {
        return String::new();
    }
    unsafe {
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, process_id);
        if process == 0 {
            return String::new();
        }
        let mut path = [0u16; 1024];
        let mut length = path.len() as u32;
        let found = QueryFullProcessImageNameW(process, 0, path.as_mut_ptr(), &mut length) != 0;
        CloseHandle(process);
        if found {
            String::from_utf16_lossy(&path[..length as usize])
        } else {
            String::new()
        }
    }
}

/// Reads a window for the window patterns of the lists and rules.
pub struct WindowsReader;

impl haribol_core::window_patterns::WindowReader for WindowsReader {
    fn program(&self, id: WindowId) -> String {
        program_path(id as Hwnd).rsplit(['\\', '/']).next().unwrap_or_default().to_string()
    }

    fn path(&self, id: WindowId) -> String {
        program_path(id as Hwnd)
    }

    fn class_name(&self, id: WindowId) -> String {
        class_of(id as Hwnd)
    }

    /// The conditions of hotkeys ask on the input hook thread, so this must not wait for a thread of Haribol that is busy.
    fn title(&self, id: WindowId) -> String {
        let mut text = [0u16; 512];
        let length = unsafe { InternalGetWindowText(id as Hwnd, text.as_mut_ptr(), text.len() as i32) }.max(0) as usize;
        String::from_utf16_lossy(&text[..length])
    }
}

#[repr(C)]
#[derive(Default)]
struct SystemTime {
    year: u16,
    month: u16,
    day_of_week: u16,
    day: u16,
    hour: u16,
    minute: u16,
    second: u16,
    milliseconds: u16,
}

/// The time of the day of the user, as `14:05:09`.
pub fn local_time_text() -> String {
    let mut time = SystemTime::default();
    unsafe { GetLocalTime(&mut time) };
    format!("{:02}:{:02}:{:02}", time.hour, time.minute, time.second)
}

/// The seconds from 1970-01-01 on the clock of the user.
pub fn local_time() -> i64 {
    let mut time = SystemTime::default();
    unsafe { GetLocalTime(&mut time) };
    haribol_core::cron::time_of((time.year.into(), time.month.into(), time.day.into()), time.hour.into(), time.minute.into(), time.second.into())
}

/// The local date and time for the name of a file, as `2026-12-27 14-05-09`.
pub fn file_time_text() -> String {
    let mut time = SystemTime::default();
    unsafe { GetLocalTime(&mut time) };
    format!("{:04}-{:02}-{:02} {:02}-{:02}-{:02}", time.year, time.month, time.day, time.hour, time.minute, time.second)
}

/// The visible windows of other programs, the front one first, without the desktop. For the rule card.
pub fn open_windows() -> Vec<WindowId> {
    let own_process = unsafe { GetCurrentProcessId() };
    crate::list_windows().into_iter().filter(|id| unsafe { IsWindowVisible(*id as Hwnd) } != 0 && !is_cloaked(*id as Hwnd) && process_of(*id as Hwnd) != own_process && class_of(*id as Hwnd) != "Progman").collect()
}

/// One normal close request (WM_CLOSE), as a window rule of `AutoClose` sends it. The program can ignore it.
pub fn ask_to_close(id: WindowId) {
    unsafe { crate::window_api::PostMessageW(id as Hwnd, 0x0010, 0, 0) };
}

/// The config file is in the code page of Windows, which does not have every letter: Windows would write `?` for them. The same check as `IsSavable` in `includes/WindowLists.ahk`.
pub fn is_savable(text: &str) -> bool {
    let units: Vec<u16> = text.encode_utf16().collect();
    let mut bytes = vec![0u8; units.len() * 4 + 1];
    let mut back = vec![0u16; units.len() * 4 + 1];
    unsafe {
        let size = WideCharToMultiByte(0, 0, units.as_ptr(), units.len() as i32, bytes.as_mut_ptr(), bytes.len() as i32, std::ptr::null(), std::ptr::null_mut());
        let length = MultiByteToWideChar(0, 0, bytes.as_ptr(), size, back.as_mut_ptr(), back.len() as i32);
        back[..length.max(0) as usize] == units[..]
    }
}

/// Reads the config file. A file without a mark at its start is in UTF-8 or in the code page of Windows, which the profile functions of Windows write.
pub fn read_config(config_path: &str) -> std::io::Result<haribol_core::config::Ini> {
    let bytes = std::fs::read(config_path)?;
    let has_mark = bytes.starts_with(&[0xFF, 0xFE]) || bytes.starts_with(&[0xFE, 0xFF]);
    let text = if has_mark || std::str::from_utf8(&bytes).is_ok() {
        haribol_core::config::decode(&bytes)
    } else {
        let mut units = vec![0u16; bytes.len()];
        let length = unsafe { MultiByteToWideChar(0, 0, bytes.as_ptr(), bytes.len() as i32, units.as_mut_ptr(), units.len() as i32) };
        String::from_utf16_lossy(&units[..length.max(0) as usize])
    };
    Ok(haribol_core::config::Ini::parse(&text))
}

/// Writes one value of the config file and leaves the rest of the file as it is, as the AutoHotkey version does. Text that the Windows code page cannot keep is refused.
pub fn write_config_value(config_path: &str, section: &str, name: &str, text: &str) -> Result<(), String> {
    write_change(config_path, &haribol_core::settings_page::Change::new(section, name, Some(text)))
}

/// Writes one line of the config file, or takes it away.
pub fn write_change(config_path: &str, change: &haribol_core::settings_page::Change) -> Result<(), String> {
    let (section, name, text) = (&change.section, &change.key, change.value.as_deref());
    if !is_savable(&format!("{name}{}", text.unwrap_or_default())) {
        return Err(format!("the config file cannot keep all letters of {section}.{name}, so it is not saved: {}", text.unwrap_or_default()));
    }
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    // Windows reads a path without a folder from its own folder, so the path must be whole.
    let path = std::fs::canonicalize(config_path).map_err(|error| format!("cannot find {config_path}: {error}"))?;
    let path = path.to_string_lossy().trim_start_matches(r"\\?\").to_string();
    let value = text.map(wide);
    let done = unsafe { WritePrivateProfileStringW(wide(section).as_ptr(), wide(name).as_ptr(), value.as_ref().map_or(std::ptr::null(), Vec::as_ptr), wide(&path).as_ptr()) };
    if done == 0 {
        return Err(format!("cannot write {section}.{name} to {path}"));
    }
    Ok(())
}

/// Writes one window list into the section `[BLOCKLISTS]` of the config file.
pub fn write_window_list(config_path: &str, name: &str, text: &str) -> Result<(), String> {
    write_config_value(config_path, "BLOCKLISTS", name, text)
}

fn rect_of(rect: &NativeRect) -> Rect {
    Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top }
}

fn is_cloaked(hwnd: Hwnd) -> bool {
    let mut cloaked = 0u32;
    unsafe { DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &mut cloaked as *mut u32 as *mut c_void, 4) == 0 && cloaked != 0 }
}

/// The frame of a minimized window is the frame that it gets back.
fn read(hwnd: Hwnd, root: Hwnd) -> SpaceWindow {
    unsafe {
        let minimized = IsIconic(hwnd) != 0;
        let mut rect = NativeRect::default();
        if minimized {
            let mut placement = Placement { length: std::mem::size_of::<Placement>() as u32, ..Placement::default() };
            GetWindowPlacement(hwnd, &mut placement);
            rect = placement.normal;
        } else {
            GetWindowRect(hwnd, &mut rect);
        }
        let mut frame = rect_of(&rect);
        let away = frame.left > AWAY / 2;
        if away {
            frame.left -= AWAY;
        }
        SpaceWindow { id: hwnd as WindowId, root: root as WindowId, frame, minimized, maximized: IsZoomed(hwnd) != 0, away }
    }
}

fn move_to(hwnd: Hwnd, frame: &Rect, shift: i32, more_flags: u32, wait: bool) {
    let flags = (MOVE_FLAGS | more_flags) & if wait { !ASYNC } else { u32::MAX };
    let is_denied = unsafe { SetWindowPos(hwnd, 0, frame.left + shift, frame.top, frame.width, frame.height, flags) == 0 && GetLastError() == ERROR_ACCESS_DENIED };
    if is_denied {
        move_as_admin(&haribol_core::admin_move::MoveRequest { window: hwnd as usize as u64, left: frame.left + shift, top: frame.top, width: frame.width, height: frame.height, flags }.text());
    }
}

#[link(name = "kernel32")]
extern "system" {
    fn GetLastError() -> u32;
}

const ERROR_ACCESS_DENIED: u32 = 5;
const WM_COPYDATA: u32 = 0x4A;
/// The scheduled tasks that the user makes once with administrator rights. The first starts the helper of this core (`haribol-admin-mover --install`), the second `AdminMover.ahk` of the AutoHotkey version.
const ADMIN_TASKS: [&str; 2] = ["Haribol admin mover (native)", "Haribol admin mover"];
/// The window classes of the two helpers. Both have the title `Haribol admin mover`.
const ADMIN_CLASSES: [&str; 2] = ["HaribolAdminMover", "AutoHotkeyGUI"];
const ADMIN_TITLE: &str = "Haribol admin mover";

/// COPYDATASTRUCT.
#[repr(C)]
struct CopyData {
    kind: usize,
    size: u32,
    data: *const u16,
}

thread_local! {
    /// When the tasks of the helpers were last started.
    static ADMIN_STARTED_AT: std::cell::Cell<Option<std::time::Instant>> = const { std::cell::Cell::new(None) };
}

/// A window of a program that runs as administrator: Windows denies the move, so a helper with administrator rights moves it: `haribol-admin-mover` of this core, or `plugins/Workspaces/AdminMover.ahk` when only that one is installed.
/// A helper takes one message with "hwnd|left|top|width|height|flags" and only calls SetWindowPos with move flags.
/// Without a running helper the tasks start, at most every 30 seconds: a task needs a moment, and it can be missing. That move is lost.
fn move_as_admin(text: &str) {
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let mover = ADMIN_CLASSES.iter().map(|class| unsafe { FindWindowW(wide(class).as_ptr(), wide(ADMIN_TITLE).as_ptr()) }).find(|mover| *mover != 0);
    let Some(mover) = mover else {
        let is_time = ADMIN_STARTED_AT.with(|started| started.get().is_none_or(|at| at.elapsed() > std::time::Duration::from_secs(30)));
        if is_time {
            ADMIN_STARTED_AT.with(|started| started.set(Some(std::time::Instant::now())));
            use std::os::windows::process::CommandExt;
            for task in ADMIN_TASKS {
                // CREATE_NO_WINDOW: no console shows for a moment. A task that does not exist changes nothing.
                let _ = std::process::Command::new("schtasks.exe").args(["/run", "/tn", task]).creation_flags(0x0800_0000).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn();
            }
        }
        return;
    };
    let units: Vec<u16> = text.encode_utf16().collect();
    let data = CopyData { kind: 0, size: (units.len() * 2) as u32, data: units.as_ptr() };
    let mut result = 0usize;
    // SMTO_ABORTIFHUNG, 500 ms: a helper that does not answer never stops Haribol.
    unsafe { crate::window_api::SendMessageTimeoutW(mover, WM_COPYDATA, 0, &data as *const CopyData as isize, 2, 500, &mut result) };
}

/// Tells the helper for windows of programs with administrator rights that Haribol runs: the helper ends one minute after this mutex is gone. Windows closes the mutex when the program ends.
pub fn mark_running() {
    #[link(name = "kernel32")]
    extern "system" {
        fn CreateMutexW(security: *const c_void, is_owned: i32, name: *const u16) -> isize;
    }
    let name: Vec<u16> = "Local\\HaribolCoreRunning".encode_utf16().chain([0]).collect();
    unsafe { CreateMutexW(std::ptr::null(), 0, name.as_ptr()) };
}

/// Reads one window as the list does, also a window that the list leaves out. The self test uses it.
pub fn read_window(id: WindowId) -> SpaceWindow {
    read(id as Hwnd, root_of(id as Hwnd))
}

pub struct WindowsWorkspaceWindows {
    started: Instant,
    last_hotkey: Cell<Option<Instant>>,
}

impl Default for WindowsWorkspaceWindows {
    fn default() -> Self {
        WindowsWorkspaceWindows { started: Instant::now(), last_hotkey: Cell::new(None) }
    }
}

impl WindowsWorkspaceWindows {
    /// Only the size, while the user drags an edge in the overview. The place follows at the end of the drag.
    pub fn resize(&self, id: WindowId, width: i32, height: i32) {
        move_to(id as Hwnd, &Rect { left: 0, top: 0, width, height }, 0, SWP_NOMOVE, false);
    }

    /// A maximized window must become a normal one before it can get another size. It does not become active.
    pub fn unmaximize(&self, id: WindowId) {
        unsafe { crate::paint_api::ShowWindow(id as Hwnd, crate::window_api::SW_SHOWNOACTIVATE) };
    }

    /// The part of a monitor without the taskbar: of the monitor at this point, or of the nearest one.
    pub fn work_area_at(&self, x: i32, y: i32) -> Option<Rect> {
        let away = |monitor: &Monitor| {
            let numbers: Vec<i32> = monitor.bounds.split(',').filter_map(|part| part.trim().parse().ok()).collect();
            match numbers[..] {
                [left, top, right, bottom] => i64::from((left - x).max(x - right + 1).max(0)) + i64::from((top - y).max(y - bottom + 1).max(0)),
                _ => i64::MAX,
            }
        };
        self.monitors().into_iter().min_by_key(away).map(|monitor| monitor.work_area)
    }

    /// The program calls this when a hotkey of Haribol fires.
    pub fn note_hotkey(&self) {
        self.last_hotkey.set(Some(Instant::now()));
    }
}

impl WorkspaceWindows for WindowsWorkspaceWindows {
    fn list(&self) -> Vec<SpaceWindow> {
        let own_process = unsafe { GetCurrentProcessId() };
        let all: [&[&str]; 6] = [&DESKTOP, &TASKBAR, &TRAY, &START_MENU, &WINDOW_SWITCHER, &SKIPPED];
        let mut list = Vec::new();
        for id in crate::list_windows() {
            let hwnd = id as Hwnd;
            if unsafe { IsWindowVisible(hwnd) } == 0 {
                continue;
            }
            let process_id = process_of(hwnd);
            if process_id == 0 || process_id == own_process {
                continue;
            }
            let root = root_of(hwnd);
            // A window without an owner needs a title and no tool style. A dialog always follows its owner.
            if root == hwnd && unsafe { GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW != 0 || GetWindowTextLengthW(hwnd) == 0 } {
                continue;
            }
            if is_launcher(root) || is_class_in(hwnd, &all) || is_shell(root) {
                continue;
            }
            let window = read(hwnd, root);
            if window.frame.width > 0 && window.frame.height > 0 {
                list.push(window);
            }
        }
        list
    }

    fn exists(&self, id: WindowId) -> bool {
        unsafe { IsWindow(id as Hwnd) != 0 }
    }

    fn root_of(&self, id: WindowId) -> WindowId {
        root_of(id as Hwnd) as WindowId
    }

    fn foreground(&self) -> Option<WindowId> {
        let hwnd = unsafe { GetForegroundWindow() };
        (hwnd != 0).then_some(hwnd as WindowId)
    }

    fn hide(&self, window: &SpaceWindow) {
        move_to(window.id as Hwnd, &window.frame, AWAY, 0, false);
    }

    fn show(&self, window: &SpaceWindow, wait: bool) {
        if window.minimized {
            // Only the frame that the window gets back changes. Keep "restore to maximized" (2), add "do not wait" (4). Show command 7: minimized, not active.
            unsafe {
                let mut placement = Placement { length: std::mem::size_of::<Placement>() as u32, ..Placement::default() };
                GetWindowPlacement(window.id as Hwnd, &mut placement);
                placement.flags = placement.flags & 2 | 4;
                placement.show_command = 7;
                placement.normal = NativeRect { left: window.frame.left, top: window.frame.top, right: window.frame.left + window.frame.width, bottom: window.frame.top + window.frame.height };
                SetWindowPlacement(window.id as Hwnd, &placement);
            }
            return;
        }
        let hwnd = window.id as Hwnd;
        // FRAMECHANGED: a Chromium window loses its resize border outside the monitors. A window that does not answer is never waited for.
        move_to(hwnd, &window.frame, 0, SWP_FRAMECHANGED, wait && unsafe { IsHungAppWindow(hwnd) } == 0);
    }

    fn focus(&self, id: Option<WindowId>) {
        unsafe {
            let desktop: Vec<u16> = "Progman".encode_utf16().chain([0]).collect();
            let target = id.map_or_else(|| FindWindowW(desktop.as_ptr(), std::ptr::null()), |id| id as Hwnd);
            if target == 0 {
                return;
            }
            if IsIconic(target) != 0 {
                ShowWindowAsync(target, SW_RESTORE);
            }
            SetForegroundWindow(target);
        }
    }

    fn raise(&self, id: WindowId) {
        unsafe { SetWindowPos(id as Hwnd, 0, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | ASYNC) };
    }

    fn place(&self, id: WindowId, frame: Rect) {
        move_to(id as Hwnd, &frame, 0, 0, false);
    }

    fn is_shell(&self, id: WindowId) -> bool {
        is_shell(id as Hwnd)
    }

    fn is_launcher(&self, root: WindowId) -> bool {
        is_launcher(root as Hwnd)
    }

    fn is_shown(&self, id: WindowId) -> bool {
        let hwnd = id as Hwnd;
        unsafe { IsWindowVisible(hwnd) != 0 && IsIconic(hwnd) == 0 && !is_cloaked(hwnd) }
    }

    fn app_of(&self, id: WindowId) -> String {
        let hwnd = id as Hwnd;
        let process_id = process_of(hwnd);
        if process_id == 0 {
            return String::new();
        }
        // Not the path: an update can put the program into a new folder.
        let path = program_path(hwnd);
        if path.is_empty() {
            return String::new();
        }
        format!("{}|{}", path.rsplit(['\\', '/']).next().unwrap_or_default(), class_of(hwnd))
    }

    fn title_of(&self, id: WindowId) -> String {
        let mut text = [0u16; 512];
        let length = unsafe { GetWindowTextW(id as Hwnd, text.as_mut_ptr(), text.len() as i32) }.max(0) as usize;
        String::from_utf16_lossy(&text[..length]).replace(['\r', '\n'], " ")
    }

    fn process_of(&self, id: WindowId) -> u32 {
        process_of(id as Hwnd)
    }

    fn parents_of(&self, process_id: u32) -> Vec<u32> {
        // The chain ends at the shell (the explorer.exe of the taskbar) and at Haribol itself.
        let stops = unsafe { [process_of(GetShellWindow()), GetCurrentProcessId()] };
        haribol_core::workspaces::ancestors(process_id, process_info, &stops)
    }

    fn monitors(&self) -> Vec<Monitor> {
        unsafe extern "system" fn add(monitor: isize, _context: isize, _rect: *mut NativeRect, list: isize) -> i32 {
            let mut info: MonitorInfo = std::mem::zeroed();
            info.size = std::mem::size_of::<MonitorInfo>() as u32;
            if GetMonitorInfoW(monitor, &mut info) != 0 {
                let length = info.device.iter().position(|unit| *unit == 0).unwrap_or(info.device.len());
                let bounds = format!("{},{},{},{}", info.monitor.left, info.monitor.top, info.monitor.right, info.monitor.bottom);
                (*(list as *mut Vec<Monitor>)).push(Monitor { name: String::from_utf16_lossy(&info.device[..length]), bounds, work_area: rect_of(&info.work), primary: info.flags & MONITORINFOF_PRIMARY != 0 });
            }
            1
        }
        let mut monitors: Vec<Monitor> = Vec::new();
        unsafe { EnumDisplayMonitors(0, std::ptr::null(), add, &mut monitors as *mut Vec<Monitor> as isize) };
        monitors
    }

    fn recent_hotkey(&self) -> bool {
        self.last_hotkey.get().is_some_and(|at| at.elapsed() < Duration::from_secs(1))
    }

    fn is_wanted(&self, id: WindowId) -> bool {
        crate::input::is_wanted(id)
    }

    fn pointer_on_taskbar(&self) -> bool {
        unsafe {
            let mut point = Point::default();
            if GetCursorPos(&mut point) == 0 {
                return false;
            }
            let hwnd = WindowFromPoint(point);
            hwnd != 0 && is_class_in(GetAncestor(hwnd, GA_ROOT), &[&TASKBAR])
        }
    }

    fn now_ms(&self) -> u64 {
        self.started.elapsed().as_millis() as u64
    }
}

/// What a window drag asks the desktop for its magnet.
/// The second value is the code of the key of the quick position, the third one of the key of the sticky resize. 0: no key.
pub struct WindowsDragDesk(pub std::rc::Rc<WindowsWorkspaceWindows>, pub std::cell::Cell<i32>, pub std::cell::Cell<i32>);

impl haribol_core::drag::DragDesk for WindowsDragDesk {
    fn work_area_at(&self, x: i32, y: i32) -> Rect {
        self.0.work_area_at(x, y).unwrap_or(Rect { left: 0, top: 0, width: 0, height: 0 })
    }

    fn neighbors(&self, dragged: WindowId) -> Vec<(WindowId, Rect)> {
        // A window of another workspace is away from the screen and attracts nothing.
        self.0.list().into_iter().filter(|window| window.id != dragged && !window.minimized && !window.away).map(|window| {
            let inset = self.insets_of(window.id);
            (window.id, Rect { left: window.frame.left + inset.0, top: window.frame.top + inset.1, width: window.frame.width + inset.2, height: window.frame.height + inset.3 })
        }).collect()
    }

    fn insets_of(&self, id: WindowId) -> (i32, i32, i32, i32) {
        crate::overview_window::read_insets(id as Hwnd).unwrap_or_default()
    }

    fn place(&self, id: WindowId, visible: Rect) {
        let inset = self.insets_of(id);
        self.0.place(id, Rect { left: visible.left - inset.0, top: visible.top - inset.1, width: visible.width - inset.2, height: visible.height - inset.3 });
    }

    fn is_sticky_held(&self) -> bool {
        self.2.get() != 0 && unsafe { crate::input_api::GetAsyncKeyState(self.2.get()) } < 0
    }

    fn is_quick_held(&self) -> bool {
        self.1.get() != 0 && unsafe { crate::input_api::GetAsyncKeyState(self.1.get()) } < 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_native_structure_has_the_size_of_windows() {
        assert_eq!(std::mem::size_of::<MonitorInfo>(), 104);
    }

    #[test]
    fn a_window_list_goes_into_its_section_and_the_rest_of_the_file_stays() {
        let path = std::env::temp_dir().join(format!("haribol-window-list-{}.ini", std::process::id()));
        std::fs::write(&path, "; a comment\r\n[GENERAL]\r\nDebugLevel=4\r\n\r\n[BLOCKLISTS]\r\nGlobal=class:A\r\nAllWorkspaces=exe:old.exe\r\n\r\n[HOTKEYS]\r\n>!;=RemapKeyTo(NumpadSub)\r\n").unwrap();
        let file = path.to_string_lossy().to_string();
        let results = [write_window_list(&file, "AllWorkspaces", "exe:a.exe, exe:b.exe +title:B"), write_window_list(&file, "OnWorkspace3", "exe:c.exe")];
        let text = std::fs::read_to_string(&path).unwrap();
        std::fs::remove_file(&path).unwrap();
        assert_eq!(results, [Ok(()), Ok(())]);
        assert_eq!(text.replace("\r\n", "\n"), "; a comment\n[GENERAL]\nDebugLevel=4\n\n[BLOCKLISTS]\nGlobal=class:A\nAllWorkspaces=exe:a.exe, exe:b.exe +title:B\nOnWorkspace3=exe:c.exe\n\n[HOTKEYS]\n>!;=RemapKeyTo(NumpadSub)\n");
        assert!(write_window_list(&format!("{file}.missing"), "AllWorkspaces", "").is_err());
        // No old code page has all these letters. Only UTF-8 as the code page of Windows has them.
        assert!(is_savable("") && is_savable("exe:a.exe +title:B") && (!is_savable("title:жé漢") || is_savable("title:😀")));
    }

    #[test]
    fn a_line_goes_away_and_letters_of_the_code_page_come_back() {
        use haribol_core::settings_page::Change;
        let path = std::env::temp_dir().join(format!("haribol-changes-{}.ini", std::process::id()));
        let file = path.to_string_lossy().to_string();
        std::fs::write(&path, "[HOTKEYS]\r\n>!;=RemapKeyTo(NumpadSub)\r\n#Esc=Run(a)\r\n>![=Run(b)\r\n").unwrap();
        let results = [Change::new("HOTKEYS", "#Esc", None), Change::new("HOTKEYS", ">![", None), Change::new("HOTKEYS", ">!;", Some("Run(c)")), Change::new("PLUGIN_DEBUG", "Nothing", None)].map(|change| write_change(&file, &change));
        let ini = read_config(&file).unwrap();
        // A letter that is in the code page but not UTF-8 alone, as an old program writes it.
        std::fs::write(&path, b"[GENERAL]\r\nWelcomeMessage=\xE9\r\n").unwrap();
        let old = read_config(&file).unwrap();
        std::fs::remove_file(&path).unwrap();
        assert_eq!(results, [Ok(()), Ok(()), Ok(()), Ok(())]);
        assert_eq!(ini.section("HOTKEYS"), [(">!;".to_string(), "Run(c)".to_string())]);
        assert_eq!(old.get("GENERAL", "WelcomeMessage").map(|text| text.chars().count()), Some(1));
    }

    #[test]
    fn the_quick_panel_comes_back_from_the_config_file() {
        let path = std::env::temp_dir().join(format!("haribol-quick-items-{}.ini", std::process::id()));
        std::fs::write(&path, "[GENERAL]\r\nDebugLevel=4\r\n\r\n[Workspaces]\r\nDockAutoHide=1\r\nQuickItems=[]\r\n").unwrap();
        let file = path.to_string_lossy().to_string();
        let mut quick = haribol_core::quick::Quick::load(haribol_core::quick::DEFAULT);
        quick.add("folder", r"C:\Program Files; 100%\");
        let results = [write_config_value(&file, "Workspaces", "QuickItems", &quick.text()), write_config_value(&file, "Workspaces", "DockAutoHide", "0")];
        let ini = haribol_core::config::Ini::parse(&haribol_core::config::decode(&std::fs::read(&path).unwrap()));
        std::fs::remove_file(&path).unwrap();
        assert_eq!(results, [Ok(()), Ok(())]);
        assert_eq!(haribol_core::quick::Quick::load(ini.get("Workspaces", "QuickItems").unwrap()), quick);
        assert_eq!((ini.get("Workspaces", "DockAutoHide"), ini.get("GENERAL", "DebugLevel")), (Some("0"), Some("4")));
    }
}
