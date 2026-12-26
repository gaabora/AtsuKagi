//! The Windows functions that find the window of an action and change a window. They are written by hand, so the build downloads nothing.
//! Only `window_control.rs` and the self test use them.

#![allow(non_snake_case)]

use crate::api::Hwnd;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

pub const WM_CLOSE: u32 = 0x0010;
pub const WM_SYSCOMMAND: u32 = 0x0112;
pub const SC_MINIMIZE: usize = 0xF020;
pub const SW_MAXIMIZE: i32 = 3;
pub const SW_SHOWNOACTIVATE: i32 = 4;
pub const SW_RESTORE: i32 = 9;
pub const HWND_TOPMOST: Hwnd = -1;
pub const HWND_NOTOPMOST: Hwnd = -2;
pub const SWP_NOSIZE: u32 = 0x0001;
pub const SWP_NOMOVE: u32 = 0x0002;
pub const SWP_NOACTIVATE: u32 = 0x0010;
pub const SWP_ASYNCWINDOWPOS: u32 = 0x4000;
pub const SWP_NOZORDER: u32 = 0x0004;
pub const SWP_FRAMECHANGED: u32 = 0x0020;
pub const GWL_STYLE: i32 = -16;
pub const WS_CAPTION: isize = 0x00C0_0000;
pub const WS_THICKFRAME: isize = 0x0004_0000;
pub const WS_EX_LAYERED: isize = 0x0008_0000;
pub const LWA_ALPHA: u32 = 2;
pub const WM_GETMINMAXINFO: u32 = 0x0024;
pub const SMTO_ABORTIFHUNG: u32 = 0x0002;
pub const SM_CXMINTRACK: i32 = 34;
pub const SM_CYMINTRACK: i32 = 35;

/// WINDOWPLACEMENT of Windows.
#[repr(C)]
#[derive(Default)]
pub struct Placement {
    pub length: u32,
    pub flags: u32,
    pub show_command: u32,
    pub min_position: Point,
    pub max_position: Point,
    pub normal: crate::api::NativeRect,
}

/// MINMAXINFO of Windows: five points. The fourth is the smallest size.
#[repr(C)]
#[derive(Default)]
pub struct MinMaxInfo {
    pub points: [Point; 5],
}

pub const WS_OVERLAPPEDWINDOW: u32 = 0x00CF_0000;
pub const WS_EX_TOOLWINDOW: u32 = 0x0000_0080;
pub const WS_EX_NOACTIVATE: u32 = 0x0800_0000;

#[link(name = "user32")]
extern "system" {
    pub fn GetForegroundWindow() -> Hwnd;
    pub fn GetCursorPos(point: *mut Point) -> i32;
    pub fn WindowFromPoint(point: Point) -> Hwnd;
    pub fn GetClassNameW(hwnd: Hwnd, text: *mut u16, length: i32) -> i32;
    pub fn PostMessageW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> i32;
    pub fn ShowWindowAsync(hwnd: Hwnd, command: i32) -> i32;
    pub fn SetWindowPos(hwnd: Hwnd, after: Hwnd, x: i32, y: i32, width: i32, height: i32, flags: u32) -> i32;
    pub fn CreateWindowExW(extended_style: u32, class: *const u16, title: *const u16, style: u32, x: i32, y: i32, width: i32, height: i32, parent: Hwnd, menu: isize, instance: isize, parameter: *const std::ffi::c_void) -> Hwnd;
    pub fn DestroyWindow(hwnd: Hwnd) -> i32;
    pub fn GetWindowPlacement(hwnd: Hwnd, placement: *mut Placement) -> i32;
    pub fn SendMessageTimeoutW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize, flags: u32, timeout: u32, result: *mut usize) -> isize;
    pub fn GetSystemMetrics(index: i32) -> i32;
    pub fn ScreenToClient(hwnd: Hwnd, point: *mut Point) -> i32;
    pub fn SetWindowLongPtrW(hwnd: Hwnd, index: i32, value: isize) -> isize;
    pub fn GetLayeredWindowAttributes(hwnd: Hwnd, color_key: *mut u32, alpha: *mut u8, flags: *mut u32) -> i32;
    pub fn SetLayeredWindowAttributes(hwnd: Hwnd, color_key: u32, alpha: u8, flags: u32) -> i32;
}
