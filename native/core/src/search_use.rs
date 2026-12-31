//! What the user chose in the search of the overview: which result, how often, when, and for which typed text. The search puts the used results first.
//! It is kept in `program-use.json` beside `programs.json` and stays on this computer. Each function gets the time in seconds, so a test needs no clock.
//! A damaged file never stops the search: a copy of it is kept, and the use starts empty.

use crate::clipboard_files::write_whole;
use crate::json::{object, Json};
use crate::log;
use std::collections::BTreeMap;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};
use std::sync::{mpsc, Arc, Mutex, MutexGuard, PoisonError};

/// After this time a choice counts half.
const HALF_LIFE: f64 = 60.0 * 86_400.0;
/// The most results and the most texts of one result that are kept.
const MOST_RESULTS: usize = 500;
const MOST_TEXTS: usize = 12;
/// A longer text is not kept with the choice.
const LONGEST_TEXT: usize = 60;
/// So many choices for one text make a result the answer to this text.
const LEARNED_CHOICES: u32 = 3;
/// A learned text whose choices count less than this is old, and the match decides again.
const LEAST_LEARNED: f64 = 1.0;
/// So many choices give half of the most points that the use without the typed text can get, which is 1.
const HALF_POINTS: f64 = 8.0;

/// Choices that fade with time.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Times {
    count: u32,
    /// The points at the time `last`.
    points: f64,
    last: i64,
}

impl Times {
    /// A clock that went back does not make a choice stronger.
    fn points_at(&self, now: i64) -> f64 {
        self.points * 0.5f64.powf((now - self.last).max(0) as f64 / HALF_LIFE)
    }

    fn add(&mut self, now: i64) {
        *self = Times { count: self.count.saturating_add(1), points: self.points_at(now) + 1.0, last: now };
    }

    /// The entry of the file: its name and its choices.
    fn json(&self, name: &str, value: &str, texts: Option<Json>) -> Json {
        let Json::Object(mut fields) = object([(name, value.into()), ("count", self.count.into()), ("points", self.points.into()), ("last", (self.last as f64).into())]) else { return Json::Null };
        fields.extend(texts.map(|texts| ("texts".to_string(), texts)));
        Json::Object(fields)
    }

    fn load(item: &Json) -> Result<Times, String> {
        let number = |name: &str| item.number_of(name).filter(|number| number.is_finite() && *number >= 0.0).ok_or_else(|| format!("an entry has no {name}"));
        Ok(Times { count: number("count")? as u32, points: number("points")?, last: number("last")? as i64 })
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
struct Used {
    all: Times,
    texts: BTreeMap<String, Times>,
}

/// The use of all results. A result has a key, see `ProgramSearch`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SearchUse {
    results: BTreeMap<String, Used>,
}

impl SearchUse {
    /// The user chose this result for this text.
    pub fn add(&mut self, key: &str, text: &str, now: i64) {
        let used = self.results.entry(key.to_string()).or_default();
        used.all.add(now);
        if !text.is_empty() && text.chars().count() <= LONGEST_TEXT {
            used.texts.entry(text.to_string()).or_default().add(now);
            keep_strongest(&mut used.texts, MOST_TEXTS, text, |times| times.points_at(now));
        }
        keep_strongest(&mut self.results, MOST_RESULTS, key, |used| used.all.points_at(now));
    }

    /// The points of a result for this text. One new choice for the same text is worth more than all choices for other texts.
    pub fn points(&self, key: &str, text: &str, now: i64) -> f64 {
        self.results.get(key).map_or(0.0, |used| {
            let all = used.all.points_at(now);
            used.texts.get(text).map_or(0.0, |times| times.points_at(now)) + all / (all + HALF_POINTS)
        })
    }

    /// True when the user chose this result several times for exactly this text, and not too long ago.
    pub fn is_learned(&self, key: &str, text: &str, now: i64) -> bool {
        self.results.get(key).and_then(|used| used.texts.get(text)).is_some_and(|times| times.count >= LEARNED_CHOICES && times.points_at(now) >= LEAST_LEARNED)
    }

    /// How often the user chose this result.
    pub fn count(&self, key: &str) -> u32 {
        self.results.get(key).map_or(0, |used| used.all.count)
    }

