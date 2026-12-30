//! The hotkeys of the settings page: the check of a hotkey and of its action, and the lines of the config file for each save.
//! The rules and the texts follow `includes/AKApp.ahk` and `includes/ActionFormat.ahk`, because one page works with both versions.

use crate::action_text::{bind, parse_call};
use crate::config::Ini;
use crate::descriptions::first_choices;
use crate::hotkey::Hotkey;
use crate::hotkey_exclusions::{self, Exclusions};
use crate::json::{object, Json};
use crate::keys::Key;
use crate::settings_page::{failure, success, Change, Now, Outcome};

pub const HOTKEYS: &str = "HOTKEYS";
pub const EXCLUSIONS: &str = "HOTKEY_EXCLUSIONS";

/// A problem of an action text. The form shows it at its parameter.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ActionProblem {
    /// Empty: the problem is about the whole action.
    pub parameter: String,
    /// The parameter in a nested action, as `outer.inner`.
    pub path: String,
    pub message: String,
}

impl ActionProblem {
    fn new(parameter: &str, message: String) -> ActionProblem {
        ActionProblem { parameter: parameter.to_string(), path: parameter.to_string(), message }
    }
}

pub fn problem_list(problems: &[ActionProblem]) -> Json {
    problems.iter().map(|problem| object([("parameter", problem.parameter.as_str().into()), ("path", problem.path.as_str().into()), ("message", problem.message.as_str().into())])).collect::<Vec<_>>().into()
}

fn whole_number(text: &str) -> Option<i64> {
    let text = text.trim();
    let digits = text.trim_start_matches(['+', '-']);
    match digits.strip_prefix("0x").or_else(|| digits.strip_prefix("0X")) {
        Some(hex) => i64::from_str_radix(hex, 16).ok(),
        None => text.parse().ok(),
    }
}

fn number(text: &str) -> Option<f64> {
    whole_number(text).map(|number| number as f64).or_else(|| text.trim().parse().ok().filter(|number: &f64| number.is_finite()))
}

fn plain(value: &Json) -> String {
    value.text().map_or_else(|| value.write(), str::to_string)
}

fn is_free_text(kind: &str) -> bool {
    matches!(kind, "string" | "key" | "layout" | "action")
}

/// Why a value does not fit the description of its parameter, as the end of a sentence.
fn value_problem(param: &Json, kind: &str, text: &str) -> Option<String> {
    if text.contains(['\r', '\n']) {
        return Some("cannot have a line break".to_string());
    }
    let wrong = |wanted: &str| Some(format!("{wanted}, not \"{text}\""));
    match kind {
        "integer" if whole_number(text).is_none() => return wrong("must be a whole number"),
        "number" if number(text).is_none() => return wrong("must be a number"),
        "boolean" if !["true", "false", "0", "1"].iter().any(|word| text.eq_ignore_ascii_case(word)) => return wrong("must be true or false"),
        "color" => {
            let digits = text.strip_prefix("0x").or_else(|| text.strip_prefix("0X")).or_else(|| text.strip_prefix('#')).unwrap_or(text);
            if !(digits.len() == 6 && digits.chars().all(|digit| digit.is_ascii_hexdigit())) && whole_number(text).is_none() {
                return wrong("must be a color such as 0xAACCFF");
            }
        }
        "window" => return if matches!(text, "active" | "cursor") || whole_number(text).is_some() { None } else { wrong("must be active or cursor") },
        _ => {}
    }
    let options: Vec<String> = param.get("options").and_then(Json::list).unwrap_or_default().iter().filter_map(|option| option.get("value")).map(plain).collect();
    if !options.is_empty() {
        return if options.iter().any(|option| option == text) { None } else { wrong(&format!("must be one of: {}", options.join(", "))) };
    }
    let limit = |name: &str| param.get("validation").and_then(|validation| validation.get(name)).filter(|limit| limit.number().is_some());
    let value = number(text)?;
    match (limit("min"), limit("max")) {
        (Some(least), _) if value < least.number()? => wrong(&format!("must be at least {}", least.write())),
        (_, Some(most)) if value > most.number()? => wrong(&format!("must be at most {}", most.write())),
        _ => None,
    }
}

