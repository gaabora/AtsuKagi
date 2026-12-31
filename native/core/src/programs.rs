//! The list of programs for the search: folders give programs, rules take away what is not needed, and marks of the user decide the rest.
//! The order of power is: a mark of the user, then the last rule that fits, then the mode of the folder.
//! A rule is `hide` or `show` and patterns. All patterns of one rule must fit, a space and `+` joins them: `hide name:help +path:\Tools\`.
//!   name:text         - the name of the program
//!   exe:file.exe      - the file name, the whole name
//!   path:text         - the full path of the file, for an app of the system list the file that it starts
//!   description:text  - the description in the file
//!   icon:none         - the program has no icon of its own
//! A text is a part of the value. With `*` or `?` it must fit the whole value. `~` before the colon (`name~:`) makes it a regular expression, see `regex.rs`.
//! Upper and lower case are the same, `/` and `\` too (not in a regular expression).

use crate::json::{object, Json};
use crate::regex::Regex;
use std::collections::{BTreeMap, HashSet};
use std::path::Path;

/// What the search knows of one program. The backend reads the description and the icon.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Program {
    pub name: String,
    /// The full path, or the name that the system starts an app with. The marks use it.
    pub path: String,
    /// The file that an app of the system list starts. Empty: `path` is the file itself, or the system does not tell it.
    pub target: String,
    /// The app starts its file with arguments, so it is not the same as the file.
    pub has_arguments: bool,
    pub description: String,
    /// None: nobody looked yet. Then `icon:none` does not fit.
    pub has_icon: Option<bool>,
    /// The short names that the user gave it, see `Programs::short_names`. Only the search needs them here.
    pub short_names: Vec<String>,
}

/// A program can have so many short names.
const MOST_SHORT_NAMES: usize = 8;
const LONGEST_SHORT_NAME: usize = 20;

/// The short names in a text of the user, for example "ps, photo". A space or a comma is between them.
pub fn short_names_of(text: &str) -> Result<Vec<String>, String> {
    let mut names: Vec<String> = Vec::new();
    for name in text.split(|letter: char| letter.is_whitespace() || matches!(letter, ',' | ';')).filter(|name| !name.is_empty()) {
        if name.chars().count() > LONGEST_SHORT_NAME {
            return Err(format!("The short name {name} is longer than {LONGEST_SHORT_NAME} letters."));
        }
        if !names.iter().any(|known| known.to_lowercase() == name.to_lowercase()) {
            names.push(name.to_string());
        }
    }
    if names.len() > MOST_SHORT_NAMES { Err(format!("A program can have {MOST_SHORT_NAMES} short names.")) } else { Ok(names) }
}

pub(crate) fn normal(text: &str) -> String {
    text.replace('/', "\\").to_lowercase()
}

impl Program {
    /// A program of a file, before the backend reads the file.
    pub fn from_path(path: &str) -> Program {
        let file = file_name(path);
        let name = file.rsplit_once('.').map_or(file, |(name, _)| name);
        Program { name: name.to_string(), path: path.to_string(), ..Program::default() }
    }

    /// The file that starts, for the rules and for its description.
    pub fn file(&self) -> &str {
        if self.target.is_empty() { &self.path } else { &self.target }
    }
}

fn file_name(path: &str) -> &str {
    path.rsplit(['\\', '/']).next().unwrap_or(path)
}

