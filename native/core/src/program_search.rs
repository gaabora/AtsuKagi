//! The search of the workspace overview for programs and actions of Haribol (only in this version). The page itself finds the open windows.
//! The page gets results with a number and sends only a number back. A number counts only while its result is in the last list, and what it starts comes from here.
//! A backend gives the programs (`set_programs`) when it has read them. A search never waits for them.
//! The order: an exact short name, a result that the user chose several times for this text, the whole name, then the class of the match (start of the name, start of a word, a part). Inside a class the use decides (`search_use.rs`).

use crate::actions::ActionRegistry;
use crate::hotkey::{Hotkey, Side};
use crate::json::{object, Json};
use crate::keys::ModifierKind;
use crate::programs::{normal, Program};
use crate::search_use::{SearchUse, SharedUse};
use crate::text_locale::swap_text_layout;
use crate::window_patterns::is_shared_program;
use crate::WindowId;
use std::collections::HashMap;

/// The most results of one group.
const MOST: usize = 10;
/// The overview is open already, and an action that does nothing is no result.
const LEFT_OUT: [&str; 2] = ["ToggleWorkspaceOverview", "DoNothing"];
/// How far a word in the file name or the action name is behind a word in the shown name.
const SECOND_TEXT: u32 = 3;
/// The classes of a result, the best first. The class of the match is `MATCHES` and the rank of the worst word.
const SHORT_NAME: u32 = 0;
/// The text is a short name in the other keyboard layout.
const SWAPPED_SHORT_NAME: u32 = 1;
const LEARNED: u32 = 2;
const WHOLE_NAME: u32 = 3;
const MATCHES: u32 = 4;

/// A text that the search looks in, in lower case, with the places where a word starts.
#[derive(Clone, Debug, Default)]
struct Searched {
    letters: Vec<char>,
    starts: Vec<bool>,
}

fn lower(letter: char) -> char {
    letter.to_lowercase().next().unwrap_or(letter)
}

impl Searched {
    fn new(text: &str) -> Searched {
        let letters: Vec<char> = text.chars().collect();
        // A capital letter after a small one starts a word too: `WindowManager`.
        let starts = letters.iter().enumerate().map(|(place, letter)| place == 0 || !letters[place - 1].is_alphanumeric() || letter.is_uppercase() && letters[place - 1].is_lowercase()).collect();
        Searched { letters: letters.into_iter().map(lower).collect(), starts }
    }

    /// 0: the text starts with the word, 1: a word of the text does, 2: the word is inside.
    fn rank(&self, word: &[char]) -> Option<u32> {
        let places = self.letters.windows(word.len()).enumerate().filter(|(_, part)| *part == word).map(|(place, _)| place);
        places.map(|place| if place == 0 { 0 } else if self.starts[place] { 1 } else { 2 }).min()
    }
}

/// The words of a query as one text in lower case. The use keeps this text.
fn text_of(words: &[Vec<char>]) -> String {
    words.iter().map(|word| word.iter().collect::<String>()).collect::<Vec<String>>().join(" ")
}

fn words_of(query: &str) -> Vec<Vec<char>> {
    query.split_whitespace().map(|word| word.chars().map(lower).collect()).collect()
}

/// An action that runs without a value, as the search shows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FoundAction {
    pub name: String,
    pub label: String,
    /// The keys of its first hotkey.
    pub keys: Vec<String>,
}

/// The actions that need no value, with their labels. `hotkeys` has the text and the action of each hotkey.
pub fn actions_for_search(registry: &ActionRegistry, hotkeys: &[(&str, &str)], label_of: &dyn Fn(&str) -> String) -> Vec<FoundAction> {
    registry.names_without_values().into_iter().filter(|name| !LEFT_OUT.contains(name)).map(|name| {
        let hotkey = hotkeys.iter().filter(|(_, action)| registry.is_default_call(action, name)).find_map(|(hotkey, _)| Hotkey::parse(hotkey).ok());
        FoundAction { name: name.to_string(), label: label_of(name), keys: hotkey.map(|hotkey| keys_of(&hotkey)).unwrap_or_default() }
    }).collect()
}

