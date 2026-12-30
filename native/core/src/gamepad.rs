//! The buttons of gamepads as key events. A backend reads which buttons are down, and `Pads` tells what changed.
//! The names are the ones of AutoHotkey: `1Joy2` is button 2 of the first pad, and `Joy2` is the same button (`Key::gamepad_from_name`).

use crate::input::KeyEvent;
use crate::keys::Key;
use std::collections::BTreeMap;

/// The pads that are there, each with its buttons that are down: bit 0 is button 1.
#[derive(Default)]
pub struct Pads(BTreeMap<u8, u32>);

impl Pads {
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    /// The pads that answered last, counted from 1.
    pub fn numbers(&self) -> Vec<u8> {
        self.0.keys().copied().collect()
    }

    /// The new state of one pad, None when it does not answer. A button that is down when the pad comes is no press: nobody saw it go down. The buttons of a pad that went away go up.
    pub fn update(&mut self, pad: u8, buttons: Option<u32>) -> Vec<KeyEvent> {
        let before = match buttons {
            Some(buttons) => self.0.insert(pad, buttons).unwrap_or(buttons),
            None => self.0.remove(&pad).unwrap_or(0),
        };
        let now = buttons.unwrap_or(0);
        (1..=32u8)
            .filter(|button| (before ^ now) >> (button - 1) & 1 != 0)
            .filter_map(|button| Some(KeyEvent { key: Key::gamepad(pad, button)?, pressed: now >> (button - 1) & 1 != 0 }))
            .collect()
    }

    /// Nobody wants the pads any more: their buttons go up.
    pub fn forget(&mut self) -> Vec<KeyEvent> {
        self.numbers().into_iter().flat_map(|pad| self.update(pad, None)).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn names(events: Vec<KeyEvent>) -> Vec<String> {
        events.into_iter().map(|event| format!("{}{}", if event.pressed { "" } else { "-" }, event.key.name())).collect()
    }

    #[test]
    fn only_changed_buttons_give_events() {
        let mut pads = Pads::default();
        assert!(names(pads.update(1, Some(0b100))).is_empty(), "a button that is down when the pad comes is no press");
        assert_eq!(names(pads.update(1, Some(0b011))), ["1Joy1", "1Joy2", "-1Joy3"]);
        assert!(names(pads.update(1, Some(0b011))).is_empty());
        assert_eq!(names(pads.update(2, Some(0))), Vec::<String>::new());
        assert_eq!(names(pads.update(2, Some(1 << 31))), ["2Joy32"]);
        assert_eq!(names(pads.update(1, None)), ["-1Joy1", "-1Joy2"]);
        assert_eq!(pads.numbers(), [2]);
        assert_eq!(names(pads.forget()), ["-2Joy32"]);
        assert!(pads.is_empty());
    }
}
