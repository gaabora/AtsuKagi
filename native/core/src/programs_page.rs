//! The settings page `Programs`: its calls, its state, and the file `programs.json` beside the config file.
//! The page names only rows, folders and rules that are here already. A new folder comes from the dialog of the backend, never from the page.
//! A backend reads the programs on a thread of its own: `wants_reading` gives the folders, `on_found` takes the answer. A file with an error is shown and never written over.

use crate::clipboard_files::write_whole;
use crate::json::{object, Json};
use crate::program_search::program_key;
use crate::programs::{normal, short_names_of, Folder, Program, Programs, Rule, Why};
use crate::search_use::SharedUse;
use crate::settings_page::{failure, success};
use std::collections::{HashMap, HashSet};
use std::io::ErrorKind;
use std::path::PathBuf;

const MOST_UNDO: usize = 50;
const DEEPEST: u32 = 9;
const DEFAULT_DEPTH: u32 = 2;
const DEFAULT_TYPES: [&str; 2] = ["exe", "lnk"];

/// The calls that `ProgramsPage::call` answers.
pub const CALLS: [&str; 9] = ["GetPrograms", "ReadPrograms", "MarkPrograms", "UndoProgramMarks", "SaveProgramRules", "PreviewProgramRule", "SaveProgramFolders", "SaveProgramShortNames", "ForgetProgramUse"];

/// What the backend found in one folder.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct FolderCount {
    pub path: String,
    pub programs: usize,
    /// The folders inside that the system did not open, or the folder itself.
    pub closed: usize,
}

/// One job for the backend. An answer with an old number does not count.
#[derive(Clone, Debug, PartialEq)]
pub struct Reading {
    pub number: u32,
    pub folders: Vec<Folder>,
    /// The programs with the details that are known, so they are not read again.
    pub known: Vec<Program>,
}

/// Only these parts of a folder need a new reading.
type Places = Vec<(String, u32, Vec<String>)>;

pub struct ProgramsPage {
    file: PathBuf,
    settings: Programs,
    /// The text of the file as it was read or written last. None: there is no file.
    known_text: Option<String>,
    problem: String,
    rows: Vec<Program>,
    counts: Vec<FolderCount>,
    /// Grows when the rows change, so the page gets them only when they are new.
    list: u32,
    undo: Vec<Vec<(String, Option<bool>)>>,
    /// The places of the last reading. None: nothing was read, or the user wants it again.
    read_places: Option<Places>,
    reading: u32,
    is_reading: bool,
    /// What the user chose in the search. The search changes it too.
    uses: SharedUse,
}

impl ProgramsPage {
    pub fn new(file: PathBuf, uses: SharedUse) -> ProgramsPage {
        let mut page = ProgramsPage { file, settings: Programs::default(), known_text: None, problem: String::new(), rows: Vec::new(), counts: Vec::new(), list: 0, undo: Vec::new(), read_places: None, reading: 0, is_reading: false, uses };
        page.refresh();
        page
    }

    /// Takes the file again when another program changed it.
    fn refresh(&mut self) {
        let text = match std::fs::read(&self.file) {
            Ok(bytes) => match String::from_utf8(bytes) {
                Ok(text) => Some(text),
                Err(_) => return self.problem = self.file_problem("it is not UTF-8 text"),
            },
            Err(error) if error.kind() == ErrorKind::NotFound => None,
            Err(error) => return self.problem = self.file_problem(&error.to_string()),
        };
        if text == self.known_text && self.problem.is_empty() {
            return;
        }
        match text.as_deref().map_or_else(|| Ok(Programs::default()), |text| Programs::load(text.trim_start_matches('\u{FEFF}'))) {
            Ok(settings) => {
                self.settings = settings;
                self.known_text = text;
                self.problem.clear();
            }
            Err(error) => self.problem = self.file_problem(&error),
        }
    }

    fn file_problem(&self, error: &str) -> String {
        format!("Cannot read {}: {error}. The file stays as it is. Correct it, or move it away to start again.", self.file.display())
    }

