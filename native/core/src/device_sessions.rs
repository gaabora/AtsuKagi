//! The inputs that run now, each with its own state. It follows `includes/DeviceInputSessions.ahk`.
//! An input that is lost, changed or not readable stops alone. The actions of an input start only after all its buttons are up.

use crate::device_bindings::{Bindings, Source};
use crate::device_input::{Control, ControlReader, Device, DeviceBackend, DeviceKind, Input, InputEvent, Inventory, K20Reader, ReportFormat, Route, State};
use crate::device_k20::K20Mode;
use crate::device_profile::{AxisReader, Profile};
use std::collections::{BTreeMap, VecDeque};
use std::rc::Rc;

/// The last reports of an input, for the diagnostics.
const REPORTS_KEPT: usize = 120;

enum Reader {
    Standard(ControlReader),
    K20(K20Reader),
}

pub struct Session {
    pub source: Source,
    pub device: Device,
    pub route: Route,
    pub profile: Profile,
    pub format: Option<Rc<dyn ReportFormat>>,
    /// What a new profile belongs to.
    pub description: String,
    /// The saved fields belong to another format of the device, so nothing is read with them.
    pub is_mismatch: bool,
    /// The input has no known controls, so it needs fields or axis rules of the user.
    pub needs_profile: bool,
    /// The actions start when all buttons are up.
    pub is_waiting: bool,
    pub last_report: Option<Vec<u8>>,
    pub reports: VecDeque<String>,
    /// The axis that moved last, for a new axis rule.
    pub last_axis: Option<String>,
    reader: Reader,
    axes: AxisReader,
}

impl Session {
    pub fn is_ready(&self) -> bool {
        !self.is_mismatch && !self.needs_profile
    }

    pub fn is_k20(&self) -> bool {
        matches!(self.reader, Reader::K20(_))
    }

    pub fn held(&self) -> usize {
        self.axes.held() + match &self.reader {
            Reader::Standard(reader) => reader.held(),
            Reader::K20(reader) => reader.held(),
        }
    }

    fn read(&mut self, event: &InputEvent) -> Result<Option<Vec<Control>>, String> {
        let mut parsed = None;
        if let Input::Report { data, length } = &event.input {
            self.last_report = Some(data.clone());
            self.reports.push_back(format!("{} | {}", event.tick, event.details()));
            if self.reports.len() > REPORTS_KEPT {
                self.reports.pop_front();
            }
            if let (Some(format), false) = (&self.format, self.is_mismatch) {
                parsed = Some(if self.profile.fields.is_empty() { format.decode(data, *length)? } else { self.profile.parse(data)? });
            }
        }
        if self.is_mismatch {
            return Ok(Some(Vec::new()));
        }
        let controls = match (&mut self.reader, &event.input) {
            (Reader::Standard(reader), _) => reader.read(event, parsed),
            (Reader::K20(reader), Input::Report { data, .. }) => match reader.read(data, event.tick) {
                Some(controls) => controls,
                None => return Ok(None),
            },
            _ => return Ok(None),
        };
        let mut found = Vec::new();
        for control in controls {
            if control.state == State::Value {
                self.last_axis = Some(control.id.clone());
            }
            found.extend(self.axes.apply(&self.profile, control)?);
        }
        Ok(Some(found))
    }

    fn reset(&mut self, tick: u64, reason: &str) -> Vec<Control> {
        let mut controls = match &mut self.reader {
            Reader::Standard(reader) => reader.reset(tick, reason),
            Reader::K20(reader) => reader.reset(tick, reason),
        };
        controls.extend(self.axes.reset(&self.source.path, tick, reason));
        controls
    }
}

/// What an event was for the running inputs.
#[derive(Debug, PartialEq)]
pub enum Observed {
    /// It belongs to no running input, or it is no known report.
    NotUsed,
    Controls(Source, Vec<Control>),
    /// The input stopped: the releases of its buttons, and why.
    Stopped(Vec<Control>, String),
}

#[derive(Default)]
pub struct Sessions {
    active: BTreeMap<String, Session>,
}

impl Sessions {
    pub fn is_empty(&self) -> bool {
        self.active.is_empty()
    }

    pub fn iter(&self) -> impl Iterator<Item = (&String, &Session)> {
        self.active.iter()
    }

    pub fn get(&self, key: &str) -> Option<&Session> {
        self.active.get(key)
    }

