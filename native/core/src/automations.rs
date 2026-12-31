//! Automations: actions that run by a schedule or an interval, with conditions on the idle time, the battery and the windows. It follows `plugins/Automations.ahk` and its folder and reads the same `automations.json`.
//! The records are read again when the file changes, so a change in the settings window of the AutoHotkey version works here at once.

use crate::action_text::Param;
use crate::actions::{Action, ActionRegistry, ActionResult, Module, Source, Trigger as ActionTrigger};
use crate::clipboard_files::{state_of, write_whole, FileState};
use crate::cron::{end_of_day, time_digits, Schedule};
use crate::json::{object, Json};
use crate::settings_page::{failure, success};
use crate::keys::Key;
use crate::notice::{Bar, Urgency};
use crate::window_patterns::WindowReader;
use crate::WindowId;
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::rc::Rc;

/// A later poll than this after the last one means that the computer slept or was busy.
const GAP_SECONDS: i64 = 70;
/// A condition on the battery counts as over only when the value is this much better, so a value at the limit does not start the action again and again.
const PERCENT_RELEASE: i32 = 2;
const MINUTES_RELEASE: i64 = 5;
const MAX_DEPTH: usize = 3;
/// Without an automation to run, the poll only looks at the file.
const QUIET_PERIOD_MS: u64 = 5000;
const DAY_SECONDS: i64 = 86_400;
/// The remaining time of the battery comes from the samples of the last four hours.
const TREND_SECONDS: i64 = 14_400;
const TREND_SAMPLES: usize = 480;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PowerSource {
    Outlet,
    Battery,
    Unknown,
}

impl PowerSource {
    pub fn name(self) -> &'static str {
        match self {
            PowerSource::Outlet => "ac",
            PowerSource::Battery => "battery",
            PowerSource::Unknown => "unknown",
        }
    }

    pub fn from_name(name: &str) -> PowerSource {
        match name {
            "ac" => PowerSource::Outlet,
            "battery" => PowerSource::Battery,
            _ => PowerSource::Unknown,
        }
    }
}

/// The battery at one time. Percent and seconds are None when Windows does not know them.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Battery {
    /// Seconds since 1970 (UTC).
    pub sampled_at: i64,
    pub source: PowerSource,
    pub is_charging: bool,
    pub has_battery: bool,
    pub percent: Option<i32>,
    pub remaining_seconds: Option<i64>,
}

/// What Windows does at the low and at the critical level.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BatteryPolicy {
    pub low_level: i32,
    pub low_action: String,
    pub critical_level: i32,
    pub critical_action: String,
}

/// The samples of the battery on the disk.
pub trait BatteryHistory {
    fn add(&self, sample: &Battery) -> Result<(), String>;
    /// The newest samples since this time, the oldest first.
    fn recent(&self, since: i64, count: usize) -> Result<Vec<Battery>, String>;
    fn remove_before(&self, time: i64) -> Result<(), String>;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WindowOperation {
    RemoveTopmost,
    Lower,
    Minimize,
    Close,
}

/// What the fake screensaver needs to start.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScreensaverStart {
    /// The numbers of monitors from 1. Empty: all monitors.
    pub monitors: Vec<usize>,
    pub exit_hotkey: String,
    pub awake_key: Key,
    pub awake_ms: u64,
}

/// The parts of the system that automations need.
pub trait AutomationSystem {
    /// Seconds since 1970-01-01 on the clock of the user.
    fn local_time(&self) -> i64;
    /// Milliseconds that only grow.
    fn ticks(&self) -> u64;
    /// The time without a key or the mouse of the user, in milliseconds.
    fn idle_ms(&self) -> u64;
    /// All visible windows.
    fn windows(&self) -> Vec<WindowId>;
    fn active(&self) -> Option<WindowId>;
    fn is_topmost(&self, window: WindowId) -> bool;
    fn process_of(&self, window: WindowId) -> u32;
    fn reader(&self) -> &dyn WindowReader;
    /// False for windows that Haribol must not change.
    fn may_change(&self, window: WindowId) -> bool;
    fn apply(&self, window: WindowId, operation: WindowOperation) -> Result<(), String>;
    /// Gives a key only to this window.
    fn send_key_to(&self, window: WindowId, key: Key) -> Result<(), String>;
    fn tap(&self, key: Key) -> Result<(), String>;
    fn battery(&self) -> Result<Battery, String>;
    fn battery_policy(&self) -> Result<BatteryPolicy, String>;
    /// The idle time in seconds after which Windows sleeps. 0: never.
    fn sleep_after(&self, source: PowerSource) -> Result<u32, String>;
    fn history(&self) -> &dyn BatteryHistory;
    fn start_screensaver(&self, start: ScreensaverStart) -> Result<(), String>;
    /// False when it does not run.
    fn stop_screensaver(&self) -> bool;
    fn note(&self, title: &str, text: &str, milliseconds: u32);
    fn note_with_bar(&self, title: &str, text: &str, milliseconds: u32, bar: Bar);
    fn log(&self, text: &str);
}

#[derive(Clone, Debug, PartialEq)]
enum When {
    Schedule(Schedule),
    /// Milliseconds.
    Interval(u64),
}

#[derive(Clone, Debug, PartialEq)]
struct Trigger {
    when: When,
    /// The last second of the last day.
    expires: Option<i64>,
    /// The same text means the same trigger after the file was read again.
    key: String,
}

impl Trigger {
    fn is_over(&self, time: i64) -> bool {
        self.expires.is_some_and(|end| time > end)
    }
}

#[derive(Clone, Debug, PartialEq)]
enum Condition {
    Idle(u64),
    WindowExists(Selector),
    WindowActive(Selector),
    WindowTopmost(Selector),
    Power(PowerSource),
    PercentAtMost(i32),
    MinutesAtMost(i64),
    Charging(bool),
    Any(Vec<Condition>),
    Not(Box<Condition>),
}

/// The windows that a text of AutoHotkey names: a part of the title, then `ahk_exe`, `ahk_class`, `ahk_id` or `ahk_pid`. `A` is the active window.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Selector {
    title: String,
    program: Option<String>,
    class: Option<String>,
    window: Option<WindowId>,
    process: Option<u32>,
    is_active: bool,
}

impl Selector {
    pub fn parse(text: &str) -> Result<Selector, String> {
        let text = text.trim();
        if text.is_empty() {
            return Err("window selector cannot be empty".to_string());
        }
        if text == "A" {
            return Ok(Selector { is_active: true, ..Selector::default() });
        }
        // Letters outside ASCII keep their length here, so the places fit both texts.
        let lower = text.to_ascii_lowercase();
        let starts: Vec<usize> = lower.match_indices("ahk_").map(|(place, _)| place).filter(|place| *place == 0 || lower[..*place].ends_with([' ', '\t'])).collect();
        let mut selector = Selector { title: text[..starts.first().copied().unwrap_or(text.len())].trim().to_string(), ..Selector::default() };
        for (number, start) in starts.iter().enumerate() {
            let part = &text[*start..starts.get(number + 1).copied().unwrap_or(text.len())];
            let (name, value) = part.split_once([' ', '\t']).map_or((part, ""), |(name, value)| (name, value.trim()));
            let wrong = || format!("window selector is not usable: {}", part.trim());
            let whole = |value: &str| value.strip_prefix("0x").or_else(|| value.strip_prefix("0X")).map_or_else(|| value.parse::<u64>().ok(), |digits| u64::from_str_radix(digits, 16).ok());
            if value.is_empty() {
                return Err(wrong());
            }
            match name.to_ascii_lowercase().as_str() {
                "ahk_exe" => selector.program = Some(value.to_string()),
                "ahk_class" => selector.class = Some(value.to_string()),
                "ahk_id" => selector.window = Some(whole(value).ok_or_else(wrong)? as WindowId),
                "ahk_pid" => selector.process = Some(whole(value).and_then(|number| u32::try_from(number).ok()).ok_or_else(wrong)?),
                _ => return Err(wrong()),
            }
        }
        Ok(selector)
    }

    fn fits(&self, window: WindowId, system: &dyn AutomationSystem) -> bool {
        let reader = system.reader();
        (!self.is_active || system.active() == Some(window))
            && self.window.is_none_or(|id| id == window)
            && self.process.is_none_or(|process| system.process_of(window) == process)
            && self.class.as_ref().is_none_or(|class| reader.class_name(window) == *class)
            && self.program.as_ref().is_none_or(|program| reader.program(window).eq_ignore_ascii_case(program) || reader.path(window).eq_ignore_ascii_case(program))
            && (self.title.is_empty() || reader.title(window).contains(&self.title))
    }

    fn windows(&self, system: &dyn AutomationSystem) -> Vec<WindowId> {
        system.windows().into_iter().filter(|window| self.fits(*window, system)).collect()
    }
}

/// One record of the file. A record with problems stays known and never runs by itself.
#[derive(Clone, Debug, Default, PartialEq)]
struct Automation {
    id: String,
    name: String,
    is_enabled: bool,
    triggers: Vec<Trigger>,
    conditions: Vec<Condition>,
    action: String,
    catch_up: bool,
    /// Runs once when the conditions become true, and again only after they were false.
    on_enter: bool,
    logs_runs: bool,
    notifies: bool,
    in_tray: bool,
    problems: Vec<String>,
}

impl Automation {
    fn runs(&self) -> bool {
        self.is_enabled && self.problems.is_empty()
    }
}

/// The text of a value. AutoHotkey writes true as 1 or true, and a number of a form can be a text.
fn text_of(value: Option<&Json>) -> String {
    match value {
        Some(Json::Text(text)) => text.trim().to_string(),
        Some(value @ (Json::Number(_) | Json::Bool(_))) => value.write(),
        _ => String::new(),
    }
}

fn flag_of(value: Option<&Json>, default: bool) -> bool {
    value.map_or(default, |value| matches!(text_of(Some(value)).to_ascii_lowercase().as_str(), "1" | "true"))
}

