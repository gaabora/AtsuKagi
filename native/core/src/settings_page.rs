//! What the settings page asks for and what it gets: the state of all pages, and the changes of the config file for each save.
//! The names of the calls, the order of their values and the answers are the same as in `includes/AKApp.ahk` and `includes/AKGui.ahk`, so one page works with both versions.
//! Nothing here writes a file. A save gives a list of changes, and the program writes them and reads the config again, as after a change by another program.

use crate::actions::ActionRegistry;
use crate::config::Ini;
use crate::descriptions::{default_hotkeys, Descriptions, GENERAL};
use crate::hotkey_modes;
use crate::hotkey_settings::{self, action_problems, problem_list, HotkeySave};
use crate::json::{object, Json};
use crate::swap_rules;
use crate::window_lists;

/// The section with the debug level of single plugins.
const PLUGIN_DEBUG: &str = "PLUGIN_DEBUG";
const LOWEST_LEVEL: i64 = 0;
const HIGHEST_LEVEL: i64 = 5;

/// One line of the config file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Change {
    pub section: String,
    pub key: String,
    /// None: the line goes away.
    pub value: Option<String>,
}

impl Change {
    pub fn new(section: &str, key: &str, value: Option<&str>) -> Change {
        Change { section: section.to_string(), key: key.to_string(), value: value.map(str::to_string) }
    }
}

/// The answer to a call of the page. The reply is for the case that all changes are written.
#[derive(Clone, Debug, PartialEq)]
pub struct Outcome {
    pub reply: Json,
    pub changes: Vec<Change>,
    /// The page needs the whole state again after the changes.
    pub needs_state: bool,
}

impl From<Json> for Outcome {
    fn from(reply: Json) -> Outcome {
        Outcome { reply, changes: Vec::new(), needs_state: false }
    }
}

pub fn success(more: Vec<(&str, Json)>) -> Json {
    Json::Object(std::iter::once(("ok", true.into())).chain(more).map(|(name, value)| (name.to_string(), value)).collect())
}

pub fn failure(problem: &str) -> Json {
    object([("ok", false.into()), ("error", problem.into())])
}

/// What the page needs besides the config file.
pub struct Now<'a> {
    pub ini: &'a Ini,
    pub registry: &'a ActionRegistry,
    pub descriptions: &'a Descriptions,
    /// True for a plugin that runs now. A plugin that the user just turned on runs after the next start.
    pub is_running: &'a dyn Fn(&str) -> bool,
    /// False for a text with letters that the config file cannot keep.
    pub can_keep: &'a dyn Fn(&str) -> bool,
    /// The user turned all key rules off for now.
    pub are_rules_paused: bool,
}

/// One value of a call as text. The page sends some numbers as numbers and some as text.
fn argument(arguments: &[Json], place: usize) -> String {
    match arguments.get(place) {
        None | Some(Json::Null) => String::new(),
        Some(value) => value.text().map_or_else(|| value.write(), str::to_string),
    }
}

fn is_yes(text: &str) -> bool {
    matches!(text.trim().to_ascii_lowercase().as_str(), "1" | "true")
}

/// The plugins of `DisabledPlugins`, each one time.
fn disabled_plugins(ini: &Ini) -> Vec<String> {
    let mut names: Vec<String> = Vec::new();
    for name in ini.get(GENERAL, "DisabledPlugins").unwrap_or_default().split(',').map(str::trim).filter(|name| !name.is_empty()) {
        if !names.iter().any(|known| known.eq_ignore_ascii_case(name)) {
            names.push(name.to_string());
        }
    }
    names
}

fn whole_number(text: &str) -> Option<i64> {
    let text = text.trim();
    text.parse().ok().or_else(|| text.parse::<f64>().ok().filter(|number| number.fract() == 0.0 && number.abs() < 1e15).map(|number| number as i64))
}

/// A value of the page as the text of the config file. `payload` is JSON.
fn config_text(field: Option<&Json>, payload: &str) -> Result<String, String> {
    let value = Json::parse(payload).unwrap_or_else(|_| payload.into());
    let text = value.text().map_or_else(|| value.write(), str::to_string);
    let kind = field.map(|field| field.text_of("type")).unwrap_or_default();
    let label = field.map(|field| field.text_of("label")).filter(|label| !label.is_empty()).unwrap_or("The value");
    match kind {
        "boolean" => Ok(if is_yes(&text) { "1" } else { "0" }.to_string()),
        "integer" => whole_number(&text).map(|number| number.to_string()).ok_or_else(|| format!("{label} must be a whole number, not \"{text}\"")),
        "number" => text.trim().parse::<f64>().ok().filter(|number| number.is_finite()).map(|_| text.trim().to_string()).ok_or_else(|| format!("{label} must be a number, not \"{text}\"")),
        // A second line would be another setting of the file.
        _ if text.contains(['\r', '\n']) => Err(format!("{label} must be one line of text")),
        _ => Ok(text.trim().to_string()),
    }
}

