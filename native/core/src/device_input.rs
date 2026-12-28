//! The model of Device Input: devices, their events, the named controls (a button, a wheel step, a value), and what a backend of an operating system must do.
//! It follows `includes/DeviceInputProfile.ahk` and `includes/K20InputProfile.ahk`. No operating system calls and no actions here.
//! The names of the controls are in the saved assignments of the user, so they never change.

use crate::keys::Key;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

/// A report has at most this many bytes here. The full length is kept beside them.
pub const REPORT_LIMIT: usize = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeviceKind {
    Keyboard,
    Mouse,
    Hid,
}

impl DeviceKind {
    /// The name in the layout text of a saved assignment.
    pub fn name(self) -> &'static str {
        match self {
            DeviceKind::Keyboard => "Keyboard",
            DeviceKind::Mouse => "Mouse",
            DeviceKind::Hid => "HID",
        }
    }
}

/// Which device it is, also after a restart.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Identity {
    /// The number that the operating system gives this input of the device.
    pub id: String,
    /// The same for all inputs of one physical device.
    pub group: String,
    /// The operating system told the group. Without it each input is a group of its own.
    pub is_known: bool,
    /// The input belongs to a real device, not to a program.
    pub is_physical: bool,
}

/// One input of a device. A keyboard with media keys has two or more.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Device {
    pub path: String,
    pub name: String,
    pub kind: DeviceKind,
    /// Vendor and product as `256C:0069`, or `unknown`.
    pub ids: String,
    pub usage_page: u16,
    pub usage: u16,
    /// The length of its input reports. 0: it has no reports that can be read directly.
    pub report_bytes: usize,
    /// Its events come without a separate reader.
    pub is_observed: bool,
    pub identity: Identity,
}

/// Paths are compared without upper and lower case, as in the saved file.
pub fn path_key(path: &str) -> String {
    path.to_uppercase()
}

impl Device {
    pub fn key(&self) -> String {
        path_key(&self.path)
    }

    /// The vendor input of a Huion Keydial K20. Its firmware is checked before it is used.
    pub fn is_k20(&self) -> bool {
        self.ids == "256C:0069" && self.usage_page == 0xFF00 && self.usage == 1 && self.report_bytes == 12
    }

    pub fn is_mouse(&self) -> bool {
        self.kind == DeviceKind::Mouse || self.kind == DeviceKind::Hid && self.usage_page == 1 && matches!(self.usage, 1 | 2)
    }

    /// Its key combinations or media keys can be only for Haribol (`device_own_keys`).
    pub fn can_have_own_keys(&self) -> bool {
        self.is_observed && (self.kind == DeviceKind::Keyboard || (self.usage_page, self.usage) == (12, 1))
    }

    /// What this input is, for the user.
    pub fn role(&self) -> &'static str {
        match self.usage_page {
            _ if self.is_k20() => "K20 buttons",
            _ if self.is_mouse() => "Mouse",
            _ if self.kind == DeviceKind::Keyboard => "Keyboard",
            12 => "Media buttons",
            0xFF00.. => "Custom HID",
            _ => "HID buttons / controls",
        }
    }
}

/// The devices of one moment, by `path_key`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Inventory {
    pub devices: BTreeMap<String, Device>,
    /// The desktop is used from another computer, so the keyboards here prove nothing.
    pub is_remote: bool,
    /// Lines about the list for the report of the diagnostics.
    pub facts: Vec<String>,
}

/// How an event came. One input uses one way at a time, so no event counts two times.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Route {
    /// The operating system gives the events to all programs.
    Observed,
    /// A separate reader of this input.
    Direct,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Input {
    /// `scan` is the number of the key on the device and `code` its meaning. A system with only one number gives it as `scan`, with `code` 0. `side` has two bits for a second key with the same number.
    Key { scan: u16, code: u16, side: u8, is_pressed: bool, key: Option<Key> },
    /// Bit 0 is the first button. The wheel values have a sign.
    Mouse { pressed: u8, released: u8, wheel: i32, horizontal: i32, moved: (i32, i32) },
    /// The first byte is the number of the report, also when the device sends none (then 0). `data` is a copy of at most `REPORT_LIMIT` bytes, `length` is the full length.
    Report { data: Vec<u8>, length: usize },
    /// A key combination that the programs do not get (`device_own_keys`), by the name of its control.
    Chord { id: String, is_pressed: bool },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InputEvent {
    pub path: String,
    /// Milliseconds of `DeviceBackend::now`.
    pub tick: u64,
    pub route: Route,
    pub input: Input,
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02X}")).collect::<Vec<_>>().join(" ")
}