fn read_trigger(raw: &Json, number: usize) -> Result<Trigger, String> {
    let wrong = |problem: &str| format!("Trigger {number}: {problem}");
    if !matches!(raw, Json::Object(_)) {
        return Err(wrong("must be an object"));
    }
    let (kind, value, expires) = (text_of(raw.get("type")).to_ascii_lowercase(), text_of(raw.get("value")), text_of(raw.get("expires")));
    let when = match kind.as_str() {
        "schedule" => When::Schedule(Schedule::parse(&value).map_err(|problem| wrong(&problem))?),
        "interval" => {
            let milliseconds: i64 = value.parse().map_err(|_| wrong("interval must be an integer number of milliseconds"))?;
            if !(1000..60_000).contains(&milliseconds) {
                return Err(wrong("interval must be at least 1000 ms and less than 60000 ms"));
            }
            When::Interval(milliseconds as u64)
        }
        _ => return Err(wrong(&format!("unsupported type: {kind}"))),
    };
    let end = if expires.is_empty() { None } else { Some(end_of_day(&expires).ok_or_else(|| wrong("expiry must be a valid YYYY-MM-DD date"))?) };
    Ok(Trigger { when, expires: end, key: format!("{number}:{kind}:{value}:{expires}") })
}

fn read_condition(raw: &Json, depth: usize, path: &str) -> Result<Condition, String> {
    if !matches!(raw, Json::Object(_)) {
        return Err(format!("{path} must be an object"));
    }
    if depth > MAX_DEPTH {
        return Err(format!("{path} exceeds the supported nesting depth"));
    }
    let kind = text_of(raw.get("type")).to_ascii_lowercase();
    let value = text_of(raw.get("value"));
    let number = |last: i64, label: &str| {
        let number: i64 = value.parse().map_err(|_| format!("{path} {label} must be an integer"))?;
        if (0..=last).contains(&number) { Ok(number) } else { Err(format!("{path} {label} must be between 0 and {last}")) }
    };
    let selector = || Selector::parse(&value).map_err(|problem| format!("{path} {problem}"));
    Ok(match kind.as_str() {
        "idle" => Condition::Idle(number(i64::from(i32::MAX), "idle milliseconds")? as u64),
        "window-exists" => Condition::WindowExists(selector()?),
        "window-active" => Condition::WindowActive(selector()?),
        "window-topmost" => Condition::WindowTopmost(selector()?),
        "power-source" => match PowerSource::from_name(&value.to_ascii_lowercase()) {
            PowerSource::Unknown => return Err(format!("{path} power source must be ac or battery")),
            source => Condition::Power(source),
        },
        "battery-percent-at-most" => Condition::PercentAtMost(number(100, "battery percent")? as i32),
        "battery-minutes-at-most" => Condition::MinutesAtMost(number(10_080, "battery minutes")?),
        "charging" => Condition::Charging(flag_of(raw.get("value"), false)),
        "or" => {
            let children = raw.get("value").and_then(Json::list).filter(|children| !children.is_empty()).ok_or_else(|| format!("{path} OR group must contain at least one condition"))?;
            Condition::Any(children.iter().enumerate().map(|(place, child)| read_condition(child, depth + 1, &format!("{path}.OR[{}]", place + 1))).collect::<Result<_, _>>()?)
        }
        "not" => {
            let child = raw.get("value").filter(|child| matches!(child, Json::Object(_))).ok_or_else(|| format!("{path} NOT group must contain one condition object"))?;
            Condition::Not(Box::new(read_condition(child, depth + 1, &format!("{path}.NOT"))?))
        }
        _ => return Err(format!("{path} has unsupported type: {kind}")),
    })
}

fn read_automation(raw: &Json, registry: &ActionRegistry) -> Automation {
    if !matches!(raw, Json::Object(_)) {
        return Automation { problems: vec!["Automation must be an object".to_string()], ..Automation::default() };
    }
    let options = raw.get("options");
    let option = |name: &str| options.and_then(|options| options.get(name));
    let mut automation = Automation {
        id: text_of(raw.get("id")),
        name: text_of(raw.get("name")),
        is_enabled: flag_of(raw.get("enabled"), false),
        action: text_of(raw.get("action")),
        catch_up: flag_of(option("catchUp"), false),
        on_enter: text_of(option("conditionMode")) == "on-enter",
        logs_runs: flag_of(option("logRuns"), true),
        notifies: flag_of(option("notifyOnError"), false),
        in_tray: flag_of(option("showInTray"), false),
        ..Automation::default()
    };
    let mut problems = Vec::new();
    for (text, name) in [(&automation.id, "ID"), (&automation.name, "Name"), (&automation.action, "Action")] {
        if text.is_empty() {
            problems.push(format!("{name} cannot be empty"));
        }
    }
    if !automation.action.is_empty() {
        problems.extend(registry.problems(&automation.action));
    }
    match raw.get("triggers").and_then(Json::list).filter(|triggers| !triggers.is_empty()) {
        None => problems.push("At least one trigger is required".to_string()),
        Some(triggers) => {
            for (place, trigger) in triggers.iter().enumerate() {
                read_trigger(trigger, place + 1).map(|trigger| automation.triggers.push(trigger)).unwrap_or_else(|problem| problems.push(problem));
            }
        }
    }
    match raw.get("conditions") {
        None => {}
        Some(Json::List(conditions)) => {
            for (place, condition) in conditions.iter().enumerate() {
                read_condition(condition, 1, &format!("Condition {}", place + 1)).map(|condition| automation.conditions.push(condition)).unwrap_or_else(|problem| problems.push(problem));
            }
        }
        Some(_) => problems.push("Conditions must be an array".to_string()),
    }
    if !matches!(text_of(option("conditionMode")).as_str(), "" | "each-trigger" | "on-enter") {
        problems.push("Repeat behavior must be each-trigger or on-enter".to_string());
    }
    if automation.on_enter && raw.get("conditions").and_then(Json::list).is_none_or(<[Json]>::is_empty) {
        problems.push("on-enter requires at least one condition".to_string());
    }
    automation.problems = problems;
    automation
}

/// Reads all records. An ID that is there two times is a problem of the later record.
fn read_records(records: &[Json], registry: &ActionRegistry) -> Vec<Automation> {
    let mut known = HashSet::new();
    records.iter().map(|raw| {
        let mut automation = read_automation(raw, registry);
        if !automation.id.is_empty() && !known.insert(automation.id.clone()) {
            automation.problems.push(format!("Duplicate automation ID: {}", automation.id));
        }
        automation
    }).collect()
}

/// A record with exactly the fields of the file, for the page and for a save of the page.
fn clean(raw: &Json, automation: &Automation) -> Json {
    let list = |name: &str| raw.get(name).filter(|value| value.list().is_some()).cloned().unwrap_or(Json::List(Vec::new()));
    let options = object([("catchUp", automation.catch_up.into()), ("conditionMode", if automation.on_enter { "on-enter" } else { "each-trigger" }.into()), ("logRuns", automation.logs_runs.into()), ("notifyOnError", automation.notifies.into()), ("showInTray", automation.in_tray.into())]);
    object([("id", automation.id.as_str().into()), ("name", automation.name.as_str().into()), ("enabled", automation.runs().into()), ("triggers", list("triggers")), ("conditions", list("conditions")), ("action", automation.action.as_str().into()), ("options", options)])
}

fn page_records(records: &[Json], automations: &[Automation]) -> Json {
    records.iter().zip(automations).map(|(raw, automation)| {
        let mut record = clean(raw, automation);
        if let Json::Object(fields) = &mut record {
            fields.push(("validationErrors".to_string(), Json::List(automation.problems.iter().map(|problem| problem.as_str().into()).collect())));
        }
        record
    }).collect::<Vec<_>>().into()
}

/// The calls of the settings page that `Automations::page_call` answers.
pub fn is_page_call(name: &str) -> bool {
    matches!(name, "GetAutomations" | "SaveAutomations" | "RunAutomation" | "TestAutomationAction" | "EnableAutomation" | "DisableAutomation" | "ToggleAutomation" | "ShowLowBatteryOsd" | "ShowTimeUntilSleep")
}

/// The list of the raw records of the file.
fn records_of(root: &Json) -> Result<&[Json], String> {
    if root.number_of("schemaVersion") != Some(1.0) {
        return Err("automations.json has an unsupported schema version".to_string());
    }
    root.get("automations").and_then(Json::list).ok_or_else(|| "automations.json must contain an automations array".to_string())
}

#[derive(Default)]
struct TriggerState {
    next_due: u64,
    /// The minute of the last run by a schedule.
    last_run: Option<i64>,
    start_checked: bool,
}

/// What is known of an automation while Haribol runs. It is never written to the file.
struct RunState {
    is_armed: bool,
    is_running: bool,
    conditions_pass: bool,
    triggers: HashMap<String, TriggerState>,
    /// The start time of the last run and what came out of it.
    last_result: Option<(i64, Result<(), String>)>,
}

impl Default for RunState {
    fn default() -> RunState {
        RunState { is_armed: true, is_running: false, conditions_pass: false, triggers: HashMap::new(), last_result: None }
    }
}

impl RunState {
    fn trigger(&mut self, trigger: &Trigger, now: u64) -> &mut TriggerState {
        self.triggers.entry(trigger.key.clone()).or_insert_with(|| TriggerState { next_due: if let When::Interval(period) = trigger.when { now + period } else { 0 }, ..TriggerState::default() })
    }
}

/// A line of the menu of the icon. A line without an action and without own lines is only a text.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MenuLine {
    pub label: String,
    pub action: Option<String>,
    pub is_checked: bool,
    pub lines: Vec<MenuLine>,
}

fn menu_text(label: impl Into<String>) -> MenuLine {
    MenuLine { label: label.into(), ..MenuLine::default() }
}

