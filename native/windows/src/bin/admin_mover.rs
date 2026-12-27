//! Moves windows of programs that run with administrator rights, for Workspaces. Haribol runs without these rights, and Windows does not let it move such windows (UIPI).
//! A scheduled task with the highest rights starts this program; Haribol starts the task. `haribol-admin-mover --install`, run once as administrator, copies the program to `C:\Program Files\Haribol` and makes the task.
//! It takes one message, WM_COPYDATA with the text of `haribol_core::admin_move::MoveRequest`, and only calls SetWindowPos with move flags. It does nothing else.
//! It ends when Haribol has been gone for a minute. It follows `plugins/Workspaces/AdminMover.ahk`.

#![allow(non_snake_case)]
#![windows_subsystem = "windows"]

use haribol_core::admin_move::MoveRequest;
use std::time::{Duration, Instant};

type Hwnd = isize;

/// NOSIZE, NOMOVE, NOZORDER, NOACTIVATE, FRAMECHANGED, NOOWNERZORDER, NOSENDCHANGING, ASYNCWINDOWPOS. Never a change of the stacking order, never the focus.
const MOVE_FLAGS: u32 = 0x4637;
/// NOZORDER and NOACTIVATE are always set.
const ALWAYS_FLAGS: u32 = 0x14;
const WM_COPYDATA: u32 = 0x4A;
const WM_TIMER: u32 = 0x0113;
const MSGFLT_ALLOW: u32 = 1;
const SYNCHRONIZE: u32 = 0x0010_0000;
const CHECK_MS: u32 = 10_000;
const GONE_LIMIT: Duration = Duration::from_secs(60);
const TASK: &str = "Haribol admin mover (native)";
/// Haribol holds a mutex with this name while it runs.
const RUNNING_MUTEX: &str = "Local\\HaribolCoreRunning";

