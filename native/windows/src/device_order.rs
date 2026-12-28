//! Measures if Haribol can know the device of a key before the keyboard hook must answer. It only observes: every key reaches the programs.
//! Two cases can work without a driver: a key after a modifier key of the device (Win+D), because Raw Input tells of the modifier first, and a media key, because the report of the device can come before the key.
//! It shows only keys that belong to the chosen device by these rules. A key of another device is not shown and not kept.

use crate::api::{DispatchMessageW, Message, MsgWaitForMultipleObjects, PeekMessageW, PM_REMOVE, QS_ALLINPUT};
use crate::device_input::{listen, message_window, raw_path, read_message, WM_INPUT};
use crate::hid_api::windows_error;
use crate::input_api::*;
use crate::key_codes::key_from_code;
use crate::window_api::DestroyWindow;
use haribol_core::device_input::Input as DeviceInput;
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::time::{Duration, Instant};

/// The hook waits at most this long for the source. Windows takes a hook away that is slow many times.
const LONGEST_WAIT: Duration = Duration::from_millis(5);
/// A modifier key without a source after this time has none.
const SOURCE_AGE: Duration = Duration::from_millis(50);
/// A media key belongs to a report of the device that is not older than this.
const REPORT_AGE: Duration = Duration::from_millis(200);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Answer {
    /// The key has nothing to do with the device.
    Other,
    /// The key belongs to the device. The time since its modifier key or its report.
    Known(Duration),
    /// The modifier key or the media key has no source yet.
    Unknown,
}

/// One key of the device, and when its source was known.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Finding {
    code: u16,
    /// The modifier key. None: a media key.
    modifier: Option<u16>,
    /// How long the hook waited for the source. None: the source came too late.
    waited: Option<Duration>,
    /// From the modifier key or the report to the key.
    gap: Duration,
}

/// A key whose source did not come in time. It is dropped when the source is another device.
struct Late {
    code: u16,
    modifier: Option<u16>,
    at: Instant,
    gap: Duration,
}

struct Modifier {
    code: u16,
    at: Instant,
    /// Raw Input told the source: true for the chosen device.
    is_chosen: Option<bool>,
}

#[derive(Default)]
struct Watch {
    modifiers: Vec<Modifier>,
    last_report: Option<Instant>,
    late: Vec<Late>,
    findings: Vec<Finding>,
}

/// Raw Input names Shift, Ctrl and Alt without a side.
fn without_side(code: u16) -> u16 {
    match code {
        0xA0 | 0xA1 => 0x10,
        0xA2 | 0xA3 => 0x11,
        0xA4 | 0xA5 => 0x12,
        _ => code,
    }
}

fn is_modifier(code: u16) -> bool {
    matches!(code, 0x10..=0x12 | 0x5B | 0x5C | 0xA0..=0xA5)
}

fn is_media(code: u16) -> bool {
    (0xA6..=0xB7).contains(&code)
}

impl Watch {
    fn on_modifier(&mut self, code: u16, is_pressed: bool, now: Instant) {
        let code = without_side(code);
        if !is_pressed {
            self.modifiers.retain(|modifier| modifier.code != code);
        } else if !self.modifiers.iter().any(|modifier| modifier.code == code) {
            self.modifiers.push(Modifier { code, at: now, is_chosen: None });
        }
    }

    /// Raw Input tells of a pressed key.
    fn on_raw_press(&mut self, code: u16, is_chosen: bool) {
        let code = without_side(code);
        if let Some(modifier) = self.modifiers.iter_mut().find(|modifier| modifier.code == code) {
            modifier.is_chosen = Some(is_chosen);
        }
        self.settle(|late| late.modifier == Some(code), is_chosen);
    }

    /// The chosen device sent a report of a pressed media key.
    fn on_report(&mut self, now: Instant) {
        self.last_report = Some(now);
        self.settle(|late| late.modifier.is_none(), true);
    }

    fn settle(&mut self, is_meant: impl Fn(&Late) -> bool, is_chosen: bool) {
        let (meant, others): (Vec<Late>, Vec<Late>) = std::mem::take(&mut self.late).into_iter().partition(|late| is_meant(late));
        self.late = others;
        if is_chosen {
            self.findings.extend(meant.into_iter().map(|late| Finding { code: late.code, modifier: late.modifier, waited: None, gap: late.gap }));
        }
    }

