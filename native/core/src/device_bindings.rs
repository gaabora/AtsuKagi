//! The assignments of Device Input: which button of which device runs which action, the file `device-input-bindings.json`, and the queue of actions that wait. It follows `includes/DeviceInputBindings.ahk` and `includes/WindowsDeviceInputBindingStore.ahk`.
//! Actions are off until the user starts them. A changed device, a full queue, a late action or a failed action turns them off again.

use crate::action_text::{bind, parse_call, quote_if_needed, write_call};
use crate::actions::ActionRegistry;
use crate::device_gestures::{is_gesture, Gestures};
use crate::device_input::{path_key, Control};
use crate::device_profile::{ending, hid_parts, is_control_name, upper_hex, Profile};
use crate::json::{object, Json};
use crate::keys::{Key, ModifierKind};
use std::collections::{BTreeMap, VecDeque};
use std::path::{Path, PathBuf};

const QUEUE_LIMIT: usize = 128;
/// An action that waited longer than this comes as a surprise, so it does not run.
const OLDEST_MS: u64 = 1000;

/// The exact input of an assignment. All four parts must fit, so a wrong device never runs an action.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Source {
    pub path: String,
    pub id: String,
    pub profile: String,
    pub layout: String,
}

impl Source {
    fn read(target: &Json) -> Option<Source> {
        let part = |name: &str| target.get(name).and_then(Json::text).filter(|text| !text.is_empty()).map(str::to_string);
        Some(Source { path: part("path")?, id: part("id")?, profile: part("profile")?, layout: part("layout")? })
    }

    fn json(&self) -> Json {
        object([("path", self.path.as_str().into()), ("id", self.id.as_str().into()), ("profile", self.profile.as_str().into()), ("layout", self.layout.as_str().into())])
    }

    /// Upper and lower case are the same, as in the AutoHotkey version.
    fn is_same(&self, other: &Source) -> bool {
        [(&self.path, &other.path), (&self.id, &other.id), (&self.profile, &other.profile), (&self.layout, &other.layout)].iter().all(|(own, their)| !own.is_empty() && own.eq_ignore_ascii_case(their))
    }
}

/// One saved input. An action is `{"name": ..., "params": [...]}`, or a text in old files.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Record {
    pub source: Source,
    /// The gestures too. In the file they are in a field of their own: the AutoHotkey version ignores it, and drops it when it saves the input.
    pub bindings: BTreeMap<String, Json>,
    pub profile: Profile,
    /// The programs do not get the key combinations and the media keys of this input (`device_own_keys`). The AutoHotkey version ignores this field and drops it when it saves the input.
    pub has_own_keys: bool,
}

pub type Records = BTreeMap<String, Record>;

pub trait BindingStore {
    /// None: there is no file yet.
    fn load(&self) -> Result<Option<Json>, String>;
    fn save(&self, file: &Json) -> Result<(), String>;
    fn place(&self) -> String;
}

pub struct FileStore(pub PathBuf);

/// Writes `<file>.pending` and then puts it in the place of the file. When this fails the old file stays, and the pending file stays for a look at it.
pub fn write_with_pending(path: &Path, text: &str) -> Result<(), String> {
    let mut pending = path.as_os_str().to_owned();
    pending.push(".pending");
    let write = || {
        let mut file = std::fs::File::create(&pending)?;
        std::io::Write::write_all(&mut file, text.as_bytes())?;
        file.sync_all()?;
        drop(file);
        std::fs::rename(&pending, path)
    };
    write().map_err(|error| format!("Cannot write {}: {error}", path.display()))
}

impl BindingStore for FileStore {
    fn load(&self) -> Result<Option<Json>, String> {
        match std::fs::read(&self.0) {
            Ok(bytes) => Json::parse(String::from_utf8_lossy(&bytes).trim_start_matches('\u{feff}')).map(Some),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(error) => Err(format!("The file cannot be read: {error}")),
        }
    }

    fn save(&self, file: &Json) -> Result<(), String> {
        write_with_pending(&self.0, &file.write_lines())
    }

    fn place(&self) -> String {
        self.0.display().to_string()
    }
}

fn is_action_name(name: &str) -> bool {
    name.starts_with(|letter: char| letter.is_ascii_alphabetic() || letter == '_') && name.chars().all(|letter| letter.is_ascii_alphanumeric() || letter == '_')
}

fn is_action(action: &Json) -> bool {
    match action {
        Json::Text(text) => !text.trim().is_empty() && !text.contains(['\r', '\n']),
        _ => is_action_name(action.text_of("name")) && action.get("params").and_then(Json::list).is_some_and(|params| !params.iter().any(|value| matches!(value, Json::List(_) | Json::Object(_)))),
    }
}

/// The name of a saved action.
pub fn action_name(action: &Json) -> String {
    match action {
        Json::Text(text) => parse_call(text).name,
        _ => action.text_of("name").to_string(),
    }
}

