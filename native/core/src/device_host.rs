//! Device Input as a whole: the devices, the running inputs, the assignments and what the page of `ui/` shows and asks. It follows `includes/DeviceInputWindow.ahk` and its smaller windows.
//! The program gives it the events of the backend and the calls of the page, and runs the actions of `next_action`. Nothing here runs an action itself.

use crate::actions::{Action, ActionRegistry, Module};
use crate::device_bindings::{action_name, action_text, control_label, is_trigger, saved_action, similar_action, Bindings, Request, Source};
use crate::device_gestures::{gesture_label, is_gesture, with_gesture};
use crate::device_input::{hex, is_modifier_control, path_key, BackendEvent, Control, Device, DeviceBackend, DeviceKind, InputEvent, Inventory, Route, State};
use crate::device_k20::K20Mode;
use crate::device_profile::{button_candidates, Profile};
use crate::device_protection::Protection;
use crate::device_sessions::{Observed, Sessions};
use crate::json::{object, Json};
use crate::settings_page::{failure, success};
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::rc::Rc;

pub const PLUGIN: &str = "DeviceInput";
/// The diagnostics keep this many events.
const EVENTS_KEPT: usize = 400;
const PREVIEW_BYTES: usize = 128;
const WATCH_ENDED: &str = "Device actions are off. Click Start to use them.";
const CANDIDATES_SHOWN: usize = 16;

/// What the page edits now. The actions of the devices are off in all of them, and only `None` lets them start.
#[derive(Debug, Default)]
enum Editing {
    #[default]
    None,
    /// An assignment. An empty key waits for a button of the selected device. `held` is the learned button while it is still down: another control now makes a combination.
    Assignment { path: String, key: String, held: String, note: String },
    Profile { path: String, samples: [Option<Vec<u8>>; 4] },
    Protection,
}

/// Which events the diagnostics keep.
#[derive(Clone, Debug)]
struct Watch {
    /// Empty: all devices.
    key: String,
    is_direct: bool,
    has_mouse: bool,
    has_movement: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Find {
    Unplug,
    Button,
}

/// A device of the diagnostics. It stays in the list when the device is gone.
#[derive(Clone, Debug)]
struct Row {
    number: usize,
    device: Device,
    is_connected: bool,
    state: &'static str,
    mark: &'static str,
    hits: usize,
}

/// The inputs of one physical device.
struct Group<'a> {
    id: &'a str,
    name: &'a str,
    members: Vec<(&'a String, &'a Device)>,
}

pub struct DeviceInputHost {
    backend: Box<dyn DeviceBackend>,
    bindings: Bindings,
    k20: K20Mode,
    sessions: Sessions,
    protection: Protection,
    inventory: Inventory,
    /// The hotkeys and actions of Haribol are off, so nothing starts here.
    pub is_suspended: bool,
    selected: String,
    editing: Editing,
    watch: Option<Watch>,
    find: Option<Find>,
    rows: BTreeMap<String, Row>,
    events: VecDeque<Json>,
    last_input: Option<(String, String)>,
    /// The inputs whose key combinations and media keys the programs do not get now.
    held_back: BTreeSet<String>,
    status: String,
    is_problem: bool,
    /// The state that the page got last, and its number.
    shown: Json,
    version: u32,
}

fn is_usable(device: &Device) -> bool {
    device.is_observed || device.report_bytes > 0
}

fn groups(inventory: &Inventory) -> BTreeMap<&str, Group<'_>> {
    let mut groups: BTreeMap<&str, Group> = BTreeMap::new();
    for (key, device) in inventory.devices.iter().filter(|(_, device)| is_usable(device)) {
        let id = device.identity.group.as_str();
        let group = groups.entry(id).or_insert(Group { id, name: &device.name, members: Vec::new() });
        group.members.push((key, device));
        if device.is_k20() {
            group.name = &device.name;
        }
    }
    groups
}

impl DeviceInputHost {
    pub fn new(backend: Box<dyn DeviceBackend>, bindings: Bindings, k20: K20Mode) -> DeviceInputHost {
        let problem = bindings.load_error.as_ref().map(|_| bindings.status.clone()).or_else(|| (!k20.is_readable || k20.is_pending).then(|| k20.status.clone()));
        DeviceInputHost {
            backend,
            is_problem: problem.is_some(),
            status: problem.unwrap_or_else(|| "Choose a device, then click Start.".to_string()),
            bindings,
            k20,
            sessions: Sessions::default(),
            protection: Protection::default(),
            inventory: Inventory::default(),
            is_suspended: false,
            selected: String::new(),
            editing: Editing::None,
            watch: None,
            find: None,
            rows: BTreeMap::new(),
            events: VecDeque::new(),
            last_input: None,
            held_back: BTreeSet::new(),
            shown: Json::Null,
            version: 0,
        }
    }

    fn say(&mut self, text: impl Into<String>) {
        (self.status, self.is_problem) = (text.into(), false);
    }

    fn warn(&mut self, text: impl Into<String>) {
        (self.status, self.is_problem) = (text.into(), true);
    }

    fn note(&mut self, tick: u64, device: &str, kind: &str, text: String) {
        if self.events.len() >= EVENTS_KEPT {
            self.events.pop_front();
        }
        self.events.push_back(object([("tick", tick.into()), ("device", device.into()), ("kind", kind.into()), ("text", text.into())]));
    }

    fn row_name(&self, key: &str) -> String {
        self.rows.get(key).map_or_else(|| "Device".to_string(), |row| format!("#{} {}", row.number, row.device.name))
    }

    /// No action runs until the next Start.
    fn lock_actions(&mut self, reason: &str) {
        self.sessions.set_waiting(false);
        self.bindings.disable(reason);
    }

    fn stop_input(&mut self, key: &str, reason: &str) {
        for control in self.sessions.stop(key, reason, &mut self.bindings, self.backend.as_ref()) {
            self.note_control(&control);
        }
        if let Editing::Profile { path, samples } = &mut self.editing {
            if path_key(path) == key {
                *samples = Default::default();
            }
        }
    }

    fn stop_inputs(&mut self, reason: &str) {
        self.lock_actions(reason);
        let keys: Vec<String> = self.sessions.iter().map(|(key, _)| key.clone()).collect();
        for key in keys {
            self.stop_input(&key, reason);
        }
    }

    /// Tells the backend which inputs keep their key combinations and media keys for Haribol: the running ones with this option. All others, and all of them after a stop, reach the programs.
    fn hold_back(&mut self) {
        let is_own = |session: &crate::device_sessions::Session| session.device.can_have_own_keys() && session.route == Route::Observed && self.bindings.record(&session.source.path).is_some_and(|record| record.has_own_keys);
        let wanted: BTreeSet<String> = self.sessions.iter().filter(|(_, session)| !self.is_suspended && is_own(session)).map(|(key, _)| key.clone()).collect();
        if wanted == self.held_back {
            return;
        }
        match self.backend.hold_back(&wanted) {
            Ok(()) => self.held_back = wanted,
            Err(problem) => {
                self.warn(format!("The key combinations of this device still reach the other programs. {problem}"));
                if !self.held_back.is_empty() && self.backend.hold_back(&BTreeSet::new()).is_ok() {
                    self.held_back.clear();
                }
            }
        }
    }