    fn drop_old(&mut self, now: Instant) {
        self.late.retain(|late| now.saturating_duration_since(late.at) < SOURCE_AGE);
    }

    /// The modifier key that decides about a key: one of the chosen device first, then one without a source.
    fn deciding(&self) -> Option<&Modifier> {
        self.modifiers.iter().find(|modifier| modifier.is_chosen == Some(true)).or_else(|| self.modifiers.iter().find(|modifier| modifier.is_chosen.is_none()))
    }

    fn answer(&self, code: u16, pressed_at: Instant) -> Answer {
        if is_media(code) {
            return match self.last_report.map(|report| pressed_at.saturating_duration_since(report)) {
                Some(gap) if gap < REPORT_AGE => Answer::Known(gap),
                _ => Answer::Unknown,
            };
        }
        let Some(modifier) = self.deciding() else { return Answer::Other };
        let gap = pressed_at.saturating_duration_since(modifier.at);
        match modifier.is_chosen {
            Some(_) => Answer::Known(gap),
            None if gap < SOURCE_AGE => Answer::Unknown,
            None => Answer::Other,
        }
    }

    fn on_answer(&mut self, code: u16, pressed_at: Instant, answer: Answer, waited: Duration) {
        let modifier = if is_media(code) { None } else { self.deciding().map(|modifier| (modifier.code, modifier.at)) };
        match answer {
            Answer::Other => {}
            Answer::Known(gap) => self.findings.push(Finding { code, modifier: modifier.map(|found| found.0), waited: Some(waited), gap }),
            Answer::Unknown => self.late.push(Late { code, modifier: modifier.map(|found| found.0), at: pressed_at, gap: modifier.map(|found| pressed_at.saturating_duration_since(found.1)).unwrap_or_default() }),
        }
    }
}

fn milliseconds(time: Duration) -> String {
    format!("{:.2} ms", time.as_secs_f64() * 1000.0)
}

fn name(code: u16) -> String {
    match code {
        0x10 => "Shift".to_string(),
        0x11 => "Ctrl".to_string(),
        0x12 => "Alt".to_string(),
        _ => key_from_code(code, true).map_or_else(|| format!("key {code:02X}"), |key| key.name()),
    }
}

fn lines_of(findings: &[Finding]) -> Vec<String> {
    let mut lines = Vec::new();
    for (place, finding) in findings.iter().enumerate() {
        let source = match finding.waited {
            Some(waited) if waited.is_zero() => "the source was known at once".to_string(),
            Some(waited) => format!("the source was known after a wait of {}", milliseconds(waited)),
            None => "the source came TOO LATE".to_string(),
        };
        lines.push(match (finding.modifier, finding.waited) {
            (Some(modifier), _) => format!("{}. {}+{}: {source}, the key came {} after {}", place + 1, name(modifier), name(finding.code), milliseconds(finding.gap), name(modifier)),
            (None, Some(_)) => format!("{}. {}: {source}, the key came {} after the report", place + 1, name(finding.code), milliseconds(finding.gap)),
            (None, None) => format!("{}. {}: {source}", place + 1, name(finding.code)),
        });
    }
    for (title, is_chord) in [("Keys after a modifier key", true), ("Media keys", false)] {
        let all: Vec<&Finding> = findings.iter().filter(|finding| finding.modifier.is_some() == is_chord).collect();
        let count = |is_meant: fn(&Finding) -> bool| all.iter().filter(|finding| is_meant(finding)).count();
        lines.push(format!("{title}: {} seen, source known at once {}, after a wait {}, too late {}", all.len(), count(|finding| finding.waited == Some(Duration::ZERO)), count(|finding| finding.waited.is_some_and(|waited| !waited.is_zero())), count(|finding| finding.waited.is_none())));
    }
    lines
}

thread_local! {
    static WATCH: RefCell<Watch> = RefCell::default();
    /// Keys that are down, so that a repeat does not count.
    static DOWN: RefCell<HashSet<u16>> = RefCell::default();
    /// The part of the path that names the chosen device, and the known handles of Raw Input.
    static CHOSEN: RefCell<(String, HashMap<isize, bool>)> = RefCell::default();
    static IS_BUSY: Cell<bool> = const { Cell::new(false) };
}

