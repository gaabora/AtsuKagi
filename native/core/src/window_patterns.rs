//! Window patterns say which windows a list or a rule means. It follows `includes/WindowPatterns.ahk`, `includes/WindowLists.ahk` and `plugins/Workspaces/WorkspaceRules.ahk`.
//!   exe:Program.exe    - the program of the window, the whole file name
//!   class:ClassName    - the window class. A text without a prefix is a class name too
//!   path:part          - a part of the full program path
//!   title:part         - a part of the window title
//!   title~:expression  - a regular expression on the title (see `regex.rs`). A comma separates entries, so `\x2C` stands for a comma in it
//! Upper and lower case are the same. A space and `+` before another pattern join both in one entry: all of them must fit, for example `exe:bun.exe +title:Rachana`.

use crate::regex::Regex;
use crate::WindowId;
use std::collections::{HashMap, HashSet};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Kind {
    Exe,
    Class,
    Path,
    Title,
    TitleExpression,
}

/// The kinds as the config writes them. `title~` is before `title`, so the longer name wins.
const KINDS: [(&str, Kind); 5] = [("exe", Kind::Exe), ("class", Kind::Class), ("path", Kind::Path), ("title~", Kind::TitleExpression), ("title", Kind::Title)];

impl Kind {
    fn name(self) -> &'static str {
        KINDS.iter().find(|(_, kind)| *kind == self).map_or("class", |(name, _)| name)
    }

    /// The kind at the start of the text, and the text after its colon.
    fn at_start(text: &str) -> Option<(Kind, &str)> {
        KINDS.iter().find_map(|(name, kind)| {
            let head = text.get(..name.len())?;
            (head.eq_ignore_ascii_case(name) && text[name.len()..].starts_with(':')).then(|| (*kind, &text[name.len() + 1..]))
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Part {
    pub kind: Kind,
    pub text: String,
    expression: Option<Regex>,
    /// A regular expression with an error fits no window.
    pub problem: Option<String>,
}

/// One entry of a list: all its parts must fit.
#[derive(Clone, Debug, PartialEq)]
pub struct Pattern {
    pub parts: Vec<Part>,
}

impl Pattern {
    /// The text of the pattern, as the config keeps it.
    pub fn text(&self) -> String {
        self.parts.iter().map(|part| format!("{}:{}", part.kind.name(), part.text)).collect::<Vec<_>>().join(" +")
    }

    /// How narrow a pattern is: the number of its parts. A narrower rule wins over a wider one.
    pub fn narrowness(&self) -> usize {
        self.parts.len()
    }

    pub fn problem(&self) -> Option<&str> {
        self.parts.iter().rev().find_map(|part| part.problem.as_deref())
    }
}

/// Reads a window. It only reads. A window that closes at this moment gives an empty text.
pub trait WindowReader {
    /// The file name of the program.
    fn program(&self, id: WindowId) -> String;
    /// The full path of the program.
    fn path(&self, id: WindowId) -> String;
    fn class_name(&self, id: WindowId) -> String;
    fn title(&self, id: WindowId) -> String;
}

/// The texts of one entry: a space and `+` before a known kind with a colon start the next part. Another `+` stays text, so old entries with `+` in a title read as before.
fn split_parts(entry: &str) -> Vec<&str> {
    let (mut parts, mut start) = (Vec::new(), 0);
    let places: Vec<(usize, char)> = entry.char_indices().collect();
    let mut index = 0;
    while index < places.len() {
        if places[index].1.is_whitespace() {
            let mut after = index;
            while after < places.len() && places[after].1.is_whitespace() {
                after += 1;
            }
            if after < places.len() && places[after].1 == '+' {
                let mut next = after + 1;
                while next < places.len() && places[next].1.is_whitespace() {
                    next += 1;
                }
                if next < places.len() && Kind::at_start(&entry[places[next].0..]).is_some() {
                    parts.push(&entry[start..places[index].0]);
                    start = places[next].0;
                    index = next;
                    continue;
                }
            }
            index = after;
        } else {
            index += 1;
        }
    }
    parts.push(&entry[start..]);
    parts
}

fn parse_part(text: &str) -> Option<Part> {
    let text = text.trim();
    let (kind, text) = Kind::at_start(text).map_or((Kind::Class, text), |(kind, rest)| (kind, rest.trim()));
    if text.is_empty() {
        return None;
    }
    let (mut expression, mut problem) = (None, None);
    if kind == Kind::TitleExpression {
        match Regex::new(text) {
            Ok(regex) => expression = Some(regex),
            Err(reason) => problem = Some(format!("The expression {text} has an error: {reason}")),
        }
    }
    Some(Part { kind, text: text.to_string(), expression, problem })
}

/// Empty entries are skipped.
pub fn parse<'entry>(entries: impl IntoIterator<Item = &'entry str>) -> Vec<Pattern> {
    entries.into_iter().map(|entry| Pattern { parts: split_parts(entry.trim()).into_iter().filter_map(parse_part).collect() }).filter(|pattern| !pattern.parts.is_empty()).collect()
}

/// The text of one `[BLOCKLISTS]` entry: patterns with commas between them.
pub fn parse_list(text: &str) -> Vec<Pattern> {
    parse(text.split(','))
}

/// What is known of one window. Each property is read at most once.
#[derive(Default)]
struct Known {
    values: HashMap<Kind, String>,
}

impl Known {
    fn fits(&mut self, pattern: &Pattern, id: WindowId, reader: &dyn WindowReader) -> bool {
        pattern.parts.iter().all(|part| {
            if part.problem.is_some() {
                return false;
            }
            let read = if part.kind == Kind::TitleExpression { Kind::Title } else { part.kind };
            let value = self.values.entry(read).or_insert_with(|| match read {
                Kind::Exe => reader.program(id),
                Kind::Path => reader.path(id),
                Kind::Class => reader.class_name(id),
                _ => reader.title(id),
            });
            if value.is_empty() {
                return false;
            }
            match part.kind {
                Kind::TitleExpression => part.expression.as_ref().is_some_and(|expression| expression.is_match(value)),
                Kind::Path | Kind::Title => value.to_lowercase().contains(&part.text.to_lowercase()),
                Kind::Exe | Kind::Class => value.to_lowercase() == part.text.to_lowercase(),
            }
        })
    }
}

/// True when one pattern fits the window.
pub fn matches(patterns: &[Pattern], id: WindowId, reader: &dyn WindowReader) -> bool {
    let mut known = Known::default();
    id != 0 && patterns.iter().any(|pattern| known.fits(pattern, id, reader))
}

/// The first of the narrowest patterns that fit the window.
pub fn best<'pattern>(patterns: &'pattern [Pattern], id: WindowId, reader: &dyn WindowReader) -> Option<&'pattern Pattern> {
    let (mut best, mut known): (Option<&Pattern>, Known) = (None, Known::default());
    for pattern in patterns.iter().filter(|_| id != 0) {
        if best.is_none_or(|best| pattern.narrowness() > best.narrowness()) && known.fits(pattern, id, reader) {
            best = Some(pattern);
        }
    }
    best
}

