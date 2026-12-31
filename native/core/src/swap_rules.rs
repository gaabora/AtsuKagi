//! The rules of the Swap Buttons Handler: they change what a key or a mouse button sends, in every program or only in some. It follows `plugins/SwapButtonsHandler/SwapRules.ahk`.
//! This file reads and checks the rules. `InputEngine` uses them before it looks for a hotkey, so hotkeys follow the changed keys.

use crate::actions::{Action, Module};
use crate::config::Ini;
use crate::hotkey::Hotkey;
use crate::json::Json;
use crate::keys::Key;
use crate::notice::Notices;
use crate::runtime::{lock, SharedEngine};
use crate::settings_page::{failure, Change, Now, Outcome};
use std::rc::Rc;

const MAX_RULES: usize = 32;

/// `swap` trades two keys, a remap changes only `from`. Without `apps` the rule works in every program.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Rule {
    pub from: String,
    pub to: String,
    pub is_swap: bool,
    /// Program file names in lower case, such as `chrome.exe`.
    pub apps: Vec<String>,
    pub is_enabled: bool,
}

/// One changed key: the key that the user presses, and the key that programs and hotkeys see.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Mapping {
    pub physical: Key,
    pub logical: Key,
    pub apps: Vec<String>,
}

/// The change of a key by the rule with this place.
#[derive(Clone, Copy, PartialEq, Eq)]
struct Edge {
    rule: usize,
    physical: Key,
    logical: Key,
}

/// The rules of the config file: a JSON list in `[SwapButtonsHandler] Rules`.
pub fn read(text: &str) -> Result<Vec<Rule>, String> {
    if text.trim().is_empty() {
        return Ok(Vec::new());
    }
    let parsed = Json::parse(text).map_err(|problem| format!("the key rules are not valid JSON: {problem}"))?;
    Ok(rules_of(parsed.list().unwrap_or_default()))
}

fn rules_of(list: &[Json]) -> Vec<Rule> {
    list.iter().map(|rule| Rule {
        from: rule.text_of("from").trim().to_string(),
        to: rule.text_of("to").trim().to_string(),
        is_swap: !rule.text_of("mode").trim().eq_ignore_ascii_case("remap"),
        apps: rule.get("apps").and_then(Json::list).unwrap_or_default().iter().filter_map(Json::text).map(|app| app.trim().to_lowercase()).filter(|app| !app.is_empty()).collect(),
        is_enabled: rule.get("enabled").is_none_or(|value| value.bool().unwrap_or_else(|| value.number().map_or_else(|| value.text().is_some_and(crate::options::is_on_text), |number| number != 0.0))),
    }).collect()
}

fn is_program_name(app: &str) -> bool {
    app.len() > 4 && app.ends_with(".exe") && !app.contains(['\\', '/', ':', '*', '?', '"', '<', '>', '|'])
}

fn overlaps(first: &[String], second: &[String]) -> bool {
    first.is_empty() || second.is_empty() || first.iter().any(|app| second.contains(app))
}