/// Checks an action text for the form of the settings page. It runs nothing.
pub fn action_problems(text: &str, now: &Now) -> Vec<ActionProblem> {
    let text = text.trim();
    let call = parse_call(text);
    if call.name.is_empty() {
        return vec![ActionProblem::new("", "Action cannot be empty".to_string())];
    }
    let Some((action, params)) = now.registry.params_of(&call.name) else {
        return vec![ActionProblem::new("", format!("Unknown action: {}. Choose an action from the list in Settings > Hotkeys, for example ToggleWindowMaximized. If the action belongs to a plugin, turn on that plugin in Settings > Plugins.", call.name))];
    };
    let described = now.descriptions.action(action);
    let (values, texts) = bind(action, &call.arguments, params);
    let choices: Vec<String> = described.map(first_choices).and_then(|choices| choices.list().map(|list| list.iter().map(plain).collect())).unwrap_or_default();
    if let (false, Some(first)) = (choices.is_empty(), params.first()) {
        if !values[0].as_ref().is_some_and(|value| choices.contains(&value.to_lowercase())) {
            return vec![ActionProblem::new(first.name, format!("{action}: choose a command: {}. {}", choices.join(", "), described.map(|action| action.text_of("description")).unwrap_or_default()))];
        }
    }
    let mut problems: Vec<ActionProblem> = texts.iter().map(|text| {
        let own = params.iter().find(|param| ["has two values", "needs a value"].iter().any(|end| *text == format!("{action}: {} {end}", param.name)));
        ActionProblem::new(own.map_or("", |param| param.name), format!("{text}."))
    }).collect();
    for (param, value) in params.iter().zip(&values) {
        let Some(value) = value else { continue };
        let description = described.and_then(|action| action.get("params")).and_then(Json::list).and_then(|list| list.iter().find(|known| known.text_of("name").eq_ignore_ascii_case(param.name))).unwrap_or(&Json::Null);
        let kind = description.get("type").and_then(Json::text).unwrap_or(if param.is_action { "action" } else { "string" });
        if value.is_empty() && (param.default.is_none() || !is_free_text(kind)) {
            if param.default.is_none() {
                problems.push(ActionProblem::new(param.name, format!("{action}: {} needs a value.", param.name)));
            }
            continue;
        }
        if param.default == Some(value) || description.get("default").is_some_and(|default| plain(default) == *value) {
            continue;
        }
        if param.is_action {
            for nested in action_problems(value, now) {
                let path = if nested.path.is_empty() { param.name.to_string() } else { format!("{}.{}", param.name, nested.path) };
                problems.push(ActionProblem { parameter: param.name.to_string(), path, message: format!("{action}: {}: {}", param.name, nested.message) });
            }
        } else if let Some(problem) = value_problem(description, kind, value) {
            problems.push(ActionProblem::new(param.name, format!("{action}: {} {problem}.", param.name)));
        }
    }
    if problems.is_empty() {
        // What only the program itself knows, for example the names of the keys. A hotkey with such an action would not start.
        problems.extend(now.registry.problems(text).into_iter().map(|problem| ActionProblem::new("", format!("{problem}."))));
    }
    problems
}

/// Why a key alone is risky.
fn risky_key(name: &str) -> Option<&'static str> {
    Some(match name {
        "LButton" => "the left mouse button clicks",
        "RButton" => "the right mouse button opens menus",
        "WheelUp" | "WheelDown" => "the mouse wheel scrolls",
        "Space" => "you type with it",
        "Enter" | "NumpadEnter" => "it confirms and starts new lines",
        "Esc" => "it closes and cancels",
        "Tab" => "it moves between fields",
        "Backspace" | "Delete" => "you delete text with it",
        "Up" | "Down" | "Left" | "Right" => "you move with it",
        _ if Key::from_name(name).is_some_and(|key| key.modifier_kind().is_some()) => "every shortcut uses it",
        _ => return None,
    })
}

