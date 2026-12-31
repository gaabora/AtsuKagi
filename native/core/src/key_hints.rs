//! Key hints: the user holds Win, Alt or Ctrl for a moment, and a picture of the keyboard shows what the hotkeys with exactly these modifier keys do.
//! Here are the settings, the table of the hotkeys, the search with left and right modifier keys, and the states from the first press to the end.
//! It is only a picture: nothing here holds a key back, changes it or sends it. `windows/src/hint_window.rs` shows it.

use crate::action_text::parse_call;
use crate::hotkey::{Hotkey, Side};
use crate::hotkey_modes::{key_text, View};
use crate::input::Condition;
use crate::json::{object, Json};
use crate::keys::{Key, ModifierKind};
use crate::options::is_on_text;
use crate::window_patterns::{parse_list, Pattern};
use std::collections::BTreeMap;

/// The section of the config file, and the name of the plugin in the settings window.
pub const SECTION: &str = "KeyHints";
const DEFAULT_DELAY_MS: u64 = 600;
const LEAST_DELAY_MS: u64 = 200;
const MOST_DELAY_MS: u64 = 3000;

const KINDS: [ModifierKind; 4] = [ModifierKind::Ctrl, ModifierKind::Alt, ModifierKind::Shift, ModifierKind::Win];

/// The modifier keys that are down, each with its side. `ModSet` of the hotkey modes knows no sides, so it is not used here.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct HeldModifiers(u8);

impl HeldModifiers {
    /// Two bits for each kind, the left key first. The input hook keeps them in one number.
    pub fn from_bits(bits: u8) -> HeldModifiers {
        HeldModifiers(bits)
    }

    pub fn bits(self) -> u8 {
        self.0
    }

    /// Other keys, and the names without a side, change nothing.
    pub fn of(keys: impl IntoIterator<Item = Key>) -> HeldModifiers {
        keys.into_iter().fold(HeldModifiers::default(), HeldModifiers::with)
    }

    pub fn with(self, key: Key) -> HeldModifiers {
        let bit = HeldModifiers::all_keys().position(|known| known == key).map_or(0, |place| 1 << place);
        HeldModifiers(self.0 | bit)
    }

    fn all_keys() -> impl Iterator<Item = Key> {
        KINDS.into_iter().flat_map(|kind| [Key::modifier(kind, true), Key::modifier(kind, false)])
    }

    pub fn keys(self) -> Vec<Key> {
        HeldModifiers::all_keys().enumerate().filter(|(place, _)| self.0 & (1 << place) != 0).map(|(_, key)| key).collect()
    }

    pub fn is_empty(self) -> bool {
        self.0 == 0
    }

    fn sides_of(self, kind: ModifierKind) -> (bool, bool) {
        let place = KINDS.iter().position(|known| *known == kind).unwrap_or(0) * 2;
        (self.0 & (1 << place) != 0, self.0 & (2 << place) != 0)
    }

    fn has(self, kind: ModifierKind) -> bool {
        let (left, right) = self.sides_of(kind);
        left || right
    }

    /// True when the hotkey works with these modifier keys and needs each kind of them. The sides follow `modifiers_match` of the input engine.
    /// A hotkey with `*` shows only for the modifiers that its text names, else it would be in every picture.
    fn fits(self, hotkey: &Hotkey) -> bool {
        KINDS.iter().all(|kind| {
            let (left, right) = self.sides_of(*kind);
            match hotkey.modifiers.of(*kind) {
                Side::None => !left && !right,
                Side::Any => left || right,
                Side::Left => left,
                Side::Right => right,
            }
        })
    }
}

/// What a key of the picture says.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Hint {
    /// The text of an action. The page makes its name from the description, as in the menu of a hotkey mode.
    Action(String),
    /// `RemapKeyTo`: the key that comes out.
    Gives(Key),
    /// A key without a line in the config: its words and its group.
    Words(String, String),
}

impl Hint {
    /// `remap_target` is the first value of `RemapKeyTo`, or None for another action.
    pub fn of_action(action_text: &str, remap_target: Option<&str>) -> Hint {
        remap_target.and_then(Key::from_name).map_or_else(|| Hint::Action(action_text.to_string()), Hint::Gives)
    }
}

