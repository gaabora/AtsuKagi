//! The shared window lists (`[BLOCKLISTS]`) for the settings page: their names, their texts and the hotkeys that use them. It follows `includes/WindowLists.ahk` and `includes/AKApp.ahk`.

use crate::action_text::{bind, parse_call, write_call};
use crate::actions::ActionRegistry;
use crate::hotkey_exclusions;
use crate::hotkey_settings::{hotkeys_json, EXCLUSIONS, HOTKEYS};
use crate::config::Ini;
use crate::json::{object, Json};
use crate::settings_page::{success, Change, Now, Outcome};
use crate::window_patterns::{built_in_lists, close_problem, parse, parse_list, Pattern, CLOSE_LIST, FOCUS_LIST, NO_FOCUS_LIST};

pub const LISTS: &str = "BLOCKLISTS";
const BUILT_IN_USE: &str = "Built in: windows of Windows itself. They come with the app and cannot change.";
const LONGEST_NAME: usize = 60;

/// Names that the config class of the AutoHotkey version uses for itself.
const RESERVED: [&str; 20] = ["Base", "Capacity", "CaseSense", "Clear", "Clone", "Count", "Default", "DefineProp", "Delete", "DeleteProp", "Get", "GetMethod", "GetOwnPropDesc", "Has", "HasBase", "HasMethod", "HasOwnProp", "HasProp", "OwnProps", "Set"];

/// Lists that the code uses by name: the user can edit their windows, but not rename or delete them.
fn fixed_lists() -> Vec<(String, String)> {
    let mut lists = [
        ("NoMoveResize", "Used by Window Stash: it leaves these windows alone."),
        ("NoCtrlCHotkey", "Used by Text Locale Manager: it sends no Ctrl+C to these windows."),
        ("Global", "Used by all window actions: they change nothing in these windows."),
        ("AllWorkspaces", "Used by Workspaces: these programs are on all workspaces. They never go away and never ask in the dock."),
        (CLOSE_LIST, "Used by Workspaces: a window of these entries gets one normal close request when it appears. Each entry needs a program and a title or a class."),
        ("NotManaged", "Used by Workspaces: no workspace hides or moves these windows."),
        (NO_FOCUS_LIST, "Used by Workspaces: these windows cannot take the focus by themselves. The window before gets it back, and a note tells it. A click, Alt+Tab and the taskbar work as usual."),
        (FOCUS_LIST, "Used by Workspaces: these windows may take the focus. A window on another workspace brings you there and does not ask in the dock."),
    ].map(|(name, used_by)| (name.to_string(), used_by.to_string())).to_vec();
    lists.extend((1..=8).map(|workspace| (format!("OnWorkspace{workspace}"), format!("Used by Workspaces: a new window of these programs opens on workspace {workspace}."))));
    lists
}

fn used_by(name: &str) -> Option<String> {
    fixed_lists().into_iter().find(|(known, _)| known == name).map(|(_, used_by)| used_by)
}

fn is_built_in(name: &str) -> bool {
    built_in_lists().iter().any(|(known, _)| *known == name)
}

/// The lists for the state of the page. The built-in lists come last.
pub fn lists_json(ini: &Ini) -> Json {
    let windows = |text: &str| Json::from(parse_list(text).iter().map(|pattern| pattern.text().into()).collect::<Vec<Json>>());
    let mut own: Vec<&(String, String)> = ini.section(LISTS).iter().collect();
    own.sort();
    let mut built_in = built_in_lists().to_vec();
    built_in.sort_unstable();
    let own = own.into_iter().map(|(name, text)| object([("name", name.as_str().into()), ("windows", windows(text)), ("usedBy", used_by(name).unwrap_or_default().into())]));
    let built_in = built_in.into_iter().map(|(name, text)| object([("name", name.into()), ("windows", windows(text)), ("usedBy", BUILT_IN_USE.into()), ("builtIn", true.into())]));
    own.chain(built_in).collect::<Vec<_>>().into()
}