/// `*` is any text, `?` is one letter. Both texts are in lower case.
fn fits_wildcard(pattern: &str, text: &str) -> bool {
    let (pattern, text): (Vec<char>, Vec<char>) = (pattern.chars().collect(), text.chars().collect());
    let (mut at_pattern, mut at_text) = (0, 0);
    let mut star: Option<(usize, usize)> = None;
    while at_text < text.len() {
        if pattern.get(at_pattern) == Some(&'*') {
            star = Some((at_pattern, at_text));
            at_pattern += 1;
        } else if pattern.get(at_pattern).is_some_and(|letter| *letter == '?' || *letter == text[at_text]) {
            at_pattern += 1;
            at_text += 1;
        } else if let Some((place, start)) = star {
            star = Some((place, start + 1));
            at_pattern = place + 1;
            at_text = start + 1;
        } else {
            return false;
        }
    }
    pattern[at_pattern..].iter().all(|letter| *letter == '*')
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Field {
    Name,
    Exe,
    Path,
    Description,
}

const FIELDS: [(&str, Field); 4] = [("name", Field::Name), ("exe", Field::Exe), ("path", Field::Path), ("description", Field::Description)];

#[derive(Clone, Debug, PartialEq)]
enum Test {
    Part(String),
    Whole(String),
    Expression(Regex),
}

#[derive(Clone, Debug, PartialEq)]
enum Pattern {
    NoIcon,
    Text(Field, Test),
}

impl Pattern {
    /// The backend reads the description and the icon from the file, which takes time.
    fn needs_details(&self) -> bool {
        matches!(self, Pattern::NoIcon | Pattern::Text(Field::Description, _))
    }

    fn fits_without_details(&self, program: &Program) -> bool {
        self.needs_details() || self.fits(program)
    }

    fn parse(text: &str) -> Result<Pattern, String> {
        let (kind, value) = text.split_once(':').ok_or_else(|| format!("\"{text}\" needs a kind, for example name:{text}"))?;
        let (kind, value) = (kind.trim().to_lowercase(), value.trim());
        if value.is_empty() {
            return Err(format!("{kind}: has no text"));
        }
        if kind == "icon" {
            return if value.eq_ignore_ascii_case("none") { Ok(Pattern::NoIcon) } else { Err("icon: knows only none".to_string()) };
        }
        let (base, is_expression) = kind.strip_suffix('~').map_or((kind.as_str(), false), |base| (base, true));
        let field = FIELDS.iter().find(|(name, _)| *name == base).map(|(_, field)| *field).ok_or_else(|| format!("{base}: is not known"))?;
        let test = if is_expression {
            Test::Expression(Regex::new(value)?)
        } else if field == Field::Exe || value.contains(['*', '?']) {
            Test::Whole(normal(value))
        } else {
            Test::Part(normal(value))
        };
        Ok(Pattern::Text(field, test))
    }

    fn fits(&self, program: &Program) -> bool {
        let Pattern::Text(field, test) = self else {
            return program.has_icon == Some(false);
        };
        let value = match field {
            Field::Name => &program.name,
            Field::Exe => file_name(program.file()),
            Field::Path => program.file(),
            Field::Description => &program.description,
        };
        match test {
            Test::Part(part) => normal(value).contains(part),
            Test::Whole(pattern) => fits_wildcard(pattern, &normal(value)),
            Test::Expression(expression) => expression.is_match(value),
        }
    }
}

/// The patterns of a rule. Only a space, `+` and a known kind start the next one, so another `+` stays text.
fn split_patterns(text: &str) -> Vec<&str> {
    let is_start = |after: &str| after.split_once(':').is_some_and(|(kind, _)| {
        let kind = kind.to_lowercase();
        kind == "icon" || FIELDS.iter().any(|(name, _)| *name == kind.strip_suffix('~').unwrap_or(&kind))
    });
    let (mut parts, mut start) = (Vec::new(), 0);
    for (place, _) in text.match_indices(" +") {
        if is_start(&text[place + 2..]) {
            parts.push(&text[start..place]);
            start = place + 2;
        }
    }
    parts.push(&text[start..]);
    parts
}

#[derive(Clone, Debug, PartialEq)]
pub struct Rule {
    /// The text as the user wrote it.
    pub text: String,
    shows: bool,
    patterns: Vec<Pattern>,
}

impl Rule {
    pub fn parse(text: &str) -> Result<Rule, String> {
        let text = text.trim();
        let (verb, rest) = text.split_once(char::is_whitespace).ok_or("a rule is hide or show and a pattern")?;
        let shows = match verb.to_lowercase().as_str() {
            "show" => true,
            "hide" => false,
            _ => return Err(format!("a rule starts with hide or show, not with {verb}")),
        };
        let patterns = split_patterns(rest.trim()).into_iter().map(Pattern::parse).collect::<Result<Vec<Pattern>, String>>()?;
        Ok(Rule { text: text.to_string(), shows, patterns })
    }

    pub fn fits(&self, program: &Program) -> bool {
        self.patterns.iter().all(|pattern| pattern.fits(program))
    }
}

/// A folder with programs.
#[derive(Clone, Debug, PartialEq)]
pub struct Folder {
    pub path: String,
    /// 0 reads only the folder itself.
    pub depth: u32,
    /// File types without a dot, in lower case.
    pub types: Vec<String>,
    /// False: its programs are hidden until a rule or a mark shows them.
    pub shows: bool,
}

impl Folder {
    fn holds(&self, path: &str) -> bool {
        let folder = normal(&self.path);
        normal(path).strip_prefix(folder.trim_end_matches('\\')).is_some_and(|rest| rest.starts_with('\\'))
    }
}

/// Why a program shows or not, for the column of the table.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Why {
    Mark,
    /// The place of the rule in the list.
    Rule(usize),
    /// The place of the folder in the list.
    Folder(usize),
    /// A program of the system list, which no folder holds.
    System,
}

