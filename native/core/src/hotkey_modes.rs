//! Hotkey modes (leader key menus): the section `[HOTKEY_MODES]` of the config file and the run of one mode.
//! It follows `plugins/HotkeyModes.ahk` and `plugins/HotkeyModes/ModeTable.ahk`. The plan is `HOTKEY_MODES_PLAN.md` at the root.
//!
//! ```ini
//! [HOTKEY_MODES]
//! Windows.E=ToggleWindowMaximized
//! Windows.+M=MinimizeWindow
//! Windows.W=EnterHotkeyMode(Windows.SendTo)
//! Windows.SendTo.1=MoveWindowToWorkspace(1)
//! Windows.@title=Windows
//! Windows.@view=list
//! Windows.@timeout=0
//! ```
//!
//! - The text before the last dot is the mode, the text after it is the key, with modifiers if wanted (`+M` is Shift+M). A key with a dot is written `vkBE`.
//! - `EnterHotkeyMode(name)` inside a mode opens the next level. Backspace goes one level up. Escape and any other key leave the mode.
//! - Options start with `@`: `@title`, `@view` (`keyboard` or `list`), `@timeout` (milliseconds, 0 = none), `@other` (`leave`: another key ends the mode and is swallowed; `pass`: it goes to the program), `@show` (`always`, `never`, or a delay in milliseconds). A next level takes the options of its top mode when it has none of its own; the title is its own.

use crate::action_text::{bind, parse_call, Param};
use crate::actions::{Action, Module};
use std::rc::Rc;
use crate::hotkey::{Hotkey, Side};
use crate::json::{object, Json};
use crate::keys::{Key, ModifierKind};
use std::collections::BTreeSet;

pub const SECTION: &str = "HOTKEY_MODES";
pub const ENTER_ACTION: &str = "EnterHotkeyMode";
/// A mode that gets no key for this long ends, also with `@timeout=0`, so the keyboard is never left in a mode.
pub const WATCHDOG_MS: u64 = 60_000;
/// The longest `@timeout`: ten minutes.
const LONGEST_TIMEOUT_MS: u64 = 600_000;

/// The modifiers of a mode key, without sides. Bits: 1 Ctrl, 2 Alt, 4 Shift, 8 Win.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ModSet(pub u8);

const SIGNS: [(u8, char, ModifierKind); 4] = [(1, '^', ModifierKind::Ctrl), (2, '!', ModifierKind::Alt), (4, '+', ModifierKind::Shift), (8, '#', ModifierKind::Win)];

impl ModSet {
    pub fn of_kind(kind: ModifierKind) -> ModSet {
        ModSet(SIGNS.iter().find(|(_, _, known)| *known == kind).map_or(0, |(bit, _, _)| *bit))
    }

    pub fn with(self, other: ModSet) -> ModSet {
        ModSet(self.0 | other.0)
    }

    pub fn is_empty(self) -> bool {
        self.0 == 0
    }