/// Windows of the system itself that no rule closes: the sign-in, the UAC prompt, the shell and the desktop window manager.
const SYSTEM_PROGRAMS: [&str; 12] = ["csrss.exe", "dwm.exe", "winlogon.exe", "LogonUI.exe", "consent.exe", "sihost.exe", "ShellExperienceHost.exe", "StartMenuExperienceHost.exe", "SearchHost.exe", "SearchApp.exe", "LockApp.exe", "explorer.exe"];

pub fn is_system_program(program: &str) -> bool {
    SYSTEM_PROGRAMS.iter().any(|system| system.eq_ignore_ascii_case(program))
}

/// Why an entry of `AutoClose` cannot close windows. It needs the program (not one of the system itself) and also a title or a class, so it cannot close every window of a program by mistake.
pub fn close_problem(pattern: &Pattern) -> Option<String> {
    if let Some(problem) = pattern.problem() {
        return Some(problem.to_string());
    }
    let (mut has_program, mut has_more) = (false, false);
    for part in &pattern.parts {
        if part.kind == Kind::Exe {
            has_program = !is_system_program(&part.text);
        } else if part.kind != Kind::Path {
            has_more = true;
        }
    }
    (!(has_program && has_more)).then(|| format!("A rule that closes windows needs a program (not a window of Windows itself) and also a title or a class, for example exe:tool.exe +title:Update: {}", pattern.text()))
}

/// The windows of the system itself: the desktop, the taskbars, the tray, the start menu and the window switcher. They come with the app and are not in the config.
const BUILT_IN: &str = "class:Progman, class:WorkerW, class:Shell_TrayWnd, class:Shell_SecondaryTrayWnd, class:TaskListThumbnailWnd, class:NotifyIconOverflowWindow, class:TopLevelWindowForOverflowXamlIsland, class:DV2ControlHost, class:Windows.UI.Core.CoreWindow, class:MultitaskingViewFrame, class:XamlExplorerHostIslandWindow, class:TaskSwitcherWnd, class:ForegroundStaging";

/// The built-in lists by their names, as `WindowLists.BUILT_IN` of the AutoHotkey version has them. Code, hotkeys and actions use them by name, as the lists of the config.
const BUILT_IN_LISTS: [(&str, &str); 5] = [
    ("Desktop", "class:Progman, class:WorkerW"),
    ("Taskbar", "class:Shell_TrayWnd, class:Shell_SecondaryTrayWnd, class:TaskListThumbnailWnd"),
    ("Tray", "class:NotifyIconOverflowWindow, class:TopLevelWindowForOverflowXamlIsland"),
    ("StartMenu", "class:DV2ControlHost, class:Windows.UI.Core.CoreWindow"),
    ("AltTab", "class:MultitaskingViewFrame, class:XamlExplorerHostIslandWindow, class:TaskSwitcherWnd, class:ForegroundStaging"),
];

pub fn built_in_lists() -> &'static [(&'static str, &'static str)] {
    &BUILT_IN_LISTS
}