    fn save_own_keys(&mut self, has_own_keys: bool) -> Result<(), String> {
        let has_other_keyboard = groups(&self.inventory).values().any(|group| group.id != self.selected && group.members.iter().any(|(_, device)| device.kind == DeviceKind::Keyboard && device.identity.is_physical));
        if has_own_keys && !has_other_keyboard {
            return Err("This is the only keyboard, so its key combinations stay for all programs.".to_string());
        }
        let sources: Vec<Source> = self.selected_members().iter().filter(|device| device.can_have_own_keys()).filter_map(|device| self.ready_source(&device.path).ok()).collect();
        if sources.is_empty() {
            return Err("Click Start first: this option belongs to a running device with keys.".to_string());
        }
        for source in &sources {
            self.bindings.save_own_keys(source, has_own_keys)?;
        }
        self.say(if has_own_keys { "The key combinations and media keys of this device are only for Haribol while it runs." } else { "All keys of this device reach all programs again." });
        Ok(())
    }

    fn stop_watching(&mut self) {
        if let Some(watch) = self.watch.take() {
            if watch.is_direct && self.sessions.get(&watch.key).is_none() {
                self.backend.stop_reading(&watch.key);
            }
            self.backend.watch_movement(false);
        }
    }

    /// Stops all inputs, all actions and all editing.
    pub fn pause(&mut self, reason: &str) {
        self.stop_watching();
        self.find = None;
        self.editing = Editing::None;
        self.protection.clear("Input stopped. Check the main keyboard again.");
        self.stop_inputs(reason);
        self.say(reason);
        self.hold_back();
    }

    /// The window of the page is gone. Running inputs go on, but half edited things end with actions off.
    pub fn leave_page(&mut self) {
        if !matches!(self.editing, Editing::None) {
            self.stop_editing();
        }
        self.stop_watching();
        self.find = None;
    }

    fn stop_editing(&mut self) {
        self.editing = Editing::None;
        self.protection.clear("Choose and check a separate main keyboard.");
        self.lock_actions("Editing ended. Click Start to use the actions.");
    }

    fn arm(&mut self, registry: &ActionRegistry) {
        if !matches!(self.editing, Editing::None) || self.is_suspended {
            return;
        }
        for problem in self.sessions.arm(&mut self.bindings, &|name| registry.has(name)) {
            self.warn(problem);
        }
    }

    pub fn on_event(&mut self, event: BackendEvent, registry: &ActionRegistry) {
        match event {
            BackendEvent::Devices(inventory) => self.on_devices(inventory),
            BackendEvent::Problem { path, text } => {
                let key = path.as_deref().map(path_key).unwrap_or_default();
                let name = if key.is_empty() { "Devices".to_string() } else { self.row_name(&key) };
                self.note(self.backend.now(), &name, "Problem", text.clone());
                if self.sessions.get(&key).is_some() {
                    self.stop_input(&key, &text);
                    self.warn(format!("{name}: {text}"));
                }
                if self.protection.is_primary(&key) {
                    self.protection.clear("Main keyboard disconnected. Check it again.");
                }
                if self.watch.as_ref().is_some_and(|watch| !key.is_empty() && watch.key == key) {
                    self.stop_watching();
                }
            }
            BackendEvent::Input(event) => {
                self.on_input(&event);
                self.arm(registry);
            }
        }
        self.hold_back();
    }

    fn on_devices(&mut self, inventory: Inventory) {
        let is_first = self.rows.is_empty();
        for (key, device) in &inventory.devices {
            let number = self.rows.len() + 1;
            let row = self.rows.entry(key.clone()).or_insert_with(|| Row { number, device: device.clone(), is_connected: true, state: if is_first { "connected" } else { "new" }, mark: "", hits: 0 });
            if !row.is_connected {
                (row.is_connected, row.state) = (true, "back");
                if row.mark == "unplugged" {
                    row.mark = "unplugged and back";
                }
            }
            row.device = device.clone();
        }
        for (_, row) in self.rows.iter_mut().filter(|(key, row)| row.is_connected && !inventory.devices.contains_key(*key)) {
            (row.is_connected, row.state) = (false, "gone");
            if self.find == Some(Find::Unplug) {
                row.mark = "unplugged";
            }
        }
        self.inventory = inventory;
        for key in self.sessions.lost(&self.inventory, self.backend.as_ref()) {
            let name = self.row_name(&key);
            self.stop_input(&key, "Device disconnected or changed");
            self.warn(format!("{name} is disconnected or changed. Click Start when it is back."));
        }
        if self.watch.as_ref().is_some_and(|watch| !watch.key.is_empty() && !self.inventory.devices.contains_key(&watch.key)) {
            self.stop_watching();
        }
        self.k20.observe_devices(&self.inventory);
        self.protection.refresh(&self.inventory, self.backend.now());
        let groups = groups(&self.inventory);
        if !groups.contains_key(self.selected.as_str()) {
            // A K20 is what most users of this page came for. A device that is only gone for a moment stays selected.
            let mut k20s = groups.values().filter(|group| group.members.iter().any(|(_, device)| device.is_k20()));
            if let (true, Some(group), None) = (self.selected.is_empty(), k20s.next(), k20s.next()) {
                self.selected = group.id.to_string();
            }
        }
    }

    fn on_input(&mut self, event: &InputEvent) {
        self.k20.observe_input(event);
        let key = path_key(&event.path);
        if let Some(device) = self.inventory.devices.get(&key) {
            self.protection.observe(device, event);
        }
        match self.sessions.observe(event, &key, &mut self.bindings, self.backend.as_ref()) {
            Observed::Controls(source, controls) => controls.iter().for_each(|control| self.on_control(control, &source)),
            Observed::Stopped(controls, problem) => {
                controls.iter().for_each(|control| self.note_control(control));
                self.warn(format!("{}: {problem}", self.row_name(&key)));
            }
            Observed::NotUsed => {}
        }
        self.on_watched(event, &key);
    }

    /// The diagnostics: marks the device that the user touches and keeps the watched events.
    fn on_watched(&mut self, event: &InputEvent, key: &str) {
        let is_mouse = self.inventory.devices.get(key).is_some_and(Device::is_mouse);
        if let (Some(Find::Button), true, false, Some(row)) = (self.find, event.can_identify(), is_mouse, self.rows.get_mut(key)) {
            row.mark = "button";
            row.hits += 1;
        }
        let is_wanted = self.watch.as_ref().is_some_and(|watch| (watch.key.is_empty() || watch.key == key) && (watch.is_direct == (event.route == Route::Direct)) && (watch.has_mouse || !is_mouse) && (watch.has_movement || !event.is_movement()));
        if is_wanted {
            self.note(event.tick, &self.row_name(key), event.kind_name(), event.details());
        }
    }

    fn note_control(&mut self, control: &Control) {
        let reset = control.reset.as_ref().map(|reason| format!(" (reset: {reason})")).unwrap_or_default();
        self.note(control.tick, &self.row_name(&path_key(&control.path)), "Control", format!("{} value={}{reset}", control.trigger(), control.value));
    }

    fn on_control(&mut self, control: &Control, source: &Source) {
        self.note_control(control);
        let is_selected = self.sessions.get(&path_key(&control.path)).is_some_and(|session| session.device.identity.group == self.selected);
        // The modifier key of a combination comes first. It is not the button that the user means.
        let is_part = self.held_back.contains(&path_key(&control.path)) && is_modifier_control(&control.id);
        if is_selected && !is_part && control.reset.is_none() {
            let is_start = matches!(control.state, State::Press | State::Step);
            if is_start {
                self.last_input = Some((control.path.clone(), control.trigger()));
            }
            if let Editing::Assignment { path, key, held, note } = &mut self.editing {
                if key.is_empty() && is_start {
                    (*path, *key, *note) = (control.path.clone(), control.trigger(), String::new());
                    *held = if control.state == State::Press { control.id.clone() } else { String::new() };
                } else if !held.is_empty() && *path == control.path && is_start {
                    *key = format!("{held}+{}", control.trigger());
                    held.clear();
                } else if *path == control.path && *held == control.id {
                    held.clear();
                } else if key.is_empty() && control.state == State::Value {
                    *note = "This control reports a position, so it needs an axis rule in Profiles. Press a button or turn a wheel.".to_string();
                }
            }
        }
        self.bindings.queue(control, source);
    }