/// The keys of a hotkey for the user, one text for each key.
fn keys_of(hotkey: &Hotkey) -> Vec<String> {
    let kinds = [(ModifierKind::Ctrl, "Ctrl"), (ModifierKind::Shift, "Shift"), (ModifierKind::Alt, "Alt"), (ModifierKind::Win, "Win")];
    let modifiers = kinds.into_iter().filter_map(|(kind, name)| match hotkey.modifiers.of(kind) {
        Side::None => None,
        Side::Any => Some(name.to_string()),
        Side::Left => Some(format!("L{name}")),
        Side::Right => Some(format!("R{name}")),
    });
    hotkey.prefix.map(|key| key.name()).into_iter().chain(modifiers).chain([hotkey.key.name()]).collect()
}

/// What the choice of a result does.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Choice {
    /// Go to this open window.
    Window(WindowId),
    /// Start a file, or an app of the system by its name.
    Start(String),
    Action(String),
}

#[derive(Clone, Debug)]
enum Target {
    Program(Program),
    Action(String),
}

struct Entry<Value> {
    value: Value,
    /// The name of the result for its use.
    key: String,
    name: Searched,
    second: Searched,
    /// In lower case.
    short_names: Vec<Vec<char>>,
}

impl<Value> Entry<Value> {
    fn has_short_name(&self, words: &[Vec<char>]) -> bool {
        matches!(words, [word] if self.short_names.contains(word))
    }

    /// The rank of each word. All words must be in one of the texts, in any order. The start of a short name is as good as the start of the name.
    fn ranks(&self, words: &[Vec<char>]) -> Option<Vec<u32>> {
        words.iter().map(|word| {
            if self.short_names.iter().any(|name| name.starts_with(word)) {
                return Some(0);
            }
            self.name.rank(word).or_else(|| self.second.rank(word).map(|rank| rank + SECOND_TEXT))
        }).collect()
    }
}

/// The use of the results for one text at one time.
struct Usage<'a> {
    uses: &'a SearchUse,
    text: &'a str,
    now: i64,
}

struct Match<'a, Value> {
    value: &'a Value,
    key: &'a str,
    class: u32,
    points: f64,
    rank: u32,
}

/// The best entries: first by the class, then by the use, then the better match, the shorter name and the order of the list.
fn best<'a, Value>(entries: &'a [Entry<Value>], words: &[Vec<char>], swapped: &[Vec<char>], usage: &Usage) -> Vec<Match<'a, Value>> {
    let mut found: Vec<(usize, Match<Value>)> = entries.iter().filter_map(|entry| {
        let ranks = entry.ranks(words);
        let is_whole = || usage.text.chars().eq(entry.name.letters.iter().copied());
        let class = if entry.has_short_name(words) {
            SHORT_NAME
        } else if entry.has_short_name(swapped) {
            SWAPPED_SHORT_NAME
        } else if ranks.is_some() && usage.uses.is_learned(&entry.key, usage.text, usage.now) {
            LEARNED
        } else if is_whole() {
            WHOLE_NAME
        } else {
            MATCHES + ranks.as_ref()?.iter().max()?
        };
        let points = usage.uses.points(&entry.key, usage.text, usage.now);
        Some((entry.name.letters.len(), Match { value: &entry.value, key: &entry.key, class, points, rank: ranks.map_or(0, |ranks| ranks.iter().sum()) }))
    }).collect();
    found.sort_by(|(length, first), (other, second)| first.class.cmp(&second.class).then(second.points.total_cmp(&first.points)).then(first.rank.cmp(&second.rank)).then(length.cmp(other)));
    found.into_iter().take(MOST).map(|(_, found)| found).collect()
}

/// The result that the page shows and chooses before the open windows: an exact short name or a learned one.
fn sure<Value>(found: &[Match<Value>]) -> Option<(u32, f64, String)> {
    found.first().filter(|first| first.class <= LEARNED).map(|first| (first.class, first.points, first.key.to_string()))
}

/// The open window of a program, the first one of the list. None for a program that cannot be told from others by its file: an app with arguments, a shared host such as python.exe, or a program without a known file.
fn window_of(program: &Program, windows: &[(WindowId, String)]) -> Option<WindowId> {
    let file = normal(program.file());
    let name = file.rsplit('\\').next().unwrap_or_default();
    if program.has_arguments || !file.contains(":\\") || is_shared_program(name) {
        return None;
    }
    windows.iter().find(|(_, path)| normal(path) == file).map(|(id, _)| *id)
}