/// The settings of the section `[Automations]`, read at each use.
pub type ReadSetting = Rc<dyn Fn(&str) -> Option<String>>;

#[derive(Default)]
struct State {
    automations: Rc<Vec<Automation>>,
    /// None before the first read.
    file: Option<FileState>,
    runs: HashMap<String, RunState>,
    battery: Option<Battery>,
    next_sample: u64,
    pruned_at: Option<i64>,
    last_poll: Option<i64>,
    /// The seconds until the next run of each automation, for the menu: the minute it was counted in.
    menu: Option<(i64, Vec<MenuLine>)>,
}

/// The scheduler. The main thread calls `poll` after each `period_ms`.
pub struct Automations {
    system: Rc<dyn AutomationSystem>,
    path: PathBuf,
    setting: ReadSetting,
    state: RefCell<State>,
    is_polling: Cell<bool>,
}

fn duration_text(seconds: i64) -> String {
    let seconds = seconds.max(0);
    format!("{}:{:02}:{:02}", seconds / 3600, seconds / 60 % 60, seconds % 60)
}

/// Actions that put the computer to sleep, by their names.
fn is_sleep_action(action: &str) -> bool {
    let name = action.split('(').next().unwrap_or_default().trim().to_ascii_lowercase();
    action.contains('(') && matches!(name.as_str(), "sleepcomputer" | "hibernatecomputer" | "suspendcomputer" | "hibernate" | "suspend")
}

/// A key as an action gives it, also in the braces of AutoHotkey.
fn key_of(text: &str) -> Result<Key, String> {
    let name = text.trim();
    let name = name.strip_prefix('{').and_then(|name| name.strip_suffix('}')).unwrap_or(name);
    Key::from_name(name).filter(|key| !key.is_mouse()).ok_or_else(|| format!("unknown key \"{text}\""))
}

fn operations_of(text: &str) -> Result<Vec<WindowOperation>, String> {
    let operations: Vec<WindowOperation> = text.split(['+', '|', ';']).map(str::trim).filter(|name| !name.is_empty()).map(|name| match name.to_ascii_lowercase().as_str() {
        "remove-topmost" => Ok(WindowOperation::RemoveTopmost),
        "lower" => Ok(WindowOperation::Lower),
        "minimize" => Ok(WindowOperation::Minimize),
        "close" => Ok(WindowOperation::Close),
        _ => Err(format!("unsupported window operation: {name}")),
    }).collect::<Result<_, _>>()?;
    if operations.is_empty() {
        return Err("at least one window operation is required".to_string());
    }
    Ok(operations)
}

/// The seconds until the battery is empty, from its samples.
fn estimate(samples: &[Battery]) -> Option<i64> {
    let falling: Vec<(i64, i32)> = samples.iter().filter(|sample| sample.source == PowerSource::Battery && !sample.is_charging).filter_map(|sample| Some((sample.sampled_at, sample.percent?))).collect();
    let (first, last) = (falling.first()?, falling.last()?);
    let (elapsed, drop) = (last.0 - first.0, i64::from(first.1 - last.1));
    if falling.len() < 3 || elapsed < 300 || drop < 1 {
        return None;
    }
    let seconds = (elapsed as f64 / drop as f64 * f64::from(last.1)).round() as i64;
    (1..=604_800).contains(&seconds).then_some(seconds)
}

impl Automations {
    pub fn new(system: Rc<dyn AutomationSystem>, path: PathBuf, setting: ReadSetting) -> Automations {
        Automations { system, path, setting, state: RefCell::default(), is_polling: Cell::new(false) }
    }

    fn number(&self, name: &str, default: i64, first: i64, last: i64) -> i64 {
        (self.setting)(name).and_then(|text| text.trim().parse().ok()).unwrap_or(default).clamp(first, last)
    }

    fn is_scheduler_on(&self) -> bool {
        (self.setting)("SchedulerEnabled").is_none_or(|text| !matches!(text.trim().to_ascii_lowercase().as_str(), "0" | "false" | ""))
    }

    /// The time from one poll to the next one.
    pub fn period_ms(&self) -> u64 {
        let automations = self.state.borrow().automations.clone();
        if !self.is_scheduler_on() || !automations.iter().any(Automation::runs) {
            return QUIET_PERIOD_MS;
        }
        let shortest = automations.iter().filter(|automation| automation.runs()).flat_map(|automation| &automation.triggers).filter_map(|trigger| if let When::Interval(period) = trigger.when { Some(period) } else { None }).min();
        let wanted = self.number("PollingIntervalMs", 1000, 1000, 60_000) as u64;
        shortest.map_or(wanted, |shortest| shortest.min(wanted)).max(1000)
    }

    /// Reads the file when it is new or changed.
    fn refresh(&self, registry: &ActionRegistry) {
        let file = state_of(&self.path);
        if self.state.borrow().file == Some(file) {
            return;
        }
        let read = if file.is_none() { Ok(Vec::new()) } else { self.read(registry) };
        let mut state = self.state.borrow_mut();
        state.file = Some(file);
        state.menu = None;
        match read {
            Ok(automations) => {
                for automation in automations.iter().filter(|automation| !automation.problems.is_empty()) {
                    self.system.log(&format!("automation {} is off: {}", if automation.id.is_empty() { "without an ID" } else { &automation.id }, automation.problems.join("; ")));
                }
                let known: HashSet<&str> = automations.iter().map(|automation| automation.id.as_str()).collect();
                state.runs.retain(|id, _| known.contains(id.as_str()));
                state.automations = Rc::new(automations);
            }
            // The old records would run although the file says something else.
            Err(problem) => {
                self.system.log(&problem);
                state.automations = Rc::default();
            }
        }
    }

    fn raw(&self) -> Result<Json, String> {
        let text = std::fs::read_to_string(&self.path).map_err(|error| format!("cannot read {}: {error}", self.path.display()))?;
        Json::parse(text.trim_start_matches('\u{FEFF}')).map_err(|problem| format!("cannot read {}: {problem}", self.path.display()))
    }

    fn read(&self, registry: &ActionRegistry) -> Result<Vec<Automation>, String> {
        let root = self.raw()?;
        Ok(read_records(records_of(&root)?, registry))
    }

    /// The battery now. A new sample is taken after `BatterySampleIntervalMs`.
    fn battery(&self, is_forced: bool) -> Option<Battery> {
        let now = self.system.ticks();
        {
            let state = self.state.borrow();
            if !is_forced && state.battery.is_some() && now < state.next_sample {
                return state.battery.clone();
            }
        }
        let battery = self.system.battery().map_err(|problem| self.system.log(&problem)).ok();
        let mut state = self.state.borrow_mut();
        state.next_sample = now + self.number("BatterySampleIntervalMs", 30_000, 1000, 3_600_000) as u64;
        if let Some(battery) = battery.as_ref().filter(|battery| battery.has_battery && battery.percent.is_some()) {
            let prunes = state.pruned_at.is_none_or(|time| battery.sampled_at - time >= DAY_SECONDS);
            let history = self.system.history();
            let saved = history.add(battery).and_then(|()| if prunes { history.remove_before(battery.sampled_at - self.number("BatteryHistoryRetentionDays", 30, 1, 365) * DAY_SECONDS) } else { Ok(()) });
            if let Err(problem) = saved {
                self.system.log(&format!("the battery history is not written: {problem}"));
            } else if prunes {
                state.pruned_at = Some(battery.sampled_at);
            }
        }
        state.battery = battery.clone();
        battery
    }

    /// The remaining time of Windows, or the one from the history. True: Windows told it.
    fn remaining(&self, battery: &Battery) -> Option<(i64, bool)> {
        battery.remaining_seconds.map(|seconds| (seconds, true)).or_else(|| {
            let samples = if battery.has_battery { self.system.history().recent(battery.sampled_at - TREND_SECONDS, TREND_SAMPLES).unwrap_or_default() } else { Vec::new() };
            estimate(&samples).map(|seconds| (seconds, false))
        })
    }

    /// `is_release`: the wider limits, which tell when a condition is over.
    fn passes(&self, condition: &Condition, is_release: bool) -> bool {
        let system = self.system.as_ref();
        match condition {
            Condition::Idle(milliseconds) => system.idle_ms() >= *milliseconds,
            Condition::WindowExists(selector) => !selector.windows(system).is_empty(),
            Condition::WindowActive(selector) => system.active().is_some_and(|window| selector.fits(window, system)),
            Condition::WindowTopmost(selector) => selector.windows(system).into_iter().any(|window| system.is_topmost(window)),
            Condition::Power(source) => self.battery(false).is_some_and(|battery| battery.source == *source),
            Condition::PercentAtMost(percent) => self.battery(false).and_then(|battery| battery.percent).is_some_and(|value| value <= percent + if is_release { PERCENT_RELEASE } else { 0 }),
            Condition::MinutesAtMost(minutes) => self.battery(false).and_then(|battery| self.remaining(&battery)).is_some_and(|(seconds, _)| seconds <= (minutes + if is_release { MINUTES_RELEASE } else { 0 }) * 60),
            Condition::Charging(is_charging) => self.battery(false).is_some_and(|battery| battery.is_charging == *is_charging),
            Condition::Any(children) => children.iter().any(|child| self.passes(child, is_release)),
            Condition::Not(child) => !self.passes(child, is_release),
        }
    }

    fn all_pass(&self, automation: &Automation, is_release: bool) -> bool {
        automation.conditions.iter().all(|condition| self.passes(condition, is_release))
    }

    /// Looks at all automations once and runs what is due.
    pub fn poll(&self, registry: &ActionRegistry) {
        self.refresh(registry);
        if !self.is_scheduler_on() {
            self.state.borrow_mut().last_poll = None;
            return;
        }
        // An action of an automation cannot start a second poll.
        if self.is_polling.replace(true) {
            return;
        }
        let now = self.system.local_time();
        let previous = self.state.borrow_mut().last_poll.replace(now);
        self.battery(false);
        let automations = self.state.borrow().automations.clone();
        for automation in automations.iter().filter(|automation| automation.runs()) {
            self.poll_one(automation, now, previous, registry);
        }
        self.is_polling.set(false);
    }