    /// The milliseconds until a gesture has its next step without an event of the device. Then the program calls `next_action`.
    pub fn next_wake(&self) -> Option<u64> {
        self.bindings.next_wake().map(|time| time.saturating_sub(self.backend.now()))
    }

    /// The next action that a device asked for. The program runs it with `action_text` and gives the result to `finished`.
    pub fn next_action(&mut self) -> Option<Request> {
        self.bindings.wake(self.backend.now());
        if self.bindings.waiting() == 0 {
            return None;
        }
        if self.is_suspended || self.sessions.is_empty() {
            self.lock_actions("Input is not ready. Actions stopped.");
            return None;
        }
        let sessions = &self.sessions;
        let request = self.bindings.take_next(&|key| sessions.source(key), self.backend.now());
        if request.is_none() {
            self.warn(self.bindings.status.clone());
        }
        request
    }

    pub fn has_actions(&self) -> bool {
        self.bindings.waiting() > 0
    }

    pub fn finished(&mut self, request: &Request, text: &str, problem: Option<String>) {
        let result = problem.as_deref().unwrap_or("OK");
        self.note(self.backend.now(), "Haribol", "Action", format!("{} -> {text} | {result}", request.key));
        if let Some(problem) = problem {
            crate::log::warning(PLUGIN, &format!("The action {text} of a device failed: {problem}"));
            self.lock_actions("An action failed. Actions stopped.");
            self.warn(format!("The action {text} failed, so all device actions stopped: {problem}"));
        }
    }

    fn label(&self, path: &str, key: &str) -> String {
        let label = |key: &str| self.bindings.record(path).and_then(|record| record.profile.label(key)).unwrap_or_else(|| control_label(key, &|scan, code, side| self.backend.key_label(scan, code, side)));
        gesture_label(key, &label)
    }

    fn selected_members(&self) -> Vec<Device> {
        groups(&self.inventory).remove(self.selected.as_str()).map(|group| group.members.into_iter().map(|(_, device)| device.clone()).collect()).unwrap_or_default()
    }

    fn start(&mut self) -> Result<(), String> {
        if self.is_suspended {
            return Err("Haribol is disabled. Enable it first.".to_string());
        }
        let mut members = self.selected_members();
        if members.is_empty() {
            return Err("Choose a connected device first.".to_string());
        }
        self.stop_watching();
        self.find = None;
        if members.iter().any(Device::is_k20) {
            // The normal keys of a K20 are off while it is in raw mode, so only its button input counts.
            members.retain(Device::is_k20);
        }
        let (mut count, mut problems) = (0, Vec::new());
        for device in &members {
            match self.sessions.start(device, self.bindings.profile(&device.path), self.backend.as_ref(), &mut self.k20) {
                Ok(()) => count += 1,
                Err(problem) => problems.push(format!("{}: {problem}", device.role())),
            }
        }
        self.sessions.set_waiting(true);
        let first = problems.into_iter().next();
        if count == 0 {
            return Err(first.unwrap_or_else(|| "No input started.".to_string()));
        }
        let needs_profile = !members.iter().any(|device| self.sessions.get(&device.key()).is_some_and(|session| session.is_ready()));
        match first {
            _ if needs_profile => self.warn("This device needs a profile: it does not describe its buttons, or its format changed. Open Profiles."),
            Some(problem) => self.warn(format!("Started, but not all inputs. {problem}")),
            None => self.say("Running. Add an assignment, or use the saved ones."),
        }
        Ok(())
    }

    /// The source of a running input that can have assignments.
    fn ready_source(&self, path: &str) -> Result<Source, String> {
        self.sessions.get(&path_key(path)).filter(|session| session.is_ready()).map(|session| session.source.clone()).ok_or_else(|| "Click Start first: assignments belong to a running device.".to_string())
    }

    fn edit_assignment(&mut self, path: &str, key: &str) -> Result<(), String> {
        if key.is_empty() {
            let members = self.selected_members();
            if !members.iter().any(|device| self.ready_source(&device.path).is_ok()) {
                return Err("Click Start first: assignments belong to a running device.".to_string());
            }
        } else {
            self.ready_source(path)?;
            if !is_trigger(key) && !is_gesture(key) {
                return Err("This is not a button or a wheel step.".to_string());
            }
        }
        self.lock_actions("Editing an assignment. Actions are stopped.");
        self.editing = Editing::Assignment { path: path.to_string(), key: key.to_string(), held: String::new(), note: String::new() };
        Ok(())
    }

    /// The user chooses if the learned button acts when it is pressed, held or pressed twice.
    fn set_gesture(&mut self, gesture: &str) -> Result<(), String> {
        let Editing::Assignment { key, held, .. } = &mut self.editing else { return Err("No assignment is open.".to_string()) };
        *key = with_gesture(key, gesture).ok_or("Only a single button can be held or pressed twice.")?;
        held.clear();
        Ok(())
    }

    fn change_binding(&mut self, path: &str, key: &str, action: Option<Json>) -> Result<(), String> {
        let source = self.ready_source(path)?;
        self.bindings.save_binding(&source, key, action)?;
        self.editing = Editing::None;
        self.sessions.set_waiting(true);
        self.say("Saved.");
        Ok(())
    }

    fn save_assignment(&mut self, text: &str, registry: &ActionRegistry) -> Result<(), String> {
        let Editing::Assignment { path, key, .. } = &self.editing else { return Err("No assignment is open.".to_string()) };
        if key.is_empty() {
            return Err("Press a device button or turn a wheel first.".to_string());
        }
        let (path, key) = (path.clone(), key.clone());
        self.change_binding(&path, &key, Some(saved_action(text, registry)?))
    }

    fn open_profile(&mut self, path: &str) -> Result<Json, String> {
        let device = self.inventory.devices.get(&path_key(path)).ok_or("The device is disconnected.")?;
        let path = device.path.clone();
        self.lock_actions("Editing a profile. Actions are stopped.");
        let profile = self.bindings.profile(&path);
        self.editing = Editing::Profile { path, samples: Default::default() };
        Ok(success(vec![("profile", profile.json())]))
    }

    fn profile_path(&self) -> Result<String, String> {
        match &self.editing {
            Editing::Profile { path, .. } => Ok(path.clone()),
            _ => Err("No profile is open.".to_string()),
        }
    }

    fn read_preview(&mut self) -> Result<(), String> {
        let key = path_key(&self.profile_path()?);
        if self.is_suspended {
            return Err("Haribol is disabled. Enable it first.".to_string());
        }
        let device = self.inventory.devices.get(&key).ok_or("The device is disconnected.")?;
        self.sessions.start(device, self.bindings.profile(&device.path), self.backend.as_ref(), &mut self.k20)?;
        self.sessions.only_read(&key);
        Ok(())
    }

