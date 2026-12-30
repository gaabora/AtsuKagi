//! Changes the keyboard layout of the program that has the keyboard. The native functions are written by hand, so the build downloads nothing.

#![allow(non_snake_case)]

use crate::api::{Hwnd, NativeRect};
use crate::window_api::Point;
use haribol_core::descriptions::Layouts;
use haribol_core::text_locale::{layout_name, InstalledLayout, LayoutControl, TextLayout};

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
    fn SendMessageTimeoutW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize, flags: u32, milliseconds: u32, result: *mut usize) -> isize;
    fn GetWindowThreadProcessId(hwnd: Hwnd, process_id: *mut u32) -> u32;
    fn GetKeyboardLayout(thread_id: u32) -> isize;
    fn ClientToScreen(hwnd: Hwnd, point: *mut Point) -> i32;
}

const HKEY_CURRENT_USER: isize = 0x8000_0001u32 as i32 as isize;
const KEY_READ: u32 = 0x0002_0019;
const LOCALE_SENGLISHLANGUAGENAME: u32 = 0x1001;
const SMTO_ABORTIFHUNG: u32 = 2;
const ERROR_ACCESS_DENIED: u32 = 5;
const ERROR_NO_MORE_ITEMS: i32 = 259;
/// How long a program may take to answer the layout request, as in the AutoHotkey version. The program still changes its layout later.
const ANSWER_MS: u32 = 300;