    fn change(&mut self, edit: impl FnOnce(&mut Programs) -> Result<(), String>) -> Result<(), String> {
        self.refresh();
        if !self.problem.is_empty() {
            return Err(self.problem.clone());
        }
        let mut next = self.settings.clone();
        edit(&mut next)?;
        if next != self.settings {
            let text = next.text();
            write_whole(&self.file, text.as_bytes())?;
            self.settings = next;
            self.known_text = Some(text);
        }
        Ok(())
    }

    /// The next job for the backend. The caller asks after each call.
    pub fn wants_reading(&mut self) -> Option<Reading> {
        let places: Places = self.settings.folders.iter().map(|folder| (folder.path.clone(), folder.depth, folder.types.clone())).collect();
        if !self.problem.is_empty() || self.read_places.as_ref() == Some(&places) {
            return None;
        }
        self.read_places = Some(places);
        self.reading += 1;
        // A reading that did not end has rows without details.
        let known = if self.is_reading { Vec::new() } else { self.rows.clone() };
        self.is_reading = true;
        Some(Reading { number: self.reading, folders: self.settings.folders.clone(), known })
    }

    /// The backend gives the names first and the details later. `is_last` ends the reading.
    pub fn on_found(&mut self, number: u32, rows: Vec<Program>, counts: Vec<FolderCount>, is_last: bool) {
        if number == self.reading {
            self.list += 1;
            self.rows = rows;
            self.counts = counts;
            self.is_reading = !is_last;
        }
    }

    pub fn has(&self, path: &str) -> bool {
        self.rows.iter().any(|program| program.path == path)
    }

    /// The user chose this folder in the dialog of the system.
    pub fn add_folder(&mut self, path: &str, known_list: &Json) -> Json {
        let changed = self.change(|settings| {
            if settings.folders.iter().any(|folder| normal(&folder.path) == normal(path)) {
                return Err(format!("{path} is in the list already."));
            }
            settings.folders.push(Folder { path: path.to_string(), depth: DEFAULT_DEPTH, types: DEFAULT_TYPES.map(String::from).to_vec(), shows: true });
            Ok(())
        });
        self.answer(changed, known_list)
    }

    /// The first argument of each call is the number of the rows that the page has, except for `PreviewProgramRule`.
    pub fn call(&mut self, name: &str, arguments: &[Json]) -> Json {
        let argument = |place: usize| arguments.get(place).unwrap_or(&Json::Null);
        let changed = match name {
            "GetPrograms" => {
                self.refresh();
                Ok(())
            }
            "ReadPrograms" => {
                self.refresh();
                self.read_places = None;
                self.rows.clear();
                self.list += 1;
                Ok(())
            }
            "MarkPrograms" => self.mark(argument(1), argument(2)),
            "UndoProgramMarks" => self.undo(),
            "SaveProgramRules" => rules_of(argument(1)).and_then(|rules| self.change(|settings| {
                settings.rules = rules;
                Ok(())
            })),
            "SaveProgramFolders" => self.save_folders(argument(1)),
            "SaveProgramShortNames" => self.save_short_names(argument(1).text().unwrap_or_default(), argument(2).text().unwrap_or_default()),
            // Without a path the use of all programs and actions goes away.
            "ForgetProgramUse" => {
                let key = argument(1).text().map(program_key);
                self.uses.change(|uses| uses.forget(key.as_deref()));
                Ok(())
            }
            "PreviewProgramRule" => return self.preview(argument(0).text().unwrap_or_default(), argument(1).number()),
            _ => return failure(&format!("{name} is not known")),
        };
        self.answer(changed, argument(0))
    }

