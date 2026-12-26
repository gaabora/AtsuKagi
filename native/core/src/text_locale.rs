//! The keyboard layout actions of the Text Locale Manager module. A backend changes the layout through `LayoutControl`.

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

pub struct TextLocaleModule {
    pub layouts: Rc<dyn LayoutControl>,
}

impl Module for TextLocaleModule {
    fn id(&self) -> &'static str {
        "TextLocaleManager"
    }

    fn actions(&self) -> Vec<Action> {
        let layouts = self.layouts.clone();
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

    #[test]
    fn the_layout_switches_to_the_next_one_or_to_a_language() {
        let layouts = Rc::new(FakeLayouts::default());
        let mut registry = ActionRegistry::default();
        registry.add_module(&TextLocaleModule { layouts: layouts.clone() }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!(run("SwitchKeyboardLayout()"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout(0x00000419)"), Ok(true));
        assert_eq!(run("SwitchKeyboardLayout(1033)"), Ok(true));
        assert!(run("SwitchKeyboardLayout(Russian)").unwrap_err().contains("not a layout number"));
        assert_eq!(*layouts.asked.borrow(), ["next", "next", "0x0419", "0x0409"]);
    }
}
