//! The keyboard layout actions of the Text Locale Manager module. A backend changes the layout through `LayoutControl`.
//! `SwitchSelectedTextLayout` repairs text that the user typed in the wrong layout: the backend copies the selected text and puts the new text there (`TextSelection`).
//! `SwitchSelectedTextCase` shows a menu of text changes and puts the changed text in place of the selection.
//! It follows `plugins/TextLocaleManager.ahk`.

use crate::action_text::Param;
use crate::actions::{Action, Module};
use crate::notice::Notices;
use crate::text_layout::{repair, KeySigns};
use std::rc::Rc;

/// Changes the keyboard layout of the program that has the keyboard. Each operating system has its own control.
pub trait LayoutControl {
    /// Asks for the next layout of the user.
    fn next(&self) -> Result<(), String>;
    /// Asks for the layout of a language. The number is the language identifier of Windows, for example 0x0409 for English (United States).
    fn switch_to(&self, language: u16) -> Result<(), String>;
    /// The layout of the program that has the keyboard. The language is in the low 16 bits. None: the system does not tell it.
    fn current(&self) -> Option<u32> {
        None
    }
    /// The layouts that the user added, in the order of the system.
    fn installed(&self) -> Vec<InstalledLayout> {
        Vec::new()
    }
    /// The signs of the keys in the layout of a language: for each key its sign alone and with Shift. All layouts have the same keys in the same order. Empty: the system does not tell it.
    fn signs(&self, _language: u16) -> Vec<[Option<char>; 2]> {
        Vec::new()
    }
}

/// A keyboard layout of the user.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InstalledLayout {
    /// The layout identifier of Windows as eight hexadecimal digits, for example `00000409`.
    pub identifier: String,
    /// False when the system cannot tell which loaded layout this one is, so Haribol cannot switch to it.
    pub is_usable: bool,
}

impl InstalledLayout {
    pub fn language(&self) -> Option<u16> {
        u32::from_str_radix(&self.identifier, 16).ok().map(|identifier| (identifier & 0xFFFF) as u16)
    }
}

/// The short names of the layout languages, as `INPUT_LOCALES.LAYOUTS` of the AutoHotkey version has them.
const LAYOUT_NAMES: [(&str, u16); 10] = [("CHN", 0x0404), ("ENG", 0x0409), ("FIN", 0x040B), ("FRA", 0x040C), ("GER", 0x0407), ("ITA", 0x0410), ("JAP", 0x0411), ("KOR", 0x0412), ("RUS", 0x0419), ("SPA", 0x0C0A)];

/// The short name of a layout, or its number when the table has no name for the language.
pub fn layout_name(layout: u32) -> String {
    let language = (layout & 0xFFFF) as u16;
    LAYOUT_NAMES.iter().find(|(_, code)| *code == language).map_or_else(|| format!("{layout:#x}"), |(name, _)| name.to_string())
}

/// The language of a layout name such as `ENG`, `RUS`, `EN` or `RU`.
pub fn language_of_name(name: &str) -> Option<u16> {
    let name = match name.trim().to_ascii_uppercase().as_str() {
        "EN" => "ENG".to_string(),
        "RU" => "RUS".to_string(),
        other => other.to_string(),
    };
    LAYOUT_NAMES.iter().find(|(known, _)| *known == name).map(|(_, code)| *code)
}

/// One line per layout of the user, for `ShowUsersKeyboardLayouts`.
pub fn describe_layouts(layouts: &[InstalledLayout]) -> String {
    let mut text = String::new();
    for layout in layouts {
        let value = u32::from_str_radix(&layout.identifier, 16).unwrap_or(0);
        let support = if layout.is_usable { "supported" } else { "unsupported" };
        text.push_str(&format!("{} (0x{} {value}) - {support}\n", layout_name(value & 0xFFFF), layout.identifier));
    }
    text
}

/// A change of the selected text. The order is the order of the menu.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TextChange {
    Upper,
    Lower,
    Title,
    Sentence,
    WindowsLines,
    UnixLines,
    SingleSpaces,
    NoTrailingSpace,
    NoSpaceMess,
    Reverse,
}