    fn mark(&mut self, paths: &Json, shows: &Json) -> Result<(), String> {
        let paths: Vec<&str> = paths.list().unwrap_or_default().iter().filter_map(Json::text).collect();
        let known: HashSet<&str> = self.rows.iter().map(|program| program.path.as_str()).collect();
        if paths.is_empty() || paths.iter().any(|path| !known.contains(path)) {
            return Err("The list of the programs changed. Try again.".to_string());
        }
        let mut before = Vec::new();
        self.change(|settings| {
            before = settings.mark(&paths, shows.bool());
            Ok(())
        })?;
        self.undo.push(before);
        if self.undo.len() > MOST_UNDO {
            self.undo.remove(0);
        }
        Ok(())
    }

    fn undo(&mut self) -> Result<(), String> {
        let Some(before) = self.undo.last().cloned() else { return Ok(()) };
        self.change(|settings| {
            settings.restore(&before);
            Ok(())
        })?;
        self.undo.pop();
        Ok(())
    }

    /// A short name belongs to one program. One that only a program has that is not here any more goes to the new program.
    fn save_short_names(&mut self, path: &str, text: &str) -> Result<(), String> {
        if !self.has(path) {
            return Err("The list of the programs changed. Try again.".to_string());
        }
        let names = short_names_of(text)?;
        let known: HashMap<String, String> = self.rows.iter().map(|program| (normal(&program.path), program.name.clone())).collect();
        self.change(|settings| {
            while let Some((name, other)) = settings.short_name_taken(path, &names).map(|(name, other)| (name.to_string(), other.to_string())) {
                if let Some(program) = known.get(&normal(&other)) {
                    return Err(format!("{name} is a short name of {program} already ({other})."));
                }
                let rest = settings.short_names(&other).iter().filter(|old| **old != name).cloned().collect();
                settings.set_short_names(&other, rest);
            }
            settings.set_short_names(path, names);
            Ok(())
        })
    }

    /// The page can change and remove the folders of the list, but it cannot add one.
    fn save_folders(&mut self, folders: &Json) -> Result<(), String> {
        let folders = folders.list().ok_or("the folders are not a list")?;
        self.change(|settings| {
            settings.folders = folders.iter().map(|folder| {
                let path = folder.text_of("path");
                let types = types_of(folder.get("types").and_then(Json::list).unwrap_or_default())?;
                let old = settings.folders.iter().find(|old| old.path == path).ok_or_else(|| format!("{path} is not in the list."))?;
                let depth = folder.number_of("depth").map_or(old.depth, |depth| depth as u32).min(DEEPEST);
                Ok(Folder { path: old.path.clone(), depth, types, shows: folder.get("show").and_then(Json::bool).unwrap_or(old.shows) })
            }).collect::<Result<Vec<Folder>, String>>()?;
            Ok(())
        })
    }

    fn preview(&self, text: &str, replaces: Option<f64>) -> Json {
        match Rule::parse(text) {
            Ok(rule) => success(vec![("places", self.settings.preview(&rule, replaces.map(|place| place as usize), &self.rows).into_iter().map(|place| Json::from(place as u64)).collect::<Vec<Json>>().into())]),
            Err(problem) => failure(&problem),
        }
    }

    fn answer(&self, changed: Result<(), String>, known_list: &Json) -> Json {
        match changed {
            Ok(()) => self.state(known_list),
            Err(problem) => failure(&problem),
        }
    }