/// One hotkey that works now.
#[derive(Clone)]
pub struct HintHotkey {
    pub hotkey: Hotkey,
    /// The windows where it is off. The same check as in the input engine.
    pub condition: Option<Condition>,
    pub hint: Hint,
}

/// What the page draws for the modifier keys that are down.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Picture {
    pub held: HeldModifiers,
    pub keys: Vec<(Key, Hint)>,
    /// The number of hotkeys after one more modifier key.
    pub more: Vec<(Key, usize)>,
}

impl Picture {
    pub fn is_empty(&self) -> bool {
        self.keys.is_empty() && self.more.is_empty()
    }

    /// The state for the page. `labels` gives the name and the group (the module) of an action.
    pub fn json(&self, view: View, labels: &dyn Fn(&str) -> (String, String)) -> Json {
        let mut names: Vec<(String, Json)> = Vec::new();
        let mut keys = Vec::new();
        for (key, hint) in &self.keys {
            let mut fields = vec![("key", Json::from(key_text(*key)))];
            match hint {
                Hint::Action(action) => {
                    let name = parse_call(action).name;
                    if !names.iter().any(|(known, _)| *known == name) {
                        let (label, group) = labels(&name);
                        names.push((name, object([("label", label.into()), ("group", group.into())])));
                    }
                    fields.push(("action", action.as_str().into()));
                }
                Hint::Gives(given) => fields.push(("gives", given.name().into())),
                Hint::Words(label, group) => fields.extend([("label", label.as_str().into()), ("group", group.as_str().into())]),
            }
            keys.push(Json::Object(fields.into_iter().map(|(name, value)| (name.to_string(), value)).collect()));
        }
        object([
            ("type", "hints".into()),
            ("view", view.name().into()),
            ("held", Json::List(self.held.keys().into_iter().map(|key| key.name().into()).collect())),
            ("keys", Json::List(keys)),
            ("more", Json::Object(self.more.iter().map(|(key, count)| (key.name(), Json::from(*count as u32))).collect())),
            ("actions", Json::Object(names)),
        ])
    }
}

/// The picture for these modifier keys. The hotkeys come in the order of their subscription.
/// Combinations `A & B`, buttons of gamepads and hotkeys on a modifier key alone have no place in it.
pub fn picture(hotkeys: &[HintHotkey], held: HeldModifiers) -> Picture {
    // A condition reads windows, so each one is asked one time at most.
    let mut answers: Vec<Option<bool>> = vec![None; hotkeys.len()];
    let mut layer = |held: HeldModifiers| {
        let mut best: BTreeMap<Key, ((bool, bool, bool), usize)> = BTreeMap::new();
        for (place, entry) in hotkeys.iter().enumerate() {
            let hotkey = &entry.hotkey;
            if hotkey.prefix.is_some() || hotkey.key.is_gamepad() || hotkey.key.modifier_kind().is_some() || !held.fits(hotkey) {
                continue;
            }
            if !*answers[place].get_or_insert_with(|| entry.condition.as_ref().is_none_or(|condition| condition())) {
                continue;
            }
            // The order of the input engine for two hotkeys of one key.
            let rank = (hotkey.on_release, hotkey.wildcard, entry.condition.is_none());
            if best.get(&hotkey.key).is_none_or(|(known, _)| rank < *known) {
                best.insert(hotkey.key, (rank, place));
            }
        }
        best
    };
    let keys = layer(held).into_iter().map(|(key, (_, place))| (key, hotkeys[place].hint.clone())).collect();
    let next = HeldModifiers::all_keys().filter(|key| key.modifier_kind().is_some_and(|kind| !held.has(kind)));
    let more = next.map(|key| (key, layer(held.with(key)).len())).filter(|(_, count)| *count > 0).collect();
    Picture { held, keys, more }
}

