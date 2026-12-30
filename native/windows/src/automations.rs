//! What automations need from Windows: the clock, the idle time, the battery with its history, the power plan and the windows. It follows `plugins/Automations/WindowsAutomationPlatform.ahk` and `AutomationPersistence.ahk`.

use crate::api::{Hwnd, IsWindowVisible};
use crate::fake_screensaver::FakeScreensaver;
use crate::input::{idle_ms, tap_key};
use crate::key_codes::code_of;
use crate::sqlite::{Database, Value};
use crate::window_api::{PostMessageW, SetWindowPos};
use crate::window_control::WindowsControl;
use crate::workspace_windows::{local_time, WindowsReader, WindowsWorkspaceWindows};
use haribol_core::automations::{AutomationSystem, Battery, BatteryHistory, BatteryPolicy, PowerSource, ScreensaverStart, WindowOperation};
use haribol_core::keys::Key;
use haribol_core::notice::Notices;
use haribol_core::window_actions::{may_change, BlockedClasses, WindowControl};
use haribol_core::window_patterns::WindowReader;
use haribol_core::workspaces::WorkspaceWindows;
use haribol_core::{Rect, WindowId};
use std::cell::RefCell;
use std::path::PathBuf;
use std::rc::Rc;
use std::time::SystemTime;

const WM_KEYDOWN: u32 = 0x100;
const WM_KEYUP: u32 = 0x101;
const HWND_BOTTOM: Hwnd = 1;
/// No move, no size, no focus.
const ONLY_ORDER: u32 = 0x13;

type Guid = [u8; 16];

/// A GUID in the order of the memory of Windows: the first three parts are turned.
const fn guid(first: u32, second: u16, third: u16, rest: [u8; 8]) -> Guid {
    let (first, second, third) = (first.to_le_bytes(), second.to_le_bytes(), third.to_le_bytes());
    [first[0], first[1], first[2], first[3], second[0], second[1], third[0], third[1], rest[0], rest[1], rest[2], rest[3], rest[4], rest[5], rest[6], rest[7]]
}

const BATTERY_GROUP: Guid = guid(0xe73a048d, 0xbf27, 0x4f12, [0x97, 0x31, 0x8b, 0x20, 0x76, 0xe8, 0x89, 0x1f]);
const LOW_LEVEL: Guid = guid(0x8183ba9a, 0xe910, 0x48da, [0x87, 0x69, 0x14, 0xae, 0x6d, 0xc1, 0x17, 0x0a]);
const LOW_ACTION: Guid = guid(0xd8742dcb, 0x3e6a, 0x4b3c, [0xb3, 0xfe, 0x37, 0x46, 0x23, 0xcd, 0xcf, 0x06]);
const CRITICAL_LEVEL: Guid = guid(0x9a66d8d7, 0x4ff7, 0x4ef9, [0xb5, 0xa2, 0x5a, 0x32, 0x6c, 0xa2, 0xa4, 0x69]);
const CRITICAL_ACTION: Guid = guid(0x637ea02f, 0xbbcb, 0x4015, [0x8e, 0x2c, 0xa1, 0xc7, 0xb9, 0xc0, 0xb5, 0x46]);
const SLEEP_GROUP: Guid = guid(0x238c9fa8, 0x0aad, 0x41ed, [0x83, 0xf4, 0x97, 0xbe, 0x24, 0x2c, 0x8f, 0x20]);
const SLEEP_AFTER: Guid = guid(0x29f6c1db, 0x86da, 0x48c5, [0x9f, 0xdb, 0xf2, 0xb6, 0x7b, 0x1f, 0x44, 0xda]);

/// SYSTEM_POWER_STATUS of Windows.
#[repr(C)]
#[derive(Default)]
struct PowerStatus {
    line: u8,
    flags: u8,
    percent: u8,
    saver: u8,
    remaining_seconds: u32,
    full_seconds: u32,
}

#[link(name = "kernel32")]
extern "system" {
    fn GetSystemPowerStatus(status: *mut PowerStatus) -> i32;
    fn GetTickCount64() -> u64;
    fn LocalFree(memory: *mut std::ffi::c_void) -> *mut std::ffi::c_void;
}