/// A saved mark keeps the path as it was, the key is the path for a comparison.
#[derive(Clone, Debug, PartialEq)]
struct Mark {
    path: String,
    shows: bool,
}

/// The short names of one program, with its path as it was.
#[derive(Clone, Debug, PartialEq)]
struct ShortNames {
    path: String,
    names: Vec<String>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Programs {
    pub folders: Vec<Folder>,
    pub rules: Vec<Rule>,
    marks: BTreeMap<String, Mark>,
    short_names: BTreeMap<String, ShortNames>,
}

impl Programs {
    /// Says if the program shows, and why.
    pub fn decide(&self, program: &Program) -> (bool, Why) {
        if let Some(mark) = self.marks.get(&normal(&program.path)) {
            return (mark.shows, Why::Mark);
        }
        self.without_marks(program)
    }

    /// True when only the description or the icon of the program can tell if it shows. The search reads these details for no other program.
    pub fn wants_details(&self, program: &Program) -> bool {
        if self.marks.contains_key(&normal(&program.path)) {
            return false;
        }
        let deciding = self.rules.iter().rev().find(|rule| rule.patterns.iter().all(|pattern| pattern.fits_without_details(program)));
        deciding.is_some_and(|rule| rule.patterns.iter().any(Pattern::needs_details))
    }

    fn without_marks(&self, program: &Program) -> (bool, Why) {
        if let Some((idx, rule)) = self.rules.iter().enumerate().rev().find(|(_, rule)| rule.fits(program)) {
            return (rule.shows, Why::Rule(idx));
        }
        // A folder inside another folder decides for its own programs.
        let folder = self.folders.iter().enumerate().filter(|(_, folder)| folder.holds(&program.path)).max_by_key(|(_, folder)| normal(&folder.path).trim_end_matches('\\').len());
        folder.map_or((true, Why::System), |(idx, folder)| (folder.shows, Why::Folder(idx)))
    }

    /// Sets the marks of one move along the column, or takes them away with None. The answer gives the old marks for `restore`.
    pub fn mark(&mut self, paths: &[&str], shows: Option<bool>) -> Vec<(String, Option<bool>)> {
        paths.iter().map(|path| (path.to_string(), self.set_mark(path, shows))).collect()
    }

    /// Takes one `mark` back. It goes from the end, so a path that came two times gets its first state.
    pub fn restore(&mut self, before: &[(String, Option<bool>)]) {
        for (path, shows) in before.iter().rev() {
            self.set_mark(path, *shows);
        }
    }

    /// None takes the mark away, so the rules decide again. The answer is the old mark.
    pub fn set_mark(&mut self, path: &str, shows: Option<bool>) -> Option<bool> {
        let key = normal(path);
        let old = match shows {
            Some(shows) => self.marks.insert(key, Mark { path: path.to_string(), shows }),
            None => self.marks.remove(&key),
        };
        old.map(|mark| mark.shows)
    }

