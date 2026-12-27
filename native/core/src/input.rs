//! The hotkey engine. It gets each key event, says if the event may reach the programs, and names the hotkeys that fire.
//! It makes no operating system calls: a backend feeds it events and does what the outcome says.
//!
//! Hotkeys are subscriptions. Add and remove them at any time with `subscribe` and `unsubscribe`.

use crate::hotkey::{Hotkey, Side};
use crate::keys::{Key, ModifierKind};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

pub type BindingId = u32;

/// A check that the engine runs when the keys of a hotkey match, for example "the active window is not in this list".
/// It runs inside the input hook, so it must be fast and must not wait.
pub type Condition = Arc<dyn Fn() -> bool + Send + Sync>;

struct Binding {
    id: BindingId,
    hotkey: Hotkey,
    condition: Option<Condition>,
    /// Works also while the app is suspended.
    always: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KeyEvent {
    pub key: Key,
    pub pressed: bool,
}

impl KeyEvent {
    pub fn press(key: Key) -> KeyEvent {
        KeyEvent { key, pressed: true }
    }

    pub fn release(key: Key) -> KeyEvent {
        KeyEvent { key, pressed: false }
    }
}

/// What the backend must do with one event.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Outcome {
    /// Do not give the event to the programs.
    pub block: bool,
    /// The hotkeys that fire now, in order.
    pub fired: Vec<BindingId>,
    /// Alt or Win is down and the programs did not see the hotkey key. Send a key without meaning, or the release of Alt or Win opens a menu.
    pub mask: bool,
    /// The first key of a combination was held back and then released alone. Send one press and release of it.
    pub replay: Option<Key>,
    /// A capture ended with this event.
    pub capture: Option<CaptureEnd>,
}

/// How a capture ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CaptureEnd {
    /// The user released the key of the hotkey.
    Done,
    /// The user pressed the cancel key.
    Cancelled,
}

/// The first key of `First & Second`, while it is down.
struct PrefixState {
    used: bool,
    blocked: bool,
    /// The hotkey of the key alone. It fires at the release when the key was not used in a combination.
    tap: Option<BindingId>,
}

#[derive(Default)]
pub struct InputEngine {
    bindings: Vec<Binding>,
    next_id: BindingId,
    held: BTreeSet<Key>,
    /// Keys whose press was blocked. Their release is blocked too.
    blocked: BTreeSet<Key>,
    /// Release hotkeys that wait for the release of their key.
    armed: BTreeMap<Key, Vec<BindingId>>,
    prefixes: BTreeMap<Key, PrefixState>,
    suspended: bool,
    /// The end key and the cancel key of the action that runs until the release of its hotkey key, for example a window drag.
    capture: Option<(Key, Key)>,
}

const KINDS: [ModifierKind; 4] = [ModifierKind::Ctrl, ModifierKind::Shift, ModifierKind::Alt, ModifierKind::Win];

fn names_key(wanted: Key, pressed: Key) -> bool {
    wanted == pressed || (!wanted.is_sided_modifier() && pressed.without_side() == wanted)
}

impl InputEngine {
    pub fn subscribe(&mut self, hotkey: Hotkey, condition: Option<Condition>, always: bool) -> BindingId {
        self.next_id += 1;
        self.bindings.push(Binding { id: self.next_id, hotkey, condition, always });
        self.next_id
    }

    /// Returns false when the hotkey is not subscribed.
    pub fn unsubscribe(&mut self, id: BindingId) -> bool {
        let before = self.bindings.len();
        self.bindings.retain(|binding| binding.id != id);
        self.bindings.len() != before
    }

    pub fn len(&self) -> usize {
        self.bindings.len()
    }

    pub fn is_empty(&self) -> bool {
        self.bindings.is_empty()
    }

    pub fn is_suspended(&self) -> bool {
        self.suspended
    }