fn is_chosen(handle: isize) -> bool {
    CHOSEN.with(|chosen| {
        let (part, known) = &mut *chosen.borrow_mut();
        // Input that a program sends has no device.
        handle != 0 && *known.entry(handle).or_insert_with(|| raw_path(handle).is_ok_and(|path| path.to_lowercase().contains(part.as_str())))
    })
}

/// Reads the messages that wait for this thread, from the first to the last kind. The hook calls it too, so the borrows are short.
fn read_waiting(first: u32, last: u32) {
    let mut message = Message::default();
    while unsafe { PeekMessageW(&mut message, 0, first, last, PM_REMOVE) } != 0 {
        let now = Instant::now();
        if let Some((handle, inputs, _)) = (message.message == WM_INPUT).then(|| read_message(message.lparam)).flatten() {
            let is_chosen = is_chosen(handle);
            WATCH.with(|watch| {
                let mut watch = watch.borrow_mut();
                for input in &inputs {
                    match input {
                        DeviceInput::Key { code, is_pressed: true, .. } => watch.on_raw_press(*code, is_chosen),
                        // The first byte is the number of the report. All other bytes are 0 at a release.
                        DeviceInput::Report { data, .. } if is_chosen && data.iter().skip(1).any(|byte| *byte != 0) => watch.on_report(now),
                        _ => {}
                    }
                }
            });
        }
        unsafe { DispatchMessageW(&message) };
    }
}

fn on_key(code: u16, is_pressed: bool) {
    let now = Instant::now();
    read_waiting(WM_INPUT, WM_INPUT);
    if is_modifier(code) {
        return WATCH.with(|watch| watch.borrow_mut().on_modifier(code, is_pressed, now));
    }
    let is_changed = DOWN.with(|down| if is_pressed { down.borrow_mut().insert(code) } else { down.borrow_mut().remove(&code) });
    if !is_pressed || !is_changed {
        return;
    }
    let ask = || WATCH.with(|watch| watch.borrow().answer(code, now));
    let (mut answer, mut waited) = (ask(), Duration::ZERO);
    while answer == Answer::Unknown && waited < LONGEST_WAIT {
        unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, 1, QS_ALLINPUT) };
        read_waiting(WM_INPUT, WM_INPUT);
        (answer, waited) = (ask(), now.elapsed());
    }
    WATCH.with(|watch| watch.borrow_mut().on_answer(code, now, answer, waited));
}

unsafe extern "system" fn on_keyboard(code: i32, wparam: usize, lparam: isize) -> isize {
    if code == HC_ACTION {
        let info = &*(lparam as *const KeyboardHookInfo);
        let key = info.code as u16;
        // Windows makes some media keys itself from a report, so only the other keys of a program are left out.
        if (info.flags & LLKHF_INJECTED == 0 || is_media(key)) && !IS_BUSY.replace(true) {
            on_key(key, info.flags & LLKHF_UP == 0);
            IS_BUSY.set(false);
        }
    }
    CallNextHookEx(0, code, wparam, lparam)
}

/// `ids` is the vendor and the product, for example `3151:3020`.
pub fn measure(ids: &str, time: Duration) -> Result<Vec<String>, String> {
    let is_number = |text: &str| text.len() == 4 && text.chars().all(|sign| sign.is_ascii_hexdigit());
    let (vendor, product) = ids.split_once(':').filter(|(vendor, product)| is_number(vendor) && is_number(product)).ok_or_else(|| format!("{ids} is not a pair like 3151:3020"))?;
    CHOSEN.set((format!("vid_{vendor}&pid_{product}").to_lowercase(), HashMap::new()));
    WATCH.take();
    DOWN.take();
    let window = message_window()?;
    let usages = [(1, 6), (0x0C, 1)];
    let has_input = usages.iter().all(|(page, usage)| listen(*page, *usage, Some(window)));
    let hook = if has_input { unsafe { SetWindowsHookExW(WH_KEYBOARD_LL, on_keyboard, GetModuleHandleW(std::ptr::null()), 0) } } else { 0 };
    let result = if hook == 0 { Err(windows_error("Windows gives no keys")) } else { Ok(()) };
    let end = Instant::now() + time;
    while result.is_ok() && Instant::now() < end {
        // A short pause, so that a key without a source is forgotten soon.
        unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, 50, QS_ALLINPUT) };
        read_waiting(0, 0);
        WATCH.with(|watch| watch.borrow_mut().drop_old(Instant::now()));
    }
    if hook != 0 {
        unsafe { UnhookWindowsHookEx(hook) };
    }
    for (page, usage) in usages {
        listen(page, usage, None);
    }
    unsafe { DestroyWindow(window) };
    DOWN.take();
    result.map(|()| lines_of(&WATCH.take().findings))
}

