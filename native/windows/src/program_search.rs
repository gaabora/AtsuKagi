//! The Windows side of the program search in the overview (`haribol_core::program_search`). One thread reads the programs, another one the icons of the shown results, so neither the search nor the main loop waits for a disk.
//! Only programs whose description or icon decides a rule get these details read.

use crate::input::InputMessage;
use crate::programs::{icon_address, read_details, system_apps};
use haribol_core::log;
use haribol_core::program_search::{Choice, FoundAction, ProgramSearch};
use haribol_core::programs::{join, scan, Folder, Program, Programs};
use haribol_core::search_use::SharedUse;
use haribol_core::WindowId;
use haribol_core::json::Json;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::mpsc;
use std::time::{Duration, Instant, SystemTime};

const ICON_SIDE: i32 = 32;
/// The overview reads the programs again when it opens, but not more often than this.
const FRESH: Duration = Duration::from_secs(180);

/// What the threads tell the main thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ProgramNews {
    /// The programs that show.
    List(Vec<Program>),
    /// The icon of a result, as an address. Empty: it has none.
    Icon(u64, String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Order {
    /// The page `Programs` changed the rules, the marks or the folders.
    Settings,
    Read,
    /// Read everything, also the details that are known.
    ReadAll,
}

fn now() -> i64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64)
}

/// What the user chose in the search, from `program-use.json` beside this `programs.json`.
pub(crate) fn open_use(programs: &Path) -> SharedUse {
    SharedUse::open(programs.with_file_name("program-use.json"), now())
}

/// Tells the reading thread what to do. It never waits.
#[derive(Clone)]
pub struct ProgramReader {
    orders: mpsc::Sender<Order>,
    /// The page `Programs` shows the use and forgets it.
    pub(crate) uses: SharedUse,
}

impl ProgramReader {
    fn start(file: PathBuf, sender: mpsc::Sender<InputMessage>) -> ProgramReader {
        let uses = open_use(&file);
        let (orders, receiver) = mpsc::channel();
        std::thread::spawn(move || run(file, &receiver, &|programs| sender.send(InputMessage::Programs(ProgramNews::List(programs))).is_ok()));
        ProgramReader { orders, uses }
    }

    /// A call of the page `Programs` was done.
    pub(crate) fn after_call(&self, name: &str) {
        match name {
            "MarkPrograms" | "UndoProgramMarks" | "SaveProgramRules" | "SaveProgramFolders" | "AddProgramFolder" | "SaveProgramShortNames" => self.order(Order::Settings),
            "ReadPrograms" => self.order(Order::ReadAll),
            _ => {}
        }
    }

    fn order(&self, order: Order) {
        let _ = self.orders.send(order);
    }
}

struct Row {
    program: Program,
    has_details: bool,
}

fn read_rows(folders: &[Folder], old: Vec<Row>) -> Vec<Row> {
    let mut known: HashMap<String, Row> = old.into_iter().filter(|row| row.has_details).map(|row| (row.program.path.clone(), row)).collect();
    let apps = system_apps().unwrap_or_else(|problem| {
        log::warning("core", &problem);
        Vec::new()
    });
    let found = folders.iter().flat_map(|folder| scan(folder).0).collect();
    // A known app of the system can start another file now, so its details count only for the same file.
    join(apps, found).into_iter().map(|program| known.remove(&program.path).filter(|row| row.program.target == program.target).map_or(Row { program: program.clone(), has_details: false }, |row| Row { program: Program { description: row.program.description, has_icon: row.program.has_icon, ..program }, has_details: true })).collect()
}

fn shown_of(settings: &Programs, rows: &[Row]) -> Vec<Program> {
    rows.iter().filter(|row| (row.has_details || !settings.wants_details(&row.program)) && settings.decide(&row.program).0).map(|row| Program { short_names: settings.short_names(&row.program.path).to_vec(), ..row.program.clone() }).collect()
}