/// Shift with these keys is normal typing and text selection.
const SHIFT_RISKY_KEYS: [&str; 11] = ["Space", "Enter", "Tab", "Backspace", "Delete", "Up", "Down", "Left", "Right", "Home", "End"];

/// Why a hotkey takes a key away from every program, or None. Only a key alone is risky, or Shift with a typing key. Another modifier, `A & B` and `~` are safe.
pub fn risky_reason(hotkey_text: &str) -> Option<String> {
    let text = hotkey_text.trim();
    if text.is_empty() || text.contains(" & ") {
        return None;
    }
    let place = text.char_indices().take_while(|(place, sign)| "*~$<>^!+#".contains(*sign) && place + sign.len_utf8() < text.len()).last().map_or(0, |(place, sign)| place + sign.len_utf8());
    let (signs, name) = text.split_at(place);
    if signs.contains(['~', '^', '!', '#']) {
        return None;
    }
    let lower = name.to_ascii_lowercase();
    let name = lower.strip_suffix(" up").map_or(name, |rest| &name[..rest.len()]).trim();
    let name = Key::from_name(name).map_or_else(|| name.to_string(), Key::name);
    let is_typing = name.chars().count() == 1 || name == "NumpadDot" || name.strip_prefix("Numpad").is_some_and(|rest| rest.len() == 1 && rest.as_bytes()[0].is_ascii_digit());
    let label = if name == "Esc" { "Escape" } else { name.as_str() };
    if signs.contains('+') {
        return (is_typing || SHIFT_RISKY_KEYS.contains(&name.as_str())).then(|| format!("Shift+{label} is normal typing or text selection"));
    }
    if is_typing {
        return Some(format!("{label} alone is a key you type with"));
    }
    risky_key(&name).map(|reason| format!("{label} alone is needed in every program: {reason}"))
}

/// The same hotkey, also when it is written in another way, for example `^!a` and `!^vk41`.
fn is_same_hotkey(first: &str, second: &str) -> bool {
    match (Hotkey::parse(first), Hotkey::parse(second)) {
        (Ok(first), Ok(second)) => first == second,
        _ => first.trim().eq_ignore_ascii_case(second.trim()),
    }
}

/// The name of the line for a hotkey. A line of the file ends its name at `=`, and `;` or `[` at its start means something else, so these keys get their codes. Both versions read them.
fn line_name(hotkey_text: &str) -> String {
    let text = hotkey_text.trim().replace('=', "vkBB");
    match text.chars().next() {
        Some(';') => format!("vkBA{}", &text[1..]),
        Some('[') => format!("vkDB{}", &text[1..]),
        _ => text,
    }
}

fn exclusions_json(exclusions: &Exclusions) -> Json {
    Json::parse(&hotkey_exclusions::write(exclusions)).unwrap_or(Json::Null)
}

/// The hotkeys for the state of the page.
pub fn hotkeys_json(ini: &Ini) -> Json {
    let hotkeys = ini.section(HOTKEYS).iter().map(|(hotkey, action)| {
        let mut fields = vec![("hotKey".to_string(), hotkey.as_str().into()), ("action".to_string(), action.as_str().into())];
        if let Ok(Some(exclusions)) = hotkey_exclusions::read(ini.get(EXCLUSIONS, hotkey).unwrap_or_default()) {
            fields.push(("exclusions".to_string(), exclusions_json(&exclusions)));
        }
        Json::Object(fields)
    });
    hotkeys.collect::<Vec<_>>().into()
}

/// One save of the page. `AddHotkey`, `SaveHotkey` and `ReplaceHotkey` differ only in the entries that go away.
#[derive(Default)]
pub struct HotkeySave {
    /// The hotkey that the action has now. None: the action gets one more.
    pub old: Option<String>,
    pub hotkey: String,
    pub action: String,
    /// The hotkey of another action that loses it.
    pub taken: Option<String>,
    pub allow_risky: bool,
    /// JSON of the windows where the hotkey is off. Empty keeps the ones of the old hotkey, empty lists take them away.
    pub exclusions: String,
}

