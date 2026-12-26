//! The keyboard layout actions of the Text Locale Manager module. A backend changes the layout through `LayoutControl`.
//! `SwitchSelectedTextLayout` repairs text that the user typed in the wrong layout: the backend copies the selected text and puts the new text there (`TextSelection`).
//! It follows `plugins/TextLocaleManager.ahk`. Not here: `ShowCurrentKeyboardLayout`, `ShowUsersKeyboardLayouts` and `SwitchSelectedTextCase`, which are drafts there.

use crate::action_text::Param;
use crate::actions::{Action, Module};
use std::rc::Rc;

/// Changes the keyboard layout of the program that has the keyboard. Each operating system has its own control.
pub trait LayoutControl {
    /// Asks for the next layout of the user.
    fn next(&self) -> Result<(), String>;
    /// Asks for the layout of a language. The number is the language identifier of Windows, for example 0x0409 for English (United States).
    fn switch_to(&self, language: u16) -> Result<(), String>;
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

/// A layout that text can change into.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TextLayout {
    En,
    Ru,
}

/// The signs of the two layouts, key by key. The groups go from the surest sign of a layout to the least sure, so the first sign that only one layout has tells the layout of a text.
const EN_GROUPS: [&str; 4] = ["~#QWERTYUIOP{}ASDFGHJKLZXCVBNM<>`qwertyuiop[]asdfghjkl'zxcvbnm", ":\";,.", "@$^&|", "?/"];
const RU_GROUPS: [&str; 4] = ["Ё№ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЯЧСМИТЬБЮёйцукенгшщзхъфывапролдэячсмить", "ЖЭжбю", "\";:?/", ",."];

impl TextLayout {
    fn groups(self) -> [&'static str; 4] {
        match self {
            TextLayout::En => EN_GROUPS,
            TextLayout::Ru => RU_GROUPS,
        }
    }

    pub fn other(self) -> TextLayout {
        match self {
            TextLayout::En => TextLayout::Ru,
            TextLayout::Ru => TextLayout::En,
        }
    }

    /// The language identifier of Windows.
    pub fn language(self) -> u16 {
        match self {
            TextLayout::En => 0x0409,
            TextLayout::Ru => 0x0419,
        }
    }

    pub fn from_name(name: &str) -> Option<TextLayout> {
        match name.trim().to_ascii_uppercase().as_str() {
            "EN" => Some(TextLayout::En),
            "RU" => Some(TextLayout::Ru),
            _ => None,
        }
    }

    fn has(self, sign: char) -> bool {
        self.groups().iter().any(|group| group.contains(sign))
    }

    /// The sign on the same key of the other layout.
    fn convert(self, sign: char) -> char {
        for (group, other) in self.groups().iter().zip(self.other().groups()) {
            if let Some(place) = group.chars().position(|own| own == sign) {
                return other.chars().nth(place).unwrap_or(sign);
            }
        }
        sign
    }
}

/// The text as the same keys give it in the other layout, and the layout of the new text. None: no sign tells the layout, so the text stays.
pub fn swap_text_layout(text: &str) -> (String, Option<TextLayout>) {
    // The first sign that only one layout has tells what the text is now.
    let Some(old) = text.chars().find_map(|sign| match (TextLayout::En.has(sign), TextLayout::Ru.has(sign)) {
        (true, false) => Some(TextLayout::En),
        (false, true) => Some(TextLayout::Ru),
        _ => None,
    }) else {
        return (text.to_string(), None);
    };
    let (mut old, mut new_text) = (old, String::new());
    for sign in text.chars() {
        let mut converted = old.convert(sign);
        if converted == sign {
            // A text of both layouts: from this sign on it goes the other way.
            converted = old.other().convert(sign);
            if converted != sign {
                old = old.other();
            }
        }
        new_text.push(converted);
    }
    (new_text, Some(old.other()))
}

/// True for one line with its line end: some editors copy the whole line when nothing is selected.
pub fn is_whole_line(text: &str) -> bool {
    let line = text.strip_suffix("\r\n").or_else(|| text.strip_suffix('\n')).or_else(|| text.strip_suffix('\r'));
    line.is_some_and(|line| !line.contains(['\r', '\n']))
}

pub struct TextLocaleModule {
    pub layouts: Rc<dyn LayoutControl>,
    pub selection: Rc<dyn TextSelection>,
}

