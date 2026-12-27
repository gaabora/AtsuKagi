//! Finds and changes windows for the window actions of the core.
//! Each change is a posted request, so a window that does not answer cannot stop Haribol.

use crate::api::*;
use crate::window_api::*;
use haribol_core::window_actions::WindowControl;
use haribol_core::{Rect, WindowId};

pub struct WindowsControl;

const DWMWA_WINDOW_CORNER_PREFERENCE: u32 = 33;
const DWMWA_BORDER_COLOR: u32 = 34;
const WM_NCHITTEST: u32 = 0x0084;
/// The border color of the system.
const DWMWA_COLOR_DEFAULT: u32 = 0xFFFF_FFFF;
const DWMWCP_DEFAULT: i32 = 0;
const DWMWCP_DONOTROUND: i32 = 1;

#[link(name = "dwmapi")]
extern "system" {
    fn DwmSetWindowAttribute(hwnd: Hwnd, attribute: u32, value: *const std::ffi::c_void, size: u32) -> i32;
}

#[link(name = "user32")]
extern "system" {
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
}

fn done(result: i32, what: &str) -> Result<(), String> {
    if result != 0 {
        Ok(())
    } else {
        Err(format!("Windows refused to {what} the window. A program that runs as administrator refuses requests of a normal program"))
    }
}

/// Changes style bits of a window and makes Windows draw the frame again. Windows asks the window about a style change, so a window that does not answer is refused.
fn change_style(hwnd: Hwnd, index: i32, bits: isize, on: bool) -> Result<(), String> {
    unsafe {
        if IsHungAppWindow(hwnd) != 0 {
            return Err("the window does not answer".to_string());
        }
        let style = GetWindowLongPtrW(hwnd, index);
        SetWindowLongPtrW(hwnd, index, if on { style | bits } else { style & !bits });
        if (GetWindowLongPtrW(hwnd, index) & bits != 0) != on {
            return Err("Windows refused to change the style of the window. A program that runs as administrator refuses requests of a normal program".to_string());
        }
        done(SetWindowPos(hwnd, 0, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_ASYNCWINDOWPOS), "draw the frame of")
    }
}

/// Asks Windows for a colored border. Windows 11 draws it. False: an older Windows, which does not know the attribute.
pub(crate) fn set_system_border(id: WindowId, color: Option<u32>) -> bool {
    // Windows wants 0x00BBGGRR.
    let value: u32 = color.map_or(DWMWA_COLOR_DEFAULT, |color| (color & 0xFF) << 16 | color & 0xFF00 | (color >> 16) & 0xFF);
    unsafe { DwmSetWindowAttribute(id as Hwnd, DWMWA_BORDER_COLOR, (&value as *const u32).cast(), 4) == 0 }
}
impl WindowControl for WindowsControl {
    fn active(&self) -> Option<WindowId> {
        let hwnd = unsafe { GetForegroundWindow() };
        (hwnd != 0).then_some(hwnd as WindowId)
    }

    fn under_cursor(&self) -> Option<WindowId> {
        unsafe {
            let mut point = Point::default();
            if GetCursorPos(&mut point) == 0 {
                return None;
            }
            let hwnd = GetAncestor(WindowFromPoint(point), GA_ROOT);
            (hwnd != 0).then_some(hwnd as WindowId)
        }
    }

    fn class_name(&self, id: WindowId) -> String {
        let mut text = [0u16; 256];
        let length = unsafe { GetClassNameW(id as Hwnd, text.as_mut_ptr(), text.len() as i32) }.max(0) as usize;
        String::from_utf16_lossy(&text[..length])
    }

    fn is_maximized(&self, id: WindowId) -> bool {
        unsafe { IsZoomed(id as Hwnd) != 0 }
    }