    /// Keeps the last report as one of the four samples of a button. With all four it looks for the bit of the button.
    fn sample(&mut self, place: usize) -> Result<Json, String> {
        let key = path_key(&self.profile_path()?);
        let session = self.sessions.get(&key).filter(|session| session.last_report.is_some()).ok_or("Click Read, then press and release the button one time.")?;
        // Only an input that describes no buttons itself gets a ready field. For the others the user checks the bit.
        let has_own_controls = session.format.as_ref().is_none_or(|format| format.has_controls());
        let report = session.last_report.clone();
        let Editing::Profile { samples, .. } = &mut self.editing else { return Err("No profile is open.".to_string()) };
        *samples.get_mut(place).ok_or("Unknown sample")? = report;
        let taken: Vec<Json> = samples.iter().map(|sample| sample.is_some().into()).collect();
        let [Some(first), Some(second), Some(third), Some(fourth)] = samples else {
            return Ok(success(vec![("taken", taken.into()), ("candidates", Vec::new().into()), ("canAdd", false.into())]));
        };
        let candidates = button_candidates([first, second, third, fourth])?;
        let can_add = candidates.len() == 1 && !has_own_controls;
        let candidates: Vec<Json> = candidates.iter().take(CANDIDATES_SHOWN).map(|found| object([("reportId", found.report_id.into()), ("offset", (found.offset as f64).into()), ("pressed", found.pressed.into())])).collect();
        Ok(success(vec![("taken", taken.into()), ("candidates", candidates.into()), ("canAdd", can_add.into())]))
    }

    fn save_profile(&mut self, profile: &Json) -> Result<(), String> {
        let key = path_key(&self.profile_path()?);
        let session = self.sessions.get(&key).ok_or("Click Read before you save: the profile belongs to the format of the connected device.")?;
        let mut profile = Profile::read(profile)?;
        if session.is_k20() && !profile.is_empty() {
            return Err("The K20 has its own built-in profile.".to_string());
        }
        if let Some(format) = &session.format {
            if profile.fields.iter().any(|field| !field.fits(format.report_bytes())) {
                return Err("A field goes past the report size.".to_string());
            }
        }
        profile.format = session.description.clone();
        let source = session.source.clone();
        self.bindings.save_profile(&source, profile)?;
        self.stop_input(&key, "Profile changed");
        self.stop_editing();
        self.say("Profile saved. Click Start to use it, then add assignments.");
        Ok(())
    }

    fn watch(&mut self, key: &str, is_direct: bool, has_mouse: bool, has_movement: bool) -> Result<(), String> {
        let device = self.inventory.devices.get(key);
        if !key.is_empty() && device.is_none() {
            return Err("This device is disconnected.".to_string());
        }
        let (path, is_direct, is_mouse) = device.map_or((String::new(), false, false), |device| (device.path.clone(), is_direct || !device.is_observed, device.is_mouse()));
        self.pause("Watching events. Device actions are off.");
        if is_direct {
            self.backend.start_reading(&path)?;
        }
        self.backend.watch_movement(has_movement);
        self.watch = Some(Watch { key: key.to_string(), is_direct, has_mouse: has_mouse || is_mouse, has_movement });
        Ok(())
    }

    fn start_finding(&mut self, find: Option<Find>) {
        if find.is_some() {
            self.pause(if find == Some(Find::Unplug) { "Unplug the device now. Its rows get a mark." } else { "Press a button of the device. Its rows get a mark." });
            self.rows.values_mut().for_each(|row| (row.mark, row.hits) = ("", 0));
        } else if self.find.is_some() {
            self.say(WATCH_ENDED);
        }
        self.find = find;
        self.backend.refresh();
    }

    /// The button of the page that switches the chosen K20 to its raw mode, after the user confirmed it. Nothing else may call this.
    fn use_k20_raw(&mut self) -> Result<(), String> {
        if self.is_suspended {
            return Err("Haribol is disabled. Enable it first.".to_string());
        }
        let device = self.selected_members().into_iter().find(Device::is_k20).ok_or("Choose a connected K20 first.")?;
        self.stop_watching();
        self.k20.request(&device, self.backend.as_ref()).inspect_err(|_| self.backend.stop_reading(&device.path))?;
        self.start()
    }

    /// The user wants the normal keys of the K20 back: Haribol stops reading it.
    fn release_k20(&mut self) {
        let key = path_key(&self.k20.target);
        self.stop_input(&key, "K20 USB return");
    }

    /// A call of the page. None: the call is not for the devices.
    pub fn call(&mut self, name: &str, arguments: &[Json], registry: &ActionRegistry) -> Option<Json> {
        let value = |place: usize| arguments.get(place).unwrap_or(&Json::Null);
        let text = |place: usize| value(place).text().unwrap_or_default();
        let is_yes = |place: usize| value(place).bool() == Some(true);
        let done = |()| success(Vec::new());
        let result = match name {
            "GetState" => return Some(self.state(value(0).number().unwrap_or(0.0), text(1), registry)),
            "Refresh" => {
                self.backend.refresh();
                Ok(done(()))
            }
            "Select" => {
                self.selected = text(0).to_string();
                self.last_input = None;
                if !matches!(self.editing, Editing::None) {
                    self.stop_editing();
                }
                Ok(done(()))
            }
            "Start" => self.start().map(done),
            "StopAll" => {
                self.pause("All devices stopped.");
                Ok(done(()))
            }
            "StopDevice" => {
                for device in self.selected_members() {
                    self.stop_input(&device.key(), "Device stopped");
                }
                self.say("Device stopped. Other devices go on.");
                Ok(done(()))
            }
            "EditAssignment" => self.edit_assignment(text(0), text(1)).map(done),
            "SetGesture" => self.set_gesture(text(0)).map(done),
            "SaveAssignment" => self.save_assignment(text(0), registry).map(done),
            "RemoveAssignment" => self.change_binding(text(0), text(1), None).map(done),
            "SetOwnKeys" => self.save_own_keys(is_yes(0)).map(done),
            "OpenProfile" => self.open_profile(text(0)),
            "ReadPreview" => self.read_preview().map(done),
            "TakeSample" => self.sample(value(0).number().unwrap_or(-1.0) as usize),
            "CheckProfile" => Profile::read(value(0)).map(|profile| success(vec![("profile", profile.json())])),
            "SaveProfile" => self.save_profile(value(0)).map(done),
            "OpenProtection" => {
                self.lock_actions("Checking the main keyboard. Actions are stopped.");
                self.protection.clear("Choose and check a separate main keyboard.");
                self.editing = Editing::Protection;
                Ok(done(()))
            }
            "CheckKeyboard" if matches!(self.editing, Editing::Protection) => self.protection.begin(text(0), &self.selected, &self.inventory, self.backend.now()).inspect_err(|problem| self.protection.clear(problem)).map(done),
            "StopEditing" => {
                self.stop_editing();
                Ok(done(()))
            }
            "Watch" => self.watch(&path_key(text(0)), is_yes(1), is_yes(2), is_yes(3)).map(done),
            "StopWatching" => {
                if self.watch.is_some() {
                    self.say(WATCH_ENDED);
                }
                self.stop_watching();
                Ok(done(()))
            }
            "Find" => {
                self.start_finding(match text(0) {
                    "unplug" => Some(Find::Unplug),
                    "button" => Some(Find::Button),
                    _ => None,
                });
                Ok(done(()))
            }
            "ClearEvents" => {
                self.events.clear();
                Ok(done(()))
            }
            "GetReport" => Ok(success(vec![("report", self.report(registry).into())])),
            "UseK20Raw" => self.use_k20_raw().map(done),
            "ReleaseK20" => {
                self.release_k20();
                Ok(done(()))
            }
            "ConfirmK20" => {
                self.release_k20();
                self.k20.confirm().map(|()| {
                    self.say(self.k20.status.clone());
                    done(())
                })
            }
            _ => return None,
        };
        self.hold_back();
        self.arm(registry);
        Some(result.unwrap_or_else(|problem| {
            self.warn(problem.clone());
            failure(&problem)
        }))
    }