    /// Starts one input. For one that runs it only lets its actions start again.
    pub fn start(&mut self, device: &Device, profile: Profile, backend: &dyn DeviceBackend, k20: &mut K20Mode) -> Result<(), String> {
        let key = device.key();
        if let Some(session) = self.active.get_mut(&key) {
            session.is_waiting = true;
            return Ok(());
        }
        let identity = backend.identity(&device.path)?;
        let is_k20 = device.is_k20();
        let route = if device.is_observed && !is_k20 { Route::Observed } else { Route::Direct };
        let (mut layout, mut format, mut name, mut id) = (format!("{}:{}:{}:{}", device.ids, device.kind.name(), device.usage_page, device.usage), None, device.kind.name().to_lowercase(), identity.id.clone());
        let description = if is_k20 {
            let facts = k20.resume(device, backend)?;
            (layout, name, id) = (facts.firmware, "k20".to_string(), facts.usb_id);
            layout.clone()
        } else {
            if route == Route::Direct || device.kind == DeviceKind::Hid {
                let found = backend.report_format(&device.path)?;
                layout = format!("{layout}:{}", found.signature());
                name = "hid".to_string();
                format = Some(found);
            }
            if route == Route::Direct {
                backend.start_reading(&device.path)?;
            }
            format.as_ref().map_or_else(|| layout.clone(), |format| format.description().to_string())
        };
        let reader = if is_k20 { Reader::K20(K20Reader::new(&device.path)) } else { Reader::Standard(ControlReader::new(&device.path)) };
        let session = Session {
            source: Source { path: device.path.clone(), id, profile: name, layout },
            device: Device { identity, ..device.clone() },
            route,
            is_mismatch: !profile.fields.is_empty() && profile.format != description,
            needs_profile: format.as_ref().is_some_and(|format| !format.is_bindable()) && profile.is_empty(),
            profile,
            format,
            description,
            is_waiting: true,
            last_report: None,
            reports: VecDeque::new(),
            last_axis: None,
            reader,
            axes: AxisReader::default(),
        };
        self.active.insert(key, session);
        Ok(())
    }

    /// Stops one input. The answer has the marked releases of its held buttons.
    pub fn stop(&mut self, key: &str, reason: &str, bindings: &mut Bindings, backend: &dyn DeviceBackend) -> Vec<Control> {
        let Some(mut session) = self.active.remove(key) else { return Vec::new() };
        bindings.disable_source(reason, key);
        backend.stop_reading(&session.source.path);
        session.reset(backend.now(), reason)
    }

    pub fn observe(&mut self, event: &InputEvent, key: &str, bindings: &mut Bindings, backend: &dyn DeviceBackend) -> Observed {
        let Some(session) = self.active.get_mut(key) else { return Observed::NotUsed };
        // The same report can come both ways. Only the way of the session counts.
        if session.route != event.route {
            return Observed::Controls(session.source.clone(), Vec::new());
        }
        match session.read(event) {
            Ok(Some(controls)) => Observed::Controls(session.source.clone(), controls),
            Ok(None) => Observed::NotUsed,
            Err(problem) => Observed::Stopped(self.stop(key, "Input format error", bindings, backend), problem),
        }
    }

    /// The source that runs now at a path.
    pub fn source(&self, key: &str) -> Option<Source> {
        self.active.get(key).map(|session| session.source.clone())
    }

    /// The user wants the actions, or not any more.
    pub fn set_waiting(&mut self, is_waiting: bool) {
        self.active.values_mut().for_each(|session| session.is_waiting = is_waiting);
    }

    /// Reports of this input are only looked at, so its actions do not start.
    pub fn only_read(&mut self, key: &str) {
        if let Some(session) = self.active.get_mut(key) {
            session.is_waiting = false;
        }
    }

    /// Starts the actions of the inputs with no button down. The answer has the problems.
    pub fn arm(&mut self, bindings: &mut Bindings, has_action: &dyn Fn(&str) -> bool) -> Vec<String> {
        let mut problems = Vec::new();
        for (key, session) in self.active.iter_mut().filter(|(_, session)| session.is_waiting && session.is_ready() && session.held() == 0) {
            session.is_waiting = false;
            if bindings.record(key).is_some_and(|record| !record.bindings.is_empty()) {
                problems.extend(bindings.enable(&session.source, has_action).err());
            }
        }
        problems
    }