    fn state(&self, known_list: &Json) -> Json {
        let counts: HashMap<&str, &FolderCount> = self.counts.iter().map(|count| (count.path.as_str(), count)).collect();
        let folders: Vec<Json> = self.settings.folders.iter().map(|folder| {
            let count = counts.get(folder.path.as_str());
            let types: Vec<Json> = folder.types.iter().map(|kind| kind.as_str().into()).collect();
            object([("path", folder.path.as_str().into()), ("depth", folder.depth.into()), ("types", types.into()), ("show", folder.shows.into()), ("programs", count.map_or(Json::Null, |count| (count.programs as u64).into())), ("closed", (count.map_or(0, |count| count.closed) as u64).into())])
        }).collect();
        let rules: Vec<Json> = self.settings.rules.iter().map(|rule| rule.text.as_str().into()).collect();
        // One short list for each row, in the order of the rows: it shows, the kind of the reason, the place of the rule or the folder.
        let decisions: Vec<Json> = self.rows.iter().map(|program| {
            let (shows, why) = self.settings.decide(program);
            let (kind, place) = match why {
                Why::Mark => ("mark", 0),
                Why::Rule(place) => ("rule", place),
                Why::Folder(place) => ("folder", place),
                Why::System => ("system", 0),
            };
            Json::List(vec![shows.into(), kind.into(), (place as u64).into()])
        }).collect();
        // Only the programs that have short names, and the ones that the user chose in the search.
        let short_names = self.rows.iter().map(|program| (program.path.clone(), self.settings.short_names(&program.path))).filter(|(_, names)| !names.is_empty()).map(|(path, names)| (path, names.join(", ").into())).collect();
        let uses = self.uses.get();
        let counts = self.rows.iter().filter(|_| !uses.is_empty()).map(|program| (program.path.clone(), uses.count(&program_key(&program.path)))).filter(|(_, count)| *count > 0).map(|(path, count)| (path, count.into())).collect();
        let mut parts = vec![("shortNames", Json::Object(short_names)), ("uses", Json::Object(counts)), ("hasUse", (!uses.is_empty()).into()), ("list", self.list.into()), ("reading", self.is_reading.into()), ("problem", self.problem.as_str().into()), ("undo", (self.undo.len() as u64).into()), ("folders", folders.into()), ("rules", rules.into()), ("decisions", decisions.into())];
        if known_list.number() != Some(f64::from(self.list)) {
            let rows: Vec<Json> = self.rows.iter().map(|program| object([("path", program.path.as_str().into()), ("name", program.name.as_str().into()), ("description", program.description.as_str().into()), ("file", program.file().into())])).collect();
            parts.push(("rows", rows.into()));
        }
        success(parts)
    }
}

fn rules_of(rules: &Json) -> Result<Vec<Rule>, String> {
    let rules = rules.list().ok_or("the rules are not a list")?;
    rules.iter().enumerate().map(|(idx, rule)| Rule::parse(rule.text().unwrap_or_default()).map_err(|problem| format!("Rule {}: {problem}", idx + 1))).collect()
}