#[link(name = "powrprof", kind = "raw-dylib")]
extern "system" {
    fn PowerGetActiveScheme(key: isize, scheme: *mut *mut Guid) -> u32;
    fn PowerReadACValueIndex(key: isize, scheme: *const Guid, group: *const Guid, setting: *const Guid, value: *mut u32) -> u32;
    fn PowerReadDCValueIndex(key: isize, scheme: *const Guid, group: *const Guid, setting: *const Guid, value: *mut u32) -> u32;
}

#[link(name = "user32")]
extern "system" {
    fn MapVirtualKeyW(code: u32, kind: u32) -> u32;
}

/// Values of the active power plan, in the order of the settings.
fn power_values<const COUNT: usize>(source: PowerSource, group: &Guid, settings: [&Guid; COUNT]) -> Result<[u32; COUNT], String> {
    unsafe {
        let mut scheme = std::ptr::null_mut();
        let error = PowerGetActiveScheme(0, &mut scheme);
        if error != 0 || scheme.is_null() {
            return Err(format!("Windows gave no power plan: error {error}"));
        }
        let mut values = [0; COUNT];
        let read = if source == PowerSource::Battery { PowerReadDCValueIndex } else { PowerReadACValueIndex };
        let error = settings.iter().zip(&mut values).map(|(setting, value)| read(0, scheme, group, *setting, value)).find(|error| *error != 0);
        LocalFree(scheme.cast());
        error.map_or(Ok(values), |error| Err(format!("Windows gave no value of the power plan: error {error}")))
    }
}

fn power_action(number: u32) -> String {
    ["Do nothing", "Sleep", "Hibernate", "Shut down"].get(number as usize).map_or_else(|| format!("Unknown ({number})"), |name| name.to_string())
}

/// The samples of the battery in `automation-history.sqlite3`. The file opens at the first sample, so a computer without a battery never touches it.
struct SampleFile {
    path: PathBuf,
    open_problem: RefCell<Option<String>>,
    database: RefCell<Option<Database>>,
}

impl SampleFile {
    fn with<Answer>(&self, work: impl FnOnce(&Database) -> Result<Answer, String>) -> Result<Answer, String> {
        // A database that does not open is not tried again and again.
        if let Some(problem) = self.open_problem.borrow().as_ref() {
            return Err(problem.clone());
        }
        let mut database = self.database.borrow_mut();
        if database.is_none() {
            let opened = Database::open(&self.path).and_then(|opened| {
                opened.run("PRAGMA auto_vacuum=INCREMENTAL; PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; CREATE TABLE IF NOT EXISTS battery_samples (sampled_at INTEGER NOT NULL, percent INTEGER NOT NULL, remaining_seconds INTEGER NOT NULL, charging INTEGER NOT NULL, power_source TEXT NOT NULL); CREATE INDEX IF NOT EXISTS battery_samples_sampled_at ON battery_samples(sampled_at);")?;
                Ok(opened)
            });
            match opened {
                Ok(opened) => *database = Some(opened),
                Err(problem) => {
                    *self.open_problem.borrow_mut() = Some(problem.clone());
                    return Err(problem);
                }
            }
        }
        database.as_ref().map_or_else(|| Err("the battery history is not open".to_string()), work)
    }
}

impl BatteryHistory for SampleFile {
    fn add(&self, sample: &Battery) -> Result<(), String> {
        let values = [Value::Integer(sample.sampled_at), Value::Integer(sample.percent.map_or(-1, i64::from)), Value::Integer(sample.remaining_seconds.unwrap_or(-1)), Value::Integer(sample.is_charging.into()), Value::Text(sample.source.name().to_string())];
        self.with(|database| database.rows("INSERT INTO battery_samples(sampled_at, percent, remaining_seconds, charging, power_source) VALUES(?, ?, ?, ?, ?)", &values).map(|_| ()))
    }

    fn recent(&self, since: i64, count: usize) -> Result<Vec<Battery>, String> {
        let rows = self.with(|database| database.rows("SELECT sampled_at, percent, remaining_seconds, charging, power_source FROM battery_samples WHERE sampled_at >= ? ORDER BY sampled_at DESC LIMIT ?", &[Value::Integer(since), Value::Integer(count as i64)]))?;
        Ok(rows.iter().rev().filter_map(|row| {
            let [sampled_at, percent, remaining, charging, source] = &row[..] else { return None };
            Some(Battery { sampled_at: sampled_at.integer()?, source: PowerSource::from_name(source.text()), is_charging: charging.integer()? != 0, has_battery: true, percent: percent.integer().filter(|value| *value >= 0).map(|value| value as i32), remaining_seconds: remaining.integer().filter(|value| *value >= 0) })
        }).collect())
    }