    fn is_topmost(&self, id: WindowId) -> bool {
        unsafe { GetWindowLongPtrW(id as Hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST != 0 }
    }

    fn minimize(&self, id: WindowId) -> Result<(), String> {
        done(unsafe { PostMessageW(id as Hwnd, WM_SYSCOMMAND, SC_MINIMIZE, 0) }, "minimize")
    }

    fn maximize(&self, id: WindowId) -> Result<(), String> {
        done(unsafe { ShowWindowAsync(id as Hwnd, SW_MAXIMIZE) }, "maximize")
    }

    fn restore(&self, id: WindowId) -> Result<(), String> {
        done(unsafe { ShowWindowAsync(id as Hwnd, SW_RESTORE) }, "restore")
    }

    fn close(&self, id: WindowId) -> Result<(), String> {
        done(unsafe { PostMessageW(id as Hwnd, WM_CLOSE, 0, 0) }, "close")
    }

    fn set_topmost(&self, id: WindowId, topmost: bool) -> Result<(), String> {
        let ask = |after: Hwnd| done(unsafe { SetWindowPos(id as Hwnd, after, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS) }, "change the on-top state of");
        // After this process sent a key, Windows answers success to HWND_TOPMOST and changes nothing. With HWND_NOTOPMOST before it the window goes on top.
        ask(HWND_NOTOPMOST)?;
        if topmost { ask(HWND_TOPMOST) } else { Ok(()) }
    }

    fn opacity(&self, id: WindowId) -> Option<u8> {
        unsafe {
            if GetWindowLongPtrW(id as Hwnd, GWL_EXSTYLE) & WS_EX_LAYERED == 0 {
                return None;
            }
            let (mut alpha, mut flags) = (0u8, 0u32);
            let known = GetLayeredWindowAttributes(id as Hwnd, std::ptr::null_mut(), &mut alpha, &mut flags) != 0;
            (known && flags & LWA_ALPHA != 0).then_some(alpha)
        }
    }

    fn set_opacity(&self, id: WindowId, opacity: Option<u8>) -> Result<(), String> {
        let hwnd = id as Hwnd;
        match opacity {
            Some(alpha) => {
                change_style(hwnd, GWL_EXSTYLE, WS_EX_LAYERED, true)?;
                done(unsafe { SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA) }, "make transparent")
            }
            None => {
                // Full opacity first: a window that needs its layered style for itself stays correct when the style cannot go.
                unsafe { SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA) };
                change_style(hwnd, GWL_EXSTYLE, WS_EX_LAYERED, false)
            }
        }
    }

    fn has_caption(&self, id: WindowId) -> bool {
        unsafe { GetWindowLongPtrW(id as Hwnd, GWL_STYLE) & WS_CAPTION == WS_CAPTION }
    }

    fn set_caption(&self, id: WindowId, caption: bool) -> Result<(), String> {
        change_style(id as Hwnd, GWL_STYLE, WS_CAPTION, caption)
    }

    fn has_size_border(&self, id: WindowId) -> bool {
        unsafe { GetWindowLongPtrW(id as Hwnd, GWL_STYLE) & WS_THICKFRAME != 0 }
    }

    fn set_size_border(&self, id: WindowId, size_border: bool) -> Result<(), String> {
        change_style(id as Hwnd, GWL_STYLE, WS_THICKFRAME, size_border)
    }

    fn pointer_below_top(&self, id: WindowId) -> Option<i32> {
        unsafe {
            let mut point = Point::default();
            (GetCursorPos(&mut point) != 0 && ScreenToClient(id as Hwnd, &mut point) != 0).then_some(point.y)
        }
    }

    fn is_taskbar(&self, id: WindowId) -> bool {
        crate::workspace_windows::is_taskbar_window(id)
    }

    fn border_under_pointer(&self) -> Option<bool> {
        let ((x, y), id) = (self.pointer()?, self.under_cursor()?);
        let (place, mut area) = ((x & 0xFFFF | (y & 0xFFFF) << 16) as isize, 0usize);
        let is_answered = unsafe { SendMessageTimeoutW(id as Hwnd, WM_NCHITTEST, 0, place, SMTO_ABORTIFHUNG, 300, &mut area) } != 0;
        // From HTLEFT to HTBOTTOMRIGHT, and HTBORDER for a window with a fixed size.
        (is_answered && (10..=18).contains(&area)).then_some(area != 18)
    }

    fn pointer(&self) -> Option<(i32, i32)> {
        let mut point = Point::default();
        (unsafe { GetCursorPos(&mut point) } != 0).then_some((point.x, point.y))
    }

    fn frame(&self, id: WindowId) -> Option<Rect> {
        let mut rect = NativeRect::default();
        (unsafe { GetWindowRect(id as Hwnd, &mut rect) } != 0).then(|| Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top })
    }

    fn normal_frame(&self, id: WindowId) -> Option<Rect> {
        let mut placement = Placement { length: std::mem::size_of::<Placement>() as u32, ..Placement::default() };
        if unsafe { GetWindowPlacement(id as Hwnd, &mut placement) } == 0 {
            return None;
        }
        // The place is in the coordinates of the work area. A drag uses only the size.
        let rect = &placement.normal;
        Some(Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top })
    }

    fn set_frame(&self, id: WindowId, frame: Rect) -> Result<(), String> {
        done(unsafe { SetWindowPos(id as Hwnd, 0, frame.left, frame.top, frame.width, frame.height, SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS) }, "move")
    }

    fn min_size(&self, id: WindowId) -> (i32, i32) {
        unsafe {
            let mut info = MinMaxInfo::default();
            let mut result = 0usize;
            // The window answers this question itself, so the wait is short and a window that does not answer gets the size of the system.
            let answered = SendMessageTimeoutW(id as Hwnd, WM_GETMINMAXINFO, 0, &mut info as *mut MinMaxInfo as isize, SMTO_ABORTIFHUNG, 100, &mut result) != 0;
            let (width, height) = if answered { (info.points[3].x, info.points[3].y) } else { (0, 0) };
            (if width > 0 { width } else { GetSystemMetrics(SM_CXMINTRACK) }, if height > 0 { height } else { GetSystemMetrics(SM_CYMINTRACK) })
        }
    }

    fn set_square_corners(&self, id: WindowId, square: bool) {
        // Windows 11 has round corners. An older Windows does not know the attribute and changes nothing.
        let mode: i32 = if square { DWMWCP_DONOTROUND } else { DWMWCP_DEFAULT };
        unsafe { DwmSetWindowAttribute(id as Hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, (&mode as *const i32).cast(), 4) };
    }

    fn set_border_color(&self, id: WindowId, color: Option<u32>) {
        // An older Windows does not draw the border, so Haribol draws it itself.
        let is_drawn_by_windows = set_system_border(id, color);
        crate::border_window::set(id, color.filter(|_| !is_drawn_by_windows));
    }

    fn bring_to_front(&self, id: WindowId) {
        unsafe { SetForegroundWindow(id as Hwnd) };
    }
}

/// The windows that a hotkey with window exclusions looks at. The input thread asks at each key press.
pub struct HotkeyWindowsOfWindows;

impl haribol_core::hotkey_exclusions::HotkeyWindows for HotkeyWindowsOfWindows {
    fn under_pointer(&self) -> Option<WindowId> {
        WindowsControl.under_cursor()
    }

    fn active(&self) -> Option<WindowId> {
        WindowsControl.active()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_native_structures_have_the_sizes_of_windows() {
        assert_eq!(std::mem::size_of::<Placement>(), 44);
        assert_eq!(std::mem::size_of::<MinMaxInfo>(), 40);
    }
}
