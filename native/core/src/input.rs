//! The hotkey engine. It gets each key event, says if the event may reach the programs, and names the hotkeys that fire.
//! It makes no operating system calls: a backend feeds it events and does what the outcome says.
//!
//! Hotkeys are subscriptions. Add and remove them at any time with `subscribe` and `unsubscribe`.

use crate::hotkey::{Hotkey, Side};
use crate::hotkey_modes::{Leave, ModeRun, ModeStep};
use crate::hotkey_record::{RecordOptions, Recorded, Recording};
use crate::key_hints::HeldModifiers;
use crate::keys::{Key, ModifierKind};
use crate::swap_rules::Mapping;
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
    /// The settings window records a hotkey, and this event gave it a new text.
    pub recorded: Option<Recorded>,
    /// The user pressed a key that a rule changes. Send these keys in its place, in this order.
    pub send: Vec<KeyEvent>,
    /// A hotkey mode is on and this event changed it: run an action, show another level or layer, or hide the menu.
    pub mode: Option<ModeStep>,
}

/// A key that a rule changed when it went down. It keeps its new key until the release.
struct Changed {
    logical: Key,
    apps: Vec<String>,
    /// The programs saw the press of the new key.
    is_sent: bool,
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
    /// The changed keys of the Swap Buttons Handler.
    mappings: Vec<Mapping>,
    mappings_paused: bool,
    changed: BTreeMap<Key, Changed>,
    /// Tells the file name of the active program in lower case, for the rules of some programs.
    pub active_program: Option<Arc<dyn Fn() -> String + Send + Sync>>,
    recording: Option<Recording>,
    /// Called when `wants_gamepad` can have become true, so the backend sleeps until then. It runs while the engine is locked, so it must not ask the engine.
    pub on_gamepad_wish: Option<Arc<dyn Fn() + Send + Sync>>,
    /// Releases that no key event brought: a rule went off while its key was down.
    waiting: Vec<KeyEvent>,
    /// The hotkey mode that is on. While it is on, no hotkey fires and the keys go to the mode.
    mode: Option<ModeRun>,
}

const KINDS: [ModifierKind; 4] = [ModifierKind::Ctrl, ModifierKind::Shift, ModifierKind::Alt, ModifierKind::Win];

fn names_key(wanted: Key, pressed: Key) -> bool {
    wanted == pressed || (!wanted.is_sided_modifier() && pressed.without_side() == wanted)
}

impl InputEngine {
    pub fn subscribe(&mut self, hotkey: Hotkey, condition: Option<Condition>, always: bool) -> BindingId {
        self.next_id += 1;
        let is_gamepad = hotkey.key.is_gamepad();
        self.bindings.push(Binding { id: self.next_id, hotkey, condition, always });
        if is_gamepad {
            self.wish_gamepad();
        }
        self.next_id
    }

    fn wish_gamepad(&self) {
        if let Some(wish) = &self.on_gamepad_wish {
            wish();
        }
    }

