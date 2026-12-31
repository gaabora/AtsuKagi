//! The texts of the settings window: what each setting and each action is, its type, its default and its choices.
//! There is one copy of them for both versions: `__DescribePlugin()` in `plugins/*.ahk`, `includes/GeneralHandlers.ahk` and `includes/AKApp.ahk`. The build takes these files into the program, and `ahk_literals.rs` reads the values out of them.
//! So a new setting is written there, and a test here fails when the text cannot be read.

use crate::actions::ActionRegistry;
use crate::ahk_literals::{pairs, returned, value_after};
use crate::config::Ini;
use crate::json::{object, Json};
use crate::speech::{Language, Voice};

/// The plugins of the AutoHotkey version that this core has, with their source.
const PLUGINS: [(&str, &str); 23] = [
    // Only this core has the feedback for actions, the brightness, the hot corners, the islands and the key hints, so their texts are here.
    (crate::feedback::SECTION, include_str!("action_feedback_settings.txt")),
    ("Automations", include_str!("../../../plugins/Automations.ahk")),
    (crate::brightness::MODULE, include_str!("brightness_settings.txt")),
    ("Clipboard", include_str!("../../../plugins/Clipboard.ahk")),
    ("ControlSurface", include_str!("../../../plugins/ControlSurface.ahk")),
    ("DeviceInput", include_str!("../../../plugins/DeviceInput.ahk")),
    ("GeneralHandlers", include_str!("../../../includes/GeneralHandlers.ahk")),
    (crate::hot_corners::SECTION, include_str!("hot_corners_settings.txt")),
    ("HotkeyModes", include_str!("../../../plugins/HotkeyModes.ahk")),
    (crate::islands::SECTION, include_str!("islands_settings.txt")),
    (crate::key_hints::SECTION, include_str!("key_hints_settings.txt")),
    (crate::key_history::SECTION, include_str!("key_history_settings.txt")),
    ("MetricsLogger", include_str!("../../../plugins/MetricsLogger.ahk")),
    ("Rachana", include_str!("../../../plugins/Rachana.ahk")),
    ("SwapButtonsHandler", include_str!("../../../plugins/SwapButtonsHandler.ahk")),
    ("TextLocaleManager", include_str!("../../../plugins/TextLocaleManager.ahk")),
    // The plugin of the AutoHotkey version is a draft without settings.
    (crate::speech::SECTION, include_str!("speech_settings.txt")),
    ("TouchGesturesSimulator", include_str!("../../../plugins/TouchGesturesSimulator.ahk")),
    ("WinDrag", include_str!("../../../plugins/WinDrag.ahk")),
    ("WindowManager", include_str!("../../../plugins/WindowManager.ahk")),
    ("WindowResizeDialog", include_str!("../../../plugins/WindowResizeDialog.ahk")),
    ("WindowStash", include_str!("../../../plugins/WindowStash.ahk")),
    ("Workspaces", include_str!("../../../plugins/Workspaces.ahk")),
];
const APP: &str = include_str!("../../../includes/AKApp.ahk");
const ACTION_FORMAT: &str = include_str!("../../../includes/ActionFormat.ahk");
const TRAY: &str = include_str!("../../../includes/TrayIconActions.ahk");
const QUICK: &str = include_str!("../../../plugins/Workspaces/WorkspaceQuick.ahk");
const DEFAULT_CONFIG: &str = include_str!("../../../includes/defaultConfig.ahk");

/// The part of the config file with the settings of the app itself.
pub const GENERAL: &str = "GENERAL";
/// The plugin of the actions that the page `General` shows. It is always on.
const GENERAL_PLUGIN: &str = "GeneralHandlers";