    /// While suspended only the hotkeys with `always` work. Keys that are held back now are still released correctly.
    pub fn set_suspended(&mut self, suspended: bool) {
        self.suspended = suspended;
        if suspended {
            self.armed.clear();
        }
    }

    /// The key is down now, also when its press was held back.
    pub fn is_held(&self, key: Key) -> bool {
        self.held.contains(&key)
    }

    /// The modifier keys that are down and that the programs also see as down.
    pub fn held_modifiers(&self) -> Vec<Key> {
        self.held.iter().copied().filter(|key| key.is_sided_modifier() && !self.is_held_back(*key)).collect()
    }

    /// Forgets modifier keys that are not down any more. A release can get lost, for example on the lock screen.
    pub fn release_missing(&mut self, is_down: &dyn Fn(Key) -> bool) {
        let lost: Vec<Key> = self.held_modifiers().into_iter().filter(|key| !is_down(*key)).collect();
        for key in lost {
            self.held.remove(&key);
        }
    }

    /// Forgets all keys. Use it when the input desktop changed and releases can be lost.
    pub fn reset(&mut self) {
        self.held.clear();
        self.blocked.clear();
        self.armed.clear();
        self.prefixes.clear();
        self.capture = None;
    }

    /// Starts a capture: the release of `end` or a press of `cancel` ends it, and the outcome of that event tells how. The press and release of `cancel` do not reach the programs.
    /// Answers false and starts nothing when `end` is not down any more: the action came after the release.
    pub fn begin_capture(&mut self, end: Key, cancel: Key) -> bool {
        if !self.held.contains(&end) {
            return false;
        }
        self.capture = Some((end, cancel));
        true
    }

    /// Ends a capture without an event, for an action that could not start its work.
    pub fn end_capture(&mut self) {
        self.capture = None;
    }

    pub fn is_capturing(&self) -> bool {
        self.capture.is_some()
    }

    pub fn on_event(&mut self, event: KeyEvent) -> Outcome {
        if let Some((end, cancel)) = self.capture {
            if event.pressed && event.key == cancel {
                self.capture = None;
                self.held.insert(cancel);
                self.blocked.insert(cancel);
                return Outcome { block: true, capture: Some(CaptureEnd::Cancelled), ..Outcome::default() };
            }
            if !event.pressed && event.key == end {
                self.capture = None;
                return Outcome { capture: Some(CaptureEnd::Done), ..self.on_release(end) };
            }
        }
        if event.pressed {
            self.on_press(event.key)
        } else {
            self.on_release(event.key)
        }
    }

    fn is_held_back(&self, key: Key) -> bool {
        self.blocked.contains(&key) || self.prefixes.get(&key).is_some_and(|state| state.blocked)
    }

    fn is_on(&self, binding: &Binding) -> bool {
        (binding.always || !self.suspended) && binding.condition.as_ref().is_none_or(|condition| condition())
    }

    fn is_down(&self, kind: ModifierKind, left: bool) -> bool {
        self.held.contains(&Key::modifier(kind, left))
    }

    fn modifiers_match(&self, hotkey: &Hotkey, pressed: Key) -> bool {
        if hotkey.prefix.is_some() {
            return true;
        }
        KINDS.iter().all(|kind| {
            if pressed.modifier_kind() == Some(*kind) {
                return true;
            }
            let (left, right) = (self.is_down(*kind, true), self.is_down(*kind, false));
            match hotkey.modifiers.of(*kind) {
                Side::None => hotkey.wildcard || (!left && !right),
                Side::Any => left || right,
                Side::Left => left,
                Side::Right => right,
            }
        })
    }

    fn matches(&self, binding: &Binding, pressed: Key) -> bool {
        let hotkey = &binding.hotkey;
        let prefix_down = hotkey.prefix.is_none_or(|prefix| self.held.iter().any(|held| names_key(prefix, *held)));
        names_key(hotkey.key, pressed) && prefix_down && self.modifiers_match(hotkey, pressed) && self.is_on(binding)
    }