    /// The signs of the hotkey text, always in the order `^!+#`.
    pub fn text(self) -> String {
        SIGNS.iter().filter(|(bit, _, _)| self.0 & bit != 0).map(|(_, sign, _)| *sign).collect()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum View {
    Keyboard,
    List,
}

impl View {
    pub fn name(self) -> &'static str {
        match self {
            View::Keyboard => "keyboard",
            View::List => "list",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ModeKey {
    pub key: Key,
    pub modifiers: ModSet,
    pub action: String,
    /// The level that this key opens, for `EnterHotkeyMode(name)`.
    pub next: Option<String>,
}

impl ModeKey {
    /// The key as the config file writes it: `+M`, `E`, `vkBE` for a dot.
    pub fn text(&self) -> String {
        format!("{}{}", self.modifiers.text(), key_text(self.key))
    }
}

/// When the menu shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Show {
    Always,
    /// After this many milliseconds without a key, for users who know the keys.
    After(u64),
    Never,
}

impl Show {
    pub fn text(self) -> String {
        match self {
            Show::Always => "always".to_string(),
            Show::After(delay) => delay.to_string(),
            Show::Never => "never".to_string(),
        }
    }
}

/// The options of a level as the file has them. None: the level takes the option of its top mode, else the default.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Options {
    pub view: Option<View>,
    pub timeout: Option<u64>,
    /// `@other=pass`: another key ends the mode and goes to the program.
    pub pass_other: Option<bool>,
    pub show: Option<Show>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Level {
    pub name: String,
    pub title: String,
    pub view: View,
    pub timeout_ms: u64,
    pub pass_other: bool,
    pub show: Show,
    pub keys: Vec<ModeKey>,
    /// The title and the options as the file has them, so a save writes back only what the user set.
    has_title: bool,
    set: Options,
}

impl Level {
    fn new(name: &str) -> Level {
        let title = name.rsplit('.').next().unwrap_or(name).to_string();
        Level { name: name.to_string(), title, view: View::Keyboard, timeout_ms: 0, pass_other: false, show: Show::Always, keys: Vec::new(), has_title: false, set: Options::default() }
    }

    /// The key of a press, or None.
    pub fn find(&self, key: Key, modifiers: ModSet) -> Option<&ModeKey> {
        self.keys.iter().find(|known| known.key == key && known.modifiers == modifiers)
    }
}

/// The modes of the config file, read and checked.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ModeTable {
    levels: Vec<Level>,
}

/// The name of a key for the config file. A dot, an equals sign and a semicolon have another meaning there.
pub(crate) fn key_text(key: Key) -> String {
    match key.name().as_str() {
        "." => "vkBE".to_string(),
        "=" => "vkBB".to_string(),
        ";" => "vkBA".to_string(),
        "[" => "vkDB".to_string(),
        name => name.to_string(),
    }
}

fn is_level_name(name: &str) -> bool {
    !name.is_empty() && name.split('.').all(|part| !part.trim().is_empty() && part.chars().all(|character| character.is_alphanumeric() || matches!(character, '_' | '-' | ' ')))
}

/// The key of a mode: one keyboard key, with modifiers but without sides. Escape and Backspace belong to the mode itself.
pub fn parse_key(text: &str) -> Result<(Key, ModSet), String> {
    let text = text.trim();
    if text.chars().count() > 1 && text.contains(['<', '>', '*', '~', '$']) || text.contains(" & ") || text.to_ascii_lowercase().ends_with(" up") {
        return Err(format!("the key \"{text}\" of a mode can have ^, !, + and # only"));
    }
    let hotkey = Hotkey::parse(text)?;
    if hotkey.key.is_gamepad() {
        return Err("a mode has no buttons of a gamepad".to_string());
    }
    let key = hotkey.key;
    if key.is_mouse() {
        return Err(format!("\"{text}\": a mode key is a keyboard key. A click leaves the mode"));
    }
    if key.modifier_kind().is_some() {
        return Err(format!("\"{text}\": a modifier key alone is not a mode key"));
    }
    if matches!(key.name().as_str(), "Esc" | "Backspace") {
        return Err(format!("\"{text}\": Escape leaves the mode and Backspace goes one level up, so they cannot have an action"));
    }
    let mut modifiers = ModSet::default();
    for (_, _, kind) in SIGNS {
        if hotkey.modifiers.of(kind) != Side::None {
            modifiers = modifiers.with(ModSet::of_kind(kind));
        }
    }
    Ok((key, modifiers))
}

/// The level that an action text opens: `EnterHotkeyMode(Windows.SendTo)` gives `Windows.SendTo`.
pub fn target_of(action: &str) -> Option<String> {
    let call = parse_call(action);
    if !call.name.eq_ignore_ascii_case(ENTER_ACTION) {
        return None;
    }
    let (values, _) = bind(ENTER_ACTION, &call.arguments, &[Param::required("mode")]);
    Some(values.into_iter().next().flatten().unwrap_or_default().trim().to_string())
}

impl ModeTable {
    /// Reads the lines of `[HOTKEY_MODES]`. `problems_of` checks an action text that is not `EnterHotkeyMode`. Each problem is a sentence; its line is not used, the others work.
    pub fn parse(entries: &[(String, String)], problems_of: &dyn Fn(&str) -> Vec<String>) -> (ModeTable, Vec<String>) {
        let mut table = ModeTable::default();
        let mut problems = Vec::new();
        for (name, value) in entries {
            let (name, value) = (name.trim(), value.trim());
            if let Some((level, option)) = name.split_once(".@") {
                if !is_level_name(level) {
                    problems.push(format!("{name}: \"{level}\" is not a mode name. Use letters, digits, _ and - with a dot between levels"));
                    continue;
                }
                if let Err(problem) = table.level_mut(level).set_option(option, value) {
                    problems.push(format!("{name}: {problem}"));
                }
                continue;
            }
            let Some((level, key_text)) = name.rsplit_once('.') else {
                problems.push(format!("{name}: write the mode, a dot and the key, for example Windows.E"));
                continue;
            };
            if !is_level_name(level) {
                problems.push(format!("{name}: \"{level}\" is not a mode name. Use letters, digits, _ and - with a dot between levels"));
                continue;
            }
            let (key, modifiers) = match parse_key(key_text) {
                Ok(found) => found,
                Err(problem) => {
                    problems.push(format!("{name}: {problem}"));
                    continue;
                }
            };
            let next = target_of(value);
            if next.as_deref() == Some("") {
                problems.push(format!("{name}: {ENTER_ACTION} needs the name of a mode"));
                continue;
            }
            if next.is_none() {
                let found = problems_of(value);
                if let Some(first) = found.first() {
                    problems.push(format!("{name} = {value}: {first}"));
                    continue;
                }
            }
            let entry = table.level_mut(level);
            if entry.find(key, modifiers).is_some() {
                problems.push(format!("{name}: the mode {level} has this key already"));
                continue;
            }
            entry.keys.push(ModeKey { key, modifiers, action: value.to_string(), next });
        }
        table.check_next(&mut problems);
        table.inherit();
        (table, problems)
    }

    fn level_mut(&mut self, name: &str) -> &mut Level {
        let place = self.levels.iter().position(|level| level.name.eq_ignore_ascii_case(name)).unwrap_or_else(|| {
            self.levels.push(Level::new(name));
            self.levels.len() - 1
        });
        &mut self.levels[place]
    }

    /// A next level must exist, and no mode may open itself again: such a key is not used.
    fn check_next(&mut self, problems: &mut Vec<String>) {
        let names: Vec<String> = self.levels.iter().map(|level| level.name.clone()).collect();
        for idx in 0..self.levels.len() {
            let level_name = self.levels[idx].name.clone();
            let mut kept = Vec::new();
            for key in std::mem::take(&mut self.levels[idx].keys) {
                let Some(target) = key.next.clone() else {
                    kept.push(key);
                    continue;
                };
                let found = names.iter().find(|name| name.eq_ignore_ascii_case(&target)).cloned();
                match found {
                    None => problems.push(format!("{level_name}.{}: there is no mode \"{target}\"", key.text())),
                    Some(found) if self.reaches(&found, &level_name, &kept, idx) => problems.push(format!("{level_name}.{}: the mode {found} leads back to {level_name}, so the key would open the same modes again and again", key.text())),
                    Some(found) => kept.push(ModeKey { next: Some(found), ..key }),
                }
            }
            self.levels[idx].keys = kept;
        }
    }

    /// True when the level `from` can open `goal` through next levels. `pending` are the keys of the level at `checked`, which are not back in the table yet.
    fn reaches(&self, from: &str, goal: &str, pending: &[ModeKey], checked: usize) -> bool {
        let mut seen = BTreeSet::new();
        let mut todo = vec![from.to_string()];
        while let Some(name) = todo.pop() {
            if name.eq_ignore_ascii_case(goal) {
                return true;
            }
            if !seen.insert(name.to_ascii_lowercase()) {
                continue;
            }
            let Some(place) = self.levels.iter().position(|level| level.name.eq_ignore_ascii_case(&name)) else { continue };
            let keys = if place == checked { pending } else { &self.levels[place].keys };
            todo.extend(keys.iter().filter_map(|key| key.next.clone()));
        }
        false
    }

    /// A next level takes the options of its top mode when it has none.
    fn inherit(&mut self) {
        let tops: Vec<(String, Options)> = self.levels.iter().filter(|level| !level.name.contains('.')).map(|level| (level.name.to_ascii_lowercase(), level.set)).collect();
        for level in &mut self.levels {
            let top_name = level.name.split('.').next().unwrap_or_default().to_ascii_lowercase();
            let top = tops.iter().find(|(name, _)| *name == top_name).map_or(Options::default(), |(_, options)| *options);
            level.view = level.set.view.or(top.view).unwrap_or(View::Keyboard);
            level.timeout_ms = level.set.timeout.or(top.timeout).unwrap_or(0);
            level.pass_other = level.set.pass_other.or(top.pass_other).unwrap_or(false);
            level.show = level.set.show.or(top.show).unwrap_or(Show::Always);
        }
    }

    pub fn level(&self, name: &str) -> Option<&Level> {
        self.levels.iter().find(|level| level.name.eq_ignore_ascii_case(name))
    }

    pub fn levels(&self) -> &[Level] {
        &self.levels
    }

    /// The lines of the section in the order of the levels, for a save.
    pub fn lines(&self) -> Vec<(String, String)> {
        let mut lines = Vec::new();
        for level in &self.levels {
            if level.has_title {
                lines.push((format!("{}.@title", level.name), level.title.clone()));
            }
            lines.extend(option_lines(&level.name, &level.set));
            lines.extend(level.keys.iter().map(|key| (format!("{}.{}", level.name, key.text()), key.action.clone())));
        }
        lines
    }

    /// The modes for the settings page: each level with its options as the file has them and its keys.
    pub fn page_json(&self) -> Json {
        Json::List(self.levels.iter().map(|level| {
            let keys = level.keys.iter().map(|key| object([("key", key.text().into()), ("action", key.action.as_str().into())])).collect::<Vec<_>>();
            object([
                ("name", level.name.as_str().into()),
                ("title", if level.has_title { level.title.as_str().into() } else { "".into() }),
                ("view", level.set.view.map_or("", View::name).into()),
                ("timeout", level.set.timeout.map_or(Json::Null, Json::from)),
                ("other", level.set.pass_other.map_or("", |pass| if pass { "pass" } else { "leave" }).into()),
                ("show", level.set.show.map_or(String::new(), Show::text).into()),
                ("keys", Json::List(keys)),
            ])
        }).collect())
    }
}

impl Level {
    fn set_option(&mut self, option: &str, value: &str) -> Result<(), String> {
        match option.to_ascii_lowercase().as_str() {
            "title" => {
                self.title = value.to_string();
                self.has_title = !value.is_empty();
                if value.is_empty() {
                    self.title = Level::new(&self.name).title;
                }
            }
            other => set_option(&mut self.set, other, value)?,
        }
        Ok(())
    }
}

/// One option other than the title. The same words are the values of the settings page.
fn set_option(options: &mut Options, option: &str, value: &str) -> Result<(), String> {
    let lower = value.trim().to_ascii_lowercase();
    match option {
        "view" => {
            options.view = Some(match lower.as_str() {
                "keyboard" => View::Keyboard,
                "list" => View::List,
                _ => return Err(format!("@view is keyboard or list, not \"{value}\"")),
            });
        }
        "timeout" => {
            let number = lower.parse::<u64>().map_err(|_| format!("@timeout is a whole number of milliseconds, not \"{value}\""))?;
            if number > LONGEST_TIMEOUT_MS {
                return Err(format!("@timeout is at most {LONGEST_TIMEOUT_MS} ms (10 minutes), not {number}"));
            }
            options.timeout = Some(number);
        }
        "other" => {
            options.pass_other = Some(match lower.as_str() {
                "leave" => false,
                "pass" => true,
                _ => return Err(format!("@other is leave or pass, not \"{value}\"")),
            });
        }
        "show" => {
            options.show = Some(match lower.as_str() {
                "always" => Show::Always,
                "never" => Show::Never,
                _ => match lower.parse::<u64>() {
                    Ok(delay) if delay <= 5000 => Show::After(delay),
                    _ => return Err(format!("@show is always, never or a delay of 0 to 5000 ms, not \"{value}\"")),
                },
            });
        }
        _ => return Err(format!("unknown option @{option}. Use @title, @view, @timeout, @other or @show")),
    }
    Ok(())
}

fn option_lines(name: &str, options: &Options) -> Vec<(String, String)> {
    let mut lines = Vec::new();
    if let Some(view) = options.view {
        lines.push((format!("{name}.@view"), view.name().to_string()));
    }
    if let Some(timeout) = options.timeout {
        lines.push((format!("{name}.@timeout"), timeout.to_string()));
    }
    if let Some(pass) = options.pass_other {
        lines.push((format!("{name}.@other"), if pass { "pass" } else { "leave" }.to_string()));
    }
    if let Some(show) = options.show {
        lines.push((format!("{name}.@show"), show.text()));
    }
    lines
}

/// Why a mode ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Leave {
    /// A key ran its action.
    Done,
    Escape,
    /// A key that has nothing in the mode. It does not reach the program.
    OtherKey,
    /// A key that has nothing in a mode with `@other=pass`. It reaches the program.
    PassedKey,
    /// A mouse button or the wheel. It reaches the program.
    Click,
    /// The host ended it: timeout, another window, lock, suspend, a reload.
    Ended,
}

/// What a key in a mode did.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ModeStep {
    /// Run this action with the key as its trigger. The mode has ended.
    Run { action: String, key: Key },
    /// The mode is on another level now.
    Level,
    /// A modifier went down or up: the menu shows other keys.
    Layer,
    /// The mode ended without an action.
    Left(Leave),
}

