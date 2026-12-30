//! The keys, mouse buttons and wheel steps that Haribol knows, by name. The names are the ones of the config file.
//! The number of a key is only an identity inside Haribol. Each operating system backend has its own table from these names to its codes.

/// The named keys. The place in this list is the number of the key, so add new names at the end of a group only before a release.
const NAMED: &[&str] = &[
    "LButton", "RButton", "MButton", "XButton1", "XButton2", "WheelUp", "WheelDown", "WheelLeft", "WheelRight",
    "LShift", "RShift", "LCtrl", "RCtrl", "LAlt", "RAlt", "LWin", "RWin", "Shift", "Ctrl", "Alt", "Win",
    "Backspace", "Tab", "Enter", "Esc", "Space", "CapsLock", "ScrollLock", "NumLock", "PrintScreen", "Pause", "Insert", "Delete", "Home", "End", "PgUp", "PgDn", "Up", "Down", "Left", "Right", "AppsKey", "Sleep",
    "Numpad0", "Numpad1", "Numpad2", "Numpad3", "Numpad4", "Numpad5", "Numpad6", "Numpad7", "Numpad8", "Numpad9", "NumpadDot", "NumpadDiv", "NumpadMult", "NumpadAdd", "NumpadSub", "NumpadEnter",
    "NumpadIns", "NumpadEnd", "NumpadDown", "NumpadPgDn", "NumpadLeft", "NumpadClear", "NumpadRight", "NumpadHome", "NumpadUp", "NumpadPgUp", "NumpadDel",
    "Browser_Back", "Browser_Forward", "Browser_Refresh", "Browser_Stop", "Browser_Search", "Browser_Favorites", "Browser_Home", "Volume_Mute", "Volume_Down", "Volume_Up",
    "Media_Next", "Media_Prev", "Media_Stop", "Media_Play_Pause", "Launch_Mail", "Launch_Media", "Launch_App1", "Launch_App2",
    ";", "=", ",", "-", ".", "/", "`", "[", "\\", "]", "'",
];

/// Other names of the same keys.
const ALIASES: &[(&str, &str)] = &[
    ("Control", "Ctrl"), ("LControl", "LCtrl"), ("RControl", "RCtrl"), ("Escape", "Esc"), ("Return", "Enter"), ("Ins", "Insert"), ("Del", "Delete"), ("PageUp", "PgUp"), ("PageDown", "PgDn"), ("BS", "Backspace"),
    ("NumpadPageUp", "NumpadPgUp"), ("NumpadPageDown", "NumpadPgDn"),
];

/// Keys that the config file can name by their Windows code, as `vkBB`: `=`, and `;` or `[` at the start of a line, have another meaning in the file. Letters, digits and function keys have codes too, see `from_code`.
const CODES: &[(u16, &str)] = &[(0x01, "LButton"), (0x02, "RButton"), (0x04, "MButton"), (0x05, "XButton1"), (0x06, "XButton2"), (0x9C, "WheelLeft"), (0x9D, "WheelRight"), (0x9E, "WheelDown"), (0x9F, "WheelUp"), (0xBA, ";"), (0xBB, "="), (0xBC, ","), (0xBD, "-"), (0xBE, "."), (0xBF, "/"), (0xC0, "`"), (0xDB, "["), (0xDC, "\\"), (0xDD, "]"), (0xDE, "'")];

const LETTERS: u16 = 300;
const DIGITS: u16 = 330;
const FUNCTION_KEYS: u16 = 350;
/// The buttons of gamepads: 32 for each pad, and after them its directions.
const GAMEPADS: u16 = 1000;
const MOST_PADS: u8 = 16;
const MOST_BUTTONS: u8 = 32;
/// The D-pad and the sticks, in the order of `gamepad::PadState::down`: the D-pad, then the low and the high end of each of the six axes.
/// Only this core has these names. AutoHotkey can read `JoyPOV` and `JoyX`, but it has no hotkey for them, so the names differ from its own ones.
/// Windows does not tell what the axes after the first two are: often `U` and `R` are the right stick and `Z` the triggers.
const PAD_DIRECTIONS: [&str; 16] = ["PadUp", "PadRight", "PadDown", "PadLeft", "StickLeft", "StickRight", "StickUp", "StickDown", "ZMin", "ZMax", "RMin", "RMax", "UMin", "UMax", "VMin", "VMax"];
/// The places for one pad.
pub(crate) const PAD_KEYS: u8 = MOST_BUTTONS + PAD_DIRECTIONS.len() as u8;

/// One key, mouse button or wheel step.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Key(u16);

/// The four kinds of modifier keys.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ModifierKind {
    Ctrl,
    Shift,
    Alt,
    Win,
}