/// Checks the rules. Returns the changes of the good ones that are on, and for each rule why it is refused. One bad rule does not turn the good ones off.
pub fn check(rules: &[Rule], suspend_hotkey: &str) -> (Vec<Mapping>, Vec<Vec<String>>) {
    let suspend = Hotkey::parse(suspend_hotkey).ok();
    let is_suspend_key = |key: Key| suspend.as_ref().is_some_and(|hotkey| hotkey.key == key || hotkey.prefix == Some(key));
    let left = Key::from_name("LButton");
    let right = Key::from_name("RButton");
    let mut errors: Vec<Vec<String>> = rules.iter().enumerate().map(|(place, rule)| {
        let mut errors = Vec::new();
        if place == MAX_RULES {
            errors.push(format!("Keep at most {MAX_RULES} rules."));
        }
        let (from, to) = (Key::from_name(&rule.from), Key::from_name(&rule.to));
        for (key, text, empty) in [(from, &rule.from, "Choose the key or button to change."), (to, &rule.to, "Choose what the key sends.")] {
            if text.is_empty() {
                errors.push(empty.to_string());
            } else if key.is_none() {
                errors.push(format!("\"{text}\" is not a key name."));
            }
        }
        errors.extend(rule.apps.iter().filter(|app| !is_program_name(app)).map(|app| format!("Write a program file name such as chrome.exe, not \"{app}\".")));
        let (Some(from), Some(to)) = (from, to) else { return errors };
        if from == to {
            errors.push("A key cannot be changed to itself.".to_string());
            return errors;
        }
        if from.modifier_kind().is_some() || to.modifier_kind().is_some() {
            errors.push("Ctrl, Shift, Alt and Win cannot be changed here: every shortcut uses them.".to_string());
        }
        // The left button is never lost: it may only trade places with the right button.
        let has_left = Some(from) == left || Some(to) == left;
        if (Some(from) == left || (rule.is_swap && has_left)) && !(rule.is_swap && (Some(from) == right || Some(to) == right)) {
            errors.push("The left button can only be swapped with the right button, so a left click always stays.".to_string());
        }
        if has_left && rule.is_swap && suspend.is_none() {
            errors.push("Set the Suspend App hotkey on the General page first. It turns all rules off if the swapped buttons get in the way.".to_string());
        }
        for key in [Some(from), rule.is_swap.then_some(to)].into_iter().flatten().filter(|key| is_suspend_key(*key)) {
            errors.push(format!("{} is part of the Suspend App hotkey ({suspend_hotkey}). Keep it unchanged, so you can always turn all rules off.", key.name()));
        }
        errors
    }).collect();

    // Conflicts and loops count only between rules without errors of their own.
    let mut edges = Vec::new();
    for (place, rule) in rules.iter().enumerate().filter(|(place, rule)| rule.is_enabled && errors[*place].is_empty()) {
        if let (Some(from), Some(to)) = (Key::from_name(&rule.from), Key::from_name(&rule.to)) {
            edges.push(Edge { rule: place, physical: from, logical: to });
            if rule.is_swap {
                edges.push(Edge { rule: place, physical: to, logical: from });
            }
        }
    }
    let meet = |first: &Edge, second: &Edge| overlaps(&rules[first.rule].apps, &rules[second.rule].apps);
    for (place, first) in edges.iter().enumerate() {
        for second in edges[place + 1..].iter().filter(|second| second.rule != first.rule && second.physical == first.physical && meet(first, second)) {
            errors[second.rule].push(format!("{} is already changed by rule {}.", first.physical.name(), first.rule + 1));
        }
    }
    let mut in_loop = vec![false; rules.len()];
    for start in &edges {
        walk(&edges, &meet, &mut vec![*start], &mut |circle| {
            let path = circle.iter().fold(circle[0].physical.name(), |path, edge| format!("{path} -> {}", edge.logical.name()));
            for edge in circle {
                if !std::mem::replace(&mut in_loop[edge.rule], true) {
                    errors[edge.rule].push(format!("These rules make a loop: {path}. Use one swap rule to trade two keys."));
                }
            }
        });
    }
    let mappings = edges.iter().filter(|edge| errors[edge.rule].is_empty()).map(|edge| Mapping { physical: edge.physical, logical: edge.logical, apps: rules[edge.rule].apps.clone() }).collect();
    (mappings, errors)
}

/// Follows the changes from the first one of `path` and reports each circle, such as A -> B, B -> C, C -> A. The two changes of one swap rule are not a circle.
fn walk(edges: &[Edge], meet: &dyn Fn(&Edge, &Edge) -> bool, path: &mut Vec<Edge>, report: &mut dyn FnMut(&[Edge])) {
    let last = path[path.len() - 1];
    for next in edges.iter().filter(|next| next.physical == last.logical && meet(next, &last)) {
        let is_circle = next.logical == path[0].physical;
        if is_circle && path.len() == 1 && next.rule == last.rule {
            continue;
        }
        if !is_circle && path.iter().any(|edge| edge.physical == next.physical) {
            continue;
        }
        path.push(*next);
        if is_circle {
            report(path);
        } else {
            walk(edges, meet, path, report);
        }
        path.pop();
    }
}

/// What the user should know about hotkeys that use a changed key, for each rule.
fn warnings(rules: &[Rule], checked: &(Vec<Mapping>, Vec<Vec<String>>), hotkeys: &[(String, String)]) -> Vec<Vec<String>> {
    let (mappings, errors) = checked;
    let hotkeys: Vec<(&str, &str, Hotkey)> = hotkeys.iter().filter_map(|(text, action)| Some((text.as_str(), action.trim(), Hotkey::parse(text).ok()?))).collect();
    rules.iter().zip(errors).map(|(rule, errors)| {
        let (Some(from), Some(to), true) = (Key::from_name(&rule.from), Key::from_name(&rule.to), rule.is_enabled && errors.is_empty()) else { return Vec::new() };
        let mut found = Vec::new();
        for (text, action, hotkey) in &hotkeys {
            let is_changed = |key: Key| key == from || key == to;
            if let Some(prefix) = hotkey.prefix {
                if is_changed(prefix) || is_changed(hotkey.key) {
                    found.push(format!("The hotkey {text} uses a changed key. Combinations with & stay on the physical keys."));
                }
                continue;
            }
            let name = hotkey.key.name();
            if is_changed(hotkey.key) && action.split('(').next().unwrap_or_default().trim().eq_ignore_ascii_case("RemapKeyTo") {
                found.push(format!("The hotkey {text} already changes this key with {action}. It moves with the rule to the key that now sends {name}."));
            }
            let is_sent = || mappings.iter().any(|mapping| mapping.logical == from && overlaps(&mapping.apps, &rule.apps));
            if !rule.is_swap && hotkey.key == from && !is_sent() {
                found.push(format!("The hotkey {text} ({action}) stops working{}: no key sends {name} while this rule is on.", if rule.apps.is_empty() { "" } else { " in these programs" }));
            }
        }
        let left = Key::from_name("LButton");
        if rule.is_swap && (Some(from) == left || Some(to) == left) {
            found.push("Programs and Windows still see a physical button in some places, for example while you drag in Win Drag. Suspend App turns all rules off.".to_string());
        }
        found
    }).collect()
}

