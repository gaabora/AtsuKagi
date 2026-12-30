//! The keyboard layout that follows the active window, and the tip with the layout and Caps Lock when the user starts to type.
//! Both belong to the Text Locale Manager and follow `plugins/TextLocaleManager.ahk`. Nothing here knows which key the user pressed.
//!
//! A backend for another operating system gives three things: `LayoutControl`, the call `on_window` when a window becomes active, and the call `on_typing` when a letter key goes down, with the state of Caps Lock.

use crate::json::Json;
use crate::notice::Notices;
use crate::options::is_on_text;
use crate::text_locale::{language_of_name, layout_name, parse_language, LayoutControl, TIP_MS};
use crate::window_patterns::{best, built_in_lists, matches, parse, parse_list, Pattern, WindowReader};
use crate::WindowId;
use std::rc::Rc;

/// After a pause this long the next letter shows the tip again.
const TYPING_PAUSE_MS: u64 = 5000;
/// The waits from a change of the window to each new look at its layout, in milliseconds. By default Windows has one layout for all windows and can carry the layout of the last window over after the new window is active, so the first look can come too early.
pub const CHECK_WAITS_MS: [u64; 3] = [60, 180, 400];

/// The settings of `[TextLocaleManager]`: `DefaultLayout`, `LayoutRules` and `ShowTypingTip`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct AutoLayoutSettings {
    /// The language for a window without a rule. None: such a window keeps its layout.
    default: Option<u16>,
    /// The windows of the rules, and the language of each rule at the same place.
    windows: Vec<Pattern>,
    languages: Vec<u16>,
    pub has_tip: bool,
    /// Rules that do nothing, for the log.
    pub problems: Vec<String>,
}

fn language_of(text: &str) -> Option<u16> {
    parse_language(text).or_else(|| language_of_name(text))
}

impl AutoLayoutSettings {
    /// `LayoutRules` is a JSON list, for example `[{"window":"exe:Telegram.exe","layout":"RUS"}]`. A wrong rule is skipped and the others work.
    pub fn read(get: impl Fn(&str) -> Option<String>) -> AutoLayoutSettings {
        let text = |name: &str| get(name).unwrap_or_default().trim().to_string();
        let mut settings = AutoLayoutSettings { has_tip: get("ShowTypingTip").is_none_or(|text| is_on_text(&text)), ..AutoLayoutSettings::default() };
        let default = text("DefaultLayout");
        settings.default = language_of(&default);
        if settings.default.is_none() && !default.is_empty() {
            settings.problems.push(format!("the default layout \"{default}\" is not known"));
        }
        let rules = text("LayoutRules");
        if rules.is_empty() {
            return settings;
        }
        let Some(list) = Json::parse(&rules).ok().and_then(|rules| rules.list().map(<[Json]>::to_vec)) else {
            settings.problems.push("the layout rules are not a JSON list".to_string());
            return settings;
        };
        for rule in list {
            let (window, layout) = (rule.text_of("window"), rule.text_of("layout"));
            let pattern = parse([window]).pop();
            match (pattern, language_of(layout)) {
                (Some(pattern), _) if pattern.problem().is_some() => settings.problems.push(pattern.problem().unwrap_or_default().to_string()),
                (Some(pattern), Some(language)) => {
                    settings.windows.push(pattern);
                    settings.languages.push(language);
                }
                _ => settings.problems.push(format!("the layout rule \"{window}\" with the layout \"{layout}\" is not complete")),
            }
        }
        settings
    }

    /// The narrowest rule wins, at the same narrowness the first one. Without a rule the default counts.
    fn language_for(&self, id: WindowId, reader: &dyn WindowReader) -> Option<u16> {
        let rule = best(&self.windows, id, reader).and_then(|found| self.windows.iter().position(|pattern| std::ptr::eq(pattern, found)));
        rule.map(|place| self.languages[place]).or(self.default)
    }

    fn has_rules(&self) -> bool {
        self.default.is_some() || !self.windows.is_empty()
    }
}

pub struct AutoLayout {
    layouts: Rc<dyn LayoutControl>,
    notices: Rc<dyn Notices>,
    pub settings: AutoLayoutSettings,
    /// The desktop, the taskbar, the start menu and the window switcher. They get no layout.
    system: Vec<Pattern>,
    /// The time of the last letter in this window. None: the next letter is the first one.
    typed_at: Option<u64>,
    had_caps_lock: bool,
}