    fn poll_one(&self, automation: &Automation, now: i64, previous: Option<i64>, registry: &ActionRegistry) {
        let conditions_pass = self.all_pass(automation, false);
        let is_released = automation.on_enter && !self.all_pass(automation, true);
        let is_due = {
            let mut state = self.state.borrow_mut();
            let run = state.runs.entry(automation.id.clone()).or_default();
            run.conditions_pass = conditions_pass;
            run.is_armed |= is_released;
            // Every trigger counts its time, also when another one is due.
            let due = automation.triggers.iter().filter(|trigger| self.is_due(automation, trigger, run, now, previous)).count();
            due > 0 && conditions_pass && !run.is_running && (!automation.on_enter || run.is_armed)
        };
        if is_due {
            let _ = self.execute(automation, registry);
            if automation.on_enter {
                if let Some(run) = self.state.borrow_mut().runs.get_mut(&automation.id) {
                    run.is_armed = false;
                }
            }
        }
    }

    fn is_due(&self, automation: &Automation, trigger: &Trigger, run: &mut RunState, now: i64, previous: Option<i64>) -> bool {
        if trigger.is_over(now) {
            return false;
        }
        let ticks = self.system.ticks();
        let known = run.trigger(trigger, ticks);
        let schedule = match &trigger.when {
            When::Interval(period) => {
                if ticks < known.next_due {
                    return false;
                }
                // Missed times are left out, and the rhythm stays.
                known.next_due += ((ticks - known.next_due) / period + 1) * period;
                return true;
            }
            When::Schedule(schedule) => schedule,
        };
        let minute = now.div_euclid(60);
        if schedule.matches(now) && known.last_run != Some(minute) {
            (known.last_run, known.start_checked) = (Some(minute), true);
            return true;
        }
        if !automation.catch_up {
            return false;
        }
        let earliest = now - self.number("CatchUpMaximumHours", 24, 1, 24) * 3600;
        let from = if !std::mem::replace(&mut known.start_checked, true) {
            earliest
        } else {
            match previous.filter(|previous| now - previous > GAP_SECONDS) {
                Some(previous) => previous.max(earliest),
                None => return false,
            }
        };
        let missed = schedule.latest_before(now, from).filter(|time| !trigger.is_over(*time)).map(|time| time / 60);
        if missed.is_none() || missed == known.last_run {
            return false;
        }
        known.last_run = missed;
        true
    }

    fn execute(&self, automation: &Automation, registry: &ActionRegistry) -> ActionResult {
        let set_running = |is_running: bool| self.state.borrow_mut().runs.entry(automation.id.clone()).or_default().is_running = is_running;
        set_running(true);
        let started = self.system.local_time();
        let result = registry.run_from(Source::Automation, &automation.action, &ActionTrigger::default());
        set_running(false);
        if automation.logs_runs {
            self.system.log(&format!("automation {} ({}) {}: {}{}", automation.id, automation.name, if result.is_ok() { "completed" } else { "failed" }, automation.action, result.as_ref().err().map(|problem| format!(" - {problem}")).unwrap_or_default()));
        }
        if let (Err(problem), true) = (&result, automation.notifies) {
            self.system.note(&format!("Automation {}", automation.name), problem, 7000);
            registry.mark_told();
        }
        // The times that passed while the action was busy are left out.
        let ticks = self.system.ticks();
        let mut state = self.state.borrow_mut();
        let run = state.runs.entry(automation.id.clone()).or_default();
        run.last_result = Some((started, result.clone().map(|_| ())));
        for trigger in &automation.triggers {
            if let When::Interval(period) = trigger.when {
                let known = run.trigger(trigger, ticks);
                if ticks >= known.next_due {
                    known.next_due += ((ticks - known.next_due) / period + 1) * period;
                }
            }
        }
        result
    }

    fn find(&self, id: &str, registry: &ActionRegistry) -> Result<Automation, String> {
        self.refresh(registry);
        let automation = self.state.borrow().automations.iter().find(|automation| automation.id == id.trim()).cloned();
        automation.ok_or_else(|| format!("Automation not found: {id}"))
    }

    /// Runs an automation now. Its triggers do not count. Ok(false): its conditions are not met.
    fn run(&self, id: &str, registry: &ActionRegistry) -> ActionResult {
        let automation = self.find(id, registry)?;
        if !automation.problems.is_empty() {
            return Err(format!("Automation is invalid: {}", automation.problems.join("; ")));
        }
        self.check_free(&automation)?;
        if !self.all_pass(&automation, false) {
            return Ok(false);
        }
        self.execute(&automation, registry).map(|_| true)
    }

    fn check_free(&self, automation: &Automation) -> Result<(), String> {
        let is_running = self.state.borrow().runs.get(&automation.id).is_some_and(|run| run.is_running);
        if is_running { Err("Automation is already running".to_string()) } else { Ok(()) }
    }

    /// Runs only the action, also when a trigger or a condition is wrong.
    fn test(&self, id: &str, registry: &ActionRegistry) -> ActionResult {
        let automation = self.find(id, registry)?;
        self.check_free(&automation)?;
        self.execute(&automation, registry).map(|_| true)
    }

    /// The three actions that turn an automation on or off tell the new state.
    fn switch(&self, is_enabled: Option<bool>, invocation: &crate::actions::Invocation) -> ActionResult {
        let is_enabled = self.set_enabled(&invocation.text("automationId"), is_enabled, invocation.registry)?;
        invocation.registry.note_state(is_enabled);
        Ok(is_enabled)
    }

    /// Changes only `enabled` of one record in the file. `None` turns it to the other state.
    fn set_enabled(&self, id: &str, is_enabled: Option<bool>, registry: &ActionRegistry) -> ActionResult {
        let automation = self.find(id, registry)?;
        let is_enabled = is_enabled.unwrap_or(!automation.is_enabled);
        if is_enabled && !automation.problems.is_empty() {
            return Err(format!("Invalid automation cannot be enabled: {}", automation.problems.join("; ")));
        }
        let mut root = self.raw()?;
        let records = match &mut root {
            Json::Object(fields) => fields.iter_mut().find(|(name, _)| name == "automations").map(|(_, value)| value),
            _ => None,
        };
        if let Some(Json::List(records)) = records {
            for record in records.iter_mut().filter(|record| text_of(record.get("id")) == automation.id) {
                if let Json::Object(fields) = record {
                    fields.retain(|(name, _)| name != "enabled");
                    fields.push(("enabled".to_string(), is_enabled.into()));
                }
            }
        }
        write_whole(&self.path, root.write_lines().as_bytes())?;
        self.refresh(registry);
        Ok(is_enabled)
    }

    /// The records of the file for the settings page, and what is known of them now.
    fn page_state(&self, registry: &ActionRegistry) -> Json {
        self.refresh(registry);
        let read = if state_of(&self.path).is_none() { Ok(Vec::new()) } else { self.raw().and_then(|root| records_of(&root).map(<[Json]>::to_vec)) };
        let (records, problem) = read.map_or_else(|problem| (Vec::new(), Some(problem)), |records| (records, None));
        let mut state = vec![("schemaVersion", 1.into()), ("automations", page_records(&records, &read_records(&records, registry))), ("runtime", self.runtime()), ("availableActions", Json::List(registry.names().into_iter().map(|(_, name)| name.into()).collect()))];
        state.extend(problem.map(|problem| ("loadError", problem.into())));
        success(state)
    }

    fn runtime(&self) -> Json {
        let now = self.system.local_time();
        let automations = self.state.borrow().automations.clone();
        let next: Vec<Option<i64>> = automations.iter().map(|automation| if automation.runs() { self.next_run(automation).map(|time| (time - now).max(0)) } else { None }).collect();
        let due = |seconds: Option<i64>| {
            let mut fields = vec![("known".to_string(), Json::from(seconds.is_some()))];
            fields.extend(seconds.map(|seconds| ("secondsUntil".to_string(), Json::from(seconds as f64))));
            fields
        };
        let first = automations.iter().zip(&next).filter_map(|(automation, seconds)| seconds.map(|seconds| (seconds, automation))).min_by_key(|(seconds, _)| *seconds);
        let mut first_due = due(first.map(|(seconds, _)| seconds));
        first_due.extend(first.map(|(_, automation)| ("name".to_string(), automation.name.as_str().into())));
        let battery = self.battery(false).map_or(Json::Object(Vec::new()), |battery| object([("hasBattery", battery.has_battery.into()), ("percent", battery.percent.unwrap_or(-1).into()), ("charging", battery.is_charging.into()), ("powerSource", battery.source.name().into())]));
        let state = self.state.borrow();
        let runs = automations.iter().zip(&next).map(|(automation, seconds)| {
            let run = state.runs.get(&automation.id);
            let result = run.and_then(|run| run.last_result.as_ref()).map_or(Vec::new(), |(time, result)| {
                let mut fields = vec![("time".to_string(), Json::from(time_digits(*time))), ("ok".to_string(), result.is_ok().into())];
                fields.extend(result.as_ref().err().map(|problem| ("error".to_string(), problem.as_str().into())));
                fields
            });
            (automation.id.clone(), object([("running", run.is_some_and(|run| run.is_running).into()), ("lastResult", Json::Object(result)), ("nextDue", Json::Object(due(*seconds)))]))
        }).collect();
        object([("running", self.is_scheduler_on().into()), ("battery", battery), ("nextDue", Json::Object(first_due)), ("automations", Json::Object(runs))])
    }