#[cfg(test)]
mod tests {
    use super::*;

    const WIN: u16 = 0x5B;
    const HOME: u16 = 0xAC;

    fn later(start: Instant, time: u64) -> Instant {
        start + Duration::from_millis(time)
    }

    fn press(watch: &mut Watch, code: u16, now: Instant) -> Answer {
        let answer = watch.answer(code, now);
        watch.on_answer(code, now, answer, Duration::ZERO);
        answer
    }

    #[test]
    fn a_key_after_the_modifier_key_of_the_device_belongs_to_it() {
        let (mut watch, start) = (Watch::default(), Instant::now());
        watch.on_modifier(WIN, true, start);
        watch.on_raw_press(WIN, true);
        assert_eq!(press(&mut watch, 0x44, later(start, 2)), Answer::Known(Duration::from_millis(2)));
        watch.on_modifier(WIN, false, later(start, 3));
        assert_eq!(press(&mut watch, 0x44, later(start, 4)), Answer::Other);
        assert_eq!(watch.findings.len(), 1);
    }

    #[test]
    fn a_key_of_another_keyboard_is_not_kept() {
        let (mut watch, start) = (Watch::default(), Instant::now());
        assert_eq!(press(&mut watch, 0x41, start), Answer::Other);
        watch.on_modifier(0xA0, true, start);
        assert_eq!(press(&mut watch, 0x41, later(start, 1)), Answer::Unknown);
        watch.on_raw_press(0x10, false);
        assert_eq!(press(&mut watch, 0x41, later(start, 2)), Answer::Other);
        assert!(watch.findings.is_empty() && watch.late.is_empty());
    }

    #[test]
    fn a_source_that_comes_after_the_answer_is_too_late() {
        let (mut watch, start) = (Watch::default(), Instant::now());
        watch.on_modifier(WIN, true, start);
        assert_eq!(press(&mut watch, 0x44, later(start, 1)), Answer::Unknown);
        watch.on_raw_press(WIN, true);
        assert_eq!(watch.findings, [Finding { code: 0x44, modifier: Some(WIN), waited: None, gap: Duration::from_millis(1) }]);
    }

    #[test]
    fn a_media_key_needs_a_fresh_report() {
        let (mut watch, start) = (Watch::default(), Instant::now());
        watch.on_report(start);
        assert_eq!(press(&mut watch, HOME, later(start, 1)), Answer::Known(Duration::from_millis(1)));
        assert_eq!(press(&mut watch, HOME, later(start, 500)), Answer::Unknown);
        watch.drop_old(later(start, 600));
        watch.on_report(later(start, 601));
        assert_eq!(watch.findings.len(), 1);
    }

    #[test]
    fn the_report_counts_the_three_cases() {
        let finding = |modifier, waited| Finding { code: if modifier == Some(WIN) { 0x44 } else { HOME }, modifier, waited, gap: Duration::from_millis(1) };
        let lines = lines_of(&[finding(Some(WIN), Some(Duration::ZERO)), finding(Some(WIN), None), finding(None, Some(Duration::from_millis(3)))]);
        assert!(lines[0].starts_with("1. LWin+D: the source was known at once"), "{}", lines[0]);
        assert_eq!(lines[3], "Keys after a modifier key: 2 seen, source known at once 1, after a wait 0, too late 1");
        assert_eq!(lines[4], "Media keys: 1 seen, source known at once 0, after a wait 1, too late 0");
    }

    #[test]
    fn a_wrong_pair_starts_nothing() {
        for ids in ["", "3151", "3151:30", "3151:302G"] {
            assert!(measure(ids, Duration::ZERO).is_err());
        }
    }
}