impl Module for TextLocaleModule {
    fn id(&self) -> &'static str {
        "TextLocaleManager"
    }

    fn actions(&self) -> Vec<Action> {
        let layouts = self.layouts.clone();
        let (swap_layouts, selection) = (self.layouts.clone(), self.selection.clone());
        vec![Action {
            name: "SwitchKeyboardLayout",
            description: "Switch to the next keyboard layout, or to the layout of a language number such as 0x0409",
            params: vec![Param::optional("layoutNameOrId", "")],
            handler: Box::new(move |invocation| {
                let text = invocation.text("layoutNameOrId");
                if text.trim().is_empty() {
                    return layouts.next().map(|()| true);
                }
                // The AutoHotkey version also takes layout names. The core has no table of names yet.
                let language = parse_language(&text).ok_or_else(|| format!("SwitchKeyboardLayout: \"{text}\" is not a layout number such as 0x0409"))?;
                layouts.switch_to(language).map(|()| true)
            }),
        }, Action {
            name: "SwitchSelectedTextLayout",
            description: "Repair selected text that was typed in the wrong keyboard layout, between EN and RU, and switch to the layout of the new text",
            params: vec![Param::optional("layoutA", ""), Param::optional("layoutB", "")],
            handler: Box::new(move |invocation| {
                let (first, second) = (invocation.text("layoutA"), invocation.text("layoutB"));
                if !(first.trim().is_empty() && second.trim().is_empty()) {
                    let pair = (TextLayout::from_name(&first), TextLayout::from_name(&second));
                    if !matches!(pair, (Some(first), Some(second)) if first != second) {
                        return Err(format!("SwitchSelectedTextLayout: the core knows only the layouts EN and RU, not \"{first}\" and \"{second}\""));
                    }
                }
                let selected = selection.copy()?;
                let (new_text, new_layout) = swap_text_layout(&selected);
                let Some(new_layout) = new_layout.filter(|_| new_text != selected) else { return Ok(false) };
                selection.paste(&new_text)?;
                swap_layouts.switch_to(new_layout.language()).map(|()| true)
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
        assert_eq!(swap_text_layout("ghbdtn"), ("привет".to_string(), Some(TextLayout::Ru)));
        assert_eq!(swap_text_layout("руддщ цщкдв"), ("hello world".to_string(), Some(TextLayout::En)));
        assert_eq!(swap_text_layout("Ghbdtn? rfr ltkf&"), ("Привет, как дела?".to_string(), Some(TextLayout::Ru)));
        // Signs that both layouts have at other keys follow the layout of the letters.
        assert_eq!(swap_text_layout("z ,eле"), ("я буkt".to_string(), Some(TextLayout::En)));
        assert_eq!(swap_text_layout("123 456"), ("123 456".to_string(), None));
        assert_eq!(swap_text_layout(""), (String::new(), None));
        assert!(is_whole_line("one line\r\n") && is_whole_line("\n") && !is_whole_line("one line") && !is_whole_line("two\nlines\n"));

        let (layouts, selection) = (Rc::new(FakeLayouts::default()), Rc::new(FakeSelection::default()));
        let mut registry = ActionRegistry::default();
        registry.add_module(&TextLocaleModule { layouts: layouts.clone(), selection: selection.clone() }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        // Nothing is selected: nothing happens.
        assert_eq!(run("SwitchSelectedTextLayout"), Ok(false));
        *selection.selected.borrow_mut() = "ghbdtn".to_string();
        assert_eq!(run("SwitchSelectedTextLayout"), Ok(true));
        assert_eq!(run("SwitchSelectedTextLayout(RU, EN)"), Ok(true));
        assert!(run("SwitchSelectedTextLayout(EN, DE)").unwrap_err().contains("only the layouts EN and RU"));
        assert_eq!((selection.pasted.borrow().clone(), layouts.asked.borrow().clone()), (vec!["привет".to_string(); 2], vec!["0x0419".to_string(); 2]));
    }

    #[test]
    fn the_layout_switches_to_the_next_one_or_to_a_language() {
        let layouts = Rc::new(FakeLayouts::default());
        let mut registry = ActionRegistry::default();
        registry.add_module(&TextLocaleModule { layouts: layouts.clone(), selection: Rc::new(FakeSelection::default()) }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!(run("SwitchKeyboardLayout()"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout(0x00000419)"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout(1033)"), Ok(true));
        assert!(run("SwitchKeyboardLayout(Russian)").unwrap_err().contains("not a layout number"));
        assert_eq!(*layouts.asked.borrow(), ["next", "next", "0x0419", "0x0409"]);
    }
}
