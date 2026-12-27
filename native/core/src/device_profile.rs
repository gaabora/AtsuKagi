//! The profile of the user for one input: which bits of a report are a button or a value, and how the place of an axis becomes steps or presses. It follows `includes/HidUserProfile.ahk`.
//! A profile is read and checked in one step, so a `Profile` is always correct. No operating system calls.

use crate::device_input::{Control, Parsed, ParsedValue, State};
use crate::json::{object, Json};
use std::collections::{BTreeMap, BTreeSet};

const MOST_FIELDS: usize = 128;
const MOST_AXES: usize = 64;
/// A jump over more steps than this is a wrong step size, not a turn of the hand.
const MOST_STEPS: f64 = 64.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FieldKind {
    Button,
    Relative,
    Absolute,
}

const KINDS: [(&str, FieldKind); 3] = [("button", FieldKind::Button), ("relative", FieldKind::Relative), ("absolute", FieldKind::Absolute)];

/// Some bits of a report. The first bit of the report number is bit 0.
#[derive(Clone, Debug, PartialEq)]
pub struct Field {
    pub id: String,
    pub label: String,
    pub kind: FieldKind,
    pub report_id: u8,
    pub offset: usize,
    pub bits: usize,
    pub is_signed: bool,
    /// The value of a button that is down.
    pub pressed: i64,
    /// The report has this field only when the byte at this place has this value.
    pub guard: Option<(usize, u8)>,
    guard_value: u8,
    /// Two values that mean +1 and -1.
    pub codes: Option<(i64, i64)>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AxisMode {
    Steps,
    Threshold,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Axis {
    pub id: String,
    pub label: String,
    pub source: String,
    pub mode: AxisMode,
    pub step: f64,
    pub center: f64,
    pub dead_zone: f64,
    pub hysteresis: f64,
    pub wrap: f64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Profile {
    pub fields: Vec<Field>,
    pub axes: Vec<Axis>,
    /// The `ReportFormat::description` that the fields belong to.
    pub format: String,
}

/// A letter and then letters, digits or `_`.
pub fn is_control_name(text: &str) -> bool {
    text.starts_with(|letter: char| letter.is_ascii_alphabetic()) && text.chars().all(|letter| letter.is_ascii_alphanumeric() || letter == '_')
}

/// The numbers of `HID.R01.P0001.L0000.U0037` (report, page, link, usage), and the text after them.
pub fn hid_parts(id: &str) -> Option<([u32; 4], &str)> {
    let mut rest = id.strip_prefix("HID")?;
    let mut numbers = [0; 4];
    for (number, (mark, digits)) in numbers.iter_mut().zip([(".R", 2), (".P", 4), (".L", 4), (".U", 4)]) {
        let (text, after) = rest.strip_prefix(mark)?.split_at_checked(digits)?;
        *number = upper_hex(text)?;
        rest = after;
    }
    Some((numbers, rest))
}

pub fn upper_hex(text: &str) -> Option<u32> {
    text.chars().all(|letter| matches!(letter, '0'..='9' | 'A'..='F')).then(|| u32::from_str_radix(text, 16).ok())?
}

fn number(rule: &Json, name: &str) -> Option<f64> {
    match rule.get(name)? {
        Json::Text(text) => text.trim().parse().ok().filter(|value: &f64| value.is_finite()),
        value => value.number(),
    }
}

fn whole(rule: &Json, name: &str) -> Option<i64> {
    number(rule, name).filter(|value| value.fract() == 0.0 && value.abs() < 1e15).map(|value| value as i64)
}

fn between(rule: &Json, name: &str, least: i64, most: i64) -> Result<i64, String> {
    whole(rule, name).filter(|value| (least..=most).contains(value)).ok_or_else(|| format!("{name} must be between {least} and {most}"))
}

fn has_text(rule: &Json, name: &str) -> bool {
    rule.get(name).is_some_and(|value| !matches!(value, Json::Null) && value.text() != Some(""))
}

/// The id and the label of a rule. An id is used one time.
fn names(rule: &Json, used: &mut BTreeSet<String>) -> Result<(String, String), String> {
    let (id, label) = (rule.text_of("id"), rule.text_of("label"));
    if !is_control_name(id) || id.len() > 48 || label.trim().is_empty() {
        return Err("Give the control a name".to_string());
    }
    // The AutoHotkey version compares names of a Map with their case.
    if !used.insert(id.to_string()) {
        return Err(format!("Duplicate control ID: {id}"));
    }
    Ok((id.to_string(), label.to_string()))
}

impl Field {
    fn read(rule: &Json, used: &mut BTreeSet<String>) -> Result<Field, String> {
        let (id, label) = names(rule, used)?;
        let kind = KINDS.iter().find(|(name, _)| *name == rule.text_of("kind")).ok_or("Choose a field type")?.1;
        let report_id = between(rule, "reportId", 0, 255)? as u8;
        let offset = between(rule, "offset", 8, 2047)? as usize;
        let bits = between(rule, "bits", 1, 32)? as usize;
        let guard_byte = between(rule, "guardByte", -1, 255)?;
        let guard_value = between(rule, "guardValue", 0, 255)? as u8;
        if offset + bits > 2048 {
            return Err("The field goes past the report limit".to_string());
        }
        let is_signed = match whole(rule, "signed") {
            Some(0) => false,
            Some(1) => true,
            _ => return Err("Signed must be 0 or 1".to_string()),
        };
        let pressed = whole(rule, "pressed").ok_or("Invalid field value: pressed")?;
        let range = if is_signed { -(1i64 << (bits - 1))..=(1i64 << (bits - 1)) - 1 } else { 0..=(1i64 << bits) - 1 };
        if kind == FieldKind::Button && !range.contains(&pressed) {
            return Err("Pressed value does not fit in the field".to_string());
        }
        let codes = if has_text(rule, "positiveCode") || has_text(rule, "negativeCode") {
            let code = |name: &str| whole(rule, name).filter(|code| range.contains(code)).ok_or("Both direction codes must fit in the field");
            let codes = (code("positiveCode")?, code("negativeCode")?);
            if codes.0 == codes.1 {
                return Err("Direction codes must be different".to_string());
            }
            Some(codes)
        } else {
            None
        };
        Ok(Field { id, label, kind, report_id, offset, bits, is_signed, pressed, guard: usize::try_from(guard_byte).ok().map(|place| (place, guard_value)), guard_value, codes })
    }

    fn json(&self) -> Json {
        let code = |code: Option<i64>| code.map_or_else(|| "".into(), |code| Json::Number(code as f64));
        object([
            ("id", self.id.as_str().into()),
            ("label", self.label.as_str().into()),
            ("kind", KINDS.iter().find(|(_, kind)| *kind == self.kind).map_or("", |(name, _)| name).into()),
            ("reportId", self.report_id.into()),
            ("offset", Json::Number(self.offset as f64)),
            ("bits", Json::Number(self.bits as f64)),
            ("signed", i32::from(self.is_signed).into()),
            ("pressed", Json::Number(self.pressed as f64)),
            ("guardByte", Json::Number(self.guard.map_or(-1.0, |(place, _)| place as f64))),
            ("guardValue", self.guard_value.into()),
            ("positiveCode", code(self.codes.map(|codes| codes.0))),
            ("negativeCode", code(self.codes.map(|codes| codes.1))),
        ])
    }

    fn value(&self, report: &[u8]) -> i64 {
        let value = (0..self.bits).fold(0i64, |value, bit| value | i64::from(report[(self.offset + bit) / 8] >> ((self.offset + bit) % 8) & 1) << bit);
        if self.is_signed && value & (1 << (self.bits - 1)) != 0 { value - (1 << self.bits) } else { value }
    }

    /// True when the field is inside reports of this length.
    pub fn fits(&self, report_bytes: usize) -> bool {
        self.offset + self.bits <= report_bytes * 8 && self.guard.is_none_or(|(place, _)| place < report_bytes)
    }
}

impl Axis {
    fn read(rule: &Json, used: &mut BTreeSet<String>, fields: &[Field]) -> Result<Axis, String> {
        let (id, label) = names(rule, used)?;
        let source = rule.text_of("source").to_string();
        match source.strip_prefix("Custom.") {
            Some(name) if is_control_name(name) => {
                if !fields.iter().any(|field| field.id == name && field.kind == FieldKind::Absolute) {
                    return Err("The axis source must be an existing absolute field".to_string());
                }
            }
            _ if hid_parts(&source).is_some_and(|(_, rest)| rest.is_empty()) => {}
            _ => return Err("Choose a named axis from live input".to_string()),
        }
        let mode = match rule.text_of("mode") {
            "steps" => AxisMode::Steps,
            "threshold" => AxisMode::Threshold,
            _ => return Err("Choose an axis rule".to_string()),
        };
        let value = |name: &str| number(rule, name).filter(|value| value.abs() <= 1e12).ok_or_else(|| format!("Invalid axis value: {name}"));
        let axis = Axis { id, label, source, mode, step: value("step")?, center: value("center")?, dead_zone: value("deadZone")?, hysteresis: value("hysteresis")?, wrap: value("wrap")? };
        if axis.step <= 0.0 || axis.dead_zone < 0.0 || axis.hysteresis < 0.0 || axis.hysteresis > axis.dead_zone || axis.wrap < 0.0 {
            return Err("Check axis step, dead zone, hysteresis, and wrap values".to_string());
        }
        Ok(axis)
    }

    fn json(&self) -> Json {
        object([
            ("id", self.id.as_str().into()),
            ("label", self.label.as_str().into()),
            ("source", self.source.as_str().into()),
            ("mode", if self.mode == AxisMode::Steps { "steps" } else { "threshold" }.into()),
            ("step", self.step.into()),
            ("center", self.center.into()),
            ("deadZone", self.dead_zone.into()),
            ("hysteresis", self.hysteresis.into()),
            ("wrap", self.wrap.into()),
        ])
    }
}

impl Profile {
    /// Reads and checks a profile of the file or of the page. The error is a sentence for the user.
    pub fn read(profile: &Json) -> Result<Profile, String> {
        let list = |name: &str| profile.get(name).and_then(Json::list).ok_or("Invalid HID profile");
        let (fields, axes) = (list("fields")?, list("axes")?);
        if fields.len() > MOST_FIELDS || axes.len() > MOST_AXES {
            return Err(format!("A profile supports at most {MOST_FIELDS} fields and {MOST_AXES} axis rules"));
        }
        let mut used = BTreeSet::new();
        let fields = fields.iter().map(|rule| Field::read(rule, &mut used)).collect::<Result<Vec<_>, _>>()?;
        let axes = axes.iter().map(|rule| Axis::read(rule, &mut used, &fields)).collect::<Result<Vec<_>, _>>()?;
        Ok(Profile { fields, axes, format: profile.text_of("match").to_string() })
    }

    pub fn json(&self) -> Json {
        let mut parts = vec![("fields".to_string(), self.fields.iter().map(Field::json).collect::<Vec<_>>().into()), ("axes".to_string(), self.axes.iter().map(Axis::json).collect::<Vec<_>>().into())];
        if !self.format.is_empty() {
            parts.push(("match".to_string(), self.format.as_str().into()));
        }
        Json::Object(parts)
    }

    pub fn is_empty(&self) -> bool {
        self.fields.is_empty() && self.axes.is_empty()
    }

    pub fn parse(&self, report: &[u8]) -> Result<Parsed, String> {
        let mut parsed = Parsed::default();
        for field in self.fields.iter().filter(|field| report.first() == Some(&field.report_id)) {
            if !field.fits(report.len()) {
                return Err(format!("The saved field does not fit this report: {}", field.label));
            }
            if field.guard.is_some_and(|(place, value)| report[place] != value) {
                continue;
            }
            let (id, value) = (format!("Custom.{}", field.id), field.value(report));
            match field.kind {
                FieldKind::Button => parsed.groups.push((id.clone(), (value == field.pressed).then_some(id).into_iter().collect())),
                kind => {
                    let value = match field.codes.filter(|_| kind == FieldKind::Relative) {
                        Some((positive, _)) if value == positive => 1,
                        Some((_, negative)) if value == negative => -1,
                        Some(_) => 0,
                        None => value,
                    };
                    parsed.values.push(ParsedValue { id, value, is_absolute: kind == FieldKind::Absolute });
                }
            }
        }
        Ok(parsed)
    }

    /// The name that the user gave to a control, with its direction. `key` is the name of an assignment.
    pub fn label(&self, key: &str) -> Option<String> {
        let rules = self.fields.iter().map(|field| ("Custom.", &field.id, &field.label)).chain(self.axes.iter().map(|axis| ("Axis.", &axis.id, &axis.label)));
        let (rest, label) = rules.filter_map(|(kind, id, label)| Some((key.strip_prefix(kind)?.strip_prefix(id.as_str())?, label))).find(|(rest, _)| rest.is_empty() || rest.starts_with('.'))?;
        Some(format!("{label}{}", ending(rest)))
    }
}

/// The words for the direction and the state at the end of an assignment name.
pub fn ending(rest: &str) -> &'static str {
    match (rest.contains(".Positive"), rest.contains(".Negative"), rest.contains(".release")) {
        (true, _, true) => " + released",
        (true, _, _) => " +",
        (_, true, true) => " - released",
        (_, true, _) => " -",
        (_, _, true) => " released",
        _ => "",
    }
}

/// One bit that was the same in both released samples and the same, but different, in both pressed samples.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BitCandidate {
    pub report_id: u8,
    pub offset: usize,
    pub pressed: u8,
}

/// Finds the bit of a button from four reports: released, pressed, released, pressed.
pub fn button_candidates(samples: [&[u8]; 4]) -> Result<Vec<BitCandidate>, String> {
    let length = samples[0].len();
    if !(2..=256).contains(&length) {
        return Err("Capture four complete HID reports".to_string());
    }
    if samples.iter().any(|sample| sample.len() != length || sample[0] != samples[0][0]) {
        return Err("Samples use different report formats. Capture the same button again.".to_string());
    }
    let changed = |place: usize| (samples[0][place] ^ samples[1][place]) & !(samples[0][place] ^ samples[2][place]) & !(samples[1][place] ^ samples[3][place]);
    Ok((8..length * 8).filter(|bit| changed(bit / 8) >> (bit % 8) & 1 == 1).map(|offset| BitCandidate { report_id: samples[0][0], offset, pressed: samples[1][offset / 8] >> (offset % 8) & 1 }).collect())
}

/// The axis rules of a profile while an input runs.
#[derive(Debug, Default)]
pub struct AxisReader {
    positions: BTreeMap<String, f64>,
    remainders: BTreeMap<String, f64>,
    held: BTreeSet<String>,
}

impl AxisReader {
    pub fn held(&self) -> usize {
        self.held.len()
    }

