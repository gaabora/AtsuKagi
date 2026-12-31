//! Keeps typed text out of the key history until the system says that the text field with the focus is no password field.
//! A letter comes out only when a check before it and a check after it both said "no password". A key or a click that can move the focus makes the first check old. When something is not known, the letter never comes out.

use crate::key_history::{Pressed, Secret};
use crate::keys::Key;
use std::collections::VecDeque;

/// A program needs this long to move the focus after a key or a click. No check counts before that.
const SETTLE_MS: u64 = 250;
/// A letter without an answer goes away after this time, so a slow program does not stop the strip.
const ANSWER_MS: u64 = 500;

struct Waiting {
    /// The number of the check after this press.
    number: u64,
    pressed: Pressed,
    label: Option<String>,
    at: u64,
    answer: Option<Secret>,
}

/// The presses in their order. A press that waits for its answer keeps the later ones back.
pub struct TextGate {
    waiting: VecDeque<Waiting>,
    known: Secret,
    /// The first check whose answer counts for `known`.
    valid_from: u64,
    /// The focus may have moved at this time, and no later check has started yet.
    moved_at: Option<u64>,
    newest: u64,
}

impl Default for TextGate {
    fn default() -> TextGate {
        TextGate { waiting: VecDeque::new(), known: Secret::Unknown, valid_from: 0, moved_at: None, newest: 0 }
    }
}

impl TextGate {
    /// Takes a press. The answer is the number of the check that must start now, None when the press needs none.
    pub fn press(&mut self, pressed: Pressed, label: Option<String>, now: u64) -> Option<u64> {
        let is_text = pressed.is_text();
        let answer = match (is_text, self.known) {
            (false, _) => Some(Secret::No),
            (true, Secret::No) => None,
            (true, known) => Some(known),
        };
        if !is_text && Some(pressed.key) != Key::from_name("Backspace") {
            self.move_focus(now);
        }
        // Before the program could move the focus, a check would tell about the old field.
        let needs_check = is_text && self.moved_at.is_none();
        if needs_check {
            self.newest += 1;
        }
        self.waiting.push_back(Waiting { number: self.newest, pressed, label, at: now, answer });
        needs_check.then_some(self.newest)
    }

    /// Another window is active, or a key or a click can have moved the focus.
    pub fn move_focus(&mut self, now: u64) {
        self.known = Secret::Unknown;
        self.valid_from = u64::MAX;
        self.moved_at = Some(now);
    }

    pub fn answer(&mut self, number: u64, secret: Secret) {
        if number >= self.valid_from {
            self.known = secret;
        }
        for waiting in self.waiting.iter_mut().filter(|waiting| waiting.number == number && waiting.answer.is_none()) {
            waiting.answer = Some(secret);
        }
    }

    /// The number of the check after a move of the focus, when its time came.
    pub fn take_check(&mut self, now: u64) -> Option<u64> {
        self.moved_at.take_if(|moved_at| now.saturating_sub(*moved_at) >= SETTLE_MS)?;
        self.newest += 1;
        self.valid_from = self.newest;
        Some(self.newest)
    }

    /// The presses that wait for nothing any more, in their order.
    pub fn take_ready(&mut self, now: u64) -> Vec<(Pressed, Option<String>, Secret)> {
        let mut ready = Vec::new();
        while let Some(first) = self.waiting.front() {
            let is_late = now.saturating_sub(first.at) >= ANSWER_MS;
            let Some(secret) = first.answer.or(is_late.then_some(Secret::Unknown)) else {
                break;
            };
            ready.extend(self.waiting.pop_front().map(|first| (first.pressed, first.label, secret)));
        }
        ready
    }