    pub fn is_empty(&self) -> bool {
        self.results.is_empty()
    }

    /// None forgets everything.
    pub fn forget(&mut self, key: Option<&str>) {
        match key {
            Some(key) => drop(self.results.remove(key)),
            None => self.results.clear(),
        }
    }

    fn text(&self) -> String {
        let results = self.results.iter().map(|(key, used)| {
            let texts = used.texts.iter().map(|(text, times)| times.json("text", text, None)).collect();
            used.all.json("key", key, Some(Json::List(texts)))
        });
        object([("results", Json::List(results.collect()))]).write_lines()
    }

    fn load(text: &str) -> Result<SearchUse, String> {
        let json = Json::parse(text)?;
        let mut uses = SearchUse::default();
        for item in json.get("results").and_then(Json::list).ok_or("the file has no results")? {
            let texts = item.get("texts").and_then(Json::list).ok_or("a result has no texts")?;
            let texts = texts.iter().map(|entry| Ok((entry.text_of("text").to_string(), Times::load(entry)?))).collect::<Result<_, String>>()?;
            uses.results.insert(item.text_of("key").to_string(), Used { all: Times::load(item)?, texts });
        }
        Ok(uses)
    }
}

/// Takes the weakest entry away while there are too many, but never the newest one.
fn keep_strongest<Value>(entries: &mut BTreeMap<String, Value>, most: usize, newest: &str, points: impl Fn(&Value) -> f64) {
    while entries.len() > most {
        let weakest = entries.iter().filter(|(key, _)| *key != newest).min_by(|first, second| points(first.1).total_cmp(&points(second.1))).map(|(key, _)| key.clone());
        let Some(weakest) = weakest else { return };
        entries.remove(&weakest);
    }
}

/// The use for the search and the settings page together. A change is written on a thread of its own, so nobody waits for the disk. The default one has no file.
#[derive(Clone, Default)]
pub struct SharedUse {
    uses: Arc<Mutex<SearchUse>>,
    writer: Option<mpsc::Sender<()>>,
}

impl SharedUse {
    /// `now` names the copy of a damaged file.
    pub fn open(file: PathBuf, now: i64) -> SharedUse {
        let (uses, can_write) = read(&file, now);
        let uses = Arc::new(Mutex::new(uses));
        let writer = can_write.then(|| {
            let (orders, receiver) = mpsc::channel();
            let uses = uses.clone();
            std::thread::spawn(move || write_changes(&file, &uses, &receiver));
            orders
        });
        SharedUse { uses, writer }
    }