    /// The best hotkey for a pressed key: a combination first, then an exact hotkey, then a wildcard hotkey. Of two equal ones the one with a condition comes first, because it is for a special place, then the oldest.
    fn best(&self, pressed: Key, on_release: bool) -> Option<&Binding> {
        self.bindings.iter().filter(|binding| binding.hotkey.on_release == on_release && self.matches(binding, pressed)).min_by_key(|binding| (binding.hotkey.prefix.is_none(), binding.hotkey.wildcard, binding.condition.is_none(), binding.id))
    }

    fn on_press(&mut self, key: Key) -> Outcome {
        let repeat = !key.is_wheel() && !self.held.insert(key);
        let mut outcome = Outcome::default();
        if let Some(state) = self.prefixes.get(&key) {
            outcome.block = state.blocked;
            return outcome;
        }
        let press = self.best(key, false).map(|binding| (binding.id, binding.hotkey.pass_through, binding.hotkey.prefix));
        let release = self.best(key, true).map(|binding| (binding.id, binding.hotkey.pass_through, binding.hotkey.prefix));
        let combination_found = press.is_some_and(|found| found.2.is_some()) || release.is_some_and(|found| found.2.is_some());

        let prefix_rules: Vec<bool> = self.bindings.iter().filter(|binding| binding.hotkey.prefix.is_some_and(|prefix| names_key(prefix, key)) && self.is_on(binding)).map(|binding| binding.hotkey.pass_through).collect();
        if !prefix_rules.is_empty() && !combination_found {
            let tap = press.filter(|found| found.2.is_none());
            let blocked = prefix_rules.iter().any(|pass_through| !pass_through) || tap.is_some_and(|found| !found.1);
            self.prefixes.insert(key, PrefixState { used: false, blocked, tap: tap.map(|found| found.0) });
            outcome.block = blocked;
            return outcome;
        }

        if press.is_none() && release.is_none() {
            return outcome;
        }
        for found in [press, release].into_iter().flatten() {
            if let Some(state) = found.2.and_then(|prefix| self.prefixes.iter_mut().find(|(held, _)| names_key(prefix, **held))) {
                state.1.used = true;
            }
        }
        if let Some((id, _, _)) = press {
            outcome.fired.push(id);
        }
        if let Some((id, _, _)) = release {
            if !repeat {
                self.armed.entry(key).or_default().push(id);
            }
        }
        let pass_through = press.is_none_or(|found| found.1) && release.is_none_or(|found| found.1);
        if !pass_through {
            outcome.block = true;
            outcome.mask = key.modifier_kind().is_none() && self.held_modifiers().iter().any(|held| matches!(held.modifier_kind(), Some(ModifierKind::Alt | ModifierKind::Win)));
            if !key.is_wheel() {
                self.blocked.insert(key);
            }
        }
        outcome
    }

    fn on_release(&mut self, key: Key) -> Outcome {
        self.held.remove(&key);
        let mut outcome = Outcome::default();
        if let Some(state) = self.prefixes.remove(&key) {
            outcome.block = state.blocked;
            let tap_is_on = state.tap.is_some_and(|id| self.bindings.iter().any(|binding| binding.id == id && (binding.always || !self.suspended)));
            if !state.used && tap_is_on {
                outcome.fired.extend(state.tap);
            } else if !state.used && state.blocked && state.tap.is_none() {
                outcome.replay = Some(key);
            }
        }
        if let Some(waiting) = self.armed.remove(&key) {
            let alive = waiting.into_iter().filter(|id| self.bindings.iter().any(|binding| binding.id == *id));
            outcome.fired.extend(alive);
        }
        if self.blocked.remove(&key) {
            outcome.block = true;
        }
        outcome
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, Ordering};

    fn key(name: &str) -> Key {
        Key::from_name(name).unwrap()
    }

    fn engine(hotkeys: &[&str]) -> InputEngine {
        let mut engine = InputEngine::default();
        for text in hotkeys {
            engine.subscribe(Hotkey::parse(text).unwrap(), None, false);
        }
        engine
    }