/// The value of the field is an action, `settings`, `overview` or `none`: a click on the icon in the tray, or a corner of the screen.
fn is_action_field(field: &Json) -> bool {
    field.text_of("control") == "tray-action"
}

impl Now<'_> {
    /// The whole state of the page. `more` has the parts that need the operating system, for example `theme` and `ownTheme`.
    pub fn state(&self, more: Vec<(&str, Json)>) -> Json {
        let now = self;
        let level_of = |text: &str| whole_number(text).filter(|level| (LOWEST_LEVEL..=HIGHEST_LEVEL).contains(level)).map(|level| Json::from(level as i32));
        let levels = now.ini.section(PLUGIN_DEBUG).iter().filter_map(|(plugin, text)| Some((plugin.clone(), level_of(text)?))).collect();
        let names = |names: Vec<String>| Json::List(names.into_iter().map(Json::from).collect());
        let plugins = object([
            ("available", names(self.descriptions.plugin_names().map(str::to_string).collect())),
            ("disabled", names(disabled_plugins(now.ini))),
            ("debugLevels", Json::Object(levels)),
            ("globalDebugLevel", self.debug_level("").into()),
            ("pages", self.descriptions.plugin_pages(now.ini, now.registry, now.is_running)),
        ]);
        let mut state = vec![
            ("generalPage".to_string(), self.descriptions.general_page(now.ini, now.registry)),
            ("plugins".to_string(), plugins),
            ("defaultActionHotkeys".to_string(), default_hotkeys(&|name| now.registry.has(name))),
            ("hotkeys".to_string(), hotkey_settings::hotkeys_json(now.ini)),
            ("windowLists".to_string(), window_lists::lists_json(now.ini)),
        ];
        state.extend(more.into_iter().map(|(name, value)| (name.to_string(), value)));
        Json::Object(state)
    }

    /// The debug level of a plugin, or of the app for a plugin without its own level.
    pub fn debug_level(&self, plugin: &str) -> i32 {
        let ini = self.ini;
        let level = |text: &str| whole_number(text).filter(|level| (LOWEST_LEVEL..=HIGHEST_LEVEL).contains(level)).map(|level| level as i32);
        let default = || self.descriptions.field(GENERAL, "DebugLevel").and_then(|field| field.number_of("default")).unwrap_or(0.0) as i32;
        ini.get(PLUGIN_DEBUG, plugin).and_then(level).or_else(|| ini.get(GENERAL, "DebugLevel").and_then(level)).unwrap_or_else(default)
    }

    /// Answers a call that needs only the config and the actions. None: the call is for the window or for the operating system.
    pub fn call(&self, name: &str, arguments: &[Json]) -> Option<Outcome> {
        let text = |place: usize| argument(arguments, place);
        let outcome = match name {
            "SaveGeneralSetting" => self.save_general(text(0).trim(), &text(1)),
            "SavePluginSetting" => self.save_plugin(text(0).trim(), text(1).trim(), &text(2)),
            "TogglePlugin" => self.toggle_plugin(text(0).trim(), is_yes(&text(1))),
            "SetPluginDebugLevel" => self.set_debug_level(text(0).trim(), &text(1)),
            "CheckAction" => Ok(hotkey_settings::check_action(&text(0), self).into()),
            "AddHotkey" => hotkey_settings::save(&HotkeySave { hotkey: text(0), action: text(1), allow_risky: is_yes(&text(2)), exclusions: text(3), ..HotkeySave::default() }, self),
            "SaveHotkey" => hotkey_settings::save(&HotkeySave { old: Some(text(0)), hotkey: text(1), action: text(2), allow_risky: is_yes(&text(3)), exclusions: text(4), taken: None }, self),
            "ReplaceHotkey" => hotkey_settings::save(&HotkeySave { old: Some(text(0)).filter(|old| !old.trim().is_empty()), hotkey: text(1), action: text(2), taken: Some(text(3)), allow_risky: is_yes(&text(4)), exclusions: text(5) }, self),
            "RemoveHotkey" => hotkey_settings::remove(&text(0), self),
            "SaveWindowList" => window_lists::save(&text(0), &text(1), &text(2), self),
            "DeleteWindowList" => window_lists::delete(&text(0), self),
            "GetSwapRules" => Ok(swap_rules::saved_rules(self).into()),
            "SaveSwapRules" => swap_rules::save(&text(0), self),
            "GetHotkeyModes" => Ok(self.hotkey_modes(self.ini.section(hotkey_modes::SECTION)).into()),
            "SaveHotkeyModes" => self.save_hotkey_modes(&text(0)),
            _ => return None,
        };
        Some(outcome.unwrap_or_else(|problem| failure(&problem).into()))
    }

    /// The modes of the section for the page (`GetHotkeyModes`), the same as `HotkeyModes.GetModesJson` of the AutoHotkey version.
    fn hotkey_modes(&self, lines: &[(String, String)]) -> Json {
        let problems_of = |text: &str| action_problems(text, self).into_iter().map(|problem| problem.message).collect();
        let (table, problems) = hotkey_modes::ModeTable::parse(lines, &problems_of);
        object([("ok", true.into()), ("modes", table.page_json()), ("problems", Json::List(problems.into_iter().map(Json::from).collect()))])
    }

    /// Writes the whole section [HOTKEY_MODES] from the page, only when every line is valid.
    fn save_hotkey_modes(&self, payload: &str) -> Result<Outcome, String> {
        let problems_of = |text: &str| action_problems(text, self).into_iter().map(|problem| problem.message).collect();
        let (lines, problems) = hotkey_modes::lines_of_page(payload, &problems_of)?;
        if let Some(first) = problems.first() {
            let mut reply = failure(&format!("Nothing was saved. {first}"));
            if let Json::Object(fields) = &mut reply {
                fields.push(("problems".to_string(), Json::List(problems.iter().map(|problem| Json::from(problem.as_str())).collect())));
            }
            return Ok(Outcome { reply, changes: Vec::new(), needs_state: false });
        }
        // The old lines go first, so the new ones come in the order of the page.
        let mut changes: Vec<Change> = self.ini.section(hotkey_modes::SECTION).iter().map(|(key, _)| Change::new(hotkey_modes::SECTION, key, None)).collect();
        changes.extend(lines.iter().map(|(key, value)| Change::new(hotkey_modes::SECTION, key, Some(value))));
        Ok(Outcome { reply: self.hotkey_modes(&lines), changes, needs_state: false })
    }

    fn save_general(&self, key: &str, payload: &str) -> Result<Outcome, String> {
        if key.is_empty() {
            return Err("Missing key".to_string());
        }
        let field = self.descriptions.field(GENERAL, key).ok_or_else(|| format!("Unknown [GENERAL] key: {key}"))?;
        let value = config_text(Some(field), payload)?;
        Ok(self.save_value(field, GENERAL, key, &value))
    }

    /// Saves a checked value. An action with a problem is not saved.
    fn save_value(&self, field: &Json, section: &str, key: &str, value: &str) -> Outcome {
        if is_action_field(field) && !matches!(value, "" | "none" | "settings" | "overview") {
            let problems = action_problems(value, self);
            if let Some(first) = problems.first() {
                return object([("ok", false.into()), ("error", first.message.as_str().into()), ("parameterProblems", problem_list(&problems))]).into();
            }
        }
        Outcome { reply: success(Vec::new()), changes: vec![Change::new(section, key, Some(value))], needs_state: false }
    }

    fn save_plugin(&self, plugin: &str, key: &str, payload: &str) -> Result<Outcome, String> {
        if plugin.is_empty() || key.is_empty() {
            return Err("Missing pluginId or key".to_string());
        }
        // The page shows only described settings, so another key is a mistake and not a new line for the file.
        let field = self.descriptions.field(plugin, key).filter(|_| plugin != GENERAL).ok_or_else(|| format!("Unknown [{plugin}] key: {key}"))?;
        let value = config_text(Some(field), payload)?;
        Ok(self.save_value(field, plugin, key, &value))
    }

    fn known_plugin(&self, plugin: &str) -> Result<&'static str, String> {
        if plugin.is_empty() {
            return Err("Missing pluginId".to_string());
        }
        self.descriptions.plugin_names().find(|name| name.eq_ignore_ascii_case(plugin)).ok_or_else(|| format!("Unknown plugin: {plugin}"))
    }

    fn toggle_plugin(&self, plugin: &str, is_on: bool) -> Result<Outcome, String> {
        let plugin = self.known_plugin(plugin)?;
        // Names of plugins that only the other version has stay in the list.
        let mut disabled = disabled_plugins(self.ini);
        disabled.retain(|name| !name.eq_ignore_ascii_case(plugin));
        if !is_on {
            disabled.push(plugin.to_string());
        }
        Ok(Outcome { reply: success(vec![("requiresReload", true.into())]), changes: vec![Change::new(GENERAL, "DisabledPlugins", Some(&disabled.join(",")))], needs_state: true })
    }

    fn set_debug_level(&self, plugin: &str, payload: &str) -> Result<Outcome, String> {
        let plugin = self.known_plugin(plugin)?;
        let level = whole_number(payload.trim().trim_matches('"')).filter(|level| (-1..=HIGHEST_LEVEL).contains(level)).ok_or("Debug level must be -1 or between 0 and 5")?;
        let own = (level >= 0).then(|| level.to_string());
        let effective = if level >= 0 { level as i32 } else { self.debug_level("") };
        Ok(Outcome { reply: success(vec![("effectiveLevel", effective.into())]), changes: vec![Change::new(PLUGIN_DEBUG, plugin, own.as_deref())], needs_state: false })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::action_text::Param;
    use crate::actions::{Action, Module};
    use crate::descriptions::Layouts;

    struct Known;

    impl Module for Known {
        fn id(&self) -> &'static str {
            "Known"
        }

        fn actions(&self) -> Vec<Action> {
            vec![Action { name: "RemapKeyTo", description: "", params: vec![Param::required("Hotkey")], handler: Box::new(|_| Ok(true)) }]
        }
    }

    fn call(ini: &str, name: &str, arguments: &[&str]) -> Outcome {
        let descriptions = Descriptions::read(&Layouts::default()).unwrap();
        let mut registry = ActionRegistry::default();
        registry.add_module(&Known).unwrap();
        let arguments: Vec<Json> = arguments.iter().map(|text| Json::from(*text)).collect();
        Now { ini: &Ini::parse(ini), registry: &registry, descriptions: &descriptions, is_running: &|_| true, can_keep: &|_| true, are_rules_paused: false }.call(name, &arguments).unwrap()
    }

    fn problem(outcome: &Outcome) -> &str {
        assert!(outcome.changes.is_empty() && outcome.reply.get("ok") == Some(&Json::Bool(false)), "{outcome:?}");
        outcome.reply.text_of("error")
    }

    #[test]
    fn a_setting_is_saved_as_the_text_of_its_type() {
        let saved = |plugin: &str, key: &str, value: &str| {
            let outcome = if plugin == GENERAL { call("", "SaveGeneralSetting", &[key, value]) } else { call("", "SavePluginSetting", &[plugin, key, value]) };
            assert_eq!(outcome.reply.write(), "{\"ok\":true}");
            assert_eq!((outcome.changes[0].section.as_str(), outcome.changes[0].key.as_str(), outcome.changes.len()), (plugin, key, 1));
            outcome.changes[0].value.clone().unwrap()
        };
        assert_eq!(saved(GENERAL, "WelcomeMessage", "\"Радхе\""), "Радхе");
        assert_eq!(saved(GENERAL, "DebugLevel", "\"3\""), "3");
        assert_eq!(saved(GENERAL, "NotificationShowBorder", "false"), "0");
        assert_eq!(saved("Workspaces", "TrayIcon", "true"), "1");
        assert_eq!(saved("WindowManager", "WindowTransparencyValue", "99"), "99");
        // A list of items is JSON text inside of JSON text.
        assert_eq!(saved("Workspaces", "QuickItems", "\"[{\\\"kind\\\":\\\"app\\\"}]\""), "[{\"kind\":\"app\"}]");
        assert_eq!(saved(GENERAL, "TrayClick", "\"RemapKeyTo(F13)\""), "RemapKeyTo(F13)");
        assert_eq!(saved(GENERAL, "TrayClick", "\"none\""), "none");
        assert_eq!((saved("HotCorners", "TopLeft", "\"overview\"").as_str(), saved("HotCorners", "TopRight", "\"RemapKeyTo(F13)\"").as_str()), ("overview", "RemapKeyTo(F13)"));
    }

    #[test]
    fn a_wrong_setting_is_refused_with_a_reason() {
        assert_eq!(problem(&call("", "SaveGeneralSetting", &["", "1"])), "Missing key");
        assert_eq!(problem(&call("", "SaveGeneralSetting", &["Nothing", "1"])), "Unknown [GENERAL] key: Nothing");
        assert_eq!(problem(&call("", "SaveGeneralSetting", &["DebugLevel", "\"x\""])), "Debug Level must be a whole number, not \"x\"");
        assert_eq!(problem(&call("", "SaveGeneralSetting", &["WelcomeMessage", "\"a\\n[HOTKEYS]\""])), "Welcome Message must be one line of text");
        assert_eq!(problem(&call("", "SavePluginSetting", &["Workspaces", "", "1"])), "Missing pluginId or key");
        assert_eq!(problem(&call("", "SavePluginSetting", &["Workspaces", "Nothing", "1"])), "Unknown [Workspaces] key: Nothing");
        assert!(!problem(&call("", "SavePluginSetting", &["HotCorners", "TopLeft", "\"Missing()\""])).is_empty());
        let tray = call("", "SaveGeneralSetting", &["TrayClick", "\"Missing()\""]);
        assert!(problem(&tray).starts_with("Unknown action: Missing. "));
        assert_eq!(tray.reply.get("parameterProblems").and_then(Json::list).map(<[Json]>::len), Some(1));
    }

    #[test]
    fn a_plugin_goes_off_and_on_and_keeps_the_others() {
        let ini = "[GENERAL]\nDisabledPlugins=ShellMessageHook, Clipboard,clipboard\n";
        let off = call(ini, "TogglePlugin", &["Workspaces", "0"]);
        assert_eq!((off.changes, off.needs_state), (vec![Change::new(GENERAL, "DisabledPlugins", Some("ShellMessageHook,Clipboard,Workspaces"))], true));
        assert_eq!(off.reply.write(), "{\"ok\":true,\"requiresReload\":true}");
        assert_eq!(call(ini, "TogglePlugin", &["Clipboard", "1"]).changes[0].value.as_deref(), Some("ShellMessageHook"));
        assert_eq!(problem(&call(ini, "TogglePlugin", &["", "1"])), "Missing pluginId");
        assert_eq!(problem(&call(ini, "TogglePlugin", &["Nothing", "1"])), "Unknown plugin: Nothing");
    }

    #[test]
    fn a_plugin_has_its_own_debug_level_or_the_one_of_the_app() {
        let ini = "[GENERAL]\nDebugLevel=2\n[PLUGIN_DEBUG]\nWinDrag=4\n";
        let own = call(ini, "SetPluginDebugLevel", &["Workspaces", "5"]);
        assert_eq!((own.changes, own.reply.number_of("effectiveLevel")), (vec![Change::new(PLUGIN_DEBUG, "Workspaces", Some("5"))], Some(5.0)));
        let removed = call(ini, "SetPluginDebugLevel", &["WinDrag", "-1"]);
        assert_eq!((removed.changes, removed.reply.number_of("effectiveLevel")), (vec![Change::new(PLUGIN_DEBUG, "WinDrag", None)], Some(2.0)));
        for level in ["-2", "6", "x", ""] {
            assert_eq!(problem(&call(ini, "SetPluginDebugLevel", &["WinDrag", level])), "Debug level must be -1 or between 0 and 5");
        }
    }

    #[test]
    fn key_rules_are_saved_only_when_all_are_good() {
        let ini = "[GENERAL]\nSuspendAppHotkey=^#!Esc\n[HOTKEYS]\nXButton1=RemapKeyTo(F13)\nCapsLock & XButton2=RemapKeyTo(F14)\n[SwapButtonsHandler]\nRules=[{\"from\":\"XButton1\",\"to\":\"XButton1\"}]\n";
        let shown = call(ini, "GetSwapRules", &[]).reply;
        assert_eq!((shown.get("ok"), shown.get("paused"), shown.text_of("suspendHotkey"), shown.text_of("error")), (Some(&true.into()), Some(&false.into()), "^#!Esc", ""));
        assert_eq!(shown.get("rules").unwrap().list().unwrap()[0].get("errors").unwrap().write(), "[\"A key cannot be changed to itself.\"]");
        let bad = call(ini, "SaveSwapRules", &["{\"rules\":[{\"from\":\"a\",\"to\":\"\"}]}"]);
        assert_eq!(problem(&bad), "Nothing was saved. Fix the rules marked in red.");
        let good = call(ini, "SaveSwapRules", &["{\"rules\":[{\"from\":\"XButton1\",\"to\":\"XButton2\",\"mode\":\"remap\",\"apps\":[\"Игра.exe\"]}]}"]);
        assert_eq!(good.changes, [Change::new("SwapButtonsHandler", "Rules", Some("[{\"from\":\"XButton1\",\"to\":\"XButton2\",\"mode\":\"remap\",\"apps\":[\"\\u0438\\u0433\\u0440\\u0430.exe\"],\"enabled\":true}]"))]);
        let warnings = good.reply.get("rules").unwrap().list().unwrap()[0].get("warnings").unwrap().write();
        assert!(warnings.contains("already changes this key with RemapKeyTo(F13)") && warnings.contains("stops working in these programs") && warnings.contains("CapsLock & XButton2 uses a changed key"), "{warnings}");
        assert_eq!(problem(&call(ini, "SaveSwapRules", &["["])), "The rules are not valid JSON.");
        assert_eq!(problem(&call(ini, "SaveSwapRules", &["{}"])), "The rules are missing.");
    }

    #[test]
    fn hotkey_modes_are_read_and_the_whole_section_is_written() {
        let ini = "[HOTKEY_MODES]\nWin.@title=Windows\nWin.E=RemapKeyTo(F13)\nWin.Q=Nope\n";
        let shown = call(ini, "GetHotkeyModes", &[]).reply;
        assert_eq!(shown.get("modes").unwrap().write(), "[{\"name\":\"Win\",\"title\":\"Windows\",\"view\":\"\",\"timeout\":null,\"other\":\"\",\"show\":\"\",\"keys\":[{\"key\":\"E\",\"action\":\"RemapKeyTo(F13)\"}]}]");
        assert_eq!(shown.get("problems").unwrap().list().unwrap().len(), 1);
        let saved = call(ini, "SaveHotkeyModes", &["{\"modes\":[{\"name\":\"Win\",\"title\":\"\",\"view\":\"list\",\"keys\":[{\"key\":\"+e\",\"action\":\"RemapKeyTo(F14)\"}]}]}"]);
        let written: Vec<(String, Option<String>)> = saved.changes.iter().map(|change| (change.key.clone(), change.value.clone())).collect();
        assert_eq!(written, [("Win.@title".to_string(), None), ("Win.E".to_string(), None), ("Win.Q".to_string(), None), ("Win.@view".to_string(), Some("list".to_string())), ("Win.+E".to_string(), Some("RemapKeyTo(F14)".to_string()))]);
        let bad = call(ini, "SaveHotkeyModes", &["{\"modes\":[{\"name\":\"Win\",\"keys\":[{\"key\":\"E\",\"action\":\"Nope\"}]}]}"]);
        assert!(problem(&bad).starts_with("Nothing was saved. "), "{bad:?}");
    }

    #[test]
    fn the_state_has_every_part_that_the_page_reads() {
        let descriptions = Descriptions::read(&Layouts::default()).unwrap();
        let mut registry = ActionRegistry::default();
        registry.add_module(&Known).unwrap();
        let ini = Ini::parse("[GENERAL]\nDebugLevel=2\nDisabledPlugins=Clipboard\n[PLUGIN_DEBUG]\nWinDrag=4\nWorkspaces=9\n[HOTKEYS]\n#F1=RemapKeyTo(F13)\n");
        let state = Now { ini: &ini, registry: &registry, descriptions: &descriptions, is_running: &|name| name != "Clipboard", can_keep: &|_| true, are_rules_paused: false }.state(vec![("theme", "dark".into())]);
        let plugins = state.get("plugins").unwrap();
        assert_eq!((plugins.get("disabled").unwrap().write().as_str(), plugins.get("debugLevels").unwrap().write().as_str(), plugins.number_of("globalDebugLevel")), ("[\"Clipboard\"]", "{\"WinDrag\":4}", Some(2.0)));
        assert!(plugins.get("available").unwrap().write().contains("Clipboard"));
        assert!(!plugins.get("pages").unwrap().list().unwrap().iter().any(|entry| entry.text_of("id") == "Clipboard"));
        assert_eq!(state.get("hotkeys").unwrap().write(), "[{\"hotKey\":\"#F1\",\"action\":\"RemapKeyTo(F13)\"}]");
        assert_eq!(state.text_of("theme"), "dark");
        assert_eq!(state.get("windowLists").and_then(Json::list).map(<[Json]>::len), Some(5));
        assert!(state.get("generalPage").is_some() && state.get("defaultActionHotkeys").is_some());
    }
}