    /// Writes the records of the page, only when all of them are good.
    fn save(&self, payload: &str, registry: &ActionRegistry) -> Result<Json, String> {
        let root = Json::parse(payload)?;
        if text_of(root.get("schemaVersion")) != "1" {
            return Err("Unsupported automation data schema".to_string());
        }
        let records = root.get("automations").and_then(Json::list).ok_or("Automation data must contain an automations array")?;
        let automations = read_records(records, registry);
        let problems: Vec<Json> = automations.iter().enumerate().filter(|(_, automation)| !automation.problems.is_empty()).map(|(place, automation)| object([("index", (place as u64).into()), ("id", automation.id.as_str().into()), ("errors", Json::List(automation.problems.iter().map(|problem| problem.as_str().into()).collect()))])).collect();
        if !problems.is_empty() {
            return Ok(object([("ok", false.into()), ("error", "Automation validation failed".into()), ("problems", problems.into())]));
        }
        // The page shows a damaged file as an empty list. A save would lose its records, so the file stays under another name.
        if state_of(&self.path).is_some() && self.raw().and_then(|root| records_of(&root).map(|_| ())).is_err() {
            std::fs::copy(&self.path, self.path.with_extension("json.damaged")).map_err(|error| format!("cannot keep the damaged {}: {error}", self.path.display()))?;
        }
        let kept: Vec<Json> = records.iter().zip(&automations).map(|(raw, automation)| clean(raw, automation)).collect();
        write_whole(&self.path, object([("schemaVersion", 1.into()), ("automations", kept.into())]).write_lines().as_bytes())?;
        self.refresh(registry);
        Ok(success(vec![("automations", page_records(records, &automations))]))
    }

    /// Answers a call of the settings page, see `is_page_call`.
    pub fn page_call(&self, name: &str, arguments: &[Json], registry: &ActionRegistry) -> Json {
        let text = text_of(arguments.first());
        let enabled = |is_enabled: bool| success(vec![("enabled", is_enabled.into())]);
        let answer = match name {
            "GetAutomations" => Ok(self.page_state(registry)),
            "SaveAutomations" => self.save(&text, registry),
            "RunAutomation" => self.run(&text, registry).map(|is_run| if is_run { success(Vec::new()) } else { object([("ok", false.into()), ("skipped", true.into()), ("error", "Automation conditions are not met".into())]) }),
            "TestAutomationAction" => self.test(&text, registry).map(|_| success(Vec::new())),
            "EnableAutomation" => self.set_enabled(&text, Some(true), registry).map(enabled),
            "DisableAutomation" => self.set_enabled(&text, Some(false), registry).map(enabled),
            "ToggleAutomation" => self.set_enabled(&text, None, registry).map(enabled),
            "ShowLowBatteryOsd" => self.show_battery().map(|_| success(Vec::new())),
            _ => self.show_sleep(registry).map(|_| success(Vec::new())),
        };
        // The page shows the problem.
        if answer.is_err() && matches!(name, "RunAutomation" | "TestAutomationAction") {
            registry.mark_told();
        }
        answer.unwrap_or_else(|problem| failure(&problem))
    }

    /// The time of the next run and the seconds until it. An interval counts from its own clock.
    fn next_run(&self, automation: &Automation) -> Option<i64> {
        let (now, ticks) = (self.system.local_time(), self.system.ticks());
        let mut state = self.state.borrow_mut();
        let run = state.runs.entry(automation.id.clone()).or_default();
        automation.triggers.iter().filter(|trigger| !trigger.is_over(now)).filter_map(|trigger| match &trigger.when {
            When::Interval(_) => Some(now + run.trigger(trigger, ticks).next_due.saturating_sub(ticks).div_ceil(1000) as i64),
            When::Schedule(schedule) => schedule.next_after(now),
        }.filter(|time| !trigger.is_over(*time))).min()
    }

    /// True for a known automation that is on. The answer comes from the last read of the file.
    pub fn is_enabled(&self, id: &str) -> bool {
        self.state.borrow().automations.iter().any(|automation| automation.id == id && automation.is_enabled)
    }

    /// The lines of the menu `Automations` of the icon. They are counted again in each new minute and after a change.
    pub fn menu(&self) -> Vec<MenuLine> {
        let now = self.system.local_time();
        if let Some((_, lines)) = self.state.borrow().menu.as_ref().filter(|(minute, _)| *minute == now.div_euclid(60)) {
            return lines.clone();
        }
        let automations = self.state.borrow().automations.clone();
        let is_on = self.is_scheduler_on();
        let clock = |time: i64| {
            let minute = time.div_euclid(60);
            let days = minute.div_euclid(1440) - now.div_euclid(DAY_SECONDS);
            let clock = format!("{:02}:{:02}", minute.rem_euclid(1440) / 60, minute.rem_euclid(60));
            match days {
                _ if time - now < 60 => "in less than a minute".to_string(),
                0 => format!("at {clock}"),
                1 => format!("tomorrow at {clock}"),
                days => format!("in {days} days at {clock}"),
            }
        };
        let name_of = |automation: &Automation| if automation.name.is_empty() { automation.id.clone() } else { automation.name.chars().take(100).collect() };
        // The settings window opens for a line that starts with `settings`.
        let page = |mode: &str, automation: &Automation| Some(format!("settings plugin-Automations {mode} {}", automation.id));
        let command = |action: &str, automation: &Automation| Some(format!("{action}({})", crate::action_text::quote_if_needed(&automation.id)));
        let next: Vec<Option<i64>> = automations.iter().map(|automation| if is_on && automation.runs() { self.next_run(automation) } else { None }).collect();
        let first = automations.iter().zip(&next).filter_map(|(automation, time)| time.map(|time| (time, automation))).min_by_key(|(time, _)| *time);
        let mut lines = vec![
            menu_text(if !is_on { "The scheduler is off".to_string() } else { first.map_or("Next: no known run".to_string(), |(time, automation)| format!("Next: {} {}", name_of(automation), clock(time))) }),
            MenuLine { action: Some("settings plugin-Automations".to_string()), ..menu_text("Open Automations") },
            MenuLine { lines: automations.iter().map(|automation| MenuLine { label: name_of(automation), action: command("RunAutomation", automation).filter(|_| automation.problems.is_empty()), is_checked: automation.is_enabled, lines: Vec::new() }).collect(), ..menu_text("Run automation") },
            MenuLine { lines: automations.iter().map(|automation| MenuLine { label: name_of(automation), action: page("extend", automation), is_checked: automation.is_enabled, lines: Vec::new() }).collect(), ..menu_text("Extend automation") },
        ];
        for (automation, time) in automations.iter().zip(&next).filter(|(automation, _)| automation.in_tray) {
            let passes = self.state.borrow().runs.get(&automation.id).is_some_and(|run| run.conditions_pass);
            let state = if !automation.problems.is_empty() {
                "State: invalid".to_string()
            } else if !automation.is_enabled {
                "State: disabled".to_string()
            } else if let Some(time) = time {
                format!("Next run {}{}", clock(*time), if passes { "" } else { ", when the conditions are met" })
            } else {
                "State: no known run".to_string()
            };
            let can_toggle = automation.is_enabled || automation.problems.is_empty();
            lines.push(MenuLine {
                label: name_of(automation),
                is_checked: automation.is_enabled,
                action: None,
                lines: vec![
                    menu_text(state),
                    MenuLine { action: command("RunAutomation", automation).filter(|_| automation.problems.is_empty()), ..menu_text("Run now") },
                    MenuLine { action: command("TestAutomationAction", automation).filter(|_| !automation.action.is_empty()), ..menu_text("Test action") },
                    MenuLine { action: command("ToggleAutomation", automation).filter(|_| can_toggle), ..menu_text(if automation.is_enabled { "Disable" } else { "Enable" }) },
                    MenuLine { action: page("edit", automation), ..menu_text("Edit") },
                    MenuLine { action: page("extend", automation), ..menu_text("Extend") },
                ],
            });
        }
        self.state.borrow_mut().menu = Some((now.div_euclid(60), lines.clone()));
        lines
    }

    fn show_battery(&self) -> ActionResult {
        let Some(battery) = self.battery(true).filter(|battery| battery.has_battery) else {
            self.system.note("Battery", "No system battery was found.", 5000);
            return Ok(false);
        };
        let percent = battery.percent.unwrap_or(-1);
        let state = if battery.is_charging { "charging" } else if battery.source == PowerSource::Battery { "discharging" } else { battery.source.name() };
        let remaining = self.remaining(&battery);
        let mut lines = vec![
            format!("{} - {state}", battery.percent.map_or("Charge unknown".to_string(), |percent| format!("{percent}%"))),
            remaining.map_or("Remaining time unknown".to_string(), |(seconds, is_told)| format!("{} {}remaining", duration_text(seconds), if is_told { "" } else { "estimated " })),
        ];
        let mut urgency = Urgency::Normal;
        match self.system.battery_policy() {
            Ok(policy) => {
                if battery.percent.is_some() {
                    urgency = if percent <= policy.critical_level { Urgency::Critical } else if percent <= policy.low_level { Urgency::Warning } else { Urgency::Normal };
                }
                lines.push(format!("Low {}%: {}; critical {}%: {}", policy.low_level, policy.low_action, policy.critical_level, policy.critical_action));
                if let Some((seconds, false)) = remaining.filter(|_| !battery.is_charging && percent > policy.critical_level) {
                    lines.push(format!("Estimated critical level in {}", duration_text((seconds as f64 * f64::from(percent - policy.critical_level) / f64::from(percent)).round() as i64)));
                }
            }
            Err(problem) => {
                self.system.log(&problem);
                lines.push("Windows battery policy is unavailable.".to_string());
            }
        }
        let (text, milliseconds) = (lines.join("\n"), if urgency == Urgency::Critical { 9000 } else { 6000 });
        match battery.percent {
            Some(percent) => self.system.note_with_bar("Battery", &text, milliseconds, Bar { percent: percent.clamp(0, 100) as u8, urgency }),
            None => self.system.note("Battery", &text, milliseconds),
        }
        Ok(true)
    }