/// Settings that this core does not use. The window does not show them. The tip time and the two sounds have no effect in the AutoHotkey version too.
const NOT_HERE: [(&str, &str); 11] = [
    (GENERAL, "SettingsUi"),
    (GENERAL, "ShowErrorWindow"),
    (GENERAL, "ToolTipTimeoutMs"),
    (GENERAL, "StartupSound"),
    (GENERAL, "NotificationSound"),
    ("Workspaces", "DockGlass"),
    ("WinDrag", "CompensateInvisibleBorders"),
    ("WinDrag", "SnapLeftRightTiles"),
    ("WinDrag", "UseSetWindowPos"),
    ("WinDrag", "DebugLog"),
    ("WindowStash", "ShowWindowContent"),
];

/// Choices that only the running system knows: the keyboard layouts, each with its value and its label, and the voices.
#[derive(Clone, Debug, Default)]
pub struct Layouts {
    pub keyboard: Vec<(String, String)>,
    /// The layouts that a text can go between.
    pub text: Vec<(String, String)>,
    pub voices: Vec<Voice>,
}

pub struct Descriptions {
    /// `page` and `fields`.
    general: Json,
    /// The name of a plugin and its description: `plugin`, `page`, `config`, `actions`.
    plugins: Vec<(&'static str, Json)>,
}

fn list_of<'a>(value: &'a Json, name: &str) -> &'a [Json] {
    value.get(name).and_then(Json::list).unwrap_or_default()
}

fn with(mut value: Json, name: &str, field: Json) -> Json {
    if let Json::Object(fields) = &mut value {
        match fields.iter_mut().find(|(known, _)| known == name) {
            Some((_, old)) => *old = field,
            None => fields.push((name.to_string(), field)),
        }
    }
    value
}

/// The settings of the icon in the tray: one for each modifier and gesture. It follows `TrayIconActions.DescribeFields`.
fn tray_fields() -> Result<Json, String> {
    let part = |name: &str| value_after(TRAY, &format!("static {name} := "), &|_, _| None);
    let (modifiers, gestures, defaults) = (part("MODIFIERS")?, part("GESTURES")?, part("DEFAULTS")?);
    let mut fields = Vec::new();
    for modifier in modifiers.list().unwrap_or_default().iter().filter_map(Json::text) {
        for gesture in gestures.list().unwrap_or_default().iter().filter_map(Json::list) {
            let word = |place: usize| gesture.get(place).and_then(Json::text).unwrap_or_default();
            let key = format!("Tray{modifier}{}", word(0));
            let label = if modifier.is_empty() { word(1).to_string() } else { format!("{modifier} + {}", word(1).to_lowercase()) };
            let default = defaults.get(&key).cloned().unwrap_or_else(|| "none".into());
            fields.push(value_after(TRAY, "fields.Push(", &|name, _| match name {
                "key" => Some(key.as_str().into()),
                "label" => Some(label.as_str().into()),
                "TrayIconActions.DEFAULTS.Get" => Some(default.clone()),
                _ => None,
            })?);
        }
    }
    Ok(fields.into())
}

/// The control of a setting without a `control` of its own.
fn control_of(kind: &str) -> &str {
    match kind {
        "boolean" => "switch",
        "integer" | "number" => "number",
        "hotkey" | "modifiers" | "color" => kind,
        _ => "text",
    }
}

/// The settings in groups by their `section`.
fn sections_of(fields: Vec<Json>) -> Vec<(String, Vec<Json>)> {
    let mut sections: Vec<(String, Vec<Json>)> = Vec::new();
    for field in fields {
        let name = field.text_of("section").to_string();
        match sections.iter_mut().find(|(known, _)| *known == name) {
            Some((_, list)) => list.push(field),
            None => sections.push((name, vec![field])),
        }
    }
    sections
}

fn section_list(sections: Vec<(String, Vec<Json>)>) -> Json {
    sections.into_iter().map(|(name, fields)| object([("id", name.as_str().into()), ("title", name.as_str().into()), ("fields", fields.into())])).collect::<Vec<_>>().into()
}