/// One mode while it is on. The input engine holds it and gives it the key presses.
#[derive(Clone, Debug)]
pub struct ModeRun {
    pub table: std::sync::Arc<ModeTable>,
    /// The levels from the top mode to the one on now.
    pub path: Vec<String>,
    /// The modifier keys that were down at the start. They do not count until they go up once.
    pub entry: BTreeSet<Key>,
}

impl ModeRun {
    pub fn start(table: std::sync::Arc<ModeTable>, name: &str, held: &[Key]) -> Result<ModeRun, String> {
        let level = table.level(name).ok_or_else(|| format!("there is no hotkey mode \"{name}\""))?;
        if level.keys.is_empty() {
            return Err(format!("the hotkey mode \"{}\" has no keys", level.name));
        }
        let path = vec![level.name.clone()];
        Ok(ModeRun { entry: held.iter().copied().filter(|key| key.is_sided_modifier()).collect(), path, table })
    }

    pub fn level(&self) -> &Level {
        self.path.last().and_then(|name| self.table.level(name)).expect("the path names only levels of the table")
    }

    /// The modifiers that count now: the held ones without those of the entry hotkey.
    pub fn counted(&self, held: &BTreeSet<Key>) -> ModSet {
        held.iter().filter(|key| key.is_sided_modifier() && !self.entry.contains(key)).filter_map(|key| key.modifier_kind()).fold(ModSet::default(), |set, kind| set.with(ModSet::of_kind(kind)))
    }

