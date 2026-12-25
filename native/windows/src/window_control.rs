//! Finds and changes windows for the window actions of the core.
//! Each change is a posted request, so a window that does not answer cannot stop Haribol.

use crate::api::*;
use crate::window_api::*;
use haribol_core::window_actions::WindowControl;
use haribol_core::WindowId;

pub struct WindowsControl;

fn done(result: i32, what: &str) -> Result<(), String> {
    if result != 0 {
        Ok(())
    } else {
        Err(format!("Windows refused to {what} the window. A program that runs as administrator refuses requests of a normal program"))
    }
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
        let after = if topmost { HWND_TOPMOST } else { HWND_NOTOPMOST };
        done(unsafe { SetWindowPos(id as Hwnd, after, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS) }, "change the on-top state of")
    }
}