    /// A hotkey of a gamepad exists, or the settings window records one now. Without this nobody needs to read the gamepads.
    pub fn wants_gamepad(&self) -> bool {
        self.recording.as_ref().is_some_and(Recording::wants_gamepad) || self.bindings.iter().any(|binding| binding.hotkey.key.is_gamepad())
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
            self.mode = None;
            self.release_changed(|_| true);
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

    /// All modifier keys that are down, for the key hints.
    pub fn held_sides(&self) -> HeldModifiers {
        HeldModifiers::of(self.held.iter().copied().filter(|key| key.is_sided_modifier()))
    }

    /// The key that a pressed key gives now by a rule of the Swap Buttons Handler, or the key itself.
    pub fn logical_key(&self, key: Key) -> Key {
        self.changed.get(&key).map_or(key, |changed| changed.logical)
    }

    /// Forgets modifier keys that are not down any more. A release can get lost, for example on the lock screen.
    pub fn release_missing(&mut self, is_down: &dyn Fn(Key) -> bool) {
        let lost: Vec<Key> = self.held_modifiers().into_iter().filter(|key| !is_down(*key)).collect();
        for key in lost {
            self.held.remove(&key);
        }
    }

    /// The settings window, a hotkey mode or a running action such as a drag needs all keys now, or Haribol is suspended.
    pub fn needs_all_keys(&self) -> bool {
        self.suspended || self.recording.is_some() || self.capture.is_some() || self.mode.is_some()
    }

    /// The backend takes a held key away from the hotkeys, and its real release will not come here. Nothing fires. The answer is the key that the programs see as down, so the backend must release it there.
    pub fn forget(&mut self, key: Key) -> Option<Key> {
        let (logical, is_seen) = match self.changed.remove(&key) {
            Some(changed) => (changed.logical, changed.is_sent),
            None => (key, !self.is_held_back(key)),
        };
        self.held.remove(&logical);
        self.blocked.remove(&logical);
        self.armed.remove(&logical);
        self.prefixes.remove(&logical);
        is_seen.then_some(logical)
    }

    /// Forgets all keys. Use it when the input desktop changed and releases can be lost.
    pub fn reset(&mut self) {
        self.held.clear();
        self.blocked.clear();
        self.armed.clear();
        self.prefixes.clear();
        self.capture = None;
        self.changed.clear();
        self.mode = None;
    }

    /// Starts a hotkey mode with the modifiers that are down now as its entry modifiers. A mode that is on already ends first.
    pub fn start_mode(&mut self, table: Arc<crate::hotkey_modes::ModeTable>, name: &str) -> Result<(), String> {
        let held: Vec<Key> = self.held.iter().copied().collect();
        self.mode = Some(ModeRun::start(table, name, &held)?);
        Ok(())
    }

    /// Ends the mode without an event: a timeout, another window, the lock screen. True when a mode was on.
    pub fn end_mode(&mut self) -> bool {
        self.mode.take().is_some()
    }

    pub fn mode(&self) -> Option<&ModeRun> {
        self.mode.as_ref()
    }

    /// The modifiers that count in the mode now, and the modifier keys that are down.
    pub fn mode_layer(&self) -> Option<(crate::hotkey_modes::ModSet, Vec<Key>)> {
        let run = self.mode.as_ref()?;
        Some((run.counted(&self.held), self.held.iter().copied().filter(|key| key.is_sided_modifier()).collect()))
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

    /// Records the next keys for the settings window. Until `end_recording` no hotkey fires and no key rule works, and every event reaches the programs.
    pub fn begin_recording(&mut self, options: RecordOptions) {
        self.release_changed(|_| true);
        self.armed.clear();
        self.prefixes.clear();
        self.mode = None;
        self.recording = Some(Recording::new(options));
        if options.has_gamepad {
            self.wish_gamepad();
        }
    }

    /// None: nothing was recorded, because no recording runs.
    pub fn end_recording(&mut self) -> Option<Recorded> {
        self.recording.take().map(|recording| recording.last)
    }

    fn on_recorded(&mut self, event: KeyEvent) -> Outcome {
        let key = event.key;
        let is_new = if !event.pressed { self.held.remove(&key) } else { key.is_wheel() || self.held.insert(key) };
        // A press from before the recording was held back, so its release is held back too.
        let block = !event.pressed && self.blocked.remove(&key);
        // A changed key records as the key that the programs get now. A rule of some programs does not count.
        let logical = self.mappings.iter().find(|mapping| mapping.physical == key && mapping.apps.is_empty() && !self.suspended && !self.mappings_paused).map_or(key, |mapping| mapping.logical);
        let recorded = self.recording.as_mut().filter(|_| is_new).and_then(|recording| recording.on_event(KeyEvent { key, pressed: event.pressed }, logical));
        Outcome { block, recorded, ..Outcome::default() }
    }

    /// Ends a capture without an event, for an action that could not start its work.
    pub fn end_capture(&mut self) {
        self.capture = None;
    }

    pub fn is_capturing(&self) -> bool {
        self.capture.is_some()
    }

    /// New rules of the Swap Buttons Handler. Keys that are down by an old rule go up.
    pub fn set_mappings(&mut self, mappings: Vec<Mapping>) {
        self.release_changed(|_| true);
        self.mappings = mappings;
    }

    /// Turns all rules off, or on again. Answers true when they are off now.
    pub fn toggle_mappings(&mut self) -> bool {
        self.release_changed(|_| true);
        self.mappings_paused = !self.mappings_paused;
        self.mappings_paused
    }

    pub fn are_mappings_paused(&self) -> bool {
        self.mappings_paused
    }

    /// Another program is active: a key that is down by a rule of other programs goes up.
    pub fn leave_programs(&mut self) {
        if self.changed.values().any(|changed| !changed.apps.is_empty()) {
            let program = self.active_program.as_ref().map(|active| active()).unwrap_or_default();
            self.release_changed(|changed| !changed.apps.is_empty() && !changed.apps.contains(&program));
        }
    }

    /// The releases that must be sent now. The backend asks after each change of the rules, the suspended state and the active program.
    pub fn take_waiting(&mut self) -> Vec<KeyEvent> {
        std::mem::take(&mut self.waiting)
    }

    fn release_changed(&mut self, is_over: impl Fn(&Changed) -> bool) {
        let over: Vec<Key> = self.changed.iter().filter(|(_, changed)| is_over(changed)).map(|(key, _)| *key).collect();
        for key in over {
            if let Some(changed) = self.changed.remove(&key) {
                self.held.remove(&changed.logical);
                self.blocked.remove(&changed.logical);
                if changed.is_sent {
                    self.waiting.push(KeyEvent::release(changed.logical));
                }
            }
        }
    }

    /// The new key of a pressed key, with the programs of the rule.
    fn mapping_of(&self, key: Key) -> Option<(Key, Vec<String>)> {
        if self.suspended || self.mappings_paused || !self.mappings.iter().any(|mapping| mapping.physical == key) {
            return None;
        }
        let mut program = None;
        let mapping = self.mappings.iter().filter(|mapping| mapping.physical == key).find(|mapping| {
            mapping.apps.is_empty() || mapping.apps.contains(program.get_or_insert_with(|| self.active_program.as_ref().map(|active| active()).unwrap_or_default()))
        })?;
        Some((mapping.logical, mapping.apps.clone()))
    }

    /// The backend gives each key event of the user here. The hotkeys see the changed keys.
    pub fn on_event(&mut self, event: KeyEvent) -> Outcome {
        if self.recording.is_some() {
            return self.on_recorded(event);
        }
        let key = event.key;
        if !event.pressed {
            let Some(changed) = self.changed.remove(&key) else { return self.on_logical(event) };
            let mut outcome = self.on_logical(KeyEvent::release(changed.logical));
            // The programs get the release of each press that they saw, and nothing of the key that the user really released.
            if changed.is_sent {
                outcome.send.push(KeyEvent::release(changed.logical));
            }
            outcome.block = true;
            return outcome;
        }
        let known = self.changed.get(&key).map(|changed| (changed.logical, changed.apps.clone()));
        let is_repeat = known.is_some();
        let Some((logical, apps)) = known.or_else(|| self.mapping_of(key)) else { return self.on_logical(event) };
        if is_repeat && logical.is_wheel() {
            return Outcome { block: true, ..Outcome::default() };
        }
        let mut outcome = self.on_logical(KeyEvent::press(logical));
        let is_sent = !outcome.block;
        if is_sent {
            outcome.send.push(KeyEvent::press(logical));
        }
        outcome.block = true;
        if key.is_wheel() {
            // A wheel step has no release, so it is a whole press.
            let released = self.on_logical(KeyEvent::release(logical));
            outcome.fired.extend(released.fired);
            outcome.replay = outcome.replay.or(released.replay);
            outcome.capture = outcome.capture.or(released.capture);
            if is_sent {
                outcome.send.push(KeyEvent::release(logical));
            }
        } else {
            let is_sent = is_sent || self.changed.get(&key).is_some_and(|changed| changed.is_sent);
            self.changed.insert(key, Changed { logical, apps, is_sent });
        }
        outcome
    }

    fn on_logical(&mut self, event: KeyEvent) -> Outcome {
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
        if self.mode.is_some() {
            return self.on_mode(event);
        }
        if event.pressed {
            self.on_press(event.key)
        } else {
            self.on_release(event.key)
        }
    }

    /// A key while a hotkey mode is on. No hotkey fires. A press that the mode uses or ends with is blocked, and so is its release. A release always does the normal work, so a key that went down before the mode (the F1 of Alt+F1) goes up in the programs as usual.
    fn on_mode(&mut self, event: KeyEvent) -> Outcome {
        let key = event.key;
        if !event.pressed {
            let outcome = self.on_release(key);
            let run = self.mode.as_mut().expect("on_mode runs only in a mode");
            let was_entry = run.entry.remove(&key);
            let layer = key.is_sided_modifier() && !was_entry;
            return Outcome { mode: (layer || was_entry).then_some(ModeStep::Layer), ..outcome };
        }
        if key.is_gamepad() {
            // A mode is for the keyboard. The button goes to the game.
            self.held.insert(key);
            return Outcome::default();
        }
        if key.is_mouse() {
            // A click or the wheel ends the mode and is a normal event again.
            self.mode = None;
            return Outcome { mode: Some(ModeStep::Left(Leave::Click)), ..self.on_press(key) };
        }
        let is_repeat = !key.is_wheel() && !self.held.insert(key);
        if key.is_sided_modifier() {
            let is_entry = self.mode.as_ref().is_some_and(|run| run.entry.contains(&key));
            return Outcome { mode: (!is_entry && !is_repeat).then_some(ModeStep::Layer), ..Outcome::default() };
        }
        if is_repeat {
            // A held key never acts again. A key that was blocked stays blocked.
            return Outcome { block: self.blocked.contains(&key), ..Outcome::default() };
        }
        let run = self.mode.as_mut().expect("on_mode runs only in a mode");
        let counted = run.counted(&self.held);
        let step = run.on_press(key, counted);
        if matches!(step, ModeStep::Run { .. } | ModeStep::Left(_)) {
            self.mode = None;
        }
        if step == ModeStep::Left(Leave::PassedKey) {
            return Outcome { mode: Some(step), ..Outcome::default() };
        }
        self.blocked.insert(key);
        let mask = self.held_modifiers().iter().any(|held| matches!(held.modifier_kind(), Some(ModifierKind::Alt | ModifierKind::Win)));
        Outcome { block: true, mask, mode: Some(step), ..Outcome::default() }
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

    #[test]
    fn a_gamepad_is_wanted_only_for_its_hotkeys_and_a_recording() {
        let mut engine = engine(&["F1"]);
        let wishes = Arc::new(std::sync::atomic::AtomicU32::new(0));
        let count = wishes.clone();
        engine.on_gamepad_wish = Some(Arc::new(move || { count.fetch_add(1, Ordering::Relaxed); }));
        engine.subscribe(Hotkey::parse("F2").unwrap(), None, false);
        assert!(!engine.wants_gamepad() && wishes.load(Ordering::Relaxed) == 0);
        let button = Key::gamepad(1, 2).unwrap();
        let id = engine.subscribe(Hotkey::parse("1Joy2").unwrap(), None, false);
        assert!(engine.wants_gamepad() && wishes.load(Ordering::Relaxed) == 1);
        engine.on_event(KeyEvent::press(key("LCtrl")));
        assert_eq!(engine.on_event(KeyEvent::press(button)).fired, [id], "a held modifier does not matter");
        assert!(engine.on_event(KeyEvent::release(button)).fired.is_empty());
        engine.unsubscribe(id);
        assert!(!engine.wants_gamepad());
        engine.begin_recording(RecordOptions { has_mouse: true, ..RecordOptions::default() });
        assert!(!engine.wants_gamepad());
        engine.begin_recording(RecordOptions { has_gamepad: true, ..RecordOptions::default() });
        assert!(engine.wants_gamepad() && wishes.load(Ordering::Relaxed) == 2);
        engine.end_recording();
        assert!(!engine.wants_gamepad());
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

    fn mode_table(text: &str) -> Arc<crate::hotkey_modes::ModeTable> {
        let lines: Vec<(String, String)> = text.lines().filter_map(|line| line.split_once('=')).map(|(name, value)| (name.to_string(), value.to_string())).collect();
        let (table, problems) = crate::hotkey_modes::ModeTable::parse(&lines, &|_| Vec::new());
        assert!(problems.is_empty(), "{problems:?}");
        Arc::new(table)
    }

    #[test]
    fn a_hotkey_mode_takes_the_keys_until_it_ends() {
        let mut engine = engine(&["!F1", "e"]);
        let table = mode_table("W.E=Maximize\nW.+M=Minimize\nW.S=EnterHotkeyMode(W.Send)\nW.Send.1=Go(1)");
        assert_eq!(fired(&press(&mut engine, "LAlt")).len(), 0);
        let entry = press(&mut engine, "F1");
        assert_eq!(entry.fired.len(), 1);
        engine.start_mode(table.clone(), "W").unwrap();
        // The entry key goes up as usual: blocked, because its press was blocked, and with no mode step.
        assert_eq!((release(&mut engine, "F1").block, engine.mode().is_some()), (true, true));
        let repeat = press(&mut engine, "LAlt");
        assert_eq!((repeat.block, repeat.mode.clone()), (false, None), "the held Alt of the entry repeats and changes nothing");
        // E with Alt still held: Alt of the entry does not count. The key is blocked, the action runs, Alt gets a mask.
        let run = press(&mut engine, "E");
        assert_eq!((run.block, run.mask, run.fired.len()), (true, true, 0), "the hotkey E does not fire in a mode");
        assert_eq!(run.mode, Some(ModeStep::Run { action: "Maximize".to_string(), key: key("E") }));
        assert!(engine.mode().is_none());
        assert!(release(&mut engine, "E").block, "the release of a blocked press is blocked");
        release(&mut engine, "LAlt");
        assert_eq!(fired(&press(&mut engine, "E")).len(), 1, "after the mode the hotkeys work again");
        release(&mut engine, "E");

        engine.start_mode(table.clone(), "W").unwrap();
        assert_eq!(press(&mut engine, "LShift").mode, Some(ModeStep::Layer), "a new modifier shows its layer");
        assert!(!press(&mut engine, "LShift").block && press(&mut engine, "LShift").mode.is_none(), "a repeat of Shift changes nothing");
        assert_eq!(press(&mut engine, "M").mode, Some(ModeStep::Run { action: "Minimize".to_string(), key: key("M") }));
        release(&mut engine, "M");
        release(&mut engine, "LShift");

        engine.start_mode(table.clone(), "W").unwrap();
        assert_eq!((press(&mut engine, "S").mode, engine.mode().unwrap().level().name.as_str()), (Some(ModeStep::Level), "W.Send"));
        release(&mut engine, "S");
        let held_s = press(&mut engine, "S");
        assert!(held_s.mode.is_some(), "a new press of S is no repeat");
        assert_eq!(held_s.mode, Some(ModeStep::Left(Leave::OtherKey)));
        assert!(held_s.block, "another key is swallowed by default");
        release(&mut engine, "S");

        engine.start_mode(table.clone(), "W").unwrap();
        let escape = press(&mut engine, "Esc");
        assert_eq!((escape.block, escape.mode), (true, Some(ModeStep::Left(Leave::Escape))));
        assert!(release(&mut engine, "Esc").block);

        engine.start_mode(table.clone(), "W").unwrap();
        let click = press(&mut engine, "LButton");
        assert_eq!((click.block, click.mode), (false, Some(ModeStep::Left(Leave::Click))));
        release(&mut engine, "LButton");

        engine.start_mode(table.clone(), "W").unwrap();
        engine.set_suspended(true);
        assert!(engine.mode().is_none(), "suspend ends the mode");
        engine.set_suspended(false);
        engine.start_mode(table, "W").unwrap();
        engine.begin_recording(RecordOptions::default());
        assert!(engine.mode().is_none(), "a recording ends the mode");
        engine.end_recording();
        assert!(engine.start_mode(mode_table("A.E=X"), "Missing").is_err());
    }

    #[test]
    fn a_forgotten_key_fires_nothing_and_tells_what_the_programs_see() {
        let mut engine = engine(&["~LWin up", "#d", "CapsLock & a"]);
        press(&mut engine, "LWin");
        assert_eq!(engine.forget(key("LWin")), Some(key("LWin")));
        assert!(engine.held_modifiers().is_empty() && fired(&press(&mut engine, "D")).is_empty(), "Win does not count any more");
        press(&mut engine, "CapsLock");
        assert_eq!(engine.forget(key("CapsLock")), None, "the programs never saw it");
        engine.set_mappings(vec![Mapping { physical: key("RWin"), logical: key("RCtrl"), apps: Vec::new() }]);
        press(&mut engine, "RWin");
        assert_eq!(engine.forget(key("RWin")), Some(key("RCtrl")));
        assert!(engine.held_modifiers().is_empty() && !engine.needs_all_keys());
        engine.set_suspended(true);
        assert!(engine.needs_all_keys());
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
    fn a_recording_tells_the_keys_and_runs_no_hotkey() {
        let mut engine = engine(&["^F8"]);
        engine.set_mappings(vec![Mapping { physical: key("XButton1"), logical: key("XButton2"), apps: Vec::new() }]);
        press(&mut engine, "LCtrl");
        press(&mut engine, "F8");
        engine.begin_recording(RecordOptions { has_mouse: true, ..RecordOptions::default() });
        // The programs did not see the press of F8, so they do not see its release.
        assert!(release(&mut engine, "F8").block);
        release(&mut engine, "LCtrl");
        press(&mut engine, "LCtrl");
        let outcome = press(&mut engine, "F8");
        assert_eq!((outcome.block, outcome.fired.len(), outcome.recorded.map(|recorded| recorded.raw)), (false, 0, Some("^F8".to_string())));
        assert_eq!(press(&mut engine, "F8").recorded, None, "a repeat tells nothing new");
        assert_eq!(press(&mut engine, "XButton1").recorded.map(|recorded| recorded.raw).as_deref(), Some("^XButton2"));
        assert_eq!(engine.end_recording().map(|recorded| recorded.display).as_deref(), Some("Ctrl + Mouse Button 5"));
        assert_eq!(engine.end_recording(), None);
        release(&mut engine, "F8");
        assert_eq!(fired(&press(&mut engine, "F8")), [1]);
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

    fn mapping(physical: &str, logical: &str, apps: &[&str]) -> Mapping {
        Mapping { physical: key(physical), logical: key(logical), apps: apps.iter().map(|app| app.to_string()).collect() }
    }

    #[test]
    fn hotkeys_and_programs_see_the_changed_key() {
        let mut engine = engine(&["^XButton2", "~F14", "F20"]);
        engine.set_mappings(vec![mapping("XButton1", "XButton2", &[]), mapping("XButton2", "XButton1", &[]), mapping("F13", "F14", &[]), mapping("WheelUp", "F20", &[]), mapping("WheelDown", "F21", &[]), mapping("F22", "WheelLeft", &[])]);
        assert_eq!(press(&mut engine, "XButton1"), Outcome { block: true, send: vec![KeyEvent::press(key("XButton2"))], ..Outcome::default() });
        assert_eq!(release(&mut engine, "XButton1"), Outcome { block: true, send: vec![KeyEvent::release(key("XButton2"))], ..Outcome::default() });
        press(&mut engine, "LCtrl");
        let outcome = press(&mut engine, "XButton1");
        assert!(outcome.fired == [1] && outcome.block && outcome.send.is_empty() && engine.is_held(key("XButton2")));
        assert_eq!(release(&mut engine, "XButton1"), Outcome { block: true, ..Outcome::default() });
        release(&mut engine, "LCtrl");
        let outcome = press(&mut engine, "F13");
        assert_eq!((outcome.fired, outcome.send), (vec![2], vec![KeyEvent::press(key("F14"))]), "a hotkey with ~ lets the changed key through");
        release(&mut engine, "F13");
        assert_eq!((press(&mut engine, "WheelUp").fired, press(&mut engine, "WheelUp").fired), (vec![3], vec![3]));
        assert_eq!(press(&mut engine, "WheelDown").send, [KeyEvent::press(key("F21")), KeyEvent::release(key("F21"))]);
        assert_eq!((press(&mut engine, "F22").send.len(), press(&mut engine, "F22").send.len()), (1, 0), "a held key makes one wheel step");
    }

    #[test]
    fn a_rule_that_goes_off_releases_its_key() {
        let mut engine = engine(&[]);
        let program = Arc::new(std::sync::Mutex::new("editor.exe".to_string()));
        let active = program.clone();
        engine.active_program = Some(Arc::new(move || active.lock().unwrap().clone()));
        engine.set_mappings(vec![mapping("F13", "F14", &["editor.exe"]), mapping("F15", "F16", &[])]);
        press(&mut engine, "F13");
        press(&mut engine, "F15");
        *program.lock().unwrap() = "mail.exe".to_string();
        engine.leave_programs();
        assert_eq!(engine.take_waiting(), [KeyEvent::release(key("F14"))]);
        assert_eq!(release(&mut engine, "F13"), Outcome::default(), "nothing is left of the rule");
        assert_eq!(press(&mut engine, "F13"), Outcome::default(), "the rule is not for this program");
        engine.set_suspended(true);
        assert_eq!((engine.take_waiting(), press(&mut engine, "F15")), (vec![KeyEvent::release(key("F16"))], Outcome::default()));
        engine.set_suspended(false);
        assert!(engine.toggle_mappings() && press(&mut engine, "F15").send.is_empty() && !engine.toggle_mappings());
        assert_eq!(press(&mut engine, "F15").send.len(), 1);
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
