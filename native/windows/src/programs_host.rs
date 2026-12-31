//! The Windows side of the settings page `Programs` (`haribol_core::programs_page`). One thread owns the page, its file and its answers, so the main loop never waits for it.
//! The reading of the folders, the icons and the folder dialog have threads of their own. All of it only reads, except for `programs.json` and the use of the search.

use crate::api::Hwnd;
use crate::page_window::PagePoster;
use crate::program_search::{open_use, ProgramReader};
use crate::programs::{icon_address, read_details, system_apps};
use crate::quick_panel::browse_folder;
use haribol_core::json::Json;
use haribol_core::log;
use haribol_core::programs::{join, scan, Program};
use haribol_core::programs_page::{FolderCount, ProgramsPage, Reading, CALLS};
use haribol_core::search_use::SharedUse;
use haribol_core::settings_page::success;
use haribol_core::settings_window::reply;
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{mpsc, Arc};

const ICON_SIDE: i32 = 32;

enum Order {
    Call { name: String, arguments: Vec<Json>, id: f64, poster: PagePoster, owner: Hwnd },
    FolderPicked { path: Option<String>, arguments: Vec<Json>, id: f64, poster: PagePoster },
    Found { number: u32, programs: Vec<Program>, counts: Vec<FolderCount>, is_last: bool },
    End,
}

pub(crate) fn is_programs_call(name: &str) -> bool {
    CALLS.contains(&name) || matches!(name, "AddProgramFolder" | "GetProgramIcons")
}

/// The thread of the page. Orders that wait are done before it ends.
pub(crate) struct ProgramsHost {
    orders: mpsc::Sender<Order>,
}

impl ProgramsHost {
    /// `search` hears of each change.
    pub(crate) fn start(file: PathBuf, search: Option<ProgramReader>) -> ProgramsHost {
        let (orders, receiver) = mpsc::channel();
        let sender = orders.clone();
        std::thread::spawn(move || {
            let uses: SharedUse = search.as_ref().map_or_else(|| open_use(&file), |search| search.uses.clone());
            run(ProgramsPage::new(file, uses), &receiver, &sender, search.as_ref());
        });
        ProgramsHost { orders }
    }

    /// The answer goes to the page later.
    pub(crate) fn call(&self, name: &str, arguments: &[Json], id: f64, poster: PagePoster, owner: Hwnd) {
        let _ = self.orders.send(Order::Call { name: name.to_string(), arguments: arguments.to_vec(), id, poster, owner });
    }
}

impl Drop for ProgramsHost {
    fn drop(&mut self) {
        let _ = self.orders.send(Order::End);
    }
}

fn run(mut page: ProgramsPage, receiver: &mpsc::Receiver<Order>, sender: &mpsc::Sender<Order>, search: Option<&ProgramReader>) {
    let tell = |name: &str, answer: &Json| if let Some(search) = search.filter(|_| answer.get("error").is_none()) {
        search.after_call(name);
    };
    // The number of the reading that counts. Another number ends an old reading early.
    let current = Arc::new(AtomicU32::new(0));
    for order in receiver {
        // A new reading starts before the answer, so the answer says that the page is reading.
        match order {
            Order::Call { name, arguments, id, poster, owner } => match name.as_str() {
                "AddProgramFolder" => {
                    let sender = sender.clone();
                    std::thread::spawn(move || {
                        let path = browse_folder(owner, "Add a folder with programs");
                        let _ = sender.send(Order::FolderPicked { path, arguments, id, poster });
                    });
                }
                "GetProgramIcons" => {
                    let wanted = arguments.first().and_then(Json::list).unwrap_or_default();
                    let paths: Vec<String> = wanted.iter().filter_map(Json::text).filter(|path| page.has(path)).map(str::to_string).collect();
                    std::thread::spawn(move || {
                        let icons = paths.into_iter().map(|path| {
                            let icon = icon_address(&path, ICON_SIDE).unwrap_or_default();
                            (path, icon.into())
                        }).collect();
                        poster.post(&reply(id, success(vec![("icons", Json::Object(icons))])));
                    });
                }
                _ => {
                    let mut answer = page.call(&name, &arguments);
                    tell(&name, &answer);
                    if start_reading(&mut page, &current, sender) && answer.get("error").is_none() {
                        answer = page.call("GetPrograms", &arguments);
                    }
                    poster.post(&reply(id, answer));
                }
            },
            Order::FolderPicked { path, arguments, id, poster } => {
                let known_list = arguments.first().unwrap_or(&Json::Null);
                let mut answer = match path {
                    Some(path) => page.add_folder(&path, known_list),
                    None => page.call("GetPrograms", &arguments),
                };
                tell("AddProgramFolder", &answer);
                if start_reading(&mut page, &current, sender) && answer.get("error").is_none() {
                    answer = page.call("GetPrograms", &arguments);
                }
                poster.post(&reply(id, answer));
            }
            Order::Found { number, programs, counts, is_last } => page.on_found(number, programs, counts, is_last),
            Order::End => break,
        }
    }
    current.store(0, Ordering::Relaxed);
}