/// A saved action as the text that `ActionRegistry::run` takes. With a known action the values have their names.
pub fn action_text(action: &Json, registry: &ActionRegistry) -> String {
    if let Json::Text(text) = action {
        return text.clone();
    }
    let name = action.text_of("name");
    let values: Vec<String> = action.get("params").and_then(Json::list).unwrap_or_default().iter().map(|value| match value {
        Json::Text(text) => text.clone(),
        Json::Bool(is_on) => u8::from(*is_on).to_string(),
        Json::Null => String::new(),
        other => other.write(),
    }).collect();
    match registry.params_of(name) {
        // An empty value means the default, as in the assignment window of the AutoHotkey version.
        Some((name, params)) if values.len() <= params.len() => write_call(name, params, &(0..params.len()).map(|place| values.get(place).filter(|value| !value.is_empty()).cloned()).collect::<Vec<_>>()).trim_end_matches("()").to_string(),
        _ if values.is_empty() => name.to_string(),
        _ => format!("{name}({})", values.iter().map(|value| if value.is_empty() { String::new() } else { quote_if_needed(value) }).collect::<Vec<_>>().join(", ")),
    }
}

/// An action text of the page as the name and all values in their order, so the AutoHotkey version reads it too.
pub fn saved_action(text: &str, registry: &ActionRegistry) -> Result<Json, String> {
    if let Some(problem) = registry.problems(text).into_iter().next() {
        return Err(problem);
    }
    let call = parse_call(text);
    let (name, params) = registry.params_of(&call.name).ok_or("Choose an available Haribol action")?;
    let (values, _) = bind(name, &call.arguments, params);
    let values: Vec<Json> = params.iter().zip(values).map(|(param, value)| value.unwrap_or_else(|| param.default.unwrap_or_default().to_string()).into()).collect();
    Ok(object([("name", name.into()), ("params", values.into())]))
}

/// The action of the workspaces that does the work of an action for Windows virtual desktops, which this version does not have.
pub fn similar_action(name: &str) -> Option<&'static str> {
    match name {
        "GoToPrevDesktop" => Some("SwitchToPrevWorkspace"),
        "GoToNextDesktop" => Some("SwitchToNextWorkspace"),
        _ => None,
    }
}

fn hex_after(text: &str, mark: &str, digits: usize) -> Option<u32> {
    text.strip_prefix(mark).filter(|text| text.len() == digits).and_then(upper_hex)
}

/// `Button01` to `Button19`.
fn k20_button(name: &str) -> Option<u32> {
    let digits = name.strip_prefix("Button").filter(|digits| digits.len() == 2 && digits.bytes().all(|digit| digit.is_ascii_digit()))?;
    digits.parse().ok().filter(|number| (1..=19).contains(number))
}

/// True for the name of a change that can run an action: a press, a release or a step, never the place of an axis.
pub fn is_trigger(key: &str) -> bool {
    let Some((control, state)) = key.rsplit_once('.') else { return false };
    let (is_button, is_step) = (matches!(state, "press" | "release"), state == "step");
    let Some((kind, name)) = control.split_once('.') else { return false };
    match kind {
        "Custom" | "Axis" => (is_button || is_step) && is_control_name(name.strip_suffix(".Positive").or_else(|| name.strip_suffix(".Negative")).unwrap_or(name)),
        "K20" => is_button && k20_button(name).is_some() || is_step && matches!(name, "WheelPositive" | "WheelNegative"),
        "Mouse" => is_button && matches!(name, "Button1" | "Button2" | "Button3" | "Button4" | "Button5") || is_step && matches!(name, "WheelPositive" | "WheelNegative" | "HorizontalWheelPositive" | "HorizontalWheelNegative"),
        "Key" => is_button && key_parts(name).is_some(),
        "HID" => hid_parts(control).is_some_and(|(_, rest)| is_button && rest.is_empty() || is_step && matches!(rest, ".Positive" | ".Negative")),
        _ => false,
    }
}

/// Scan number, code and side of `SC001E.VK41.E0`.
fn key_parts(name: &str) -> Option<(u16, u16, u8)> {
    let mut parts = name.split('.');
    let found = (hex_after(parts.next()?, "SC", 4)? as u16, hex_after(parts.next()?, "VK", 2)? as u16, hex_after(parts.next()?, "E", 1).filter(|side| *side < 4)? as u8);
    parts.next().is_none().then_some(found)
}

const CHORD: &str = "Custom.Chord_";
const CHORD_PARTS: [(ModifierKind, &str); 4] = [(ModifierKind::Ctrl, "Ctrl"), (ModifierKind::Shift, "Shift"), (ModifierKind::Alt, "Alt"), (ModifierKind::Win, "Win")];

/// The control of a key combination, for example `Custom.Chord_Win_D`. The AutoHotkey version refuses a file with a kind of control that it does not know, so this is a name that it accepts.
pub fn chord_id(kinds: &[ModifierKind], key: Key) -> String {
    let parts: String = CHORD_PARTS.iter().filter(|(kind, _)| kinds.contains(kind)).map(|(_, name)| format!("{name}_")).collect();
    format!("{CHORD}{parts}{}", key.plain_name())
}

/// `Win+D` for `Custom.Chord_Win_D`.
fn chord_label(control: &str) -> Option<String> {
    let mut rest = control.strip_prefix(CHORD)?;
    let mut label = String::new();
    for (_, name) in CHORD_PARTS {
        if let Some(next) = rest.strip_prefix(name).and_then(|rest| rest.strip_prefix('_')) {
            label += &format!("{name}+");
            rest = next;
        }
    }
    let key = Key::from_name(rest).filter(|_| !label.is_empty())?;
    Some(label + &key.name())
}

