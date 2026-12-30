//! The record of a hotkey for the settings window: the user presses the keys, and each press gives the text of the hotkey. It follows `includes/HotkeyRecorder.ahk`.
//! The engine (`input.rs`) gives the events, so there is no second hook.

use crate::input::KeyEvent;
use crate::json::Json;
use crate::keys::{Key, ModifierKind};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RecordOptions {
    pub has_mouse: bool,
    pub has_gamepad: bool,
    /// `<^` and `>^` in place of `^`.
    pub has_sides: bool,
    /// Modifier keys without another key are a result too, also when one of them goes up.
    pub is_modifiers_only: bool,
}

impl RecordOptions {
    /// The options as the page sends them. Without `mouse` the mouse counts, and without `joystick` the gamepads.
    pub fn read(text: &str) -> RecordOptions {
        let options = Json::parse(text).unwrap_or(Json::Null);
        let flag = |name: &str| options.get(name).map(|value| value.bool().unwrap_or_else(|| value.number().is_some_and(|number| number != 0.0)));
        RecordOptions { has_mouse: flag("mouse").unwrap_or(true), has_gamepad: flag("joystick").unwrap_or(true), has_sides: flag("lrModifiers").unwrap_or(false), is_modifiers_only: flag("markOnly").unwrap_or(false) }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Recorded {
    /// The text for the config, for example `<^F8`.
    pub raw: String,
    /// The text for the user, for example `LCtrl + F8`.
    pub display: String,
    /// The combination is complete, and the page stops the recording. Other texts only show the keys that are held now, and can be empty.
    pub is_final: bool,
}

pub struct Recording {
    options: RecordOptions,
    modifiers: Vec<Key>,
    has_key: bool,
    /// The modifiers at the last modifier press: the result of modifiers alone.
    held: Recorded,
    pub last: Recorded,
}

fn shown_name(key: Key) -> String {
    let name = key.name();
    if let Some((pad, button)) = name.split_once("Joy").filter(|_| key.is_gamepad()) {
        // As `humanizeKeyName` of the settings window says it.
        return match button.strip_suffix("Min").map(|axis| (axis, "Low")).or(button.strip_suffix("Max").map(|axis| (axis, "High"))) {
            Some((axis, end)) => format!("Gamepad {pad} Axis {axis} {end}"),
            None => match (button.strip_prefix("Pad"), button.strip_prefix("Stick")) {
                (Some(direction), _) => format!("Gamepad {pad} D-Pad {direction}"),
                (_, Some(direction)) => format!("Gamepad {pad} Stick {direction}"),
                _ => format!("Gamepad {pad} Button {button}"),
            },
        };
    }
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
        Recording { options, modifiers: Vec::new(), has_key: false, held: Recorded::default(), last: Recorded::default() }
    }

    pub(crate) fn wants_gamepad(&self) -> bool {
        self.options.has_gamepad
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
        Recorded { raw, display: names.join(" + "), is_final: key.is_some() }
    }

    /// `logical` is the key that the programs get for this key. The answer is the new text, or None when the event changes nothing.
    /// A modifier press or release shows the modifiers that are held now. The first other key is final. With modifiers alone, the release of the last modifier is final and gives the modifiers that were held together.
    /// The left and right mouse buttons are never recorded: they click the buttons of the window, for example Cancel. The mini keyboard of the page chooses them.
    pub fn on_event(&mut self, event: KeyEvent, logical: Key) -> Option<Recorded> {
        if event.key.is_sided_modifier() {
            let was_held = self.modifiers.contains(&event.key);
            if event.pressed == was_held {
                return None;
            }
            self.modifiers.retain(|key| *key != event.key);
            if event.pressed {
                self.modifiers.push(event.key);
                self.held = self.text(None);
                self.last = self.held.clone();
            } else if self.modifiers.is_empty() && self.options.is_modifiers_only && !self.has_key && !self.held.raw.is_empty() {
                self.last = Recorded { is_final: true, ..self.held.clone() };
            } else {
                self.last = self.text(None);
            }
        } else {
            let is_click = logical == Key::from_name("LButton").unwrap() || logical == Key::from_name("RButton").unwrap();
            if !event.pressed || (event.key.is_gamepad() && !self.options.has_gamepad) || (event.key.is_mouse() && (!self.options.has_mouse || is_click)) {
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
            let key = Key::from_name(name).or_else(|| Key::gamepad_from_name(name)).unwrap();
            if let Some(recorded) = recording.on_event(KeyEvent { key, pressed }, key) {
                texts.push(format!("{} = {}{}", recorded.raw, recorded.display, if recorded.is_final { " (final)" } else { "" }));
            }
        }
        texts
    }

    #[test]
    fn each_press_gives_the_text_of_the_hotkey() {
        let options = RecordOptions { has_mouse: true, ..RecordOptions::default() };
        assert_eq!(record(options, &["RCtrl", "RCtrl", "LShift", "a", "-a", "-LShift", "WheelUp"]), ["^ = Ctrl", "^+ = Ctrl + Shift", "^+A = Ctrl + Shift + A (final)", "^ = Ctrl", "^WheelUp = Ctrl + Mouse Wheel Up (final)"]);
        assert_eq!(record(RecordOptions::default(), &["XButton1"]).len(), 0);
        assert_eq!(record(options, &["LButton", "RButton", "-LButton"]).len(), 0, "a click on the window is no hotkey");
        assert_eq!(record(options, &["LCtrl", "-LCtrl"]), ["^ = Ctrl", " = "], "a modifier alone is no hotkey");
    }

    #[test]
    fn a_gamepad_button_is_a_hotkey_when_it_is_wanted() {
        let options = RecordOptions { has_gamepad: true, ..RecordOptions::default() };
        assert_eq!(record(options, &["2Joy10", "-2Joy10"]), ["2Joy10 = Gamepad 2 Button 10 (final)"]);
        assert_eq!(record(options, &["1JoyPadUp"]), ["1JoyPadUp = Gamepad 1 D-Pad Up (final)"]);
        assert_eq!(record(options, &["-1JoyUMin", "1JoyUMax"]), ["1JoyUMax = Gamepad 1 Axis U High (final)"]);
        assert_eq!(record(options, &["1JoyStickLeft"]), ["1JoyStickLeft = Gamepad 1 Stick Left (final)"]);
        assert_eq!(record(RecordOptions::default(), &["1Joy1"]).len(), 0);
    }

    #[test]
    fn sides_and_modifiers_alone_are_wanted_options() {
        let options = RecordOptions { has_sides: true, is_modifiers_only: true, ..RecordOptions::default() };
        assert_eq!(record(options, &["RAlt", "LCtrl", "-LCtrl", "-RAlt"]), [">! = RAlt", "<^>! = LCtrl + RAlt", ">! = RAlt", "<^>! = LCtrl + RAlt (final)"]);
        assert_eq!(RecordOptions::read("{\"keyboard\":true,\"mouse\":false,\"joystick\":false,\"lrModifiers\":true,\"markOnly\":true}"), options);
        assert_eq!(RecordOptions::read(""), RecordOptions { has_mouse: true, has_gamepad: true, ..RecordOptions::default() });
    }
}
