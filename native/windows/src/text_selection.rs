//! The selected text of the program that has the keyboard, through the clipboard: Ctrl+C reads it and Ctrl+V puts new text there.
//! It follows `_getSelectedText` and `_putText` of `plugins/TextLocaleManager.ahk`. The text of the clipboard comes back after each step; a picture or files in the clipboard do not come back, because only text is kept.

#![allow(non_snake_case)]

use crate::api::*;
use crate::input::send_chord;
use crate::window_api::{GetClassNameW, GetForegroundWindow};
use haribol_core::keys::Key;
use haribol_core::text_locale::{is_whole_line, TextSelection};
use std::cell::RefCell;
use std::time::{Duration, Instant};

const CF_UNICODETEXT: u32 = 13;
const GMEM_MOVEABLE: u32 = 2;
/// A program has this much time to put the selected text into the clipboard.
const COPY_WAIT: Duration = Duration::from_secs(1);
/// A program has this much time to read the new text before the old text comes back.
const PASTE_WAIT: Duration = Duration::from_millis(100);
/// These editors copy the whole line when nothing is selected.
const LINE_COPY_PROGRAMS: [&str; 4] = ["Code.exe", "Code - Insiders.exe", "VSCodium.exe", "Cursor.exe"];

#[link(name = "user32")]
extern "system" {
    fn OpenClipboard(owner: Hwnd) -> i32;
    fn CloseClipboard() -> i32;
    fn EmptyClipboard() -> i32;
    fn GetClipboardData(format: u32) -> isize;
    fn SetClipboardData(format: u32, memory: isize) -> isize;
    fn GetClipboardSequenceNumber() -> u32;
}

#[link(name = "kernel32")]
extern "system" {
    fn GlobalAlloc(flags: u32, bytes: usize) -> isize;
    fn GlobalLock(memory: isize) -> *mut u16;
    fn GlobalUnlock(memory: isize) -> i32;
    fn GlobalFree(memory: isize) -> isize;
}

/// Another program can hold the clipboard for a moment.
fn open() -> Result<(), String> {
    let started = Instant::now();
    while unsafe { OpenClipboard(0) } == 0 {
        if started.elapsed() > Duration::from_millis(300) {
            return Err("another program holds the clipboard".to_string());
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    Ok(())
}

/// The text of the clipboard. None when it has no text.
fn read_text() -> Result<Option<String>, String> {
    open()?;
    let text = unsafe {
        let memory = GetClipboardData(CF_UNICODETEXT);
        let units = if memory == 0 { std::ptr::null_mut() } else { GlobalLock(memory) };
        let text = (!units.is_null()).then(|| {
            let length = (0..).take_while(|place| *units.add(*place) != 0).count();
            String::from_utf16_lossy(std::slice::from_raw_parts(units, length))
        });
        if !units.is_null() {
            GlobalUnlock(memory);
        }
        CloseClipboard();
        text
    };
    Ok(text)
}

/// Puts text into the clipboard. None makes it empty.
fn write_text(text: Option<&str>) -> Result<(), String> {
    open()?;
    unsafe {
        EmptyClipboard();
        let mut result = Ok(());
        if let Some(text) = text {
            let units: Vec<u16> = text.encode_utf16().chain(std::iter::once(0)).collect();
            let memory = GlobalAlloc(GMEM_MOVEABLE, units.len() * 2);
            let target = if memory == 0 { std::ptr::null_mut() } else { GlobalLock(memory) };
            if target.is_null() {
                result = Err("Windows gave no memory for the clipboard".to_string());
            } else {
                std::ptr::copy_nonoverlapping(units.as_ptr(), target, units.len());
                GlobalUnlock(memory);
                // The clipboard owns the memory after this call.
                if SetClipboardData(CF_UNICODETEXT, memory) == 0 {
                    GlobalFree(memory);
                    result = Err("Windows did not take the text for the clipboard".to_string());
                }
            }
        }
        CloseClipboard();
        result
    }
}

fn key(name: &str) -> Result<Key, String> {
    Key::from_name(name).ok_or_else(|| format!("the core has no key {name}"))
}

/// The selection of Windows programs. `no_copy_classes`: the window classes that must not get Ctrl+C, for example a console, where it stops the running program.
pub struct WindowsSelection {
    no_copy_classes: RefCell<Vec<String>>,
}

impl WindowsSelection {
    /// Reads the list `NoCtrlCHotkey` of the config: entries such as `class:ConsoleWindowClass`, divided by commas. Entries of other kinds are left out.
    pub fn new(list: &str) -> WindowsSelection {
        let selection = WindowsSelection { no_copy_classes: RefCell::default() };
        selection.set_list(list);
        selection
    }

    /// The list has a new text.
    pub fn set_list(&self, list: &str) {
        *self.no_copy_classes.borrow_mut() = list.split(',').filter_map(|entry| entry.trim().strip_prefix("class:")).map(|class| class.trim().to_string()).filter(|class| !class.is_empty()).collect();
    }

    fn class_of(window: Hwnd) -> String {
        let mut name = [0u16; 256];
        let length = unsafe { GetClassNameW(window, name.as_mut_ptr(), name.len() as i32) }.max(0) as usize;
        String::from_utf16_lossy(&name[..length])
    }
}

impl TextSelection for WindowsSelection {
    fn copy(&self) -> Result<String, String> {
        let window = unsafe { GetForegroundWindow() };
        let class = Self::class_of(window);
        if self.no_copy_classes.borrow().iter().any(|blocked| blocked.eq_ignore_ascii_case(&class)) {
            return Ok(String::new());
        }
        let backup = read_text()?;
        write_text(None)?;
        let before = unsafe { GetClipboardSequenceNumber() };
        send_chord(key("LCtrl")?, key("c")?)?;
        let started = Instant::now();
        while unsafe { GetClipboardSequenceNumber() } == before && started.elapsed() < COPY_WAIT {
            std::thread::sleep(Duration::from_millis(10));
        }
        let selected = read_text().unwrap_or_default().unwrap_or_default();
        write_text(backup.as_deref())?;
        // No selection in such an editor: the text is the whole line, and the user did not choose it.
        let app = haribol_core::workspaces::WorkspaceWindows::app_of(&crate::workspace_windows::WindowsWorkspaceWindows::default(), window as haribol_core::WindowId);
        let program = app.split('|').next().unwrap_or_default().to_string();
        if is_whole_line(&selected) && LINE_COPY_PROGRAMS.iter().any(|name| name.eq_ignore_ascii_case(&program)) {
            return Ok(String::new());
        }
        Ok(selected)
    }

    fn paste(&self, text: &str) -> Result<(), String> {
        let backup = read_text()?;
        std::thread::sleep(Duration::from_millis(20));
        write_text(Some(text))?;
        let sent = send_chord(key("LCtrl")?, key("v")?);
        std::thread::sleep(PASTE_WAIT);
        write_text(backup.as_deref())?;
        sent
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_list_of_the_config_gives_the_window_classes() {
        assert_eq!(WindowsSelection::new("class:ConsoleWindowClass, class:PuTTY, exe:REAPER.exe, ").no_copy_classes.take(), ["ConsoleWindowClass", "PuTTY"]);
    }
}
