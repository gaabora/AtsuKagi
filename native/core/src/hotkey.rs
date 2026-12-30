//! The text of a hotkey, as the config file writes it: `#Enter`, `<^>!X`, `*~!Shift`, `+#WheelUp`, `F13 Up`, `CapsLock & W`.
//!
//! - `^` Ctrl, `+` Shift, `!` Alt, `#` Win. `<` or `>` before one of them means only the left or only the right key.
//! - `*` the hotkey also works when more modifier keys are down. `~` the key also reaches the program. `$` has no meaning here.
//! - ` Up` after the key means the release of the key.
//! - `1Joy2` is button 2 of the first gamepad, `Joy2` too. `1JoyPadUp` and `1JoyStickLeft` are its D-pad and its stick (only in this version). As in AutoHotkey it works with any modifier keys down, and its press also reaches the programs.
//! - `First & Second` means Second while First is down. Such a hotkey ignores the modifier keys.

use crate::keys::{Key, ModifierKind};

/// What a hotkey needs from one kind of modifier key.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Side {
    /// The modifier must be up.
    #[default]
    None,
    /// The left or the right key must be down.
    Any,
    Left,
    Right,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub struct Modifiers {
    pub ctrl: Side,
    pub shift: Side,
    pub alt: Side,
    pub win: Side,
}

impl Modifiers {
    pub fn of(&self, kind: ModifierKind) -> Side {
        match kind {
            ModifierKind::Ctrl => self.ctrl,
            ModifierKind::Shift => self.shift,
            ModifierKind::Alt => self.alt,
            ModifierKind::Win => self.win,
        }
    }