    /// A press of a key that is not a modifier and not a mouse button. The answer says what the engine does; for `Run` and `Left` the mode is over.
    pub fn on_press(&mut self, key: Key, counted: ModSet) -> ModeStep {
        let name = key.name();
        if name == "Esc" {
            return ModeStep::Left(Leave::Escape);
        }
        if name == "Backspace" && self.path.len() > 1 {
            self.path.pop();
            return ModeStep::Level;
        }
        let Some(found) = self.level().find(key, counted).cloned() else {
            return ModeStep::Left(if self.level().pass_other { Leave::PassedKey } else { Leave::OtherKey });
        };
        match found.next {
            Some(next) => {
                self.path.push(next);
                ModeStep::Level
            }
            None => ModeStep::Run { action: found.action, key },
        }
    }

    /// The state of the menu: the levels, the keys, and what is held now. `labels` gives the name and the group (the module) of an action.
    pub fn menu_json(&self, layer: ModSet, held: &[Key], labels: &dyn Fn(&str) -> (String, String)) -> Json {
        let level = self.level();
        let trail = self.path.iter().filter_map(|name| self.table.level(name)).map(|level| Json::from(level.title.as_str())).collect::<Vec<_>>();
        let mut names: Vec<(String, Json)> = Vec::new();
        let keys = level.keys.iter().map(|key| {
            let action_name = parse_call(&key.action).name;
            if key.next.is_none() && !names.iter().any(|(known, _)| known.eq_ignore_ascii_case(&action_name)) {
                let (label, group) = labels(&action_name);
                names.push((action_name.clone(), object([("label", label.into()), ("group", group.into())])));
            }
            let title = key.next.as_deref().and_then(|next| self.table.level(next)).map_or(String::new(), |next| next.title.clone());
            object([("key", key_text(key.key).into()), ("mods", key.modifiers.text().into()), ("action", key.action.as_str().into()), ("next", title.into())])
        }).collect::<Vec<_>>();
        object([
            ("type", "mode".into()),
            ("trail", Json::List(trail)),
            ("view", level.view.name().into()),
            ("layer", layer.text().into()),
            ("held", Json::List(held.iter().map(|key| Json::from(key.name())).collect())),
            ("keys", Json::List(keys)),
            ("actions", Json::Object(names)),
        ])
    }
}