    /// The running inputs that are not in the list any more, or that are another device now.
    pub fn lost(&self, inventory: &Inventory, backend: &dyn DeviceBackend) -> Vec<String> {
        let is_kept = |key: &str, session: &Session| inventory.devices.get(key).is_some_and(|device| device.identity.id == session.device.identity.id && device.identity.group == session.device.identity.group) && (session.route == Route::Observed || backend.is_reading(&session.source.path));
        self.active.iter().filter(|(key, session)| !is_kept(key, session)).map(|(key, _)| key.clone()).collect()
    }
}

/// Shared by the tests of the device modules.
#[cfg(test)]
pub mod testing {
    use super::*;
    use crate::device_input::{path_key, Identity, Parsed, ParsedValue};
    use std::cell::{Cell, RefCell};
    use std::collections::BTreeSet;

    /// One byte of buttons after the report number, and a byte for an axis.
    pub struct FakeFormat {
        pub is_bindable: bool,
    }

    pub const FAKE_AXIS: &str = "HID.R01.P0001.L0000.U0037";

    impl ReportFormat for FakeFormat {
        fn signature(&self) -> &str {
            "hid-v1:3"
        }

        fn description(&self) -> &str {
            "fake-format"
        }

        fn report_bytes(&self) -> usize {
            3
        }

        fn is_bindable(&self) -> bool {
            self.is_bindable
        }

        fn has_controls(&self) -> bool {
            self.is_bindable
        }

        fn decode(&self, report: &[u8], length: usize) -> Result<Parsed, String> {
            if length != 3 {
                return Err("HID report size changed.".to_string());
            }
            let buttons = if report[1] & 1 != 0 { BTreeSet::from(["HID.R01.P000C.L0000.U00E9".to_string()]) } else { BTreeSet::new() };
            Ok(Parsed { groups: vec![("1".to_string(), buttons)], values: vec![ParsedValue { id: FAKE_AXIS.to_string(), value: report[2].into(), is_absolute: true }] })
        }
    }

    #[derive(Default)]
    pub struct FakeBackend {
        pub clock: Cell<u64>,
        pub reading: RefCell<BTreeSet<String>>,
        pub identities: RefCell<BTreeMap<String, Identity>>,
        pub has_no_controls: Cell<bool>,
        pub held_back: RefCell<BTreeSet<String>>,
        pub refuses_hold: Cell<bool>,
    }

    impl DeviceBackend for Rc<FakeBackend> {
        fn now(&self) -> u64 {
            (**self).now()
        }
        fn refresh(&self) {}
        fn identity(&self, path: &str) -> Result<Identity, String> {
            (**self).identity(path)
        }
        fn report_format(&self, path: &str) -> Result<Rc<dyn ReportFormat>, String> {
            (**self).report_format(path)
        }
        fn start_reading(&self, path: &str) -> Result<(), String> {
            (**self).start_reading(path)
        }
        fn stop_reading(&self, path: &str) {
            (**self).stop_reading(path);
        }
        fn is_reading(&self, path: &str) -> bool {
            (**self).is_reading(path)
        }
        fn watch_movement(&self, _is_on: bool) {}
        fn hold_back(&self, paths: &BTreeSet<String>) -> Result<(), String> {
            (**self).hold_back(paths)
        }
        fn key_label(&self, scan: u16, code: u16, side: u8) -> Option<String> {
            (**self).key_label(scan, code, side)
        }
    }

    impl DeviceBackend for FakeBackend {
        fn now(&self) -> u64 {
            self.clock.get()
        }

        fn refresh(&self) {}

        fn identity(&self, path: &str) -> Result<Identity, String> {
            Ok(self.identities.borrow().get(&path_key(path)).cloned().unwrap_or_else(|| Identity { id: format!("{path}-id"), group: "group".to_string(), is_known: true, is_physical: true }))
        }

        fn report_format(&self, _path: &str) -> Result<Rc<dyn ReportFormat>, String> {
            Ok(Rc::new(FakeFormat { is_bindable: !self.has_no_controls.get() }))
        }

        fn start_reading(&self, path: &str) -> Result<(), String> {
            self.reading.borrow_mut().insert(path_key(path));
            Ok(())
        }

        fn stop_reading(&self, path: &str) {
            self.reading.borrow_mut().remove(&path_key(path));
        }

        fn is_reading(&self, path: &str) -> bool {
            self.reading.borrow().contains(&path_key(path))
        }

        fn watch_movement(&self, _is_on: bool) {}

