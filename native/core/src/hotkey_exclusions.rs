//! The windows where one hotkey is off. The section `HOTKEY_EXCLUSIONS` of the config keeps them as JSON with the same key as in `HOTKEYS`:
//! `RButton={"check":"auto","lists":["NoRightClickGesture"],"windows":["exe:reaper.exe","title:Notes"]}`
//! `check` is the window to look at: auto, cursor, active or either. `lists` are names of window lists. `windows` are window patterns.
//! It follows `includes/HotkeyExclusions.ahk`.

use crate::config::Ini;
use crate::input::Condition;
use crate::json::Json;
use crate::window_patterns::{built_in_list, matches, parse, parse_list, Pattern, WindowReader};
use crate::WindowId;
use std::sync::Arc;

/// The window that decides if the hotkey is off.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Check {
    /// The window the action works on, else the one that fits the keys.
    Auto,
    Cursor,
    Active,
    Either,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Exclusions {
    pub check: Check,
    pub lists: Vec<String>,
    pub windows: Vec<String>,
}

/// Reads the JSON text. None: nothing is excluded. The problem is a part of a sentence.
pub fn read(text: &str) -> Result<Option<Exclusions>, String> {
    if text.trim().is_empty() {
        return Ok(None);
    }
    let Ok(Json::Object(fields)) = Json::parse(text) else { return Err("the text is not a JSON object".to_string()) };
    let field = |name: &str| fields.iter().find(|(key, _)| key == name).map(|(_, value)| value);
    let check = match field("check") {
        None => Check::Auto,
        Some(Json::Text(name)) => match name.to_ascii_lowercase().as_str() {
            "auto" => Check::Auto,
            "cursor" => Check::Cursor,
            "active" => Check::Active,
            "either" => Check::Either,
            _ => return Err("\"check\" must be auto, cursor, active or either".to_string()),
        },
        Some(_) => return Err("\"check\" must be auto, cursor, active or either".to_string()),
    };
    let texts = |name: &str| -> Result<Vec<String>, String> {
        match field(name) {
            None => Ok(Vec::new()),
            Some(Json::List(entries)) => {
                let mut found = Vec::new();
                for entry in entries {
                    match entry {
                        Json::Text(text) if text.trim().is_empty() => {}
                        Json::Text(text) => found.push(text.trim().to_string()),
                        Json::Number(number) => found.push(number.to_string()),
                        _ => return Err(format!("\"{name}\" must hold only texts")),
                    }
                }
                Ok(found)
            }
            Some(_) => Err(format!("\"{name}\" must be a list")),
        }
    };
    let (lists, windows) = (texts("lists")?, texts("windows")?);
    Ok((!lists.is_empty() || !windows.is_empty()).then_some(Exclusions { check, lists, windows }))
}

/// The JSON text for the config, empty when nothing is excluded. Only ASCII, so the text does not depend on the encoding of the config file.
pub fn write(exclusions: &Exclusions) -> String {
    if exclusions.lists.is_empty() && exclusions.windows.is_empty() {
        return String::new();
    }
    let check = match exclusions.check {
        Check::Auto => "auto",
        Check::Cursor => "cursor",
        Check::Active => "active",
        Check::Either => "either",
    };
    let texts = |list: &[String]| Json::List(list.iter().map(|text| text.as_str().into()).collect());
    let text = crate::json::object([("check", check.into()), ("lists", texts(&exclusions.lists)), ("windows", texts(&exclusions.windows))]).write();
    let mut units = [0u16; 2];
    text.chars().map(|letter| if letter.is_ascii() { letter.to_string() } else { letter.encode_utf16(&mut units).iter().map(|unit| format!("\\u{unit:04X}")).collect() }).collect()
}

/// True for a hotkey with a mouse button or the wheel, also with modifiers or in `A & B`.
pub fn has_mouse_key(hotkey_text: &str) -> bool {
    hotkey_text.split('&').any(|part| {
        let name = part.trim().trim_start_matches(['*', '~', '$', '<', '>', '^', '!', '+', '#']).trim().to_ascii_lowercase();
        let name = name.strip_suffix(" up").map_or(name.as_str(), str::trim_end);
        matches!(name, "lbutton" | "rbutton" | "mbutton" | "xbutton1" | "xbutton2" | "wheelup" | "wheeldown" | "wheelleft" | "wheelright")
    })
}

/// The actions that work on the window under the pointer.
const POINTER_ACTIONS: [&str; 6] = ["EnterWindowMovingMode", "EnterWindowResizingMode", "EnterWindowQuickPositioningMode", "EnterGestureMode", "UnstashHoveredWindow", "SkipIfBlocklisted"];

