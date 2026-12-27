//! The quick panel of the overview: shortcuts, Haribol actions, switches of boolean settings and a clock, in the setting `QuickItems` (a JSON list).
//! An item has `kind` and `label`. For app, folder, file and link it has a `target` (environment variables are expanded), for action an `action` as in the hotkeys, for toggle a `plugin` and a `key`, and an `icon` name for the page.
//! The page sends only the number of an item. What runs comes from this list.

use crate::json::{object, Json};

pub const DEFAULT: &str = r#"[{"kind":"app","label":"Explorer","target":"%WINDIR%\\explorer.exe"},{"kind":"app","label":"Terminal","target":"%WINDIR%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"},{"kind":"separator"},{"kind":"settings","label":"Haribol settings"},{"kind":"separator"},{"kind":"toggle","label":"Outline the active window","plugin":"Workspaces","key":"OutlineActiveWindow","icon":"outline"},{"kind":"toggle","label":"Hide the dock","plugin":"Workspaces","key":"DockAutoHide","icon":"dock"},{"kind":"separator"},{"kind":"clock","label":"Clock"}]"#;

/// Where the panel shows: never, only where the map leaves room, or always.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum QuickMode {
    Off,
    Auto,
    On,
}

impl QuickMode {
    pub fn from_name(name: &str) -> QuickMode {
        match name.trim().to_ascii_lowercase().as_str() {
            "off" => QuickMode::Off,
            "on" => QuickMode::On,
            _ => QuickMode::Auto,
        }
    }
}

/// What a click on an item starts.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Run {
    /// A program, a folder, a file or an address, with the variables expanded.
    Open(String),
    /// An action as in the hotkeys.
    Action(String),
    /// The settings window.
    Settings,
    /// A boolean setting gets this value.
    Toggle { plugin: String, key: String, value: bool },
    Nothing,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Quick {
    items: Vec<Json>,
}

/// Puts the values of `%NAME%` into the text. A name without a value stays as it is.
pub fn expand(text: &str, variable: &dyn Fn(&str) -> Option<String>) -> String {
    let (mut result, mut rest) = (String::new(), text);
    while let Some(start) = rest.find('%') {
        result.push_str(&rest[..start]);
        let after = &rest[start + 1..];
        match after.find('%').map(|end| (end, variable(&after[..end]))) {
            Some((end, Some(value))) if end > 0 => {
                result.push_str(&value);
                rest = &after[end + 1..];
            }
            _ => {
                result.push('%');
                rest = after;
            }
        }
    }
    result + rest
}

impl Quick {
    /// A text that is no JSON gives the default list. A JSON text that is no list gives an empty panel.
    pub fn load(text: &str) -> Quick {
        let parsed = Json::parse(text).or_else(|_| Json::parse(DEFAULT)).unwrap_or(Json::Null);
        Quick { items: parsed.list().map(<[Json]>::to_vec).unwrap_or_default() }
    }

    pub fn count(&self) -> usize {
        self.items.len()
    }

    /// The text for the setting.
    pub fn text(&self) -> String {
        Json::List(self.items.clone()).write()
    }

    fn kind_of(item: &Json) -> &str {
        match item.text_of("kind") {
            "" => "action",
            kind => kind,
        }
    }

    /// What the page shows. A switch also says if it is on.
    pub fn for_page(&self, is_on: &dyn Fn(&str, &str) -> bool) -> Json {
        let entries = self.items.iter().map(|item| {
            let kind = Quick::kind_of(item);
            let mut fields = vec![("kind".to_string(), Json::from(kind)), ("label".to_string(), Json::from(item.text_of("label")))];
            if let Some(icon) = item.get("icon") {
                fields.push(("icon".to_string(), icon.clone()));
            }
            if kind == "toggle" {
                fields.push(("on".to_string(), i32::from(is_on(item.text_of("plugin"), item.text_of("key"))).into()));
            }
            Json::Object(fields)
        });
        Json::List(entries.collect())
    }

    /// The path whose icon the item shows, for a program, a folder or a file. The page draws a sign for all other items.
    pub fn path_of(&self, place: usize, variable: &dyn Fn(&str) -> Option<String>) -> Option<String> {
        let item = self.items.get(place)?;
        matches!(item.text_of("kind"), "app" | "folder" | "file").then(|| expand(item.text_of("target"), variable)).filter(|path| !path.is_empty())
    }

    /// A switch changes and the overview stays. Everything else needs the overview closed first.
    pub fn stays(&self, place: usize) -> bool {
        self.items.get(place).is_some_and(|item| item.text_of("kind") == "toggle")
    }

    pub fn run_of(&self, place: usize, is_on: &dyn Fn(&str, &str) -> bool, variable: &dyn Fn(&str) -> Option<String>) -> Run {
        let Some(item) = self.items.get(place) else {
            return Run::Nothing;
        };
        match item.text_of("kind") {
            "app" | "folder" | "file" | "link" => Run::Open(expand(item.text_of("target"), variable)),
            "action" => Run::Action(item.text_of("action").to_string()),
            "settings" => Run::Settings,
            "toggle" => {
                let (plugin, key) = (item.text_of("plugin"), item.text_of("key"));
                if plugin.is_empty() || key.is_empty() {
                    return Run::Nothing;
                }
                Run::Toggle { plugin: plugin.to_string(), key: key.to_string(), value: !is_on(plugin, key) }
            }
            _ => Run::Nothing,
        }
    }

