//! What a click or a wheel step on the icon of Haribol in the tray does. It follows `includes/TrayIconActions.ahk`.
//! Each pair of a held modifier and a gesture is one setting of `[GENERAL]`, for example `TrayDoubleClick` or `TrayCtrlWheelUp`. A value is `none`, `settings`, `overview`, or an action text as in `[HOTKEYS]`.

use crate::config::Ini;
use std::collections::BTreeMap;

/// The name of a modifier in a setting, and its sign in a hotkey.
const MODIFIERS: [(&str, &str); 5] = [("", ""), ("Ctrl", "^"), ("Shift", "+"), ("Alt", "!"), ("Win", "#")];
const GESTURES: [&str; 5] = ["Click", "DoubleClick", "MiddleClick", "WheelUp", "WheelDown"];

/// The actions by the name of their setting. A setting that does nothing is not in the map.
pub type IconActions = BTreeMap<String, String>;

pub fn read(ini: &Ini) -> IconActions {
    let names = MODIFIERS.iter().flat_map(|(modifier, _)| GESTURES.iter().map(move |gesture| format!("Tray{modifier}{gesture}")));
    names.filter_map(|name| {
        let default = match name.as_str() {
            "TrayClick" => "overview",
            "TrayDoubleClick" => "settings",
            _ => "none",
        };
        let action = ini.get("GENERAL", &name).unwrap_or(default).trim().to_string();
        (!action.is_empty() && action != "none").then_some((name, action))
    }).collect()
}

/// The wheel hotkeys that the icon needs, each with its action. Windows sends no wheel messages to an icon of the tray.
pub fn wheel_hotkeys(actions: &IconActions) -> Vec<(String, String)> {
    let pairs = MODIFIERS.iter().flat_map(|(modifier, sign)| ["WheelUp", "WheelDown"].map(|gesture| (format!("Tray{modifier}{gesture}"), format!("{sign}{gesture}"))));
    pairs.filter_map(|(name, hotkey)| actions.get(&name).map(|action| (hotkey, action.clone()))).collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum IconMouse {
    LeftDown,
    LeftDoubleClick,
    LeftUp,
    MiddleUp,
}

/// Finds the action of the clicks. Windows sends down, up, double click, up. An action runs after the button is up, so the taskbar does not take the focus back.
#[derive(Debug, Default)]
pub struct IconClicks {
    double: Option<String>,
    /// A single click that waits, because a second click can follow, and the time when it runs.
    pending: Option<(String, u64)>,
}

impl IconClicks {
    /// `held` has the names of the modifiers that are down. Two or more do nothing. Returns the action to run now.
    pub fn on_mouse(&mut self, mouse: IconMouse, held: &[&str], actions: &IconActions, now: u64, double_click_ms: u64) -> Option<String> {
        let action_of = |gesture: &str| (held.len() < 2).then(|| actions.get(&format!("Tray{}{gesture}", held.first().unwrap_or(&""))).cloned()).flatten();
        match mouse {
            IconMouse::LeftDown => self.double = None,
            IconMouse::LeftDoubleClick => {
                self.double = action_of("DoubleClick");
                if self.double.is_some() {
                    self.pending = None;
                }
            }
            IconMouse::LeftUp => {
                if let Some(action) = self.double.take() {
                    return Some(action);
                }
                let action = action_of("Click")?;
                // Only a double click with an action of its own makes the single click wait.
                if action_of("DoubleClick").is_none() {
                    return Some(action);
                }
                self.pending = Some((action, now + double_click_ms));
            }
            IconMouse::MiddleUp => return action_of("MiddleClick"),
        }
        None
    }

    /// The single click whose wait is over.
    pub fn due(&mut self, now: u64) -> Option<String> {
        self.pending.take_if(|(_, time)| *time <= now).map(|(action, _)| action)
    }

    /// How long the waiting click still waits.
    pub fn wait(&self, now: u64) -> Option<u64> {
        self.pending.as_ref().map(|(_, time)| time.saturating_sub(now))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_settings_have_defaults_and_none_is_no_action() {
        let actions = read(&Ini::parse("[GENERAL]\nTrayClick=none\nTrayCtrlWheelUp=VolumeUp()\nTrayWheelDown= VolumeDown() \n"));
        assert_eq!(actions.iter().map(|(name, action)| (name.as_str(), action.as_str())).collect::<Vec<_>>(), [("TrayCtrlWheelUp", "VolumeUp()"), ("TrayDoubleClick", "settings"), ("TrayWheelDown", "VolumeDown()")]);
        assert_eq!(wheel_hotkeys(&actions), [("WheelDown".to_string(), "VolumeDown()".to_string()), ("^WheelUp".to_string(), "VolumeUp()".to_string())]);
        assert_eq!(read(&Ini::parse("")).get("TrayClick").map(String::as_str), Some("overview"));
    }

    #[test]
    fn a_click_waits_for_a_double_click_only_when_that_does_something() {
        let mut actions = read(&Ini::parse("[GENERAL]\nTrayShiftClick=Lock()\nTrayMiddleClick=Mute()\n"));
        let mut clicks = IconClicks::default();
        let mouse = |clicks: &mut IconClicks, mouse, held: &[&str], now, actions: &IconActions| clicks.on_mouse(mouse, held, actions, now, 500);
        assert_eq!((mouse(&mut clicks, IconMouse::LeftDown, &[], 0, &actions), mouse(&mut clicks, IconMouse::LeftUp, &[], 50, &actions)), (None, None));
        assert_eq!((clicks.wait(100), clicks.due(549), clicks.due(550), clicks.due(600)), (Some(450), None, Some("overview".to_string()), None));
        // A double click takes the waiting click away.
        for (event, now) in [(IconMouse::LeftDown, 1000), (IconMouse::LeftUp, 1050), (IconMouse::LeftDoubleClick, 1200)] {
            assert_eq!(mouse(&mut clicks, event, &[], now, &actions), None);
        }
        assert_eq!((mouse(&mut clicks, IconMouse::LeftUp, &[], 1250, &actions).as_deref(), clicks.due(9000)), (Some("settings"), None));
        assert_eq!(mouse(&mut clicks, IconMouse::LeftUp, &["Shift"], 2000, &actions).as_deref(), Some("Lock()"), "no double click with Shift, so no wait");
        assert_eq!((mouse(&mut clicks, IconMouse::MiddleUp, &[], 3000, &actions).as_deref(), mouse(&mut clicks, IconMouse::MiddleUp, &["Ctrl", "Alt"], 3000, &actions)), (Some("Mute()"), None));
        actions.remove("TrayDoubleClick");
        assert_eq!(mouse(&mut clicks, IconMouse::LeftUp, &[], 4000, &actions).as_deref(), Some("overview"));
    }
}