/// The name of a control for the user. `key_label` gives the name of a key.
pub fn control_label(key: &str, key_label: &dyn Fn(u16, u16, u8) -> Option<String>) -> String {
    let control = key.rsplit_once('.').map_or(key, |(control, _)| control);
    let released = if key.ends_with(".release") { " released" } else { "" };
    let sign = if control.ends_with("Positive") { " +" } else { " -" };
    if let Some(name) = control.strip_prefix("Key.") {
        return key_parts(name).map_or_else(|| key.to_string(), |(scan, code, side)| key_label(scan, code, side).unwrap_or_else(|| format!("Key {code:02X}")) + released);
    }
    if let Some(name) = control.strip_prefix("K20.") {
        return k20_button(name).map_or_else(|| format!("Wheel{sign}"), |number| format!("Button {number:02}{released}"));
    }
    if let Some(name) = control.strip_prefix("Mouse.") {
        return match name.strip_prefix("Button") {
            Some(number) => format!("Mouse button {number}{released}"),
            None => format!("{}{sign}", if name.starts_with("Horizontal") { "Horizontal wheel" } else { "Wheel" }),
        };
    }
    if let Some(label) = chord_label(control) {
        return label + released;
    }
    let Some(([_, page, _, usage], _)) = hid_parts(key) else { return key.to_string() };
    let known = match (page, usage) {
        (9, _) => return format!("Button {usage}{released}"),
        (12, 0xB0) => "Play",
        (12, 0xB1) => "Pause",
        (12, 0xB5) => "Next track",
        (12, 0xB6) => "Previous track",
        (12, 0xB7) => "Stop",
        (12, 0xCD) => "Play / pause",
        (12, 0xE2) => "Mute",
        (12, 0xE9) => "Volume up",
        (12, 0xEA) => "Volume down",
        (12, 0x183) => "Media player",
        (12, 0x18A) => "Mail",
        (12, 0x192) => "Calculator",
        (12, 0x194) => "My computer",
        (12, 0x221) => "Browser Search",
        (12, 0x223) => "Browser Home",
        (12, 0x224) => "Browser Back",
        (12, 0x225) => "Browser Forward",
        (12, 0x226) => "Browser Stop",
        (12, 0x227) => "Browser Refresh",
        (12, 0x22A) => "Browser Favorites",
        (12, _) => return format!("Media control {usage}{}", ending(key)),
        (1, 0x30) => "X axis",
        (1, 0x31) => "Y axis",
        (1, 0x32) => "Z axis",
        (1, 0x33) => "X rotation",
        (1, 0x34) => "Y rotation",
        (1, 0x35) => "Z rotation",
        (1, 0x36) => "Slider",
        (1, 0x37) => "Dial",
        (1, 0x38) => "Wheel",
        (1, 0x39) => "Hat switch",
        _ => return format!("Control {usage:04X}{}", ending(key)),
    };
    format!("{known}{}", ending(key))
}

/// An action that waits for its turn.
#[derive(Clone, Debug, PartialEq)]
pub struct Request {
    pub key: String,
    pub action: Json,
    pub source: Source,
    pub tick: u64,
}

pub struct Bindings {
    store: Box<dyn BindingStore>,
    records: Records,
    /// The file is damaged. Nothing is saved over it and no action runs.
    pub load_error: Option<String>,
    enabled: BTreeMap<String, Source>,
    gestures: Gestures,
    waiting: VecDeque<Request>,
    pub status: String,
}

fn read_records(file: &Json) -> Result<Records, String> {
    let bindings_of = |record: &Json| -> Result<BTreeMap<String, Json>, String> {
        let Some(Json::Object(bindings)) = record.get("bindings") else { return Err("Invalid saved device".to_string()) };
        match bindings.iter().find(|(key, action)| !is_trigger(key) || !is_action(action)) {
            Some((key, _)) => Err(format!("Invalid device binding: {key}")),
            None => Ok(bindings.iter().cloned().collect()),
        }
    };
    let gestures_of = |record: &Json| -> Result<BTreeMap<String, Json>, String> {
        let gestures = match record.get("gestures") {
            None => return Ok(BTreeMap::new()),
            Some(Json::Object(gestures)) => gestures,
            Some(_) => return Err("Invalid saved device".to_string()),
        };
        match gestures.iter().find(|(key, action)| !is_gesture(key) || !is_action(action)) {
            Some((key, _)) => Err(format!("Invalid device gesture: {key}")),
            None => Ok(gestures.iter().cloned().collect()),
        }
    };
    match (file.number_of("schemaVersion"), file.get("devices")) {
        (Some(1.0), _) => {
            let Some(Json::Object(target)) = file.get("target") else { return Err("Invalid K20 bindings file".to_string()) };
            let bindings = bindings_of(file)?;
            if target.is_empty() {
                return if bindings.is_empty() { Ok(Records::new()) } else { Err("Bindings have no device identity".to_string()) };
            }
            let part = |name: &str| target.iter().find(|(known, _)| known == name).and_then(|(_, value)| value.text()).filter(|text| !text.is_empty()).map(str::to_string).ok_or("Invalid saved device");
            let source = Source { path: part("path")?, id: part("usbInstanceId")?, profile: "k20".to_string(), layout: part("firmware")? };
            Ok(Records::from([(path_key(&source.path), Record { source, bindings, ..Record::default() })]))
        }
        (Some(2.0), Some(Json::Object(devices))) => devices.iter().map(|(key, record)| {
            let source = record.get("target").and_then(Source::read).ok_or("Invalid saved device")?;
            if *key != path_key(&source.path) {
                return Err("Saved device path does not match".to_string());
            }
            let profile = record.get("profile").map_or(Ok(Profile::default()), Profile::read)?;
            let mut bindings = bindings_of(record)?;
            bindings.extend(gestures_of(record)?);
            Ok((key.clone(), Record { source, bindings, profile, has_own_keys: record.get("ownKeys").and_then(Json::bool) == Some(true) }))
        }).collect(),
        _ => Err("Invalid device bindings file version".to_string()),
    }
}