    /// The state for the page, or only its number when the page has it already. `section` is `diagnostics` while the page shows them.
    fn state(&mut self, known: f64, section: &str, registry: &ActionRegistry) -> Json {
        self.protection.refresh(&self.inventory, self.backend.now());
        let state = self.read_state(section, registry);
        if state != self.shown {
            self.version += 1;
            self.shown = state;
        }
        let version = ("version", self.version.into());
        if known == f64::from(self.version) { success(vec![version]) } else { success(vec![version, ("state", self.shown.clone())]) }
    }

    fn read_state(&self, section: &str, registry: &ActionRegistry) -> Json {
        let number = |key: &str| self.rows.get(key).map_or(0, |row| row.number as u32);
        let groups = groups(&self.inventory);
        let shown_groups: Vec<Json> = groups.values().map(|group| {
            let inputs: Vec<Json> = group.members.iter().map(|(key, device)| {
                let session = self.sessions.get(key);
                object([("path", device.path.as_str().into()), ("role", device.role().into()), ("number", number(key).into()), ("isRunning", session.is_some().into()), ("isReady", session.is_some_and(|session| session.is_ready()).into())])
            }).collect();
            let has = |test: &dyn Fn(&Device) -> bool| group.members.iter().any(|(_, device)| test(device));
            object([
                ("id", group.id.into()),
                ("name", group.name.into()),
                ("number", group.members.iter().map(|(key, _)| number(key)).min().unwrap_or(0).into()),
                ("isK20", has(&Device::is_k20).into()),
                ("isMouse", has(&Device::is_mouse).into()),
                ("isKeyboard", has(&|device| device.kind == DeviceKind::Keyboard).into()),
                ("canOwnKeys", has(&Device::can_have_own_keys).into()),
                ("hasOwnKeys", group.members.iter().any(|(key, _)| self.bindings.record(key).is_some_and(|record| record.has_own_keys)).into()),
                ("areKeysHeld", group.members.iter().any(|(key, _)| self.held_back.contains(*key)).into()),
                ("isMainKeyboard", has(&|device| device.kind == DeviceKind::Keyboard && device.identity.is_known && device.identity.is_physical).into()),
                ("count", group.members.iter().map(|(key, _)| self.bindings.record(key).map_or(0, |record| record.bindings.len() as u32)).sum::<u32>().into()),
                ("inputs", inputs.into()),
            ])
        }).collect();
        let members = groups.get(self.selected.as_str()).map(|group| group.members.as_slice()).unwrap_or_default();
        let assignments: Vec<Json> = members.iter().filter_map(|(key, _)| self.bindings.record(key)).flat_map(|record| record.bindings.iter().map(move |(key, action)| (record, key, action))).map(|(record, key, action)| {
            let text = action_text(action, registry);
            let problem = registry.problems(&text).into_iter().next().unwrap_or_default();
            object([("path", record.source.path.as_str().into()), ("key", key.as_str().into()), ("label", self.label(&record.source.path, key).into()), ("action", text.into()), ("problem", problem.into()), ("similar", similar_action(&action_name(action)).filter(|name| registry.has(name)).unwrap_or_default().into())])
        }).collect();
        let last_input = self.last_input.as_ref().map(|(path, key)| self.label(path, key)).unwrap_or_default();
        let k20 = &self.k20;
        let step = if !k20.is_pending { "" } else if !k20.was_disconnected { "unplug" } else if !k20.is_connected { "connect" } else { "check" };
        let mut state = vec![
            ("status".to_string(), self.status.as_str().into()),
            ("isProblem".to_string(), self.is_problem.into()),
            ("isSuspended".to_string(), self.is_suspended.into()),
            ("isRunning".to_string(), (!self.sessions.is_empty()).into()),
            ("isActive".to_string(), self.bindings.is_enabled().into()),
            ("actions".to_string(), self.bindings.status.as_str().into()),
            ("groups".to_string(), shown_groups.into()),
            ("selected".to_string(), if groups.contains_key(self.selected.as_str()) { self.selected.as_str() } else { "" }.into()),
            ("lastInput".to_string(), last_input.into()),
            ("assignments".to_string(), assignments.into()),
            ("k20".to_string(), object([("isPending", k20.is_pending.into()), ("isReadable", k20.is_readable.into()), ("canConfirm", k20.can_confirm().into()), ("step", step.into()), ("status", k20.status.as_str().into())])),
        ];
        match &self.editing {
            Editing::None => {}
            Editing::Assignment { path, key, note, .. } => state.push(("assignment".to_string(), object([("path", path.as_str().into()), ("key", key.as_str().into()), ("label", if key.is_empty() { String::new() } else { self.label(path, key) }.into()), ("note", note.as_str().into())]))),
            Editing::Profile { path, .. } => state.push(("profile".to_string(), self.preview(path))),
            Editing::Protection => state.push(("protection".to_string(), object([("status", self.protection.status.as_str().into()), ("isStarted", self.protection.is_started().into()), ("isConfirmed", self.protection.is_confirmed().into())]))),
        }
        if section == "diagnostics" {
            state.push(("diagnostics".to_string(), self.diagnostics()));
        }
        Json::Object(state)
    }

    fn preview(&self, path: &str) -> Json {
        let session = self.sessions.get(&path_key(path));
        let report = session.and_then(|session| session.last_report.as_deref()).unwrap_or_default();
        let axis = session.and_then(|session| session.last_axis.as_deref());
        object([
            ("path", path.into()),
            ("isReading", session.is_some().into()),
            ("isMismatch", session.is_some_and(|session| session.is_mismatch).into()),
            ("canEditFields", session.is_some_and(|session| session.format.is_some() && !session.is_k20()).into()),
            ("preview", hex(&report[..report.len().min(PREVIEW_BYTES)]).into()),
            ("reportId", report.first().copied().unwrap_or(0).into()),
            ("axis", axis.unwrap_or_default().into()),
            ("axisLabel", axis.map(|axis| self.label(path, axis)).unwrap_or_default().into()),
        ])
    }

    fn diagnostics(&self) -> Json {
        let mut rows: Vec<&Row> = self.rows.values().collect();
        rows.sort_by_key(|row| row.number);
        let rows: Vec<Json> = rows.into_iter().map(|row| {
            let device = &row.device;
            object([
                ("number", (row.number as u32).into()),
                ("name", device.name.as_str().into()),
                ("role", device.role().into()),
                ("isConnected", row.is_connected.into()),
                ("state", row.state.into()),
                ("mark", row.mark.into()),
                ("hits", (row.hits as u32).into()),
                ("isObserved", device.is_observed.into()),
                ("path", device.path.as_str().into()),
                ("details", format!("{} | usage {:04X}:{:04X} | report {} bytes", device.ids, device.usage_page, device.usage, device.report_bytes).into()),
            ])
        }).collect();
        let watch = self.watch.as_ref();
        object([
            ("rows", rows.into()),
            ("events", self.events.iter().cloned().collect::<Vec<_>>().into()),
            ("isWatching", watch.is_some().into()),
            ("watched", watch.map(|watch| self.rows.get(&watch.key).map_or("", |row| row.device.path.as_str())).unwrap_or_default().into()),
            ("find", match self.find {
                Some(Find::Unplug) => "unplug",
                Some(Find::Button) => "button",
                None => "",
            }.into()),
            ("isRemote", self.inventory.is_remote.into()),
        ])
    }

