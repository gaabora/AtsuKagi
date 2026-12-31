//! The portable part of Haribol: the windows it knows, the hotkey engine, the action text, the modules and the config text.
//! No operating system call belongs here.

pub mod action_text;
pub mod actions;
pub mod ahk_literals;
pub mod admin_move;
pub mod auto_layout;
pub mod automations;
pub mod border;
pub mod brightness;
pub mod clipboard;
pub mod clipboard_files;
pub mod clipboard_host;
pub mod clipboard_views;
pub mod config;
pub mod control_surface;
pub mod cron;
pub mod descriptions;
pub mod device_bindings;
pub mod device_gestures;
pub mod device_host;
pub mod device_input;
pub mod device_own_keys;
pub mod device_k20;
pub mod device_profile;
pub mod device_protection;
pub mod device_sessions;
pub mod dock;
pub mod drag;
pub mod feedback;
pub mod general;
pub mod guard;
pub mod hot_corners;
pub mod hotkey;
pub mod hotkey_exclusions;
pub mod hotkey_modes;
pub mod gamepad;
pub mod hotkey_record;
pub mod hotkey_settings;
pub mod icon_file;
pub mod input;
pub mod islands;
pub mod json;
pub mod key_hints;
pub mod key_history;
pub mod speech;
pub mod keys;
pub mod log;
pub mod map_drag;
pub mod metrics;
pub mod notice;
pub mod options;
pub mod overview;
pub mod png;
pub mod program_search;
pub mod programs;
pub mod programs_page;
pub mod quick;
pub mod regex;
pub mod rachana;
pub mod resize_dialog;
pub mod runtime;
pub mod search_use;
pub mod sensitive_text;
pub mod settings_page;
pub mod settings_window;
pub mod shape;
pub mod snap;
pub mod sounds;
pub mod stash;
pub mod window_color;
pub mod window_lists;
pub mod window_patterns;
pub mod swap_rules;
pub mod text_layout;
pub mod text_gate;
pub mod text_locale;
pub mod theme_files;
pub mod touch;
pub mod tray;
pub mod tray_clicks;
pub mod tray_icons;
pub mod window_actions;
pub mod workspaces;

use std::collections::HashMap;

pub type WindowId = u64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub left: i32,
    pub top: i32,
    pub width: i32,
    pub height: i32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WindowState {
    pub id: WindowId,
    pub owner: WindowId,
    pub root_owner: WindowId,
    pub process_id: u32,
    pub title: String,
    pub frame: Option<Rect>,
    pub visible: bool,
    pub minimized: bool,
    pub maximized: bool,
    pub topmost: bool,
    pub cloaked: bool,
    pub responsive: bool,
}

/// Each operating system has its own reader.
pub trait WindowReader {
    /// All top-level windows, the top one first.
    fn read_all(&self) -> Vec<WindowState>;
    /// One window, or None when it is closed.
    fn read_window(&self, id: WindowId) -> Option<WindowState>;
}

/// The windows in memory. One full read fills it, then each window event refreshes one window.
#[derive(Default)]
pub struct WindowTable {
    windows: HashMap<WindowId, WindowState>,
}

impl WindowTable {
    pub fn load(&mut self, windows: Vec<WindowState>) {
        self.windows = windows.into_iter().map(|window| (window.id, window)).collect();
    }

    /// Store the new state of one window. None removes it. Returns true when something changed.
    pub fn refresh(&mut self, id: WindowId, state: Option<WindowState>) -> bool {
        match state {
            Some(state) => self.windows.insert(id, state.clone()).as_ref() != Some(&state),
            None => self.windows.remove(&id).is_some(),
        }
    }

    pub fn contains(&self, id: WindowId) -> bool {
        self.windows.contains_key(&id)
    }

    pub fn len(&self) -> usize {
        self.windows.len()
    }

    pub fn is_empty(&self) -> bool {
        self.windows.is_empty()
    }

    /// Compare the table with a fresh read. Returns the window and the name of each field that is out of date.
    pub fn differences(&self, fresh: &[WindowState]) -> Vec<(WindowId, &'static str)> {
        let mut found = Vec::new();
        for now in fresh {
            let Some(known) = self.windows.get(&now.id) else {
                found.push((now.id, "missing"));
                continue;
            };
            let fields = [
                ("owner", known.owner == now.owner && known.root_owner == now.root_owner),
                ("process", known.process_id == now.process_id),
                ("title", known.title == now.title),
                ("frame", known.frame == now.frame),
                ("visible", known.visible == now.visible),
                ("minimized", known.minimized == now.minimized),
                ("maximized", known.maximized == now.maximized),
                ("topmost", known.topmost == now.topmost),
                ("cloaked", known.cloaked == now.cloaked),
                ("responsive", known.responsive == now.responsive),
            ];
            found.extend(fields.iter().filter(|(_, same)| !same).map(|(name, _)| (now.id, *name)));
        }
        let closed = self.windows.keys().filter(|id| !fresh.iter().any(|window| window.id == **id));
        found.extend(closed.map(|id| (*id, "closed")));
        found
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn window(id: WindowId, left: i32) -> WindowState {
        WindowState {
            id,
            owner: 0,
            root_owner: id,
            process_id: 7,
            title: "Editor".into(),
            frame: Some(Rect { left, top: 0, width: 800, height: 600 }),
            visible: true,
            minimized: false,
            maximized: false,
            topmost: false,
            cloaked: false,
            responsive: true,
        }
    }

    #[test]
    fn an_event_refreshes_one_window() {
        let mut table = WindowTable::default();
        table.load(vec![window(1, 0), window(2, 0)]);
        assert!(!table.refresh(1, Some(window(1, 0))), "the same state is no change");
        assert!(table.refresh(1, Some(window(1, 50))));
        assert!(table.differences(&[window(1, 50), window(2, 0)]).is_empty());
    }

    #[test]
    fn a_closed_window_leaves_the_table_once() {
        let mut table = WindowTable::default();
        table.load(vec![window(1, 0)]);
        assert!(table.refresh(1, None) && !table.refresh(1, None) && table.is_empty());
    }

    #[test]
    fn differences_name_the_old_field_and_unknown_or_closed_windows() {
        let mut table = WindowTable::default();
        table.load(vec![window(1, 0), window(2, 0)]);
        let found = table.differences(&[window(1, 90), window(3, 0)]);
        assert_eq!(found, vec![(1, "frame"), (3, "missing"), (2, "closed")]);
    }
}