    fn remove_before(&self, time: i64) -> Result<(), String> {
        self.with(|database| {
            database.rows("DELETE FROM battery_samples WHERE sampled_at < ?", &[Value::Integer(time)])?;
            database.run("PRAGMA incremental_vacuum(64)")
        })
    }
}

pub struct WindowsAutomations {
    samples: SampleFile,
    blocked_classes: BlockedClasses,
    notices: Rc<dyn Notices>,
    pub screensaver: FakeScreensaver,
}

impl WindowsAutomations {
    pub fn new(history: PathBuf, blocked_classes: BlockedClasses, notices: Rc<dyn Notices>, screensaver: FakeScreensaver) -> WindowsAutomations {
        WindowsAutomations { samples: SampleFile { path: history, open_problem: RefCell::default(), database: RefCell::default() }, blocked_classes, notices, screensaver }
    }
}

/// All monitors in the order of Windows.
fn monitor_areas() -> Vec<Rect> {
    WindowsWorkspaceWindows::default().monitors().iter().filter_map(|monitor| {
        let sides: Vec<i32> = monitor.bounds.split(',').filter_map(|part| part.trim().parse().ok()).collect();
        let [left, top, right, bottom] = sides[..] else { return None };
        Some(Rect { left, top, width: right - left, height: bottom - top })
    }).collect()
}

impl AutomationSystem for WindowsAutomations {
    fn local_time(&self) -> i64 {
        local_time()
    }

    fn ticks(&self) -> u64 {
        unsafe { GetTickCount64() }
    }

    fn idle_ms(&self) -> u64 {
        idle_ms()
    }

    fn windows(&self) -> Vec<WindowId> {
        crate::list_windows().into_iter().filter(|window| unsafe { IsWindowVisible(*window as Hwnd) } != 0).collect()
    }

    fn active(&self) -> Option<WindowId> {
        WindowControl::active(&WindowsControl)
    }

    fn is_topmost(&self, window: WindowId) -> bool {
        WindowsControl.is_topmost(window)
    }

    fn process_of(&self, window: WindowId) -> u32 {
        WindowsWorkspaceWindows::default().process_of(window)
    }

    fn reader(&self) -> &dyn WindowReader {
        &WindowsReader
    }

    fn may_change(&self, window: WindowId) -> bool {
        may_change(&WindowsControl, &self.blocked_classes.borrow(), window)
    }

    fn apply(&self, window: WindowId, operation: WindowOperation) -> Result<(), String> {
        match operation {
            WindowOperation::RemoveTopmost => WindowsControl.set_topmost(window, false),
            WindowOperation::Minimize => WindowsControl.minimize(window),
            WindowOperation::Close => WindowsControl.close(window),
            WindowOperation::Lower => match unsafe { SetWindowPos(window as Hwnd, HWND_BOTTOM, 0, 0, 0, 0, ONLY_ORDER) } {
                0 => Err(std::io::Error::last_os_error().to_string()),
                _ => Ok(()),
            },
        }
    }

    fn send_key_to(&self, window: WindowId, key: Key) -> Result<(), String> {
        let (code, is_extended) = code_of(key).ok_or_else(|| format!("{} is not a keyboard key", key.name()))?;
        // The number of repeats, the scan code and the flags of the message, as the keyboard sends them.
        let press = 1 | unsafe { MapVirtualKeyW(code.into(), 0) } << 16 | u32::from(is_extended) << 24;
        let is_sent = unsafe { PostMessageW(window as Hwnd, WM_KEYDOWN, code.into(), press as isize) != 0 && PostMessageW(window as Hwnd, WM_KEYUP, code.into(), (press | 0xC000_0000) as isize) != 0 };
        if is_sent { Ok(()) } else { Err(std::io::Error::last_os_error().to_string()) }
    }

    fn tap(&self, key: Key) -> Result<(), String> {
        tap_key(key)
    }