    /// Everything as a text, for a question about a device.
    fn report(&self, registry: &ActionRegistry) -> String {
        let mut lines = vec!["Haribol device input (Rust core, report 1)".to_string(), format!("Remote session={}; status={}", self.inventory.is_remote, self.status)];
        lines.extend(self.inventory.facts.iter().cloned());
        lines.extend([String::new(), self.k20.report(), "ACTIVE INPUTS".to_string()]);
        for (key, session) in self.sessions.iter() {
            lines.push(format!("{} | {:?} | profile={} | layout={} | {key}", session.device.name, session.route, session.source.profile, session.source.layout));
            lines.push(format!("ready={}; mismatch={}; fields={}; axes={}; held={}", session.is_ready(), session.is_mismatch, session.profile.fields.len(), session.profile.axes.len(), session.held()));
            lines.extend(session.reports.iter().cloned());
        }
        lines.extend([String::new(), "ASSIGNMENTS".to_string(), format!("on={}; waiting={}; status={}; file={}", self.bindings.is_enabled(), self.bindings.waiting(), self.bindings.status, self.bindings.place())]);
        for (path, record) in self.bindings.records() {
            lines.push(path.clone());
            lines.extend(record.bindings.iter().map(|(key, action)| format!("  {key} -> {}", action_text(action, registry))));
        }
        lines.extend([String::new(), "DEVICES".to_string()]);
        for row in self.rows.values() {
            let device = &row.device;
            lines.push(format!("#{} | {} | {} | {} | {} | {} | {:04X}:{:04X} | report bytes={} | observed={} | group={} | known={} | physical={} | {}", row.number, device.name, row.state, row.mark, device.kind.name(), device.ids, device.usage_page, device.usage, device.report_bytes, device.is_observed, device.identity.group, device.identity.is_known, device.identity.is_physical, device.path));
        }
        lines.extend([String::new(), format!("EVENTS (last {EVENTS_KEPT})")]);
        lines.extend(self.events.iter().map(|event| format!("{} | {} | {} | {}", event.number_of("tick").unwrap_or(0.0), event.text_of("device"), event.text_of("kind"), event.text_of("text"))));
        lines.join("\n")
    }
}

/// The actions `ShowDeviceInput` and `PauseDeviceInput`.
pub struct DeviceInputModule {
    /// Both only ask the program: it opens the window, or it stops the devices after the running action.
    pub show: Rc<dyn Fn()>,
    pub pause: Rc<dyn Fn()>,
}