/// The windows of a built-in list. None: no built-in list has this name.
pub fn built_in_list(name: &str) -> Option<&'static str> {
    BUILT_IN_LISTS.iter().find(|(known, _)| *known == name).map(|(_, text)| *text)
}

/// Short-lived windows that are no window of the user: tooltips, menus, shadows, drag images.
const SKIPPED_CLASSES: [&str; 7] = ["tooltips_class32", "#32768", "SysShadow", "SysDragImage", "IME", "MSCTFIME UI", "ForegroundStaging"];

/// A program that runs many different programs (a script host, a runtime, a web view): a rule for one of its windows needs the title too.
const SHARED_PROGRAMS: [&str; 21] = ["AutoHotkey.exe", "AutoHotkey32.exe", "AutoHotkey64.exe", "AutoHotkeyUX.exe", "python.exe", "pythonw.exe", "node.exe", "bun.exe", "deno.exe", "java.exe", "javaw.exe", "electron.exe", "msedgewebview2.exe", "cmd.exe", "powershell.exe", "pwsh.exe", "wscript.exe", "cscript.exe", "rundll32.exe", "dllhost.exe", "ApplicationFrameHost.exe"];

/// True for a program that runs many different programs, so its file does not tell what a window is.
pub fn is_shared_program(program: &str) -> bool {
    SHARED_PROGRAMS.iter().any(|shared| shared.eq_ignore_ascii_case(program))
}

/// The entry of a window for a rule: the program, and for a shared program also the title.
pub fn rule_entry(program: &str, title: &str) -> String {
    let title = title.trim();
    if !title.is_empty() && is_shared_program(program) {
        format!("exe:{program} +title:{}", title.replace(',', " "))
    } else {
        format!("exe:{program}")
    }
}

pub const EVERYWHERE_LIST: &str = "AllWorkspaces";
pub const IGNORE_LIST: &str = "NotManaged";
pub const CLOSE_LIST: &str = "AutoClose";
pub const NO_FOCUS_LIST: &str = "NeverTakesFocus";
pub const FOCUS_LIST: &str = "MayTakeFocus";

/// What the user wants when a window takes the focus by itself. `Usual`: no list has it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FocusRule {
    Usual,
    Allowed,
    Denied,
}

pub fn workspace_list(workspace: u8) -> String {
    format!("OnWorkspace{workspace}")
}

/// What a toggle of a rule changed: the lists to save with their new texts, and the entry.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Change {
    pub saved: Vec<(String, String)>,
    pub entry: String,
    /// The entry was in the list and is out of it now.
    pub is_removed: bool,
    /// The entry left the list `AllWorkspaces` for a workspace rule.
    pub left_everywhere: bool,
}

impl Change {
    /// The tip after the program went into the list `AllWorkspaces` or out of it. `is_still`: its window is on all workspaces now.
    pub fn everywhere_tip(&self, program: &str, is_still: bool) -> String {
        match (is_still, self.is_removed) {
            (true, false) => format!("{program}: on all workspaces"),
            (true, true) => format!("{program}: on all workspaces (another entry of the list {EVERYWHERE_LIST})"),
            (false, _) => format!("{program}: on one workspace again"),
        }
    }
}

/// A window that appeared lately, for a new rule. A window that is shown only for a moment is here too. In memory only, never on disk.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RecentWindow {
    pub id: WindowId,
    /// The time of the day when it appeared, as text.
    pub time: String,
    pub program: String,
    pub class_name: String,
    pub title: String,
}

/// How many windows the list of the windows that appeared lately keeps.
const RECENT_COUNT: usize = 50;

/// The open windows that fit the entry of a rule card (at most 50 titles), and why the entry cannot be saved.
pub fn preview(entry: &str, open: &[WindowId], reader: &dyn WindowReader) -> (Vec<String>, String) {
    let patterns = parse([entry]);
    if let Some(problem) = patterns.first().and_then(Pattern::problem) {
        return (Vec::new(), problem.to_string());
    }
    (open.iter().filter(|id| matches(&patterns, **id, reader)).map(|id| reader.title(*id)).take(50).collect(), String::new())
}

/// The window rules of Workspaces from the lists of `[BLOCKLISTS]`: `AllWorkspaces`, `NotManaged`, `OnWorkspace1` to `OnWorkspace8`, `AutoClose`, `NeverTakesFocus` and `MayTakeFocus`.
/// The answers for each window are kept until a list changes, so a switch reads no program names.
#[derive(Default)]
pub struct Rules {
    texts: HashMap<String, String>,
    everywhere: Vec<Pattern>,
    ignored: Vec<Pattern>,
    workspaces: Vec<Vec<Pattern>>,
    close: Vec<Pattern>,
    no_focus: Vec<Pattern>,
    may_focus: Vec<Pattern>,
    built_in: Vec<Pattern>,
    known_everywhere: HashMap<WindowId, bool>,
    known_ignored: HashMap<WindowId, bool>,
    known_workspace: HashMap<WindowId, u8>,
    /// The windows that got their one close request, and the windows whose program fits a rule and whose title can come later.
    closed: HashSet<WindowId>,
    close_wait: HashSet<WindowId>,
    /// Entries of `AutoClose` that close nothing, for the log.
    pub problems: Vec<String>,
    /// The windows that appeared lately, the newest last.
    recent: Vec<RecentWindow>,
}

