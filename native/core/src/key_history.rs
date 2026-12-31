//! The key history for presentations and streams (`[KeyHistory]`): a strip on the screen shows the last key combinations, clicks and wheel steps.
//! Here are the settings, the filter that keeps typed text away, the folding of repeats, and the times. Nothing of it goes to the log, to a file or to a page that stays.

use crate::action_text::parse_call;
use crate::actions::{Action, Module};
use crate::hotkey_modes::key_text;
use crate::json::{object, Json};
use crate::key_hints::HeldModifiers;
use crate::keys::{Key, ModifierKind};
use crate::options::is_on_text;
use crate::Rect;
use std::collections::VecDeque;
use std::fmt;
use std::rc::Rc;

/// The section of the config file, and the name of the plugin in the settings window.
pub const SECTION: &str = "KeyHistory";
/// Letters that follow each other this fast stand in one entry.
const TEXT_PAUSE_MS: u64 = 1500;
const MOST_LETTERS: usize = 16;
/// The room between the strip and the edges of the screen, at 96 DPI.
const MARGIN: i32 = 24;

/// Keys that write nothing. All other keys count as text, also a key that this list does not know: a mistake here must hide a key and not show one.
const SPECIAL: [&str; 55] = [
    "Backspace", "Tab", "Enter", "Esc", "CapsLock", "ScrollLock", "NumLock", "PrintScreen", "Pause", "Insert", "Delete", "Home", "End", "PgUp", "PgDn", "Up", "Down", "Left", "Right", "AppsKey", "Sleep",
    "NumpadEnter", "NumpadIns", "NumpadEnd", "NumpadDown", "NumpadPgDn", "NumpadLeft", "NumpadClear", "NumpadRight", "NumpadHome", "NumpadUp", "NumpadPgUp", "NumpadDel",
    "Browser_Back", "Browser_Forward", "Browser_Refresh", "Browser_Stop", "Browser_Search", "Browser_Favorites", "Browser_Home", "Volume_Mute", "Volume_Down", "Volume_Up",
    "Media_Next", "Media_Prev", "Media_Stop", "Media_Play_Pause", "Launch_Mail", "Launch_Media", "Launch_App1", "Launch_App2",
    "XButton1", "XButton2", "WheelLeft", "WheelRight",
];

/// What the strip shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Shows {
    All,
    Keys,
    Mouse,
}

/// One press of a real key, button or wheel step. `Debug` never tells the key, so no line of a log can have it.
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct Pressed {
    pub key: Key,
    pub held: HeldModifiers,
    /// Haribol holds the key back for a hotkey, so no program gets a letter of it.
    pub is_own: bool,
}

impl fmt::Debug for Pressed {
    fn fmt(&self, formatter: &mut fmt::Formatter) -> fmt::Result {
        formatter.write_str("Pressed(..)")
    }
}

impl Pressed {
    /// True when this press can write a letter, a digit or a sign into a program.
    pub fn is_text(self) -> bool {
        let name = self.key.name();
        let is_function_key = name.len() > 1 && name.starts_with('F') && name[1..].bytes().all(|byte| byte.is_ascii_digit());
        if self.key.is_mouse() || is_function_key || SPECIAL.contains(&name.as_str()) {
            return false;
        }
        let held = self.held.keys();
        let has = |kind: ModifierKind| held.iter().any(|key| key.modifier_kind() == Some(kind));
        if has(ModifierKind::Win) {
            return false;
        }
        // AltGr is the right Alt, on many layouts together with the left Ctrl. It writes signs such as @, but a hotkey of Haribol writes nothing.
        if held.contains(&Key::modifier(ModifierKind::Alt, false)) {
            return !self.is_own;
        }
        // Alt with digits of the number block writes the letter of a code.
        if has(ModifierKind::Alt) && !has(ModifierKind::Ctrl) && name.starts_with("Numpad") {
            return true;
        }
        !has(ModifierKind::Ctrl) && !has(ModifierKind::Alt)
    }

    /// The hook asks this before it sends anything, and the history asks it again. A modifier key alone is no entry.
    pub fn may_show(self, shows: Shows, has_letters: bool) -> bool {
        let is_wanted = match shows {
            Shows::All => true,
            Shows::Keys => !self.key.is_mouse(),
            Shows::Mouse => self.key.is_mouse(),
        };
        is_wanted && self.key.modifier_kind().is_none() && !self.key.is_gamepad() && (has_letters || !self.is_text())
    }
}