/// `publish` is false when nobody listens any more.
fn run(file: PathBuf, receiver: &mpsc::Receiver<Order>, publish: &dyn Fn(Vec<Program>) -> bool) {
    let (mut settings, mut rows, mut places) = (Programs::default(), Vec::new(), None);
    let (mut is_first, mut problem) = (true, String::new());
    let mut next = receiver.recv().ok();
    while let Some(order) = next.take() {
        // Orders that wait are done together.
        let order = receiver.try_iter().fold(order, Ord::max);
        match Programs::read(&file) {
            Ok(read) => {
                settings = read;
                problem.clear();
            }
            // The page shows the problem too. The old rules stay.
            Err(error) if error != problem => {
                log::warning("core", &format!("cannot read {} for the program search: {error}", file.display()));
                problem = error;
            }
            Err(_) => {}
        }
        let wanted: Vec<_> = settings.folders.iter().map(|folder| (folder.path.clone(), folder.depth, folder.types.clone())).collect();
        if order == Order::ReadAll {
            rows.clear();
        }
        if order != Order::Settings || places.as_ref() != Some(&wanted) {
            rows = read_rows(&settings.folders, rows);
            places = Some(wanted);
        }
        let missing: Vec<usize> = (0..rows.len()).filter(|place| !rows[*place].has_details && settings.wants_details(&rows[*place].program)).collect();
        // The first list comes at once. A later one waits for its details, so no program goes away for a moment.
        if (is_first || missing.is_empty()) && !publish(shown_of(&settings, &rows)) {
            return;
        }
        is_first = false;
        if !missing.is_empty() {
            for place in missing {
                next = receiver.try_recv().ok();
                if next.is_some() {
                    break;
                }
                read_details(&mut rows[place].program);
                rows[place].has_details = true;
            }
            if next.is_none() && !publish(shown_of(&settings, &rows)) {
                return;
            }
        }
        if next.is_none() {
            next = receiver.recv().ok();
        }
    }
}

/// Reads the icons of the newest results. Older ones that wait do not count any more.
fn run_icons(receiver: &mpsc::Receiver<Vec<(u64, String)>>, sender: &mpsc::Sender<InputMessage>) {
    let mut next = receiver.recv().ok();
    while let Some(wanted) = next.take() {
        let wanted = receiver.try_iter().last().unwrap_or(wanted);
        for (id, path) in wanted {
            let address = icon_address(&path, ICON_SIDE).unwrap_or_default();
            if sender.send(InputMessage::Programs(ProgramNews::Icon(id, address))).is_err() {
                return;
            }
            next = receiver.try_recv().ok();
            if next.is_some() {
                break;
            }
        }
        if next.is_none() {
            next = receiver.recv().ok();
        }
    }
}

/// The search in the main thread.
pub struct SearchHost {
    search: ProgramSearch,
    pub reader: ProgramReader,
    icons: mpsc::Sender<Vec<(u64, String)>>,
    /// The results whose icon the page has.
    known_icons: HashSet<u64>,
    read_at: Instant,
    /// The hotkeys and the actions are read again for each opening of the overview.
    pub needs_actions: bool,
    /// The last query of the page and its number.
    last: Option<(String, f64)>,
}

impl SearchHost {
    /// `file` is `programs.json`. The first reading starts now.
    pub fn start(file: PathBuf, sender: mpsc::Sender<InputMessage>) -> SearchHost {
        let reader = ProgramReader::start(file, sender.clone());
        reader.order(Order::Read);
        let (icons, receiver) = mpsc::channel();
        std::thread::spawn(move || run_icons(&receiver, &sender));
        SearchHost { search: ProgramSearch::new(reader.uses.clone()), reader, icons, known_icons: HashSet::new(), read_at: Instant::now(), needs_actions: true, last: None }
    }

    /// The overview opens.
    pub(crate) fn on_open(&mut self) {
        self.search.forget_shown();
        self.last = None;
        self.needs_actions = true;
        if self.read_at.elapsed() >= FRESH {
            self.read_at = Instant::now();
            self.reader.order(Order::Read);
        }
    }

    pub fn set_actions(&mut self, actions: Vec<FoundAction>) {
        self.search.set_actions(actions);
        self.needs_actions = false;
    }