fn write_records(records: &Records) -> Json {
    let devices = records.iter().map(|(key, record)| {
        let (gestures, bindings): (Vec<_>, Vec<_>) = record.bindings.iter().map(|(key, action)| (key.clone(), action.clone())).partition(|(key, _)| is_gesture(key));
        let mut parts = vec![("target".to_string(), record.source.json()), ("bindings".to_string(), Json::Object(bindings)), ("profile".to_string(), record.profile.json())];
        if !gestures.is_empty() {
            parts.push(("gestures".to_string(), Json::Object(gestures)));
        }
        if record.has_own_keys {
            parts.push(("ownKeys".to_string(), true.into()));
        }
        (key.clone(), Json::Object(parts))
    }).collect();
    object([("schemaVersion", 2.into()), ("devices", Json::Object(devices))])
}

impl Bindings {
    pub fn new(store: Box<dyn BindingStore>) -> Bindings {
        let (records, load_error) = match store.load().and_then(|file| file.map_or(Ok(Records::new()), |file| read_records(&file))) {
            Ok(records) => (records, None),
            Err(problem) => (Records::new(), Some(problem)),
        };
        let status = load_error.as_ref().map_or_else(|| "Actions are off.".to_string(), |problem| format!("Cannot load bindings. {problem}"));
        Bindings { store, records, load_error, enabled: BTreeMap::new(), gestures: Gestures::default(), waiting: VecDeque::new(), status }
    }

    pub fn place(&self) -> String {
        self.store.place()
    }

    pub fn records(&self) -> &Records {
        &self.records
    }

    pub fn record(&self, path: &str) -> Option<&Record> {
        self.records.get(&path_key(path))
    }

    pub fn profile(&self, path: &str) -> Profile {
        self.record(path).map(|record| record.profile.clone()).unwrap_or_default()
    }

    pub fn is_enabled(&self) -> bool {
        !self.enabled.is_empty()
    }

    pub fn is_source_enabled(&self, path: &str) -> bool {
        self.enabled.contains_key(&path_key(path))
    }

    pub fn waiting(&self) -> usize {
        self.waiting.len()
    }

    fn fits(&self, source: &Source) -> bool {
        self.record(&source.path).is_some_and(|record| record.source.is_same(source))
    }

    /// The record that a save changes, or a new one for an input without a record.
    fn record_for(&self, source: &Source) -> Result<Record, String> {
        if let Some(problem) = &self.load_error {
            return Err(format!("Fix the bindings file before saving: {problem}"));
        }
        if !source.is_same(source) {
            return Err("Start the selected device first".to_string());
        }
        match self.record(&source.path) {
            Some(_) if !self.fits(source) => Err("The saved device identity or input format changed. Reconnect it to its previous port.".to_string()),
            Some(record) => Ok(Record { source: source.clone(), ..record.clone() }),
            None => Ok(Record { source: source.clone(), ..Record::default() }),
        }
    }

    fn save(&mut self, record: Record) -> Result<(), String> {
        let mut records = self.records.clone();
        records.insert(path_key(&record.source.path), record);
        self.store.save(&write_records(&records))?;
        self.records = records;
        Ok(())
    }

    /// Saves one assignment, or removes it with None. All actions go off first.
    pub fn save_binding(&mut self, source: &Source, key: &str, action: Option<Json>) -> Result<(), String> {
        self.disable("Assignments changed. Click Start when ready.");
        let mut record = self.record_for(source)?;
        if !is_trigger(key) && !is_gesture(key) {
            return Err("Press a device button or turn a wheel first".to_string());
        }
        match action {
            Some(action) if is_action(&action) => record.bindings.insert(key.to_string(), action),
            Some(_) => return Err("Choose an available Haribol action".to_string()),
            None => record.bindings.remove(key),
        };
        self.save(record)
    }

    /// Saves if the programs get the key combinations and the media keys of an input.
    pub fn save_own_keys(&mut self, source: &Source, has_own_keys: bool) -> Result<(), String> {
        let record = self.record_for(source)?;
        self.save(Record { has_own_keys, ..record })
    }