impl Rules {
    /// `get` gives the text of a list, None when there is none.
    pub fn new(get: impl Fn(&str) -> Option<String>) -> Rules {
        let mut rules = Rules { built_in: parse_list(BUILT_IN), ..Rules::default() };
        rules.read_again(get);
        rules
    }

    /// The config changed. True when one of the lists has a new text. The windows that already got their close request stay known.
    pub fn read_again(&mut self, get: impl Fn(&str) -> Option<String>) -> bool {
        let mut texts = HashMap::new();
        let names = [EVERYWHERE_LIST, IGNORE_LIST, CLOSE_LIST, NO_FOCUS_LIST, FOCUS_LIST].map(str::to_string).into_iter().chain((1..=8).map(workspace_list));
        for name in names {
            if let Some(text) = get(&name) {
                texts.insert(name, text);
            }
        }
        let is_new = texts != self.texts;
        if is_new {
            self.texts = texts;
            self.read();
        }
        is_new
    }

    fn text(&self, name: &str) -> &str {
        self.texts.get(name).map_or("", String::as_str)
    }

    fn read(&mut self) {
        self.everywhere = parse_list(self.text(EVERYWHERE_LIST));
        self.ignored = parse_list(self.text(IGNORE_LIST));
        self.workspaces = (1..=8).map(|workspace| parse_list(self.text(&workspace_list(workspace)))).collect();
        self.no_focus = parse_list(self.text(NO_FOCUS_LIST));
        self.may_focus = parse_list(self.text(FOCUS_LIST));
        self.problems.clear();
        self.close.clear();
        for pattern in parse_list(self.text(CLOSE_LIST)) {
            match close_problem(&pattern) {
                None => self.close.push(pattern),
                Some(problem) => self.problems.push(format!("The window list {CLOSE_LIST} has an entry that closes nothing. {problem}")),
            }
        }
        self.known_everywhere.clear();
        self.known_ignored.clear();
        self.known_workspace.clear();
    }

    /// A new text for a list.
    pub fn set_list(&mut self, name: &str, text: &str) {
        self.texts.insert(name.to_string(), text.to_string());
        self.read();
    }

    /// True for a window of the list `AllWorkspaces`.
    pub fn is_everywhere(&mut self, id: WindowId, reader: &dyn WindowReader) -> bool {
        if self.everywhere.is_empty() {
            return false;
        }
        if self.known_everywhere.len() > 1000 {
            self.known_everywhere.clear();
        }
        let patterns = &self.everywhere;
        *self.known_everywhere.entry(id).or_insert_with(|| matches(patterns, id, reader))
    }

    /// True for a window of the list `NotManaged`: no workspace hides or moves it.
    pub fn is_ignored(&mut self, id: WindowId, reader: &dyn WindowReader) -> bool {
        if self.ignored.is_empty() {
            return false;
        }
        if self.known_ignored.len() > 1000 {
            self.known_ignored.clear();
        }
        let patterns = &self.ignored;
        *self.known_ignored.entry(id).or_insert_with(|| matches(patterns, id, reader))
    }

    /// May this window take the focus by itself? The narrowest entry wins, at the same narrowness `NeverTakesFocus`.
    /// `is_same_program`: the user already works in this program. Then an entry of `NeverTakesFocus` for the whole program does not count, or the user could not open its next window.
    pub fn focus_rule(&self, id: WindowId, is_same_program: bool, reader: &dyn WindowReader) -> FocusRule {
        let is_whole_program = |pattern: &Pattern| pattern.parts.iter().all(|part| matches!(part.kind, Kind::Exe | Kind::Path));
        let denied = best(&self.no_focus, id, reader).filter(|pattern| !(is_same_program && is_whole_program(pattern))).map_or(0, Pattern::narrowness);
        let allowed = best(&self.may_focus, id, reader).map_or(0, Pattern::narrowness);
        match (denied, allowed) {
            (0, 0) => FocusRule::Usual,
            _ if denied >= allowed => FocusRule::Denied,
            _ => FocusRule::Allowed,
        }
    }

    /// The workspace of the lists `OnWorkspace1` to `OnWorkspace8`, or 0. The narrowest entry wins, at the same narrowness the lower number.
    /// The answer for a window is kept until a list changes; `fresh` reads the window again (its title changed).
    pub fn workspace_of(&mut self, id: WindowId, reader: &dyn WindowReader, fresh: bool) -> u8 {
        if id == 0 || self.workspaces.iter().all(Vec::is_empty) {
            return 0;
        }
        if self.known_workspace.len() > 1000 {
            self.known_workspace.clear();
        }
        if let Some(known) = self.known_workspace.get(&id).filter(|_| !fresh) {
            return *known;
        }
        let (mut found, mut narrowness) = (0, 0);
        for (place, patterns) in self.workspaces.iter().enumerate() {
            if let Some(pattern) = best(patterns, id, reader).filter(|pattern| pattern.narrowness() > narrowness) {
                (found, narrowness) = (place as u8 + 1, pattern.narrowness());
            }
        }
        self.known_workspace.insert(id, found);
        found
    }