    /// The answer for the page. The icons come later.
    pub(crate) fn find(&mut self, query: &str, number: f64, windows: &[(WindowId, String)]) -> Json {
        self.last = Some((query.to_string(), number));
        let answer = self.search.find(query, number, windows, now());
        let wanted: Vec<(u64, String)> = self.search.shown_programs().into_iter().filter(|(id, _)| !self.known_icons.contains(id)).collect();
        if !wanted.is_empty() {
            let _ = self.icons.send(wanted);
        }
        answer
    }

    /// A new list of programs. The answer is the query that the page has now.
    pub(crate) fn set_programs(&mut self, programs: Vec<Program>) -> Option<(String, f64)> {
        self.search.set_programs(programs);
        self.last.clone().filter(|(query, _)| !query.trim().is_empty())
    }

    pub(crate) fn has_icon(&mut self, id: u64) {
        self.known_icons.insert(id);
    }

    pub(crate) fn choose(&self, id: u64, is_new: bool, windows: &[(WindowId, String)]) -> Option<Choice> {
        self.search.choose(id, is_new, windows, now())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    /// Runs the reading thread for these orders in this thread. The answers are the lists.
    fn lists(settings: &str, orders: &[Order]) -> Vec<Vec<Program>> {
        let folder = std::env::temp_dir().join(format!("haribol-program-search-{}-{}", std::process::id(), orders.len() + settings.len()));
        std::fs::create_dir_all(&folder).unwrap();
        let file = folder.join("programs.json");
        std::fs::write(&file, settings).unwrap();
        let (sender, receiver) = mpsc::channel();
        orders.iter().for_each(|order| sender.send(*order).unwrap());
        drop(sender);
        let found = RefCell::new(Vec::new());
        run(file, &receiver, &|programs| {
            found.borrow_mut().push(programs);
            true
        });
        std::fs::remove_dir_all(&folder).unwrap();
        found.into_inner()
    }

    fn windows_folder(rules: &str) -> String {
        format!(r#"{{"folders":[{{"path":{},"depth":0,"types":["exe"],"show":true}}],"rules":[{rules}]}}"#, Json::from(std::env::var("WINDIR").unwrap()).write())
    }

    #[test]
    fn orders_that_wait_give_one_list_without_details() {
        let found = lists(&windows_folder(r#""hide exe:notepad.exe""#), &[Order::Settings, Order::Read]);
        assert_eq!(found.len(), 1);
        let has = |name: &str| found[0].iter().any(|program| program.path.to_lowercase().ends_with(&format!("\\{name}")));
        assert!(has("explorer.exe") && !has("notepad.exe"));
        assert!(found[0].iter().all(|program| program.has_icon.is_none() && program.description.is_empty()));
    }

    #[test]
    fn a_short_name_comes_with_its_program_but_does_not_show_a_hidden_one() {
        let windows = std::env::var("WINDIR").unwrap();
        let names = ["explorer.exe", "notepad.exe"].map(|file| format!(r#"{{"path":{},"names":["{}"]}}"#, Json::from(format!(r"{windows}\{file}")).write(), &file[..2]));
        let settings = windows_folder(r#""hide exe:notepad.exe""#).trim_end_matches('}').to_string() + &format!(r#","shortNames":[{}]}}"#, names.join(","));
        let found = lists(&settings, &[Order::Settings]);
        let named: Vec<&Program> = found[0].iter().filter(|program| !program.short_names.is_empty()).collect();
        assert!(named.len() == 1 && named[0].path.to_lowercase().ends_with("explorer.exe") && named[0].short_names == ["ex"]);
    }

    #[test]
    fn a_rule_about_the_icon_reads_the_details_after_the_first_list() {
        let found = lists(&windows_folder(r#""hide icon:none +path:\\explorer.exe""#), &[Order::Read]);
        let explorer = |list: &[Program]| list.iter().find(|program| program.path.to_lowercase().ends_with(r"windows\explorer.exe")).cloned();
        assert_eq!(found.len(), 2);
        assert!(explorer(&found[0]).is_none(), "nobody knows yet if it shows");
        assert_eq!(explorer(&found[1]).unwrap().has_icon, Some(true));
        assert!(found[1].iter().filter(|program| program.has_icon.is_some()).count() < 5, "only the programs of the rule are read");
    }
}