/// The parameters of an action as fields of a form. It follows `ActionFormat.Fields`.
fn action_fields(action: &Json) -> Json {
    let fields = list_of(action, "params").iter().map(|param| {
        let kind = param.get("type").and_then(Json::text).unwrap_or("string");
        let options = if kind == "window" { window_options() } else { param.get("options").or_else(|| param.get("choices")).cloned().unwrap_or_else(|| Vec::new().into()) };
        let control = match kind {
            "boolean" => "switch",
            _ if options.list().is_some_and(|list| !list.is_empty()) => "select",
            "integer" | "number" => "number",
            "color" | "action" => kind,
            _ => "text",
        };
        let validation = param.get("validation").cloned().unwrap_or(Json::Object(Vec::new()));
        let label = param.get("label").cloned().unwrap_or_else(|| param.text_of("name").into());
        let mut field = object([("key", param.text_of("name").into()), ("label", label), ("description", param.text_of("description").into()), ("type", kind.into()), ("control", param.get("control").cloned().unwrap_or_else(|| control.into())), ("options", options), ("validation", with(validation, "required", param.get("default").is_none().into()))]);
        for extra in ["default", "defaultLabel", "rowText", "condition"] {
            if let Some(value) = param.get(extra) {
                field = with(field, extra, value.clone());
            }
        }
        field
    });
    fields.collect::<Vec<_>>().into()
}

fn window_options() -> Json {
    value_after(ACTION_FORMAT, "static WINDOW_OPTIONS := ", &|_, _| None).unwrap_or(Json::Null)
}

/// The commands of an action that needs one as its first value and nothing more. It follows `ActionFormat.FirstArgChoices`.
pub fn first_choices(action: &Json) -> Json {
    let params = list_of(action, "params");
    let is_command = params.first().is_some_and(|param| param.get("default").is_none() && param.get("options").is_some()) && params.iter().skip(1).all(|param| param.get("default").is_some());
    let choices = if is_command { list_of(&params[0], "options").iter().filter_map(|option| option.get("value")).map(|value| value.text().map_or_else(|| value.write(), str::to_string).into()).collect() } else { Vec::new() };
    Json::List(choices)
}