fn refused(problems: Vec<String>, action: &str, now: &Now) -> Outcome {
    let of_action = if action.trim().is_empty() { Vec::new() } else { action_problems(action, now) };
    object([("ok", false.into()), ("error", "Hotkey validation failed".into()), ("problems", problems.into_iter().map(Json::from).collect::<Vec<_>>().into()), ("parameterProblems", problem_list(&of_action))]).into()
}

/// The saved entry with this hotkey, by the name of its line. `purpose` is a part of the sentence: replace, remove or take.
fn saved_entry(ini: &Ini, hotkey: &str, purpose: &str) -> Result<String, String> {
    let hotkey = hotkey.trim();
    if hotkey.is_empty() {
        return Err(format!("Missing hotkey to {purpose}"));
    }
    ini.section(HOTKEYS).iter().map(|(name, _)| name).find(|name| is_same_hotkey(name, hotkey)).cloned().ok_or_else(|| format!("Hotkey to {purpose} was not found: {hotkey}"))
}

/// The changes that take the lines of a hotkey away.
fn without(ini: &Ini, name: &str) -> Vec<Change> {
    [HOTKEYS, EXCLUSIONS].into_iter().filter(|section| ini.get(section, name).is_some()).map(|section| Change::new(section, name, None)).collect()
}

pub fn save(wanted: &HotkeySave, now: &Now) -> Result<Outcome, String> {
    let ini = now.ini;
    let taken = wanted.taken.as_deref().map(|hotkey| saved_entry(ini, hotkey, "take")).transpose()?;
    let old = wanted.old.as_deref().map(|hotkey| saved_entry(ini, hotkey, "replace")).transpose()?;
    let (hotkey, action) = (wanted.hotkey.trim(), wanted.action.trim());
    let leaving: Vec<&String> = [&taken, &old].into_iter().flatten().collect();
    let mut problems = Vec::new();
    if hotkey.is_empty() {
        problems.push("Hotkey cannot be empty".to_string());
    }
    if action.is_empty() {
        problems.push("Action cannot be empty".to_string());
    } else {
        problems.extend(action_problems(action, now).into_iter().map(|problem| problem.message));
    }
    if !hotkey.is_empty() && ini.section(HOTKEYS).iter().any(|(name, _)| !leaving.contains(&name) && is_same_hotkey(name, hotkey)) {
        problems.push(format!("Duplicate hotkey: {hotkey}"));
    }
    // A risky hotkey that is already saved stays allowed, so old hotkeys keep working.
    if !wanted.allow_risky && !leaving.iter().any(|name| is_same_hotkey(name, hotkey)) {
        if let Some(reason) = risky_reason(hotkey) {
            problems.push(format!("Risky hotkey blocked: {reason}. Add a modifier such as Ctrl, turn on Passthrough (~) so programs still get the key, or turn on Allow risky keys in More options to save it anyway."));
        }
    }
    if !problems.is_empty() {
        return Ok(refused(problems, action, now));
    }
    let exclusions = if wanted.exclusions.trim().is_empty() {
        old.as_ref().and_then(|name| ini.get(EXCLUSIONS, name)).unwrap_or_default().to_string()
    } else {
        match hotkey_exclusions::read(&wanted.exclusions) {
            Ok(exclusions) => exclusions.map(|exclusions| hotkey_exclusions::write(&exclusions)).unwrap_or_default(),
            Err(problem) => return Ok(refused(vec![format!("Window exclusions: {problem}")], action, now)),
        }
    };
    if let Err(problem) = Hotkey::parse(hotkey) {
        return Ok(object([("ok", false.into()), ("error", "Hotkey bind failed".into()), ("problems", vec![problem.into()].into())]).into());
    }
    let name = line_name(hotkey);
    let mut changes: Vec<Change> = leaving.into_iter().filter(|leaving| !leaving.eq_ignore_ascii_case(&name)).flat_map(|leaving| without(ini, leaving)).collect();
    changes.push(Change::new(HOTKEYS, &name, Some(action)));
    if !exclusions.is_empty() || ini.get(EXCLUSIONS, &name).is_some() {
        changes.push(Change::new(EXCLUSIONS, &name, Some(exclusions.as_str()).filter(|text| !text.is_empty())));
    }
    Ok(Outcome { reply: success(vec![("problems", Vec::new().into())]), changes, needs_state: false })
}