    /// A new program, folder or file that the user picked. It goes before the clock and the last separator, so the clock stays at the end.
    pub fn add(&mut self, kind: &str, path: &str) -> bool {
        if !matches!(kind, "app" | "folder" | "file") || path.trim().is_empty() {
            return false;
        }
        let name = path.trim_end_matches(['\\', '/']).rsplit(['\\', '/']).next().unwrap_or_default();
        let label = if kind == "folder" { name } else { name.rsplit_once('.').map_or(name, |(bare, _)| bare) };
        let mut place = self.items.len();
        while place > 0 && matches!(self.items[place - 1].text_of("kind"), "clock" | "separator") {
            place -= 1;
        }
        self.items.insert(place, object([("kind", kind.into()), ("label", label.into()), ("target", path.into())]));
        true
    }

    pub fn remove(&mut self, place: usize) -> bool {
        if place >= self.items.len() {
            return false;
        }
        self.items.remove(place);
        true
    }

    /// Moves an item by some places up (negative) or down.
    pub fn move_by(&mut self, place: usize, step: i32) -> bool {
        let other = place as i64 + i64::from(step);
        if place >= self.items.len() || other < 0 || other >= self.items.len() as i64 {
            return false;
        }
        let item = self.items.remove(place);
        self.items.insert(other as usize, item);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn variable(name: &str) -> Option<String> {
        (name.eq_ignore_ascii_case("windir")).then(|| r"C:\Windows".to_string())
    }

    #[test]
    fn a_variable_in_a_target_gets_its_value() {
        assert_eq!(expand(r"%WINDIR%\explorer.exe", &variable), r"C:\Windows\explorer.exe");
        assert_eq!(expand("100% of %NOTHING% and %", &variable), "100% of %NOTHING% and %");
        assert_eq!(expand("%%WINDIR%", &variable), r"%C:\Windows");
    }

    #[test]
    fn the_default_list_loads_and_tells_the_page_its_items() {
        let quick = Quick::load("not json");
        assert_eq!(quick.count(), 9);
        let page = quick.for_page(&|plugin, key| plugin == "Workspaces" && key == "DockAutoHide").write();
        assert!(page.starts_with(r#"[{"kind":"app","label":"Explorer"},"#), "{page}");
        assert!(page.contains(r#"{"kind":"toggle","label":"Outline the active window","icon":"outline","on":0}"#), "{page}");
        assert!(page.contains(r#"{"kind":"toggle","label":"Hide the dock","icon":"dock","on":1}"#), "{page}");
        assert_eq!(Quick::load("{}").count(), 0);
        assert_eq!(quick.path_of(0, &variable).as_deref(), Some(r"C:\Windows\explorer.exe"));
        assert_eq!(quick.path_of(3, &variable), None);
    }

    #[test]
    fn a_click_runs_what_the_list_says() {
        let quick = Quick::load(r#"[{"kind":"link","target":"https://example.org"},{"label":"Next","action":"SwitchWorkspace(2)"},{"kind":"settings"},{"kind":"toggle","plugin":"Workspaces","key":"DockAutoHide"},{"kind":"toggle"},{"kind":"clock"}]"#);
        let is_on = |_: &str, key: &str| key == "DockAutoHide";
        let run = |place| quick.run_of(place, &is_on, &variable);
        assert_eq!(run(0), Run::Open("https://example.org".to_string()));
        assert_eq!(run(1), Run::Nothing, "an item without a kind is an action only for the page");
        assert_eq!(run(2), Run::Settings);
        assert_eq!(run(3), Run::Toggle { plugin: "Workspaces".to_string(), key: "DockAutoHide".to_string(), value: false });
        assert_eq!((run(4), run(5), run(9)), (Run::Nothing, Run::Nothing, Run::Nothing));
        assert!(quick.stays(3) && !quick.stays(0) && !quick.stays(9));
    }

    #[test]
    fn the_user_adds_moves_and_removes_items() {
        let mut quick = Quick::load(r#"[{"kind":"settings"},{"kind":"separator"},{"kind":"clock"}]"#);
        assert!(quick.add("app", r"C:\Tools\Far Manager\Far.exe") && quick.add("folder", r"D:\Work\") && !quick.add("link", "x") && !quick.add("file", " "));
        assert_eq!(quick.text(), r#"[{"kind":"settings"},{"kind":"app","label":"Far","target":"C:\\Tools\\Far Manager\\Far.exe"},{"kind":"folder","label":"Work","target":"D:\\Work\\"},{"kind":"separator"},{"kind":"clock"}]"#);
        assert!(quick.move_by(2, -2) && !quick.move_by(0, -1) && !quick.move_by(4, 1) && quick.remove(1) && !quick.remove(9));
        assert_eq!(quick.text(), r#"[{"kind":"folder","label":"Work","target":"D:\\Work\\"},{"kind":"app","label":"Far","target":"C:\\Tools\\Far Manager\\Far.exe"},{"kind":"separator"},{"kind":"clock"}]"#);
    }
}