impl Key {
    /// Finds a key by its name. Upper and lower case are the same.
    pub fn from_name(name: &str) -> Option<Key> {
        let name = name.trim();
        let name = ALIASES.iter().find(|(alias, _)| alias.eq_ignore_ascii_case(name)).map_or(name, |(_, real)| real);
        if let Some(place) = NAMED.iter().position(|known| known.eq_ignore_ascii_case(name)) {
            return Some(Key(place as u16));
        }
        let bytes = name.as_bytes();
        if bytes.len() == 1 && bytes[0].is_ascii_alphabetic() {
            return Some(Key(LETTERS + (bytes[0].to_ascii_uppercase() - b'A') as u16));
        }
        if bytes.len() == 1 && bytes[0].is_ascii_digit() {
            return Some(Key(DIGITS + (bytes[0] - b'0') as u16));
        }
        if bytes.len() >= 2 && (bytes[0] == b'F' || bytes[0] == b'f') {
            if let Ok(number) = name[1..].parse::<u16>() {
                if (1..=24).contains(&number) {
                    return Some(Key(FUNCTION_KEYS + number));
                }
            }
        }
        name.get(..2).filter(|start| start.eq_ignore_ascii_case("vk")).and_then(|_| u16::from_str_radix(&name[2..], 16).ok()).and_then(Key::from_code)
    }

    /// A button of a gamepad, or after button 32 one of its directions. The pads and the buttons count from 1.
    pub fn gamepad(pad: u8, button: u8) -> Option<Key> {
        ((1..=MOST_PADS).contains(&pad) && (1..=PAD_KEYS).contains(&button)).then(|| Key(GAMEPADS + u16::from(pad - 1) * u16::from(PAD_KEYS) + u16::from(button - 1)))
    }

    /// Finds a button of a gamepad by the name of AutoHotkey: `1Joy2`, or `Joy2` for the first pad. A direction has an own name: `1JoyPadUp`, `1JoyStickLeft`. `from_name` does not know these names, because such a button is only good for a hotkey: nobody can send it or change it to another key.
    pub fn gamepad_from_name(name: &str) -> Option<Key> {
        let lower = name.trim().to_ascii_lowercase();
        let (pad, button) = lower.split_once("joy")?;
        let number = |text: &str| Some(text).filter(|text| !text.is_empty() && text.bytes().all(|byte| byte.is_ascii_digit())).and_then(|text| text.parse::<u8>().ok());
        let button = match PAD_DIRECTIONS.iter().position(|direction| direction.eq_ignore_ascii_case(button)) {
            Some(place) => MOST_BUTTONS + 1 + place as u8,
            None => number(button).filter(|button| *button <= MOST_BUTTONS)?,
        };
        Key::gamepad(if pad.is_empty() { 1 } else { number(pad)? }, button)
    }

    pub fn is_gamepad(self) -> bool {
        self.0 >= GAMEPADS
    }

    fn from_code(code: u16) -> Option<Key> {
        match code {
            0x30..=0x39 => Some(Key(DIGITS + code - 0x30)),
            0x41..=0x5A => Some(Key(LETTERS + code - 0x41)),
            0x70..=0x87 => Some(Key(FUNCTION_KEYS + code - 0x6F)),
            _ => CODES.iter().find(|(known, _)| *known == code).and_then(|(_, name)| Key::from_name(name)),
        }
    }

    /// The name of the key, as the config file writes it.
    pub fn name(self) -> String {
        match self.0 {
            number if (number as usize) < NAMED.len() => NAMED[number as usize].to_string(),
            number if (LETTERS..LETTERS + 26).contains(&number) => ((b'A' + (number - LETTERS) as u8) as char).to_string(),
            number if (DIGITS..DIGITS + 10).contains(&number) => ((b'0' + (number - DIGITS) as u8) as char).to_string(),
            number if number >= GAMEPADS => {
                let (pad, button) = ((number - GAMEPADS) / u16::from(PAD_KEYS) + 1, (number - GAMEPADS) % u16::from(PAD_KEYS));
                match button.checked_sub(u16::from(MOST_BUTTONS)) {
                    Some(place) => format!("{pad}Joy{}", PAD_DIRECTIONS[usize::from(place)]),
                    None => format!("{pad}Joy{}", button + 1),
                }
            }
            number => format!("F{}", number - FUNCTION_KEYS),
        }
    }

    /// The name with letters and digits only: a sign key gets its code, for example `vkBA`.
    pub fn plain_name(self) -> String {
        let name = self.name();
        match CODES.iter().find(|(_, known)| *known == name).filter(|_| name.len() == 1) {
            Some((code, _)) => format!("vk{code:02X}"),
            None => name,
        }
    }

    /// A wheel step has no release.
    pub fn is_wheel(self) -> bool {
        self.is_one_of(&["WheelUp", "WheelDown", "WheelLeft", "WheelRight"])
    }

    pub fn is_mouse(self) -> bool {
        self.is_wheel() || self.is_one_of(&["LButton", "RButton", "MButton", "XButton1", "XButton2"])
    }

    /// The kind of a modifier key, with or without a side.
    pub fn modifier_kind(self) -> Option<ModifierKind> {
        let name = self.name();
        match name.trim_start_matches(['L', 'R']) {
            "Ctrl" => Some(ModifierKind::Ctrl),
            "Shift" => Some(ModifierKind::Shift),
            "Alt" => Some(ModifierKind::Alt),
            "Win" => Some(ModifierKind::Win),
            _ => None,
        }
    }