pub fn remove(hotkey: &str, now: &Now) -> Result<Outcome, String> {
    let name = saved_entry(now.ini, hotkey, "remove")?;
    Ok(Outcome { reply: success(vec![("problems", Vec::new().into())]), changes: without(now.ini, &name), needs_state: false })
}

/// Checks an action text for the page. It saves nothing.
pub fn check_action(text: &str, now: &Now) -> Json {
    let problems = action_problems(text, now);
    let mut reply = if problems.is_empty() { success(Vec::new()) } else { failure("") };
    if let Json::Object(fields) = &mut reply {
        fields.retain(|(name, _)| name == "ok");
        fields.push(("parameterProblems".to_string(), problem_list(&problems)));
    }
    reply
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::action_text::Param;
    use crate::actions::{Action, ActionRegistry, Module};
    use crate::descriptions::{Descriptions, Layouts};

    struct Known;

    impl Module for Known {
        fn id(&self) -> &'static str {
            "Known"
        }

        fn actions(&self) -> Vec<Action> {
            let action = |name, params| Action { name, description: "", params, handler: Box::new(|_| Ok(true)) };
            vec![
                action("RemapKeyTo", vec![Param::required("Hotkey").key(), Param::optional("keepModifiers", "0")]),
                action("ToggleWindowOnTop", vec![Param::optional("window", "active")]),
                action("SkipIfBlocklisted", vec![Param::required("blocklistName"), Param::required("actionString").action(), Param::optional("fallbackAction", "").action()]),
            ]
        }
    }

    fn with_now<Answer>(ini: &str, work: impl FnOnce(&Now) -> Answer) -> Answer {
        let mut registry = ActionRegistry::default();
        registry.add_module(&Known).unwrap();
        let descriptions = Descriptions::read(&Layouts::default()).unwrap();
        work(&Now { ini: &Ini::parse(ini), registry: &registry, descriptions: &descriptions, is_running: &|_| true, can_keep: &|_| true, are_rules_paused: false })
    }

    const INI: &str = "[HOTKEYS]\n^!a=ToggleWindowOnTop()\nF1=RemapKeyTo(F13)\nSpace=RemapKeyTo(F14)\n[HOTKEY_EXCLUSIONS]\n^!a={\"check\":\"auto\",\"lists\":[\"Global\"],\"windows\":[]}\n";

    fn saved(wanted: HotkeySave) -> Result<Outcome, String> {
        with_now(INI, |now| save(&wanted, now))
    }

    fn first_problem(outcome: Outcome) -> String {
        assert!(outcome.changes.is_empty(), "{outcome:?}");
        outcome.reply.get("problems").and_then(Json::list).and_then(|list| list.first()).and_then(Json::text).unwrap().to_string()
    }

    fn wanted(old: Option<&str>, hotkey: &str, action: &str) -> HotkeySave {
        HotkeySave { old: old.map(str::to_string), hotkey: hotkey.to_string(), action: action.to_string(), ..HotkeySave::default() }
    }

    #[test]
    fn an_action_is_checked_with_the_names_of_its_parameters() {
        let check = |text: &str| with_now("", |now| action_problems(text, now).into_iter().map(|problem| (problem.path, problem.message)).collect::<Vec<_>>());
        assert_eq!(check("RemapKeyTo(F13)"), []);
        assert_eq!(check("ToggleWindowOnTop(cursor)"), []);
        assert_eq!(check("ToggleWindowOnTop(here)"), [("window".to_string(), "ToggleWindowOnTop: window must be active or cursor, not \"here\".".to_string())]);
        assert_eq!(check("RemapKeyTo()"), [("Hotkey".to_string(), "RemapKeyTo: Hotkey needs a value.".to_string())]);
        assert_eq!(check("SkipIfBlocklisted(Global, ToggleWindowOnTop(here))")[0], ("actionString.window".to_string(), "SkipIfBlocklisted: actionString: ToggleWindowOnTop: window must be active or cursor, not \"here\".".to_string()));
        assert_eq!(check("")[0].1, "Action cannot be empty");
        assert!(check("Nothing()")[0].1.starts_with("Unknown action: Nothing. Choose an action"));
        assert_eq!(check("RemapKeyTo(NoKey)")[0].1, "RemapKeyTo: Hotkey: unknown key \"NoKey\".");
        assert_eq!(with_now("", |now| check_action("RemapKeyTo(F13)", now).write()), "{\"ok\":true,\"parameterProblems\":[]}");
    }

    #[test]
    fn a_value_fits_the_type_and_the_limits_of_its_parameter() {
        let param = object([("options", vec![object([("value", 1.into())]), object([("value", "two".into())])].into())]);
        assert_eq!(value_problem(&param, "string", "1"), None);
        assert_eq!(value_problem(&param, "string", "3").as_deref(), Some("must be one of: 1, two, not \"3\""));
        let param = object([("validation", object([("min", 1.into()), ("max", 8.into())]))]);
        assert_eq!([value_problem(&param, "integer", "0"), value_problem(&param, "integer", "9"), value_problem(&param, "integer", "0x8"), value_problem(&param, "integer", "2.5")].map(Option::unwrap_or_default), ["must be at least 1, not \"0\"", "must be at most 8, not \"9\"", "", "must be a whole number, not \"2.5\""]);
        assert_eq!((value_problem(&Json::Null, "color", "#AACCFF"), value_problem(&Json::Null, "color", "red").is_some(), value_problem(&Json::Null, "boolean", "TRUE")), (None, true, None));
        assert_eq!(value_problem(&Json::Null, "string", "a\nb").as_deref(), Some("cannot have a line break"));
    }

    #[test]
    fn only_a_key_alone_or_shift_with_a_typing_key_is_risky() {
        for hotkey in ["LButton", "Space", "Enter", "NumpadEnter", "Esc", "Tab", "BS", "Delete", "Up", "WheelDown", "a", "vk41", "1", "/", "+", "Numpad5", "LCtrl", "Shift", "LWin", "*Space", "+a", "+Left", "$Enter up"] {
            assert!(risky_reason(hotkey).is_some(), "{hotkey}");
        }
        for hotkey in ["", "F1", "^a", "~LButton", "+F1", "#Space", "CapsLock & a", "MButton", "NumpadAdd", "+WheelUp", "Home", "<^>!a"] {
            assert_eq!(risky_reason(hotkey), None, "{hotkey}");
        }
        assert_eq!(risky_reason("+a").as_deref(), Some("Shift+A is normal typing or text selection"));
        assert_eq!(risky_reason("Escape").as_deref(), Some("Escape alone is needed in every program: it closes and cancels"));
    }

    #[test]
    fn a_new_hotkey_replaces_the_old_line_and_keeps_its_windows() {
        let outcome = saved(wanted(Some("!^A"), "^=", "RemapKeyTo(F15)")).unwrap();
        assert_eq!(outcome.reply.write(), "{\"ok\":true,\"problems\":[]}");
        let exclusions = "{\"check\":\"auto\",\"lists\":[\"Global\"],\"windows\":[]}";
        assert_eq!(outcome.changes, [Change::new(HOTKEYS, "^!a", None), Change::new(EXCLUSIONS, "^!a", None), Change::new(HOTKEYS, "^vkBB", Some("RemapKeyTo(F15)")), Change::new(EXCLUSIONS, "^vkBB", Some(exclusions))]);
        // Empty lists take the windows away.
        let cleared = saved(HotkeySave { exclusions: "{\"check\":\"auto\",\"lists\":[],\"windows\":[]}".to_string(), ..wanted(Some("^!a"), "^!a", "RemapKeyTo(F15)") }).unwrap();
        assert_eq!(cleared.changes, [Change::new(HOTKEYS, "^!a", Some("RemapKeyTo(F15)")), Change::new(EXCLUSIONS, "^!a", None)]);
        assert_eq!([line_name(";"), line_name("["), line_name("^;"), line_name("= up")], ["vkBA", "vkDB", "^;", "vkBB up"]);
        assert!(["vkBA", "vkBB up", "^vkDB"].iter().all(|text| Hotkey::parse(text).is_ok()));
    }

    #[test]
    fn a_wrong_hotkey_changes_nothing() {
        assert_eq!(first_problem(saved(wanted(None, "f1", "RemapKeyTo(F15)")).unwrap()), "Duplicate hotkey: f1");
        assert_eq!(first_problem(saved(wanted(None, "", "RemapKeyTo(F15)")).unwrap()), "Hotkey cannot be empty");
        assert!(first_problem(saved(wanted(None, "b", "RemapKeyTo(F15)")).unwrap()).starts_with("Risky hotkey blocked: B alone is a key you type with. Add"));
        assert!(saved(HotkeySave { allow_risky: true, ..wanted(None, "b", "RemapKeyTo(F15)") }).unwrap().changes.len() == 1);
        // The risky hotkey is saved already, so another action for it is no new risk.
        assert_eq!(saved(wanted(Some("Space"), "Space", "RemapKeyTo(F15)")).unwrap().changes, [Change::new(HOTKEYS, "Space", Some("RemapKeyTo(F15)"))]);
        assert_eq!(first_problem(saved(HotkeySave { exclusions: "[1]".to_string(), ..wanted(None, "F2", "RemapKeyTo(F15)") }).unwrap()), "Window exclusions: the text is not a JSON object");
        assert_eq!(saved(wanted(None, "1Joy2", "RemapKeyTo(F15)")).unwrap().changes, [Change::new(HOTKEYS, "1Joy2", Some("RemapKeyTo(F15)"))]);
        let unknown = saved(wanted(None, "1JoyX", "RemapKeyTo(F15)")).unwrap();
        assert_eq!((unknown.reply.text_of("error"), unknown.changes.len()), ("Hotkey bind failed", 0));
        assert_eq!(saved(wanted(Some("F9"), "F2", "RemapKeyTo(F15)")), Err("Hotkey to replace was not found: F9".to_string()));
        assert_eq!(saved(wanted(Some(""), "F2", "RemapKeyTo(F15)")), Err("Missing hotkey to replace".to_string()));
        let wrong = saved(wanted(None, "F2", "ToggleWindowOnTop(here)")).unwrap();
        assert_eq!(wrong.reply.get("parameterProblems").and_then(Json::list).map(<[Json]>::len), Some(1));
    }

    #[test]
    fn a_hotkey_moves_from_one_action_to_another_and_goes_away() {
        let moved = saved(HotkeySave { taken: Some("F1".to_string()), ..wanted(Some("^!a"), "F1", "ToggleWindowOnTop()") }).unwrap();
        assert_eq!(moved.changes[..3], [Change::new(HOTKEYS, "^!a", None), Change::new(EXCLUSIONS, "^!a", None), Change::new(HOTKEYS, "F1", Some("ToggleWindowOnTop()"))]);
        assert_eq!((moved.changes.len(), moved.changes[3].key.as_str()), (4, "F1"));
        assert_eq!(saved(HotkeySave { taken: Some("F7".to_string()), ..wanted(None, "F7", "ToggleWindowOnTop()") }), Err("Hotkey to take was not found: F7".to_string()));
        with_now(INI, |now| {
            assert_eq!(remove("^!A", now).unwrap().changes, [Change::new(HOTKEYS, "^!a", None), Change::new(EXCLUSIONS, "^!a", None)]);
            assert_eq!(remove("F9", now), Err("Hotkey to remove was not found: F9".to_string()));
            assert_eq!(hotkeys_json(now.ini).list().unwrap()[0].write(), "{\"hotKey\":\"^!a\",\"action\":\"ToggleWindowOnTop()\",\"exclusions\":{\"check\":\"auto\",\"lists\":[\"Global\"],\"windows\":[]}}");
        });
    }
}