/// The settings of the section `[KeyHints]`.
#[derive(Clone, Debug, PartialEq)]
pub struct HintSettings {
    pub is_on: bool,
    pub delay_ms: u64,
    pub view: View,
    /// The kinds of modifier keys that open the picture. Shift is never one of them.
    pub openers: Vec<ModifierKind>,
    /// The programs where the picture stays closed.
    pub closed_in: Vec<Pattern>,
    /// Screenshots, recordings and streams do not get the picture.
    pub is_out_of_capture: bool,
}

impl HintSettings {
    /// `get` gives the text of a setting, None when the config has none.
    pub fn read(get: impl Fn(&str) -> Option<String>) -> HintSettings {
        let is_on = |name: &str| get(name).is_none_or(|text| is_on_text(&text));
        let delay = get("DelayMs").and_then(|text| text.trim().parse::<u64>().ok()).unwrap_or(DEFAULT_DELAY_MS);
        let is_list = get("View").is_some_and(|text| text.trim().eq_ignore_ascii_case(View::List.name()));
        let openers = [("OpenWithWin", ModifierKind::Win), ("OpenWithAlt", ModifierKind::Alt), ("OpenWithCtrl", ModifierKind::Ctrl)];
        HintSettings {
            is_on: is_on("Enabled"),
            delay_ms: delay.clamp(LEAST_DELAY_MS, MOST_DELAY_MS),
            view: if is_list { View::List } else { View::Keyboard },
            openers: openers.into_iter().filter(|(name, _)| is_on(name)).map(|(_, kind)| kind).collect(),
            closed_in: parse_list(&get("ClosedIn").unwrap_or_default()),
            is_out_of_capture: get("HideFromCapture").is_some_and(|text| is_on_text(&text)),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
enum State {
    #[default]
    Idle,
    /// A modifier key is down, and the picture comes at this time.
    Waiting(u64),
    Shown,
    /// Another key was pressed. Nothing comes until all modifier keys are up.
    Blocked,
}

/// What the window must do after an event.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HintStep {
    Nothing,
    /// Call `on_time` after this many milliseconds.
    Wait(u64),
    /// Show the picture for `held`, or change it.
    Show,
    Hide,
}

/// The way from the first modifier key to the end of the picture. The times are milliseconds of any clock that only goes forward.
#[derive(Debug, Default)]
pub struct HintStates {
    state: State,
    held: HeldModifiers,
}

impl HintStates {
    pub fn held(&self) -> HeldModifiers {
        self.held
    }

    pub fn is_shown(&self) -> bool {
        self.state == State::Shown
    }

    /// Other modifier keys are down now.
    pub fn on_modifiers(&mut self, held: HeldModifiers, settings: &HintSettings, now: u64) -> HintStep {
        let is_same = self.held == held;
        self.held = held;
        let can_open = settings.openers.iter().any(|kind| held.has(*kind));
        match self.state {
            State::Blocked if !held.is_empty() => HintStep::Nothing,
            State::Idle if can_open => {
                self.state = State::Waiting(now + settings.delay_ms);
                HintStep::Wait(settings.delay_ms)
            }
            State::Waiting(_) if can_open => HintStep::Nothing,
            State::Shown if can_open => if is_same { HintStep::Nothing } else { HintStep::Show },
            // Nothing is down, or only Shift, which never opens the picture.
            _ => self.leave(State::Idle),
        }
    }

    /// A wait ended. An old wait comes too early for the state and does nothing.
    pub fn on_time(&mut self, now: u64) -> HintStep {
        match self.state {
            State::Waiting(due) if now >= due => {
                self.state = State::Shown;
                HintStep::Show
            }
            _ => HintStep::Nothing,
        }
    }

    /// Another key, a mouse button or the wheel was pressed, or the picture may not show now: it stays away until all modifier keys are up.
    pub fn block(&mut self) -> HintStep {
        let next = if self.held.is_empty() { State::Idle } else { State::Blocked };
        self.leave(next)
    }

    fn leave(&mut self, next: State) -> HintStep {
        let was_shown = self.is_shown();
        self.state = next;
        if was_shown { HintStep::Hide } else { HintStep::Nothing }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
    use std::sync::Arc;

    fn held(names: &str) -> HeldModifiers {
        HeldModifiers::of(names.split_whitespace().map(|name| Key::from_name(name).unwrap()))
    }

    fn entry(hotkey: &str, action: &str) -> HintHotkey {
        HintHotkey { hotkey: Hotkey::parse(hotkey).unwrap(), condition: None, hint: Hint::Action(action.to_string()) }
    }

    /// The keys of the picture as "key action", and the modifier keys with more hotkeys.
    fn shown(hotkeys: &[HintHotkey], names: &str) -> (Vec<String>, Vec<String>) {
        let found = picture(hotkeys, held(names));
        let keys = found.keys.iter().map(|(key, hint)| match hint {
            Hint::Action(text) | Hint::Words(text, _) => format!("{} {text}", key.name()),
            Hint::Gives(given) => format!("{} > {}", key.name(), given.name()),
        });
        (keys.collect(), found.more.iter().map(|(key, count)| format!("{} {count}", key.name())).collect())
    }

    #[test]
    fn held_keys_keep_their_sides() {
        let both = held("LCtrl RAlt");
        assert_eq!(both.keys().into_iter().map(Key::name).collect::<Vec<_>>(), ["LCtrl", "RAlt"]);
        assert_eq!(HeldModifiers::from_bits(both.bits()), both);
        assert!(held("A Shift F1").is_empty(), "a name without a side is no real key");
        assert_eq!(held("LShift RShift LWin RWin LCtrl RCtrl LAlt RAlt").bits(), 255);
    }

    #[test]
    fn only_hotkeys_with_exactly_the_held_modifiers_show() {
        let hotkeys = [entry("#E", "one"), entry("+#E", "two"), entry("#^E", "three"), entry("F1", "plain"), entry("#WheelUp", "wheel")];
        assert_eq!(shown(&hotkeys, "LWin").0, ["WheelUp wheel", "E one"]);
        assert_eq!(shown(&hotkeys, "RWin LShift").0, ["E two"]);
        assert_eq!(shown(&hotkeys, "LAlt"), (vec![], vec![]));
    }

    #[test]
    fn a_side_of_a_hotkey_counts() {
        let hotkeys = [entry(">!J", "right"), entry("!K", "any"), entry("<!L", "left"), entry("<^>!Q", "altgr"), entry("^!W", "both")];
        assert_eq!(shown(&hotkeys, "RAlt").0, ["J right", "K any"]);
        assert_eq!(shown(&hotkeys, "LAlt").0, ["K any", "L left"]);
        // AltGr of many layouts is the left Ctrl with the right Alt. A hotkey of the right Alt alone does not work then in the engine too.
        assert_eq!(shown(&hotkeys, "LCtrl RAlt").0, ["Q altgr", "W both"]);
        assert_eq!(shown(&hotkeys, "RCtrl RAlt").0, ["W both"]);
    }

    #[test]
    fn the_sides_are_the_ones_of_the_input_engine() {
        use crate::input::{InputEngine, KeyEvent};
        for text in ["!K", ">!K", "<!K", "<^>!K", "^!K", "+#K", "<+K"] {
            for bits in 1..=255u8 {
                let held = HeldModifiers::from_bits(bits);
                let mut engine = InputEngine::default();
                engine.subscribe(Hotkey::parse(text).unwrap(), None, false);
                for key in held.keys() {
                    engine.on_event(KeyEvent::press(key));
                }
                let fires = !engine.on_event(KeyEvent::press(Key::from_name("K").unwrap())).fired.is_empty();
                assert_eq!(!picture(&[entry(text, "")], held).keys.is_empty(), fires, "{text} with {:?}", held.keys().into_iter().map(Key::name).collect::<Vec<_>>());
            }
        }
    }

    #[test]
    fn one_more_modifier_key_tells_its_number() {
        let hotkeys = [entry("#E", "one"), entry("+#E", "two"), entry("+#F", "three"), entry("#>!J", "right"), entry("^E", "other")];
        assert_eq!(shown(&hotkeys, "LWin").1, ["RAlt 1", "LShift 2", "RShift 2"]);
        assert_eq!(shown(&hotkeys, "LWin LShift").1, Vec::<String>::new());
    }

    #[test]
    fn combinations_gamepads_and_modifier_keys_have_no_place() {
        let hotkeys = [entry("CapsLock & W", "a"), entry("^2Joy1", "b"), entry("^LWin", "c"), entry("*F1", "d"), entry("*^F2", "e")];
        assert_eq!(shown(&hotkeys, "LCtrl").0, ["F2 e"]);
    }

    #[test]
    fn a_hotkey_that_is_off_in_this_window_does_not_show() {
        let (is_on, asked) = (Arc::new(AtomicBool::new(false)), Arc::new(AtomicUsize::new(0)));
        let (inside, count) = (is_on.clone(), asked.clone());
        let condition: Condition = Arc::new(move || {
            count.fetch_add(1, Ordering::Relaxed);
            inside.load(Ordering::Relaxed)
        });
        let hotkeys = [entry("!E", "everywhere"), HintHotkey { condition: Some(condition), ..entry("!E", "here") }];
        assert_eq!(shown(&hotkeys, "LAlt").0, ["E everywhere"]);
        assert_eq!(asked.load(Ordering::Relaxed), 1);
        is_on.store(true, Ordering::Relaxed);
        assert_eq!(shown(&hotkeys, "LAlt").0, ["E here"], "the one for a special place wins, as in the engine");
    }

    #[test]
    fn of_two_hotkeys_the_engine_order_decides() {
        assert_eq!(shown(&[entry("*!E", "wide"), entry("!E", "exact")], "LAlt").0, ["E exact"]);
        assert_eq!(shown(&[entry("!E", "old"), entry("!E", "new")], "LAlt").0, ["E old"]);
        assert_eq!(shown(&[entry("!E up", "release"), entry("!E", "press")], "LAlt").0, ["E press"]);
    }

    #[test]
    fn the_page_gets_the_names_of_the_actions_and_the_given_keys() {
        let hotkeys = [entry("#.", "SwitchWorkspace(3)"), HintHotkey { hint: Hint::of_action("RemapKeyTo(1)", Some("1")), ..entry("#J", "") }, HintHotkey { hint: Hint::Words("Workspace up".into(), "Workspaces".into()), ..entry("#W", "") }, entry("+#A", "Other")];
        let state = picture(&hotkeys, held("LWin")).json(View::List, &|name| (format!("name of {name}"), "Group".to_string()));
        assert_eq!(state.write(), r#"{"type":"hints","view":"list","held":["LWin"],"keys":[{"key":"vkBE","action":"SwitchWorkspace(3)"},{"key":"J","gives":"1"},{"key":"W","label":"Workspace up","group":"Workspaces"}],"more":{"LShift":1,"RShift":1},"actions":{"SwitchWorkspace":{"label":"name of SwitchWorkspace","group":"Group"}}}"#);
        assert_eq!(Hint::of_action("RemapKeyTo(Nope)", Some("Nope")), Hint::Action("RemapKeyTo(Nope)".to_string()));
    }

    #[test]
    fn settings_have_defaults_and_limits() {
        let read = |text: &'static str| {
            let ini = crate::config::Ini::parse(&format!("[KeyHints]\n{text}"));
            HintSettings::read(|name| ini.get(SECTION, name).map(str::to_string))
        };
        let plain = read("");
        assert_eq!((plain.is_on, plain.delay_ms, plain.view, plain.openers.len(), plain.closed_in.len()), (true, 600, View::Keyboard, 3, 0));
        let own = read("Enabled=0\nDelayMs=5\nView=List\nOpenWithCtrl=0\nClosedIn=exe:game.exe, exe:b.exe\n");
        assert_eq!((own.is_on, own.delay_ms, own.view, own.closed_in.len()), (false, 200, View::List, 2));
        assert_eq!(own.openers, [ModifierKind::Win, ModifierKind::Alt]);
        assert!(!plain.is_out_of_capture && read("HideFromCapture=1").is_out_of_capture);
        assert_eq!((read("DelayMs=99999").delay_ms, read("DelayMs=x").delay_ms), (3000, 600));
    }

    fn settings() -> HintSettings {
        HintSettings::read(|_| None)
    }

    #[test]
    fn the_picture_comes_after_the_wait_and_follows_the_modifiers() {
        let (mut states, settings) = (HintStates::default(), settings());
        assert_eq!(states.on_modifiers(held("LWin"), &settings, 1000), HintStep::Wait(600));
        assert_eq!(states.on_time(1500), HintStep::Nothing);
        // A second modifier key during the wait does not start the wait again.
        assert_eq!(states.on_modifiers(held("LWin LCtrl"), &settings, 1550), HintStep::Nothing);
        assert_eq!((states.on_time(1600), states.is_shown()), (HintStep::Show, true));
        assert_eq!(states.on_modifiers(held("LWin LShift"), &settings, 1700), HintStep::Show);
        assert_eq!(states.held(), held("LWin LShift"));
        assert_eq!(states.on_modifiers(held("LWin LShift"), &settings, 1710), HintStep::Nothing);
        assert_eq!((states.on_modifiers(held(""), &settings, 1800), states.is_shown()), (HintStep::Hide, false));
    }

    #[test]
    fn a_short_press_opens_nothing_and_its_old_wait_does_nothing() {
        let (mut states, settings) = (HintStates::default(), settings());
        states.on_modifiers(held("LAlt"), &settings, 0);
        assert_eq!(states.on_modifiers(held(""), &settings, 100), HintStep::Nothing);
        assert_eq!(states.on_modifiers(held("LAlt"), &settings, 300), HintStep::Wait(600));
        assert_eq!(states.on_time(600), HintStep::Nothing, "this is the wait of the first press");
        assert_eq!(states.on_time(900), HintStep::Show);
    }

    #[test]
    fn another_key_closes_it_until_all_modifiers_are_up() {
        let (mut states, settings) = (HintStates::default(), settings());
        states.on_modifiers(held("LAlt"), &settings, 0);
        states.on_time(600);
        assert_eq!(states.block(), HintStep::Hide);
        assert_eq!(states.on_modifiers(held("LAlt LShift"), &settings, 700), HintStep::Nothing);
        assert_eq!(states.on_modifiers(held("LShift"), &settings, 800), HintStep::Nothing);
        assert_eq!(states.on_modifiers(held("LAlt LShift"), &settings, 900), HintStep::Nothing);
        assert_eq!(states.on_time(9000), HintStep::Nothing);
        assert_eq!(states.on_modifiers(held(""), &settings, 9100), HintStep::Nothing);
        assert_eq!(states.on_modifiers(held("LAlt"), &settings, 9200), HintStep::Wait(600));
        // The same during the wait: Alt+Tab opens nothing.
        assert_eq!(states.block(), HintStep::Nothing);
        assert_eq!(states.on_time(9800), HintStep::Nothing);
    }

    #[test]
    fn shift_and_a_kind_that_is_off_never_open_it() {
        let mut states = HintStates::default();
        let settings = HintSettings { openers: vec![ModifierKind::Win], ..settings() };
        assert_eq!(states.on_modifiers(held("LShift"), &settings, 0), HintStep::Nothing);
        assert_eq!(states.on_modifiers(held("LShift RCtrl"), &settings, 10), HintStep::Nothing);
        assert_eq!(states.on_modifiers(held("LShift RCtrl RWin"), &settings, 20), HintStep::Wait(600));
        assert_eq!(states.on_time(620), HintStep::Show);
        assert_eq!(states.on_modifiers(held("LShift"), &settings, 700), HintStep::Hide);
        assert_eq!(states.on_modifiers(held("LShift RWin"), &settings, 800), HintStep::Wait(600));
        assert_eq!(states.on_modifiers(held("LShift"), &settings, 900), HintStep::Nothing);
        assert_eq!(states.on_time(1400), HintStep::Nothing);
    }

    #[test]
    fn a_key_without_modifiers_blocks_nothing() {
        let mut states = HintStates::default();
        assert_eq!(states.block(), HintStep::Nothing);
        assert_eq!(states.on_modifiers(held("LWin"), &settings(), 0), HintStep::Wait(600));
    }
}