    fn press(engine: &mut InputEngine, name: &str) -> Outcome {
        engine.on_event(KeyEvent::press(key(name)))
    }

    fn release(engine: &mut InputEngine, name: &str) -> Outcome {
        engine.on_event(KeyEvent::release(key(name)))
    }

    fn fired(outcome: &Outcome) -> &[BindingId] {
        &outcome.fired
    }

    #[test]
    fn a_key_whose_press_was_held_back_counts_as_down_until_its_release() {
        let mut engine = engine(&["!+w"]);
        for name in ["LAlt", "LShift", "w"] {
            engine.on_event(KeyEvent::press(key(name)));
        }
        assert!(engine.is_held(key("w")) && !engine.is_held(key("d")));
        engine.on_event(KeyEvent::release(key("w")));
        assert!(!engine.is_held(key("w")));
    }

    #[test]
    fn a_hotkey_fires_and_holds_back_press_and_release() {
        let mut engine = engine(&["^F8"]);
        assert_eq!(press(&mut engine, "LCtrl"), Outcome::default());
        let outcome = press(&mut engine, "F8");
        assert!(outcome.block && !outcome.mask);
        assert_eq!(fired(&outcome), [1]);
        assert_eq!(release(&mut engine, "F8"), Outcome { block: true, ..Outcome::default() });
        assert_eq!(release(&mut engine, "LCtrl"), Outcome::default());
        assert_eq!(press(&mut engine, "F8"), Outcome::default(), "without Ctrl the key is a normal key");
    }

    #[test]
    fn an_exact_hotkey_refuses_more_modifiers_and_a_wildcard_takes_them() {
        let mut engine = engine(&["^A", "*^B"]);
        press(&mut engine, "LCtrl");
        press(&mut engine, "LShift");
        assert!(fired(&press(&mut engine, "A")).is_empty());
        assert_eq!(fired(&press(&mut engine, "B")), [2]);
    }

    #[test]
    fn a_side_must_match() {
        let mut engine = engine(&[">!J", "<+<^<!X"]);
        press(&mut engine, "LAlt");
        assert!(fired(&press(&mut engine, "J")).is_empty());
        release(&mut engine, "J");
        release(&mut engine, "LAlt");
        press(&mut engine, "RAlt");
        assert_eq!(fired(&press(&mut engine, "J")), [1]);
        release(&mut engine, "J");
        release(&mut engine, "RAlt");
        for name in ["LShift", "LCtrl", "LAlt"] {
            press(&mut engine, name);
        }
        assert_eq!(fired(&press(&mut engine, "X")), [2]);
    }

    #[test]
    fn a_held_key_fires_again_at_each_repeat() {
        let mut engine = engine(&[">!J"]);
        press(&mut engine, "RAlt");
        assert_eq!(fired(&press(&mut engine, "J")), [1]);
        assert_eq!(fired(&press(&mut engine, "J")), [1]);
        assert!(release(&mut engine, "J").block);
    }

    #[test]
    fn pass_through_fires_without_holding_the_key_back() {
        let mut engine = engine(&["*~!Shift"]);
        press(&mut engine, "LAlt");
        let outcome = press(&mut engine, "LShift");
        assert_eq!(fired(&outcome), [1]);
        assert!(!outcome.block && !outcome.mask);
        assert_eq!(release(&mut engine, "LShift"), Outcome::default());
    }

    #[test]
    fn a_modifier_key_can_be_the_key_of_a_hotkey() {
        let mut engine = engine(&["+!^LWin"]);
        for name in ["LShift", "LAlt", "LCtrl"] {
            press(&mut engine, name);
        }
        assert!(fired(&press(&mut engine, "RWin")).is_empty());
        release(&mut engine, "RWin");
        let outcome = press(&mut engine, "LWin");
        assert_eq!(fired(&outcome), [1]);
        assert!(outcome.block && !outcome.mask, "a modifier key itself needs no mask");
        assert!(!engine.held_modifiers().contains(&key("LWin")), "the programs did not see this key");
    }