/// Why a list cannot have this name. `others` are the names of the other lists.
fn name_problem(name: &str, others: &[&str], can_keep: &dyn Fn(&str) -> bool) -> Option<String> {
    let is_word = |sign: char| sign.is_alphanumeric() || sign == '_';
    if name.is_empty() {
        return Some("Type a name for the list.".to_string());
    }
    if name.chars().count() > LONGEST_NAME || !name.starts_with(is_word) || !name.chars().all(|sign| is_word(sign) || " .-".contains(sign)) {
        return Some("A list name can have letters, digits, spaces, dots, - and _, up to 60 characters.".to_string());
    }
    if name.starts_with("__") || RESERVED.iter().any(|reserved| reserved.eq_ignore_ascii_case(name)) {
        return Some("This name is reserved. Choose another name.".to_string());
    }
    let is_name = |known: &str| known.to_lowercase() == name.to_lowercase();
    if let Some(known) = others.iter().find(|known| is_name(known)) {
        return Some(format!("There is already a list with the name {known}."));
    }
    if built_in_lists().iter().any(|(known, _)| is_name(known)) {
        return Some("A built-in list has this name. Choose another name.".to_string());
    }
    if let Some((known, _)) = fixed_lists().iter().find(|(known, _)| is_name(known) && known != name) {
        return Some(format!("Write this name as {known}."));
    }
    (!can_keep(name)).then(|| "The config file cannot keep all letters of this name.".to_string())
}

/// The text of a list for the config file.
fn list_text(windows: &str, name: &str, can_keep: &dyn Fn(&str) -> bool) -> Result<String, String> {
    let windows = Json::parse(windows).ok();
    let entries = windows.as_ref().and_then(Json::list).ok_or("The windows of the list could not be read.")?;
    let mut texts = Vec::new();
    for entry in entries {
        let entry = entry.text().ok_or("A window list can hold only texts.")?;
        if entry.contains([',', '\r', '\n']) {
            return Err(format!("A window list cannot have a comma in its text: {entry}"));
        }
        for pattern in parse([entry]) {
            if let Some(problem) = pattern.problem().map(str::to_string).or_else(|| if name == CLOSE_LIST { close_problem(&pattern) } else { None }) {
                return Err(problem);
            }
            texts.push(Pattern::text(&pattern));
        }
    }
    let text = texts.join(", ");
    if can_keep(&text) { Ok(text) } else { Err("The config file cannot keep all letters of these windows. Use another part of the title or path.".to_string()) }
}

/// Gives a list another name in an action text, also in nested actions. A text that cannot be read stays.
fn rename_in_action(text: &str, old: &str, new: &str, registry: &ActionRegistry) -> String {
    let call = parse_call(text);
    let Some((action, params)) = registry.params_of(&call.name) else { return text.to_string() };
    let (mut values, problems) = bind(action, &call.arguments, params);
    if !problems.is_empty() {
        return text.to_string();
    }
    let before = values.clone();
    for (param, value) in params.iter().zip(&mut values) {
        if let Some(value) = value {
            if param.is_action {
                *value = rename_in_action(value, old, new, registry);
            } else if param.name == "blocklistName" && value == old {
                *value = new.to_string();
            }
        }
    }
    if values == before { text.to_string() } else { write_call(action, params, &values) }
}

/// The changes of the hotkeys that use a list which gets another name. None as the new name: the list goes away. An action text keeps the old name then, because a list that does not exist has no windows.
fn hotkey_changes(old: &str, new: Option<&str>, now: &Now) -> Vec<Change> {
    let mut changes = Vec::new();
    for (hotkey, action) in now.ini.section(HOTKEYS) {
        if let Some(new) = new {
            let renamed = rename_in_action(action, old, new, now.registry);
            if renamed != *action {
                changes.push(Change::new(HOTKEYS, hotkey, Some(&renamed)));
            }
        }
        if let Ok(Some(mut exclusions)) = hotkey_exclusions::read(now.ini.get(EXCLUSIONS, hotkey).unwrap_or_default()) {
            if exclusions.lists.iter().any(|name| name == old) {
                exclusions.lists = exclusions.lists.into_iter().filter_map(|name| if name == old { new.map(str::to_string) } else { Some(name) }).collect();
                let text = hotkey_exclusions::write(&exclusions);
                changes.push(Change::new(EXCLUSIONS, hotkey, Some(text.as_str()).filter(|text| !text.is_empty())));
            }
        }
    }
    changes
}

fn saved(changes: Vec<Change>, now: &Now) -> Outcome {
    let mut fresh = now.ini.clone();
    for change in &changes {
        match &change.value {
            Some(value) => fresh.set(&change.section, &change.key, value),
            None => fresh.remove(&change.section, &change.key),
        }
    }
    Outcome { reply: success(vec![("windowLists", lists_json(&fresh)), ("hotkeys", hotkeys_json(&fresh))]), changes, needs_state: false }
}