#[link(name = "advapi32")]
extern "system" {
    fn RegOpenKeyExW(key: isize, name: *const u16, options: u32, access: u32, result: *mut isize) -> i32;
    fn RegEnumValueW(key: isize, index: u32, name: *mut u16, name_length: *mut u32, reserved: *mut u32, kind: *mut u32, data: *mut u8, data_length: *mut u32) -> i32;
    fn RegQueryValueExW(key: isize, name: *const u16, reserved: *mut u32, kind: *mut u32, data: *mut u8, data_length: *mut u32) -> i32;
    fn RegCloseKey(key: isize) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn GetLocaleInfoW(locale: u32, kind: u32, data: *mut u16, size: i32) -> i32;
    fn GetLastError() -> u32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn text_of(data: &[u16; 64], bytes: u32) -> String {
    let length = (bytes as usize / 2).min(data.len());
    String::from_utf16_lossy(&data[..length]).trim_end_matches('\0').trim().to_ascii_uppercase()
}

/// The layout identifiers of the user in the order of the system: the values of `Keyboard Layout\Preload`, each changed by `Keyboard Layout\Substitutes` when it has an entry there.
fn configured_identifiers() -> Vec<String> {
    let mut identifiers: Vec<String> = Vec::new();
    unsafe {
        let (mut preload, mut substitutes) = (0isize, 0isize);
        if RegOpenKeyExW(HKEY_CURRENT_USER, wide("Keyboard Layout\\Preload").as_ptr(), 0, KEY_READ, &mut preload) != 0 {
            return identifiers;
        }
        if RegOpenKeyExW(HKEY_CURRENT_USER, wide("Keyboard Layout\\Substitutes").as_ptr(), 0, KEY_READ, &mut substitutes) != 0 {
            substitutes = 0;
        }
        let mut entries: Vec<(u32, String)> = Vec::new();
        for index in 0..64 {
            let (mut name, mut name_length, mut data, mut bytes) = ([0u16; 64], 64u32, [0u16; 64], 128u32);
            match RegEnumValueW(preload, index, name.as_mut_ptr(), &mut name_length, std::ptr::null_mut(), std::ptr::null_mut(), data.as_mut_ptr().cast(), &mut bytes) {
                0 => {}
                ERROR_NO_MORE_ITEMS => break,
                // A value that is too long is no layout identifier. The values after it still count.
                _ => continue,
            }
            let order = String::from_utf16_lossy(&name[..(name_length as usize).min(name.len())]).trim().parse::<u32>().unwrap_or(u32::MAX);
            entries.push((order, text_of(&data, bytes)));
        }
        entries.sort_by_key(|entry| entry.0);
        for (_, mut identifier) in entries {
            if substitutes != 0 {
                let (mut data, mut bytes) = ([0u16; 64], 128u32);
                if RegQueryValueExW(substitutes, wide(&identifier).as_ptr(), std::ptr::null_mut(), std::ptr::null_mut(), data.as_mut_ptr().cast(), &mut bytes) == 0 {
                    identifier = text_of(&data, bytes);
                }
            }
            let is_valid = identifier.len() == 8 && identifier.chars().all(|sign| sign.is_ascii_hexdigit());
            if is_valid && !identifiers.contains(&identifier) {
                identifiers.push(identifier);
            }
        }
        RegCloseKey(preload);
        if substitutes != 0 {
            RegCloseKey(substitutes);
        }
    }
    identifiers
}

fn loaded_layouts() -> Vec<isize> {
    let mut layouts = [0isize; 64];
    let count = unsafe { GetKeyboardLayoutList(layouts.len() as i32, layouts.as_mut_ptr()) }.clamp(0, layouts.len() as i32) as usize;
    layouts[..count].to_vec()
}

fn language_name(language: u16) -> String {
    let mut name = [0u16; 128];
    let length = unsafe { GetLocaleInfoW(u32::from(language), LOCALE_SENGLISHLANGUAGENAME, name.as_mut_ptr(), name.len() as i32) };
    if length > 1 { String::from_utf16_lossy(&name[..length as usize - 1]) } else { "Layout".to_string() }
}

/// The two letters of the language of a layout, as `en`, for the tray island.
pub(crate) fn language_code(layout: u32) -> String {
    const LOCALE_SISO639LANGNAME: u32 = 0x59;
    let mut name = [0u16; 16];
    let length = unsafe { GetLocaleInfoW(layout & 0xFFFF, LOCALE_SISO639LANGNAME, name.as_mut_ptr(), name.len() as i32) };
    if length > 1 { String::from_utf16_lossy(&name[..length as usize - 1]) } else { "?".to_string() }
}

/// The layouts that the user can choose for an action in the settings window: only those that Haribol can switch to.
pub fn choices() -> Layouts {
    let languages: Vec<u16> = WindowsLayouts.installed().iter().filter(|layout| layout.is_usable).filter_map(|layout| u32::from_str_radix(&layout.identifier, 16).ok()).map(|identifier| (identifier & 0xFFFF) as u16).collect();
    let label = |language: u16, name: &str| format!("{} ({name})", language_name(language));
    let keyboard = languages.iter().map(|language| {
        let name = layout_name(u32::from(*language));
        (name.clone(), label(*language, &name))
    });
    let text = [("EN", TextLayout::En), ("RU", TextLayout::Ru)].into_iter().filter(|(_, layout)| languages.contains(&layout.language()));
    Layouts { keyboard: keyboard.collect(), text: text.map(|(name, layout)| (name.to_string(), label(layout.language(), name))).collect(), voices: Vec::new() }
}

pub struct WindowsLayouts;

/// The focus and the text cursor of the active program.
fn active_thread() -> Option<GuiThreadInfo> {
    unsafe {
        let mut info: GuiThreadInfo = std::mem::zeroed();
        info.size = std::mem::size_of::<GuiThreadInfo>() as u32;
        (GetGUIThreadInfo(0, &mut info) != 0).then_some(info)
    }
}

/// The place under the text cursor on the screen. None: the program draws its own text cursor and does not tell Windows about it, as many programs with a web page inside do.
pub fn caret_place() -> Option<(i32, i32)> {
    let info = active_thread().filter(|info| info.caret != 0 && info.caret_rect.bottom - info.caret_rect.top > 1)?;
    let mut point = Point { x: info.caret_rect.left, y: info.caret_rect.bottom };
    (unsafe { ClientToScreen(info.caret, &mut point) } != 0).then_some((point.x, point.y))
}

/// The control with the keyboard focus, or the active window.
fn target() -> Result<Hwnd, String> {
    unsafe {
        let focus = active_thread().map_or(0, |info| info.focus);
        let hwnd = if focus != 0 { focus } else { GetForegroundWindow() };
        if hwnd == 0 {
            return Err("no window has the keyboard".to_string());
        }
        Ok(hwnd)
    }
}

/// The request waits for the answer only a short time, so a program that does not answer cannot stop Haribol. Such a program changes its layout when it reads the request.
fn request(flags: usize, layout: isize) -> Result<(), String> {
    let target = target()?;
    let is_answered = unsafe { SendMessageTimeoutW(target, WM_INPUTLANGCHANGEREQUEST, flags, layout, SMTO_ABORTIFHUNG, ANSWER_MS, std::ptr::null_mut()) } != 0;
    if !is_answered && unsafe { GetLastError() } == ERROR_ACCESS_DENIED {
        return Err("Windows refused the keyboard layout request. A program that runs as administrator refuses requests of a normal program".to_string());
    }
    Ok(())
}

impl LayoutControl for WindowsLayouts {
    fn next(&self) -> Result<(), String> {
        request(INPUTLANGCHANGE_FORWARD, 0)
    }

    fn switch_to(&self, language: u16) -> Result<(), String> {
        // The low 16 bits of a layout handle are its language.
        let layout = loaded_layouts().into_iter().find(|layout| (*layout & 0xFFFF) as u16 == language).ok_or_else(|| format!("the user has no keyboard layout of the language {language:#06x}"))?;
        request(INPUTLANGCHANGE_SYSCHARSET, layout)
    }

    fn current(&self) -> Option<u32> {
        let layout = unsafe {
            let window = GetForegroundWindow();
            if window == 0 {
                return None;
            }
            GetKeyboardLayout(GetWindowThreadProcessId(window, std::ptr::null_mut()))
        };
        (layout != 0).then_some(layout as usize as u32)
    }

    fn installed(&self) -> Vec<InstalledLayout> {
        let (identifiers, loaded) = (configured_identifiers(), loaded_layouts());
        let language_of = |identifier: &str| u32::from_str_radix(identifier, 16).unwrap_or(0) & 0xFFFF;
        identifiers.iter().map(|identifier| {
            let language = language_of(identifier);
            // Haribol knows the loaded layout of an identifier only when the language has one loaded layout and one identifier.
            let is_usable = loaded.iter().filter(|layout| (**layout as usize as u32) & 0xFFFF == language).count() == 1 && identifiers.iter().filter(|other| language_of(other) == language).count() == 1;
            InstalledLayout { identifier: identifier.clone(), is_usable }
        }).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_language_has_its_english_name() {
        assert_eq!((language_code(0x0409_0409).as_str(), language_code(0x0419_0419).as_str()), ("en", "ru"));
        assert_eq!((language_name(0x0409).as_str(), language_name(0x0419).as_str()), ("English", "Russian"));
    }

    #[test]
    fn the_native_structure_has_the_size_of_windows() {
        if cfg!(target_pointer_width = "64") {
            assert_eq!(std::mem::size_of::<GuiThreadInfo>(), 72);
        }
    }
}