    /// A window appeared, or (`can_wait` false) the title of a waiting window changed. The answer is the text of the rule of `AutoClose` that closes it: the caller sends one normal close request. Once for each window: a window that ignores the request stays.
    pub fn close_rule_of(&mut self, id: WindowId, reader: &dyn WindowReader, can_wait: bool) -> Option<String> {
        if self.closed.len() > 1000 {
            self.closed.clear();
        }
        if self.close.is_empty() || self.closed.contains(&id) || SKIPPED_CLASSES.iter().any(|class| class.eq_ignore_ascii_case(&reader.class_name(id))) {
            return None;
        }
        let program = reader.program(id);
        if program.is_empty() || is_system_program(&program) || matches(&self.built_in, id, reader) {
            return None;
        }
        if let Some(pattern) = best(&self.close, id, reader) {
            self.closed.insert(id);
            return Some(pattern.text());
        }
        // The program fits a rule and the title can come later.
        if can_wait && self.close.iter().any(|rule| rule.parts.iter().any(|part| part.kind == Kind::Exe && part.text.eq_ignore_ascii_case(&program))) {
            if self.close_wait.len() > 100 {
                self.close_wait.clear();
            }
            self.close_wait.insert(id);
        }
        None
    }

    /// The title of a window changed: its close rule can fit now, once.
    pub fn close_rule_after_title(&mut self, id: WindowId, reader: &dyn WindowReader) -> Option<String> {
        self.close_wait.remove(&id).then(|| self.close_rule_of(id, reader, false)).flatten()
    }

    /// A top-level window appeared: it goes to the list of the windows that appeared lately. `time` is the time of the day as text.
    pub fn note_shown(&mut self, id: WindowId, reader: &dyn WindowReader, time: &str) {
        let (class_name, program) = (reader.class_name(id), reader.program(id));
        if program.is_empty() || SKIPPED_CLASSES.iter().any(|class| class.eq_ignore_ascii_case(&class_name)) {
            return;
        }
        self.recent.push(RecentWindow { id, time: time.to_string(), program, class_name, title: reader.title(id) });
        if self.recent.len() > RECENT_COUNT {
            self.recent.remove(0);
        }
    }

    /// The title of a window changed: its newest entry in the list gets the new title.
    pub fn note_title(&mut self, id: WindowId, reader: &dyn WindowReader) {
        if let Some(entry) = self.recent.iter_mut().rev().find(|entry| entry.id == id) {
            entry.title = reader.title(id);
        }
    }

    /// The windows for the rule card: `first` at the top, then the windows that appeared lately, the newest first, one entry for each window.
    pub fn rule_windows(&self, first: Option<RecentWindow>) -> Vec<RecentWindow> {
        let mut list: Vec<RecentWindow> = first.into_iter().collect();
        for entry in self.recent.iter().rev() {
            if !list.iter().any(|known| known.id == entry.id) {
                list.push(entry.clone());
            }
        }
        list
    }

    /// Saves the rule of the card. `action` is `workspace`, `everywhere`, `ignore`, `close`, `noFocus` or `mayFocus`. An entry has one rule for its place and one for the focus: it leaves the other lists of the same kind first. The error says why not.
    pub fn save_rule(&mut self, entry: &str, action: &str, workspace: u8) -> Result<Change, String> {
        let patterns = parse([entry]);
        let [pattern] = &patterns[..] else {
            return Err("Choose at least one part of the window.".to_string());
        };
        if let Some(problem) = pattern.problem() {
            return Err(problem.to_string());
        }
        let name = match action {
            "workspace" if (1..=8).contains(&workspace) => workspace_list(workspace),
            "everywhere" => EVERYWHERE_LIST.to_string(),
            "ignore" => IGNORE_LIST.to_string(),
            "close" => CLOSE_LIST.to_string(),
            "noFocus" => NO_FOCUS_LIST.to_string(),
            "mayFocus" => FOCUS_LIST.to_string(),
            _ => return Err("Choose what the rule does.".to_string()),
        };
        if let Some(problem) = close_problem(pattern).filter(|_| action == "close") {
            return Err(problem);
        }
        let entry = pattern.text();
        let mut change = Change { entry: entry.clone(), ..Change::default() };
        let others: Vec<String> = match action {
            "noFocus" | "mayFocus" => [NO_FOCUS_LIST, FOCUS_LIST].map(str::to_string).into(),
            _ => (1..=8).map(workspace_list).chain([EVERYWHERE_LIST, IGNORE_LIST, CLOSE_LIST].map(str::to_string)).collect(),
        };
        for other in others.into_iter().filter(|other| *other != name) {
            if let Some((entries, true)) = self.list_without(&other, &entry) {
                self.save(&mut change, &other, &entries);
            }
        }
        let mut entries = self.list_without(&name, &entry).map(|(entries, _)| entries).unwrap_or_default();
        entries.push(entry);
        self.save(&mut change, &name, &entries);
        Ok(change)
    }

