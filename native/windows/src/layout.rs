//! Changes the keyboard layout of the program that has the keyboard. The native functions are written by hand, so the build downloads nothing.

#![allow(non_snake_case)]

use crate::api::{Hwnd, NativeRect};
use haribol_core::text_locale::LayoutControl;

#[repr(C)]
struct GuiThreadInfo {
    size: u32,
    flags: u32,
    active: Hwnd,
    focus: Hwnd,
    capture: Hwnd,
    menu_owner: Hwnd,
    move_size: Hwnd,
    caret: Hwnd,
    caret_rect: NativeRect,
}

const WM_INPUTLANGCHANGEREQUEST: u32 = 0x0050;
const INPUTLANGCHANGE_SYSCHARSET: usize = 1;
const INPUTLANGCHANGE_FORWARD: usize = 2;

#[link(name = "user32")]
extern "system" {
    fn GetGUIThreadInfo(thread_id: u32, info: *mut GuiThreadInfo) -> i32;
    fn GetForegroundWindow() -> Hwnd;
    fn GetKeyboardLayoutList(count: i32, list: *mut isize) -> i32;
    fn PostMessageW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> i32;
}

pub struct WindowsLayouts;

/// The control with the keyboard focus, or the active window.
fn target() -> Result<Hwnd, String> {
    unsafe {
        let mut info: GuiThreadInfo = std::mem::zeroed();
        info.size = std::mem::size_of::<GuiThreadInfo>() as u32;
        let focus = if GetGUIThreadInfo(0, &mut info) != 0 { info.focus } else { 0 };
        let hwnd = if focus != 0 { focus } else { GetForegroundWindow() };
        if hwnd == 0 {
            return Err("no window has the keyboard".to_string());
        }
        Ok(hwnd)
    }
}

/// The request is posted, so a program that does not answer cannot stop Haribol. The program changes its layout when it reads the request.
fn request(flags: usize, layout: isize) -> Result<(), String> {
    if unsafe { PostMessageW(target()?, WM_INPUTLANGCHANGEREQUEST, flags, layout) } == 0 {
        return Err("Windows refused the keyboard layout request. A program that runs as administrator refuses requests of a normal program".to_string());
    }
    Ok(())
}

impl LayoutControl for WindowsLayouts {
    fn next(&self) -> Result<(), String> {
        request(INPUTLANGCHANGE_FORWARD, 0)
    }

    fn switch_to(&self, language: u16) -> Result<(), String> {
        let mut layouts = [0isize; 64];
        let count = unsafe { GetKeyboardLayoutList(layouts.len() as i32, layouts.as_mut_ptr()) }.clamp(0, layouts.len() as i32) as usize;
        // The low 16 bits of a layout handle are its language.
        let layout = layouts[..count].iter().copied().find(|layout| (*layout & 0xFFFF) as u16 == language).ok_or_else(|| format!("the user has no keyboard layout of the language {language:#06x}"))?;
        request(INPUTLANGCHANGE_SYSCHARSET, layout)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_native_structure_has_the_size_of_windows() {
        if cfg!(target_pointer_width = "64") {
            assert_eq!(std::mem::size_of::<GuiThreadInfo>(), 72);
        }
    }
}
