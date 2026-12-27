//! The color of a window on Windows: the color that the user gave to its program in `window-colors.ini`, else the main color of its icon.
//! The rules are in `haribol_core::window_color`. The dock and the stash handles use it. The menus of a dock icon and of a stash handle change the file, as the AutoHotkey version does.

use crate::workspace_windows::{open_windows, read_window, WindowsReader, WindowsWorkspaceWindows};
use haribol_core::json::Json;
use haribol_core::png::png_address;
use haribol_core::window_color::{colors_json, from_icon, open_programs, parse_rules, save_rule_from, saved_colors, NO_ICON};
use haribol_core::window_patterns::WindowReader;
use haribol_core::workspaces::WorkspaceWindows;
use haribol_core::WindowId;
use std::cell::RefCell;
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};

const ICON_SIZE: i32 = 48;
/// The size of an icon in the settings page.
const PAGE_ICON: i32 = 32;

thread_local! {
    /// The colors that icons gave, by program name. One list for each thread that asks.
    static ICON_COLORS: RefCell<HashMap<String, u32>> = RefCell::new(HashMap::new());
}

/// 0xRRGGBB. `file` is `window-colors.ini`; it is small, and the user can change a color at any time, so each call reads it.
pub fn color_of(file: &Path, id: WindowId) -> u32 {
    let program = WindowsWorkspaceWindows::default().app_of(id).split('|').next().unwrap_or_default().to_lowercase();
    let rules = std::fs::read_to_string(file).map(|text| parse_rules(&text)).unwrap_or_default();
    if let Some(color) = rules.get(&program) {
        return *color;
    }
    ICON_COLORS.with(|colors| *colors.borrow_mut().entry(program).or_insert_with(|| crate::paint::icon_pixels(crate::dock_window::icon_of(id), ICON_SIZE).map_or(NO_ICON, |pixels| from_icon(&pixels))))
}

/// Counts the changes of the file by this program. A thread that shows colors reads them again when the number is new.
pub static CHANGES: AtomicU64 = AtomicU64::new(0);

const CC_RGBINIT: u32 = 0x1;
const CC_FULLOPEN: u32 = 0x2;

/// CHOOSECOLORW.
#[repr(C)]
struct ChooseColor {
    size: u32,
    owner: isize,
    instance: isize,
    /// 0x00BBGGRR.
    result: u32,
    custom_colors: *mut u32,
    flags: u32,
    custom_data: isize,
    hook: *const std::ffi::c_void,
    template_name: *const u16,
}

#[link(name = "comdlg32")]
extern "system" {
    fn ChooseColorW(request: *mut ChooseColor) -> i32;
}

fn program_of(id: WindowId) -> String {
    WindowsWorkspaceWindows::default().app_of(id).split('|').next().unwrap_or_default().to_lowercase()
}

/// The color of the program of the window comes from its icon: the user gave it no color.
pub fn is_auto(file: &Path, id: WindowId) -> bool {
    let rules = std::fs::read_to_string(file).map(|text| parse_rules(&text)).unwrap_or_default();
    !rules.contains_key(&program_of(id))
}

/// Gives the program of the window a color, or with None the color of its icon again.
pub fn set(file: &Path, id: WindowId, color: Option<u32>) -> Result<(), String> {
    let program = program_of(id);
    if program.is_empty() {
        return Err("the window has no program name, so its color is not saved".to_string());
    }
    save(file, &program, color, false)
}

/// Gives the program of the window a color that the user picked from the picture of the window.
pub fn set_picked(file: &Path, id: WindowId, color: u32) -> Result<(), String> {
    let program = program_of(id);
    if program.is_empty() {
        return Err("the window has no program name, so its color is not saved".to_string());
    }
    save(file, &program, Some(color), true)
}

/// Gives a program a color by its name in lower case, also without an open window.
pub fn set_program(file: &Path, program: &str, color: Option<u32>) -> Result<(), String> {
    save(file, program, color, false)
}

/// The number, the program, the title and the minimized state of each open window, the front one first.
fn windows() -> impl Iterator<Item = (WindowId, String, String, bool)> {
    open_windows().into_iter().map(|id| (id, WindowsReader.program(id), WindowsReader.title(id), read_window(id).minimized))
}