#[derive(Default)]
pub struct ProgramSearch {
    programs: Vec<Entry<Program>>,
    actions: Vec<Entry<FoundAction>>,
    /// The number of each result that the page got once. It stays the same, so the page keeps the icon.
    numbers: HashMap<String, u64>,
    /// The results of the last answer, with their keys for the use.
    shown: Vec<(u64, String, Target)>,
    /// The text of the last answer, in the keyboard layout that found something.
    text: String,
    uses: SharedUse,
}

/// The key of a program for its use.
pub(crate) fn program_key(path: &str) -> String {
    format!("program {}", normal(path))
}

impl ProgramSearch {
    pub fn new(uses: SharedUse) -> ProgramSearch {
        ProgramSearch { uses, ..ProgramSearch::default() }
    }

    /// The programs that the user wants to see.
    pub fn set_programs(&mut self, programs: Vec<Program>) {
        self.programs = programs.into_iter().map(|program| {
            let file = program.file().rsplit(['\\', '/']).next().unwrap_or_default();
            let short_names = program.short_names.iter().map(|name| name.chars().map(lower).collect()).collect();
            Entry { key: program_key(&program.path), name: Searched::new(&program.name), second: Searched::new(file), short_names, value: program }
        }).collect();
    }

    pub fn set_actions(&mut self, actions: Vec<FoundAction>) {
        self.actions = actions.into_iter().map(|action| Entry { key: format!("action {}", action.name), name: Searched::new(&action.label), second: Searched::new(&action.name), short_names: Vec::new(), value: action }).collect();
    }

    /// The message for the page. `windows` has the main windows with the full path of their program, the best one first. `number` comes back, so the page knows the query of the answer.
    /// `other` is the query in the other keyboard layout. It is there only when the query itself finds nothing here.
    /// `first` is the number of a result that comes before the open windows, or 0. `now` is the time in seconds.
    pub fn find(&mut self, query: &str, number: f64, windows: &[(WindowId, String)], now: i64) -> Json {
        let uses = self.uses.get();
        let search = |words: &[Vec<char>], swapped: &[Vec<char>]| {
            if words.is_empty() {
                return (Vec::new(), Vec::new());
            }
            let usage = Usage { uses: &uses, text: &text_of(words), now };
            (best(&self.programs, words, swapped, &usage), best(&self.actions, words, swapped, &usage))
        };
        let swapped = match swap_text_layout(query) {
            (swapped, Some(_)) => swapped,
            _ => String::new(),
        };
        let (own_words, swapped_words) = (words_of(query), words_of(&swapped));
        let (mut text, mut other) = (text_of(&own_words), String::new());
        let (mut programs, mut actions) = search(&own_words, &swapped_words);
        // A short name in the other layout alone does not hide what else this layout finds.
        if actions.is_empty() && programs.iter().all(|found| found.class == SWAPPED_SHORT_NAME) && !swapped_words.is_empty() {
            (programs, actions) = search(&swapped_words, &[]);
            text = text_of(&swapped_words);
            other = swapped;
        }
        let first = sure(&programs).into_iter().chain(sure(&actions)).min_by(|(class, points, _), (other_class, other_points, _)| class.cmp(other_class).then(other_points.total_cmp(points)));
        let (mut shown, numbers) = (Vec::new(), &mut self.numbers);
        let mut number_of = |key: &str| {
            let next = numbers.len() as u64 + 1;
            *numbers.entry(key.to_string()).or_insert(next)
        };
        let programs: Vec<Json> = programs.into_iter().map(|Match { value: program, key, .. }| {
            let id = number_of(key);
            shown.push((id, key.to_string(), Target::Program(program.clone())));
            let file = if program.file().contains(":\\") { program.file() } else { "" };
            object([("id", id.into()), ("name", program.name.as_str().into()), ("file", file.into()), ("window", window_of(program, windows).unwrap_or(0).into()), ("short", program.short_names.join(", ").into())])
        }).collect();
        let actions: Vec<Json> = actions.into_iter().map(|Match { value: action, key, .. }| {
            let id = number_of(key);
            shown.push((id, key.to_string(), Target::Action(action.name.clone())));
            object([("id", id.into()), ("name", action.label.as_str().into()), ("keys", action.keys.iter().map(|key| key.as_str().into()).collect::<Vec<Json>>().into())])
        }).collect();
        let first = first.map_or(0, |(_, _, key)| number_of(&key));
        drop(uses);
        (self.shown, self.text) = (shown, text);
        object([("type", "found".into()), ("number", number.into()), ("other", other.into()), ("first", first.into()), ("programs", programs.into()), ("actions", actions.into())])
    }