/// Adds a list (`old` is empty), or saves another name and other windows. A new name goes to every hotkey that uses the list, in the same save.
pub fn save(old: &str, name: &str, windows: &str, now: &Now) -> Result<Outcome, String> {
    let (old, name) = (old.trim(), name.trim());
    let lists = now.ini.section(LISTS);
    if is_built_in(old) {
        return Err("This list is built in and cannot change.".to_string());
    }
    if !old.is_empty() {
        if !lists.iter().any(|(known, _)| known == old) {
            return Err(format!("This list does not exist any more: {old}"));
        }
        if let Some(used_by) = used_by(old).filter(|_| name != old) {
            return Err(format!("This list keeps its name. {used_by}"));
        }
    }
    let others: Vec<&str> = lists.iter().map(|(known, _)| known.as_str()).filter(|known| *known != old).collect();
    if let Some(problem) = name_problem(name, &others, now.can_keep) {
        return Err(problem);
    }
    let text = list_text(windows, name, now.can_keep)?;
    let mut changes = Vec::new();
    if !old.is_empty() && old != name {
        changes.push(Change::new(LISTS, old, None));
        changes.extend(hotkey_changes(old, Some(name), now));
    }
    changes.push(Change::new(LISTS, name, Some(&text)));
    Ok(saved(changes, now))
}

/// Deletes a list, also from the windows where a hotkey is off.
pub fn delete(name: &str, now: &Now) -> Result<Outcome, String> {
    let name = name.trim();
    if is_built_in(name) {
        return Err("This list is built in and cannot be deleted.".to_string());
    }
    if !now.ini.section(LISTS).iter().any(|(known, _)| known == name) {
        return Err(format!("This list does not exist any more: {name}"));
    }
    if let Some(used_by) = used_by(name) {
        return Err(format!("This list cannot be deleted. {used_by}"));
    }
    let mut changes = vec![Change::new(LISTS, name, None)];
    changes.extend(hotkey_changes(name, None, now));
    Ok(saved(changes, now))
}