    /// Saves the profile of an input. The assignments of controls that it does not have any more go away.
    pub fn save_profile(&mut self, source: &Source, profile: Profile) -> Result<(), String> {
        let mut record = self.record_for(source)?;
        self.disable_source("Profile changed. Click Start to use it.", &source.path);
        let is_kept = |key: &str| !key.starts_with("Custom.") && !key.starts_with("Axis.") || key.starts_with(CHORD) || profile.label(key).is_some();
        record.bindings.retain(|key, _| key.split('+').all(is_kept));
        record.profile = profile;
        self.save(record)
    }

    /// Turns the actions of one input on. `has_action` tells if this program has an action.
    pub fn enable(&mut self, source: &Source, has_action: &dyn Fn(&str) -> bool) -> Result<(), String> {
        let record = self.record(&source.path).filter(|record| self.load_error.is_none() && record.source.is_same(source) && !record.bindings.is_empty()).ok_or("Save an assignment for the selected device before starting actions")?;
        if let Some(name) = record.bindings.values().map(action_name).find(|name| !has_action(name)) {
            return Err(match similar_action(&name) {
                Some(similar) => format!("Action is not available: {name}. Change the assignment, for example to {similar}."),
                None => format!("Action is not available: {name}"),
            });
        }
        self.enabled.insert(path_key(&source.path), source.clone());
        self.status = "Running. Your device assignments are active.".to_string();
        Ok(())
    }

    pub fn disable(&mut self, reason: &str) {
        self.enabled.clear();
        self.gestures.clear();
        self.waiting.clear();
        self.status = reason.to_string();
    }

    /// The other inputs keep their actions.
    pub fn disable_source(&mut self, reason: &str, path: &str) {
        let key = path_key(path);
        self.enabled.remove(&key);
        self.gestures.forget(&key);
        self.waiting.retain(|request| path_key(&request.source.path) != key);
        self.status = reason.to_string();
    }

    /// Puts the actions of a control into the queue. Nothing runs here.
    pub fn queue(&mut self, control: &Control, source: &Source) {
        if control.reset.is_some() || !self.is_source_enabled(&source.path) || !self.fits(source) || control.path != source.path {
            return;
        }
        let path = path_key(&source.path);
        let Some(record) = self.records.get(&path) else { return };
        for key in self.gestures.on_control(&path, control, &record.bindings) {
            self.add(key, source, control.tick);
        }
    }

    /// Puts the actions of the gestures whose time is over into the queue.
    pub fn wake(&mut self, tick: u64) {
        for (path, key) in self.gestures.due(tick) {
            if let Some(source) = self.enabled.get(&path).cloned() {
                self.add(key, &source, tick);
            }
        }
    }

    /// The time when `wake` has work next.
    pub fn next_wake(&self) -> Option<u64> {
        self.gestures.next()
    }

    fn add(&mut self, key: String, source: &Source, tick: u64) {
        let Some(action) = self.record(&source.path).and_then(|record| record.bindings.get(&key)).cloned() else { return };
        if self.waiting.len() >= QUEUE_LIMIT {
            self.disable("Action queue is full. Actions stopped; enable them again when ready.");
            return;
        }
        self.waiting.push_back(Request { key, action, source: source.clone(), tick });
    }

    /// The next action. `source_of` gives the input that runs now at a path.
    pub fn take_next(&mut self, source_of: &dyn Fn(&str) -> Option<Source>, tick: u64) -> Option<Request> {
        let request = self.waiting.pop_front()?;
        let is_same = self.is_source_enabled(&request.source.path) && source_of(&path_key(&request.source.path)).is_some_and(|source| self.fits(&source));
        if !is_same {
            self.disable_source("A device changed. Its actions stopped.", &request.source.path);
            return None;
        }
        if tick.saturating_sub(request.tick) > OLDEST_MS {
            self.disable("An input action expired. Actions stopped; enable them again when ready.");
            return None;
        }
        Some(request)
    }
}

/// Shared by the tests of the device modules.
#[cfg(test)]
pub mod testing {
    use super::*;
    use std::cell::{Cell, RefCell};
    use std::rc::Rc;

    #[derive(Clone, Default)]
    pub struct MemoryStore {
        pub file: Rc<RefCell<Option<Json>>>,
        pub fails: Rc<Cell<bool>>,
    }

    impl BindingStore for MemoryStore {
        fn load(&self) -> Result<Option<Json>, String> {
            Ok(self.file.borrow().clone())
        }

        fn save(&self, file: &Json) -> Result<(), String> {
            if self.fails.get() {
                return Err("Test save failed".to_string());
            }
            *self.file.borrow_mut() = Some(file.clone());
            Ok(())
        }