        fn hold_back(&self, paths: &BTreeSet<String>) -> Result<(), String> {
            if self.refuses_hold.get() && !paths.is_empty() {
                return Err("no hook".to_string());
            }
            *self.held_back.borrow_mut() = paths.clone();
            Ok(())
        }

        fn key_label(&self, _scan: u16, code: u16, _side: u8) -> Option<String> {
            (code == 0x41).then(|| "A".to_string())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::testing::*;
    use super::*;
    use crate::device_bindings::testing::MemoryStore;
    use crate::device_input::testing::{device, key_event, report_event};
    use crate::device_k20::testing::{k20, FakeK20, Folder};
    use crate::json::{object, Json};

    const VOLUME: &str = "HID.R01.P000C.L0000.U00E9.press";

    struct Scene {
        sessions: Sessions,
        bindings: Bindings,
        backend: FakeBackend,
        k20: K20Mode,
        _folder: Folder,
    }

    impl Scene {
        fn new(name: &str) -> Scene {
            let folder = Folder::new(&format!("sessions-{name}"));
            Scene { sessions: Sessions::default(), bindings: Bindings::new(Box::new(MemoryStore::default())), backend: FakeBackend::default(), k20: K20Mode::new(folder.0.join("recovery.ini"), Box::new(FakeK20::default())), _folder: folder }
        }

        fn start(&mut self, device: &Device) -> Result<(), String> {
            self.sessions.start(device, self.bindings.profile(&device.path), &self.backend, &mut self.k20)
        }

        fn observe(&mut self, event: &InputEvent) -> Observed {
            self.sessions.observe(event, &event.path.to_uppercase(), &mut self.bindings, &self.backend)
        }

        fn bind(&mut self, key: &str, trigger: &str) {
            let source = self.sessions.source(key).unwrap();
            self.bindings.save_binding(&source, trigger, Some(object([("name", "Test".into()), ("params", Vec::new().into())]))).unwrap();
        }
    }

    fn names(observed: Observed) -> Vec<String> {
        match observed {
            Observed::Controls(_, controls) | Observed::Stopped(controls, _) => controls.iter().map(Control::trigger).collect(),
            Observed::NotUsed => vec!["not used".to_string()],
        }
    }

    #[test]
    fn a_keyboard_and_a_direct_input_run_side_by_side() {
        let mut scene = Scene::new("side");
        scene.start(&device("KEYS", "one", DeviceKind::Keyboard)).unwrap();
        scene.start(&Device { is_observed: false, ..device("MEDIA", "one", DeviceKind::Hid) }).unwrap();
        assert!(scene.backend.is_reading("MEDIA") && !scene.backend.is_reading("KEYS"));
        assert_eq!(names(scene.observe(&key_event("KEYS", true, 0, 1))), ["Key.SC001E.VK41.E0.press"]);
        assert_eq!(names(scene.observe(&report_event("MEDIA", Route::Direct, &[1, 1, 0], 2)))[0], VOLUME);
        assert!(names(scene.observe(&report_event("MEDIA", Route::Observed, &[1, 0, 0], 2))).is_empty(), "the other way counts not");
        assert_eq!(names(scene.observe(&key_event("OTHER", true, 0, 1))), ["not used"]);
        let source = scene.sessions.source("MEDIA").unwrap();
        assert_eq!((source.profile.as_str(), source.layout.as_str()), ("hid", "1234:5678:HID:12:1:hid-v1:3"));
        assert_eq!(scene.sessions.source("KEYS").unwrap().layout, "1234:5678:Keyboard:1:6");
    }

    #[test]
    fn actions_start_only_after_the_held_button_is_up() {
        let mut scene = Scene::new("arm");
        scene.start(&device("MEDIA", "one", DeviceKind::Hid)).unwrap();
        scene.bind("MEDIA", VOLUME);
        scene.observe(&report_event("MEDIA", Route::Observed, &[1, 1, 0], 1));
        assert!(scene.sessions.arm(&mut scene.bindings, &|_| true).is_empty() && !scene.bindings.is_enabled());
        scene.observe(&report_event("MEDIA", Route::Observed, &[1, 0, 0], 2));
        scene.sessions.arm(&mut scene.bindings, &|_| true);
        assert!(scene.bindings.is_enabled());
        scene.bindings.disable("Editing");
        scene.sessions.arm(&mut scene.bindings, &|_| true);
        assert!(!scene.bindings.is_enabled(), "only a new Start lets them start again");
        scene.start(&device("MEDIA", "one", DeviceKind::Hid)).unwrap();
        assert_eq!(scene.sessions.arm(&mut scene.bindings, &|_| false), ["Action is not available: Test"]);
    }

    #[test]
    fn a_stop_releases_and_a_wrong_report_stops_only_its_input() {
        let mut scene = Scene::new("stop");
        scene.start(&device("KEYS", "one", DeviceKind::Keyboard)).unwrap();
        scene.start(&device("MEDIA", "two", DeviceKind::Hid)).unwrap();
        scene.observe(&report_event("MEDIA", Route::Observed, &[1, 1, 0], 1));
        let Observed::Stopped(controls, problem) = scene.observe(&report_event("MEDIA", Route::Observed, &[1, 1], 2)) else { panic!("it must stop") };
        assert!(controls.len() == 1 && controls[0].reset.is_some() && problem.contains("size"));
        assert!(scene.sessions.get("MEDIA").is_none() && scene.sessions.get("KEYS").is_some());
    }

    #[test]
    fn a_lost_or_changed_device_stops() {
        let mut scene = Scene::new("lost");
        let (keys, media) = (device("KEYS", "group", DeviceKind::Keyboard), Device { is_observed: false, ..device("MEDIA", "group", DeviceKind::Hid) });
        scene.start(&keys).unwrap();
        scene.start(&media).unwrap();
        let mut inventory = Inventory { devices: [(keys.key(), Device { identity: scene.backend.identity("KEYS").unwrap(), ..keys }), (media.key(), Device { identity: scene.backend.identity("MEDIA").unwrap(), ..media })].into(), ..Inventory::default() };
        assert!(scene.sessions.lost(&inventory, &scene.backend).is_empty());
        scene.backend.stop_reading("MEDIA");
        assert_eq!(scene.sessions.lost(&inventory, &scene.backend), ["MEDIA"]);
        inventory.devices.get_mut("KEYS").unwrap().identity.id = "other".to_string();
        assert_eq!(scene.sessions.lost(&inventory, &scene.backend), ["KEYS", "MEDIA"]);
    }

    #[test]
    fn fields_of_another_format_show_reports_but_no_controls() {
        let mut scene = Scene::new("mismatch");
        let media = device("MEDIA", "one", DeviceKind::Hid);
        scene.start(&media).unwrap();
        let source = scene.sessions.source("MEDIA").unwrap();
        let profile = |format: &str| Profile::read(&Json::parse(&format!(r#"{{"match":"{format}","axes":[],"fields":[{{"id":"Key","label":"Key","kind":"button","reportId":1,"offset":8,"bits":1,"signed":0,"pressed":1,"guardByte":-1,"guardValue":0}}]}}"#)).unwrap()).unwrap();
        for (format, wanted) in [("old-format", vec![]), ("fake-format", vec!["Custom.Key.press".to_string()])] {
            scene.sessions.stop("MEDIA", "test", &mut scene.bindings, &scene.backend);
            scene.bindings.save_profile(&source, profile(format)).unwrap();
            scene.start(&media).unwrap();
            assert_eq!(names(scene.observe(&report_event("MEDIA", Route::Observed, &[1, 1, 0], 1))), wanted);
            assert_eq!(scene.sessions.get("MEDIA").unwrap().last_report.as_deref(), Some([1, 1, 0].as_slice()));
        }
    }

    #[test]
    fn an_input_without_known_controls_waits_for_a_profile() {
        let mut scene = Scene::new("needs");
        scene.backend.has_no_controls.set(true);
        scene.start(&device("MEDIA", "one", DeviceKind::Hid)).unwrap();
        assert!(!scene.sessions.get("MEDIA").unwrap().is_ready());
    }

    #[test]
    fn a_k20_starts_only_after_the_user_switched_its_mode() {
        let mut scene = Scene::new("k20");
        assert!(scene.start(&k20()).unwrap_err().contains("raw mode"));
        scene.k20.request(&k20(), &scene.backend).unwrap();
        scene.start(&k20()).unwrap();
        let source = scene.sessions.source("K20-PATH").unwrap();
        assert_eq!((source.profile.as_str(), source.layout.as_str()), ("k20", "HUION_T21h_230511"));
        assert_eq!(names(scene.observe(&report_event("K20-PATH", Route::Direct, &[8, 0xE0, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0], 1))), ["K20.Button01.press"]);
        assert_eq!(scene.observe(&report_event("K20-PATH", Route::Direct, &[9; 12], 1)), Observed::NotUsed);
    }
}