/// One entry for each open program, for the button "Add open window". `windows` are the program and the title of each window, the front one first.
/// Apps of the Microsoft Store share one host program, so their entry is the title.
pub fn programs(windows: &[(String, String)]) -> Json {
    let mut seen: Vec<String> = Vec::new();
    let mut found = Vec::new();
    for (program, title) in windows.iter().filter(|(program, title)| !program.is_empty() && !title.is_empty()) {
        let is_store_app = program.eq_ignore_ascii_case("ApplicationFrameHost.exe");
        let pattern = if is_store_app { format!("title:{title}") } else { format!("exe:{program}") };
        if !seen.contains(&pattern.to_lowercase()) {
            seen.push(pattern.to_lowercase());
            found.push(object([("program", if is_store_app { title } else { program }.as_str().into()), ("title", title.as_str().into()), ("pattern", pattern.into())]));
        }
    }
    found.into()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::action_text::Param;
    use crate::actions::{Action, Module};
    use crate::descriptions::{Descriptions, Layouts};

    struct Known;

    impl Module for Known {
        fn id(&self) -> &'static str {
            "Known"
        }

        fn actions(&self) -> Vec<Action> {
            let action = |name, params| Action { name, description: "", params, handler: Box::new(|_| Ok(true)) };
            vec![action("Minimize", Vec::new()), action("SkipIfBlocklisted", vec![Param::required("blocklistName"), Param::required("actionString").action(), Param::optional("fallbackAction", "").action()])]
        }
    }

    const INI: &str = "[BLOCKLISTS]\nGlobal=class:Shell\nMusic=exe:reaper.exe, title:Song\n[HOTKEYS]\nF1=SkipIfBlocklisted(Music, SkipIfBlocklisted(Music, Minimize()))\nF2=Minimize()\n[HOTKEY_EXCLUSIONS]\nF2={\"check\":\"cursor\",\"lists\":[\"Music\"],\"windows\":[]}\n";

    fn with_now<Answer>(work: impl FnOnce(&Now) -> Answer) -> Answer {
        let mut registry = ActionRegistry::default();
        registry.add_module(&Known).unwrap();
        let descriptions = Descriptions::read(&Layouts::default()).unwrap();
        work(&Now { ini: &Ini::parse(INI), registry: &registry, descriptions: &descriptions, is_running: &|_| true, can_keep: &|text| !text.contains('☃'), are_rules_paused: false })
    }

    #[test]
    fn a_new_name_goes_to_the_hotkeys_that_use_the_list() {
        let outcome = with_now(|now| save("Music", "Sound", "[\"exe:reaper.exe\",\"Notepad\"]", now)).unwrap();
        assert_eq!(outcome.changes, [
            Change::new(LISTS, "Music", None),
            Change::new(HOTKEYS, "F1", Some("SkipIfBlocklisted(blocklistName=Sound, actionString=SkipIfBlocklisted(blocklistName=Sound, actionString=Minimize()))")),
            Change::new(EXCLUSIONS, "F2", Some("{\"check\":\"cursor\",\"lists\":[\"Sound\"],\"windows\":[]}")),
            Change::new(LISTS, "Sound", Some("exe:reaper.exe, class:Notepad")),
        ]);
        let names: Vec<String> = outcome.reply.get("windowLists").and_then(Json::list).unwrap().iter().map(|list| list.text_of("name").to_string()).collect();
        assert_eq!(names, ["Global", "Sound", "AltTab", "Desktop", "StartMenu", "Taskbar", "Tray"]);
        assert!(outcome.reply.get("hotkeys").unwrap().write().contains("\"lists\":[\"Sound\"]"));
        assert_eq!(with_now(|now| save("Music", "Music", "[]", now)).unwrap().changes, [Change::new(LISTS, "Music", Some(""))]);
    }

    #[test]
    fn a_deleted_list_leaves_the_exclusions_and_stays_in_the_actions() {
        assert_eq!(with_now(|now| delete("Music", now)).unwrap().changes, [Change::new(LISTS, "Music", None), Change::new(EXCLUSIONS, "F2", None)]);
        assert_eq!(with_now(|now| delete("Global", now)).unwrap_err(), "This list cannot be deleted. Used by all window actions: they change nothing in these windows.");
        assert_eq!(with_now(|now| delete("Taskbar", now)).unwrap_err(), "This list is built in and cannot be deleted.");
        assert_eq!(with_now(|now| delete("Gone", now)).unwrap_err(), "This list does not exist any more: Gone");
    }

    #[test]
    fn a_wrong_name_or_window_is_refused() {
        let problem = |old: &str, name: &str, windows: &str| with_now(|now| save(old, name, windows, now)).unwrap_err();
        assert_eq!(problem("Global", "Other", "[]"), "This list keeps its name. Used by all window actions: they change nothing in these windows.");
        assert_eq!(problem("Tray", "Tray", "[]"), "This list is built in and cannot change.");
        assert_eq!(problem("", "", "[]"), "Type a name for the list.");
        assert_eq!(problem("", "a=b", "[]"), "A list name can have letters, digits, spaces, dots, - and _, up to 60 characters.");
        assert_eq!(problem("", "count", "[]"), "This name is reserved. Choose another name.");
        assert_eq!(problem("", "music", "[]"), "There is already a list with the name Music.");
        assert_eq!(problem("", "desktop", "[]"), "A built-in list has this name. Choose another name.");
        assert_eq!(problem("", "autoclose", "[]"), "Write this name as AutoClose.");
        assert_eq!(problem("", "New", "7"), "The windows of the list could not be read.");
        assert_eq!(problem("", "New", "[1]"), "A window list can hold only texts.");
        assert_eq!(problem("", "New", "[\"title:a, b\"]"), "A window list cannot have a comma in its text: title:a, b");
        assert!(problem("", "New", "[\"title~:(\"]").starts_with("The expression ( has an error"));
        assert!(problem("", "AutoClose", "[\"exe:tool.exe\"]").starts_with("A rule that closes windows needs a program"));
        assert!(problem("", "New", "[\"title:☃\"]").starts_with("The config file cannot keep all letters of these windows."));
    }

    #[test]
    fn open_windows_give_one_entry_for_each_program() {
        let windows = [("code.exe", "One"), ("Code.exe", "Two"), ("ApplicationFrameHost.exe", "Mail"), ("ApplicationFrameHost.exe", "Photos"), ("quiet.exe", "")].map(|(program, title)| (program.to_string(), title.to_string()));
        let found = programs(&windows);
        assert_eq!(found.list().unwrap().iter().map(|entry| entry.text_of("pattern")).collect::<Vec<_>>(), ["exe:code.exe", "title:Mail", "title:Photos"]);
        assert_eq!(found.list().unwrap()[1].text_of("program"), "Mail");
    }
}