/// The lines of the section as (key, value), and the problems of their actions.
pub type PageLines = (Vec<(String, String)>, Vec<String>);

/// The settings page sends the modes as JSON (`SaveHotkeyModes`). The lines for the config file, or the first problem.
pub fn lines_of_page(payload: &str, problems_of: &dyn Fn(&str) -> Vec<String>) -> Result<PageLines, String> {
    let parsed = Json::parse(payload).map_err(|_| "The modes are not valid JSON.".to_string())?;
    let modes = parsed.get("modes").and_then(Json::list).ok_or_else(|| "The modes are missing.".to_string())?;
    let mut lines = Vec::new();
    for mode in modes {
        let name = mode.text_of("name").trim().to_string();
        if !is_level_name(&name) {
            return Err(format!("\"{name}\" is not a mode name. Use letters, digits, _ and - with a dot between levels, for example Windows or Windows.SendTo."));
        }
        let title = mode.text_of("title").trim();
        if title.contains(['\r', '\n']) {
            return Err(format!("The title of {name} must be one line."));
        }
        if !title.is_empty() {
            lines.push((format!("{name}.@title"), title.to_string()));
        }
        let mut options = Options::default();
        for option in ["view", "timeout", "other", "show"] {
            let value = match mode.get(option) {
                None | Some(Json::Null) => continue,
                Some(value) => value.text().map_or_else(|| value.write(), str::to_string),
            };
            if !value.trim().is_empty() {
                set_option(&mut options, option, &value).map_err(|problem| format!("{name}: {problem}."))?;
            }
        }
        lines.extend(option_lines(&name, &options));
        for key in mode.get("keys").and_then(Json::list).unwrap_or_default() {
            let (key_name, action) = (key.text_of("key").trim(), key.text_of("action").trim());
            if action.contains(['\r', '\n']) {
                return Err(format!("The action of {name}.{key_name} must be one line."));
            }
            let (parsed_key, modifiers) = parse_key(key_name).map_err(|problem| format!("{name}: {problem}."))?;
            lines.push((format!("{name}.{}", ModeKey { key: parsed_key, modifiers, action: String::new(), next: None }.text()), action.to_string()));
        }
    }
    let (_, problems) = ModeTable::parse(&lines, problems_of);
    Ok((lines, problems))
}

