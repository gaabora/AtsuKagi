//! The Windows codes (virtual keys) of the keys that the core knows by name.
//! The codes of the signs (`;`, `[` and so on) are the keys at these places of the US layout.

use haribol_core::keys::Key;
use std::collections::HashMap;
use std::sync::OnceLock;

/// Name, virtual key, extended key flag. The first line of a name is the one that `code_of` returns.
/// The keys of the number block without NumLock have the codes of the arrow block, but without the extended flag.
const CODES: &[(&str, u16, bool)] = &[
    ("Backspace", 0x08, false), ("Tab", 0x09, false), ("Enter", 0x0D, false), ("NumpadEnter", 0x0D, true), ("Pause", 0x13, false), ("CapsLock", 0x14, false), ("Esc", 0x1B, false), ("Space", 0x20, false),
    ("PgUp", 0x21, true), ("PgDn", 0x22, true), ("End", 0x23, true), ("Home", 0x24, true), ("Left", 0x25, true), ("Up", 0x26, true), ("Right", 0x27, true), ("Down", 0x28, true), ("Insert", 0x2D, true), ("Delete", 0x2E, true),
    ("NumpadPgUp", 0x21, false), ("NumpadPgDn", 0x22, false), ("NumpadEnd", 0x23, false), ("NumpadHome", 0x24, false), ("NumpadLeft", 0x25, false), ("NumpadUp", 0x26, false), ("NumpadRight", 0x27, false), ("NumpadDown", 0x28, false),
    ("NumpadIns", 0x2D, false), ("NumpadDel", 0x2E, false), ("NumpadClear", 0x0C, false),
    ("PrintScreen", 0x2C, true), ("LWin", 0x5B, true), ("RWin", 0x5C, true), ("AppsKey", 0x5D, true), ("Sleep", 0x5F, false),
    ("Numpad0", 0x60, false), ("Numpad1", 0x61, false), ("Numpad2", 0x62, false), ("Numpad3", 0x63, false), ("Numpad4", 0x64, false), ("Numpad5", 0x65, false), ("Numpad6", 0x66, false), ("Numpad7", 0x67, false), ("Numpad8", 0x68, false), ("Numpad9", 0x69, false),
    ("NumpadMult", 0x6A, false), ("NumpadAdd", 0x6B, false), ("NumpadSub", 0x6D, false), ("NumpadDot", 0x6E, false), ("NumpadDiv", 0x6F, true), ("NumLock", 0x90, true), ("ScrollLock", 0x91, false),
    ("LShift", 0xA0, false), ("RShift", 0xA1, false), ("LCtrl", 0xA2, false), ("RCtrl", 0xA3, true), ("LAlt", 0xA4, false), ("RAlt", 0xA5, true),
    ("Shift", 0x10, false), ("Ctrl", 0x11, false), ("Alt", 0x12, false), ("Win", 0x5B, true),
    ("Browser_Back", 0xA6, true), ("Browser_Forward", 0xA7, true), ("Browser_Refresh", 0xA8, true), ("Browser_Stop", 0xA9, true), ("Browser_Search", 0xAA, true), ("Browser_Favorites", 0xAB, true), ("Browser_Home", 0xAC, true),
    ("Volume_Mute", 0xAD, true), ("Volume_Down", 0xAE, true), ("Volume_Up", 0xAF, true), ("Media_Next", 0xB0, true), ("Media_Prev", 0xB1, true), ("Media_Stop", 0xB2, true), ("Media_Play_Pause", 0xB3, true),
    ("Launch_Mail", 0xB4, true), ("Launch_Media", 0xB5, true), ("Launch_App1", 0xB6, true), ("Launch_App2", 0xB7, true),
    (";", 0xBA, false), ("=", 0xBB, false), (",", 0xBC, false), ("-", 0xBD, false), (".", 0xBE, false), ("/", 0xBF, false), ("`", 0xC0, false), ("[", 0xDB, false), ("\\", 0xDC, false), ("]", 0xDD, false), ("'", 0xDE, false),
];

/// A key that Windows gives to no program. It only tells Windows that a key was used while Alt or Win is down.
pub const MASK_CODE: u16 = 0xE8;

struct Tables {
    by_code: HashMap<(u16, bool), Key>,
    by_key: HashMap<Key, (u16, bool)>,
}

fn tables() -> &'static Tables {
    static TABLES: OnceLock<Tables> = OnceLock::new();
    TABLES.get_or_init(|| {
        let mut all: Vec<(String, u16, bool)> = CODES.iter().map(|(name, code, extended)| (name.to_string(), *code, *extended)).collect();
        all.extend((b'A'..=b'Z').chain(b'0'..=b'9').map(|letter| ((letter as char).to_string(), letter as u16, false)));
        all.extend((1..=24u16).map(|number| (format!("F{number}"), 0x6F + number, false)));
        let mut tables = Tables { by_code: HashMap::new(), by_key: HashMap::new() };
        for (name, code, extended) in all {
            let key = Key::from_name(&name).unwrap_or_else(|| panic!("the core does not know the key {name}"));
            tables.by_key.entry(key).or_insert((code, extended));
            // Shift, Ctrl, Alt and Win without a side are only for sending: the hooks always tell the side.
            if key.modifier_kind().is_none() || key.is_sided_modifier() {
                tables.by_code.entry((code, extended)).or_insert(key);
            }
        }
        tables
    })
}

/// The key of a code from the keyboard hook. Some keyboards set the extended flag in another way, so a code alone also finds a key.
pub fn key_from_code(code: u16, extended: bool) -> Option<Key> {
    let tables = tables();
    tables.by_code.get(&(code, extended)).or_else(|| tables.by_code.get(&(code, !extended))).copied()
}

/// The code and the extended flag for sending a key. Mouse buttons and the wheel have no code.
pub fn code_of(key: Key) -> Option<(u16, bool)> {
    tables().by_key.get(&key).copied()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_keyboard_key_of_the_core_has_a_code() {
        for key in Key::all() {
            assert_eq!(code_of(key).is_some(), !key.is_mouse(), "{}", key.name());
        }
    }

    #[test]
    fn the_number_block_and_the_arrow_block_are_different_keys() {
        assert_eq!(key_from_code(0x24, true).map(Key::name).as_deref(), Some("Home"));
        assert_eq!(key_from_code(0x24, false).map(Key::name).as_deref(), Some("NumpadHome"));
        assert_eq!(key_from_code(0x0D, true).map(Key::name).as_deref(), Some("NumpadEnter"));
        assert_eq!(key_from_code(0x0D, false).map(Key::name).as_deref(), Some("Enter"));
        assert_eq!(key_from_code(0x0C, true).map(Key::name).as_deref(), Some("NumpadClear"));
    }

    #[test]
    fn the_hook_codes_of_modifiers_keep_their_side() {
        assert_eq!(key_from_code(0xA5, true).map(Key::name).as_deref(), Some("RAlt"));
        assert_eq!(key_from_code(0x5B, true).map(Key::name).as_deref(), Some("LWin"));
        assert_eq!(key_from_code(0x10, false), None);
        assert_eq!(key_from_code(0x4A, false).map(Key::name).as_deref(), Some("J"));
        assert_eq!(key_from_code(0x7A, false).map(Key::name).as_deref(), Some("F11"));
    }
}