fn rule_fields(rule: &Rule) -> Vec<(String, Json)> {
    let texts = |list: &[String]| Json::List(list.iter().map(|text| text.as_str().into()).collect());
    [("from", rule.from.as_str().into()), ("to", rule.to.as_str().into()), ("mode", if rule.is_swap { "swap" } else { "remap" }.into()), ("apps", texts(&rule.apps)), ("enabled", rule.is_enabled.into())].map(|(name, value): (&str, Json)| (name.to_string(), value)).to_vec()
}

const NOT_LOADED: &str = "Swap Buttons Handler plugin is not loaded";

/// The rules with their errors and warnings for the settings page. The second value is true when no rule has an error.
fn page_state(rules: &[Rule], now: &Now) -> (Json, bool) {
    let suspend = now.ini.get("GENERAL", "SuspendAppHotkey").unwrap_or_default().trim();
    let checked = check(rules, suspend);
    let warnings = warnings(rules, &checked, now.ini.section("HOTKEYS"));
    let is_good = checked.1.iter().all(Vec::is_empty);
    let texts = |list: Vec<String>| Json::List(list.into_iter().map(Json::from).collect());
    let rows = rules.iter().zip(checked.1.into_iter().zip(warnings)).map(|(rule, (errors, warnings))| {
        let mut fields = rule_fields(rule);
        fields.extend([("errors".to_string(), texts(errors)), ("warnings".to_string(), texts(warnings))]);
        Json::Object(fields)
    }).collect::<Vec<_>>();
    let mut state = vec![("ok", is_good.into()), ("rules", rows.into()), ("paused", now.are_rules_paused.into()), ("suspendHotkey", suspend.into())];
    if !is_good {
        state.push(("error", "Nothing was saved. Fix the rules marked in red.".into()));
    }
    (Json::Object(state.into_iter().map(|(name, value): (&str, Json)| (name.to_string(), value)).collect()), is_good)
}

/// The saved rules for the settings page. A saved rule with an error is shown with it, so the answer is good also then.
pub fn saved_rules(now: &Now) -> Json {
    if !(now.is_running)("SwapButtonsHandler") {
        return failure(NOT_LOADED);
    }
    // Text that is no JSON shows as no rules, as in the AutoHotkey version. The log says why at the start.
    let (mut state, _) = page_state(&read(now.ini.get("SwapButtonsHandler", "Rules").unwrap_or_default()).unwrap_or_default(), now);
    if let Json::Object(fields) = &mut state {
        fields.retain(|(name, _)| name != "error" && name != "ok");
        fields.insert(0, ("ok".to_string(), true.into()));
    }
    state
}

/// Saves the rules of the settings page, only when every rule is good.
pub fn save(payload: &str, now: &Now) -> Result<Outcome, String> {
    if !(now.is_running)("SwapButtonsHandler") {
        return Err(NOT_LOADED.to_string());
    }
    let parsed = Json::parse(payload).map_err(|_| "The rules are not valid JSON.")?;
    let rules = rules_of(parsed.get("rules").and_then(Json::list).ok_or("The rules are missing.")?);
    let (reply, is_good) = page_state(&rules, now);
    let text = Json::List(rules.iter().map(|rule| Json::Object(rule_fields(rule))).collect()).write_ascii();
    Ok(Outcome { reply, changes: if is_good { vec![Change::new("SwapButtonsHandler", "Rules", Some(&text))] } else { Vec::new() }, needs_state: false })
}

/// Reads the rules of the config and gives the good ones to the engine. Returns one line for each problem.
pub fn load(engine: &SharedEngine, ini: &Ini) -> Vec<String> {
    let rules = match read(ini.get("SwapButtonsHandler", "Rules").unwrap_or_default()) {
        Ok(rules) => rules,
        Err(problem) => {
            lock(engine).set_mappings(Vec::new());
            return vec![problem];
        }
    };
    let (mappings, errors) = check(&rules, ini.get("GENERAL", "SuspendAppHotkey").unwrap_or_default());
    lock(engine).set_mappings(mappings);
    errors.iter().enumerate().flat_map(|(place, errors)| errors.iter().map(move |error| format!("key rule {} is off: {error}", place + 1))).collect()
}