impl AutoLayout {
    pub fn new(layouts: Rc<dyn LayoutControl>, notices: Rc<dyn Notices>, settings: AutoLayoutSettings) -> AutoLayout {
        let system = built_in_lists().iter().flat_map(|(_, windows)| parse_list(windows)).collect();
        AutoLayout { layouts, notices, settings, system, typed_at: None, had_caps_lock: false }
    }

    /// A window became active. It gets the layout of its rule, each time.
    pub fn on_window(&mut self, id: WindowId, reader: &dyn WindowReader) -> Result<(), String> {
        self.typed_at = None;
        self.on_check(id, reader)
    }

    /// A short time later the window is still active. The backend calls it after each of `CHECK_WAITS_MS`, so a layout that Windows changed late is corrected.
    pub fn on_check(&mut self, id: WindowId, reader: &dyn WindowReader) -> Result<(), String> {
        if !self.settings.has_rules() || matches(&self.system, id, reader) {
            return Ok(());
        }
        match self.settings.language_for(id, reader) {
            Some(language) if self.layouts.current().map(|layout| (layout & 0xFFFF) as u16) != Some(language) => self.layouts.switch_to(language),
            _ => Ok(()),
        }
    }

    /// A letter key went down without Ctrl, Alt or Win. The tip shows at the first letter in a window, after a pause and after a change of Caps Lock. `now` is a time in milliseconds.
    pub fn on_typing(&mut self, now: u64, has_caps_lock: bool) {
        if !self.settings.has_tip {
            return;
        }
        let is_start = self.typed_at.is_none_or(|time| now.saturating_sub(time) >= TYPING_PAUSE_MS) || has_caps_lock != self.had_caps_lock;
        self.typed_at = Some(now);
        self.had_caps_lock = has_caps_lock;
        if let Some(layout) = self.layouts.current().filter(|_| is_start) {
            self.notices.tip_at_caret(&format!("{}{}", layout_name(layout), if has_caps_lock { " CAPS" } else { "" }), TIP_MS);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::{Cell, RefCell};

    #[derive(Default)]
    struct FakeLayouts {
        current: Cell<u32>,
        asked: RefCell<Vec<u16>>,
    }

    impl LayoutControl for FakeLayouts {
        fn next(&self) -> Result<(), String> {
            Ok(())
        }
        fn switch_to(&self, language: u16) -> Result<(), String> {
            self.asked.borrow_mut().push(language);
            self.current.set(u32::from(language) << 16 | u32::from(language));
            Ok(())
        }
        fn current(&self) -> Option<u32> {
            Some(self.current.get())
        }
    }

    #[derive(Default)]
    struct FakeNotices(RefCell<Vec<String>>);

    impl Notices for FakeNotices {
        fn tip(&self, text: &str, _milliseconds: u32) {
            self.0.borrow_mut().push(text.to_string());
        }
        fn info(&self, _text: &str) {}
        fn note(&self, _title: &str, _text: &str, _milliseconds: u32, _on_click: Box<dyn FnOnce() + Send>) {}
        fn choose(&self, _lines: &[&str]) -> Option<usize> {
            None
        }
    }

    /// Program, class and title of the windows 1 to 5.
    struct Desk;

    impl Desk {
        fn part(id: WindowId, place: usize) -> String {
            [["Telegram.exe", "Qt", "Chat"], ["Code.exe", "Chrome_WidgetWin_1", "main.rs"], ["chrome.exe", "Chrome_WidgetWin_1", "Telegram Web"], ["chrome.exe", "Chrome_WidgetWin_1", "News"], ["explorer.exe", "Shell_TrayWnd", ""]][id as usize - 1][place].to_string()
        }
    }

    impl WindowReader for Desk {
        fn program(&self, id: WindowId) -> String {
            Desk::part(id, 0)
        }
        fn path(&self, _id: WindowId) -> String {
            String::new()
        }
        fn class_name(&self, id: WindowId) -> String {
            Desk::part(id, 1)
        }
        fn title(&self, id: WindowId) -> String {
            Desk::part(id, 2)
        }
    }

    fn settings(default: &str, rules: &str) -> AutoLayoutSettings {
        AutoLayoutSettings::read(|name| match name {
            "DefaultLayout" => Some(default.to_string()),
            "LayoutRules" => Some(rules.to_string()),
            _ => None,
        })
    }

    fn started(settings: AutoLayoutSettings) -> (Rc<FakeLayouts>, Rc<FakeNotices>, AutoLayout) {
        let (layouts, notices) = (Rc::new(FakeLayouts::default()), Rc::new(FakeNotices::default()));
        layouts.current.set(0x0409_0409);
        (layouts.clone(), notices.clone(), AutoLayout::new(layouts, notices, settings))
    }

    #[test]
    fn a_window_gets_the_layout_of_its_rule_or_the_default() {
        let rules = settings("ENG", r#"[{"window":"exe:telegram.exe","layout":"RUS"},{"window":"exe:chrome.exe","layout":"0x0409"},{"window":"exe:chrome.exe +title:telegram","layout":"RU"}]"#);
        assert!(rules.problems.is_empty(), "{:?}", rules.problems);
        let (layouts, _, mut auto) = started(rules);
        for id in [2, 1, 5, 1, 2, 3, 4] {
            auto.on_window(id, &Desk).unwrap();
        }
        // The taskbar (5) changes nothing, and a window that has its layout gets no request.
        assert_eq!(*layouts.asked.borrow(), [0x0419, 0x0409, 0x0419, 0x0409]);
        // The user changed the layout by hand: it stays until the next change of the window.
        layouts.switch_to(0x0419).unwrap();
        layouts.asked.borrow_mut().clear();
        auto.on_window(2, &Desk).unwrap();
        assert_eq!(*layouts.asked.borrow(), [0x0409]);
    }

    #[test]
    fn a_layout_that_windows_changes_late_is_corrected() {
        let (layouts, notices, mut auto) = started(settings("ENG", r#"[{"window":"exe:Telegram.exe","layout":"RUS"}]"#));
        auto.on_window(2, &Desk).unwrap();
        assert!(layouts.asked.borrow().is_empty(), "the window looks right at first");
        auto.on_typing(1000, false);
        layouts.current.set(0x0419_0419);
        auto.on_check(2, &Desk).unwrap();
        auto.on_check(2, &Desk).unwrap();
        assert_eq!(*layouts.asked.borrow(), [0x0409], "one request, and none when the layout is right");
        auto.on_typing(1100, false);
        assert_eq!(notices.0.borrow().len(), 1, "a check is no new window for the tip");
    }

    #[test]
    fn without_a_default_only_windows_with_a_rule_change() {
        let (layouts, _, mut auto) = started(settings("", r#"[{"window":"exe:Telegram.exe","layout":"RUS"}]"#));
        auto.on_window(1, &Desk).unwrap();
        auto.on_window(2, &Desk).unwrap();
        assert_eq!(*layouts.asked.borrow(), [0x0419]);
        let (layouts, _, mut auto) = started(settings("", "[]"));
        auto.on_window(1, &Desk).unwrap();
        assert!(layouts.asked.borrow().is_empty());
    }

    #[test]
    fn a_wrong_rule_is_skipped_with_a_reason() {
        let read = settings("Klingon", r#"[{"window":"","layout":"RUS"},{"window":"exe:a.exe","layout":"x"},{"window":"title~:(","layout":"RUS"},7,{"window":"exe:b.exe","layout":"RUS"}]"#);
        assert_eq!((read.default, read.windows.len(), read.languages.len(), read.problems.len()), (None, 1, 1, 5), "{:?}", read.problems);
        assert_eq!((settings("ENG", "{").problems.len(), settings("ENG", "{}").problems.len(), settings("ENG", "").problems.len()), (1, 1, 0));
    }

    #[test]
    fn the_tip_shows_when_typing_starts() {
        let (layouts, notices, mut auto) = started(settings("", ""));
        let shown = || std::mem::take(&mut *notices.0.borrow_mut());
        auto.on_typing(1000, false);
        auto.on_typing(1100, false);
        auto.on_typing(5900, false);
        assert_eq!(shown(), ["ENG"]);
        auto.on_typing(10_900, false);
        assert_eq!(shown(), ["ENG"], "after a pause");
        auto.on_typing(11_000, true);
        auto.on_typing(11_100, true);
        auto.on_typing(11_200, false);
        assert_eq!(shown(), ["ENG CAPS", "ENG"]);
        auto.on_window(1, &Desk).unwrap();
        layouts.current.set(0x0419_0419);
        auto.on_typing(11_300, false);
        assert_eq!(shown(), ["RUS"], "in another window");
        auto.settings.has_tip = false;
        auto.on_typing(99_000, false);
        assert!(shown().is_empty());
    }
}
