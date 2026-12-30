//! The buttons of gamepads as key events. A backend reads which buttons are down, and `Pads` tells what changed.
//! The names are the ones of AutoHotkey: `1Joy2` is button 2 of the first pad, and `Joy2` is the same button (`Key::gamepad_from_name`).
//! The D-pad and the sticks are keys too, one for each direction, with own names: `1JoyPadUp`, `1JoyStickLeft`. A stick pushed between two directions, or the D-pad there, is both keys.

use crate::input::KeyEvent;
use crate::keys::{Key, PAD_KEYS};
use std::collections::BTreeMap;

/// The middle of an axis. Its ends are 0 and 65535.
const MIDDLE: u32 = 0x8000;
/// So far from the middle a stick is a pressed key, and so near it is not any more. The gap between the two stops a stick that trembles at the border.
const PUSHED: u32 = MIDDLE * 6 / 10;
const RELEASED: u32 = MIDDLE * 4 / 10;

/// What a pad tells at one moment.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PadState {
    /// Bit 0 is button 1.
    pub buttons: u32,
    /// Where the D-pad points, in hundredths of a degree from the top to the right. 36000 or more: it is in the middle, or the pad has none.
    pub hat: u32,
    /// X, Y, Z, R, U, V: from 0 (left, top) to 65535.
    pub axes: [u32; 6],
}

impl PadState {
    /// Only buttons, the rest is in the middle.
    pub fn of_buttons(buttons: u32) -> PadState {
        PadState { buttons, hat: 65535, axes: [MIDDLE; 6] }
    }

    /// The keys that are down, in the order of `Key::gamepad`: bit 0 is button 1, bit 32 the D-pad to the top, bit 36 the stick to the left. `before` has the keys that were down.
    fn down(&self, before: u64) -> u64 {
        // Eight parts of the circle: the even ones are one direction, the odd ones two.
        let directions: u64 = if self.hat < 36000 { [0b0001, 0b0011, 0b0010, 0b0110, 0b0100, 0b1100, 0b1000, 0b1001][((self.hat + 2250) / 4500 % 8) as usize] } else { 0 };
        let mut down = u64::from(self.buttons) | directions << 32;
        for (axis, value) in self.axes.iter().enumerate() {
            for (side, distance) in [MIDDLE.saturating_sub(*value), value.saturating_sub(MIDDLE)].into_iter().enumerate() {
                let bit = 1 << (36 + axis * 2 + side);
                if distance >= if before & bit != 0 { RELEASED } else { PUSHED } {
                    down |= bit;
                }
            }
        }
        down
    }
}

/// The pads that are there, each with its keys that are down.
#[derive(Default)]
pub struct Pads(BTreeMap<u8, u64>);

impl Pads {
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    /// The pads that answered last, counted from 1.
    pub fn numbers(&self) -> Vec<u8> {
        self.0.keys().copied().collect()
    }

    /// The new state of one pad, None when it does not answer. A button that is down when the pad comes is no press: nobody saw it go down. So a trigger that rests at the end of its axis presses nothing. The buttons of a pad that went away go up.
    pub fn update(&mut self, pad: u8, state: Option<PadState>) -> Vec<KeyEvent> {
        let known = self.0.get(&pad).copied();
        let now = state.map_or(0, |state| state.down(known.unwrap_or(0)));
        let before = known.unwrap_or(now);
        match state {
            Some(_) => self.0.insert(pad, now),
            None => self.0.remove(&pad),
        };
        (1..=PAD_KEYS)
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
    fn the_d_pad_gives_one_direction_or_two() {
        let mut pads = Pads::default();
        let hat = |hat: u32| Some(PadState { hat, ..PadState::of_buttons(0) });
        pads.update(1, hat(65535));
        assert_eq!(names(pads.update(1, hat(0))), ["1JoyPadUp"]);
        assert_eq!(names(pads.update(1, hat(4500))), ["1JoyPadRight"]);
        assert_eq!(names(pads.update(1, hat(9000))), ["-1JoyPadUp"]);
        assert_eq!(names(pads.update(1, hat(22500))), ["-1JoyPadRight", "1JoyPadDown", "1JoyPadLeft"]);
        assert_eq!(names(pads.update(1, hat(31500))), ["1JoyPadUp", "-1JoyPadDown"]);
        assert_eq!(names(pads.update(1, hat(35900))), ["-1JoyPadLeft"]);
        assert_eq!(names(pads.update(1, hat(65535))), ["-1JoyPadUp"]);
    }

    #[test]
    fn a_stick_is_a_key_after_a_long_way_and_does_not_tremble() {
        let mut pads = Pads::default();
        let stick = |x: u32, y: u32| Some(PadState { axes: [x, y, MIDDLE, MIDDLE, MIDDLE, MIDDLE], ..PadState::of_buttons(0) });
        pads.update(1, stick(MIDDLE, MIDDLE));
        assert!(names(pads.update(1, stick(20000, 40000))).is_empty(), "a small move is nothing");
        assert_eq!(names(pads.update(1, stick(0, MIDDLE))), ["1JoyStickLeft"]);
        assert!(names(pads.update(1, stick(17000, MIDDLE))).is_empty(), "still pushed enough");
        assert_eq!(names(pads.update(1, stick(20000, MIDDLE))), ["-1JoyStickLeft"]);
        assert!(names(pads.update(1, stick(17000, MIDDLE))).is_empty(), "not far enough for a new press");
        assert_eq!(names(pads.update(1, stick(65535, 65535))), ["1JoyStickRight", "1JoyStickDown"]);
        assert_eq!(names(pads.update(1, None)), ["-1JoyStickRight", "-1JoyStickDown"]);
    }

    #[test]
    fn a_trigger_that_rests_at_the_end_presses_nothing_when_the_pad_comes() {
        let mut pads = Pads::default();
        let trigger = |value: u32| Some(PadState { axes: [MIDDLE, MIDDLE, MIDDLE, MIDDLE, value, MIDDLE], ..PadState::of_buttons(0) });
        assert!(names(pads.update(2, trigger(0))).is_empty());
        assert_eq!(names(pads.update(2, trigger(65535))), ["-2JoyUMin", "2JoyUMax"]);
    }

    #[test]
    fn only_changed_buttons_give_events() {
        let mut pads = Pads::default();
        let some = |buttons: u32| Some(PadState::of_buttons(buttons));
        assert!(names(pads.update(1, some(0b100))).is_empty(), "a button that is down when the pad comes is no press");
        assert_eq!(names(pads.update(1, some(0b011))), ["1Joy1", "1Joy2", "-1Joy3"]);
        assert!(names(pads.update(1, some(0b011))).is_empty());
        assert_eq!(names(pads.update(2, some(0))), Vec::<String>::new());
        assert_eq!(names(pads.update(2, some(1 << 31))), ["2Joy32"]);
        assert_eq!(names(pads.update(1, None)), ["-1Joy1", "-1Joy2"]);
        assert_eq!(pads.numbers(), [2]);
        assert_eq!(names(pads.forget()), ["-2Joy32"]);
        assert!(pads.is_empty());
    }
}