    /// The control itself and the steps and presses that the rules make from its value.
    pub fn apply(&mut self, profile: &Profile, control: Control) -> Result<Vec<Control>, String> {
        let mut found = vec![control.clone()];
        if control.state != State::Value || control.reset.is_some() {
            return Ok(found);
        }
        let made = |id: String, state: State, value: i64| Control::new(&control.path, control.tick, id, state, value);
        for axis in profile.axes.iter().filter(|axis| axis.source == control.id) {
            let place = control.value as f64;
            match axis.mode {
                AxisMode::Steps => {
                    // The first value is only the start.
                    if let Some(last) = self.positions.get(&axis.id) {
                        let mut change = place - last;
                        if axis.wrap > 0.0 && change.abs() > axis.wrap / 2.0 {
                            change -= axis.wrap * change.signum();
                        }
                        let moved = self.remainders.get(&axis.id).copied().unwrap_or(0.0) + change;
                        let steps = (moved / axis.step).trunc();
                        if steps.abs() > MOST_STEPS {
                            return Err(format!("Axis burst is too large. Increase the step size: {}", axis.label));
                        }
                        let (name, value) = if steps > 0.0 { ("Positive", 1) } else { ("Negative", -1) };
                        found.extend((0..steps.abs() as usize).map(|_| made(format!("Axis.{}.{name}", axis.id), State::Step, value)));
                        self.remainders.insert(axis.id.clone(), moved - steps * axis.step);
                    }
                    self.positions.insert(axis.id.clone(), place);
                }
                AxisMode::Threshold => {
                    for (name, sign) in [("Negative", -1.0), ("Positive", 1.0)] {
                        let id = format!("Axis.{}.{name}", axis.id);
                        let was_pressed = self.held.contains(&id);
                        let is_pressed = (place - axis.center) * sign > axis.dead_zone - if was_pressed { axis.hysteresis } else { 0.0 };
                        if is_pressed == was_pressed {
                            continue;
                        }
                        if is_pressed {
                            self.held.insert(id.clone());
                        } else {
                            self.held.remove(&id);
                        }
                        found.push(made(id, if is_pressed { State::Press } else { State::Release }, is_pressed.into()));
                    }
                }
            }
        }
        Ok(found)
    }