impl InputEvent {
    pub fn is_movement(&self) -> bool {
        matches!(self.input, Input::Mouse { pressed: 0, released: 0, wheel: 0, horizontal: 0, .. })
    }

    /// Only a press, a wheel step or a report tells which device the user touched.
    pub fn can_identify(&self) -> bool {
        match &self.input {
            Input::Key { is_pressed, .. } | Input::Chord { is_pressed, .. } => *is_pressed,
            Input::Mouse { pressed, wheel, horizontal, .. } => *pressed != 0 || *wheel != 0 || *horizontal != 0,
            Input::Report { .. } => true,
        }
    }

    pub fn kind_name(&self) -> &'static str {
        match (&self.input, self.route) {
            (Input::Key { .. } | Input::Chord { .. }, _) => "Keyboard",
            (Input::Mouse { .. }, _) => "Mouse",
            (_, Route::Observed) => "HID",
            (_, Route::Direct) => "Direct HID",
        }
    }

    /// The event as text for the diagnostics.
    pub fn details(&self) -> String {
        match &self.input {
            Input::Key { scan, code, side, is_pressed, .. } => format!("{} scan={scan:04X} vk={code:02X} side={side}", if *is_pressed { "down" } else { "up" }),
            Input::Mouse { pressed, released, wheel, horizontal, moved } => format!("pressed={pressed:02X} released={released:02X} wheel={wheel} horizontal={horizontal} x={} y={}", moved.0, moved.1),
            Input::Report { data, length } => format!("bytes={length} {}{}", hex(data), if *length > data.len() { " [clipped]" } else { "" }),
            Input::Chord { id, is_pressed } => format!("{} {id}, only for Haribol", if *is_pressed { "down" } else { "up" }),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Press,
    Release,
    /// One step of a wheel. It has no release.
    Step,
    /// The place of an axis. It never runs an action.
    Value,
}

impl State {
    pub fn name(self) -> &'static str {
        match self {
            State::Press => "press",
            State::Release => "release",
            State::Step => "step",
            State::Value => "value",
        }
    }
}

/// One change of a named control.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Control {
    pub path: String,
    pub tick: u64,
    pub id: String,
    pub state: State,
    pub value: i64,
    /// Why Haribol itself released the control. Such a release never runs an action.
    pub reset: Option<String>,
}

impl Control {
    pub fn new(path: &str, tick: u64, id: impl Into<String>, state: State, value: i64) -> Control {
        Control { path: path.to_string(), tick, id: id.into(), state, value, reset: None }
    }

    pub fn reset(path: &str, tick: u64, id: &str, reason: &str) -> Control {
        Control { reset: Some(reason.to_string()), ..Control::new(path, tick, id, State::Release, 0) }
    }

    /// The name of the assignment of this change.
    pub fn trigger(&self) -> String {
        format!("{}.{}", self.id, self.state.name())
    }
}

/// The controls of one report. Buttons are in groups: a report releases only the buttons of its own group.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Parsed {
    pub groups: Vec<(String, BTreeSet<String>)>,
    pub values: Vec<ParsedValue>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ParsedValue {
    pub id: String,
    pub value: i64,
    pub is_absolute: bool,
}

/// How the reports of one input are built. It comes from the description that the device itself gives.
pub trait ReportFormat {
    /// The controls that Haribol knows, as a text. It is a part of the saved layout.
    fn signature(&self) -> &str;
    /// All parts of the format with the version of the device. A profile of the user belongs to one description.
    fn description(&self) -> &str;
    fn report_bytes(&self) -> usize;
    /// It has buttons or wheels that need no profile of the user.
    fn is_bindable(&self) -> bool;
    /// It has any known button or value.
    fn has_controls(&self) -> bool;
    fn decode(&self, report: &[u8], length: usize) -> Result<Parsed, String>;
}