impl Descriptions {
    pub fn read(layouts: &Layouts) -> Result<Descriptions, String> {
        let choices = |list: &[(String, String)]| Json::List(list.iter().map(|(value, label)| object([("value", value.as_str().into()), ("label", label.as_str().into())])).collect());
        let voices_of = |code: &str| {
            let language = Language::ALL.into_iter().find(|language| language.code() == code)?;
            let voices = layouts.voices.iter().filter(|voice| voice.speaks(language)).map(|voice| (voice.name.clone(), voice.name.trim_start_matches("Microsoft ").to_string()));
            Some(choices(&[("auto".to_string(), "auto".to_string())].into_iter().chain(voices).collect::<Vec<_>>()))
        };
        let names = |source: &'static str| {
            move |name: &str, values: &[Json]| match name {
                "this._voiceChoices" => voices_of(values.first()?.text()?),
                "ActionFormat.WindowParam" => value_after(ACTION_FORMAT, "static WindowParam() => ", &|_, _| None).ok(),
                "TrayIconActions.DescribeFields" => tray_fields().ok(),
                "WorkspaceQuick.DEFAULT" => value_after(QUICK, "static DEFAULT := ", &|_, _| None).ok(),
                "A_IsCompiled" => Some(1.into()),
                "this._keyboardLayoutChoices" => Some(choices(&layouts.keyboard)),
                "this._defaultLayoutChoices" => Some(choices(&[vec![(String::new(), "Do not switch".to_string())], layouts.keyboard.clone()].concat())),
                "this._textLayoutChoices" => Some(choices(&layouts.text)),
                _ => value_after(source, &format!("static {} := ", name.rsplit('.').next()?), &|_, _| None).ok(),
            }
        };
        let is_here = |plugin: &str, field: &Json| !NOT_HERE.contains(&(plugin, field.text_of("key")));
        let general = returned(APP, "__DescribeGeneralSettings", &names(APP))?;
        let fields: Vec<Json> = list_of(&general, "fields").iter().filter(|field| is_here(GENERAL, field)).cloned().collect();
        let mut plugins = Vec::new();
        for (id, source) in PLUGINS {
            let description = returned(source, "__DescribePlugin", &names(source)).map_err(|problem| format!("{id}: {problem}"))?;
            let config: Vec<Json> = list_of(&description, "config").iter().filter(|field| is_here(id, field)).cloned().collect();
            plugins.push((id, with(description, "config", config.into())));
        }
        Ok(Descriptions { general: with(general, "fields", fields.into()), plugins })
    }

    /// The names of the plugins that the user can turn on and off.
    pub fn plugin_names(&self) -> impl Iterator<Item = &'static str> + '_ {
        self.plugins.iter().map(|(id, _)| *id).filter(|id| *id != GENERAL_PLUGIN)
    }

    /// The description of a setting. `section` is the name of a plugin or `GENERAL`.
    pub fn field(&self, section: &str, key: &str) -> Option<&Json> {
        let fields = if section == GENERAL { list_of(&self.general, "fields") } else { list_of(&self.plugins.iter().find(|(id, _)| *id == section)?.1, "config") };
        fields.iter().find(|field| field.text_of("key") == key)
    }

    /// The description of an action by its name in any case of letters.
    pub fn action(&self, name: &str) -> Option<&Json> {
        self.plugins.iter().flat_map(|(_, description)| list_of(description, "actions")).find(|action| action.text_of("action").eq_ignore_ascii_case(name))
    }

    fn actions_of(&self, plugin: &str, registry: &ActionRegistry) -> Json {
        let description = self.plugins.iter().find(|(id, _)| *id == plugin).map(|(_, description)| description);
        let actions = description.map(|description| list_of(description, "actions")).unwrap_or_default().iter().filter(|action| registry.has(action.text_of("action"))).map(|action| {
            let text = |name: &str| (name.to_string(), Json::from(action.text_of(name)));
            let mut fields = vec![text("action"), text("label"), text("description"), text("category")];
            fields.push(("firstArgChoices".to_string(), first_choices(action)));
            fields.push(("params".to_string(), action_fields(action)));
            if let Some(target) = action.get("target") {
                fields.push(("target".to_string(), target.clone()));
            }
            Json::Object(fields)
        });
        actions.collect::<Vec<_>>().into()
    }

    /// The page `General`, with the values of the config.
    pub fn general_page(&self, ini: &Ini, registry: &ActionRegistry) -> Json {
        let fields = list_of(&self.general, "fields").iter().map(|field| {
            let value = ini.get(GENERAL, field.text_of("key")).map(Json::from).or_else(|| field.get("default").cloned()).unwrap_or_else(|| "".into());
            with(with(with(field.clone(), "value", value), "scope", "general".into()), "pluginId", GENERAL.into())
        });
        let page = with(self.general.get("page").cloned().unwrap_or(Json::Object(Vec::new())), "enabled", true.into());
        with(with(page, "sections", section_list(sections_of(fields.collect()))), "actions", self.actions_of(GENERAL_PLUGIN, registry))
    }

    /// The pages of the plugins that `is_on` allows. A plugin without a page of its own has none.
    pub fn plugin_pages(&self, ini: &Ini, registry: &ActionRegistry, is_on: &dyn Fn(&str) -> bool) -> Json {
        let pages = self.plugins.iter().filter(|(id, _)| is_on(id)).filter_map(|(id, description)| {
            let own_page = description.get("page")?;
            let plugin = description.get("plugin").cloned().unwrap_or(Json::Null);
            let text = |name: &str| Json::from(own_page.get(name).and_then(Json::text).unwrap_or_else(|| plugin.text_of(name)));
            let fields = list_of(description, "config").iter().filter(|field| !field.text_of("section").is_empty()).map(|field| {
                let kind = field.get("type").and_then(Json::text).unwrap_or("string");
                let key = field.text_of("key");
                let default = field.get("default").cloned().unwrap_or_else(|| "".into());
                let mut shown = field.clone();
                for (name, value) in [("pluginId", Json::from(*id)), ("label", field.get("label").and_then(Json::text).unwrap_or(key).into()), ("description", field.text_of("description").into()), ("type", kind.into()), ("control", field.get("control").and_then(Json::text).unwrap_or(control_of(kind)).into()), ("value", ini.get(id, key).map_or_else(|| default.clone(), Json::from)), ("default", default), ("scope", "plugin".into())] {
                    shown = with(shown, name, value);
                }
                shown
            });
            let mut sections = sections_of(fields.collect());
            sections.sort_by_key(|(name, _)| name.to_lowercase());
            let order = own_page.get("navOrder").cloned().unwrap_or_else(|| 100.into());
            Some(object([("id", (*id).into()), ("enabled", true.into()), ("title", plugin.text_of("title").into()), ("description", text("description")), ("icon", text("icon")), ("navOrder", order), ("sections", section_list(sections)), ("actions", self.actions_of(id, registry))]))
        });
        pages.collect::<Vec<_>>().into()
    }
}

