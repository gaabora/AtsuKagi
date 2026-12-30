//! The log of the program: the console, the page `Logs` of the settings window, and with `LogToFile` a file for each run. It follows `includes/AKBase.ahk`.
//! Each part writes with `error`, `warning`, `notice`, `info` or `debug` and its source: the name of its plugin, `hotkeys` or `core`. Every thread may write.

use crate::config::Ini;
use crate::cron::{time_digits, time_text};
use crate::descriptions::GENERAL;
use crate::json::Json;
use std::collections::{HashMap, VecDeque};
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::SystemTime;

pub const ERROR: u8 = 0;
pub const WARNING: u8 = 1;
const NAMES: [&str; 6] = ["ERROR", "WARNING", "NOTICE", "INFO", "DEBUG", "TRACE"];
const HIGHEST_LEVEL: u8 = 5;
/// The level without `DebugLevel` in the config file, as the settings page shows it: only errors.
const DEFAULT_LEVEL: u8 = 0;
/// The page shows this many lines, and this many runs keep their file.
const LONGEST: usize = 500;
const KEPT_FILES: usize = 3;

struct Entry {
    id: i64,
    time: i64,
    level: u8,
    source: String,
    text: String,
}

impl Entry {
    fn json(&self) -> Json {
        let mut fields = vec![("id", Json::from(self.id as f64)), ("time", time_text(self.time).into()), ("level", self.level.into()), ("text", self.text.as_str().into()), ("source", self.source.as_str().into())];
        // A problem leads to the page where the user can change something.
        if self.level <= WARNING && self.source != "core" {
            let page = if self.source == "hotkeys" { self.source.clone() } else { format!("plugin-{}", self.source) };
            fields.push(("settingRef", crate::json::object([("page", page.into())])));
        }
        Json::Object(fields.into_iter().map(|(name, value)| (name.to_string(), value)).collect())
    }

    fn line(&self) -> String {
        format!("{} {} [{}] {}\r\n", time_text(self.time), NAMES[usize::from(self.level)], self.source, self.text)
    }
}

struct Log {
    level: u8,
    /// The own levels of plugins, by the name in lower case.
    levels: HashMap<String, u8>,
    entries: VecDeque<Entry>,
    next_id: i64,
    file: Option<File>,
    /// Seconds from 1970-01-01 on the clock of the user.
    clock: fn() -> i64,
    has_new_problems: bool,
}

fn world_clock() -> i64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64)
}

impl Default for Log {
    fn default() -> Log {
        Log { level: HIGHEST_LEVEL, levels: HashMap::new(), entries: VecDeque::new(), next_id: 0, file: None, clock: world_clock, has_new_problems: false }
    }
}

impl Log {
    fn write(&mut self, level: u8, source: &str, text: &str) {
        if level > self.levels.get(&source.to_lowercase()).copied().unwrap_or(self.level) {
            return;
        }
        let entry = Entry { id: self.next_id, time: (self.clock)(), level, source: source.to_string(), text: text.to_string() };
        self.next_id += 1;
        if let Some(file) = &mut self.file {
            let _ = file.write_all(entry.line().as_bytes());
        }
        self.entries.push_back(entry);
        if self.entries.len() > LONGEST {
            self.entries.pop_front();
        }
    }

    /// Reads the levels and the switch of the file. `folder`: where the files are, None for a run without a file.
    fn configure(&mut self, ini: &Ini, folder: Option<&Path>) {
        let level_of = |text: &str| text.trim().parse::<u8>().ok().filter(|level| *level <= HIGHEST_LEVEL);
        self.level = ini.get(GENERAL, "DebugLevel").and_then(level_of).unwrap_or(DEFAULT_LEVEL);
        self.levels = ini.section("PLUGIN_DEBUG").iter().filter_map(|(plugin, text)| Some((plugin.to_lowercase(), level_of(text)?))).collect();
        match folder.filter(|_| ini.get(GENERAL, "LogToFile").is_some_and(crate::options::is_on_text)) {
            None => self.file = None,
            Some(folder) if self.file.is_none() => self.open(folder),
            Some(_) => {}
        }
    }

    fn open(&mut self, folder: &Path) {
        let digits = time_digits((self.clock)());
        let name = format!("haribol-{}-{}-{}_{}-{}-{}.log", &digits[..4], &digits[4..6], &digits[6..8], &digits[8..10], &digits[10..12], &digits[12..]);
        let _ = fs::create_dir_all(folder);
        match File::options().create(true).append(true).open(folder.join(name)) {
            Ok(file) => self.file = Some(file),
            Err(error) => return self.write(WARNING, "core", &format!("The log file cannot be opened in {}: {error}", folder.display())),
        }
        // The start time in the name sorts the files by age.
        let is_log = |path: &PathBuf| path.file_name().is_some_and(|name| name.to_string_lossy().starts_with("haribol-")) && path.extension().is_some_and(|ending| ending == "log");
        let mut files: Vec<PathBuf> = fs::read_dir(folder).into_iter().flatten().flatten().map(|entry| entry.path()).filter(is_log).collect();
        files.sort();
        for old in files.iter().rev().skip(KEPT_FILES) {
            let _ = fs::remove_file(old);
        }
        // The lines from before the config was read.
        let lines: String = self.entries.iter().map(Entry::line).collect();
        if let Some(file) = &mut self.file {
            let _ = file.write_all(lines.as_bytes());
        }
    }

    fn since(&self, id: i64) -> (Vec<Json>, i64) {
        (self.entries.iter().filter(|entry| entry.id > id).map(Entry::json).collect(), self.next_id - 1)
    }
}