    pub fn reset(&mut self, path: &str, tick: u64, reason: &str) -> Vec<Control> {
        self.positions.clear();
        self.remainders.clear();
        std::mem::take(&mut self.held).iter().map(|id| Control::reset(path, tick, id, reason)).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DIAL: &str = "HID.R01.P0001.L0000.U0037";

    fn dial(mode: &str, step: f64, wrap: f64) -> Profile {
        let rule = object([("id", "Dial".into()), ("label", "Dial".into()), ("source", DIAL.into()), ("mode", mode.into()), ("step", step.into()), ("center", 0.into()), ("deadZone", 100.into()), ("hysteresis", 20.into()), ("wrap", wrap.into())]);
        Profile::read(&object([("fields", Vec::new().into()), ("axes", vec![rule].into())])).unwrap()
    }

    fn value(value: i64) -> Control {
        Control::new("input", 100, DIAL, State::Value, value)
    }

    fn field(changes: &[(&str, Json)]) -> Json {
        let Json::Object(mut parts) = object([("id", "Button".into()), ("label", "Button".into()), ("kind", "button".into()), ("reportId", 1.into()), ("offset", 8.into()), ("bits", 1.into()), ("signed", 0.into()), ("pressed", 1.into()), ("guardByte", (-1).into()), ("guardValue", 0.into()), ("positiveCode", "".into()), ("negativeCode", "".into())]) else { unreachable!() };
        for (name, value) in changes {
            parts.iter_mut().find(|(known, _)| known == name).unwrap().1 = value.clone();
        }
        Json::Object(parts)
    }

    fn with_fields(fields: Vec<Json>) -> Result<Profile, String> {
        Profile::read(&object([("fields", fields.into()), ("axes", Vec::new().into())]))
    }

    fn triggers(controls: &[Control]) -> Vec<String> {
        controls[1..].iter().map(Control::trigger).collect()
    }

    #[test]
    fn the_first_value_of_an_axis_is_only_the_start() {
        let mut axes = AxisReader::default();
        assert_eq!(axes.apply(&dial("steps", 10.0, 0.0), value(45)).unwrap().len(), 1);
        assert_eq!(axes.positions["Dial"], 45.0);
    }

    #[test]
    fn steps_round_toward_zero_in_both_directions() {
        for (place, name, rest) in [(25, "Axis.Dial.Positive.step", 5.0), (-25, "Axis.Dial.Negative.step", -5.0)] {
            let (profile, mut axes) = (dial("steps", 10.0, 0.0), AxisReader::default());
            axes.apply(&profile, value(0)).unwrap();
            assert_eq!(triggers(&axes.apply(&profile, value(place)).unwrap()), [name, name]);
            assert_eq!(axes.remainders["Dial"], rest);
        }
    }

    #[test]
    fn a_part_of_a_step_stays_for_later() {
        let (profile, mut axes) = (dial("steps", 10.0, 0.0), AxisReader::default());
        let mut count = |place: i64| (axes.apply(&profile, value(place)).unwrap().len() - 1, axes.remainders.get("Dial").copied());
        assert_eq!(count(0), (0, None));
        assert_eq!(count(6), (0, Some(6.0)));
        assert_eq!(count(11), (1, Some(1.0)));
        assert_eq!(count(5), (0, Some(-5.0)));
    }

    #[test]
    fn an_axis_that_wraps_takes_the_short_way() {
        let (profile, mut axes) = (dial("steps", 10.0, 360.0), AxisReader::default());
        axes.apply(&profile, value(350)).unwrap();
        assert_eq!(axes.apply(&profile, value(10)).unwrap()[1..].iter().map(|control| control.value).collect::<Vec<_>>(), [1, 1]);
        assert_eq!(axes.apply(&profile, value(350)).unwrap()[1..].iter().map(|control| control.value).collect::<Vec<_>>(), [-1, -1]);
    }

    #[test]
    fn a_too_large_jump_is_an_error_and_keeps_the_old_place() {
        let (profile, mut axes) = (dial("steps", 1.0, 0.0), AxisReader::default());
        axes.apply(&profile, value(0)).unwrap();
        assert!(axes.apply(&profile, value(65)).unwrap_err().starts_with("Axis burst"));
        assert_eq!(axes.positions["Dial"], 0.0);
    }

    #[test]
    fn a_threshold_needs_a_way_back_before_its_release() {
        let (profile, mut axes) = (dial("threshold", 1.0, 0.0), AxisReader::default());
        let mut names = |place: i64| triggers(&axes.apply(&profile, value(place)).unwrap());
        assert!(names(100).is_empty());
        assert_eq!(names(101), ["Axis.Dial.Positive.press"]);
        assert!(names(90).is_empty());
        assert_eq!(names(80), ["Axis.Dial.Positive.release"]);
        assert_eq!(names(-101), ["Axis.Dial.Negative.press"]);
        let reset = axes.reset("input", 200, "Pause");
        assert_eq!((reset.len(), reset[0].id.as_str(), reset[0].reset.as_deref(), axes.held()), (1, "Axis.Dial.Negative", Some("Pause"), 0));
    }

    #[test]
    fn a_field_reads_signed_bits_only_from_its_own_packets() {
        let profile = with_fields(vec![field(&[("kind", "relative".into()), ("offset", 16.into()), ("bits", 8.into()), ("signed", 1.into()), ("guardByte", 1.into()), ("guardValue", 224.into())])]).unwrap();
        assert_eq!(profile.parse(&[1, 224, 254]).unwrap().values, [ParsedValue { id: "Custom.Button".to_string(), value: -2, is_absolute: false }]);
        assert!(profile.parse(&[1, 223, 254]).unwrap().values.is_empty());
        assert!(profile.parse(&[2, 224, 254]).unwrap().values.is_empty());
        assert!(profile.parse(&[1, 224]).unwrap_err().contains("does not fit"));
    }

    #[test]
    fn direction_codes_become_steps() {
        let profile = with_fields(vec![field(&[("kind", "relative".into()), ("bits", 8.into()), ("positiveCode", 1.into()), ("negativeCode", 2.into())])]).unwrap();
        let read = |code: u8| profile.parse(&[1, code]).unwrap().values[0].value;
        assert_eq!([read(1), read(2), read(3)], [1, -1, 0]);
    }

    #[test]
    fn labels_keep_the_direction_and_the_release() {
        let profile = dial("steps", 10.0, 0.0);
        assert_eq!(profile.label("Axis.Dial.Positive.step").as_deref(), Some("Dial +"));
        assert_eq!(profile.label("Axis.Dial.Negative.release").as_deref(), Some("Dial - released"));
        assert_eq!(profile.label("Axis.Dial2.Negative.release"), None);
    }

    #[test]
    fn four_samples_find_a_button_that_is_low_when_pressed() {
        let candidates = button_candidates([&[7, 0x04], &[7, 0], &[7, 0x44], &[7, 0x80]]).unwrap();
        assert_eq!(candidates, [BitCandidate { report_id: 7, offset: 10, pressed: 0 }]);
        let profile = with_fields(vec![field(&[("reportId", 7.into()), ("offset", 10.into()), ("pressed", 0.into())])]).unwrap();
        assert_eq!(profile.parse(&[7, 0]).unwrap().groups[0].1.len(), 1);
        assert!(profile.parse(&[7, 4]).unwrap().groups[0].1.is_empty());
    }

    #[test]
    fn unclear_and_mixed_samples_find_no_single_button() {
        assert_eq!(button_candidates([&[1, 0], &[1, 3], &[1, 0], &[1, 3]]).unwrap().len(), 2);
        assert!(button_candidates([&[1, 0], &[1, 3], &[1, 0], &[2, 3]]).is_err());
        assert!(button_candidates([&[1], &[1], &[1], &[1]]).is_err());
    }

    #[test]
    fn wrong_profiles_say_what_is_wrong() {
        for (changes, words) in [
            (vec![("id", Json::from("1st"))], "Give the control a name"),
            (vec![("label", " ".into())], "Give the control a name"),
            (vec![("kind", "knob".into())], "Choose a field type"),
            (vec![("offset", 7.into())], "offset must be between 8 and 2047"),
            (vec![("offset", 2047.into()), ("bits", 2.into())], "past the report limit"),
            (vec![("signed", 2.into())], "Signed must be 0 or 1"),
            (vec![("pressed", 2.into())], "Pressed value does not fit"),
            (vec![("positiveCode", 1.into())], "Both direction codes"),
            (vec![("positiveCode", 1.into()), ("negativeCode", 1.into())], "must be different"),
        ] {
            let problem = with_fields(vec![field(&changes)]).unwrap_err();
            assert!(problem.contains(words), "{problem}");
        }
        assert!(with_fields(vec![field(&[]), field(&[])]).unwrap_err().contains("Duplicate"));
        assert!(with_fields(vec![field(&[]); 129]).unwrap_err().contains("at most 128"));
    }

    #[test]
    fn a_profile_stays_the_same_in_the_file() {
        let mut profile = with_fields(vec![field(&[("guardByte", 1.into()), ("guardValue", 9.into())]), field(&[("id", "Wheel".into()), ("kind", "relative".into()), ("bits", 32.into()), ("positiveCode", 4_294_967_295u64.into()), ("negativeCode", 2.into())])]).unwrap();
        profile.axes = dial("threshold", 0.5, 360.0).axes;
        profile.format = "hid-fields-v1:4".to_string();
        assert_eq!(Profile::read(&Json::parse(&profile.json().write()).unwrap()).unwrap(), profile);
    }
}