    /// The user turned a rule off: the entry leaves the list. None when it is not there any more.
    pub fn drop_rule(&mut self, name: &str, entry: &str) -> Option<Change> {
        let (entries, had) = self.list_without(name, entry)?;
        had.then(|| {
            let mut change = Change { entry: entry.to_string(), is_removed: true, ..Change::default() };
            self.save(&mut change, name, &entries);
            change
        })
    }

    /// The entries of a list without the given one, and if the entry was there. None when there is no such list.
    fn list_without(&self, name: &str, entry: &str) -> Option<(Vec<String>, bool)> {
        let texts: Vec<String> = parse_list(self.texts.get(name)?).iter().map(Pattern::text).collect();
        let had = texts.iter().any(|text| text.eq_ignore_ascii_case(entry));
        Some((texts.into_iter().filter(|text| !text.eq_ignore_ascii_case(entry)).collect(), had))
    }

    fn save(&mut self, change: &mut Change, name: &str, entries: &[String]) {
        let text = entries.join(", ");
        self.set_list(name, &text);
        change.saved.push((name.to_string(), text));
    }

    /// The entry leaves the lists of the workspaces, except the list of `keep`.
    fn drop_workspace_rules(&mut self, change: &mut Change, entry: &str, keep: u8) {
        for workspace in (1..=8).filter(|workspace| *workspace != keep) {
            if let Some((entries, true)) = self.list_without(&workspace_list(workspace), entry) {
                self.save(change, &workspace_list(workspace), &entries);
            }
        }
    }

    /// The program goes into the list `AllWorkspaces`, or out of it.
    pub fn toggle_everywhere(&mut self, program: &str) -> Change {
        let entry = format!("exe:{program}");
        let mut change = Change { entry: entry.clone(), ..Change::default() };
        let mut entries: Vec<String> = self.text(EVERYWHERE_LIST).split(',').map(str::trim).filter(|text| !text.is_empty()).map(str::to_string).collect();
        let count = entries.len();
        entries.retain(|text| !text.eq_ignore_ascii_case(&entry));
        change.is_removed = entries.len() < count;
        if !change.is_removed {
            entries.push(entry.clone());
            self.drop_workspace_rules(&mut change, &entry, 0);
        }
        self.save(&mut change, EVERYWHERE_LIST, &entries);
        change
    }