/// The menu of `SwitchSelectedTextCase`. None is a separator.
pub const TEXT_CHANGES: [Option<(&str, TextChange)>; 12] = [
    Some(("&UPPERCASE", TextChange::Upper)),
    Some(("&lowercase", TextChange::Lower)),
    Some(("&Title Case", TextChange::Title)),
    Some(("&Sentence case", TextChange::Sentence)),
    None,
    Some(("&Windows linebreaks", TextChange::WindowsLines)),
    Some(("&Unix linebreaks", TextChange::UnixLines)),
    Some(("Remove &duplicating spaces", TextChange::SingleSpaces)),
    Some(("Remove traili&ng whitespace", TextChange::NoTrailingSpace)),
    Some(("Whitespace &mess > single space", TextChange::NoSpaceMess)),
    None,
    Some(("Re&verse", TextChange::Reverse)),
];

fn single_spaces(text: &str) -> String {
    let mut changed = String::with_capacity(text.len());
    for sign in text.chars() {
        if !(sign == ' ' && changed.ends_with(' ')) {
            changed.push(sign);
        }
    }
    changed
}

/// The lines of a text without their line ends. `\r\n`, `\n` and `\r` end a line.
fn lines_of(text: &str) -> Vec<&str> {
    let (mut lines, mut rest) = (Vec::new(), text);
    while let Some(place) = rest.find(['\r', '\n']) {
        lines.push(&rest[..place]);
        let end = if rest[place..].starts_with("\r\n") { 2 } else { 1 };
        rest = &rest[place + end..];
    }
    lines.push(rest);
    lines
}

/// The changed text.
pub fn change_text(change: TextChange, text: &str) -> String {
    match change {
        TextChange::Upper => text.to_uppercase(),
        TextChange::Lower => text.to_lowercase(),
        TextChange::Title => {
            // The first letter of each word is large and the other letters are small.
            let (mut changed, mut is_word_start) = (String::with_capacity(text.len()), true);
            for sign in text.chars() {
                if is_word_start {
                    changed.extend(sign.to_uppercase());
                } else {
                    changed.extend(sign.to_lowercase());
                }
                is_word_start = !sign.is_alphanumeric() && sign != '\'';
            }
            changed
        }
        TextChange::Sentence => {
            // A large letter at the start of the text and after `.`, `!` or `?` with white space.
            let (mut changed, mut is_start, mut is_after_end) = (String::with_capacity(text.len()), true, false);
            for sign in text.to_lowercase().chars() {
                if is_start && sign.is_alphabetic() {
                    changed.extend(sign.to_uppercase());
                } else {
                    changed.push(sign);
                }
                if sign.is_whitespace() {
                    is_start = is_start || is_after_end;
                } else {
                    is_start = false;
                    is_after_end = matches!(sign, '.' | '!' | '?');
                }
            }
            changed
        }
        TextChange::WindowsLines => lines_of(text).join("\r\n"),
        TextChange::UnixLines => lines_of(text).join("\n"),
        TextChange::SingleSpaces => single_spaces(text),
        TextChange::NoTrailingSpace => {
            // Spaces and tabs before a line end go away. The line ends stay as they are, and so does the end of the last line.
            let (mut changed, mut rest) = (String::with_capacity(text.len()), text);
            while let Some(place) = rest.find(['\r', '\n']) {
                changed.push_str(rest[..place].trim_end_matches([' ', '\t']));
                let end = if rest[place..].starts_with("\r\n") { 2 } else { 1 };
                changed.push_str(&rest[place..place + end]);
                rest = &rest[place + end..];
            }
            changed.push_str(rest);
            changed
        }
        TextChange::NoSpaceMess => single_spaces(&text.replace('\t', " ")),
        TextChange::Reverse => {
            // A Windows line end stays a Windows line end.
            let mut signs: Vec<char> = text.replace("\r\n", "\u{1d}").chars().collect();
            signs.reverse();
            signs.into_iter().collect::<String>().replace('\u{1d}', "\r\n")
        }
    }
}

/// Reads a layout value of the config: `0x0409`, `0x00000419` or a decimal number. The language is in the low 16 bits.
pub fn parse_language(text: &str) -> Option<u16> {
    let text = text.trim();
    let number = match text.strip_prefix("0x").or_else(|| text.strip_prefix("0X")) {
        Some(hex) => u32::from_str_radix(hex, 16).ok()?,
        None => text.parse::<u32>().ok()?,
    };
    let language = (number & 0xFFFF) as u16;
    (language != 0).then_some(language)
}