/// The window that `auto` means. `action_name` is the action of the hotkey and `window_value` the value of its parameter `window`, when it has one.
pub fn auto_check(hotkey_text: &str, action_name: &str, window_value: Option<&str>) -> Check {
    if POINTER_ACTIONS.iter().any(|name| name.eq_ignore_ascii_case(action_name)) {
        return Check::Cursor;
    }
    match window_value.map(|value| value.trim().to_ascii_lowercase()).as_deref() {
        Some("cursor") => Check::Cursor,
        Some("active") => Check::Active,
        _ if has_mouse_key(hotkey_text) => Check::Cursor,
        _ => Check::Active,
    }
}

/// The windows that a hotkey looks at. The input thread asks at each key press, so the answers must be fast.
pub trait HotkeyWindows: Send + Sync {
    fn under_pointer(&self) -> Option<WindowId>;
    fn active(&self) -> Option<WindowId>;
}

/// True when the hotkey is off now.
pub fn is_off(check: Check, patterns: &[Pattern], windows: &dyn HotkeyWindows, reader: &dyn WindowReader) -> bool {
    let hovered = if check == Check::Active { None } else { windows.under_pointer() };
    if hovered.is_some_and(|id| matches(patterns, id, reader)) {
        return true;
    }
    let active = if check == Check::Cursor { None } else { windows.active() };
    active != hovered && active.is_some_and(|id| matches(patterns, id, reader))
}

/// The windows of a built-in list or of a list of the section `BLOCKLISTS` (or the old name `BLACKLISTS`). None: there is no such list.
pub fn list_text(ini: &Ini, name: &str) -> Option<String> {
    built_in_list(name).map(str::to_string).or_else(|| ini.get("BLOCKLISTS", name).or_else(|| ini.get("BLACKLISTS", name)).map(str::to_string))
}

/// Reads the windows for the conditions of hotkeys.
pub struct ExclusionSource {
    pub windows: Arc<dyn HotkeyWindows>,
    pub reader: Arc<dyn WindowReader + Send + Sync>,
}