fn types_of(types: &[Json]) -> Result<Vec<String>, String> {
    let mut clean: Vec<String> = Vec::new();
    for kind in types.iter().filter_map(Json::text) {
        let kind = kind.trim().trim_start_matches("*.").trim_start_matches('.').to_lowercase();
        if kind.is_empty() || kind.chars().count() > 20 || !kind.chars().all(char::is_alphanumeric) {
            return Err(format!("\"{kind}\" is not a file type. Write for example exe, lnk."));
        }
        if !clean.contains(&kind) {
            clean.push(kind);
        }
    }
    if clean.is_empty() { Err("A folder needs a file type, for example exe.".to_string()) } else { Ok(clean) }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Place(PathBuf);

    impl Place {
        fn new(name: &str) -> Place {
            let folder = std::env::temp_dir().join(format!("haribol-programs-page-{name}-{}", std::process::id()));
            std::fs::create_dir_all(&folder).unwrap();
            Place(folder)
        }

        fn file(&self) -> PathBuf {
            self.0.join("programs.json")
        }
    }

    impl Drop for Place {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn list(json: &str) -> Json {
        Json::parse(json).unwrap()
    }

    fn page_with_rows(place: &Place) -> ProgramsPage {
        let mut page = ProgramsPage::new(place.file(), SharedUse::default());
        let reading = page.wants_reading().unwrap();
        page.on_found(reading.number, ["a.exe", "b.exe", "help.exe"].map(Program::from_path).to_vec(), Vec::new(), true);
        page
    }

    fn shown(answer: &Json) -> Vec<bool> {
        answer.get("decisions").and_then(Json::list).unwrap().iter().map(|entry| entry.list().unwrap()[0].bool().unwrap()).collect()
    }

    #[test]
    fn rows_come_once_and_an_old_reading_does_not_count() {
        let place = Place::new("rows");
        let mut page = ProgramsPage::new(place.file(), SharedUse::default());
        let first = page.wants_reading().unwrap();
        assert!(page.wants_reading().is_none());
        assert_eq!(page.call("GetPrograms", &[Json::Null]).get("reading"), Some(&true.into()));
        page.call("ReadPrograms", &[Json::Null]);
        let second = page.wants_reading().unwrap();
        page.on_found(first.number, vec![Program::from_path("old.exe")], Vec::new(), true);
        assert!(!page.has("old.exe"));
        page.on_found(second.number, vec![Program::from_path("new.exe")], Vec::new(), true);
        let answer = page.call("GetPrograms", &[Json::Null]);
        assert!(answer.get("rows").is_some() && answer.get("reading") == Some(&false.into()) && !place.file().exists());
        assert!(page.call("GetPrograms", &[answer.get("list").unwrap().clone()]).get("rows").is_none());
    }

    #[test]
    fn a_whole_move_of_marks_is_saved_and_goes_back() {
        let place = Place::new("marks");
        let mut page = page_with_rows(&place);
        page.call("MarkPrograms", &[Json::Null, list(r#"["b.exe"]"#), true.into()]);
        let answer = page.call("MarkPrograms", &[Json::Null, list(r#"["a.exe","b.exe"]"#), false.into()]);
        assert_eq!((shown(&answer), answer.number_of("undo")), (vec![false, false, true], Some(2.0)));
        assert_eq!(shown(&page_with_rows(&place).call("GetPrograms", &[])), [false, false, true]);
        let answer = page.call("UndoProgramMarks", &[]);
        assert_eq!(shown(&answer), [true, true, true]);
        assert_eq!(answer.get("decisions").and_then(Json::list).unwrap()[1].list().unwrap()[1], "mark".into(), "the older mark is back");
        let answer = page.call("MarkPrograms", &[Json::Null, list(r#"["b.exe"]"#), Json::Null]);
        assert_eq!(answer.get("decisions").and_then(Json::list).unwrap()[1].list().unwrap()[1], "system".into());
        assert!(page.call("MarkPrograms", &[Json::Null, list(r#"["C:\\other.exe"]"#), true.into()]).get("error").is_some());
    }

    #[test]
    fn rules_are_saved_together_or_not_at_all() {
        let place = Place::new("rules");
        let mut page = page_with_rows(&place);
        assert_eq!(page.call("PreviewProgramRule", &["hide name:help".into()]).get("places"), Some(&list("[2]")));
        assert!(page.call("PreviewProgramRule", &["hide help".into()]).get("error").is_some());
        assert_eq!(shown(&page.call("SaveProgramRules", &[Json::Null, list(r#"["hide name:help"]"#)])), [true, true, false]);
        assert_eq!(page.call("PreviewProgramRule", &["hide name:a".into(), 0.into()]).get("places"), Some(&list("[0,2]")));
        assert!(page.call("SaveProgramRules", &[Json::Null, list(r#"["show name:a","hide"]"#)]).text_of("error").starts_with("Rule 2: "));
        assert_eq!(page.settings.rules.len(), 1);
    }

    #[test]
    fn a_folder_comes_only_from_the_dialog() {
        let place = Place::new("folders");
        let mut page = page_with_rows(&place);
        assert!(page.call("SaveProgramFolders", &[Json::Null, list(r#"[{"path":"C:\\Tools","depth":1,"types":["exe"],"show":true}]"#)]).get("error").is_some());
        assert!(page.add_folder(r"C:\Tools", &Json::Null).get("error").is_none() && page.add_folder("c:/tools", &Json::Null).get("error").is_some());
        assert_eq!(page.wants_reading().unwrap().folders[0].types, ["exe", "lnk"]);
        page.call("SaveProgramFolders", &[Json::Null, list(r#"[{"path":"C:\\Tools","depth":2,"types":["exe","lnk"],"show":false}]"#)]);
        assert!(page.wants_reading().is_none(), "show and hide need no new reading");
        page.call("SaveProgramFolders", &[Json::Null, list(r#"[{"path":"C:\\Tools","depth":99,"types":["*.EXE",".exe","bat"],"show":false}]"#)]);
        assert_eq!(page.wants_reading().unwrap().folders, [Folder { path: r"C:\Tools".into(), depth: DEEPEST, types: vec!["exe".into(), "bat".into()], shows: false }]);
        assert!(page.call("SaveProgramFolders", &[Json::Null, list(r#"[{"path":"C:\\Tools","types":["e/x"]}]"#)]).get("error").is_some());
    }

    #[test]
    fn a_short_name_is_saved_with_its_program_and_the_other_owner_is_named() {
        let place = Place::new("short-names");
        std::fs::write(place.file(), r#"{"shortNames":[{"path":"gone.exe","names":["old","x"]}]}"#).unwrap();
        let mut page = page_with_rows(&place);
        let mut save = |path: &str, text: &str| page.call("SaveProgramShortNames", &[Json::Null, path.into(), text.into()]);
        assert_eq!(save("a.exe", " ps,photo ps").get("shortNames"), Some(&list(r#"{"a.exe":"ps, photo"}"#)));
        assert_eq!(save("b.exe", "PS").text_of("error"), "ps is a short name of a already (a.exe).");
        assert_eq!(save("b.exe", "old").get("shortNames"), Some(&list(r#"{"a.exe":"ps, photo","b.exe":"old"}"#)), "nobody uses it any more");
        assert_eq!(save("a.exe", "").get("shortNames"), Some(&list(r#"{"b.exe":"old"}"#)));
        assert!(save("other.exe", "y").get("error").is_some());
        assert_eq!((page.settings.short_names("gone.exe"), page_with_rows(&place).settings.short_names("b.exe")), (&["x".to_string()][..], &["old".to_string()][..]));
    }

    #[test]
    fn the_use_of_one_program_or_of_all_is_forgotten() {
        let place = Place::new("use");
        let mut page = page_with_rows(&place);
        let uses = page.uses.clone();
        ["program a.exe", "program a.exe", "program b.exe", "action Mute"].iter().for_each(|key| uses.change(|uses| uses.add(key, "x", 0)));
        assert_eq!(page.call("GetPrograms", &[]).get("uses"), Some(&list(r#"{"a.exe":2,"b.exe":1}"#)));
        assert_eq!(page.call("ForgetProgramUse", &[Json::Null, "a.exe".into()]).get("uses"), Some(&list(r#"{"b.exe":1}"#)));
        let answer = page.call("ForgetProgramUse", &[Json::Null, Json::Null]);
        assert!(answer.get("hasUse") == Some(&false.into()) && uses.get().is_empty() && !place.file().exists());
    }

    #[test]
    fn a_damaged_file_is_shown_and_never_written_over() {
        let place = Place::new("damaged");
        let mut page = page_with_rows(&place);
        std::fs::write(place.file(), "{\"rules\":[\"hide\"]}").unwrap();
        assert!(page.call("MarkPrograms", &[Json::Null, list(r#"["a.exe"]"#), true.into()]).text_of("error").contains("programs.json"));
        assert!(!page.call("GetPrograms", &[]).text_of("problem").is_empty());
        assert_eq!(std::fs::read_to_string(place.file()).unwrap(), "{\"rules\":[\"hide\"]}");
        // A change of another program is taken, not lost.
        std::fs::write(place.file(), "{\"rules\":[\"hide name:help\"]}").unwrap();
        assert_eq!(shown(&page.call("MarkPrograms", &[Json::Null, list(r#"["a.exe"]"#), false.into()])), [false, true, false]);
        assert_eq!((page.settings.rules.len(), page.problem.as_str()), (1, ""));
    }
}
