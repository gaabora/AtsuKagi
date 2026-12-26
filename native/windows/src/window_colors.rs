//! The color of a window on Windows: the color that the user gave to its program in `window-colors.ini`, else the main color of its icon.
//! The rules are in `haribol_core::window_color`. The dock and the stash handles use it. The core only reads the file; the AutoHotkey version writes it.

use crate::workspace_windows::WindowsWorkspaceWindows;
use haribol_core::window_color::{from_icon, parse_rules, NO_ICON};
use haribol_core::workspaces::WorkspaceWindows;
use haribol_core::WindowId;
use std::cell::RefCell;
use std::collections::HashMap;
use std::path::Path;

const ICON_SIZE: i32 = 48;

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