/// The selected text of the program that has the keyboard.
pub trait TextSelection {
    /// The selected text. Empty when nothing is selected or the program must not get a copy key.
    fn copy(&self) -> Result<String, String>;
    /// Puts the text in place of the selection.
    fn paste(&self, text: &str) -> Result<(), String>;
}

/// The signs of EN and RU, key by key. The search of programs uses them, so it needs no backend.
const EN_SIGNS: &str = "~#QWERTYUIOP{}ASDFGHJKLZXCVBNM<>`qwertyuiop[]asdfghjkl'zxcvbnm:\";,.@$^&|?/";
const RU_SIGNS: &str = "Ё№ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЯЧСМИТЬБЮёйцукенгшщзхъфывапролдэячсмитьЖЭжбю\";:?/,.";

/// The text as the same keys give it in the other layout, EN or RU, and the language of the new text. None: no sign tells the layout, so the text stays.
pub fn swap_text_layout(text: &str) -> (String, Option<u16>) {
    let signs = |language: u16, signs: &str| KeySigns { language, keys: signs.chars().map(|sign| [Some(sign), None]).collect() };
    match repair(text, &[signs(0x0409, EN_SIGNS), signs(0x0419, RU_SIGNS)], None) {
        Some((new_text, language)) => (new_text, Some(language)),
        None => (text.to_string(), None),
    }
}

/// The languages of the parameters of `SwitchSelectedTextLayout`, or all languages of the user when both are empty.
fn languages_to_repair(first: &str, second: &str, installed: &[InstalledLayout]) -> Result<Vec<u16>, String> {
    let usable: Vec<u16> = installed.iter().filter(|layout| layout.is_usable).filter_map(InstalledLayout::language).collect();
    if first.trim().is_empty() && second.trim().is_empty() {
        return if usable.len() > 1 { Ok(usable) } else { Err("SwitchSelectedTextLayout: it needs two keyboard layouts of different languages".to_string()) };
    }
    let language = |text: &str| {
        let language = parse_language(text).or_else(|| language_of_name(text)).ok_or_else(|| format!("SwitchSelectedTextLayout: \"{text}\" is not a layout name such as ENG and not a layout number such as 0x0409"))?;
        if usable.contains(&language) { Ok(language) } else { Err(format!("SwitchSelectedTextLayout: the user has no keyboard layout \"{text}\", or more than one of this language")) }
    };
    let pair = vec![language(first)?, language(second)?];
    if pair[0] == pair[1] { Err("SwitchSelectedTextLayout: the two layouts are the same".to_string()) } else { Ok(pair) }
}
/// True for one line with its line end: some editors copy the whole line when nothing is selected.
pub fn is_whole_line(text: &str) -> bool {
    let line = text.strip_suffix("\r\n").or_else(|| text.strip_suffix('\n')).or_else(|| text.strip_suffix('\r'));
    line.is_some_and(|line| !line.contains(['\r', '\n']))
}

pub struct TextLocaleModule {
    pub layouts: Rc<dyn LayoutControl>,
    pub selection: Rc<dyn TextSelection>,
    pub notices: Rc<dyn Notices>,
}

/// How long the tip with the layout name stays, as in the AutoHotkey version.
pub(crate) const TIP_MS: u32 = 1000;

fn show_layout(layouts: &dyn LayoutControl, notices: &dyn Notices) -> bool {
    match layouts.current() {
        Some(layout) => {
            notices.tip(&layout_name(layout), TIP_MS);
            true
        }
        None => false,
    }
}

