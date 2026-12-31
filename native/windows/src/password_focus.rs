//! Tells the key history if the text field with the keyboard focus is a password field. Only the setting for letters needs it.
//! It asks the style ES_PASSWORD of a control of Windows, and UI Automation for all other programs. A program can answer late, so the checks have a thread of their own. The COM calls are written by hand, so the build downloads nothing.

#![allow(non_snake_case)]

use crate::api::{GetWindowLongPtrW, Hwnd};
use crate::layout::focused_control;
use haribol_core::key_history::Secret;
use std::ffi::c_void;
use std::sync::mpsc::{channel, Sender};
use std::time::{Duration, Instant};

type Object = *mut c_void;

#[repr(C)]
struct Guid(u32, u16, u16, [u8; 8]);

const AUTOMATION_CLASS: Guid = Guid(0xff48dba4, 0x60ef, 0x4201, [0xaa, 0x87, 0x54, 0x10, 0x3e, 0xef, 0x59, 0x4e]);
/// IUIAutomation.
const AUTOMATION: Guid = Guid(0x30cbe57d, 0xd9d0, 0x452a, [0xab, 0x13, 0x7a, 0xc5, 0xac, 0x48, 0x25, 0xee]);
const IN_PROCESS: u32 = 1;
const MULTITHREADED: u32 = 0;
/// The places in the tables of IUIAutomation and IUIAutomationElement.
const RELEASE: usize = 2;
const GET_FOCUSED_ELEMENT: usize = 8;
const GET_CURRENT_IS_PASSWORD: usize = 35;
const GWL_STYLE: i32 = -16;
const ES_PASSWORD: isize = 0x20;
/// A check that starts later than this after its press can see another field, so it tells nothing.
const MOST_LATE: Duration = Duration::from_millis(200);

#[link(name = "ole32")]
extern "system" {
    fn CoInitializeEx(reserved: *const c_void, model: u32) -> i32;
    fn CoUninitialize();
    fn CoCreateInstance(class: *const Guid, outer: Object, context: u32, interface: *const Guid, object: *mut Object) -> i32;
}

#[link(name = "user32")]
extern "system" {
    fn GetClassNameW(hwnd: Hwnd, name: *mut u16, length: i32) -> i32;
}

/// A COM object that goes back to Windows at its end.
struct Held(Object);

impl Held {
    unsafe fn method<Function: Copy>(&self, place: usize) -> Function {
        let table = *(self.0 as *const *const *const c_void);
        std::mem::transmute_copy(&*table.add(place))
    }
}

impl Drop for Held {
    fn drop(&mut self) {
        unsafe { self.method::<unsafe extern "system" fn(Object) -> u32>(RELEASE)(self.0) };
    }
}

/// An edit control of Windows with hidden letters. Other classes use this bit for something else.
fn is_password_control(class: &str, style: isize) -> bool {
    class.to_ascii_lowercase().contains("edit") && style & ES_PASSWORD != 0
}

unsafe fn has_password_style(hwnd: Hwnd) -> bool {
    let mut name = [0u16; 128];
    let length = GetClassNameW(hwnd, name.as_mut_ptr(), name.len() as i32).max(0) as usize;
    is_password_control(&String::from_utf16_lossy(&name[..length]), GetWindowLongPtrW(hwnd, GWL_STYLE))
}

unsafe fn ask_automation(automation: &Held) -> Secret {
    let mut element: Object = std::ptr::null_mut();
    let answer = automation.method::<unsafe extern "system" fn(Object, *mut Object) -> i32>(GET_FOCUSED_ELEMENT)(automation.0, &mut element);
    if answer < 0 || element.is_null() {
        return Secret::Unknown;
    }
    let (element, mut is_password) = (Held(element), 0i32);
    let answer = element.method::<unsafe extern "system" fn(Object, *mut i32) -> i32>(GET_CURRENT_IS_PASSWORD)(element.0, &mut is_password);
    match (answer, is_password) {
        (0, 0) => Secret::No,
        (0, _) => Secret::Yes,
        _ => Secret::Unknown,
    }
}

/// The thread of the checks. It ends when this value is dropped, after the check that runs.
pub struct PasswordFocus {
    checks: Sender<(u64, Instant)>,
}

impl PasswordFocus {
    /// `tell` gets the number of each check with its answer, on the thread of the checks.
    pub fn start(tell: impl Fn(u64, Secret) + Send + 'static) -> PasswordFocus {
        let (checks, receiver) = channel::<(u64, Instant)>();
        std::thread::spawn(move || unsafe {
            let is_started = CoInitializeEx(std::ptr::null(), MULTITHREADED) >= 0;
            let mut object: Object = std::ptr::null_mut();
            let is_made = CoCreateInstance(&AUTOMATION_CLASS, std::ptr::null_mut(), IN_PROCESS, &AUTOMATION, &mut object) >= 0 && !object.is_null();
            let automation = is_made.then(|| Held(object));
            if automation.is_none() {
                haribol_core::log::warning(haribol_core::key_history::SECTION, "Windows cannot tell which field is a password field, so the key history shows no letters");
            }
            while let Ok((number, asked)) = receiver.recv() {
                let secret = match &automation {
                    _ if asked.elapsed() > MOST_LATE => Secret::Unknown,
                    _ if focused_control().is_some_and(|hwnd| has_password_style(hwnd)) => Secret::Yes,
                    Some(automation) => ask_automation(automation),
                    None => Secret::Unknown,
                };
                tell(number, secret);
            }
            drop(automation);
            if is_started {
                CoUninitialize();
            }
        });
        PasswordFocus { checks }
    }

    pub fn check(&self, number: u64) {
        let _ = self.checks.send((number, Instant::now()));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_an_edit_control_with_the_style_has_a_password() {
        assert!(is_password_control("Edit", 0x5001_00A0) && is_password_control("WindowsForms10.EDIT.app.0", 0x20));
        assert!(!is_password_control("Edit", 0x5001_0080) && !is_password_control("Button", 0x20));
    }
}