    fn set(&mut self, kind: ModifierKind, side: Side) {
        match kind {
            ModifierKind::Ctrl => self.ctrl = side,
            ModifierKind::Shift => self.shift = side,
            ModifierKind::Alt => self.alt = side,
            ModifierKind::Win => self.win = side,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Hotkey {
    pub modifiers: Modifiers,
    pub key: Key,
    /// The first key of `First & Second`.
    pub prefix: Option<Key>,
    pub wildcard: bool,
    pub pass_through: bool,
    pub on_release: bool,
}

impl Hotkey {
    pub fn parse(text: &str) -> Result<Hotkey, String> {
        let trimmed = text.trim();
        if trimmed.is_empty() {
            return Err("the hotkey is empty".to_string());
        }
        if let Some((first, second)) = trimmed.split_once(" & ") {
            let (flags, prefix_name) = split_symbols(first.trim(), false);
            let prefix = Key::from_name(prefix_name).ok_or_else(|| format!("unknown key \"{prefix_name}\" in the hotkey \"{trimmed}\""))?;
            let (key, on_release) = parse_key(second.trim(), trimmed)?;
            return Ok(Hotkey { modifiers: Modifiers::default(), key, prefix: Some(prefix), wildcard: true, pass_through: flags.pass_through, on_release });
        }
        let (flags, key_name) = split_symbols(trimmed, true);
        if let Some(problem) = flags.problem {
            return Err(format!("{problem} in the hotkey \"{trimmed}\""));
        }
        let (key, on_release) = parse_key(key_name, trimmed)?;
        let wildcard = flags.wildcard || (key.is_gamepad() && flags.modifiers == Modifiers::default());
        Ok(Hotkey { modifiers: flags.modifiers, key, prefix: None, wildcard, pass_through: flags.pass_through, on_release })
    }
}

#[derive(Default)]
struct Symbols {
    modifiers: Modifiers,
    wildcard: bool,
    pass_through: bool,
    problem: Option<String>,
}

/// Reads the symbols before the key name. The last character is always a part of the key name, so `^+` is Ctrl with the key `+`.
fn split_symbols(text: &str, with_modifiers: bool) -> (Symbols, &str) {
    let mut symbols = Symbols::default();
    let mut side = Side::Any;
    let mut rest = text;
    while rest.chars().count() > 1 {
        let symbol = rest.chars().next().unwrap_or(' ');
        let kind = match symbol {
            '*' => {
                symbols.wildcard = true;
                None
            }
            '~' => {
                symbols.pass_through = true;
                None
            }
            '$' => None,
            '<' if with_modifiers => {
                side = Side::Left;
                rest = &rest[1..];
                continue;
            }
            '>' if with_modifiers => {
                side = Side::Right;
                rest = &rest[1..];
                continue;
            }
            '^' if with_modifiers => Some(ModifierKind::Ctrl),
            '+' if with_modifiers => Some(ModifierKind::Shift),
            '!' if with_modifiers => Some(ModifierKind::Alt),
            '#' if with_modifiers => Some(ModifierKind::Win),
            _ => break,
        };
        match kind {
            Some(kind) => symbols.modifiers.set(kind, side),
            None if side != Side::Any => symbols.problem = Some("\"<\" or \">\" must stand before ^, +, ! or #".to_string()),
            None => {}
        }
        side = Side::Any;
        rest = &rest[symbol.len_utf8()..];
    }
    if side != Side::Any {
        symbols.problem = Some("\"<\" or \">\" must stand before ^, +, ! or #".to_string());
    }
    (symbols, rest)
}

fn parse_key(name: &str, whole: &str) -> Result<(Key, bool), String> {
    let lower = name.to_ascii_lowercase();
    let (name, on_release) = match lower.strip_suffix(" up") {
        Some(_) => (name[..name.len() - 3].trim(), true),
        None => (name, false),
    };
    let key = Key::from_name(name).or_else(|| Key::gamepad_from_name(name)).ok_or_else(|| format!("unknown key \"{name}\" in the hotkey \"{whole}\""))?;
    if on_release && key.is_wheel() {
        return Err(format!("a wheel step has no release, in the hotkey \"{whole}\""));
    }
    Ok((key, on_release))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(name: &str) -> Key {
        Key::from_name(name).unwrap()
    }

    #[test]
    fn plain_modifiers_take_any_side() {
        let hotkey = Hotkey::parse("+^#!F11").unwrap();
        assert_eq!(hotkey.modifiers, Modifiers { ctrl: Side::Any, shift: Side::Any, alt: Side::Any, win: Side::Any });
        assert_eq!(hotkey.key, key("F11"));
        assert!(!hotkey.wildcard && !hotkey.pass_through && !hotkey.on_release && hotkey.prefix.is_none());
    }

    #[test]
    fn sides_belong_to_the_next_modifier_only() {
        let hotkey = Hotkey::parse("<+<^<!X").unwrap();
        assert_eq!(hotkey.modifiers, Modifiers { ctrl: Side::Left, shift: Side::Left, alt: Side::Left, win: Side::None });
        let right_alt = Hotkey::parse(">!;").unwrap();
        assert_eq!(right_alt.modifiers, Modifiers { alt: Side::Right, ..Modifiers::default() });
        assert_eq!(right_alt.key, key(";"));
        let alt_gr = Hotkey::parse("<^>!Q").unwrap();
        assert_eq!(alt_gr.modifiers, Modifiers { ctrl: Side::Left, alt: Side::Right, ..Modifiers::default() });
        let mixed = Hotkey::parse(">+!A").unwrap();
        assert_eq!(mixed.modifiers, Modifiers { shift: Side::Right, alt: Side::Any, ..Modifiers::default() });
    }

    #[test]
    fn wildcard_and_pass_through_are_flags() {
        let hotkey = Hotkey::parse("*~!Shift").unwrap();
        assert!(hotkey.wildcard && hotkey.pass_through);
        assert_eq!(hotkey.modifiers.alt, Side::Any);
        assert_eq!(hotkey.key, key("Shift"));
        assert!(Hotkey::parse("$F1").is_ok());
    }

    #[test]
    fn the_last_character_is_the_key() {
        let hotkey = Hotkey::parse(">!.").unwrap();
        assert_eq!(hotkey.key, key("."));
        let equals = Hotkey::parse("^=").unwrap();
        assert_eq!(equals.key, key("="));
        assert_eq!(Hotkey::parse("=").unwrap().key, key("="));
    }

    #[test]
    fn a_gamepad_button_works_with_any_modifiers() {
        let plain = Hotkey::parse("1Joy2").unwrap();
        assert!(plain.wildcard && plain.key.is_gamepad());
        assert_eq!(Hotkey::parse("joy2").unwrap(), plain);
        let with_ctrl = Hotkey::parse("^2Joy10").unwrap();
        assert!(!with_ctrl.wildcard && with_ctrl.modifiers.ctrl == Side::Any);
        assert!(Hotkey::parse("1Joy1 & 1Joy2").is_err(), "the first key of a combination must be held back, and that is not possible here");
        assert!(Hotkey::parse("1JoyX").is_err() && Hotkey::parse("1JoyPOV").is_err());
        assert_eq!(Hotkey::parse("1JoyPadUp").map(|hotkey| (hotkey.wildcard, hotkey.key.name())), Ok((true, "1JoyPadUp".to_string())));
    }

    #[test]
    fn mouse_wheel_and_release() {
        assert_eq!(Hotkey::parse("+#WheelDown").unwrap().key, key("WheelDown"));
        assert_eq!(Hotkey::parse("XButton1").unwrap().key, key("XButton1"));
        let release = Hotkey::parse("^F13 up").unwrap();
        assert!(release.on_release);
        assert_eq!(release.key, key("F13"));
        assert!(Hotkey::parse("WheelUp Up").is_err());
    }

    #[test]
    fn two_keys_make_a_combination_without_modifiers() {
        let hotkey = Hotkey::parse("~CapsLock & W").unwrap();
        assert_eq!(hotkey.prefix, Some(key("CapsLock")));
        assert_eq!(hotkey.key, key("W"));
        assert!(hotkey.wildcard && hotkey.pass_through);
    }

    #[test]
    fn problems_name_the_hotkey() {
        assert!(Hotkey::parse("").is_err());
        assert!(Hotkey::parse("#NoSuchKey").unwrap_err().contains("NoSuchKey"));
        assert!(Hotkey::parse("<A").is_err());
        assert!(Hotkey::parse("<*^A").is_err());
    }
}