/// Is the text field with the focus a password field?
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Secret {
    No,
    Yes,
    /// The system did not answer yet, or cannot tell. Text stays hidden then.
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HistorySettings {
    /// `tl`, `tc`, `tr`, `bl`, `bc` or `br`.
    pub place: String,
    pub size_percent: u32,
    pub most_entries: usize,
    pub stay_ms: u64,
    pub shows: Shows,
    pub has_circles: bool,
    /// Letters, digits and signs too. Off by default: a password could be seen.
    pub has_letters: bool,
}

impl HistorySettings {
    pub fn read(get: impl Fn(&str) -> Option<String>) -> HistorySettings {
        let number = |name: &str, default: u64, least: u64, most: u64| get(name).and_then(|text| text.trim().parse::<u64>().ok()).unwrap_or(default).clamp(least, most);
        let place = get("Place").map(|text| text.trim().to_lowercase()).filter(|place| ["tl", "tc", "tr", "bl", "bc", "br"].contains(&place.as_str()));
        HistorySettings {
            place: place.unwrap_or_else(|| "bc".to_string()),
            size_percent: number("Size", 100, 50, 300) as u32,
            most_entries: number("Entries", 5, 1, 12) as usize,
            stay_ms: number("Seconds", 4, 1, 60) * 1000,
            shows: match get("Shows").unwrap_or_default().trim().to_lowercase().as_str() {
                "keys" => Shows::Keys,
                "mouse" => Shows::Mouse,
                _ => Shows::All,
            },
            has_circles: get("ClickCircles").is_none_or(|text| is_on_text(&text)),
            has_letters: get("Letters").is_some_and(|text| is_on_text(&text)),
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
struct Entry {
    id: u64,
    /// `AltGr`, or the kinds of the modifier keys without a side.
    modifiers: Vec<&'static str>,
    /// One key, or more letters that were typed one after another.
    keys: Vec<Key>,
    /// The name of the action of an own hotkey.
    label: Option<String>,
    count: u32,
    is_text: bool,
    /// The time of the last press.
    at: u64,
}

/// The entries on the screen. The times are milliseconds of any clock that only goes forward.
#[derive(Default)]
pub struct KeyHistory {
    is_on: bool,
    entries: VecDeque<Entry>,
    last_id: u64,
}

fn modifier_names(held: HeldModifiers) -> Vec<&'static str> {
    let keys = held.keys();
    let has = |kind: ModifierKind, left: bool| keys.contains(&Key::modifier(kind, left));
    let is_alt_gr = has(ModifierKind::Ctrl, true) && has(ModifierKind::Alt, false);
    let kinds = [
        ("Win", has(ModifierKind::Win, true) || has(ModifierKind::Win, false)),
        ("Ctrl", has(ModifierKind::Ctrl, false) || (has(ModifierKind::Ctrl, true) && !is_alt_gr)),
        ("Alt", has(ModifierKind::Alt, true) || (has(ModifierKind::Alt, false) && !is_alt_gr)),
        ("AltGr", is_alt_gr),
        ("Shift", has(ModifierKind::Shift, true) || has(ModifierKind::Shift, false)),
    ];
    kinds.into_iter().filter(|(_, is_down)| *is_down).map(|(name, _)| name).collect()
}

impl KeyHistory {
    pub fn is_on(&self) -> bool {
        self.is_on
    }

    /// The history starts empty, and nothing stays after the end.
    pub fn set_on(&mut self, is_on: bool) {
        self.is_on = is_on;
        self.clear();
    }

    /// For suspend and the lock screen.
    pub fn clear(&mut self) {
        self.entries.clear();
    }

    /// True: the strip changed.
    pub fn push(&mut self, pressed: Pressed, label: Option<String>, secret: Secret, settings: &HistorySettings, now: u64) -> bool {
        let is_text = pressed.is_text();
        if !self.is_on || !pressed.may_show(settings.shows, settings.has_letters) || (is_text && secret != Secret::No) {
            return false;
        }
        self.expire(settings, now);
        let modifiers = modifier_names(pressed.held);
        if let Some(last) = self.entries.back_mut() {
            if is_text && last.is_text && last.keys.len() < MOST_LETTERS && now.saturating_sub(last.at) < TEXT_PAUSE_MS && last.modifiers == modifiers {
                last.keys.push(pressed.key);
                last.at = now;
                return true;
            }
            if !is_text && last.modifiers == modifiers && last.keys == [pressed.key] && last.label == label {
                last.count += 1;
                last.at = now;
                return true;
            }
        }
        self.last_id += 1;
        self.entries.push_back(Entry { id: self.last_id, modifiers, keys: vec![pressed.key], label, count: 1, is_text, at: now });
        while self.entries.len() > settings.most_entries {
            self.entries.pop_front();
        }
        true
    }

    /// Takes the entries away whose time is over. True: the strip changed.
    pub fn expire(&mut self, settings: &HistorySettings, now: u64) -> bool {
        let before = self.entries.len();
        self.entries.retain(|entry| now.saturating_sub(entry.at) < settings.stay_ms);
        self.entries.len() != before
    }

    /// The milliseconds until the next entry goes away.
    pub fn next_end(&self, settings: &HistorySettings, now: u64) -> Option<u64> {
        self.entries.iter().map(|entry| (entry.at + settings.stay_ms).saturating_sub(now)).min()
    }

    /// The state for the page of the strip. The page keeps only the last one.
    pub fn json(&self, settings: &HistorySettings) -> Json {
        let entries = self.entries.iter().map(|entry| {
            object([
                ("id", (entry.id as f64).into()),
                ("modifiers", Json::List(entry.modifiers.iter().map(|name| (*name).into()).collect())),
                ("keys", Json::List(entry.keys.iter().map(|key| key_text(*key).into()).collect())),
                ("label", entry.label.as_deref().unwrap_or_default().into()),
                ("count", entry.count.into()),
            ])
        });
        object([("type", "history".into()), ("on", self.is_on.into()), ("place", settings.place.as_str().into()), ("size", settings.size_percent.into()), ("letters", settings.has_letters.into()), ("entries", Json::List(entries.collect()))])
    }
}

/// The place of the strip in the work area of a monitor, for its size in pixels. None: the size is not usable.
pub fn strip_place((work, dpi): (Rect, u32), (width, height): (i32, i32), place: &str) -> Option<Rect> {
    let margin = MARGIN * dpi as i32 / 96;
    let (width, height) = (width.min(work.width), height.min(work.height));
    let left = match place.get(1..) {
        Some("l") => work.left + margin.min(work.width - width),
        Some("r") => work.left + (work.width - width - margin).max(0),
        _ => work.left + (work.width - width) / 2,
    };
    let top = if place.starts_with('t') { work.top + margin.min(work.height - height) } else { work.top + (work.height - height - margin).max(0) };
    (width > 0 && height > 0).then_some(Rect { left, top, width, height })
}

/// The name of the action for the strip. A value of the action can be private, for example the text of `Speak`, so only the name of the action counts.
pub fn label_of(action_text: &str, labels: impl FnOnce(&str) -> String) -> String {
    labels(&parse_call(action_text).name)
}

pub struct KeyHistoryModule {
    /// Turns the history on or off and gives the new state, or the reason why it cannot.
    pub toggle: Rc<dyn Fn() -> Result<bool, String>>,
}

impl Module for KeyHistoryModule {
    fn id(&self) -> &'static str {
        SECTION
    }

    fn actions(&self) -> Vec<Action> {
        let toggle = self.toggle.clone();
        vec![Action {
            name: "ToggleKeyHistory",
            description: "Show the last keys and clicks on the screen, or stop it",
            params: Vec::new(),
            handler: Box::new(move |invocation| {
                let is_on = toggle().map_err(|problem| format!("ToggleKeyHistory: {problem}"))?;
                invocation.registry.note_state(is_on);
                Ok(true)
            }),
        }]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn held(names: &str) -> HeldModifiers {
        HeldModifiers::of(names.split_whitespace().map(|name| Key::from_name(name).unwrap()))
    }

    fn press(modifiers: &str, key: &str) -> Pressed {
        Pressed { key: Key::from_name(key).unwrap(), held: held(modifiers), is_own: false }
    }

    fn settings(text: &str) -> HistorySettings {
        let ini = crate::config::Ini::parse(&format!("[{SECTION}]\n{text}"));
        HistorySettings::read(|name| ini.get(SECTION, name).map(str::to_string))
    }

    fn history() -> KeyHistory {
        let mut history = KeyHistory::default();
        history.set_on(true);
        history
    }

    /// The entries as "Ctrl C x2 [label]".
    fn shown(history: &KeyHistory) -> Vec<String> {
        history.entries.iter().map(|entry| {
            let keys: Vec<String> = entry.modifiers.iter().map(|name| name.to_string()).chain(entry.keys.iter().map(|key| key.name())).collect();
            format!("{}{}{}", keys.join(" "), if entry.count > 1 { format!(" x{}", entry.count) } else { String::new() }, entry.label.as_ref().map(|label| format!(" [{label}]")).unwrap_or_default())
        }).collect()
    }

    /// Letters, digits, signs, the space key and the number block.
    fn text_keys() -> Vec<Key> {
        let names = (b'A'..=b'Z').chain(b'0'..=b'9').map(|byte| (byte as char).to_string()).chain([";", "=", ",", "-", ".", "/", "`", "[", "\\", "]", "'", "Space"].map(String::from));
        let pad = (0..=9).map(|digit| format!("Numpad{digit}")).chain(["NumpadDot", "NumpadDiv", "NumpadMult", "NumpadAdd", "NumpadSub"].map(String::from));
        names.chain(pad).map(|name| Key::from_name(&name).unwrap()).collect()
    }

    #[test]
    fn with_the_default_settings_no_typed_letter_comes_out() {
        let settings = settings("");
        assert!(!settings.has_letters);
        for key in text_keys() {
            for typed in ["", "LShift", "RShift", "LShift RShift", "RAlt", "LCtrl RAlt", "LCtrl RAlt LShift", "LCtrl RAlt RShift"] {
                let pressed = Pressed { key, held: held(typed), is_own: false };
                assert!(pressed.is_text() && !pressed.may_show(settings.shows, settings.has_letters), "{typed} {}", key.name());
                for secret in [Secret::No, Secret::Yes, Secret::Unknown] {
                    let mut history = history();
                    assert!(!history.push(pressed, None, secret, &settings, 0));
                    assert_eq!(history.json(&settings).get("entries").and_then(Json::list).map(<[Json]>::len), Some(0));
                }
            }
            // A hotkey on a letter alone, for example in a hotkey mode, stays away too.
            assert!(!Pressed { key, held: held("LShift"), is_own: true }.may_show(Shows::All, false));
        }
        // Alt with the number block writes a letter by its code.
        assert!(!press("LAlt", "Numpad1").may_show(Shows::All, false));
    }

    #[test]
    fn each_key_is_text_or_is_known_as_special() {
        let texts = text_keys();
        for key in Key::all() {
            let pressed = Pressed { key, held: HeldModifiers::default(), is_own: false };
            let is_quiet = key.is_mouse() || key.modifier_kind().is_some();
            assert_eq!(pressed.may_show(Shows::All, false), !texts.contains(&key) && key.modifier_kind().is_none(), "{}", key.name());
            assert!(is_quiet || pressed.may_show(Shows::All, true), "{}", key.name());
        }
        for name in SPECIAL {
            assert!(Key::from_name(name).is_some(), "{name}");
        }
    }

    #[test]
    fn combinations_special_keys_and_the_mouse_show() {
        let settings = settings("Entries=12");
        let mut history = history();
        for (time, (modifiers, key)) in [("LCtrl", "C"), ("LAlt", "Tab"), ("RWin LShift", "S"), ("LCtrl LAlt", "Q"), ("", "F5"), ("LShift", "Left"), ("", "LButton"), ("LCtrl", "WheelUp"), ("LCtrl RAlt", "Enter")].into_iter().enumerate() {
            assert!(history.push(press(modifiers, key), None, Secret::Unknown, &settings, time as u64), "{modifiers} {key}");
        }
        // A modifier key alone is no entry.
        assert!(!history.push(press("LCtrl", "LCtrl"), None, Secret::No, &settings, 20));
        assert_eq!(shown(&history), ["Ctrl C", "Alt Tab", "Win Shift S", "Ctrl Alt Q", "F5", "Shift Left", "LButton", "Ctrl WheelUp", "AltGr Enter"]);
    }

    #[test]
    fn an_own_hotkey_has_its_action_and_repeats_have_a_count() {
        let settings = settings("");
        let mut history = history();
        let hotkey = Pressed { is_own: true, ..press("LCtrl RAlt", "E") };
        history.push(hotkey, Some("Open the panel".into()), Secret::No, &settings, 0);
        history.push(hotkey, Some("Open the panel".into()), Secret::No, &settings, 30);
        history.push(press("LWin", "Enter"), None, Secret::No, &settings, 60);
        history.push(press("LWin", "Enter"), Some("Terminal".into()), Secret::No, &settings, 90);
        assert_eq!(shown(&history), ["AltGr E x2 [Open the panel]", "Win Enter", "Win Enter [Terminal]"]);
        assert_eq!(label_of("Speak(\"my secret\")", |name| format!("<{name}>")), "<Speak>");
    }

    #[test]
    fn letters_show_only_with_their_setting_and_never_in_a_password() {
        let settings = settings("Letters=1");
        let mut history = history();
        for (time, key) in ["H", "I", "1"].into_iter().enumerate() {
            assert!(history.push(press("", key), None, Secret::No, &settings, time as u64 * 100));
        }
        for secret in [Secret::Yes, Secret::Unknown] {
            assert!(!history.push(press("LShift", "P"), None, secret, &settings, 400));
        }
        assert!(history.push(press("", "Enter"), None, Secret::Yes, &settings, 500));
        history.push(press("", "A"), None, Secret::No, &settings, 600);
        history.push(press("", "A"), None, Secret::No, &settings, 2200);
        assert_eq!(shown(&history), ["H I 1", "Enter", "A", "A"]);
    }

    #[test]
    fn entries_go_after_their_time_and_at_the_end() {
        let settings = settings("Entries=2\nSeconds=3");
        let mut history = history();
        for (time, key) in [(0, "F1"), (1000, "F2"), (2000, "F3")] {
            history.push(press("", key), None, Secret::No, &settings, time);
        }
        assert_eq!(shown(&history), ["F2", "F3"]);
        assert_eq!(history.next_end(&settings, 2500), Some(1500));
        assert!(!history.expire(&settings, 3999) && history.expire(&settings, 4000));
        assert_eq!(shown(&history), ["F3"]);
        // A repeat stays longer.
        history.push(press("", "F3"), None, Secret::No, &settings, 4500);
        assert!(!history.expire(&settings, 7000) && history.expire(&settings, 7500));
        assert_eq!(history.next_end(&settings, 7500), None);
        history.push(press("", "F4"), None, Secret::No, &settings, 8000);
        history.clear();
        assert!(shown(&history).is_empty() && history.is_on());
        history.push(press("", "F4"), None, Secret::No, &settings, 8000);
        history.set_on(false);
        assert!(shown(&history).is_empty());
        assert!(!history.push(press("", "F5"), None, Secret::No, &settings, 8100), "it takes nothing while it is off");
    }

    #[test]
    fn only_keys_or_only_the_mouse() {
        let may = |text: &str, pressed: Pressed| pressed.may_show(settings(text).shows, false);
        assert_eq!([may("Shows=keys", press("", "LButton")), may("Shows=keys", press("", "F1"))], [false, true]);
        assert_eq!([may("Shows=mouse", press("", "WheelUp")), may("Shows=mouse", press("LCtrl", "C"))], [true, false]);
    }

    #[test]
    fn settings_have_defaults_and_limits() {
        let plain = settings("");
        assert_eq!((plain.place.as_str(), plain.size_percent, plain.most_entries, plain.stay_ms, plain.shows, plain.has_circles, plain.has_letters), ("bc", 100, 5, 4000, Shows::All, true, false));
        let own = settings("Place=TR\nSize=5\nEntries=99\nSeconds=0\nShows=Mouse\nClickCircles=0\nLetters=1");
        assert_eq!((own.place.as_str(), own.size_percent, own.most_entries, own.stay_ms, own.shows, own.has_circles, own.has_letters), ("tr", 50, 12, 1000, Shows::Mouse, false, true));
        assert_eq!(settings("Place=moon").place, "bc");
    }

    #[test]
    fn the_strip_stays_at_its_edge() {
        let work = Rect { left: 1920, top: 0, width: 2000, height: 1000 };
        let place = |name: &str| strip_place((work, 96), (400, 60), name).map(|place| (place.left, place.top)).unwrap();
        assert_eq!([place("tl"), place("tc"), place("tr")], [(1944, 24), (2720, 24), (3496, 24)]);
        assert_eq!([place("bl"), place("bc"), place("br")], [(1944, 916), (2720, 916), (3496, 916)]);
        assert_eq!(strip_place((work, 192), (400, 60), "br").unwrap().left, 3472);
        let wide = strip_place((work, 96), (9000, 60), "bl").unwrap();
        assert_eq!((wide.left, wide.width), (1920, 2000));
        assert_eq!(strip_place((work, 96), (0, 60), "bc"), None);
    }

    #[test]
    fn a_line_of_a_log_cannot_tell_the_key() {
        assert_eq!(format!("{:?}", press("LCtrl", "Q")), "Pressed(..)");
    }

    #[test]
    fn the_page_gets_the_entries() {
        let settings = settings("");
        let mut history = history();
        history.push(press("LWin", "."), Some("Workspace 3".into()), Secret::No, &settings, 0);
        assert_eq!(history.json(&settings).write(), r#"{"type":"history","on":true,"place":"bc","size":100,"letters":false,"entries":[{"id":1,"modifiers":["Win"],"keys":["vkBE"],"label":"Workspace 3","count":1}]}"#);
    }
}