    pub fn short_names(&self, path: &str) -> &[String] {
        self.short_names.get(&normal(path)).map_or(&[], |entry| &entry.names)
    }

    /// Another program that has one of these short names: the name and the path of the program.
    pub fn short_name_taken(&self, path: &str, names: &[String]) -> Option<(&str, &str)> {
        let key = normal(path);
        let mut others = self.short_names.iter().filter(|(other, _)| **other != key).flat_map(|(_, entry)| entry.names.iter().map(|name| (name.as_str(), entry.path.as_str())));
        others.find(|(taken, _)| names.iter().any(|name| name.to_lowercase() == taken.to_lowercase()))
    }

    /// Gives a program these short names in place of the old ones. The caller looks first if another program has one of them.
    pub fn set_short_names(&mut self, path: &str, names: Vec<String>) {
        if names.is_empty() {
            self.short_names.remove(&normal(path));
        } else {
            self.short_names.insert(normal(path), ShortNames { path: path.to_string(), names });
        }
    }

    /// The places of the programs that change when this rule comes to the end of the list, or in the place of the rule `replaces`.
    pub fn preview(&self, rule: &Rule, replaces: Option<usize>, programs: &[Program]) -> Vec<usize> {
        let mut next = self.clone();
        match replaces.and_then(|idx| next.rules.get_mut(idx)) {
            Some(old) => *old = rule.clone(),
            None => next.rules.push(rule.clone()),
        }
        programs.iter().enumerate().filter(|(_, program)| self.decide(program).0 != next.decide(program).0).map(|(idx, _)| idx).collect()
    }

    /// The text of the file with the settings.
    pub fn text(&self) -> String {
        let folders = self.folders.iter().map(|folder| {
            let types = folder.types.iter().map(|kind| Json::Text(kind.clone())).collect();
            object([("path", Json::Text(folder.path.clone())), ("depth", Json::Number(f64::from(folder.depth))), ("types", Json::List(types)), ("show", Json::Bool(folder.shows))])
        });
        let rules = self.rules.iter().map(|rule| Json::Text(rule.text.clone()));
        let marks = self.marks.values().map(|mark| object([("path", Json::Text(mark.path.clone())), ("show", Json::Bool(mark.shows))]));
        let short_names = self.short_names.values().map(|entry| object([("path", Json::Text(entry.path.clone())), ("names", Json::List(entry.names.iter().map(|name| Json::Text(name.clone())).collect()))]));
        object([("folders", Json::List(folders.collect())), ("rules", Json::List(rules.collect())), ("marks", Json::List(marks.collect())), ("shortNames", Json::List(short_names.collect()))]).write_lines()
    }

    /// The settings of the file. A missing file has no folders and no rules.
    pub fn read(file: &Path) -> Result<Programs, String> {
        match std::fs::read_to_string(file) {
            Ok(text) => Programs::load(text.trim_start_matches('\u{FEFF}')),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(Programs::default()),
            Err(error) => Err(error.to_string()),
        }
    }