    pub fn get(&self) -> MutexGuard<'_, SearchUse> {
        self.uses.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn change(&self, edit: impl FnOnce(&mut SearchUse)) {
        edit(&mut self.get());
        if let Some(writer) = &self.writer {
            let _ = writer.send(());
        }
    }
}

fn write_changes(file: &Path, uses: &Mutex<SearchUse>, receiver: &mpsc::Receiver<()>) {
    while receiver.recv().is_ok() {
        // Changes that wait are written together.
        receiver.try_iter().for_each(drop);
        let text = uses.lock().unwrap_or_else(PoisonError::into_inner).text();
        if let Err(problem) = write_whole(file, text.as_bytes()) {
            log::warning("core", &format!("the use of the program search is not saved: {problem}"));
        }
    }
}

/// The use in the file, and if the file may be written. It may not when it cannot be read, or when no copy of a damaged one could be made.
fn read(file: &Path, now: i64) -> (SearchUse, bool) {
    let problem = match std::fs::read(file) {
        Ok(bytes) => match String::from_utf8(bytes).map_err(|_| "it is not UTF-8 text".to_string()).and_then(|text| SearchUse::load(&text)) {
            Ok(uses) => return (uses, true),
            Err(problem) => problem,
        },
        Err(error) if error.kind() == ErrorKind::NotFound => return (SearchUse::default(), true),
        Err(error) => {
            log::warning("core", &format!("cannot read {}: {error}. The search starts without the use and does not save it.", file.display()));
            return (SearchUse::default(), false);
        }
    };
    let copy = file.with_extension(format!("json.damaged-{now}"));
    let copied = std::fs::copy(file, &copy);
    log::warning("core", &format!("{} is damaged: {problem}. The use starts empty. {}", file.display(), match &copied {
        Ok(_) => format!("The old file is kept as {}.", copy.display()),
        Err(error) => format!("No copy could be made ({error}), so nothing is saved."),
    }));
    (SearchUse::default(), copied.is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    const DAY: i64 = 86_400;

    #[test]
    fn a_choice_for_the_same_text_counts_most_and_all_fade() {
        let mut uses = SearchUse::default();
        (0..100).for_each(|_| uses.add("often", "other", 0));
        uses.add("typed", "pa", 0);
        assert!(uses.points("typed", "pa", 0) > uses.points("often", "pa", 0) && uses.points("often", "x", 0) > uses.points("typed", "x", 0));
        assert_eq!(uses.points("never", "pa", 0), 0.0);
        let (new, later, old) = (uses.points("typed", "pa", 0), uses.points("typed", "pa", 10 * DAY), uses.points("typed", "pa", 400 * DAY));
        assert!(later > new * 0.8 && old < new * 0.05, "slowly, but it fades");
        assert!(uses.points("often", "pa", 400 * DAY) > old, "an old text does not win for ever");
        assert_eq!(uses.points("typed", "pa", -DAY), new, "a clock that went back changes nothing");
    }

    #[test]
    fn a_text_is_learned_after_several_choices_until_it_is_old() {
        let mut uses = SearchUse::default();
        (0..2).for_each(|day| uses.add("paint", "x", day * DAY));
        assert!(!uses.is_learned("paint", "x", 2 * DAY));
        uses.add("paint", "x", 2 * DAY);
        assert!(uses.is_learned("paint", "x", 2 * DAY) && uses.is_learned("paint", "x", 60 * DAY) && !uses.is_learned("paint", "xy", 2 * DAY));
        assert!(!uses.is_learned("paint", "x", 200 * DAY));
        assert_eq!(uses.count("paint"), 3);
        uses.forget(Some("paint"));
        assert!(uses.is_empty());
    }

    #[test]
    fn only_the_strongest_entries_stay() {
        let mut uses = SearchUse::default();
        uses.add("weak", "", 0);
        for idx in 0..MOST_RESULTS {
            uses.add(&format!("result {idx}"), "", DAY);
        }
        assert_eq!((uses.results.len(), uses.count("weak")), (MOST_RESULTS, 0));
        uses.add("new", "", DAY);
        assert_eq!((uses.results.len(), uses.count("new")), (MOST_RESULTS, 1));
        for idx in 0..30 {
            uses.add("new", &format!("text {idx}"), DAY + idx);
        }
        uses.add("new", &"long".repeat(50), 2 * DAY);
        let texts = &uses.results["new"].texts;
        assert!(texts.len() == MOST_TEXTS && texts.contains_key("text 29") && !texts.keys().any(|text| text.starts_with("long")));
    }

    #[test]
    fn the_file_keeps_the_use_and_a_damaged_one_is_copied() {
        let folder = std::env::temp_dir().join(format!("haribol-search-use-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        let file = folder.join("program-use.json");
        let mut uses = SearchUse::default();
        uses.add(r#"program c:\"a"\краска.exe"#, "пс", 1_800_000_000);
        uses.add("action Mute", "m", 1_800_000_001);
        assert_eq!(SearchUse::load(&uses.text()).unwrap(), uses);
        assert_eq!(read(&file, 5), (SearchUse::default(), true), "no file yet");
        std::fs::write(&file, "{\"results\":[{}]}").unwrap();
        assert_eq!(read(&file, 5), (SearchUse::default(), true));
        assert_eq!(std::fs::read_to_string(folder.join("program-use.json.damaged-5")).unwrap(), "{\"results\":[{}]}");
        let shared = SharedUse::open(file.clone(), 6);
        shared.change(|kept| *kept = uses.clone());
        let is_saved = (0..200).any(|_| {
            std::thread::sleep(std::time::Duration::from_millis(10));
            read(&file, 7).0 == uses
        });
        assert!(is_saved);
        std::fs::remove_dir_all(&folder).unwrap();
    }
}
