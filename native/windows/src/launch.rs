//! Starts programs for the `Run` action. The native functions are written by hand, so the build downloads nothing.

#![allow(non_snake_case)]

use haribol_core::general::Launcher;
use std::ffi::c_void;

#[repr(C)]
struct StartupInfo {
    size: u32,
    reserved: *mut u16,
    desktop: *mut u16,
    title: *mut u16,
    position_and_flags: [u32; 8],
    show_window: u16,
    reserved_size: u16,
    reserved_data: *mut u8,
    standard_handles: [isize; 3],
}

#[repr(C)]
struct ProcessInformation {
    process: isize,
    thread: isize,
    process_id: u32,
    thread_id: u32,
}

const SW_SHOWNORMAL: i32 = 1;

#[link(name = "kernel32")]
extern "system" {
    fn CreateProcessW(application: *const u16, command_line: *mut u16, process_attributes: *const c_void, thread_attributes: *const c_void, inherit_handles: i32, flags: u32, environment: *const c_void, directory: *const u16, startup: *const StartupInfo, information: *mut ProcessInformation) -> i32;
    fn CloseHandle(handle: isize) -> i32;
}

#[link(name = "shell32")]
extern "system" {
    fn ShellExecuteW(hwnd: isize, operation: *const u16, file: *const u16, parameters: *const u16, directory: *const u16, show: i32) -> isize;
}

/// Opens a document, a folder or an address with its default program.
pub fn open_document(target: &str) -> Result<(), String> {
    let file: Vec<u16> = target.encode_utf16().chain([0]).collect();
    // ShellExecuteW answers a number above 32 when it started something.
    if unsafe { ShellExecuteW(0, std::ptr::null(), file.as_ptr(), std::ptr::null(), std::ptr::null(), SW_SHOWNORMAL) } > 32 {
        return Ok(());
    }
    Err(format!("Windows cannot start \"{target}\""))
}

/// Explorer starts the target (a file, a folder, an address or an app of the system), so it never gets the rights of an elevated Haribol.
pub fn open_with_explorer(target: &str) -> Result<(), String> {
    // A path has no quote. A text with one could give Explorer more arguments.
    if target.contains('"') {
        return Err(format!("cannot start {target}: it has a quote"));
    }
    WindowsLauncher.launch(&format!("explorer.exe \"{target}\""))
}

pub struct WindowsLauncher;

impl Launcher for WindowsLauncher {
    /// First as a program with arguments. If Windows finds no such program, the whole text opens as a document, a folder or an address.
    fn launch(&self, command_line: &str) -> Result<(), String> {
        let mut text: Vec<u16> = command_line.encode_utf16().chain([0]).collect();
        unsafe {
            let mut startup: StartupInfo = std::mem::zeroed();
            startup.size = std::mem::size_of::<StartupInfo>() as u32;
            let mut information: ProcessInformation = std::mem::zeroed();
            if CreateProcessW(std::ptr::null(), text.as_mut_ptr(), std::ptr::null(), std::ptr::null(), 0, 0, std::ptr::null(), std::ptr::null(), &startup, &mut information) != 0 {
                CloseHandle(information.thread);
                CloseHandle(information.process);
                return Ok(());
            }
        }
        open_document(command_line)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_native_structures_have_the_sizes_of_windows() {
        if cfg!(target_pointer_width = "64") {
            assert_eq!(std::mem::size_of::<StartupInfo>(), 104);
            assert_eq!(std::mem::size_of::<ProcessInformation>(), 24);
        }
    }
}