#[repr(C)]
struct CopyData {
    kind: usize,
    size: u32,
    data: *const u16,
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

#[repr(C)]
#[derive(Default)]
struct Message {
    hwnd: Hwnd,
    message: u32,
    wparam: usize,
    lparam: isize,
    time: u32,
    x: i32,
    y: i32,
    private: u32,
}

#[link(name = "user32")]
extern "system" {
    fn RegisterClassExW(class: *const WindowClass) -> u16;
    fn DefWindowProcW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize;
    fn CreateWindowExW(ex_style: u32, class: *const u16, title: *const u16, style: u32, x: i32, y: i32, width: i32, height: i32, parent: Hwnd, menu: isize, instance: isize, parameter: *const std::ffi::c_void) -> Hwnd;
    fn ChangeWindowMessageFilterEx(hwnd: Hwnd, message: u32, action: u32, result: *mut std::ffi::c_void) -> i32;
    fn SetWindowPos(hwnd: Hwnd, after: Hwnd, x: i32, y: i32, width: i32, height: i32, flags: u32) -> i32;
    fn FindWindowW(class: *const u16, title: *const u16) -> Hwnd;
    fn FindWindowExW(parent: Hwnd, after: Hwnd, class: *const u16, title: *const u16) -> Hwnd;
    fn GetWindowTextW(hwnd: Hwnd, text: *mut u16, size: i32) -> i32;
    fn IsWindow(hwnd: Hwnd) -> i32;
    fn SetTimer(hwnd: Hwnd, id: usize, milliseconds: u32, callback: isize) -> usize;
    fn GetMessageW(message: *mut Message, hwnd: Hwnd, first: u32, last: u32) -> i32;
    fn DispatchMessageW(message: *const Message) -> isize;
}

#[link(name = "kernel32")]
extern "system" {
    fn OpenMutexW(access: u32, inherit: i32, name: *const u16) -> isize;
    fn CloseHandle(handle: isize) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

unsafe extern "system" fn on_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize {
    if message != WM_COPYDATA || lparam == 0 {
        return DefWindowProcW(hwnd, message, wparam, lparam);
    }
    let data = &*(lparam as *const CopyData);
    // A request is short. A longer text is not from Haribol.
    if data.data.is_null() || data.size == 0 || data.size > 400 || data.size & 1 != 0 {
        return 0;
    }
    let text = String::from_utf16_lossy(std::slice::from_raw_parts(data.data, data.size as usize / 2));
    let Some(request) = MoveRequest::parse(&text) else { return 0 };
    let window = request.window as Hwnd;
    if IsWindow(window) == 0 {
        return 0;
    }
    SetWindowPos(window, 0, request.left, request.top, request.width, request.height, request.flags & MOVE_FLAGS | ALWAYS_FLAGS) as isize
}

/// True while the Rust core or the AutoHotkey version of Haribol runs.
fn is_haribol_running() -> bool {
    unsafe {
        let mutex = OpenMutexW(SYNCHRONIZE, 0, wide(RUNNING_MUTEX).as_ptr());
        if mutex != 0 {
            CloseHandle(mutex);
            return true;
        }
        // The main window of an AutoHotkey script has the path of the script in its title.
        let class = wide("AutoHotkey");
        let mut window = FindWindowExW(0, 0, class.as_ptr(), std::ptr::null());
        while window != 0 {
            let mut title = [0u16; 600];
            let length = GetWindowTextW(window, title.as_mut_ptr(), title.len() as i32).max(0) as usize;
            if String::from_utf16_lossy(&title[..length]).contains("\\Haribol!.ahk") {
                return true;
            }
            window = FindWindowExW(0, window, class.as_ptr(), std::ptr::null());
        }
        false
    }
}

/// The scheduled task as XML, because the options of schtasks.exe cannot turn off its rules for a battery and its time limit, and read a date in the format of the user.
/// It has no trigger: Haribol starts it when it needs the helper. InteractiveToken: only while the user is signed in, so the helper is on the desktop of the user.
fn task_xml(user: &str, program: &str) -> String {
    let safe = |text: &str| text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
    format!(
        "<?xml version=\"1.0\" encoding=\"UTF-16\"?>\r\n<Task version=\"1.2\" xmlns=\"http://schemas.microsoft.com/windows/2004/02/mit/task\">\r\n\
        <Triggers />\r\n\
        <Principals><Principal id=\"Author\"><UserId>{}</UserId><LogonType>InteractiveToken</LogonType><RunLevel>HighestAvailable</RunLevel></Principal></Principals>\r\n\
        <Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><AllowStartOnDemand>true</AllowStartOnDemand><Enabled>true</Enabled><ExecutionTimeLimit>PT0S</ExecutionTimeLimit></Settings>\r\n\
        <Actions Context=\"Author\"><Exec><Command>{}</Command></Exec></Actions>\r\n</Task>\r\n",
        safe(user),
        safe(program)
    )
}

/// Copies this program to the program folder and makes the scheduled task with the highest rights. It needs administrator rights.
fn install() -> Result<String, String> {
    use std::os::windows::process::CommandExt;
    let source = std::env::current_exe().map_err(|error| format!("cannot find this program: {error}"))?;
    let folder = std::path::PathBuf::from(std::env::var("ProgramFiles").unwrap_or_else(|_| "C:\\Program Files".to_string())).join("Haribol");
    std::fs::create_dir_all(&folder).map_err(|error| format!("cannot make {}: {error}. Start this command as administrator", folder.display()))?;
    let target = folder.join("haribol-admin-mover.exe");
    if source != target {
        std::fs::copy(&source, &target).map_err(|error| format!("cannot write {}: {error}. Start this command as administrator, and close a running helper first", target.display()))?;
    }
    let user = format!("{}\\{}", std::env::var("USERDOMAIN").unwrap_or_default(), std::env::var("USERNAME").unwrap_or_default());
    // The file is in the program folder, not in the temporary folder: there every program of the user could change it before schtasks.exe reads it.
    let task_file = folder.join("admin-mover-task.xml");
    let bytes: Vec<u8> = std::iter::once(0xFEFF).chain(task_xml(&user, &format!("\"{}\"", target.display())).encode_utf16()).flat_map(u16::to_le_bytes).collect();
    std::fs::write(&task_file, bytes).map_err(|error| format!("cannot write {}: {error}", task_file.display()))?;
    let output = std::process::Command::new("schtasks.exe")
        .args(["/create", "/tn", TASK, "/xml"]).arg(&task_file).arg("/f")
        .creation_flags(0x0800_0000)
        .output()
        .map_err(|error| format!("cannot start schtasks.exe: {error}"));
    let _ = std::fs::remove_file(&task_file);
    let output = output?;
    if !output.status.success() {
        return Err(format!("schtasks.exe refused the task: {}", String::from_utf8_lossy(&output.stderr).trim()));
    }
    Ok(format!("The helper is in {} and the task \"{TASK}\" starts it.", target.display()))
}

fn main() {
    if std::env::args().nth(1).as_deref() == Some("--install") {
        let (text, code) = match install() {
            Ok(text) => (text, 0),
            Err(problem) => (problem, 1),
        };
        // This program has no console. The answer goes to a file beside the log of the AutoHotkey helper.
        let _ = std::fs::write(std::env::temp_dir().join("haribol-admin-mover-install.log"), &text);
        std::process::exit(code);
    }
    unsafe {
        let (class_name, title) = (wide("HaribolAdminMover"), wide("Haribol admin mover"));
        // One helper is enough.
        if FindWindowW(class_name.as_ptr(), title.as_ptr()) != 0 {
            return;
        }
        let class = WindowClass { size: std::mem::size_of::<WindowClass>() as u32, style: 0, procedure: on_message, class_extra: 0, window_extra: 0, instance: 0, icon: 0, cursor: 0, background: 0, menu_name: std::ptr::null(), class_name: class_name.as_ptr(), small_icon: 0 };
        if RegisterClassExW(&class) == 0 {
            return;
        }
        // A hidden top-level window: Haribol finds it by class and title.
        let receiver = CreateWindowExW(0, class_name.as_ptr(), title.as_ptr(), 0, 0, 0, 0, 0, 0, 0, 0, std::ptr::null());
        if receiver == 0 {
            return;
        }
        // Windows lets a program without administrator rights send WM_COPYDATA to this window only after this call.
        ChangeWindowMessageFilterEx(receiver, WM_COPYDATA, MSGFLT_ALLOW, std::ptr::null_mut());
        SetTimer(receiver, 1, CHECK_MS, 0);
        let mut missing_since: Option<Instant> = None;
        let mut message = Message::default();
        while GetMessageW(&mut message, 0, 0, 0) > 0 {
            if message.message == WM_TIMER {
                if is_haribol_running() {
                    missing_since = None;
                } else if missing_since.get_or_insert_with(Instant::now).elapsed() > GONE_LIMIT {
                    break;
                }
            }
            DispatchMessageW(&message);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_task_runs_the_copy_with_the_highest_rights_and_has_no_time_of_its_own() {
        let text = task_xml("PC\\Tom & Ann", "\"C:\\Program Files\\Haribol\\haribol-admin-mover.exe\"");
        assert!(text.contains("<UserId>PC\\Tom &amp; Ann</UserId>") && text.contains("<Command>\"C:\\Program Files\\Haribol\\haribol-admin-mover.exe\"</Command>"));
        assert!(text.contains("<Triggers />") && text.contains("<RunLevel>HighestAvailable</RunLevel>") && text.contains("<DisallowStartIfOnBatteries>false<"));
    }

    #[test]
    fn the_native_structures_have_the_sizes_of_windows() {
        if cfg!(target_pointer_width = "64") {
            assert_eq!((std::mem::size_of::<CopyData>(), std::mem::size_of::<WindowClass>(), std::mem::size_of::<Message>()), (24, 80, 48));
        }
    }
}