impl ExclusionSource {
    /// The condition of a hotkey with exclusions: false in an excluded window, so the key acts there as if there is no hotkey. The lists are read here, so a key press does no parsing.
    /// The second value has one sentence for each problem; with a problem the hotkey still works.
    pub fn condition(&self, ini: &Ini, hotkey_text: &str, action_name: &str, window_value: Option<&str>) -> (Option<Condition>, Vec<String>) {
        let mut problems = Vec::new();
        let exclusions = match read(ini.get("HOTKEY_EXCLUSIONS", hotkey_text).unwrap_or_default()) {
            Ok(Some(exclusions)) => exclusions,
            Ok(None) => return (None, problems),
            Err(problem) => return (None, vec![format!("The window exclusions of {hotkey_text} are ignored: {problem}")]),
        };
        let mut patterns = parse(exclusions.windows.iter().map(String::as_str));
        for name in &exclusions.lists {
            match list_text(ini, name) {
                Some(text) => patterns.extend(parse_list(&text)),
                None => problems.push(format!("The hotkey {hotkey_text} uses a window list that does not exist: {name}")),
            }
        }
        if patterns.is_empty() {
            return (None, problems);
        }
        let check = if exclusions.check == Check::Auto { auto_check(hotkey_text, action_name, window_value) } else { exclusions.check };
        let (windows, reader) = (self.windows.clone(), self.reader.clone());
        (Some(Arc::new(move || !is_off(check, &patterns, windows.as_ref(), reader.as_ref()))), problems)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;

    struct FakeWindows {
        places: Mutex<(Option<WindowId>, Option<WindowId>)>,
    }

    impl HotkeyWindows for FakeWindows {
        fn under_pointer(&self) -> Option<WindowId> {
            self.places.lock().unwrap().0
        }
        fn active(&self) -> Option<WindowId> {
            self.places.lock().unwrap().1
        }
    }

    /// Window 1 is Reaper, window 2 is Notepad, window 3 is the taskbar.
    struct FakeReader;

    impl WindowReader for FakeReader {
        fn program(&self, id: WindowId) -> String {
            ["", "reaper.exe", "notepad.exe", "explorer.exe"].get(id as usize).unwrap_or(&"").to_string()
        }
        fn path(&self, id: WindowId) -> String {
            format!("C:\\Programs\\{}", self.program(id))
        }
        fn class_name(&self, id: WindowId) -> String {
            ["", "REAPERwnd", "Notepad", "Shell_TrayWnd"].get(id as usize).unwrap_or(&"").to_string()
        }
        fn title(&self, id: WindowId) -> String {
            ["", "Project", "Notes", ""].get(id as usize).unwrap_or(&"").to_string()
        }
    }

    #[test]
    fn the_json_text_is_read_with_its_problems() {
        assert_eq!(read(""), Ok(None));
        assert_eq!(read("{\"check\":\"cursor\",\"lists\":[],\"windows\":[]}"), Ok(None));
        assert_eq!(read("{\"lists\":[\"NoRightClickGesture\", \" \"],\"windows\":[\"exe:reaper.exe\"]}"), Ok(Some(Exclusions { check: Check::Auto, lists: vec!["NoRightClickGesture".to_string()], windows: vec!["exe:reaper.exe".to_string()] })));
        assert_eq!(read("{\"check\":\"Either\",\"windows\":[\"title:Notes\"]}").unwrap().unwrap().check, Check::Either);
        assert_eq!(read("[1]"), Err("the text is not a JSON object".to_string()));
        assert_eq!(read("{\"check\":\"all\"}"), Err("\"check\" must be auto, cursor, active or either".to_string()));
        assert_eq!(read("{\"lists\":\"Global\"}"), Err("\"lists\" must be a list".to_string()));
        assert_eq!(read("{\"windows\":[[1]]}"), Err("\"windows\" must hold only texts".to_string()));
    }

    #[test]
    fn the_written_text_is_read_again_and_is_ascii() {
        let exclusions = Exclusions { check: Check::Either, lists: vec!["Музыка".to_string()], windows: vec!["title:a \"b\" 😀".to_string()] };
        let text = write(&exclusions);
        assert!(text.is_ascii(), "{text}");
        assert_eq!(read(&text), Ok(Some(exclusions)));
        assert_eq!(write(&Exclusions { check: Check::Auto, lists: Vec::new(), windows: Vec::new() }), "");
    }

    #[test]
    fn auto_means_the_window_of_the_action_or_of_the_keys() {
        assert!(has_mouse_key("RButton") && has_mouse_key("*~^!WheelUp") && has_mouse_key("CapsLock & XButton1") && has_mouse_key("LButton up"));
        assert!(!has_mouse_key("^!T") && !has_mouse_key("CapsLock & F"));
        assert_eq!(auto_check("#Z", "ToggleWindowOnTop", Some("cursor")), Check::Cursor);
        assert_eq!(auto_check("RButton", "ToggleWindowOnTop", Some("active")), Check::Active);
        assert_eq!(auto_check("#Z", "enterwindowmovingmode", None), Check::Cursor);
        assert_eq!(auto_check("MButton", "Run", None), Check::Cursor);
        assert_eq!(auto_check("#Z", "Run", None), Check::Active);
    }

    #[test]
    fn a_hotkey_is_off_in_an_excluded_window() {
        let ini = Ini::parse("[BLOCKLISTS]\nMusic=exe:reaper.exe\n[HOTKEY_EXCLUSIONS]\nRButton={\"lists\":[\"Music\",\"Gone\"]}\n#Z={\"check\":\"either\",\"windows\":[\"title:Notes\"],\"lists\":[\"Taskbar\"]}\n^T={\"check\":1}\n");
        let windows = Arc::new(FakeWindows { places: Mutex::new((Some(1), Some(2))) });
        let source = ExclusionSource { windows: windows.clone(), reader: Arc::new(FakeReader) };
        // A mouse key looks at the window under the pointer.
        let (condition, problems) = source.condition(&ini, "RButton", "Run", None);
        let condition = condition.unwrap();
        assert_eq!(problems, ["The hotkey RButton uses a window list that does not exist: Gone"]);
        assert!(!condition());
        *windows.places.lock().unwrap() = (Some(2), Some(1));
        assert!(condition());
        // Either: the active window or the window under the pointer. A built-in list works by its name.
        let either = source.condition(&ini, "#Z", "Run", None).0.unwrap();
        assert!(!either());
        *windows.places.lock().unwrap() = (Some(3), Some(1));
        assert!(!either());
        *windows.places.lock().unwrap() = (Some(1), Some(1));
        assert!(either());
        // A wrong text gives a problem and no condition. A hotkey without exclusions has no condition.
        let (condition, problems) = source.condition(&ini, "^T", "Run", None);
        assert!(condition.is_none() && problems[0].starts_with("The window exclusions of ^T are ignored"));
        assert!(source.condition(&ini, "F1", "Run", None).0.is_none());
    }
}