    fn show_sleep(&self, registry: &ActionRegistry) -> ActionResult {
        self.refresh(registry);
        let now = self.system.local_time();
        let automations = self.state.borrow().automations.clone();
        let own = automations.iter().filter(|automation| self.is_scheduler_on() && automation.runs() && is_sleep_action(&automation.action)).filter_map(|automation| Some((self.next_run(automation)? - now, format!("Automation: {}", automation.name), "no"))).min_by_key(|(seconds, ..)| *seconds);
        let after = self.battery(false).filter(|battery| battery.source != PowerSource::Unknown).and_then(|battery| self.system.sleep_after(battery.source).map_err(|problem| self.system.log(&problem)).ok());
        let windows = after.filter(|seconds| *seconds > 0).map(|seconds| ((i64::from(seconds) - (self.system.idle_ms() / 1000) as i64).max(0), "Windows power plan".to_string(), "yes"));
        let first = own.into_iter().chain(windows).min_by_key(|(seconds, ..)| *seconds);
        let text = match &first {
            Some((seconds, source, resets)) => format!("{}\nSource: {source}\nActivity resets countdown: {resets}", duration_text(*seconds)),
            None if after == Some(0) => "Never on the current power source".to_string(),
            None => "Sleep time is unknown".to_string(),
        };
        self.system.note("Time until sleep", &text, 7000);
        Ok(first.is_some())
    }

    /// Runs a step for each window that the selector finds and that may be changed. The answer is true when one step worked.
    fn for_windows(&self, selector: &str, what: &str, step: impl Fn(WindowId) -> Result<(), String>) -> ActionResult {
        let selector = Selector::parse(selector)?;
        let mut is_done = false;
        for window in selector.windows(self.system.as_ref()) {
            let title = self.system.reader().title(window);
            if !self.system.may_change(window) {
                self.system.log(&format!("{what}: skipped the blocked window \"{title}\""));
                continue;
            }
            match step(window) {
                Ok(()) => is_done = true,
                Err(problem) => self.system.log(&format!("{what} \"{title}\": {problem}")),
            }
        }
        Ok(is_done)
    }
}

/// The actions of the plugin.
pub struct AutomationsModule {
    pub automations: Rc<Automations>,
}