/// The programs with their colors and icons for the settings page. It asks each window for its icon, so call it on a thread that may wait.
pub fn page_rows(file: &Path) -> Json {
    let saved = std::fs::read_to_string(file).map(|text| saved_colors(&text)).unwrap_or_default();
    colors_json(&open_programs(windows()), &saved, |window| (color_of(file, window), crate::paint::icon_pixels(crate::dock_window::icon_of(window), PAGE_ICON).and_then(|pixels| png_address(PAGE_ICON as u32, PAGE_ICON as u32, &pixels)).unwrap_or_default()))
}

/// The front window of a program that shows its content, for the color pick.
pub fn window_to_pick(program: &str) -> Result<WindowId, String> {
    let open = open_programs(windows()).into_iter().find(|entry| entry.program == program).ok_or_else(|| format!("No window of {program} is open."))?;
    open.picked_from.ok_or_else(|| format!("The windows of {program} are minimized. Restore one to pick a color from it."))
}

/// The file is written whole to a new file that then takes the place of the old one. A file that is there but cannot be read stays as it is, or the colors of all other programs would be lost.
fn save(file: &Path, program: &str, color: Option<u32>, is_picked: bool) -> Result<(), String> {
    let old = match std::fs::read_to_string(file) {
        Ok(text) => text,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(error) => return Err(format!("cannot read {}, so the color is not saved: {error}", file.display())),
    };
    let text = save_rule_from(&old, program, color, is_picked);
    let fresh = file.with_extension("ini.new");
    std::fs::write(&fresh, text).and_then(|()| std::fs::rename(&fresh, file)).map_err(|error| format!("cannot write {}: {error}", file.display()))?;
    CHANGES.fetch_add(1, Ordering::Relaxed);
    Ok(())
}

pub(crate) fn swap(color: u32) -> u32 {
    (color & 0xFF) << 16 | color & 0xFF00 | (color >> 16) & 0xFF
}

/// The color dialog of Windows in its own thread, so nothing waits for it. A chosen color becomes the color of the program of the window, and `done` runs.
pub fn choose(file: &Path, id: WindowId, done: impl FnOnce() + Send + 'static) {
    let (file, start) = (file.to_path_buf(), color_of(file, id));
    std::thread::spawn(move || {
        let mut custom = [0x00FF_FFFFu32; 16];
        let mut request = ChooseColor { size: std::mem::size_of::<ChooseColor>() as u32, owner: 0, instance: 0, result: swap(start), custom_colors: custom.as_mut_ptr(), flags: CC_RGBINIT | CC_FULLOPEN, custom_data: 0, hook: std::ptr::null(), template_name: std::ptr::null() };
        if unsafe { ChooseColorW(&mut request) } == 0 {
            return;
        }
        match set(&file, id, Some(swap(request.result))) {
            Ok(()) => done(),
            Err(problem) => haribol_core::log::warning("core", &problem),
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_color_goes_into_the_file_and_an_unreadable_file_stays() {
        let file = std::env::temp_dir().join(format!("haribol-window-colors-test-{}.ini", std::process::id()));
        save(&file, "a.exe", Some(0x11_2233), false).unwrap();
        save(&file, "b.exe", Some(0x44_5566), true).unwrap();
        save(&file, "a.exe", None, false).unwrap();
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "b.exe=445566 picked\n");
        assert!(!file.with_extension("ini.new").exists());
        // Not UTF-8.
        std::fs::write(&file, [0xFF, 0xFE, 0x61]).unwrap();
        assert!(save(&file, "a.exe", Some(1), false).is_err());
        assert_eq!(std::fs::read(&file).unwrap(), [0xFF, 0xFE, 0x61]);
        std::fs::remove_file(&file).unwrap();
    }

    #[test]
    fn the_color_dialog_structure_has_the_size_that_windows_wants() {
        assert_eq!(std::mem::size_of::<ChooseColor>(), 72);
        assert_eq!((swap(0x0011_2233), swap(swap(0x00AB_CDEF))), (0x0033_2211, 0x00AB_CDEF));
    }
}