/// What a backend tells. It comes from any thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum BackendEvent {
    /// The new list, only when something changed.
    Devices(Inventory),
    Input(InputEvent),
    /// A problem of one input stops this input. Without a path it is only a line for the diagnostics.
    Problem { path: Option<String>, text: String },
}

/// The devices of one operating system. The sender of the `BackendEvent`s is given to the backend when it is made.
/// A backend never changes a device, its driver or its input on its own. The notes "Device input backends" in `native/AGENTS.md` say what each system needs.
pub trait DeviceBackend {
    /// Milliseconds of the clock that the events use.
    fn now(&self) -> u64;
    /// Reads the list again soon.
    fn refresh(&self);
    /// Reads the identity now, not from the list.
    fn identity(&self, path: &str) -> Result<Identity, String>;
    fn report_format(&self, path: &str) -> Result<Rc<dyn ReportFormat>, String>;
    /// Starts a separate reader, for an input that is not observed. A second start changes nothing.
    fn start_reading(&self, path: &str) -> Result<(), String>;
    fn stop_reading(&self, path: &str);
    fn is_reading(&self, path: &str) -> bool;
    /// Movement of the pointer comes only while this is on, because it is a lot.
    fn watch_movement(&self, is_on: bool);
    /// The name of a key, as the user knows it.
    fn key_label(&self, scan: u16, code: u16, side: u8) -> Option<String>;
    /// The programs do not get the key combinations and the media keys of these inputs any more, by the rules of `device_own_keys`. The list replaces the one before; an empty one ends it.
    fn hold_back(&self, paths: &BTreeSet<String>) -> Result<(), String> {
        if paths.is_empty() { Ok(()) } else { Err("This system cannot keep the key combinations of one device for Haribol.".to_string()) }
    }
    /// True when `take` works for this input.
    fn can_take(&self, _path: &str) -> bool {
        false
    }
    /// Takes the input for Haribol alone: other programs do not see the controls in `held` any more, and the backend sends all other events again by itself. The input comes back when the program ends in any way.
    fn take(&self, _path: &str, _held: &BTreeSet<String>) -> Result<(), String> {
        Err("This system cannot block the keys of one device without a driver.".to_string())
    }
    fn give_back(&self, _path: &str) {}
}

/// The control of a modifier key alone, by its Windows code.
pub fn is_modifier_control(id: &str) -> bool {
    id.starts_with("Key.") && id.split('.').nth(2).is_some_and(|code| matches!(code, "VK10" | "VK11" | "VK12" | "VK5B" | "VK5C" | "VKA0" | "VKA1" | "VKA2" | "VKA3" | "VKA4" | "VKA5"))
}

/// Turns the events of one input into named controls. A key that repeats gives one press.
#[derive(Debug, Default)]
pub struct ControlReader {
    path: String,
    held: BTreeSet<String>,
    values: BTreeMap<String, i64>,
    groups: BTreeMap<String, BTreeSet<String>>,
}

impl ControlReader {
    pub fn new(path: &str) -> ControlReader {
        ControlReader { path: path.to_string(), ..ControlReader::default() }
    }

    pub fn held(&self) -> usize {
        self.held.len()
    }

