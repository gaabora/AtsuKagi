//! The few Windows functions that this module needs. They are written by hand, so the build downloads nothing.
//! Every function here only reads, or subscribes to events. Do not add one that changes a window.

#![allow(non_snake_case)]

use std::ffi::c_void;

pub type Hwnd = isize;
pub type EnumCallback = unsafe extern "system" fn(Hwnd, isize) -> i32;
pub type EventCallback = unsafe extern "system" fn(isize, u32, Hwnd, i32, i32, u32, u32);

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct NativeRect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

#[repr(C)]
#[derive(Default)]
pub struct Message {
    pub hwnd: Hwnd,
    pub message: u32,
    pub wparam: usize,
    pub lparam: isize,
    pub time: u32,
    pub x: i32,
    pub y: i32,
    pub private: u32,
}

pub const GA_ROOT: u32 = 2;
pub const GA_ROOTOWNER: u32 = 3;
pub const GW_OWNER: u32 = 4;
pub const GWL_EXSTYLE: i32 = -20;
pub const WS_EX_TOPMOST: isize = 0x8;
pub const DWMWA_EXTENDED_FRAME_BOUNDS: u32 = 9;
pub const DWMWA_CLOAKED: u32 = 14;
pub const PM_REMOVE: u32 = 1;
pub const QS_ALLINPUT: u32 = 0x04FF;
pub const PER_MONITOR_AWARE_V2: isize = -4;

#[link(name = "user32")]
extern "system" {
    pub fn EnumWindows(callback: EnumCallback, parameter: isize) -> i32;
    pub fn IsWindow(hwnd: Hwnd) -> i32;
    pub fn IsWindowVisible(hwnd: Hwnd) -> i32;
    pub fn IsIconic(hwnd: Hwnd) -> i32;
    pub fn IsZoomed(hwnd: Hwnd) -> i32;
    pub fn IsHungAppWindow(hwnd: Hwnd) -> i32;
    pub fn GetWindow(hwnd: Hwnd, command: u32) -> Hwnd;
    pub fn GetAncestor(hwnd: Hwnd, flags: u32) -> Hwnd;
    pub fn GetWindowRect(hwnd: Hwnd, rect: *mut NativeRect) -> i32;
    pub fn GetWindowTextW(hwnd: Hwnd, text: *mut u16, length: i32) -> i32;
    /// Reads the title that Windows keeps. Unlike GetWindowTextW it never sends a message, also not to a window of this program.
    pub fn InternalGetWindowText(hwnd: Hwnd, text: *mut u16, length: i32) -> i32;
    pub fn GetWindowLongPtrW(hwnd: Hwnd, index: i32) -> isize;
    pub fn GetWindowThreadProcessId(hwnd: Hwnd, process_id: *mut u32) -> u32;
    pub fn SetWinEventHook(first: u32, last: u32, module: isize, callback: EventCallback, process_id: u32, thread_id: u32, flags: u32) -> isize;
    pub fn UnhookWinEvent(hook: isize) -> i32;
    pub fn PeekMessageW(message: *mut Message, hwnd: Hwnd, first: u32, last: u32, remove: u32) -> i32;
    pub fn DispatchMessageW(message: *const Message) -> isize;
    pub fn MsgWaitForMultipleObjects(count: u32, handles: *const isize, wait_all: i32, milliseconds: u32, wake_mask: u32) -> u32;
    pub fn SetProcessDpiAwarenessContext(context: isize) -> i32;
}

#[link(name = "dwmapi")]
extern "system" {
    pub fn DwmGetWindowAttribute(hwnd: Hwnd, attribute: u32, value: *mut c_void, size: u32) -> i32;
}