    #[test]
    fn mouse_buttons_and_the_wheel_are_keys() {
        let mut engine = engine(&["+#WheelUp", "XButton1", "#LButton"]);
        assert_eq!(fired(&press(&mut engine, "XButton1")), [2]);
        assert!(release(&mut engine, "XButton1").block);
        press(&mut engine, "LWin");
        let drag = press(&mut engine, "LButton");
        assert_eq!(fired(&drag), [3]);
        assert!(drag.block && drag.mask, "Win is down and the click was held back");
        assert!(release(&mut engine, "LButton").block);
        press(&mut engine, "RShift");
        let wheel = press(&mut engine, "WheelUp");
        assert_eq!(fired(&wheel), [1]);
        assert!(wheel.block);
        assert_eq!(fired(&press(&mut engine, "WheelUp")), [1], "each wheel step is a new press");
    }

    #[test]
    fn alt_or_win_with_a_blocked_key_asks_for_a_mask() {
        let mut engine = engine(&["#Enter", "!+F2", "^F1"]);
        press(&mut engine, "LWin");
        assert!(press(&mut engine, "Enter").mask);
        release(&mut engine, "Enter");
        release(&mut engine, "LWin");
        press(&mut engine, "LCtrl");
        assert!(!press(&mut engine, "F1").mask);
    }

    #[test]
    fn a_release_hotkey_fires_at_the_release_only_once() {
        let mut engine = engine(&["F13 Up"]);
        let down = press(&mut engine, "F13");
        assert!(down.block && fired(&down).is_empty());
        assert!(fired(&press(&mut engine, "F13")).is_empty());
        let up = release(&mut engine, "F13");
        assert!(up.block);
        assert_eq!(fired(&up), [1]);
        assert!(fired(&release(&mut engine, "F13")).is_empty());
    }

    #[test]
    fn a_combination_fires_while_its_first_key_is_down() {
        let mut engine = engine(&["CapsLock & W"]);
        assert!(press(&mut engine, "CapsLock").block);
        let outcome = press(&mut engine, "W");
        assert!(outcome.block);
        assert_eq!(fired(&outcome), [1]);
        assert!(release(&mut engine, "W").block);
        assert_eq!(release(&mut engine, "CapsLock"), Outcome { block: true, ..Outcome::default() });
        assert_eq!(press(&mut engine, "W"), Outcome::default());
    }

    #[test]
    fn an_unused_first_key_is_sent_again_or_runs_its_own_hotkey() {
        let mut engine = engine(&["CapsLock & W"]);
        press(&mut engine, "CapsLock");
        assert_eq!(release(&mut engine, "CapsLock"), Outcome { block: true, replay: Some(key("CapsLock")), ..Outcome::default() });

        let mut engine = self::engine(&["CapsLock & W", "CapsLock"]);
        assert_eq!(press(&mut engine, "CapsLock"), Outcome { block: true, ..Outcome::default() });
        assert_eq!(fired(&release(&mut engine, "CapsLock")), [2]);
        press(&mut engine, "CapsLock");
        press(&mut engine, "W");
        release(&mut engine, "W");
        assert!(fired(&release(&mut engine, "CapsLock")).is_empty(), "the key was used in a combination");
    }

    #[test]
    fn a_condition_turns_a_hotkey_off_and_the_next_one_gets_the_key() {
        let allowed = Arc::new(AtomicBool::new(false));
        let flag = allowed.clone();
        let mut engine = InputEngine::default();
        let first = engine.subscribe(Hotkey::parse("F1").unwrap(), Some(Arc::new(move || flag.load(Ordering::Relaxed))), false);
        let second = engine.subscribe(Hotkey::parse("F1").unwrap(), None, false);
        assert_eq!(fired(&press(&mut engine, "F1")), [second]);
        release(&mut engine, "F1");
        allowed.store(true, Ordering::Relaxed);
        assert_eq!(fired(&press(&mut engine, "F1")), [first]);
    }