    pub fn read(&mut self, event: &InputEvent, parsed: Option<Parsed>) -> Vec<Control> {
        let (mut controls, tick) = (Vec::new(), event.tick);
        match &event.input {
            // 255 is no key: a keyboard sends it when too many keys are down.
            Input::Key { scan: 255, .. } | Input::Key { code: 255, .. } => {}
            Input::Key { scan, code, side, is_pressed, .. } => self.button(&mut controls, &format!("Key.SC{scan:04X}.VK{code:02X}.E{}", side & 3), *is_pressed, tick),
            Input::Chord { id, is_pressed } => {
                // The programs got the release of the modifier keys now, and no event tells of the real one later.
                for modifier in self.held.iter().filter(|held| *is_pressed && is_modifier_control(held)).cloned().collect::<Vec<_>>() {
                    self.button(&mut controls, &modifier, false, tick);
                }
                self.button(&mut controls, id, *is_pressed, tick);
            }
            Input::Mouse { pressed, released, wheel, horizontal, .. } => {
                for number in 0..5 {
                    for (bits, is_pressed) in [(pressed, true), (released, false)] {
                        if bits & (1 << number) != 0 {
                            self.button(&mut controls, &format!("Mouse.Button{}", number + 1), is_pressed, tick);
                        }
                    }
                }
                for (name, value) in [("HorizontalWheel", *horizontal), ("Wheel", *wheel)] {
                    if value != 0 {
                        controls.push(Control::new(&self.path, tick, format!("Mouse.{name}{}", direction(value.into())), State::Step, value.into()));
                    }
                }
            }
            Input::Report { .. } => {
                let parsed = parsed.unwrap_or_default();
                for (group, buttons) in parsed.groups {
                    for id in self.groups.get(&group).cloned().unwrap_or_default().difference(&buttons) {
                        self.button(&mut controls, id, false, tick);
                    }
                    for id in &buttons {
                        self.button(&mut controls, id, true, tick);
                    }
                    self.groups.insert(group, buttons);
                }
                for ParsedValue { id, value, is_absolute } in parsed.values {
                    if is_absolute {
                        if self.values.insert(id.clone(), value) != Some(value) {
                            controls.push(Control::new(&self.path, tick, id, State::Value, value));
                        }
                    } else if value != 0 {
                        controls.push(Control::new(&self.path, tick, format!("{id}.{}", direction(value)), State::Step, value));
                    }
                }
            }
        }
        controls
    }

    pub fn reset(&mut self, tick: u64, reason: &str) -> Vec<Control> {
        self.values.clear();
        self.groups.clear();
        std::mem::take(&mut self.held).iter().map(|id| Control::reset(&self.path, tick, id, reason)).collect()
    }

    fn button(&mut self, controls: &mut Vec<Control>, id: &str, is_pressed: bool, tick: u64) {
        let is_changed = if is_pressed { self.held.insert(id.to_string()) } else { self.held.remove(id) };
        if is_changed {
            controls.push(Control::new(&self.path, tick, id, if is_pressed { State::Press } else { State::Release }, is_pressed.into()));
        }
    }
}

fn direction(value: i64) -> &'static str {
    if value > 0 { "Positive" } else { "Negative" }
}

const K20_BUTTONS: u32 = 19;

/// The reports of a Huion Keydial K20 in its raw mode. The button numbers follow the bits, not the places of the keys.
#[derive(Debug, Default)]
pub struct K20Reader {
    path: String,
    buttons: u32,
}

impl K20Reader {
    pub fn new(path: &str) -> K20Reader {
        K20Reader { path: path.to_string(), buttons: 0 }
    }

    pub fn held(&self) -> usize {
        self.buttons.count_ones() as usize
    }

    /// None: not a known report.
    pub fn read(&mut self, report: &[u8], tick: u64) -> Option<Vec<Control>> {
        if report.len() != 12 || report[0] != 8 || report[2] != 1 || report[3] != 1 {
            return None;
        }
        match (report[1], report[5]) {
            (0xE0, _) => {
                let buttons = u32::from_le_bytes([report[4], report[5], report[6], 0]);
                (buttons >> K20_BUTTONS == 0).then(|| self.update(buttons, tick))
            }
            (0xF1, 0) => Some(Vec::new()),
            (0xF1, 1) => Some(vec![Control::new(&self.path, tick, "K20.WheelPositive", State::Step, 1)]),
            (0xF1, 2) => Some(vec![Control::new(&self.path, tick, "K20.WheelNegative", State::Step, -1)]),
            _ => None,
        }
    }

    pub fn reset(&mut self, tick: u64, reason: &str) -> Vec<Control> {
        self.update(0, tick).into_iter().map(|control| Control { reset: Some(reason.to_string()), ..control }).collect()
    }

    /// The old buttons are released before the new ones are pressed.
    fn update(&mut self, buttons: u32, tick: u64) -> Vec<Control> {
        let (released, pressed) = (self.buttons & !buttons, buttons & !self.buttons);
        self.buttons = buttons;
        let changes = |bits: u32, state: State| (0..K20_BUTTONS).filter(move |place| bits & (1 << place) != 0).map(move |place| (place + 1, state));
        changes(released, State::Release).chain(changes(pressed, State::Press)).map(|(number, state)| Control::new(&self.path, tick, format!("K20.Button{number:02}"), state, (state == State::Press).into())).collect()
    }
}

/// Shared by the tests of the device modules.
#[cfg(test)]
pub mod testing {
    use super::*;