    /// The programs of the last answer, for their icons: the number and the path.
    pub fn shown_programs(&self) -> Vec<(u64, String)> {
        self.shown.iter().filter_map(|(id, _, target)| match target {
            Target::Program(program) => Some((*id, program.path.clone())),
            Target::Action(_) => None,
        }).collect()
    }

    /// What this result does now, and the use remembers the choice. `is_new` always starts a new copy of a program. None: the last answer has no such result.
    pub fn choose(&self, id: u64, is_new: bool, windows: &[(WindowId, String)], now: i64) -> Option<Choice> {
        let (_, key, target) = self.shown.iter().find(|(known, _, _)| *known == id)?;
        self.uses.change(|uses| uses.add(key, &self.text, now));
        Some(match target {
            Target::Action(name) => Choice::Action(name.clone()),
            Target::Program(program) => window_of(program, windows).filter(|_| !is_new).map_or_else(|| Choice::Start(program.path.clone()), Choice::Window),
        })
    }

    /// The next answer comes after the map opens again, so the numbers of the old one do nothing.
    pub fn forget_shown(&mut self) {
        self.shown.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::action_text::Param;
    use crate::actions::{Action, Module};

    fn search(paths: &[&str]) -> ProgramSearch {
        let mut search = ProgramSearch::default();
        search.set_programs(paths.iter().map(|path| Program::from_path(path)).collect());
        search
    }

    fn names(answer: &Json, group: &str) -> Vec<String> {
        answer.get(group).and_then(Json::list).unwrap().iter().map(|entry| entry.text_of("name").to_string()).collect()
    }

    fn first_id(answer: &Json, group: &str) -> u64 {
        answer.get(group).and_then(Json::list).unwrap()[0].number_of("id").unwrap() as u64
    }

    #[test]
    fn the_start_of_the_name_comes_before_a_word_and_a_word_before_a_part() {
        let mut search = search(&[r"C:\a\Encoder.exe", r"C:\a\Visual Studio Code.exe", r"C:\a\Codec Pack.exe", r"C:\a\Code.exe", r"C:\a\MyCode.exe"]);
        assert_eq!(names(&search.find("code", 1.0, &[], 0), "programs"), ["Code", "Codec Pack", "MyCode", "Visual Studio Code", "Encoder"]);
        assert_eq!(names(&search.find(" CODE  vis ", 1.0, &[], 0), "programs"), ["Visual Studio Code"], "words in any order");
        assert!(names(&search.find("code paint", 1.0, &[], 0), "programs").is_empty(), "all words are needed");
        assert!(names(&search.find("  ", 1.0, &[], 0), "programs").is_empty());
    }

    #[test]
    fn the_file_name_counts_after_the_shown_name() {
        let mut search = ProgramSearch::default();
        search.set_programs(vec![Program { name: "Word".into(), path: r"shell:AppsFolder\Word".into(), target: r"C:\Office\WINWORD.EXE".into(), ..Program::default() }, Program::from_path(r"C:\a\Rewind.exe")]);
        assert_eq!(names(&search.find("win", 1.0, &[], 0), "programs"), ["Rewind", "Word"]);
    }

    #[test]
    fn a_query_in_the_wrong_layout_is_found_and_told_to_the_page() {
        let mut search = search(&[r"C:\a\Steam.exe", r"C:\a\Блокнот.exe"]);
        let answer = search.find("ыеуфь", 4.0, &[], 0);
        assert_eq!((names(&answer, "programs"), answer.text_of("other"), answer.number_of("number")), (vec!["Steam".to_string()], "steam", Some(4.0)));
        assert_eq!(names(&search.find(",kjr", 1.0, &[], 0), "programs"), ["Блокнот"]);
        assert_eq!(search.find("steam", 1.0, &[], 0).text_of("other"), "", "the query itself is enough");
    }

    #[test]
    fn only_a_number_of_the_last_answer_does_something() {
        let mut search = search(&[r"C:\a\Paint.exe", r"C:\a\Notes.exe"]);
        let paint = first_id(&search.find("paint", 1.0, &[], 0), "programs");
        assert_eq!(search.choose(paint, false, &[], 0), Some(Choice::Start(r"C:\a\Paint.exe".into())));
        let notes = first_id(&search.find("notes", 2.0, &[], 0), "programs");
        assert!(notes != paint && search.choose(paint, false, &[], 0).is_none() && search.choose(99, false, &[], 0).is_none());
        assert_eq!(first_id(&search.find("paint", 3.0, &[], 0), "programs"), paint, "a program keeps its number");
        assert_eq!(search.shown_programs(), [(paint, r"C:\a\Paint.exe".to_string())]);
        search.set_programs(Vec::new());
        assert!(search.choose(paint, false, &[], 0).is_some(), "a new list does not change what the page shows");
        search.forget_shown();
        assert!(search.choose(paint, false, &[], 0).is_none());
    }

    #[test]
    fn an_open_window_comes_before_a_start_unless_the_user_wants_a_new_copy() {
        let mut search = search(&[r"C:\a\Paint.exe"]);
        let windows = [(7, r"C:\b\Paint.exe".to_string()), (8, "c:/A/PAINT.exe".to_string()), (9, r"C:\a\Paint.exe".to_string())];
        let answer = search.find("paint", 1.0, &windows, 0);
        let id = first_id(&answer, "programs");
        assert_eq!(answer.get("programs").and_then(Json::list).unwrap()[0].number_of("window"), Some(8.0));
        assert_eq!(search.choose(id, false, &windows, 0), Some(Choice::Window(8)), "the whole path counts, the first window wins");
        assert_eq!(search.choose(id, true, &windows, 0), Some(Choice::Start(r"C:\a\Paint.exe".into())));
        assert_eq!(search.choose(id, false, &windows[..1], 0), Some(Choice::Start(r"C:\a\Paint.exe".into())), "the window closed in the meantime");
    }

    #[test]
    fn a_program_that_shares_its_file_starts() {
        let app = |target: &str, has_arguments: bool| Program { name: "App".into(), path: r"shell:AppsFolder\App".into(), target: target.into(), has_arguments, ..Program::default() };
        let windows = |path: &str| [(5, path.to_string())];
        assert_eq!(window_of(&app(r"C:\a\Tool.exe", false), &windows(r"C:\a\Tool.exe")), Some(5));
        assert_eq!(window_of(&app(r"C:\a\Tool.exe", true), &windows(r"C:\a\Tool.exe")), None, "arguments");
        assert_eq!(window_of(&app(r"C:\a\Python.exe", false), &windows(r"C:\a\python.exe")), None, "a shared host");
        assert_eq!(window_of(&app("", false), &windows("")), None, "an app of the Store and a window without a known path");
    }

    #[test]
    fn the_use_decides_inside_a_class_and_a_text_that_was_chosen_often_comes_first() {
        let mut search = search(&[r"C:\a\Photo.exe", r"C:\a\Photo Viewer.exe", r"C:\a\My Photo.exe", r"C:\a\Telephoto.exe"]);
        assert_eq!(names(&search.find("pho", 1.0, &[], 0), "programs"), ["Photo", "Photo Viewer", "My Photo", "Telephoto"]);
        let choose = |search: &mut ProgramSearch, query: &str, name: &str| {
            let answer = search.find(query, 1.0, &[], 0);
            let id = answer.get("programs").and_then(Json::list).unwrap().iter().find(|entry| entry.text_of("name") == name).unwrap().number_of("id").unwrap() as u64;
            search.choose(id, false, &[], 0).unwrap();
        };
        choose(&mut search, "viewer", "Photo Viewer");
        choose(&mut search, "pho", "Telephoto");
        assert_eq!(names(&search.find("pho", 1.0, &[], 0), "programs"), ["Photo Viewer", "Photo", "My Photo", "Telephoto"], "one choice stays in its class");
        assert_eq!(names(&search.find("photo", 1.0, &[], 0), "programs")[0], "Photo", "the whole name");
        choose(&mut search, "pho", "Telephoto");
        choose(&mut search, " PHO ", "Telephoto");
        let answer = search.find("pho", 1.0, &[], 0);
        assert_eq!(names(&answer, "programs"), ["Telephoto", "Photo Viewer", "Photo", "My Photo"]);
        assert_eq!(answer.number_of("first"), Some(first_id(&answer, "programs") as f64));
        assert_eq!(names(&search.find("phot", 1.0, &[], 0), "programs")[0], "Photo Viewer", "only for exactly this text");
        assert_eq!(names(&search.find("pho", 1.0, &[], 3 * 365 * 86_400), "programs")[3], "Telephoto", "old use fades");
    }

    #[test]
    fn an_exact_short_name_is_always_the_first() {
        let named = |path: &str, names: &[&str]| Program { short_names: names.iter().map(|name| name.to_string()).collect(), ..Program::from_path(path) };
        let mut search = ProgramSearch::default();
        search.set_programs(vec![named(r"C:\a\Ps.exe", &[]), named(r"C:\a\Psi Chat.exe", &[]), named(r"C:\a\Photoshop.exe", &["PS", "picture"]), named(r"C:\a\Музыка.exe", &[])]);
        let answer = search.find("ps", 1.0, &[], 0);
        assert_eq!(names(&answer, "programs"), ["Photoshop", "Ps", "Psi Chat"]);
        assert_eq!((answer.number_of("first"), answer.get("programs").and_then(Json::list).unwrap()[0].text_of("short")), (Some(first_id(&answer, "programs") as f64), "PS, picture"));
        let chat = answer.get("programs").and_then(Json::list).unwrap()[2].number_of("id").unwrap() as u64;
        (0..5).for_each(|_| drop(search.choose(chat, false, &[], 0)));
        assert_eq!(names(&search.find("ps", 1.0, &[], 0), "programs"), ["Photoshop", "Psi Chat", "Ps"], "also before a learned one");
        let answer = search.find("pic", 1.0, &[], 0);
        assert_eq!((names(&answer, "programs"), answer.number_of("first")), (vec!["Photoshop".to_string()], Some(0.0)), "the start of a short name is only a good match");
        // The keys of ps in the Russian layout are also inside of another name.
        let answer = search.find("зы", 1.0, &[], 0);
        assert_eq!((names(&answer, "programs"), answer.text_of("other")), (vec!["Photoshop".to_string(), "Музыка".to_string()], ""));
        assert_eq!(names(&search.find("зшс", 1.0, &[], 0), "programs"), ["Photoshop"], "the start in the other layout");
    }

    struct Known;

    impl Module for Known {
        fn id(&self) -> &'static str {
            "Known"
        }

        fn actions(&self) -> Vec<Action> {
            let action = |name, params| Action { name, description: "", params, handler: Box::new(|_| Ok(true)) };
            vec![action("ToggleSound", vec![Param::optional("Device", "all")]), action("RunProgram", vec![Param::required("Target")]), action("DoNothing", vec![])]
        }
    }

    #[test]
    fn an_action_shows_its_hotkey_and_one_that_needs_a_value_is_left_out() {
        let mut registry = ActionRegistry::default();
        registry.add_module(&Known).unwrap();
        let hotkeys = [("#A", "ToggleSound(speaker)"), ("^>!F8", "togglesound(all)"), ("F9", "ToggleSound")];
        let actions = actions_for_search(&registry, &hotkeys, &|_| "Turn the sound off".to_string());
        assert_eq!(actions, [FoundAction { name: "ToggleSound".into(), label: "Turn the sound off".into(), keys: ["Ctrl", "RAlt", "F8"].map(String::from).to_vec() }]);
        let mut search = ProgramSearch::default();
        search.set_actions(actions);
        let answer = search.find("toggle", 1.0, &[], 0);
        assert_eq!(names(&answer, "actions"), ["Turn the sound off"], "the name of the action counts too");
        assert_eq!(search.choose(first_id(&answer, "actions"), false, &[], 0), Some(Choice::Action("ToggleSound".into())));
        assert_eq!(keys_of(&Hotkey::parse("CapsLock & W").unwrap()), ["CapsLock", "W"]);
    }
}