pub struct SwapModule {
    pub engine: SharedEngine,
    pub notices: Rc<dyn Notices>,
}

impl Module for SwapModule {
    fn id(&self) -> &'static str {
        "SwapButtonsHandler"
    }

    fn actions(&self) -> Vec<Action> {
        let (engine, notices) = (self.engine.clone(), self.notices.clone());
        vec![Action {
            name: "ToggleSwapRules",
            description: "Turn all rules that change keys off, or on again",
            params: vec![],
            handler: Box::new(move |invocation| {
                let is_paused = lock(&engine).toggle_mappings();
                invocation.registry.note_state(!is_paused);
                notices.info(if is_paused { "Key rules are off" } else { "Key rules are on" });
                Ok(true)
            }),
        }]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule(from: &str, to: &str, is_swap: bool, apps: &[&str]) -> Rule {
        Rule { from: from.to_string(), to: to.to_string(), is_swap, apps: apps.iter().map(|app| app.to_string()).collect(), is_enabled: true }
    }

    fn errors(rules: &[Rule]) -> Vec<String> {
        check(rules, "^#!Esc").1.into_iter().map(|errors| errors.join(" ")).collect()
    }

    #[test]
    fn the_rules_come_from_json() {
        let rules = read(r#"[{"from":"XButton1","to":"XButton2","mode":"swap","apps":["Chrome.exe"," "],"enabled":1},{"from":"a","to":"b","mode":"remap","enabled":"false"}]"#).unwrap();
        assert_eq!(rules, [rule("XButton1", "XButton2", true, &["chrome.exe"]), Rule { is_enabled: false, ..rule("a", "b", false, &[]) }]);
        assert!(read("").unwrap().is_empty() && read("[{").is_err());
    }

    #[test]
    fn a_bad_rule_says_why() {
        let found = errors(&[rule("XButton1", "XButton1", true, &[]), rule("LCtrl", "CapsLock", true, &[]), rule("", "F13", true, &[]), rule("F14", "NoSuchKey", true, &[]), rule("F15", "F16", false, &["c:\\apps\\chrome.exe"])]);
        for (text, needle) in found.iter().zip(["itself", "Ctrl, Shift, Alt and Win", "Choose the key", "not a key name", "program file name"]) {
            assert!(text.contains(needle), "{text}");
        }
        assert!(check(&[rule("LCtrl", "CapsLock", true, &[])], "").0.is_empty());
    }

    #[test]
    fn the_left_button_and_the_suspend_hotkey_are_never_lost() {
        let found = errors(&[rule("LButton", "XButton1", false, &[]), rule("XButton2", "LButton", true, &[]), rule("LButton", "RButton", true, &[]), rule("XButton1", "LButton", false, &[])]);
        assert!(found[0].contains("left button") && found[1].contains("left button") && found[2].is_empty() && found[3].is_empty(), "{found:?}");
        assert!(check(&[rule("LButton", "RButton", true, &[])], "").1[0][0].contains("Suspend App"));
        let found = errors(&[rule("Esc", "F13", true, &[]), rule("F13", "Esc", false, &[])]);
        assert!(found[0].contains("Suspend App") && found[1].is_empty());
    }

    #[test]
    fn conflicts_and_loops_are_refused() {
        let found = errors(&[rule("XButton1", "XButton2", true, &[]), rule("XButton1", "F13", false, &[])]);
        assert!(found[0].is_empty() && found[1].contains("already changed by rule 1"), "{found:?}");
        assert_eq!(errors(&[rule("XButton1", "XButton2", true, &["chrome.exe"]), rule("XButton1", "F13", false, &["code.exe"])]), ["", ""]);
        assert!(errors(&[rule("XButton1", "XButton2", true, &["chrome.exe"]), rule("XButton1", "F13", false, &[])])[1].contains("already changed"));
        let circle = errors(&[rule("F13", "F14", false, &[]), rule("F14", "F15", false, &[]), rule("F15", "F13", false, &[])]);
        assert!(circle.iter().all(|text| text.contains("loop: F13 -> F14 -> F15 -> F13")), "{circle:?}");
        assert!(errors(&[rule("F13", "F14", false, &[]), rule("F14", "F13", false, &[])])[0].contains("Use one swap rule"));
        assert_eq!(errors(&[rule("F13", "F14", false, &[]), rule("F14", "F15", false, &[])]), ["", ""], "a chain is no loop");
        let (mappings, _) = check(&[rule("XButton1", "XButton2", true, &[]), Rule { is_enabled: false, ..rule("XButton1", "F13", false, &[]) }], "");
        assert_eq!(mappings.len(), 2, "a rule that is off does not conflict");
    }
}