    /// "Always open on this workspace": the program of the window goes into the list of its workspace, or out of it. One rule for each entry: it leaves the other lists of the workspaces and `AllWorkspaces` first.
    pub fn toggle_workspace(&mut self, program: &str, title: &str, workspace: u8) -> Change {
        let (name, mut entry) = (workspace_list(workspace), rule_entry(program, title));
        let mut found = self.list_without(&name, &entry);
        if !found.as_ref().is_some_and(|(_, had)| *had) {
            // An older rule for the whole program counts too.
            let whole = format!("exe:{program}");
            if let Some((entries, true)) = self.list_without(&name, &whole) {
                (entry, found) = (whole, Some((entries, true)));
            }
        }
        let mut change = Change { entry: entry.clone(), ..Change::default() };
        let (mut entries, had) = found.unwrap_or_default();
        if had {
            change.is_removed = true;
        } else {
            self.drop_workspace_rules(&mut change, &entry, workspace);
            if let Some((everywhere, true)) = self.list_without(EVERYWHERE_LIST, &entry) {
                self.save(&mut change, EVERYWHERE_LIST, &everywhere);
                change.left_everywhere = true;
            }
            entries.push(entry);
        }
        self.save(&mut change, &name, &entries);
        change
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Window to program, path, class and title.
    #[derive(Default)]
    struct Fake(HashMap<WindowId, [&'static str; 4]>);

    impl WindowReader for Fake {
        fn program(&self, id: WindowId) -> String {
            self.0.get(&id).map_or(String::new(), |window| window[0].to_string())
        }
        fn path(&self, id: WindowId) -> String {
            self.0.get(&id).map_or(String::new(), |window| window[1].to_string())
        }
        fn class_name(&self, id: WindowId) -> String {
            self.0.get(&id).map_or(String::new(), |window| window[2].to_string())
        }
        fn title(&self, id: WindowId) -> String {
            self.0.get(&id).map_or(String::new(), |window| window[3].to_string())
        }
    }

    fn desk() -> Fake {
        Fake(HashMap::from([
            (1, ["bun.exe", r"C:\tools\bun\bun.exe", "ConsoleWindowClass", "Rachana dev server"]),
            (2, ["bun.exe", r"C:\tools\bun\bun.exe", "ConsoleWindowClass", "tests"]),
            (3, ["Notes.exe", r"C:\Program Files\Notes\Notes.exe", "NotesWindow", "Plan, part 2 - Notes"]),
            (4, ["explorer.exe", r"C:\Windows\explorer.exe", "Shell_TrayWnd", ""]),
            (5, ["tool.exe", r"C:\tools\tool.exe", "ToolWindow", ""]),
        ]))
    }

    #[test]
    fn a_pattern_has_a_kind_and_parts_joined_by_a_plus() {
        let patterns = parse_list("exe:bun.exe +title:Rachana, Shell_TrayWnd , , TITLE~: ^Plan\\x2C , title:C++ +fast, exe:a.exe  +  class:B +path:c");
        assert_eq!(patterns.iter().map(Pattern::text).collect::<Vec<_>>(), ["exe:bun.exe +title:Rachana", "class:Shell_TrayWnd", "title~:^Plan\\x2C", "title:C++ +fast", "exe:a.exe +class:B +path:c"]);
        assert_eq!((patterns[0].narrowness(), patterns[1].narrowness(), patterns[4].narrowness()), (2, 1, 3));
        let desk = desk();
        assert!(matches(&patterns[..1], 1, &desk) && !matches(&patterns[..1], 2, &desk) && !matches(&patterns, 0, &desk));
        assert!(matches(&patterns, 3, &desk), "the expression fits the title with a comma");
        assert!(matches(&patterns, 4, &desk) && !matches(&patterns, 5, &desk));
        assert!(matches(&parse_list("path:program files, exe:NOTES.EXE"), 3, &desk) && !matches(&parse_list("exe:Notes"), 3, &desk));
        // The narrowest pattern wins, and the first of equal ones.
        let rules = parse_list("exe:bun.exe, title:server, exe:bun.exe +title:rachana");
        assert_eq!(best(&rules, 1, &desk).map(Pattern::text).as_deref(), Some("exe:bun.exe +title:rachana"));
        assert_eq!(best(&rules, 2, &desk).map(Pattern::text).as_deref(), Some("exe:bun.exe"));
        // An expression with an error fits nothing and says why.
        let broken = parse_list("title~:(a");
        assert!(broken[0].problem().is_some_and(|problem| problem.contains("(a")) && !matches(&broken, 3, &desk));
    }

    #[test]
    fn the_lists_give_the_workspace_and_the_other_rules_of_a_window() {
        let desk = desk();
        let rules_text = |name: &str| match name {
            "AllWorkspaces" => Some("exe:Notes.exe".to_string()),
            "NotManaged" => Some("class:ToolWindow".to_string()),
            "OnWorkspace2" => Some("exe:bun.exe +title:rachana".to_string()),
            "OnWorkspace5" => Some("exe:bun.exe".to_string()),
            "AutoClose" => Some("exe:tool.exe, exe:explorer.exe +class:Shell_TrayWnd, exe:bun.exe +title:tests".to_string()),
            _ => None,
        };
        let mut rules = Rules::new(rules_text);
        assert!(rules.is_everywhere(3, &desk) && !rules.is_everywhere(1, &desk) && rules.is_ignored(5, &desk) && !rules.is_ignored(3, &desk));
        assert_eq!((rules.workspace_of(1, &desk, false), rules.workspace_of(2, &desk, false), rules.workspace_of(3, &desk, false)), (2, 5, 0));
        assert_eq!(rules.problems.len(), 2, "a rule without a title or class, and a rule for a program of the system");
        assert_eq!(rules.close_rule_of(2, &desk, true).as_deref(), Some("exe:bun.exe +title:tests"));
        assert_eq!(rules.close_rule_of(2, &desk, true), None, "one close request for each window");
        // The program fits and the title comes later.
        assert_eq!(rules.close_rule_of(1, &desk, true), None);
        let mut later = desk;
        later.0.insert(1, ["bun.exe", "", "ConsoleWindowClass", "tests again"]);
        assert_eq!(rules.close_rule_after_title(1, &later).as_deref(), Some("exe:bun.exe +title:tests"));
        assert_eq!(rules.close_rule_after_title(3, &later), None);
        // The workspace is kept for a window until someone asks for a fresh look.
        assert_eq!((rules.workspace_of(1, &later, false), rules.workspace_of(1, &later, true)), (2, 5));
        // The user changed the config file in another program: the new lists count, and a window that got its close request gets no second one.
        assert!(!rules.read_again(rules_text) && rules.read_again(|name| (name == "AutoClose").then(|| "exe:bun.exe +title:tests".to_string())));
        assert!(!rules.is_everywhere(3, &later) && rules.workspace_of(1, &later, true) == 0 && rules.problems.is_empty() && rules.close_rule_of(2, &later, true).is_none());
    }

    #[test]
    fn the_narrowest_focus_rule_wins_and_a_program_may_open_its_own_windows() {
        let desk = desk();
        let mut rules = Rules::new(|name| match name {
            "NeverTakesFocus" => Some("exe:bun.exe, exe:Notes.exe +title:part 2, class:ToolWindow".to_string()),
            "MayTakeFocus" => Some("exe:bun.exe +title:tests, class:ToolWindow".to_string()),
            _ => None,
        });
        let of = |rules: &Rules, id: WindowId, is_same: bool| rules.focus_rule(id, is_same, &desk);
        assert_eq!((of(&rules, 1, false), of(&rules, 2, false), of(&rules, 4, false), of(&rules, 5, false)), (FocusRule::Denied, FocusRule::Allowed, FocusRule::Usual, FocusRule::Denied));
        // The user works in this program: only an entry that names the window itself counts.
        assert_eq!((of(&rules, 1, true), of(&rules, 3, true)), (FocusRule::Usual, FocusRule::Denied));
        // The rule card moves an entry between the two lists and leaves the lists of the workspaces alone.
        rules.save_rule("exe:bun.exe", "workspace", 2).unwrap();
        let change = rules.save_rule("exe:bun.exe", "mayFocus", 0).unwrap();
        assert_eq!(change.saved.iter().map(|(name, _)| name.as_str()).collect::<Vec<_>>(), ["NeverTakesFocus", "MayTakeFocus"]);
        assert_eq!((of(&rules, 1, false), rules.workspace_of(1, &desk, false)), (FocusRule::Allowed, 2));
    }

    #[test]
    fn a_toggle_keeps_one_rule_for_each_program() {
        let desk = desk();
        let mut rules = Rules::new(|name| (name == "OnWorkspace3").then(|| "exe:Notes.exe, exe:other.exe".to_string()));
        let change = rules.toggle_everywhere("Notes.exe");
        assert_eq!(change.saved, [("OnWorkspace3".to_string(), "exe:other.exe".to_string()), ("AllWorkspaces".to_string(), "exe:Notes.exe".to_string())]);
        assert!(rules.is_everywhere(3, &desk) && !change.is_removed && rules.workspace_of(3, &desk, false) == 0);
        assert_eq!((change.everywhere_tip("a.exe", true).as_str(), change.everywhere_tip("a.exe", false).as_str()), ("a.exe: on all workspaces", "a.exe: on one workspace again"));
        assert!(Change { is_removed: true, ..change }.everywhere_tip("a.exe", true).ends_with("(another entry of the list AllWorkspaces)"));
        let change = rules.toggle_workspace("Notes.exe", "Plan", 4);
        assert_eq!(change.saved, [("AllWorkspaces".to_string(), String::new()), ("OnWorkspace4".to_string(), "exe:Notes.exe".to_string())]);
        assert!(change.left_everywhere && !rules.is_everywhere(3, &desk) && rules.workspace_of(3, &desk, false) == 4);
        assert!(rules.toggle_workspace("Notes.exe", "Plan", 4).is_removed && rules.workspace_of(3, &desk, false) == 0);
        // A shared program gets a rule with its title, without commas.
        assert_eq!(rules.toggle_workspace("bun.exe", " a, b ", 2).entry, "exe:bun.exe +title:a  b");
        assert!(rules.toggle_everywhere("x.exe").saved.len() == 1 && rules.toggle_everywhere("X.EXE").is_removed);
        // The rule card: one rule for each entry, and a rule that closes needs a title or a class.
        let saved = rules.save_rule(" exe:bun.exe  +title:a  b ", "ignore", 0).unwrap();
        assert_eq!(saved.saved, [("OnWorkspace2".to_string(), String::new()), ("NotManaged".to_string(), "exe:bun.exe +title:a  b".to_string())]);
        assert!(rules.save_rule("exe:tool.exe", "close", 0).unwrap_err().contains("needs a program") && rules.save_rule("exe:tool.exe +class:ToolWindow", "close", 0).is_ok());
        assert_eq!((rules.save_rule("", "close", 0).unwrap_err().as_str(), rules.save_rule("exe:a.exe", "workspace", 9).unwrap_err().as_str()), ("Choose at least one part of the window.", "Choose what the rule does."));
        assert_eq!(rules.close_rule_of(5, &desk, true).as_deref(), Some("exe:tool.exe +class:ToolWindow"));
        // A click on the note of a closed window turns the rule off, once.
        assert_eq!(rules.drop_rule("AutoClose", "exe:tool.exe +class:ToolWindow").unwrap().saved, [("AutoClose".to_string(), String::new())]);
        assert!(rules.drop_rule("AutoClose", "exe:tool.exe +class:ToolWindow").is_none() && rules.drop_rule("Gone", "exe:a.exe").is_none());
        // The windows that appeared lately, the newest first, one entry for each window; the card shows which open windows fit.
        rules.note_shown(3, &desk, "10:00:00");
        rules.note_shown(1, &desk, "10:00:01");
        rules.note_shown(3, &desk, "10:00:02");
        rules.note_shown(4, &Fake(HashMap::from([(4, ["a.exe", "", "tooltips_class32", ""])])), "10:00:03");
        let first = RecentWindow { id: 2, time: "now".to_string(), program: "bun.exe".to_string(), class_name: String::new(), title: "tests".to_string() };
        assert_eq!(rules.rule_windows(Some(first)).iter().map(|window| (window.id, window.time.as_str())).collect::<Vec<_>>(), [(2, "now"), (3, "10:00:02"), (1, "10:00:01")]);
        assert_eq!(preview("exe:bun.exe", &[1, 2, 3], &desk), (vec!["Rachana dev server".to_string(), "tests".to_string()], String::new()));
        assert!(preview("title~:(", &[1], &desk).1.contains("has an error"));
    }
}