/// The hotkeys of a new config: the name of an action and its hotkeys, only for the actions that `is_known` knows.
pub fn default_hotkeys(is_known: &dyn Fn(&str) -> bool) -> Json {
    let mut found: Vec<(String, Json)> = Vec::new();
    for (hotkey, action) in pairs(DEFAULT_CONFIG, "config").unwrap_or_default() {
        let name = crate::action_text::parse_call(&action).name;
        if !is_known(&name) {
            continue;
        }
        match found.iter_mut().find(|(known, _)| *known == name) {
            Some((_, Json::List(list))) => list.push(hotkey.into()),
            _ => found.push((name, Json::List(vec![hotkey.into()]))),
        }
    }
    Json::Object(found)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::action_text::Param;
    use crate::actions::{Action, Module};
    use std::rc::Rc;

    fn descriptions() -> Descriptions {
        Descriptions::read(&Layouts { keyboard: vec![("ENG".into(), "English (ENG)".into())], text: vec![("EN".into(), "English (EN)".into())], voices: [("Microsoft Irina", "ru-RU"), ("Microsoft Pavel", "ru-RU"), ("Microsoft Zira", "en-US")].map(|(name, language)| Voice { name: name.into(), language: language.into() }).into() }).unwrap()
    }

    #[test]
    fn every_description_of_the_other_version_is_read() {
        let descriptions = descriptions();
        for (id, description) in &descriptions.plugins {
            assert_eq!(description.get("plugin").map(|plugin| plugin.text_of("id")), Some(*id));
            for field in list_of(description, "config") {
                assert!(!field.text_of("key").is_empty() && field.get("default").is_some(), "{id}: {}", field.write());
            }
            for action in list_of(description, "actions") {
                assert!(!action.text_of("action").is_empty() && !action.text_of("label").is_empty(), "{id}: {}", action.write());
                assert!(list_of(action, "params").iter().all(|param| !param.text_of("name").is_empty()), "{id}: {}", action.write());
            }
        }
        // A setting that is not shown must exist in the source, else its line can go away.
        for (section, key) in NOT_HERE {
            let source = if section == GENERAL { APP } else { PLUGINS.iter().find(|(id, _)| *id == section).unwrap().1 };
            assert!(source.contains(&format!("\"key\", \"{key}\"")), "{section}.{key}");
            assert!(descriptions.field(section, key).is_none());
        }
        assert_eq!(descriptions.field("Workspaces", "WindowButtonPin").and_then(|field| field.number_of("default")), Some(0.0));
        assert_eq!(descriptions.field(GENERAL, "TrayCtrlWheelUp").map(|field| (field.text_of("label"), field.text_of("default"))), Some(("Ctrl + wheel up", "none")));
        assert_eq!(descriptions.field(GENERAL, "TrayDoubleClick").map(|field| (field.text_of("label"), field.text_of("default"))), Some(("Double click", "settings")));
        assert!(Json::parse(descriptions.field("Workspaces", "QuickItems").unwrap().text_of("default")).is_ok());
    }

    struct Known;

    impl Module for Known {
        fn id(&self) -> &'static str {
            "Known"
        }

        fn actions(&self) -> Vec<Action> {
            ["ToggleWindowOnTop", "RemapKeyTo", "SwitchKeyboardLayout", "StashWindow"].map(|name| Action { name, description: "", params: vec![Param::required("value")], handler: Box::new(|_| Ok(true)) }).into()
        }
    }

    #[test]
    fn a_page_has_the_values_of_the_config_and_only_known_actions() {
        let descriptions = descriptions();
        let mut registry = ActionRegistry::default();
        registry.add_module(&Known).unwrap();
        let ini = Ini::parse("[GENERAL]\nWelcomeMessage=Hi\n[WindowManager]\nWindowTransparencyValue=99\n");
        let general = descriptions.general_page(&ini, &registry);
        let sections = list_of(&general, "sections");
        assert_eq!(sections.iter().map(|section| section.text_of("title")).collect::<Vec<_>>(), ["General", "Notifications", "App Hotkeys", "Tray icon"]);
        let first = &list_of(&sections[0], "fields")[0];
        assert_eq!((first.text_of("value"), first.text_of("scope")), ("Hi", "general"));
        assert_eq!(list_of(&general, "actions").iter().map(|action| action.text_of("action")).collect::<Vec<_>>(), ["RemapKeyTo"]);
        let pages = descriptions.plugin_pages(&ini, &registry, &|id| id != "Clipboard");
        let page = |id: &str| pages.list().unwrap().iter().find(|page| page.text_of("id") == id);
        assert!(page("Clipboard").is_none() && page("GeneralHandlers").is_none());
        let manager = page("WindowManager").unwrap();
        let fields: Vec<&Json> = list_of(manager, "sections").iter().flat_map(|section| list_of(section, "fields")).collect();
        let field = fields.iter().find(|field| field.text_of("key") == "WindowTransparencyValue").unwrap();
        assert_eq!((field.text_of("value"), field.text_of("pluginId")), ("99", "WindowManager"));
        assert_eq!(list_of(manager, "actions").len(), 1);
        let layout = &list_of(&list_of(page("TextLocaleManager").unwrap(), "actions")[0], "params")[0];
        assert_eq!(layout.text_of("control"), "select");
        assert_eq!(layout.get("validation").and_then(|validation| validation.get("required")), Some(&Json::Bool(false)));
        assert_eq!(list_of(layout, "options")[0].text_of("value"), "ENG");
        // The automatic layout: the default can be off, and the page shows its own control for the rules.
        let fields: Vec<&Json> = list_of(page("TextLocaleManager").unwrap(), "sections").iter().flat_map(|section| list_of(section, "fields")).collect();
        let values = |place: usize| list_of(fields[place], "options").iter().map(|option| option.text_of("value")).collect::<Vec<_>>();
        assert_eq!((fields[0].text_of("key"), values(0)), ("DefaultLayout", vec!["", "ENG"]));
        assert_eq!((fields[1].text_of("key"), fields[1].text_of("control"), values(1)), ("LayoutRules", "layout-rules", vec!["ENG"]));
    }

    #[test]
    fn the_examples_of_the_browser_preview_are_the_real_pages_that_only_this_core_has() {
        let mut registry = ActionRegistry::default();
        registry.add_module(&crate::brightness::BrightnessModule { pointer: std::rc::Rc::new(|| None), send: std::rc::Rc::new(|_| {}) }).unwrap();
        use crate::speech::{tests::{module, Fake, SilentSpeaker}, SpeechSettings};
        registry.add_module(&module(&Rc::new(SilentSpeaker::default()), &Rc::new(Fake::default()), Rc::new(|| SpeechSettings::read(|_| None)))).unwrap();
        registry.add_module(&crate::sounds::SoundModule { sounds: Rc::new(crate::sounds::tests::SilentSounds::default()), volume: Rc::new(|| None) }).unwrap();
        registry.add_module(&crate::key_history::KeyHistoryModule { toggle: Rc::new(|| Ok(true)) }).unwrap();
        let examples = [
            (crate::feedback::SECTION, include_str!("../../../ui/src/host/action-feedback-example.json"), include_str!("feedback.rs")),
            (crate::brightness::MODULE, include_str!("../../../ui/src/host/brightness-example.json"), include_str!("brightness.rs")),
            (crate::hot_corners::SECTION, include_str!("../../../ui/src/host/hot-corners-example.json"), include_str!("hot_corners.rs")),
            (crate::islands::SECTION, include_str!("../../../ui/src/host/islands-example.json"), include_str!("islands.rs")),
            (crate::key_hints::SECTION, include_str!("../../../ui/src/host/key-hints-example.json"), include_str!("key_hints.rs")),
            (crate::key_history::SECTION, include_str!("../../../ui/src/host/key-history-example.json"), include_str!("key_history.rs")),
            (crate::speech::SECTION, include_str!("../../../ui/src/host/text-to-speech-example.json"), include_str!("speech.rs")),
        ];
        // HARIBOL_WRITE_EXAMPLES=1 writes the files again.
        let is_write = std::env::var_os("HARIBOL_WRITE_EXAMPLES").is_some();
        for (id, example, source) in examples {
            let pages = descriptions().plugin_pages(&Ini::parse(""), &registry, &|plugin| plugin == id);
            let page = &pages.list().unwrap()[0];
            if is_write {
                // HotCorners has the file hot-corners-example.json.
                let name: String = id.char_indices().flat_map(|(place, letter)| (place > 0 && letter.is_uppercase()).then_some('-').into_iter().chain(letter.to_lowercase())).collect();
                std::fs::write(format!("{}/../../ui/src/host/{name}-example.json", env!("CARGO_MANIFEST_DIR")), page.write_lines().trim().to_string() + "\n").unwrap();
                continue;
            }
            assert_eq!(page.write_lines().trim(), example.replace("\r\n", "\n").trim(), "{id}: run this test with HARIBOL_WRITE_EXAMPLES=1");
            // The settings that the core reads are the ones that the page shows, and each action has its description.
            for field in list_of(page, "sections").iter().flat_map(|section| list_of(section, "fields")) {
                assert!(source.contains(&format!("\"{}\"", field.text_of("key"))), "{}", field.text_of("key"));
            }
            assert_eq!(list_of(page, "actions").len(), registry.names().iter().filter(|(module, _)| *module == id).count(), "{id}");
        }
    }

    #[test]
    fn the_feedback_page_shows_the_rules_that_the_core_uses() {
        let descriptions = descriptions();
        assert_eq!(descriptions.field(crate::feedback::SECTION, "Rules").unwrap().text_of("default"), crate::feedback::DEFAULT_RULES);
    }

    #[test]
    fn default_hotkeys_are_known_by_their_action() {
        let hotkeys = default_hotkeys(&|name| matches!(name, "ToggleWindowFullScreen" | "Run"));
        assert_eq!(hotkeys.write(), "{\"Run\":[\"#Esc\"],\"ToggleWindowFullScreen\":[\"#!MButton\",\"#F11\"]}");
    }
}