impl Module for AutomationsModule {
    fn id(&self) -> &'static str {
        "Automations"
    }

    fn actions(&self) -> Vec<Action> {
        type Step = fn(&Automations, &crate::actions::Invocation) -> ActionResult;
        let action = |name: &'static str, description: &'static str, params: Vec<Param>, step: Step| {
            let automations = self.automations.clone();
            Action { name, description, params, handler: Box::new(move |invocation| step(&automations, invocation)) }
        };
        let id = || vec![Param::required("automationId")];
        vec![
            action("RunAutomation", "Run an automation now, when its conditions are met", id(), |automations, invocation| {
                let is_run = automations.run(&invocation.text("automationId"), invocation.registry)?;
                if !is_run {
                    automations.system.note("Automations", "The conditions of the automation are not met", 4000);
                }
                Ok(is_run)
            }),
            action("TestAutomationAction", "Run only the action of an automation", id(), |automations, invocation| automations.test(&invocation.text("automationId"), invocation.registry)),
            action("EnableAutomation", "Enable an automation", id(), |automations, invocation| automations.switch(Some(true), invocation)),
            action("DisableAutomation", "Disable an automation", id(), |automations, invocation| automations.switch(Some(false), invocation)),
            action("ToggleAutomation", "Enable or disable an automation", id(), |automations, invocation| automations.switch(None, invocation)),
            action("PreventSleep", "Send a key that keeps the computer awake", vec![Param::optional("hotkey", "RShift")], |automations, invocation| automations.system.tap(key_of(&invocation.text("hotkey"))?).map(|()| true)),
            action("ShowLowBatteryOsd", "Show the battery and what Windows does at its low levels", vec![], |automations, _| automations.show_battery()),
            action("ShowTimeUntilSleep", "Show the time until the computer sleeps", vec![], |automations, invocation| automations.show_sleep(invocation.registry)),
            action("StartFakeScreensaver", "Cover the monitors with black. This does not lock the computer", vec![Param::optional("hotkeyToExit", "Escape"), Param::optional("hotkeyToKeepAwake", "RShift"), Param::optional("sendHotkeyIntervalSec", "10")], |automations, invocation| {
                let monitors = (automations.setting)("FakeScreensaverMonitors").unwrap_or_default().split([',', ';']).filter_map(|text| text.trim().parse().ok()).collect();
                let seconds: u64 = invocation.text("sendHotkeyIntervalSec").trim().parse().map_err(|_| "sendHotkeyIntervalSec must be a number of seconds".to_string())?;
                automations.system.start_screensaver(ScreensaverStart { monitors, exit_hotkey: invocation.text("hotkeyToExit").trim().to_string(), awake_key: key_of(&invocation.text("hotkeyToKeepAwake"))?, awake_ms: seconds.clamp(1, 86_400) * 1000 }).map(|()| true)
            }),
            action("StopFakeScreensaver", "Take the black screens away", vec![], |automations, _| Ok(automations.system.stop_screensaver())),
            action("NormalizeMatchingWindows", "Remove from the top, lower, minimize or close windows by a selector such as ahk_exe notepad.exe", vec![Param::required("windowSelector"), Param::required("operations")], |automations, invocation| {
                let operations = operations_of(&invocation.text("operations"))?;
                automations.for_windows(&invocation.text("windowSelector"), "NormalizeMatchingWindows", |window| operations.iter().try_for_each(|operation| automations.system.apply(window, *operation)))
            }),
            action("DismissMatchingWindows", "Send a key to windows by a selector, without making them active", vec![Param::required("windowSelector"), Param::optional("hotkey", "{Escape}")], |automations, invocation| {
                let key = key_of(&invocation.text("hotkey"))?;
                automations.for_windows(&invocation.text("windowSelector"), "DismissMatchingWindows", |window| automations.system.send_key_to(window, key))
            }),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cron::time_of;

    /// Window 1 is Notepad on top, window 2 is a player, window 3 is blocked.
    struct TestSystem {
        time: Cell<i64>,
        ticks: Cell<u64>,
        idle: Cell<u64>,
        active: Cell<WindowId>,
        battery: RefCell<Battery>,
        bars: RefCell<Vec<(u32, Bar)>>,
        samples: RefCell<Vec<Battery>>,
        done: RefCell<Vec<String>>,
        logged: RefCell<Vec<String>>,
    }

    impl WindowReader for TestSystem {
        fn program(&self, id: WindowId) -> String {
            ["", "Notepad.exe", "player.exe", "explorer.exe"][id as usize].to_string()
        }
        fn path(&self, id: WindowId) -> String {
            format!("C:\\Programs\\{}", self.program(id))
        }
        fn class_name(&self, id: WindowId) -> String {
            ["", "Notepad", "Player", "Shell_TrayWnd"][id as usize].to_string()
        }
        fn title(&self, id: WindowId) -> String {
            ["", "Заметки - Notepad", "Song", ""][id as usize].to_string()
        }
    }

    impl BatteryHistory for TestSystem {
        fn add(&self, sample: &Battery) -> Result<(), String> {
            self.samples.borrow_mut().push(sample.clone());
            Ok(())
        }
        fn recent(&self, since: i64, count: usize) -> Result<Vec<Battery>, String> {
            Ok(self.samples.borrow().iter().filter(|sample| sample.sampled_at >= since).take(count).cloned().collect())
        }
        fn remove_before(&self, time: i64) -> Result<(), String> {
            self.samples.borrow_mut().retain(|sample| sample.sampled_at >= time);
            Ok(())
        }
    }

    impl TestSystem {
        fn note_done(&self, text: String) -> Result<(), String> {
            self.done.borrow_mut().push(text);
            Ok(())
        }
    }

    impl AutomationSystem for TestSystem {
        fn local_time(&self) -> i64 {
            self.time.get()
        }
        fn ticks(&self) -> u64 {
            self.ticks.get()
        }
        fn idle_ms(&self) -> u64 {
            self.idle.get()
        }
        fn windows(&self) -> Vec<WindowId> {
            vec![1, 2, 3]
        }
        fn active(&self) -> Option<WindowId> {
            Some(self.active.get()).filter(|window| *window != 0)
        }
        fn is_topmost(&self, window: WindowId) -> bool {
            window == 1
        }
        fn process_of(&self, window: WindowId) -> u32 {
            window as u32 * 10
        }
        fn reader(&self) -> &dyn WindowReader {
            self
        }
        fn may_change(&self, window: WindowId) -> bool {
            window != 3
        }
        fn apply(&self, window: WindowId, operation: WindowOperation) -> Result<(), String> {
            self.note_done(format!("{operation:?} {window}"))
        }
        fn send_key_to(&self, window: WindowId, key: Key) -> Result<(), String> {
            self.note_done(format!("{} to {window}", key.name()))
        }
        fn tap(&self, key: Key) -> Result<(), String> {
            self.note_done(format!("tap {}", key.name()))
        }
        fn battery(&self) -> Result<Battery, String> {
            Ok(self.battery.borrow().clone())
        }
        fn battery_policy(&self) -> Result<BatteryPolicy, String> {
            Ok(BatteryPolicy { low_level: 20, low_action: "Do nothing".to_string(), critical_level: 5, critical_action: "Hibernate".to_string() })
        }
        fn sleep_after(&self, source: PowerSource) -> Result<u32, String> {
            Ok(if source == PowerSource::Battery { 600 } else { 0 })
        }
        fn history(&self) -> &dyn BatteryHistory {
            self
        }
        fn start_screensaver(&self, start: ScreensaverStart) -> Result<(), String> {
            self.note_done(format!("screensaver {:?} {} {} {}", start.monitors, start.exit_hotkey, start.awake_key.name(), start.awake_ms))
        }
        fn stop_screensaver(&self) -> bool {
            false
        }
        fn note(&self, title: &str, text: &str, _milliseconds: u32) {
            let _ = self.note_done(format!("{title}: {text}"));
        }
        fn note_with_bar(&self, title: &str, text: &str, milliseconds: u32, bar: Bar) {
            self.note(title, text, milliseconds);
            self.bars.borrow_mut().push((milliseconds, bar));
        }
        fn log(&self, text: &str) {
            self.logged.borrow_mut().push(text.to_string());
        }
    }

    struct Plan {
        system: Rc<TestSystem>,
        automations: Rc<Automations>,
        registry: ActionRegistry,
        path: PathBuf,
        calls: Rc<RefCell<Vec<String>>>,
    }

    impl Drop for Plan {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.path);
        }
    }

    /// The actions that the records of the tests run.
    struct Examples(Rc<RefCell<Vec<String>>>);

    impl Module for Examples {
        fn id(&self) -> &'static str {
            "Examples"
        }
        fn actions(&self) -> Vec<Action> {
            let (good, bad) = (self.0.clone(), self.0.clone());
            vec![
                Action { name: "Example", description: "", params: vec![Param::optional("text", "example")], handler: Box::new(move |invocation| {
                    good.borrow_mut().push(invocation.text("text"));
                    Ok(true)
                }) },
                Action { name: "Fail", description: "", params: vec![], handler: Box::new(move |_| {
                    bad.borrow_mut().push("fail".to_string());
                    Err("no luck".to_string())
                }) },
            ]
        }
    }

    const START: (i64, i64, i64) = (2026, 11, 4);

    fn plan(name: &str, records: &str) -> Plan {
        let path = std::env::temp_dir().join(format!("haribol-automations-{name}-{}.json", std::process::id()));
        let system = Rc::new(TestSystem {
            time: Cell::new(time_of(START, 10, 0, 0)),
            ticks: Cell::new(0),
            idle: Cell::new(0),
            active: Cell::new(1),
            bars: RefCell::default(),
            battery: RefCell::new(Battery { sampled_at: 100_000, source: PowerSource::Battery, is_charging: false, has_battery: true, percent: Some(50), remaining_seconds: None }),
            samples: RefCell::default(),
            done: RefCell::default(),
            logged: RefCell::default(),
        });
        let automations = Rc::new(Automations::new(system.clone(), path.clone(), Rc::new(|name| (name == "FakeScreensaverMonitors").then(|| "2; x,1".to_string()))));
        let (mut registry, calls) = (ActionRegistry::default(), Rc::new(RefCell::default()));
        registry.add_module(&Examples(calls.clone())).unwrap();
        registry.add_module(&AutomationsModule { automations: automations.clone() }).unwrap();
        let plan = Plan { system, automations, registry, path, calls };
        plan.write(records);
        plan
    }

    impl Plan {
        fn write(&self, records: &str) {
            std::fs::write(&self.path, format!("{{\"schemaVersion\":1,\"automations\":[{records}]}}")).unwrap();
        }
        fn poll(&self) -> usize {
            self.automations.poll(&self.registry);
            self.calls.borrow().len()
        }
        fn at(&self, hour: i64, minute: i64, second: i64) -> usize {
            self.system.time.set(time_of(START, hour, minute, second));
            self.poll()
        }
        fn act(&self, text: &str) -> ActionResult {
            self.registry.run(text, &ActionTrigger::default())
        }
        fn problems(&self) -> Vec<String> {
            self.automations.refresh(&self.registry);
            self.automations.state.borrow().automations.iter().flat_map(|automation| automation.problems.clone()).collect()
        }
    }

    fn record(id: &str, action: &str, trigger: &str, more: &str) -> String {
        format!("{{\"id\":\"{id}\",\"name\":\"{id} name\",\"enabled\":true,\"action\":\"{action}\",\"triggers\":[{trigger}]{more}}}")
    }

    const EACH_MINUTE: &str = "{\"type\":\"schedule\",\"value\":\"* * * * *\"}";

    #[test]
    fn a_schedule_runs_once_in_its_minute() {
        let plan = plan("minute", &record("test", "Example()", EACH_MINUTE, ""));
        assert_eq!((plan.poll(), plan.at(10, 0, 30), plan.at(10, 1, 0), plan.at(10, 1, 59)), (1, 1, 2, 2));
        assert_eq!(plan.automations.period_ms(), 1000);
    }

    #[test]
    fn an_interval_leaves_missed_times_out() {
        let plan = plan("interval", &record("test", "Example()", "{\"type\":\"interval\",\"value\":1000}", ""));
        assert_eq!(plan.poll(), 0);
        plan.system.ticks.set(5500);
        assert_eq!((plan.poll(), plan.poll()), (1, 1));
        plan.system.ticks.set(6000);
        assert_eq!(plan.poll(), 2, "the rhythm stays");
    }

    #[test]
    fn an_old_trigger_does_not_run_and_two_triggers_run_once() {
        let old = "{\"type\":\"schedule\",\"value\":\"* * * * *\",\"expires\":\"2026-11-03\"}";
        assert_eq!(plan("old", &record("test", "Example()", old, "")).poll(), 0);
        assert_eq!(plan("two", &record("test", "Example()", &format!("{EACH_MINUTE},{{\"type\":\"schedule\",\"value\":\"0 10 * * *\"}}"), "")).poll(), 1);
    }

    #[test]
    fn on_enter_waits_until_the_condition_was_false() {
        let plan = plan("enter", &record("test", "Example()", EACH_MINUTE, ",\"conditions\":[{\"type\":\"idle\",\"value\":1000}],\"options\":{\"conditionMode\":\"on-enter\"}"));
        plan.system.idle.set(2000);
        assert_eq!((plan.poll(), plan.at(10, 1, 0)), (1, 1));
        plan.system.idle.set(0);
        assert_eq!(plan.at(10, 2, 0), 1);
        plan.system.idle.set(2000);
        assert_eq!(plan.at(10, 3, 0), 2);
    }

    #[test]
    fn a_missed_schedule_runs_late_only_with_catch_up() {
        let trigger = "{\"type\":\"schedule\",\"value\":\"30 9 * * *\"}";
        assert_eq!(plan("late-off", &record("test", "Example()", trigger, "")).poll(), 0);
        let late = plan("late", &record("test", "Example()", trigger, ",\"options\":{\"catchUp\":1}"));
        assert_eq!((late.poll(), late.at(10, 0, 5)), (1, 1));
        // The computer slept over the next one.
        late.system.time.set(time_of((2026, 11, 5), 12, 0, 0));
        assert_eq!((late.poll(), late.poll()), (2, 2));
    }

    #[test]
    fn a_run_checks_the_conditions_and_a_test_does_not() {
        let plan = plan("run", &record("test", "Example()", EACH_MINUTE, ",\"conditions\":[{\"type\":\"idle\",\"value\":1000}]"));
        assert_eq!((plan.act("RunAutomation(test)"), plan.calls.borrow().len()), (Ok(false), 0));
        assert_eq!((plan.act("TestAutomationAction(test)"), plan.calls.borrow().len()), (Ok(true), 1));
        assert_eq!(plan.act("RunAutomation(gone)"), Err("Automation not found: gone".to_string()));
    }

    #[test]
    fn a_failed_action_does_not_stop_the_others_and_a_loop_ends() {
        let plan = plan("fail", &[record("test", "Fail()", EACH_MINUTE, ",\"options\":{\"notifyOnError\":true}"), record("loop", "RunAutomation(loop)", EACH_MINUTE, ""), record("second", "Example(healthy)", EACH_MINUTE, "")].join(","));
        plan.poll();
        assert_eq!(*plan.calls.borrow(), ["fail", "healthy"]);
        assert_eq!(*plan.system.done.borrow(), ["Automation test name: no luck"]);
        assert!(plan.system.logged.borrow().iter().any(|line| line.contains("loop") && line.contains("already running")));
    }

    #[test]
    fn conditions_look_at_windows_and_the_battery() {
        let plan = plan("conditions", "");
        let passes = |text: &str, is_release: bool| plan.automations.passes(&read_condition(&Json::parse(text).unwrap(), 1, "Condition").unwrap(), is_release);
        let window = |kind: &str, selector: &str| passes(&format!("{{\"type\":\"window-{kind}\",\"value\":\"{selector}\"}}"), false);
        assert!(window("exists", "ahk_exe notepad.exe") && window("exists", "Заметки ahk_class Notepad") && window("exists", "ahk_pid 20") && window("exists", "ahk_id 0x2"));
        assert!(!window("exists", "заметки") && !window("exists", "ahk_class notepad") && !window("exists", "Song ahk_exe notepad.exe"));
        assert!(window("active", "A") && window("active", "ahk_exe notepad.exe") && !window("active", "Song"));
        assert!(window("topmost", "ahk_exe notepad.exe") && !window("topmost", "Song"));
        // 50 percent is over a limit of 48, but not far enough to end it.
        let percent = "{\"type\":\"battery-percent-at-most\",\"value\":48}";
        assert_eq!((passes(percent, false), passes(percent, true)), (false, true));
        assert!(passes("{\"type\":\"or\",\"value\":[{\"type\":\"charging\",\"value\":true},{\"type\":\"not\",\"value\":{\"type\":\"power-source\",\"value\":\"ac\"}}]}", false));
        assert!(!passes("{\"type\":\"battery-minutes-at-most\",\"value\":60}", false), "the time is unknown");
    }

    #[test]
    fn wrong_records_have_problems_and_do_not_run() {
        let plan = plan("wrong", &[
            record("one", "Nothing()", EACH_MINUTE, ""),
            record("two", "Example()", "{\"type\":\"interval\",\"value\":\"500\"}", ",\"conditions\":[{\"type\":\"idle\",\"value\":\"soon\"}]"),
            record("two", "Example()", EACH_MINUTE, ",\"options\":{\"conditionMode\":\"on-enter\"}"),
        ].join(","));
        assert_eq!(plan.problems(), [
            "unknown action \"Nothing\"",
            "Trigger 1: interval must be at least 1000 ms and less than 60000 ms",
            "Condition 1 idle milliseconds must be an integer",
            "on-enter requires at least one condition",
            "Duplicate automation ID: two",
        ]);
        assert_eq!((plan.poll(), plan.automations.period_ms()), (0, QUIET_PERIOD_MS));
        assert!(plan.act("EnableAutomation(one)").unwrap_err().starts_with("Invalid automation cannot be enabled"));
        std::fs::write(&plan.path, "{\"schemaVersion\":2}").unwrap();
        plan.poll();
        assert_eq!(plan.system.logged.borrow().last().unwrap(), "automations.json has an unsupported schema version");
    }

    #[test]
    fn a_toggle_changes_only_the_flag_in_the_file() {
        let plan = plan("toggle", &record("test", "Example()", EACH_MINUTE, ",\"later\":{\"kept\":[1,\"два\"]}"));
        assert_eq!((plan.act("ToggleAutomation(test)"), plan.poll()), (Ok(false), 0));
        let text = std::fs::read_to_string(&plan.path).unwrap();
        assert!(text.contains("\n") && Json::parse(&text).unwrap().get("automations").unwrap().list().unwrap()[0].get("later").unwrap().write() == "{\"kept\":[1,\"два\"]}");
        assert_eq!((plan.act("EnableAutomation(test)"), plan.poll()), (Ok(true), 1));
        // Another program wrote the file.
        plan.write("");
        assert_eq!((plan.at(10, 1, 0), plan.automations.menu().len()), (1, 4));
    }

    #[test]
    fn the_page_reads_and_saves_the_records() {
        let plan = plan("page", &[record("test", "Example()", EACH_MINUTE, ",\"conditions\":[{\"type\":\"idle\",\"value\":1000}]"), record("bad", "Nothing()", EACH_MINUTE, "")].join(","));
        let call = |name: &str, text: &str| plan.automations.page_call(name, &[text.into()], &plan.registry);
        let state = call("GetAutomations", "");
        let shown = state.get("automations").and_then(Json::list).unwrap();
        assert_eq!((shown[0].get("enabled"), shown[1].get("enabled")), (Some(&true.into()), Some(&false.into())));
        assert_eq!((shown[0].get("validationErrors").unwrap().write(), shown[1].get("validationErrors").unwrap().list().unwrap().len()), ("[]".to_string(), 1));
        assert_eq!(shown[0].get("options").unwrap().write(), "{\"catchUp\":false,\"conditionMode\":\"each-trigger\",\"logRuns\":true,\"notifyOnError\":false,\"showInTray\":false}");
        assert_eq!(state.get("runtime").unwrap().get("nextDue").unwrap().write(), "{\"known\":true,\"secondsUntil\":60,\"name\":\"test name\"}");
        assert_eq!(state.get("runtime").unwrap().get("battery").unwrap().number_of("percent"), Some(50.0));
        assert_eq!(call("RunAutomation", "test").write(), "{\"ok\":false,\"skipped\":true,\"error\":\"Automation conditions are not met\"}");
        assert_eq!((call("TestAutomationAction", "test").write(), call("ToggleAutomation", "test").write()), ("{\"ok\":true}".to_string(), "{\"ok\":true,\"enabled\":false}".to_string()));
        let runtime = call("GetAutomations", "").get("runtime").unwrap().get("automations").unwrap().get("test").unwrap().write();
        assert_eq!(runtime, "{\"running\":false,\"lastResult\":{\"time\":\"20261104100000\",\"ok\":true},\"nextDue\":{\"known\":false}}");

        let save = |records: &str| call("SaveAutomations", &format!("{{\"schemaVersion\":1,\"automations\":[{records}]}}"));
        let before = std::fs::read_to_string(&plan.path).unwrap();
        let refused = save(&record("new", "Nothing()", EACH_MINUTE, ""));
        assert_eq!((refused.text_of("error"), refused.get("problems").unwrap().list().unwrap()[0].text_of("id")), ("Automation validation failed", "new"));
        assert_eq!(std::fs::read_to_string(&plan.path).unwrap(), before);
        assert_eq!(save(&record("new", "Example()", EACH_MINUTE, ",\"_uiId\":7")).get("ok"), Some(&true.into()));
        let saved = std::fs::read_to_string(&plan.path).unwrap();
        assert!(saved.contains("\"id\": \"new\"") && !saved.contains("_uiId") && plan.poll() == 2);
        // A damaged file stays under another name.
        std::fs::write(&plan.path, "{damaged").unwrap();
        assert!(!call("GetAutomations", "").text_of("loadError").is_empty());
        assert_eq!(save("").get("ok"), Some(&true.into()));
        let damaged = plan.path.with_extension("json.damaged");
        assert_eq!(std::fs::read_to_string(&damaged).unwrap(), "{damaged");
        std::fs::remove_file(damaged).unwrap();
        assert_eq!(call("SaveAutomations", "{}").text_of("error"), "Unsupported automation data schema");
    }

    #[test]
    fn the_battery_history_tells_the_remaining_time() {
        let sample = |at: i64, percent: i32| Battery { sampled_at: at, source: PowerSource::Battery, is_charging: false, has_battery: true, percent: Some(percent), remaining_seconds: None };
        assert_eq!(estimate(&[sample(0, 60), sample(1800, 55), sample(3600, 50)]), Some(18_000));
        assert_eq!((estimate(&[sample(0, 60), sample(3600, 50)]), estimate(&[sample(0, 60), sample(100, 55), sample(200, 50)]), estimate(&[])), (None, None, None));
        let plan = plan("battery", "");
        plan.system.samples.borrow_mut().extend([sample(96_400, 60), sample(98_200, 55), sample(100_000 - 31 * DAY_SECONDS, 90)]);
        assert_eq!(plan.act("ShowLowBatteryOsd()"), Ok(true));
        assert_eq!(plan.system.done.borrow()[0], "Battery: 50% - discharging\n5:00:00 estimated remaining\nLow 20%: Do nothing; critical 5%: Hibernate\nEstimated critical level in 4:30:00");
        assert_eq!(plan.system.samples.borrow().len(), 3, "one new sample, and the very old one is gone");
        // The bar has the color of the levels of Windows.
        for percent in [20, 5] {
            plan.system.battery.borrow_mut().percent = Some(percent);
            assert_eq!(plan.act("ShowLowBatteryOsd()"), Ok(true));
        }
        assert_eq!(*plan.system.bars.borrow(), [(6000, Bar { percent: 50, urgency: Urgency::Normal }), (6000, Bar { percent: 20, urgency: Urgency::Warning }), (9000, Bar { percent: 5, urgency: Urgency::Critical })]);
    }

    #[test]
    fn the_time_until_sleep_is_the_earliest_known() {
        let plan = plan("sleep", "");
        plan.system.idle.set(60_000);
        plan.act("ShowTimeUntilSleep()").unwrap();
        plan.system.battery.borrow_mut().source = PowerSource::Outlet;
        plan.system.ticks.set(40_000);
        plan.act("ShowTimeUntilSleep()").unwrap();
        assert_eq!(*plan.system.done.borrow(), ["Time until sleep: 0:09:00\nSource: Windows power plan\nActivity resets countdown: yes", "Time until sleep: Never on the current power source"]);
        assert!(is_sleep_action("SleepComputer()") && is_sleep_action(" suspend (1)") && !is_sleep_action("PreventSleep()") && !is_sleep_action("Suspend"));
    }

    #[test]
    fn window_actions_leave_blocked_windows_alone() {
        let plan = plan("windows", "");
        assert_eq!(plan.act("NormalizeMatchingWindows(\"ahk_exe notepad.exe\", \"remove-topmost+Lower\")"), Ok(true));
        assert_eq!(plan.act("NormalizeMatchingWindows(\"ahk_exe explorer.exe\", close)"), Ok(false));
        assert_eq!(plan.act("DismissMatchingWindows(Song)"), Ok(true));
        assert_eq!(plan.act("PreventSleep()"), Ok(true));
        assert_eq!(plan.act("StartFakeScreensaver()"), Ok(true));
        assert_eq!(*plan.system.done.borrow(), ["RemoveTopmost 1", "Lower 1", "Esc to 2", "tap RShift", "screensaver [2, 1] Escape RShift 10000"]);
        assert!(plan.act("NormalizeMatchingWindows(Song, explode)").is_err() && plan.act("DismissMatchingWindows(Song, Bogus)").is_err() && plan.act("DismissMatchingWindows(\"ahk_exe\")").is_err());
    }

    #[test]
    fn the_menu_has_the_next_run_and_the_pinned_records() {
        let plan = plan("menu", &[record("a b", "Example()", "{\"type\":\"schedule\",\"value\":\"5 9 * * *\"}", ",\"options\":{\"showInTray\":true}"), record("bad", "Nothing()", EACH_MINUTE, "")].join(","));
        plan.poll();
        let lines = plan.automations.menu();
        let labels: Vec<&str> = lines.iter().map(|line| line.label.as_str()).collect();
        assert_eq!(labels, ["Next: a b name tomorrow at 09:05", "Open Automations", "Run automation", "Extend automation", "a b name"]);
        assert_eq!((lines[2].lines[0].action.is_some(), lines[2].lines[1].action.is_some()), (true, false));
        assert_eq!((lines[1].action.as_deref(), lines[3].lines[1].action.as_deref()), (Some("settings plugin-Automations"), Some("settings plugin-Automations extend bad")));
        assert_eq!(lines[4].lines[4].action.as_deref(), Some("settings plugin-Automations edit a b"));
        assert_eq!(lines[4].lines[0].label, "Next run tomorrow at 09:05");
        assert_eq!((plan.act(lines[2].lines[0].action.as_ref().unwrap()), plan.calls.borrow().len()), (Ok(true), 1));
    }
}