    pub fn key_event(path: &str, is_pressed: bool, side: u8, tick: u64) -> InputEvent {
        InputEvent { path: path.to_string(), tick, route: Route::Observed, input: Input::Key { scan: 0x1E, code: 0x41, side, is_pressed, key: Key::from_name("A") } }
    }

    pub fn report_event(path: &str, route: Route, data: &[u8], tick: u64) -> InputEvent {
        InputEvent { path: path.to_string(), tick, route, input: Input::Report { data: data.to_vec(), length: data.len() } }
    }

    pub fn device(path: &str, group: &str, kind: DeviceKind) -> Device {
        let (usage_page, usage) = match kind {
            DeviceKind::Keyboard => (1, 6),
            DeviceKind::Mouse => (1, 2),
            DeviceKind::Hid => (12, 1),
        };
        Device { path: path.to_string(), name: format!("Device {group}"), kind, ids: "1234:5678".to_string(), usage_page, usage, report_bytes: 4, is_observed: true, identity: Identity { id: format!("{path}-id"), group: group.to_string(), is_known: true, is_physical: true } }
    }
}

#[cfg(test)]
mod tests {
    use super::testing::*;
    use super::*;

    fn mouse(pressed: u8, wheel: i32, moved: (i32, i32)) -> InputEvent {
        InputEvent { path: "mouse".to_string(), tick: 100, route: Route::Observed, input: Input::Mouse { pressed, released: 0, wheel, horizontal: 0, moved } }
    }

    fn buttons(group: &str, ids: &[&str]) -> Option<Parsed> {
        Some(Parsed { groups: vec![(group.to_string(), ids.iter().map(|id| id.to_string()).collect())], values: Vec::new() })
    }

    #[test]
    fn a_key_that_repeats_is_one_press_and_each_device_has_its_own_state() {
        let (mut first, mut second) = (ControlReader::new("first"), ControlReader::new("second"));
        let pressed = first.read(&key_event("first", true, 0, 100), None);
        assert_eq!(pressed, [Control::new("first", 100, "Key.SC001E.VK41.E0", State::Press, 1)]);
        assert!(first.read(&key_event("first", true, 0, 101), None).is_empty());
        assert_eq!(second.read(&key_event("second", true, 0, 102), None).len(), 1);
        assert_eq!(first.read(&key_event("first", false, 0, 103), None)[0].state, State::Release);
        assert_eq!((first.held(), second.held()), (0, 1));
        assert!(first.read(&key_event("first", false, 0, 104), None).is_empty(), "a release without a press is nothing");
    }

    #[test]
    fn a_combination_ends_the_press_of_its_modifier_key() {
        let mut reader = ControlReader::new("keys");
        let event = |input| InputEvent { path: "keys".to_string(), tick: 1, route: Route::Observed, input };
        let chord = |is_pressed| event(Input::Chord { id: "Custom.Chord_Win_D".to_string(), is_pressed });
        reader.read(&event(Input::Key { scan: 0x5B, code: 0x5B, side: 1, is_pressed: true, key: Key::from_name("LWin") }), None);
        let names = |controls: Vec<Control>| controls.iter().map(Control::trigger).collect::<Vec<_>>();
        assert_eq!(names(reader.read(&chord(true), None)), ["Key.SC005B.VK5B.E1.release", "Custom.Chord_Win_D.press"]);
        assert_eq!((names(reader.read(&chord(false), None)), reader.held()), (vec!["Custom.Chord_Win_D.release".to_string()], 0));
    }

    #[test]
    fn the_side_of_a_key_is_in_its_name_and_code_255_is_no_key() {
        let mut reader = ControlReader::new("keyboard");
        assert_eq!(reader.read(&key_event("keyboard", true, 1, 1), None)[0].id, "Key.SC001E.VK41.E1");
        let mut wrong = key_event("keyboard", true, 0, 2);
        wrong.input = Input::Key { scan: 0x1E, code: 255, side: 0, is_pressed: true, key: None };
        assert!(reader.read(&wrong, None).is_empty());
    }