    /// A file with an error gives an error and no half list, so the caller does not write over the work of the user.
    pub fn load(text: &str) -> Result<Programs, String> {
        let json = Json::parse(text)?;
        if !matches!(json, Json::Object(_)) {
            return Err("the file is not an object".to_string());
        }
        let list = |name: &str| match json.get(name) {
            None => Ok(&[][..]),
            Some(value) => value.list().ok_or_else(|| format!("{name} is not a list")),
        };
        let path_of = |item: &Json| Some(item.text_of("path").to_string()).filter(|path| !path.is_empty()).ok_or("an entry has no path");
        let shows_of = |item: &Json| item.get("show").and_then(Json::bool).ok_or("an entry has no show");
        let mut programs = Programs::default();
        for item in list("folders")? {
            let types = item.get("types").and_then(Json::list).ok_or("a folder has no types")?;
            let types = types.iter().filter_map(Json::text).map(str::to_lowercase).collect();
            programs.folders.push(Folder { path: path_of(item)?, depth: item.number_of("depth").unwrap_or(0.0) as u32, types, shows: shows_of(item)? });
        }
        for item in list("rules")? {
            programs.rules.push(Rule::parse(item.text().ok_or("a rule is not a text")?)?);
        }
        for item in list("marks")? {
            programs.set_mark(&path_of(item)?, Some(shows_of(item)?));
        }
        for item in list("shortNames")? {
            let (path, names) = (path_of(item)?, item.get("names").and_then(Json::list).ok_or("an entry has no short names")?);
            let names = short_names_of(&names.iter().filter_map(Json::text).collect::<Vec<&str>>().join(" "))?;
            if let Some((name, other)) = programs.short_name_taken(&path, &names) {
                return Err(format!("the short name {name} is there two times, for {other} and for {path}"));
            }
            programs.set_short_names(&path, names);
        }
        Ok(programs)
    }
}

/// One list of the apps of the system and the programs of the folders. A file that came already, or that an app starts without arguments, does not come a second time.
pub fn join(system: Vec<Program>, found: Vec<Program>) -> Vec<Program> {
    let mut seen: HashSet<String> = system.iter().filter(|app| !app.has_arguments).map(|app| normal(app.file())).collect();
    let mut list = system;
    list.extend(found.into_iter().filter(|program| seen.insert(normal(&program.path))));
    list
}

/// The programs of one folder, in the order of their paths, and the folders that the system did not open.
/// It does not go into links to other folders, so a circle of links cannot stop it.
pub fn scan(folder: &Folder) -> (Vec<Program>, Vec<String>) {
    let (mut programs, mut closed) = (Vec::new(), Vec::new());
    scan_into(Path::new(&folder.path), folder.depth, &folder.types, &mut programs, &mut closed);
    programs.sort_by_cached_key(|program| normal(&program.path));
    (programs, closed)
}

fn scan_into(place: &Path, depth: u32, types: &[String], programs: &mut Vec<Program>, closed: &mut Vec<String>) {
    let Ok(entries) = std::fs::read_dir(place) else {
        closed.push(place.display().to_string());
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if kind.is_dir() {
            if depth > 0 {
                scan_into(&path, depth - 1, types, programs, closed);
            }
        } else if path.extension().is_some_and(|extension| types.contains(&extension.to_string_lossy().to_lowercase())) && path.is_file() {
            programs.push(Program::from_path(&path.display().to_string()));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn program(path: &str) -> Program {
        Program::from_path(path)
    }

    fn folder(path: &str, shows: bool) -> Folder {
        Folder { path: path.into(), depth: 2, types: vec!["exe".into()], shows }
    }

    fn fits(rule: &str, program: &Program) -> bool {
        Rule::parse(rule).unwrap().fits(program)
    }

    #[test]
    fn a_rule_knows_a_part_a_wildcard_and_an_expression() {
        let tool = Program { description: "Help Viewer".into(), ..program(r"C:\Tools\App\Unins000.exe") };
        assert!(fits("hide name:ins0", &tool) && !fits("hide name:help", &tool));
        assert!(fits("hide exe:unins*.exe", &tool) && !fits("hide exe:unins", &tool) && fits("hide exe:unins00?.exe", &tool));
        assert!(fits("hide path:/tools/", &tool) && fits(r"hide path:c:\*\app\*", &tool) && !fits(r"hide path:\app\*", &tool));
        assert!(fits(r"hide name~:^unins\d+$", &tool) && fits("hide description:viewer", &tool));
        assert!(fits(r"hide name:unins +path:\Tools\", &tool) && !fits(r"hide name:unins +path:\Games\", &tool));
        assert!(fits("hide name:notepad++", &program("notepad++.exe")) && fits("hide name:a +b", &program("a +b.exe")));
    }

    #[test]
    fn an_icon_that_nobody_read_does_not_hide_a_program() {
        let mut tool = program("a.exe");
        assert!(!fits("hide icon:none", &tool));
        tool.has_icon = Some(false);
        assert!(fits("hide icon:none", &tool));
    }

    #[test]
    fn a_rule_with_an_error_says_so() {
        for text in ["", "hide", "remove name:a", "hide help", "hide name:", "hide color:red", "hide icon:big", "hide name~:(a", "hide name:a +path:"] {
            assert!(Rule::parse(text).is_err(), "{text}");
        }
    }

    #[test]
    fn a_wildcard_goes_back_to_its_star() {
        assert!(fits_wildcard("*ab", "aab") && fits_wildcard("a*b*c", "axbxbc") && fits_wildcard("*", "") && fits_wildcard("п?и*", "привет"));
        assert!(!fits_wildcard("a*b", "abc") && !fits_wildcard("?", "") && !fits_wildcard("", "a"));
    }

    #[test]
    fn a_mark_is_stronger_than_a_rule_and_a_rule_than_a_folder() {
        let mut programs = Programs { folders: vec![folder(r"C:\Windows", false), folder(r"C:\Tools\", true)], ..Programs::default() };
        let (paint, help) = (program(r"C:\Windows\System32\mspaint.exe"), program(r"C:\Tools\help.exe"));
        assert_eq!(programs.decide(&paint), (false, Why::Folder(0)));
        assert_eq!(programs.decide(&help), (true, Why::Folder(1)));
        programs.rules = ["hide name:help", "show exe:mspaint.exe"].map(|text| Rule::parse(text).unwrap()).to_vec();
        assert_eq!(programs.decide(&paint), (true, Why::Rule(1)));
        assert_eq!(programs.decide(&help), (false, Why::Rule(0)));
        programs.rules.push(Rule::parse(r"hide path:\Windows\").unwrap());
        assert_eq!(programs.decide(&paint), (false, Why::Rule(2)), "the last rule decides");
        programs.mark(&["c:/windows/system32/MSPAINT.exe"], Some(true));
        assert_eq!(programs.decide(&paint), (true, Why::Mark));
    }

    #[test]
    fn details_are_read_only_where_they_decide() {
        let rules = |texts: &[&str]| Programs { rules: texts.iter().map(|text| Rule::parse(text).unwrap()).collect(), ..Programs::default() };
        let tool = program(r"C:\Tools\help.exe");
        assert!(!rules(&["hide name:help"]).wants_details(&tool));
        assert!(rules(&[r"hide icon:none +path:\Tools\"]).wants_details(&tool) && !rules(&[r"hide icon:none +path:\Games\"]).wants_details(&tool));
        assert!(!rules(&["hide description:viewer", "show name:help"]).wants_details(&tool), "a later rule decides");
        assert!(rules(&["show name:help", "hide description:viewer"]).wants_details(&tool));
        let mut marked = rules(&["hide icon:none"]);
        marked.set_mark(&tool.path, Some(true));
        assert!(!marked.wants_details(&tool));
    }

    #[test]
    fn the_inner_folder_decides_and_a_similar_name_is_another_folder() {
        let programs = Programs { folders: vec![folder(r"C:\Tools\Mine", true), folder(r"C:\Tools", false)], ..Programs::default() };
        assert_eq!(programs.decide(&program(r"C:\Tools\Mine\a.exe")), (true, Why::Folder(0)));
        assert_eq!(programs.decide(&program(r"C:\Tools\Mine2\a.exe")), (false, Why::Folder(1)));
        assert_eq!(programs.decide(&program(r"C:\Tools2\a.exe")), (true, Why::System));
    }

    #[test]
    fn one_move_along_the_column_goes_back_in_one_step() {
        let mut programs = Programs::default();
        programs.mark(&["a.exe"], Some(true));
        let before = programs.clone();
        let old = programs.mark(&["a.exe", "b.exe", "A.EXE"], Some(false));
        assert_eq!(programs.decide(&program("b.exe")), (false, Why::Mark));
        programs.restore(&old);
        assert_eq!(programs.decide(&program("a.exe")), before.decide(&program("a.exe")));
        assert_eq!(programs.decide(&program("b.exe")), (true, Why::System));
    }

    #[test]
    fn the_preview_counts_only_real_changes() {
        let mut programs = Programs { rules: vec![Rule::parse("hide name:help2").unwrap()], ..Programs::default() };
        programs.mark(&["help3.exe"], Some(true));
        let list = ["help1.exe", "help2.exe", "help3.exe", "paint.exe"].map(program);
        assert_eq!(programs.preview(&Rule::parse("hide name:help").unwrap(), None, &list), vec![0]);
        assert_eq!(programs.preview(&Rule::parse("hide name:paint").unwrap(), Some(0), &list), vec![1, 3], "help2 comes back");
    }

    #[test]
    fn the_file_keeps_everything_and_an_error_loads_nothing() {
        let mut programs = Programs { folders: vec![folder(r"C:\Мои программы", false)], rules: vec![Rule::parse(r#"hide name~:^(a|"b")"#).unwrap()], ..Programs::default() };
        programs.mark(&[r"C:\Tools\Paint.exe"], Some(false));
        programs.set_short_names(r"C:\Tools\Paint.exe", vec!["ps".into(), "краска".into()]);
        assert_eq!(Programs::load(&programs.text()).unwrap(), programs);
        assert_eq!(Programs::load("{}").unwrap(), Programs::default());
        for text in ["", "[]", r#"{"rules":["hide"]}"#, r#"{"rules":3}"#, r#"{"marks":[{"path":"a"}]}"#, r#"{"folders":[{"show":true,"types":[]}]}"#, r#"{"shortNames":[{"path":"a","names":["ps"]},{"path":"b","names":["PS"]}]}"#] {
            assert!(Programs::load(text).is_err(), "{text}");
        }
    }

    #[test]
    fn a_short_name_belongs_to_one_program() {
        assert_eq!(short_names_of(" ps, Photo;PS  x ").unwrap(), ["ps", "Photo", "x"]);
        assert!(short_names_of("").unwrap().is_empty() && short_names_of(&"a".repeat(21)).is_err() && short_names_of("1 2 3 4 5 6 7 8 9").is_err());
        let mut programs = Programs::default();
        programs.set_short_names(r"C:\a\Paint.exe", vec!["ps".into()]);
        assert_eq!(programs.short_names("c:/A/paint.exe"), ["ps"]);
        assert_eq!(programs.short_name_taken("b.exe", &["x".into(), "PS".into()]), Some(("ps", r"C:\a\Paint.exe")));
        assert_eq!(programs.short_name_taken(r"C:\a\PAINT.exe", &["ps".into()]), None, "its own name");
        programs.set_short_names(r"C:\a\Paint.exe", Vec::new());
        assert_eq!(programs, Programs::default());
    }

    #[test]
    fn a_file_that_an_app_starts_comes_once() {
        let app = |path: &str, has_arguments: bool| Program { target: r"C:\Windows\System32\cmd.exe".into(), has_arguments, ..program(path) };
        let file = program("c:/windows/system32/cmd.exe");
        assert_eq!(join(vec![app("Prompt", false)], vec![file.clone()]).len(), 1);
        assert_eq!(join(vec![app("Build tools", true)], vec![file.clone(), file]).len(), 2, "with arguments it is another program");
        assert!(fits("hide exe:cmd.exe", &app("Prompt", false)) && fits(r"hide path:\System32\", &app("Prompt", false)));
    }

    #[test]
    fn a_scan_keeps_the_depth_and_the_types() {
        let root = std::env::temp_dir().join(format!("haribol-programs-{}", std::process::id()));
        std::fs::create_dir_all(root.join("one/two")).unwrap();
        for file in ["b.EXE", "a.txt", "one/a.exe", "one/two/c.exe"] {
            std::fs::write(root.join(file), "").unwrap();
        }
        let mut place = folder(&root.display().to_string(), true);
        place.depth = 1;
        let (found, closed) = scan(&place);
        let names: Vec<&str> = found.iter().map(|program| program.name.as_str()).collect();
        assert_eq!((names, closed.len()), (vec!["b", "a"], 0));
        std::fs::remove_dir_all(&root).unwrap();
        assert_eq!(scan(&place).1.len(), 1, "a folder that is away is reported");
    }
}
