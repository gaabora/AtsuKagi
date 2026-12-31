//! Changes the keyboard layout of the program that has the keyboard. The native functions are written by hand, so the build downloads nothing.

#![allow(non_snake_case)]

use crate::api::{Hwnd, NativeRect};
use crate::window_api::Point;
use haribol_core::descriptions::Layouts;
use haribol_core::text_locale::{layout_name, InstalledLayout, LayoutControl};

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
    fn MapVirtualKeyExW(code: u32, kind: u32, layout: isize) -> u32;
    fn ToUnicodeEx(key: u32, scan: u32, state: *const u8, buffer: *mut u16, size: i32, flags: u32, layout: isize) -> i32;
}

const HKEY_CURRENT_USER: isize = 0x8000_0001u32 as i32 as isize;
const KEY_READ: u32 = 0x0002_0019;
const LOCALE_SENGLISHLANGUAGENAME: u32 = 0x1001;
/// The keys with letters and signs, by their scan code: the row of the digits, the three rows of letters, and the key beside the left Shift that only some keyboards have. That one is the last, because its signs are often on another key too.
const SIGN_KEYS: [std::ops::RangeInclusive<u32>; 5] = [0x29..=0x29, 0x02..=0x0D, 0x10..=0x1B, 0x1E..=0x28, 0x2B..=0x35];
const EXTRA_KEY: u32 = 0x56;
const MAPVK_VSC_TO_VK_EX: u32 = 3;
/// `ToUnicodeEx` does not touch the state of the keyboard, so a dead key of the user stays. Windows 10 1607 and newer.
const KEEP_STATE: u32 = 4;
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

/// The sign of a key in a loaded layout. A dead key gives its accent. None: the key has no sign, or more than one.
fn sign_of(scan: u32, has_shift: bool, layout: isize) -> Option<char> {
    let (mut state, mut buffer) = ([0u8; 256], [0u16; 8]);
    if has_shift {
        state[0x10] = 0x80;
    }
    let count = unsafe {
        let key = MapVirtualKeyExW(scan, MAPVK_VSC_TO_VK_EX, layout);
        if key == 0 {
            return None;
        }
        ToUnicodeEx(key, scan, state.as_ptr(), buffer.as_mut_ptr(), buffer.len() as i32, KEEP_STATE, layout)
    };
    let mut signs = char::decode_utf16(buffer[..count.unsigned_abs().min(8) as usize].iter().copied()).map_while(Result::ok);
    signs.next().filter(|sign| signs.next().is_none() && !sign.is_control())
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
    let languages: Vec<u16> = WindowsLayouts.installed().iter().filter(|layout| layout.is_usable).filter_map(InstalledLayout::language).collect();
    let label = |language: u16, name: &str| format!("{} ({name})", language_name(language));
    let list = |name_of: fn(u16) -> String| languages.iter().map(|language| (name_of(*language), label(*language, &name_of(*language)))).collect();
    // EN and RU are the names of the AutoHotkey version, which knows only these two for a text.
    let text_name = |language: u16| match language {
        0x0409 => "EN".to_string(),
        0x0419 => "RU".to_string(),
        other => layout_name(u32::from(other)),
    };
    Layouts { keyboard: list(|language| layout_name(u32::from(language))), text: list(text_name), voices: Vec::new() }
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

/// The control with the keyboard focus, when the active program tells it.
pub(crate) fn focused_control() -> Option<Hwnd> {
    active_thread().map(|info| info.focus).filter(|focus| *focus != 0)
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

    fn signs(&self, language: u16) -> Vec<[Option<char>; 2]> {
        let Some(layout) = loaded_layouts().into_iter().find(|layout| (*layout & 0xFFFF) as u16 == language) else { return Vec::new() };
        SIGN_KEYS.into_iter().flatten().chain([EXTRA_KEY]).map(|scan| [sign_of(scan, false, layout), sign_of(scan, true, layout)]).collect()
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

    /// Only for the layouts that this computer has.
    #[test]
    fn the_keys_of_a_loaded_layout_have_their_signs() {
        let languages: Vec<u16> = loaded_layouts().into_iter().map(|layout| (layout & 0xFFFF) as u16).collect();
        for (language, plain, shifted) in [(0x0409, "`1234567890-=qwertyuiop[]asdfghjkl;'\\zxcvbnm,./\\", "~!@#$%^&*()_+QWERTYUIOP{}ASDFGHJKL:\"|ZXCVBNM<>?|"), (0x0419, "ё1234567890-=йцукенгшщзхъфывапролджэ\\ячсмитьбю.\\", "Ё!\"№;%:?*()_+ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭ/ЯЧСМИТЬБЮ,/")] {
            if languages.iter().filter(|known| **known == language).count() == 1 {
                let signs = WindowsLayouts.signs(language);
                let row = |shift: usize| signs.iter().map(|key| key[shift].unwrap_or('-')).collect::<String>();
                assert_eq!((row(0).as_str(), row(1).as_str()), (plain, shifted));
            }
        }
        assert!(WindowsLayouts.signs(0).is_empty());
    }

    #[test]
    fn the_native_structure_has_the_size_of_windows() {
        if cfg!(target_pointer_width = "64") {
            assert_eq!(std::mem::size_of::<GuiThreadInfo>(), 72);
        }
    }
}