    #[test]
    fn mouse_buttons_the_wheel_and_movement_stay_apart() {
        let mut reader = ControlReader::new("mouse");
        assert_eq!(reader.read(&mouse(1, 0, (0, 0)), None)[0].id, "Mouse.Button1");
        assert!(reader.read(&mouse(0, 0, (-20, 35)), None).is_empty());
        assert_eq!(reader.read(&mouse(0, -120, (0, 0)), None), [Control::new("mouse", 100, "Mouse.WheelNegative", State::Step, -120)]);
        assert_eq!(reader.held(), 1);
        assert!(mouse(0, 0, (-20, 35)).is_movement() && !mouse(0, 0, (-20, 35)).can_identify());
        assert!(mouse(0, 0, (-20, 35)).details().contains("x=-20 y=35"));
    }

    #[test]
    fn a_report_releases_only_the_buttons_of_its_group() {
        let (mut reader, event) = (ControlReader::new("hid"), report_event("hid", Route::Observed, &[1], 100));
        reader.read(&event, buttons("one", &["first"]));
        reader.read(&event, buttons("two", &["second"]));
        let released = reader.read(&event, buttons("one", &[]));
        assert_eq!((released.len(), released[0].id.as_str(), released[0].state), (1, "first", State::Release));
        assert_eq!(reader.held(), 1);
    }

    #[test]
    fn a_reset_marks_its_releases_and_forgets_all() {
        let mut reader = ControlReader::new("input");
        reader.read(&key_event("input", true, 0, 100), None);
        let axis = || Some(Parsed { groups: Vec::new(), values: vec![ParsedValue { id: "axis".to_string(), value: 7, is_absolute: true }] });
        let event = report_event("input", Route::Observed, &[1], 101);
        assert_eq!(reader.read(&event, axis()).len(), 1);
        assert!(reader.read(&event, axis()).is_empty(), "the same value is no change");
        let reset = reader.reset(102, "Stopped");
        assert_eq!((reset.len(), reset[0].reset.as_deref(), reader.held()), (1, Some("Stopped"), 0));
        assert!(reader.reset(103, "Again").is_empty());
        assert_eq!(reader.read(&event, axis()).len(), 1, "the first value after a reset is new");
    }

    #[test]
    fn the_k20_releases_before_it_presses_and_keeps_buttons_during_the_wheel() {
        let mut reader = K20Reader::new("k20");
        let report = |kind: u8, first: u8, second: u8, third: u8| [8, kind, 1, 1, first, second, third, 0, 0, 0, 0, 0];
        assert_eq!(reader.read(&report(0xE0, 1, 0, 4), 1).unwrap().iter().map(Control::trigger).collect::<Vec<_>>(), ["K20.Button01.press", "K20.Button19.press"]);
        assert_eq!(reader.read(&report(0xF1, 0, 2, 0), 2).unwrap()[0].trigger(), "K20.WheelNegative.step");
        assert_eq!(reader.read(&report(0xE0, 2, 0, 4), 3).unwrap().iter().map(Control::trigger).collect::<Vec<_>>(), ["K20.Button01.release", "K20.Button02.press"]);
        assert_eq!(reader.read(&report(0xE0, 0, 0, 8), 4), None, "an unknown button");
        assert_eq!(reader.read(&report(0xF1, 0, 3, 0), 4), None);
        assert_eq!(reader.read(&[8, 0xE0, 1, 1], 4), None);
        assert_eq!(reader.held(), 2);
        assert!(reader.reset(5, "Stop").iter().all(|control| control.reset.is_some() && control.state == State::Release));
        assert_eq!(reader.held(), 0);
    }

    #[test]
    fn a_long_report_says_that_it_is_cut() {
        let event = InputEvent { path: String::new(), tick: 0, route: Route::Direct, input: Input::Report { data: vec![7, 0x55], length: 300 } };
        assert_eq!((event.details().as_str(), event.kind_name()), ("bytes=300 07 55 [clipped]", "Direct HID"));
    }

    #[test]
    fn only_the_exact_vendor_input_is_a_k20() {
        let mut found = Device { ids: "256C:0069".to_string(), usage_page: 0xFF00, usage: 1, report_bytes: 12, ..device("k20", "k20", DeviceKind::Hid) };
        assert!(found.is_k20());
        found.report_bytes = 11;
        assert!(!found.is_k20());
        (found.report_bytes, found.usage_page) = (12, 1);
        assert!(!found.is_k20());
    }
}