        fn place(&self) -> String {
            "memory".to_string()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::testing::MemoryStore;
    use super::*;
    use crate::action_text::Param;
    use crate::actions::{Action, Module};
    use crate::device_input::State;

    const KEY: &str = "K20.Button01.press";

    fn source(path: &str) -> Source {
        Source { path: path.to_string(), id: format!("{path}-ID"), profile: "k20".to_string(), layout: "TEST".to_string() }
    }

    fn action(name: &str) -> Json {
        object([("name", name.into()), ("params", Vec::new().into())])
    }

    fn two_inputs() -> (Bindings, MemoryStore) {
        let records: Records = ["INPUT-A", "INPUT-B"].map(|path| (path.to_string(), Record { source: source(path), bindings: BTreeMap::from([(KEY.to_string(), action("TestAction"))]), ..Record::default() })).into();
        let store = MemoryStore::default();
        *store.file.borrow_mut() = Some(write_records(&records));
        (Bindings::new(Box::new(store.clone())), store)
    }

    fn press(path: &str, tick: u64) -> Control {
        Control::new(path, tick, "K20.Button01", State::Press, 1)
    }

    fn running() -> Bindings {
        let (mut bindings, _) = two_inputs();
        for path in ["INPUT-A", "INPUT-B"] {
            bindings.enable(&source(path), &|_| true).unwrap();
        }
        bindings
    }

    fn same(path: &str) -> Option<Source> {
        Some(source(path))
    }

    #[test]
    fn one_input_that_stops_keeps_the_actions_of_the_other() {
        let mut bindings = running();
        bindings.queue(&press("INPUT-A", 100), &source("INPUT-A"));
        bindings.queue(&press("INPUT-B", 101), &source("INPUT-B"));
        bindings.disable_source("First input stopped", "input-a");
        assert_eq!(bindings.take_next(&same, 102).unwrap().source.path, "INPUT-B");
        assert!(bindings.is_enabled() && bindings.waiting() == 0);
    }

    #[test]
    fn a_changed_device_loses_only_its_own_actions() {
        let mut bindings = running();
        bindings.queue(&press("INPUT-A", 100), &source("INPUT-A"));
        bindings.queue(&press("INPUT-B", 101), &source("INPUT-B"));
        let sources = |path: &str| Some(if path == "INPUT-A" { Source { id: "OTHER-DEVICE".to_string(), ..source(path) } } else { source(path) });
        assert_eq!(bindings.take_next(&sources, 102), None);
        assert!(!bindings.is_source_enabled("INPUT-A"));
        assert_eq!(bindings.take_next(&sources, 103).unwrap().source.path, "INPUT-B");
    }

    #[test]
    fn resets_and_late_actions_never_run() {
        let mut bindings = running();
        bindings.queue(&Control { reset: Some("Stop".to_string()), ..press("INPUT-A", 100) }, &source("INPUT-A"));
        assert_eq!(bindings.waiting(), 0);
        bindings.queue(&press("INPUT-A", 100), &source("INPUT-A"));
        bindings.queue(&press("INPUT-B", 100), &source("INPUT-B"));
        assert_eq!(bindings.take_next(&same, 1101), None);
        assert!(!bindings.is_enabled() && bindings.waiting() == 0);
    }

    #[test]
    fn a_full_queue_stops_all_actions() {
        let mut bindings = running();
        for _ in 0..QUEUE_LIMIT {
            bindings.queue(&press("INPUT-A", 100), &source("INPUT-A"));
        }
        assert_eq!(bindings.waiting(), QUEUE_LIMIT);
        bindings.queue(&press("INPUT-A", 100), &source("INPUT-A"));
        assert!(!bindings.is_enabled() && bindings.waiting() == 0 && bindings.status.contains("full"));
    }

    #[test]
    fn a_failed_save_changes_no_assignment_but_stops_the_actions() {
        let (mut bindings, store) = two_inputs();
        bindings.enable(&source("INPUT-A"), &|_| true).unwrap();
        bindings.queue(&press("INPUT-A", 100), &source("INPUT-A"));
        let (records, file) = (bindings.records().clone(), store.file.borrow().clone());
        store.fails.set(true);
        assert_eq!(bindings.save_binding(&source("INPUT-A"), KEY, Some(action("ChangedAction"))), Err("Test save failed".to_string()));
        assert_eq!((bindings.records(), &*store.file.borrow()), (&records, &file));
        assert!(!bindings.is_enabled() && bindings.waiting() == 0);
    }

    #[test]
    fn a_save_needs_the_same_device_and_a_real_trigger() {
        let (mut bindings, _) = two_inputs();
        let other = Source { layout: "OTHER".to_string(), ..source("INPUT-A") };
        assert!(bindings.save_binding(&other, KEY, None).unwrap_err().contains("changed"));
        assert!(bindings.save_binding(&source("INPUT-A"), "HID.R01.P0001.L0000.U0037.value", Some(action("TestAction"))).is_err());
        assert!(bindings.save_binding(&Source { id: String::new(), ..source("NEW") }, KEY, None).is_err());
        bindings.save_binding(&source("INPUT-A"), KEY, None).unwrap();
        assert!(bindings.record("input-a").unwrap().bindings.is_empty());
        assert!(bindings.enable(&source("INPUT-A"), &|_| true).is_err(), "no assignments");
    }

    #[test]
    fn a_new_profile_drops_only_the_assignments_of_its_lost_controls() {
        let (mut bindings, _) = two_inputs();
        let profile = |id: &str| Profile::read(&Json::parse(&format!(r#"{{"axes":[],"fields":[{{"id":"{id}","label":"Key","kind":"button","reportId":1,"offset":8,"bits":1,"signed":0,"pressed":1,"guardByte":-1,"guardValue":0}}]}}"#)).unwrap()).unwrap();
        bindings.save_profile(&source("INPUT-A"), profile("Old")).unwrap();
        bindings.save_binding(&source("INPUT-A"), "Custom.Old.press", Some(action("TestAction"))).unwrap();
        bindings.save_profile(&source("INPUT-A"), profile("New")).unwrap();
        assert_eq!(bindings.record("INPUT-A").unwrap().bindings.keys().collect::<Vec<_>>(), [KEY]);
        assert_eq!(bindings.profile("INPUT-A"), profile("New"));
    }

    #[test]
    fn own_keys_are_saved_beside_the_assignments_and_a_new_profile_keeps_combinations() {
        let (mut bindings, store) = two_inputs();
        assert!(!store.file.borrow().as_ref().unwrap().write().contains("ownKeys"));
        bindings.save_own_keys(&source("INPUT-A"), true).unwrap();
        let chord = format!("{}.press", chord_id(&[ModifierKind::Win], Key::from_name("D").unwrap()));
        bindings.save_binding(&source("INPUT-A"), &chord, Some(action("TestAction"))).unwrap();
        bindings.save_profile(&source("INPUT-A"), Profile::default()).unwrap();
        let read = Bindings::new(Box::new(store));
        assert!(read.record("INPUT-A").is_some_and(|record| record.has_own_keys && record.bindings.contains_key(&chord)));
        assert!(!read.record("INPUT-B").unwrap().has_own_keys);
    }

    #[test]
    fn gestures_have_their_own_field_in_the_file_and_run_from_the_queue() {
        let (mut bindings, store) = two_inputs();
        assert!(!store.file.borrow().as_ref().unwrap().write().contains("gestures"));
        for key in ["K20.Button01.hold", "K20.Button01+K20.Button02.press"] {
            bindings.save_binding(&source("INPUT-A"), key, Some(action("TestAction"))).unwrap();
        }
        let file = store.file.borrow().clone().unwrap();
        let record = file.get("devices").and_then(|devices| devices.get("INPUT-A")).unwrap();
        let names = |field: &str| match record.get(field) {
            Some(Json::Object(entries)) => entries.iter().map(|(key, _)| key.clone()).collect::<Vec<_>>(),
            _ => Vec::new(),
        };
        assert_eq!((names("bindings"), names("gestures")), (vec![KEY.to_string()], vec!["K20.Button01+K20.Button02.press".to_string(), "K20.Button01.hold".to_string()]));
        assert_eq!(Bindings::new(Box::new(store)).records(), bindings.records());
        bindings.enable(&source("INPUT-A"), &|_| true).unwrap();
        bindings.queue(&press("INPUT-A", 100), &source("INPUT-A"));
        assert_eq!((bindings.waiting(), bindings.next_wake()), (0, Some(600)));
        bindings.wake(2000);
        assert_eq!(bindings.take_next(&same, 2001).unwrap().key, "K20.Button01.hold");
        bindings.queue(&Control::new("INPUT-A", 2100, "K20.Button01", State::Release, 0), &source("INPUT-A"));
        bindings.queue(&press("INPUT-A", 2200), &source("INPUT-A"));
        bindings.disable_source("Input stopped", "INPUT-A");
        assert_eq!(bindings.next_wake(), None);
    }

    #[test]
    fn every_combination_has_a_name_that_both_versions_accept() {
        for key in Key::all().into_iter().filter(|key| key.modifier_kind().is_none()) {
            let id = chord_id(&[ModifierKind::Win, ModifierKind::Ctrl], key);
            assert!(is_trigger(&format!("{id}.press")), "{id}");
            assert_eq!(chord_label(&id), Some(format!("Ctrl+Win+{}", key.name())));
        }
        assert_eq!(chord_label("Custom.Chord_D"), None);
    }

    #[test]
    fn the_old_file_of_the_k20_is_read_and_written_new_only_by_a_save() {
        let old = r#"{"bindings":{"K20.Button13.press":{"name":"GoToPrevDesktop","params":[]}},"schemaVersion":1,"target":{"firmware":"HUION_T21h_230511","path":"\\\\?\\hid#k20","usbInstanceId":"USB\\VID_256C&PID_0069\\1"}}"#;
        let store = MemoryStore::default();
        *store.file.borrow_mut() = Some(Json::parse(old).unwrap());
        let mut bindings = Bindings::new(Box::new(store.clone()));
        let source = bindings.record(r"\\?\HID#K20").unwrap().source.clone();
        assert_eq!((source.profile.as_str(), source.id.as_str(), source.layout.as_str()), ("k20", r"USB\VID_256C&PID_0069\1", "HUION_T21h_230511"));
        assert_eq!(store.file.borrow().as_ref().unwrap().number_of("schemaVersion"), Some(1.0));
        let problem = bindings.enable(&source, &|name| name != "GoToPrevDesktop").unwrap_err();
        assert!(problem.contains("GoToPrevDesktop") && problem.contains("SwitchToPrevWorkspace"));
        bindings.save_binding(&source, KEY, Some(action("TestAction"))).unwrap();
        assert_eq!(store.file.borrow().as_ref().unwrap().number_of("schemaVersion"), Some(2.0));
        assert_eq!(Bindings::new(Box::new(store)).records(), bindings.records());
    }

    #[test]
    fn a_damaged_file_is_not_used_and_not_replaced() {
        for text in [r#"{"schemaVersion":3,"devices":{}}"#, r#"{"schemaVersion":2,"devices":{"OTHER":{"target":{"path":"a","id":"b","profile":"c","layout":"d"},"bindings":{}}}}"#, r#"{"schemaVersion":2,"devices":{"A":{"target":{"path":"a","id":"b","profile":"c","layout":"d"},"bindings":{"Bad.press":"Test"}}}}"#, r#"{"schemaVersion":1,"target":{},"bindings":{"K20.Button01.press":"Test"}}"#, "[]"] {
            let store = MemoryStore::default();
            *store.file.borrow_mut() = Some(Json::parse(text).unwrap());
            let mut bindings = Bindings::new(Box::new(store.clone()));
            assert!(bindings.load_error.is_some() && bindings.records().is_empty(), "{text}");
            assert!(bindings.save_binding(&source("INPUT-A"), KEY, Some(action("TestAction"))).unwrap_err().contains("Fix the bindings file"));
            assert_eq!(*store.file.borrow(), Some(Json::parse(text).unwrap()));
        }
    }

    #[test]
    fn a_file_is_written_whole_and_read_again() {
        let folder = std::env::temp_dir().join(format!("haribol-device-bindings-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        let store = FileStore(folder.join("device-input-bindings.json"));
        assert_eq!(store.load(), Ok(None));
        let file = write_records(two_inputs().0.records());
        store.save(&file).unwrap();
        assert_eq!(store.load(), Ok(Some(file)));
        assert!(!folder.join("device-input-bindings.json.pending").exists());
        std::fs::write(&store.0, "{damaged").unwrap();
        assert!(store.load().is_err());
        std::fs::remove_dir_all(&folder).unwrap();
    }

    #[test]
    fn only_presses_releases_and_steps_can_have_an_action() {
        for key in [KEY, "K20.Button19.release", "K20.WheelPositive.step", "Key.SC001E.VK41.E0.press", "Mouse.Button5.release", "Mouse.HorizontalWheelNegative.step", "HID.R01.P000C.L0000.U00E9.press", "HID.R01.P0001.L0000.U0038.Positive.step", "Custom.Dial.press", "Axis.Dial.Negative.step"] {
            assert!(is_trigger(key), "{key}");
        }
        for key in ["", "K20.Button20.press", "K20.Button1.press", "K20.Button+1.press", "K20.WheelPositive.press", "Key.SC001E.VK41.E4.press", "Key.SC001e.VK41.E0.press", "Mouse.Button6.press", "HID.R01.P000C.L0000.U00E9.value", "HID.R01.P000C.L0000.U00E9.step", "Custom.1.press", "Custom.Dial.value", "Other.press"] {
            assert!(!is_trigger(key), "{key}");
        }
    }

    #[test]
    fn controls_have_short_names() {
        let label = |key: &str| control_label(key, &|_, code, _| (code == 0x41).then(|| "A".to_string()));
        for (key, name) in [("K20.Button07.release", "Button 07 released"), ("K20.WheelNegative.step", "Wheel -"), ("Mouse.Button4.press", "Mouse button 4"), ("Mouse.HorizontalWheelPositive.step", "Horizontal wheel +"), ("Key.SC001E.VK41.E0.release", "A released"), ("Key.SC001E.VK99.E0.press", "Key 99"), ("HID.R01.P000C.L0000.U00E9.press", "Volume up"), ("HID.R03.P000C.L0000.U0223.press", "Browser Home"), ("Custom.Chord_Win_D.press", "Win+D"), ("Custom.Chord_Ctrl_Shift_vkBA.release", "Ctrl+Shift+; released"), ("HID.R01.P0009.L0000.U0003.release", "Button 3 released"), ("HID.R01.P0001.L0000.U0037.Negative.step", "Dial -"), ("HID.R01.PFF00.L0000.U0A01.press", "Control 0A01"), ("strange", "strange")] {
            assert_eq!(label(key), name);
        }
    }

    struct Keys;

    impl Module for Keys {
        fn id(&self) -> &'static str {
            "Keys"
        }

        fn actions(&self) -> Vec<Action> {
            vec![Action { name: "RemapKeyTo", description: "", params: vec![Param::required("Hotkey").key(), Param::optional("keepModifiers", "0")], handler: Box::new(|_| Ok(true)) }]
        }
    }

    #[test]
    fn an_action_goes_to_the_file_with_all_values_and_comes_back_as_text() {
        let mut registry = ActionRegistry::default();
        registry.add_module(&Keys).unwrap();
        let saved = saved_action("remapkeyto(F5)", &registry).unwrap();
        assert_eq!(saved.write(), r#"{"name":"RemapKeyTo","params":["F5","0"]}"#);
        assert_eq!(action_text(&saved, &registry), "RemapKeyTo(Hotkey=F5)");
        assert!(saved_action("RemapKeyTo", &registry).is_err() && saved_action("Missing", &registry).is_err());
        let unknown = object([("name", "Old".into()), ("params", vec!["a, b".into(), Json::Null, 3.into(), true.into()].into())]);
        assert_eq!(action_text(&unknown, &registry), "Old(\"a, b\", , 3, 1)");
        assert_eq!((action_name(&"RemapKeyTo(F5)".into()).as_str(), action_name(&saved).as_str()), ("RemapKeyTo", "RemapKeyTo"));
    }
}