fn shared() -> MutexGuard<'static, Log> {
    static LOG: OnceLock<Mutex<Log>> = OnceLock::new();
    LOG.get_or_init(Mutex::default).lock().unwrap_or_else(PoisonError::into_inner)
}

fn write(level: u8, source: &str, text: &str) {
    let text = crate::speech::hide_spoken_text(text);
    if level <= WARNING {
        eprintln!("{source}: {text}");
    } else {
        println!("{source}: {text}");
    }
    shared().write(level, source, text);
}

pub fn error(source: &str, text: &str) {
    write(ERROR, source, text);
}

pub fn warning(source: &str, text: &str) {
    write(WARNING, source, text);
}

pub fn notice(source: &str, text: &str) {
    write(2, source, text);
}

pub fn info(source: &str, text: &str) {
    write(3, source, text);
}

/// A line for each key press would fill the console, so this level goes only to the page and to the file.
pub fn debug(source: &str, text: &str) {
    shared().write(4, source, text);
}

/// Lines get the time of this clock.
pub fn set_clock(clock: fn() -> i64) {
    shared().clock = clock;
}

/// The config was read. `folder`: where `LogToFile` writes, None for a run that must not write a file.
pub fn configure(ini: &Ini, folder: Option<&Path>) {
    shared().configure(ini, folder);
}

/// The lines after the one with this number for the page, and the number of the newest line. -1: all lines.
pub fn since(id: i64) -> (Vec<Json>, i64) {
    shared().since(id)
}

pub fn clear() {
    shared().entries.clear();
}

/// The hotkeys were read. The settings window opens one time with their problems.
pub fn set_problems(has_problems: bool) {
    shared().has_new_problems = has_problems;
}

pub fn take_problems() -> bool {
    std::mem::take(&mut shared().has_new_problems)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cron::time_of;

    fn log() -> Log {
        Log { clock: || time_of((2026, 12, 27), 14, 5, 9), ..Log::default() }
    }

    fn texts(log: &Log) -> Vec<&str> {
        log.entries.iter().map(|entry| entry.text.as_str()).collect()
    }

    #[test]
    fn a_line_has_the_fields_that_the_page_reads() {
        let mut log = log();
        log.write(3, "core", "one");
        log.write(1, "hotkeys", "two");
        log.write(0, "WinDrag", "three");
        let (lines, last) = log.since(-1);
        assert_eq!((lines[0].write().as_str(), last), ("{\"id\":0,\"time\":\"2026-12-27 14:05:09\",\"level\":3,\"text\":\"one\",\"source\":\"core\"}", 2));
        assert_eq!(lines[1..].iter().map(|line| line.get("settingRef").unwrap().text_of("page")).collect::<Vec<_>>(), ["hotkeys", "plugin-WinDrag"]);
        assert_eq!((log.since(1).0.len(), log.since(2).0.len()), (1, 0));
    }

    #[test]
    fn a_plugin_can_have_its_own_level() {
        let mut log = log();
        log.configure(&Ini::parse("[GENERAL]\nDebugLevel=1\n[PLUGIN_DEBUG]\nWinDrag=4\nWorkspaces=9\n"), None);
        for source in ["core", "windrag", "Workspaces"] {
            log.write(3, source, source);
        }
        log.write(1, "core", "problem");
        assert_eq!(texts(&log), ["windrag", "problem"]);
        log.configure(&Ini::parse(""), None);
        assert_eq!((log.level, log.levels.len()), (DEFAULT_LEVEL, 0));
        let descriptions = crate::descriptions::Descriptions::read(&Default::default()).unwrap();
        assert_eq!(descriptions.field(GENERAL, "DebugLevel").unwrap().number_of("default"), Some(f64::from(DEFAULT_LEVEL)));
    }

    #[test]
    fn only_the_newest_lines_stay() {
        let mut log = log();
        for number in 0..LONGEST + 5 {
            log.write(3, "core", &number.to_string());
        }
        assert_eq!((log.entries.len(), log.entries[0].id, log.since(-1).1), (LONGEST, 5, LONGEST as i64 + 4));
    }

    #[test]
    fn the_file_has_the_early_lines_and_three_files_stay() {
        let folder = std::env::temp_dir().join(format!("haribol-log-test-{}", std::process::id()));
        fs::create_dir_all(&folder).unwrap();
        for name in ["haribol-2026-01-01_00-00-00.log", "haribol-2026-01-02_00-00-00.log", "haribol-2026-01-03_00-00-00.log", "other.log"] {
            fs::write(folder.join(name), "old").unwrap();
        }
        let mut log = log();
        log.write(1, "core", "early");
        let on = Ini::parse("[GENERAL]\nLogToFile=1\nDebugLevel=3\n");
        log.configure(&on, None);
        assert!(log.file.is_none());
        log.configure(&on, Some(&folder));
        log.configure(&on, Some(&folder));
        log.write(3, "WinDrag", "поздно");
        log.configure(&Ini::parse(""), Some(&folder));
        log.write(3, "core", "after the end");
        let mut names: Vec<String> = fs::read_dir(&folder).unwrap().flatten().map(|entry| entry.file_name().to_string_lossy().into_owned()).collect();
        names.sort();
        let text = fs::read_to_string(folder.join("haribol-2026-12-27_14-05-09.log")).unwrap();
        fs::remove_dir_all(&folder).unwrap();
        assert_eq!(names, ["haribol-2026-01-02_00-00-00.log", "haribol-2026-01-03_00-00-00.log", "haribol-2026-12-27_14-05-09.log", "other.log"]);
        assert_eq!(text, "2026-12-27 14:05:09 WARNING [core] early\r\n2026-12-27 14:05:09 INFO [WinDrag] поздно\r\n");
    }
}