/// True when a new reading started.
fn start_reading(page: &mut ProgramsPage, current: &Arc<AtomicU32>, sender: &mpsc::Sender<Order>) -> bool {
    let Some(reading) = page.wants_reading() else { return false };
    current.store(reading.number, Ordering::Relaxed);
    let (current, sender) = (current.clone(), sender.clone());
    std::thread::spawn(move || read(reading, &current, &sender));
    true
}

fn read(reading: Reading, current: &AtomicU32, sender: &mpsc::Sender<Order>) {
    let number = reading.number;
    let is_old = || current.load(Ordering::Relaxed) != number;
    let apps = system_apps().unwrap_or_else(|problem| {
        log::warning("core", &problem);
        Vec::new()
    });
    let (mut found, mut counts) = (Vec::new(), Vec::new());
    for folder in &reading.folders {
        if is_old() {
            return;
        }
        let (programs, closed) = scan(folder);
        counts.push(FolderCount { path: folder.path.clone(), programs: programs.len(), closed: closed.len() });
        found.extend(programs);
    }
    let known: HashMap<String, Program> = reading.known.into_iter().map(|program| (program.path.clone(), program)).collect();
    // A known app of the system can start another file now, so its details count only for the same file.
    let details = |program: &Program| known.get(&program.path).filter(|old| old.target == program.target);
    let mut programs = join(apps, found);
    for program in &mut programs {
        if let Some(old) = details(program) {
            (program.description, program.has_icon) = (old.description.clone(), old.has_icon);
        }
    }
    if sender.send(Order::Found { number, programs: programs.clone(), counts: counts.clone(), is_last: false }).is_err() {
        return;
    }
    for program in &mut programs {
        if is_old() {
            return;
        }
        if details(program).is_none() {
            read_details(program);
        }
    }
    let _ = sender.send(Order::Found { number, programs, counts, is_last: true });
}

#[cfg(test)]
mod tests {
    use super::*;
    use haribol_core::programs::Folder;

    #[test]
    fn a_reading_gives_the_names_first_and_the_details_later() {
        let folder = Folder { path: std::env::var("WINDIR").unwrap(), depth: 0, types: vec!["exe".into()], shows: true };
        let (sender, receiver) = mpsc::channel();
        read(Reading { number: 1, folders: vec![folder.clone()], known: Vec::new() }, &AtomicU32::new(1), &sender);
        let answers: Vec<(Vec<Program>, Vec<FolderCount>, bool)> = receiver.try_iter().filter_map(|order| match order {
            Order::Found { programs, counts, is_last, .. } => Some((programs, counts, is_last)),
            _ => None,
        }).collect();
        assert_eq!(answers.iter().map(|answer| answer.2).collect::<Vec<bool>>(), [false, true]);
        assert!(answers[0].0.len() == answers[1].0.len() && answers[0].1[0].programs > 0);
        assert!(answers[0].0.iter().all(|program| program.has_icon.is_none()) && answers[1].0.iter().any(|program| program.has_icon.is_some()));
        // Nobody waits for an old reading.
        read(Reading { number: 1, folders: vec![folder], known: Vec::new() }, &AtomicU32::new(2), &sender);
        assert_eq!(receiver.try_iter().count(), 0);
    }

    #[test]
    fn the_calls_of_this_page_are_known() {
        assert!(is_programs_call("GetPrograms") && is_programs_call("AddProgramFolder") && !is_programs_call("GetAutomations"));
    }
}