    fn battery(&self) -> Result<Battery, String> {
        let mut status = PowerStatus::default();
        if unsafe { GetSystemPowerStatus(&mut status) } == 0 {
            return Err(format!("Windows does not tell the battery: {}", std::io::Error::last_os_error()));
        }
        let source = match status.line {
            0 => PowerSource::Battery,
            1 => PowerSource::Outlet,
            _ => PowerSource::Unknown,
        };
        Ok(Battery {
            sampled_at: SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64),
            source,
            // 255 means that Windows knows nothing about the battery.
            is_charging: status.flags != 255 && status.flags & 8 != 0,
            has_battery: status.flags & 128 == 0,
            percent: (status.percent != 255).then_some(status.percent.into()),
            remaining_seconds: (status.remaining_seconds != u32::MAX).then_some(status.remaining_seconds.into()),
        })
    }

    fn battery_policy(&self) -> Result<BatteryPolicy, String> {
        let [low_level, low_action, critical_level, critical_action] = power_values(PowerSource::Battery, &BATTERY_GROUP, [&LOW_LEVEL, &LOW_ACTION, &CRITICAL_LEVEL, &CRITICAL_ACTION])?;
        Ok(BatteryPolicy { low_level: low_level as i32, low_action: power_action(low_action), critical_level: critical_level as i32, critical_action: power_action(critical_action) })
    }

    fn sleep_after(&self, source: PowerSource) -> Result<u32, String> {
        power_values(source, &SLEEP_GROUP, [&SLEEP_AFTER]).map(|[seconds]| seconds)
    }

    fn history(&self) -> &dyn BatteryHistory {
        &self.samples
    }

    fn start_screensaver(&self, start: ScreensaverStart) -> Result<(), String> {
        self.screensaver.start(start, &monitor_areas())
    }

    fn stop_screensaver(&self) -> bool {
        self.screensaver.stop()
    }

    fn note(&self, title: &str, text: &str, milliseconds: u32) {
        self.notices.note(title, text, milliseconds, Box::new(|| {}));
    }

    fn note_with_bar(&self, title: &str, text: &str, milliseconds: u32, bar: haribol_core::notice::Bar) {
        self.notices.note_with_bar(title, text, milliseconds, bar);
    }

    fn log(&self, text: &str) {
        haribol_core::log::info("Automations", text);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use haribol_core::notice::NoNotices;

    fn system(history: PathBuf) -> WindowsAutomations {
        WindowsAutomations::new(history, Rc::new(RefCell::new(vec!["Shell_TrayWnd".to_string()])), Rc::new(NoNotices), FakeScreensaver::new(Default::default()))
    }

    #[test]
    fn windows_tells_the_power_and_the_time() {
        assert_eq!(std::mem::size_of::<PowerStatus>(), 12);
        let system = system(PathBuf::new());
        let battery = system.battery().unwrap();
        assert!(battery.sampled_at > 1_700_000_000 && battery.percent.is_none_or(|percent| (0..=100).contains(&percent)));
        // Each Windows has a power plan with these settings.
        assert!(system.sleep_after(PowerSource::Outlet).is_ok());
        assert_eq!((power_action(2), power_action(9)), ("Hibernate".to_string(), "Unknown (9)".to_string()));
        // The two clocks differ by the time zone only.
        assert!((system.local_time() - battery.sampled_at).abs() <= 15 * 3600);
        assert!(!monitor_areas().is_empty());
    }

    #[test]
    fn the_samples_of_the_battery_come_back() {
        let path = std::env::temp_dir().join(format!("haribol-battery-{}.sqlite3", std::process::id()));
        let system = system(path.clone());
        assert!(!path.exists());
        let sample = |sampled_at: i64, percent: Option<i32>| Battery { sampled_at, source: PowerSource::Battery, is_charging: sampled_at == 20, has_battery: true, percent, remaining_seconds: percent.map(i64::from) };
        for wanted in [sample(10, Some(90)), sample(20, None), sample(30, Some(70))] {
            system.history().add(&wanted).unwrap();
        }
        assert_eq!(system.history().recent(0, 2), Ok(vec![sample(20, None), sample(30, Some(70))]));
        system.history().remove_before(20).unwrap();
        assert_eq!(system.history().recent(0, 9).unwrap().len(), 2);
        drop(system);
        for end in ["", "-wal", "-shm"] {
            let _ = std::fs::remove_file(format!("{}{end}", path.display()));
        }
    }
}