    /// True for LShift, RCtrl and the other modifier keys that a keyboard really has. Shift, Ctrl, Alt and Win without a side are only names for "left or right".
    pub fn is_sided_modifier(self) -> bool {
        self.modifier_kind().is_some() && self.without_side() != self
    }

    /// LShift and RShift become Shift, and so on. Any other key stays the same.
    pub fn without_side(self) -> Key {
        if self.modifier_kind().is_none() {
            return self;
        }
        let name = self.name();
        Key::from_name(name.trim_start_matches(['L', 'R'])).unwrap_or(self)
    }

    /// The left or right key of one modifier kind.
    pub fn modifier(kind: ModifierKind, left: bool) -> Key {
        let name = match kind {
            ModifierKind::Ctrl => "Ctrl",
            ModifierKind::Shift => "Shift",
            ModifierKind::Alt => "Alt",
            ModifierKind::Win => "Win",
        };
        Key::from_name(&format!("{}{name}", if left { "L" } else { "R" })).expect("every modifier has a left and a right key")
    }

    fn is_one_of(self, names: &[&str]) -> bool {
        (self.0 as usize) < NAMED.len() && names.contains(&NAMED[self.0 as usize])
    }

    /// All keys of keyboards and mice with a name, for the tables of the backends and for tests.
    pub fn all() -> Vec<Key> {
        let named = (0..NAMED.len() as u16).map(Key);
        let letters = (0..26).map(|idx| Key(LETTERS + idx));
        let digits = (0..10).map(|idx| Key(DIGITS + idx));
        let function_keys = (1..=24).map(|idx| Key(FUNCTION_KEYS + idx));
        named.chain(letters).chain(digits).chain(function_keys).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_key_finds_itself_by_its_name() {
        for key in Key::all() {
            assert_eq!(Key::from_name(&key.name()), Some(key), "{}", key.name());
        }
    }

    #[test]
    fn gamepad_buttons_have_the_names_of_autohotkey() {
        let name = |text: &str| Key::gamepad_from_name(text).map(Key::name).unwrap_or_default();
        assert_eq!([name("1Joy2"), name("joy2"), name("16JOY32")], ["1Joy2", "1Joy2", "16Joy32"]);
        assert_eq!([name("1JoyPadUp"), name("joystickleft"), name("16JOYVMAX")], ["1JoyPadUp", "1JoyStickLeft", "16JoyVMax"]);
        // The names of AutoHotkey for a whole axis and for the D-pad are no hotkeys, here and there.
        assert_eq!(["Joy", "JoyX", "1JoyPOV", "0Joy1", "17Joy1", "1Joy0", "1Joy33", "+1Joy1", "F1"].map(name), [""; 9]);
        let keys: Vec<Key> = (1..=MOST_PADS).flat_map(|pad| (1..=PAD_KEYS).filter_map(move |button| Key::gamepad(pad, button))).collect();
        assert!(keys.len() == 16 * 48 && keys.iter().all(|key| Key::gamepad_from_name(&key.name()) == Some(*key)));
        assert_eq!(Key::from_name("1Joy2"), None, "no action can send a button of a gamepad");
        let button = Key::gamepad(2, 1).unwrap();
        assert!(button.is_gamepad() && !button.is_mouse() && button.modifier_kind().is_none() && !Key::from_name("F24").unwrap().is_gamepad());
    }

    #[test]
    fn names_ignore_case_and_know_aliases() {
        assert_eq!(Key::from_name("capslock"), Key::from_name("CapsLock"));
        assert_eq!(Key::from_name("Control"), Key::from_name("Ctrl"));
        assert_eq!(Key::from_name("x"), Key::from_name("X"));
        assert_eq!(Key::from_name("f11").map(Key::name).as_deref(), Some("F11"));
        assert_eq!(Key::from_name("F25"), None);
        assert_eq!(Key::from_name("NoSuchKey"), None);
    }

    #[test]
    fn modifiers_have_a_kind_and_a_side() {
        let left_shift = Key::from_name("LShift").unwrap();
        assert_eq!(left_shift.modifier_kind(), Some(ModifierKind::Shift));
        assert!(left_shift.is_sided_modifier());
        assert_eq!(left_shift.without_side().name(), "Shift");
        assert!(!Key::from_name("Shift").unwrap().is_sided_modifier());
        assert_eq!(Key::modifier(ModifierKind::Win, false).name(), "RWin");
        assert_eq!(Key::from_name("L").unwrap().modifier_kind(), None);
        assert_eq!(Key::from_name("Left").unwrap().modifier_kind(), None);
        assert_eq!(Key::from_name("Right").unwrap().without_side().name(), "Right");
    }

    #[test]
    fn the_wheel_is_a_mouse_key_without_release() {
        assert!(Key::from_name("WheelUp").unwrap().is_wheel());
        assert!(Key::from_name("XButton1").unwrap().is_mouse());
        assert!(!Key::from_name("XButton1").unwrap().is_wheel());
        assert!(!Key::from_name("W").unwrap().is_mouse());
    }
}