/// The action EnterHotkeyMode(mode). enter starts the mode in the engine and shows the menu; it says why when it cannot.
/// Starts a mode, or says why it cannot.
pub type EnterMode = Rc<dyn Fn(&str) -> Result<(), String>>;

pub struct HotkeyModesModule {
    pub enter: EnterMode,
}

impl Module for HotkeyModesModule {
    fn id(&self) -> &'static str {
        "HotkeyModes"
    }

    fn actions(&self) -> Vec<Action> {
        let enter = self.enter.clone();
        vec![Action {
            name: ENTER_ACTION,
            description: "Show the menu of a hotkey mode. A key of the mode runs its action; Escape or another key closes it",
            params: vec![Param::required("mode")],
            handler: Box::new(move |invocation| enter(invocation.text("mode").trim()).map(|_| true)),
        }]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    fn lines(text: &str) -> Vec<(String, String)> {
        text.lines().filter_map(|line| line.split_once('=')).map(|(key, value)| (key.to_string(), value.to_string())).collect()
    }

    fn known(action: &str) -> Vec<String> {
        if action.starts_with("Missing") { vec![format!("unknown action \"{action}\"")] } else { Vec::new() }
    }

    fn key(name: &str) -> Key {
        Key::from_name(name).unwrap()
    }

    const SAMPLE: &str = "Windows.E=ToggleWindowMaximized\nWindows.+M=MinimizeWindow\nWindows.W=EnterHotkeyMode(Windows.SendTo)\nWindows.SendTo.1=MoveWindowToWorkspace(1)\nWindows.@title=Window keys\nWindows.@view=list\nWindows.@timeout=3000\nWindows.vkBE=DoNothing";

    #[test]
    fn the_section_gives_levels_keys_and_options() {
        let (table, problems) = ModeTable::parse(&lines(SAMPLE), &known);
        assert!(problems.is_empty(), "{problems:?}");
        let top = table.level("windows").unwrap();
        assert_eq!((top.title.as_str(), top.view, top.timeout_ms, top.keys.len()), ("Window keys", View::List, 3000, 4));
        assert_eq!(top.find(key("M"), ModSet(4)).unwrap().action, "MinimizeWindow");
        assert!(top.find(key("M"), ModSet::default()).is_none(), "Shift+M is not M");
        assert_eq!(top.find(key("W"), ModSet::default()).unwrap().next.as_deref(), Some("Windows.SendTo"));
        assert_eq!(top.find(key("."), ModSet::default()).unwrap().text(), "vkBE");
        let next = table.level("Windows.SendTo").unwrap();
        assert_eq!((next.title.as_str(), next.view, next.timeout_ms), ("SendTo", View::List, 3000), "a next level takes the options of its top mode");
        assert_eq!(table.lines(), lines("Windows.@title=Window keys\nWindows.@view=list\nWindows.@timeout=3000\nWindows.E=ToggleWindowMaximized\nWindows.+M=MinimizeWindow\nWindows.W=EnterHotkeyMode(Windows.SendTo)\nWindows.vkBE=DoNothing\nWindows.SendTo.1=MoveWindowToWorkspace(1)"));
    }

    #[test]
    fn wrong_lines_are_named_and_the_others_work() {
        let text = "A.E=Missing\nA.<^E=DoNothing\nA.LButton=DoNothing\nA.Esc=DoNothing\nA.Shift=DoNothing\nA.F=DoNothing\nA.f=DoNothing\nA.@view=grid\nA.@speed=1\nA.W=EnterHotkeyMode(Nowhere)\nNoDot=DoNothing\nA.G=EnterHotkeyMode()";
        let (table, problems) = ModeTable::parse(&lines(text), &known);
        assert_eq!(table.level("A").unwrap().keys.len(), 1);
        assert_eq!(problems.len(), 11, "{problems:?}");
        let expected = ["unknown action", "^, !, + and #", "keyboard key", "Escape", "modifier key alone", "has this key already", "keyboard or list", "unknown option @speed", "write the mode", "needs the name", "there is no mode \"Nowhere\""];
        for (problem, part) in problems.iter().zip(expected) {
            assert!(problem.contains(part), "\"{problem}\" should say \"{part}\"");
        }
    }

    #[test]
    fn a_mode_cannot_open_itself_again() {
        let (table, problems) = ModeTable::parse(&lines("A.B=EnterHotkeyMode(A.Next)\nA.Next.C=EnterHotkeyMode(A)\nA.Next.D=DoNothing\nSelf.E=EnterHotkeyMode(Self)\nSelf.F=DoNothing"), &known);
        assert_eq!(problems.len(), 2, "{problems:?}");
        assert!(problems.iter().all(|problem| problem.contains("leads back")));
        let open = table.level("A").unwrap().keys.len() + table.level("A.Next").unwrap().keys.len();
        assert_eq!(open, 2, "one key of the circle stays, the one that closes it goes");
    }

    #[test]
    fn a_run_follows_levels_and_ignores_the_modifiers_of_the_entry() {
        let (table, _) = ModeTable::parse(&lines(SAMPLE), &known);
        let mut run = ModeRun::start(Arc::new(table), "Windows", &[key("LAlt"), key("F1")]).unwrap();
        let mut held: BTreeSet<Key> = [key("LAlt")].into();
        assert_eq!(run.counted(&held), ModSet::default(), "Alt of Alt+F1 does not count");
        assert_eq!(run.on_press(key("E"), run.counted(&held)), ModeStep::Run { action: "ToggleWindowMaximized".to_string(), key: key("E") });
        held.insert(key("RShift"));
        assert_eq!(run.on_press(key("M"), run.counted(&held)), ModeStep::Run { action: "MinimizeWindow".to_string(), key: key("M") });
        assert_eq!(run.on_press(key("W"), ModSet::default()), ModeStep::Level);
        assert_eq!(run.level().name, "Windows.SendTo");
        assert_eq!(run.on_press(key("Backspace"), ModSet::default()), ModeStep::Level);
        assert_eq!(run.path, ["Windows"]);
        assert_eq!(run.on_press(key("Backspace"), ModSet::default()), ModeStep::Left(Leave::OtherKey), "at the top Backspace is another key");
        assert_eq!(run.on_press(key("Esc"), ModSet::default()), ModeStep::Left(Leave::Escape));
        assert_eq!(run.on_press(key("Q"), ModSet::default()), ModeStep::Left(Leave::OtherKey));
        assert!(ModeRun::start(run.table.clone(), "Nothing", &[]).is_err());
        let (passing, problems) = ModeTable::parse(&lines("P.E=DoNothing\nP.@other=pass\nP.@show=400\nP.Next.F=DoNothing\nP.X=EnterHotkeyMode(P.Next)"), &known);
        assert!(problems.is_empty(), "{problems:?}");
        assert_eq!(passing.level("P.Next").unwrap().show, Show::After(400));
        let mut run = ModeRun::start(Arc::new(passing), "P", &[]).unwrap();
        assert_eq!(run.on_press(key("Q"), ModSet::default()), ModeStep::Left(Leave::PassedKey));
        assert_eq!(run.on_press(key("Esc"), ModSet::default()), ModeStep::Left(Leave::Escape), "Escape is swallowed also with @other=pass");
    }

    #[test]
    fn the_menu_has_the_keys_names_and_layer() {
        let (table, _) = ModeTable::parse(&lines(SAMPLE), &known);
        let run = ModeRun::start(Arc::new(table), "Windows", &[]).unwrap();
        let menu = run.menu_json(ModSet(4), &[key("LShift")], &|name| (format!("Label of {name}"), "WindowManager".to_string()));
        let text = menu.write();
        assert!(text.contains("\"trail\":[\"Window keys\"]") && text.contains("\"layer\":\"+\"") && text.contains("\"held\":[\"LShift\"]"), "{text}");
        assert!(text.contains("{\"key\":\"M\",\"mods\":\"+\",\"action\":\"MinimizeWindow\",\"next\":\"\"}"), "{text}");
        assert!(text.contains("\"next\":\"SendTo\"") && text.contains("\"MinimizeWindow\":{\"label\":\"Label of MinimizeWindow\",\"group\":\"WindowManager\"}"), "{text}");
    }

    #[test]
    fn the_page_sends_modes_that_become_lines() {
        let payload = "{\"modes\":[{\"name\":\"Win\",\"title\":\"Windows\",\"view\":\"list\",\"timeout\":null,\"keys\":[{\"key\":\"+m\",\"action\":\"MinimizeWindow\"},{\"key\":\".\",\"action\":\"DoNothing\"}]}]}";
        let (written, problems) = lines_of_page(payload, &known).unwrap();
        assert!(problems.is_empty());
        assert_eq!(written, lines("Win.@title=Windows\nWin.@view=list\nWin.+M=MinimizeWindow\nWin.vkBE=DoNothing"));
        assert!(lines_of_page("{\"modes\":[{\"name\":\"a b.\",\"keys\":[]}]}", &known).unwrap_err().contains("not a mode name"));
        assert_eq!(lines_of_page("modes", &known).unwrap_err(), "The modes are not valid JSON.");
        assert_eq!(lines_of_page("{\"modes\":[{\"name\":\"A\",\"keys\":[{\"key\":\"E\",\"action\":\"Missing\"}]}]}", &known).unwrap().1.len(), 1);
    }
}