impl Module for DeviceInputModule {
    fn id(&self) -> &'static str {
        PLUGIN
    }

    fn actions(&self) -> Vec<Action> {
        let action = |name, description, ask: &Rc<dyn Fn()>| {
            let ask = ask.clone();
            Action { name, description, params: Vec::new(), handler: Box::new(move |_| {
                ask();
                Ok(true)
            }) }
        };
        vec![action("ShowDeviceInput", "Open device controls, HID profiles, and assignments", &self.show), action("PauseDeviceInput", "Stop input and actions for all devices", &self.pause)]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device_bindings::testing::MemoryStore;
    use crate::device_input::testing::{device, key_event, report_event};
    use crate::device_input::{Identity, Input};
    use crate::keys::Key;
    use crate::device_k20::testing::{k20, FakeK20, Folder};
    use crate::device_sessions::testing::FakeBackend;

    const KEYS: &str = "KEYS";
    const PRESS: &str = "Key.SC001E.VK41.E0.press";

    struct Scene {
        host: DeviceInputHost,
        backend: Rc<FakeBackend>,
        store: MemoryStore,
        port: FakeK20,
        registry: ActionRegistry,
        _folder: Folder,
    }

    impl Scene {
        fn new(name: &str) -> Scene {
            let (folder, backend, store, port) = (Folder::new(&format!("device-host-{name}")), Rc::new(FakeBackend::default()), MemoryStore::default(), FakeK20::default());
            let mut registry = ActionRegistry::default();
            registry.add_module(&DeviceInputModule { show: Rc::new(|| {}), pause: Rc::new(|| {}) }).unwrap();
            let host = DeviceInputHost::new(Box::new(backend.clone()), Bindings::new(Box::new(store.clone())), K20Mode::new(folder.0.join("recovery.ini"), Box::new(port.clone())));
            Scene { host, backend, store, port, registry, _folder: folder }
        }

        /// A scene with a keyboard of the group `one` and a media input of the group `two`.
        fn with_devices(name: &str) -> Scene {
            let mut scene = Scene::new(name);
            scene.list(vec![device(KEYS, "one", DeviceKind::Keyboard), device("MEDIA", "two", DeviceKind::Hid)]);
            scene
        }

        fn list(&mut self, devices: Vec<Device>) {
            let devices: BTreeMap<String, Device> = devices.into_iter().map(|device| (device.key(), device)).collect();
            for (key, device) in &devices {
                self.backend.identities.borrow_mut().insert(key.clone(), Identity { ..device.identity.clone() });
            }
            self.host.on_event(BackendEvent::Devices(Inventory { devices, ..Inventory::default() }), &self.registry);
        }

        fn call(&mut self, name: &str, arguments: &[Json]) -> Json {
            self.host.call(name, arguments, &self.registry).unwrap_or_else(|| panic!("{name} is unknown"))
        }

        fn ok(&mut self, name: &str, arguments: &[Json]) -> Json {
            let answer = self.call(name, arguments);
            assert_eq!(answer.get("ok").and_then(Json::bool), Some(true), "{name}: {}", answer.write());
            answer
        }

        fn state(&mut self) -> Json {
            self.ok("GetState", &[0.into(), "diagnostics".into()]).get("state").cloned().unwrap()
        }

        fn input(&mut self, event: InputEvent) {
            self.host.on_event(BackendEvent::Input(event), &self.registry);
        }

        /// The keyboard runs and its key A opens the page.
        fn assign(&mut self) {
            self.ok("Select", &["one".into()]);
            self.ok("Start", &[]);
            self.ok("EditAssignment", &["".into(), "".into()]);
            self.input(key_event(KEYS, true, 0, 1));
            self.input(key_event(KEYS, false, 0, 2));
            self.ok("SaveAssignment", &["ShowDeviceInput".into()]);
        }
    }

    fn is_on(state: &Json, name: &str) -> bool {
        state.get(name).and_then(Json::bool) == Some(true)
    }

    #[test]
    fn a_button_is_learned_and_runs_its_action() {
        let mut scene = Scene::with_devices("learn");
        assert_eq!(scene.call("EditAssignment", &["".into(), "".into()]).get("ok").and_then(Json::bool), Some(false));
        scene.assign();
        let state = scene.state();
        assert!(is_on(&state, "isActive"));
        let assignment = &state.get("assignments").and_then(Json::list).unwrap()[0];
        assert_eq!((assignment.text_of("key"), assignment.text_of("label"), assignment.text_of("action"), assignment.text_of("problem")), (PRESS, "A", "ShowDeviceInput", ""));
        assert_eq!(scene.host.next_action(), None, "the learned press runs nothing");
        scene.input(key_event(KEYS, true, 0, 3));
        let request = scene.host.next_action().unwrap();
        assert_eq!(request.key, PRESS);
        scene.host.finished(&request, "ShowDeviceInput", None);
        assert!(scene.store.file.borrow().as_ref().unwrap().write().contains(PRESS));
    }

    #[test]
    fn a_learned_button_can_wait_for_a_hold() {
        let mut scene = Scene::with_devices("hold");
        scene.assign();
        assert!(scene.call("SetGesture", &["hold".into()]).text_of("error").contains("No assignment"));
        scene.ok("EditAssignment", &["".into(), "".into()]);
        assert!(scene.call("SetGesture", &["hold".into()]).text_of("error").contains("single button"));
        scene.input(key_event(KEYS, true, 0, 1));
        scene.ok("SetGesture", &["hold".into()]);
        scene.input(key(0x42, "B", true));
        assert_eq!(scene.state().get("assignment").unwrap().text_of("label"), "A, held", "the chosen gesture stays");
        scene.input(key(0x42, "B", false));
        scene.input(key_event(KEYS, false, 0, 2));
        scene.ok("SaveAssignment", &["PauseDeviceInput".into()]);
        assert_eq!(scene.host.next_wake(), None);
        scene.input(key_event(KEYS, true, 0, 0));
        assert_eq!((scene.host.next_action(), scene.host.next_wake()), (None, Some(500)));
        scene.backend.clock.set(501);
        assert_eq!(scene.host.next_action().unwrap().key, "Key.SC001E.VK41.E0.hold");
        scene.ok("RemoveAssignment", &[KEYS.into(), "Key.SC001E.VK41.E0.hold".into()]);
        assert_eq!(scene.state().get("assignments").and_then(Json::list).unwrap().len(), 1);
    }

    #[test]
    fn a_second_button_during_the_first_one_makes_a_combination() {
        let mut scene = Scene::with_devices("combination");
        scene.ok("Select", &["one".into()]);
        scene.ok("Start", &[]);
        scene.ok("EditAssignment", &["".into(), "".into()]);
        scene.input(key_event(KEYS, true, 0, 1));
        scene.input(key(0x42, "B", true));
        scene.input(key(0x43, "C", true));
        assert_eq!(scene.state().get("assignment").unwrap().text_of("label"), "A + Key 42");
        for event in [key(0x43, "C", false), key(0x42, "B", false), key_event(KEYS, false, 0, 11)] {
            scene.input(event);
        }
        scene.ok("SaveAssignment", &["ShowDeviceInput".into()]);
        scene.input(key(0x42, "B", true));
        assert_eq!(scene.host.next_action(), None, "the second button alone does nothing");
        scene.input(key(0x42, "B", false));
        scene.input(key_event(KEYS, true, 0, 12));
        scene.input(key(0x42, "B", true));
        assert_eq!(scene.host.next_action().unwrap().key, "Key.SC001E.VK41.E0+Key.SC0042.VK42.E1.press");
        // After the release of the first button another button is no part of a combination.
        scene.ok("EditAssignment", &["".into(), "".into()]);
        for event in [key(0x42, "B", false), key_event(KEYS, false, 0, 13), key_event(KEYS, true, 0, 14), key_event(KEYS, false, 0, 15), key(0x42, "B", true)] {
            scene.input(event);
        }
        assert_eq!(scene.state().get("assignment").unwrap().text_of("label"), "A");
    }

    fn key(code: u16, name: &str, is_pressed: bool) -> InputEvent {
        InputEvent { input: Input::Key { scan: code, code, side: 1, is_pressed, key: Key::from_name(name) }, ..key_event(KEYS, is_pressed, 0, 10) }
    }

    fn chord(is_pressed: bool) -> InputEvent {
        InputEvent { input: Input::Chord { id: "Custom.Chord_Win_D".to_string(), is_pressed }, ..key_event(KEYS, is_pressed, 0, 11) }
    }

    impl Scene {
        fn held_back(&self) -> Vec<String> {
            self.backend.held_back.borrow().iter().cloned().collect()
        }

        /// A mouse with a keyboard and a media input, beside a main keyboard.
        fn with_own_keys(name: &str) -> Scene {
            let mut scene = Scene::new(name);
            scene.list(vec![device(KEYS, "one", DeviceKind::Keyboard), device("MEDIA", "one", DeviceKind::Hid), device("POINTER", "one", DeviceKind::Mouse), device("MAIN", "two", DeviceKind::Keyboard)]);
            scene.ok("Select", &["one".into()]);
            assert!(scene.call("SetOwnKeys", &[true.into()]).text_of("error").contains("Start"));
            scene.ok("Start", &[]);
            assert!(scene.held_back().is_empty(), "off until the user turns it on");
            scene.ok("SetOwnKeys", &[true.into()]);
            scene
        }
    }

    #[test]
    fn a_combination_is_learned_as_one_button_and_runs_its_action() {
        let mut scene = Scene::with_own_keys("own-learn");
        assert_eq!(scene.held_back(), [KEYS, "MEDIA"]);
        scene.ok("EditAssignment", &["".into(), "".into()]);
        scene.input(key(0x5B, "LWin", true));
        assert_eq!(scene.state().get("assignment").unwrap().text_of("key"), "", "Win alone is not the button");
        scene.input(chord(true));
        assert_eq!(scene.state().get("assignment").unwrap().text_of("label"), "Win+D");
        scene.input(chord(false));
        scene.ok("SaveAssignment", &["ShowDeviceInput".into()]);
        assert!(is_on(&scene.state(), "isActive"), "no key counts as held");
        scene.input(key(0x5B, "LWin", true));
        scene.input(chord(true));
        assert_eq!(scene.host.next_action().unwrap().key, "Custom.Chord_Win_D.press");
        assert_eq!(scene.host.next_action(), None);
    }

    #[test]
    fn own_keys_end_with_the_device_and_come_back_only_with_start() {
        let mut scene = Scene::with_own_keys("own-end");
        let all = |scene: &mut Scene| scene.ok("Start", &[]);
        scene.ok("StopAll", &[]);
        assert!(scene.held_back().is_empty());
        all(&mut scene);
        assert_eq!(scene.held_back(), [KEYS, "MEDIA"], "the option is saved");
        scene.ok("StopDevice", &[]);
        assert!(scene.held_back().is_empty());
        all(&mut scene);
        scene.host.is_suspended = true;
        scene.host.pause("Haribol is disabled.");
        assert!(scene.held_back().is_empty());
        scene.host.is_suspended = false;
        all(&mut scene);
        scene.list(vec![device("MAIN", "two", DeviceKind::Keyboard)]);
        assert!(scene.held_back().is_empty(), "the receiver is unplugged");
        scene.list(vec![device(KEYS, "one", DeviceKind::Keyboard), device("MAIN", "two", DeviceKind::Keyboard)]);
        assert!(scene.held_back().is_empty(), "it comes back, but nobody clicked Start");
        all(&mut scene);
        assert_eq!(scene.held_back(), [KEYS]);
        scene.ok("SetOwnKeys", &[false.into()]);
        assert!(scene.held_back().is_empty());
    }

    #[test]
    fn a_refused_hold_and_an_only_keyboard_say_so() {
        let mut scene = Scene::with_own_keys("own-refused");
        scene.ok("StopAll", &[]);
        scene.backend.refuses_hold.set(true);
        scene.ok("Start", &[]);
        let state = scene.state();
        assert!(is_on(&state, "isProblem") && state.text_of("status").contains("no hook") && is_on(&state, "isRunning"));
        let mut scene = Scene::new("own-only");
        scene.list(vec![device(KEYS, "one", DeviceKind::Keyboard)]);
        scene.ok("Select", &["one".into()]);
        scene.ok("Start", &[]);
        assert!(scene.call("SetOwnKeys", &[true.into()]).text_of("error").contains("only keyboard"));
    }

    #[test]
    fn a_failed_action_stops_all_actions_until_start() {
        let mut scene = Scene::with_devices("failed");
        scene.assign();
        scene.input(key_event(KEYS, true, 0, 3));
        let request = scene.host.next_action().unwrap();
        scene.host.finished(&request, "ShowDeviceInput", Some("test".to_string()));
        let state = scene.state();
        assert!(!is_on(&state, "isActive") && is_on(&state, "isProblem") && state.text_of("status").contains("test"));
        scene.input(key_event(KEYS, false, 0, 4));
        assert!(!is_on(&scene.state(), "isActive"));
        scene.ok("Start", &[]);
        assert!(is_on(&scene.state(), "isActive"));
    }

    #[test]
    fn editing_and_a_closed_page_keep_the_actions_off() {
        let mut scene = Scene::with_devices("editing");
        scene.assign();
        for (name, argument) in [("EditAssignment", ""), ("OpenProfile", KEYS), ("OpenProtection", "")] {
            scene.ok("Start", &[]);
            assert!(is_on(&scene.state(), "isActive"));
            scene.ok(name, &[argument.into(), "".into()]);
            assert!(!is_on(&scene.state(), "isActive"));
            scene.host.leave_page();
            scene.input(key_event(KEYS, false, 0, 5));
            let state = scene.state();
            assert!(!is_on(&state, "isActive") && is_on(&state, "isRunning"), "{name}: the device goes on, its actions wait for Start");
        }
    }

    #[test]
    fn a_pause_stops_every_input_and_a_suspended_program_starts_none() {
        let mut scene = Scene::with_devices("pause");
        scene.assign();
        scene.input(key_event(KEYS, true, 0, 3));
        scene.host.is_suspended = true;
        scene.host.pause("Haribol is disabled.");
        assert_eq!(scene.host.next_action(), None);
        assert!(!is_on(&scene.state(), "isRunning"));
        assert!(scene.call("Start", &[]).text_of("error").contains("disabled"));
    }

    #[test]
    fn a_device_that_leaves_stops_alone() {
        let mut scene = Scene::with_devices("leaves");
        scene.assign();
        scene.ok("Select", &["two".into()]);
        scene.ok("Start", &[]);
        scene.list(vec![device(KEYS, "one", DeviceKind::Keyboard)]);
        let state = scene.state();
        assert!(is_on(&state, "isRunning") && is_on(&state, "isActive") && is_on(&state, "isProblem"));
        assert_eq!(state.text_of("selected"), "");
    }

    #[test]
    fn the_page_gets_the_state_only_when_it_is_new() {
        let mut scene = Scene::with_devices("version");
        let first = scene.ok("GetState", &[0.into()]);
        let version = first.get("version").cloned().unwrap();
        assert!(first.get("state").is_some());
        assert!(scene.ok("GetState", std::slice::from_ref(&version)).get("state").is_none());
        scene.ok("Select", &["one".into()]);
        assert!(scene.ok("GetState", &[version]).get("state").is_some());
    }

    #[test]
    fn four_samples_give_a_field_that_can_be_saved() {
        let mut scene = Scene::with_devices("samples");
        scene.backend.has_no_controls.set(true);
        scene.ok("Select", &["two".into()]);
        scene.ok("OpenProfile", &["MEDIA".into()]);
        assert!(scene.call("TakeSample", &[0.into()]).text_of("error").contains("Read"));
        scene.ok("ReadPreview", &[]);
        let mut answer = Json::Null;
        for (place, bits) in [0u8, 4, 0, 4].into_iter().enumerate() {
            scene.input(report_event("MEDIA", Route::Observed, &[1, bits, 0], 1));
            answer = scene.ok("TakeSample", &[(place as i32).into()]);
        }
        assert_eq!(answer.get("candidates").unwrap().write(), r#"[{"reportId":1,"offset":10,"pressed":1}]"#);
        assert!(is_on(&answer, "canAdd"));
        let field = |offset: i32| Json::parse(&format!(r#"{{"axes":[],"fields":[{{"id":"Learned","label":"Side","kind":"button","reportId":1,"offset":{offset},"bits":1,"signed":0,"pressed":1,"guardByte":-1,"guardValue":0}}]}}"#)).unwrap();
        assert!(scene.call("SaveProfile", &[field(24)]).text_of("error").contains("past the report"));
        scene.ok("SaveProfile", &[field(10)]);
        scene.ok("Start", &[]);
        scene.input(report_event("MEDIA", Route::Observed, &[1, 4, 0], 2));
        assert_eq!(scene.state().text_of("lastInput"), "Side");
    }

    #[test]
    fn the_diagnostics_find_a_device_and_show_its_events() {
        let mut scene = Scene::with_devices("find");
        scene.assign();
        scene.ok("Find", &["button".into()]);
        scene.input(key_event(KEYS, true, 0, 3));
        assert!(!is_on(&scene.state(), "isRunning"));
        let mark = |state: &Json, place: usize| state.get("diagnostics").and_then(|part| part.get("rows")).and_then(Json::list).unwrap()[place].text_of("mark").to_string();
        assert_eq!(mark(&scene.state(), 0), "button");
        scene.ok("Find", &["unplug".into()]);
        scene.list(vec![device(KEYS, "one", DeviceKind::Keyboard)]);
        assert_eq!([mark(&scene.state(), 0), mark(&scene.state(), 1)], ["", "unplugged"]);
        scene.ok("Watch", &["keys".into()]);
        scene.ok("ClearEvents", &[]);
        scene.input(key_event(KEYS, true, 0, 4));
        assert!(scene.state().get("diagnostics").unwrap().get("events").unwrap().write().contains("vk=41"));
        assert!(scene.ok("GetReport", &[]).text_of("report").contains("vk=41"));
        scene.host.leave_page();
        assert!(!is_on(scene.state().get("diagnostics").unwrap(), "isWatching"));
    }

    #[test]
    fn no_page_call_but_the_button_asks_a_k20_for_its_raw_mode() {
        let mut scene = Scene::new("k20");
        scene.list(vec![k20(), device(KEYS, "one", DeviceKind::Keyboard)]);
        let state = scene.state();
        assert_eq!(state.text_of("selected"), "k20-group", "the only K20 is chosen at once");
        for name in ["Refresh", "Start", "StopDevice", "EditAssignment", "OpenProfile", "ReadPreview", "StopEditing", "Watch", "Find", "ReleaseK20", "ConfirmK20", "StopAll", "GetReport", "GetState"] {
            scene.call(name, &["K20-PATH".into(), true.into()]);
        }
        assert!(!scene.port.calls.borrow().contains(&"request"));
        scene.ok("UseK20Raw", &[]);
        let state = scene.state();
        assert!(is_on(&state, "isRunning") && is_on(state.get("k20").unwrap(), "isPending"));
        assert_eq!(scene.call("UseK20Raw", &[]).get("ok").and_then(Json::bool), Some(false), "one request until the normal keys are back");
        assert_eq!(scene.port.calls.borrow().iter().filter(|call| **call == "request").count(), 1);
    }

    #[test]
    fn only_a_chosen_k20_gets_the_request() {
        let mut scene = Scene::new("no-k20");
        scene.list(vec![device(KEYS, "one", DeviceKind::Keyboard)]);
        scene.call("Select", &["one".into()]);
        assert!(scene.call("UseK20Raw", &[]).text_of("error").contains("K20"));
        assert!(scene.port.calls.borrow().is_empty());
    }

    #[test]
    fn an_action_for_virtual_desktops_names_the_one_of_the_workspaces() {
        let mut scene = Scene::new("similar");
        let file = r#"{"schemaVersion":1,"target":{"path":"K20-PATH","usbInstanceId":"USB\\VID_256C&PID_0069\\1","firmware":"HUION_T21h_230511"},"bindings":{"K20.Button13.press":{"name":"GoToPrevDesktop","params":[]}}}"#;
        *scene.store.file.borrow_mut() = Some(Json::parse(file).unwrap());
        scene.host.bindings = Bindings::new(Box::new(scene.store.clone()));
        scene.list(vec![k20()]);
        let state = scene.state();
        let assignment = &state.get("assignments").and_then(Json::list).unwrap()[0];
        assert_eq!((assignment.text_of("label"), assignment.text_of("action")), ("Button 13", "GoToPrevDesktop"));
        assert!(!assignment.text_of("problem").is_empty());
    }
}