    #[test]
    fn hotkeys_come_and_go_while_the_engine_runs() {
        let mut engine = InputEngine::default();
        assert_eq!(press(&mut engine, "F2"), Outcome::default());
        release(&mut engine, "F2");
        let id = engine.subscribe(Hotkey::parse("F2").unwrap(), None, false);
        assert_eq!(fired(&press(&mut engine, "F2")), [id]);
        assert!(engine.unsubscribe(id) && !engine.unsubscribe(id) && engine.is_empty());
        assert_eq!(release(&mut engine, "F2"), Outcome { block: true, ..Outcome::default() }, "the release of a blocked press stays blocked");
        assert_eq!(press(&mut engine, "F2"), Outcome::default());
    }

    #[test]
    fn a_hotkey_for_a_special_place_comes_before_the_general_one() {
        let mut engine = engine(&["WheelUp"]);
        let is_there = Arc::new(std::sync::atomic::AtomicBool::new(true));
        let place = is_there.clone();
        engine.subscribe(Hotkey::parse("WheelUp").unwrap(), Some(Arc::new(move || place.load(std::sync::atomic::Ordering::Relaxed))), false);
        assert_eq!(fired(&press(&mut engine, "WheelUp")), [2]);
        is_there.store(false, std::sync::atomic::Ordering::Relaxed);
        assert_eq!(fired(&press(&mut engine, "WheelUp")), [1]);
    }

    #[test]
    fn suspend_leaves_only_the_always_hotkeys() {
        let mut engine = engine(&["F3"]);
        let resume = engine.subscribe(Hotkey::parse("^#!Esc").unwrap(), None, true);
        engine.set_suspended(true);
        assert_eq!(press(&mut engine, "F3"), Outcome::default());
        for name in ["LCtrl", "LWin", "LAlt"] {
            press(&mut engine, name);
        }
        assert_eq!(fired(&press(&mut engine, "Esc")), [resume]);
        engine.set_suspended(false);
        release(&mut engine, "Esc");
        for name in ["LCtrl", "LWin", "LAlt"] {
            release(&mut engine, name);
        }
        release(&mut engine, "F3");
        assert_eq!(fired(&press(&mut engine, "F3")), [1]);
    }

    #[test]
    fn a_capture_ends_at_the_release_of_its_key_or_at_the_cancel_key() {
        let mut engine = engine(&["!LButton"]);
        assert!(!engine.begin_capture(key("LButton"), key("Escape")), "the key is not down");
        press(&mut engine, "LAlt");
        assert!(press(&mut engine, "LButton").block);
        assert!(engine.begin_capture(key("LButton"), key("Escape")));
        let done = release(&mut engine, "LButton");
        assert_eq!((done.block, done.capture), (true, Some(CaptureEnd::Done)));
        assert!(!engine.is_capturing());

        press(&mut engine, "LButton");
        assert!(engine.begin_capture(key("LButton"), key("Escape")));
        let cancelled = press(&mut engine, "Escape");
        assert_eq!((cancelled.block, cancelled.capture), (true, Some(CaptureEnd::Cancelled)));
        assert!(release(&mut engine, "Escape").block, "the programs must not get half of the cancel key");
        assert_eq!(release(&mut engine, "LButton").capture, None);
        assert!(!press(&mut engine, "Escape").block, "the cancel key is a normal key after the capture");
    }

    #[test]
    fn a_lost_release_of_a_modifier_is_repaired() {
        let mut engine = engine(&["A"]);
        press(&mut engine, "LCtrl");
        assert!(fired(&press(&mut engine, "A")).is_empty(), "Ctrl is down, so the plain hotkey does not match");
        release(&mut engine, "A");
        engine.release_missing(&|_| false);
        assert!(engine.held_modifiers().is_empty());
        assert_eq!(fired(&press(&mut engine, "A")), [1]);
    }
}
