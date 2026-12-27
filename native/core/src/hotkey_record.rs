//! The record of a hotkey for the settings window: the user presses the keys, and each press gives the text of the hotkey. It follows `includes/HotkeyRecorder.ahk`.
//! The engine (`input.rs`) gives the events, so there is no second hook.

use crate::input::KeyEvent;
use crate::json::Json;
use crate::keys::{Key, ModifierKind};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RecordOptions {
    pub has_mouse: bool,
    /// `<^` and `>^` in place of `^`.
    pub has_sides: bool,
    /// Modifier keys without another key are a result too, also when one of them goes up.
    pub is_modifiers_only: bool,
}

impl RecordOptions {
    /// The options as the page sends them. Without `mouse` the mouse counts.
    pub fn read(text: &str) -> RecordOptions {
        let options = Json::parse(text).unwrap_or(Json::Null);
        let flag = |name: &str| options.get(name).map(|value| value.bool().unwrap_or_else(|| value.number().is_some_and(|number| number != 0.0)));
        RecordOptions { has_mouse: flag("mouse").unwrap_or(true), has_sides: flag("lrModifiers").unwrap_or(false), is_modifiers_only: flag("markOnly").unwrap_or(false) }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Recorded {
    /// The text for the config, for example `<^F8`.
    pub raw: String,
    /// The text for the user, for example `LCtrl + F8`.
    pub display: String,
}

pub struct Recording {
    options: RecordOptions,
    modifiers: Vec<Key>,
    has_key: bool,
    pub last: Recorded,
}

fn shown_name(key: Key) -> String {
    let name = key.name();
    match name.as_str() {
        "LButton" => "Mouse Left",
        "RButton" => "Mouse Right",
        "MButton" => "Mouse Middle",
        "WheelUp" => "Mouse Wheel Up",
        "WheelDown" => "Mouse Wheel Down",
        "WheelLeft" => "Mouse Wheel Left",
        "WheelRight" => "Mouse Wheel Right",
        "XButton1" => "Mouse Button 4",
        "XButton2" => "Mouse Button 5",
        other => other,
    }
    .to_string()
}

impl Recording {
    pub fn new(options: RecordOptions) -> Recording {
        Recording { options, modifiers: Vec::new(), has_key: false, last: Recorded::default() }
    }

    /// The text of the modifier keys that are down, with this key after them.
    fn text(&self, key: Option<Key>) -> Recorded {
        let (mut raw, mut names) = (String::new(), Vec::new());
        for (kind, sign, name) in [(ModifierKind::Ctrl, '^', "Ctrl"), (ModifierKind::Alt, '!', "Alt"), (ModifierKind::Shift, '+', "Shift"), (ModifierKind::Win, '#', "Win")] {
            let sides: Vec<bool> = [true, false].into_iter().filter(|left| self.modifiers.contains(&Key::modifier(kind, *left))).collect();
            if !self.options.has_sides && !sides.is_empty() {
                raw.push(sign);
                names.push(name.to_string());
            } else {
                for left in sides {
                    raw.extend([if left { '<' } else { '>' }, sign]);
                    names.push(format!("{}{name}", if left { 'L' } else { 'R' }));
                }
            }
        }
        if let Some(key) = key {
            raw.push_str(&key.name());
            names.push(shown_name(key));
        }
        Recorded { raw, display: names.join(" + ") }
    }

    /// `logical` is the key that the programs get for this key. The answer is the new text, or None when the event changes nothing.
    pub fn on_event(&mut self, event: KeyEvent, logical: Key) -> Option<Recorded> {
        if event.key.is_sided_modifier() {
            self.modifiers.retain(|key| *key != event.key);
            if event.pressed {
                self.modifiers.push(event.key);
            } else if !self.options.is_modifiers_only || self.has_key || self.modifiers.is_empty() {
                return None;
            }
            self.last = self.text(None);
        } else {
            if !event.pressed || (event.key.is_mouse() && !self.options.has_mouse) {
                return None;
            }
            self.has_key = true;
            self.last = self.text(Some(logical));
        }
        Some(self.last.clone())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn record(options: RecordOptions, events: &[&str]) -> Vec<String> {
        let mut recording = Recording::new(options);
        let mut texts = Vec::new();
        for event in events {
            let (pressed, name) = (!event.starts_with('-'), event.trim_start_matches('-'));
            let key = Key::from_name(name).unwrap();
            if let Some(recorded) = recording.on_event(KeyEvent { key, pressed }, key) {
                texts.push(format!("{} = {}", recorded.raw, recorded.display));
            }
        }
        texts
    }

    #[test]
    fn each_press_gives_the_text_of_the_hotkey() {
        let options = RecordOptions { has_mouse: true, ..RecordOptions::default() };
        assert_eq!(record(options, &["RCtrl", "LShift", "a", "-a", "-LShift", "WheelUp"]), ["^ = Ctrl", "^+ = Ctrl + Shift", "^+A = Ctrl + Shift + A", "^WheelUp = Ctrl + Mouse Wheel Up"]);
        assert_eq!(record(RecordOptions::default(), &["LButton"]).len(), 0);
    }

    #[test]
    fn sides_and_modifiers_alone_are_wanted_options() {
        let options = RecordOptions { has_sides: true, is_modifiers_only: true, ..RecordOptions::default() };
        assert_eq!(record(options, &["RAlt", "LCtrl", "-LCtrl", "-RAlt"]), [">! = RAlt", "<^>! = LCtrl + RAlt", ">! = RAlt"]);
        assert_eq!(RecordOptions::read("{\"keyboard\":true,\"mouse\":false,\"joystick\":false,\"lrModifiers\":true,\"markOnly\":true}"), options);
        assert_eq!(RecordOptions::read(""), RecordOptions { has_mouse: true, ..RecordOptions::default() });
    }
}