impl Module for TextLocaleModule {
    fn id(&self) -> &'static str {
        "TextLocaleManager"
    }

    fn actions(&self) -> Vec<Action> {
        let (layouts, notices) = (self.layouts.clone(), self.notices.clone());
        let (swap_layouts, selection, swap_notices) = (self.layouts.clone(), self.selection.clone(), self.notices.clone());
        let (show_layouts, show_notices) = (self.layouts.clone(), self.notices.clone());
        let (list_layouts, list_notices) = (self.layouts.clone(), self.notices.clone());
        let name_layouts = self.layouts.clone();
        let (case_selection, case_notices) = (self.selection.clone(), self.notices.clone());
        vec![Action {
            name: "ShowCurrentKeyboardLayout",
            description: "Show the name of the keyboard layout of the active window near the pointer",
            params: vec![],
            handler: Box::new(move |_| Ok(show_layout(show_layouts.as_ref(), show_notices.as_ref()))),
        }, Action {
            name: "ShowUsersKeyboardLayouts",
            description: "Show all keyboard layouts of the user",
            params: vec![],
            handler: Box::new(move |_| {
                let text = describe_layouts(&list_layouts.installed());
                if text.is_empty() {
                    return Ok(false);
                }
                list_notices.info(text.trim_end());
                Ok(true)
            }),
        }, Action {
            name: "GetCurrentKeyboardLayoutName",
            description: "Tell if the keyboard layout of the active window is known. Actions of the core give no text, so the name is not given",
            params: vec![],
            handler: Box::new(move |_| Ok(name_layouts.current().is_some())),
        }, Action {
            name: "SwitchSelectedTextCase",
            description: "Show a menu of changes for the selected text: letter case, line ends, white space, reverse",
            params: vec![],
            handler: Box::new(move |_| {
                let selected = case_selection.copy()?;
                let lines: Vec<&str> = TEXT_CHANGES.iter().map(|line| line.map_or("", |(text, _)| text)).collect();
                let Some((_, change)) = case_notices.choose(&lines).and_then(|place| TEXT_CHANGES.get(place).copied().flatten()) else { return Ok(false) };
                case_selection.paste(&change_text(change, &selected)).map(|()| true)
            }),
        }, Action {
            name: "SwitchKeyboardLayout",
            description: "Switch to the next keyboard layout, or to the layout of a name such as ENG or of a language number such as 0x0409",
            params: vec![Param::optional("layoutNameOrId", "")],
            handler: Box::new(move |invocation| {
                let text = invocation.text("layoutNameOrId");
                if text.trim().is_empty() {
                    layouts.next()?;
                } else {
                    let language = parse_language(&text).or_else(|| language_of_name(&text)).ok_or_else(|| format!("SwitchKeyboardLayout: \"{text}\" is not a layout name such as ENG and not a layout number such as 0x0409"))?;
                    layouts.switch_to(language)?;
                }
                show_layout(layouts.as_ref(), notices.as_ref());
                Ok(true)
            }),
        }, Action {
            name: "SwitchSelectedTextLayout",
            description: "Repair selected text that was typed in the wrong keyboard layout, between two layouts or between all layouts of the user, and switch to the layout of the new text",
            params: vec![Param::optional("layoutA", ""), Param::optional("layoutB", "")],
            handler: Box::new(move |invocation| {
                let (first, second) = (invocation.text("layoutA"), invocation.text("layoutB"));
                let languages = languages_to_repair(&first, &second, &swap_layouts.installed())?;
                let signs: Vec<KeySigns> = languages.iter().map(|&language| KeySigns { language, keys: swap_layouts.signs(language) }).collect();
                let selected = selection.copy()?;
                // With another layout now, a text that fits both layouts of a pair is from the first one.
                let current = swap_layouts.current().map(|layout| (layout & 0xFFFF) as u16).filter(|current| languages.contains(current)).or(languages.first().copied().filter(|_| !first.trim().is_empty()));
                let Some((new_text, language)) = repair(&selected, &signs, current) else { return Ok(false) };
                selection.paste(&new_text)?;
                swap_layouts.switch_to(language)?;
                show_layout(swap_layouts.as_ref(), swap_notices.as_ref());
                Ok(true)
            }),
        }]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::actions::{ActionRegistry, Trigger};
    use std::cell::RefCell;

    #[derive(Default)]
    struct FakeLayouts {
        asked: RefCell<Vec<String>>,
    }

    impl LayoutControl for FakeLayouts {
        fn next(&self) -> Result<(), String> {
            self.asked.borrow_mut().push("next".to_string());
            Ok(())
        }
        fn switch_to(&self, language: u16) -> Result<(), String> {
            self.asked.borrow_mut().push(format!("{language:#06x}"));
            Ok(())
        }
        fn current(&self) -> Option<u32> {
            Some(0x0419_0419)
        }
        fn installed(&self) -> Vec<InstalledLayout> {
            let layout = |identifier: &str, is_usable| InstalledLayout { identifier: identifier.to_string(), is_usable };
            vec![layout("00000409", true), layout("00010419", true), layout("00000407", true), layout("00000415", false)]
        }
        fn signs(&self, language: u16) -> Vec<[Option<char>; 2]> {
            use crate::text_layout::tests::{english, german, russian};
            [english(), russian(), german()].into_iter().find(|signs| signs.language == language).map(|signs| signs.keys).unwrap_or_default()
        }
    }

    #[derive(Default)]
    struct FakeNotices {
        shown: RefCell<Vec<String>>,
        choice: RefCell<Option<usize>>,
    }

    impl Notices for FakeNotices {
        fn note(&self, _title: &str, _text: &str, _milliseconds: u32, _on_click: Box<dyn FnOnce() + Send>) {}
        fn tip(&self, text: &str, _milliseconds: u32) {
            self.shown.borrow_mut().push(format!("tip {text}"));
        }
        fn info(&self, text: &str) {
            self.shown.borrow_mut().push(format!("info {text}"));
        }
        fn choose(&self, _lines: &[&str]) -> Option<usize> {
            *self.choice.borrow()
        }
    }

    #[derive(Default)]
    struct FakeSelection {
        selected: RefCell<String>,
        pasted: RefCell<Vec<String>>,
    }

    impl TextSelection for FakeSelection {
        fn copy(&self) -> Result<String, String> {
            Ok(self.selected.borrow().clone())
        }
        fn paste(&self, text: &str) -> Result<(), String> {
            self.pasted.borrow_mut().push(text.to_string());
            Ok(())
        }
    }

    #[test]
    fn text_of_the_wrong_layout_changes_into_the_other_one() {
        assert_eq!(swap_text_layout("ghbdtn"), ("привет".to_string(), Some(0x0419)));
        assert_eq!(swap_text_layout("руддщ цщкдв"), ("hello world".to_string(), Some(0x0409)));
        assert_eq!(swap_text_layout("Ghbdtn? rfr ltkf&"), ("Привет, как дела?".to_string(), Some(0x0419)));
        // Signs that both layouts have at other keys follow the layout of the letters.
        assert_eq!(swap_text_layout("z ,eле"), ("я буkt".to_string(), Some(0x0409)));
        assert_eq!(swap_text_layout("123 456"), ("123 456".to_string(), None));
        assert_eq!(swap_text_layout(""), (String::new(), None));
        assert!(is_whole_line("one line\r\n") && is_whole_line("\n") && !is_whole_line("one line") && !is_whole_line("two\nlines\n"));

        let (layouts, selection) = (Rc::new(FakeLayouts::default()), Rc::new(FakeSelection::default()));
        let mut registry = ActionRegistry::default();
        registry.add_module(&TextLocaleModule { layouts: layouts.clone(), selection: selection.clone(), notices: Rc::new(crate::notice::NoNotices) }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        // Nothing is selected: nothing happens.
        assert_eq!(run("SwitchSelectedTextLayout"), Ok(false));
        *selection.selected.borrow_mut() = "ghbdtn".to_string();
        assert_eq!(run("SwitchSelectedTextLayout"), Ok(true));
        assert_eq!(run("SwitchSelectedTextLayout(RU, EN)"), Ok(true));
        // One layout alone, a layout that the user does not have, one that Haribol cannot use, and a pair of the same layout.
        for (call, problem) in [("SwitchSelectedTextLayout(EN)", "not a layout name"), ("SwitchSelectedTextLayout(EN, FRA)", "has no keyboard layout"), ("SwitchSelectedTextLayout(EN, 0x0415)", "has no keyboard layout"), ("SwitchSelectedTextLayout(EN, ENG)", "the same")] {
            assert!(run(call).unwrap_err().contains(problem), "{call}");
        }
        assert_eq!((selection.pasted.borrow().clone(), layouts.asked.borrow().clone()), (vec!["привет".to_string(); 2], vec!["0x0419".to_string(); 2]));
        // The current layout is Russian and not in the pair, so the text is from the first layout of the pair.
        *selection.selected.borrow_mut() = "sch;n".to_string();
        assert_eq!(run("SwitchSelectedTextLayout(ENG, GER)"), Ok(true));
        assert_eq!((selection.pasted.borrow().last().cloned(), layouts.asked.borrow().last().cloned()), (Some("schön".to_string()), Some("0x0407".to_string())));
    }

    #[test]
    fn the_layout_switches_to_the_next_one_or_to_a_language() {
        let layouts = Rc::new(FakeLayouts::default());
        let mut registry = ActionRegistry::default();
        registry.add_module(&TextLocaleModule { layouts: layouts.clone(), selection: Rc::new(FakeSelection::default()), notices: Rc::new(crate::notice::NoNotices) }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!(run("SwitchKeyboardLayout()"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout(0x00000419)"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout(1033)"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout(rus)"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout(EN)"), Ok(true));
        assert!(run("SwitchKeyboardLayout(Russian)").unwrap_err().contains("not a layout name"));
        assert_eq!(*layouts.asked.borrow(), ["next", "next", "0x0419", "0x0409", "0x0419", "0x0409"]);
    }

    #[test]
    fn the_layout_name_and_the_layout_list_show_as_notices() {
        let (layouts, selection, notices) = (Rc::new(FakeLayouts::default()), Rc::new(FakeSelection::default()), Rc::new(FakeNotices::default()));
        let mut registry = ActionRegistry::default();
        registry.add_module(&TextLocaleModule { layouts: layouts.clone(), selection: selection.clone(), notices: notices.clone() }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!(run("ShowCurrentKeyboardLayout()"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout()"), Ok(true));
        assert_eq!(run("ShowUsersKeyboardLayouts"), Ok(true));
        assert_eq!(run("GetCurrentKeyboardLayoutName"), Ok(true));
        assert_eq!(*notices.shown.borrow(), ["tip RUS", "tip RUS", "info ENG (0x00000409 1033) - supported\nRUS (0x00010419 66585) - supported\nGER (0x00000407 1031) - supported\n0x415 (0x00000415 1045) - unsupported"]);
        assert_eq!((layout_name(0x0409), layout_name(0x0422_0422), language_of_name(" ru "), language_of_name("xx")), ("ENG".to_string(), "0x4220422".to_string(), Some(0x0419), None));

        // The menu: no choice changes nothing, a choice puts the changed text in place.
        *selection.selected.borrow_mut() = "hello World".to_string();
        assert_eq!(run("SwitchSelectedTextCase"), Ok(false));
        *notices.choice.borrow_mut() = Some(4);
        assert_eq!(run("SwitchSelectedTextCase"), Ok(false));
        *notices.choice.borrow_mut() = Some(0);
        assert_eq!(run("SwitchSelectedTextCase"), Ok(true));
        assert_eq!(*selection.pasted.borrow(), ["HELLO WORLD"]);
    }

    #[test]
    fn the_text_changes_follow_the_menu() {
        let change = |kind, text: &str| change_text(kind, text);
        assert_eq!(change(TextChange::Upper, "привет Мир"), "ПРИВЕТ МИР");
        assert_eq!(change(TextChange::Lower, "ПРИВЕТ Мир"), "привет мир");
        assert_eq!(change(TextChange::Title, "hello wORLD, it's me"), "Hello World, It's Me");
        assert_eq!(change(TextChange::Sentence, "hello WORLD. how are you?  fine!no"), "Hello world. How are you?  Fine!no");
        assert_eq!(change(TextChange::WindowsLines, "one\ntwo\r\nthree\rfour"), "one\r\ntwo\r\nthree\r\nfour");
        assert_eq!(change(TextChange::UnixLines, "one\ntwo\r\nthree\rfour\r\n"), "one\ntwo\nthree\nfour\n");
        assert_eq!(change(TextChange::SingleSpaces, "one   two  three four"), "one two three four");
        assert_eq!(change(TextChange::NoTrailingSpace, "one \t \r\ntwo\t\nthree  "), "one\r\ntwo\nthree  ");
        assert_eq!(change(TextChange::NoSpaceMess, "one \t\t two\tthree"), "one two three");
        assert_eq!(change(TextChange::Reverse, "ab\r\ncd"), "dc\r\nba");
    }
}