    /// The milliseconds until `take_check` or `take_ready` has something to do.
    pub fn next_step(&self, now: u64) -> Option<u64> {
        let check = self.moved_at.map(|moved_at| moved_at + SETTLE_MS);
        let late = self.waiting.front().map(|first| first.at + ANSWER_MS);
        check.into_iter().chain(late).min().map(|time| time.saturating_sub(now))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::key_hints::HeldModifiers;

    fn press(name: &str) -> Pressed {
        Pressed { key: Key::from_name(name).unwrap(), held: HeldModifiers::default(), is_own: false }
    }

    /// The keys that come out and may show: a letter only without a password.
    fn shown(gate: &mut TextGate, now: u64) -> Vec<String> {
        gate.take_ready(now).into_iter().filter(|(pressed, _, secret)| !pressed.is_text() || *secret == Secret::No).map(|(pressed, _, _)| pressed.key.name()).collect()
    }

    /// A gate in a field that is no password field.
    fn open() -> TextGate {
        let mut gate = TextGate::default();
        gate.move_focus(0);
        let number = gate.take_check(300).unwrap();
        gate.answer(number, Secret::No);
        gate
    }

    #[test]
    fn a_letter_waits_for_the_check_after_it() {
        let mut gate = open();
        let number = gate.press(press("A"), None, 1000).unwrap();
        gate.press(press("F5"), None, 1010);
        assert!(shown(&mut gate, 1020).is_empty(), "the later key waits too, so the order stays");
        gate.answer(number, Secret::No);
        assert_eq!(shown(&mut gate, 1030), ["A", "F5"]);
    }

    #[test]
    fn the_first_letters_of_a_password_never_show() {
        let mut gate = open();
        // Tab goes to the password field. The program is slow, so a check at once would still see the old field.
        assert_eq!(gate.press(press("Tab"), None, 1000), None);
        assert_eq!(gate.press(press("P"), None, 1050), None);
        assert_eq!(gate.take_check(1100), None);
        let number = gate.take_check(1250).unwrap();
        gate.answer(number, Secret::Yes);
        let number = gate.press(press("Q"), None, 1300).unwrap();
        gate.answer(number, Secret::Yes);
        assert_eq!(shown(&mut gate, 1310), ["Tab"]);
        // A page that moves the focus by itself: the check after the letter sees it.
        let mut gate = open();
        let number = gate.press(press("P"), None, 1000).unwrap();
        gate.answer(number, Secret::Yes);
        assert!(shown(&mut gate, 1010).is_empty());
    }

    #[test]
    fn the_last_letter_of_a_password_does_not_show_after_the_focus_left() {
        let mut gate = open();
        let number = gate.press(press("P"), None, 1000).unwrap();
        gate.answer(number, Secret::Yes);
        let number = gate.press(press("Q"), None, 1100).unwrap();
        gate.press(press("Tab"), None, 1101);
        gate.answer(number, Secret::No);
        assert_eq!(shown(&mut gate, 1110), ["Tab"]);
    }

    #[test]
    fn an_answer_from_before_a_move_does_not_count() {
        let mut gate = open();
        let old = gate.press(press("A"), None, 1000).unwrap();
        gate.press(press("LButton"), None, 1010);
        gate.answer(old, Secret::No);
        gate.press(press("P"), None, 1020);
        assert_eq!(shown(&mut gate, 1030), ["A", "LButton"]);
        let number = gate.take_check(1300).unwrap();
        gate.answer(old, Secret::No);
        gate.press(press("P"), None, 1310);
        assert!(shown(&mut gate, 1320).is_empty());
        gate.answer(number, Secret::No);
        let number = gate.press(press("B"), None, 1400).unwrap();
        gate.answer(number, Secret::No);
        assert_eq!(shown(&mut gate, 1410), ["B"]);
    }

    #[test]
    fn without_an_answer_a_letter_goes_away_and_the_rest_comes() {
        let mut gate = open();
        gate.press(press("A"), None, 1000);
        gate.press(press("Enter"), None, 1100);
        assert_eq!(gate.next_step(1110), Some(240));
        assert!(shown(&mut gate, 1499).is_empty());
        assert_eq!(shown(&mut gate, 1500), ["Enter"]);
        assert!(gate.take_check(1500).is_some());
        assert_eq!((gate.take_check(1501), gate.next_step(1501)), (None, None));
    }

    #[test]
    fn nothing_is_known_at_the_start_and_backspace_moves_no_focus() {
        let mut gate = TextGate::default();
        gate.press(press("A"), None, 0);
        assert!(shown(&mut gate, 1).is_empty());
        let mut gate = open();
        gate.press(press("Backspace"), None, 1000);
        let number = gate.press(press("A"), None, 1050).unwrap();
        gate.answer(number, Secret::No);
        assert_eq!(shown(&mut gate, 1060), ["Backspace", "A"]);
    }
}
