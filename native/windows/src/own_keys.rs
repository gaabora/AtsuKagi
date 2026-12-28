//! Keeps the key combinations and the media keys of the chosen devices away from the programs. Which ones is decided in `haribol_core::device_own_keys`; here are the hook and Raw Input.
//! While an input is chosen, Raw Input of keyboards and media keys comes to a window of the hook thread, so the hook can read the source of a key before it answers. The events go on to Device Input from here.
//! No lock is held while Windows is called: Windows can call the hook again in such a moment.

use crate::api::{DispatchMessageW, Message, MsgWaitForMultipleObjects, PeekMessageW, PM_REMOVE, QS_ALLINPUT};
use crate::device_input::{message_window, raw_path, read_message, tick, Tell, WM_INPUT};
use crate::input::release_quietly;
use crate::window_api::DestroyWindow;
use haribol_core::device_input::{BackendEvent, Input, InputEvent, Route};
use haribol_core::device_own_keys::{is_media, OwnKeys, Verdict, LONGEST_WAIT};
use haribol_core::keys::{Key, ModifierKind};
use haribol_core::runtime::{lock, SharedEngine};
use std::cell::Cell;
use std::collections::BTreeSet;
use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
use std::sync::{LazyLock, Mutex, MutexGuard, PoisonError};
use std::time::Instant;

#[derive(Default)]
struct Shared {
    keys: OwnKeys,
    tell: Option<Tell>,
}

static SHARED: LazyLock<Mutex<Shared>> = LazyLock::new(Mutex::default);
/// The window of the hook thread. 0: no hook runs that may hold keys back.
static WINDOW: AtomicIsize = AtomicIsize::new(0);
/// False: the hook has nothing to ask here.
static IS_NEEDED: AtomicBool = AtomicBool::new(false);
/// The self test presses keys itself. They count as keys of the device `TEST_PATH`.
static IS_TEST: AtomicBool = AtomicBool::new(false);
pub(crate) const TEST_PATH: &str = "HARIBOL-SELF-TEST";

thread_local! {
    static IS_BUSY: Cell<bool> = const { Cell::new(false) };
}

fn shared() -> MutexGuard<'static, Shared> {
    SHARED.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The hook thread calls this when its hooks run, and `close` when they end.
pub(crate) fn open() {
    match message_window() {
        Ok(window) => WINDOW.store(window, Ordering::Relaxed),
        Err(problem) => haribol_core::log::warning("DeviceInput", &problem),
    }
}

pub(crate) fn close() {
    choose(&BTreeSet::new(), None);
    let window = WINDOW.swap(0, Ordering::Relaxed);
    if window != 0 {
        unsafe { DestroyWindow(window) };
    }
}

/// The window that must get Raw Input while an input is chosen.
pub(crate) fn window() -> Option<isize> {
    Some(WINDOW.load(Ordering::Relaxed)).filter(|window| *window != 0)
}

/// Chooses the inputs. `tell` gets the events of all devices, as from the watcher of Device Input.
pub(crate) fn choose(paths: &BTreeSet<String>, tell: Option<Tell>) {
    let mut shared = shared();
    shared.keys.choose(paths);
    if tell.is_some() {
        shared.tell = tell;
    }
    IS_NEEDED.store(shared.keys.is_needed(), Ordering::Relaxed);
}

pub(crate) fn set_test(is_test: bool) {
    IS_TEST.store(is_test, Ordering::Relaxed);
}

fn modifier_of(code: u16) -> Option<ModifierKind> {
    match code {
        0x10 | 0xA0 | 0xA1 => Some(ModifierKind::Shift),
        0x11 | 0xA2 | 0xA3 => Some(ModifierKind::Ctrl),
        0x12 | 0xA4 | 0xA5 => Some(ModifierKind::Alt),
        0x5B | 0x5C => Some(ModifierKind::Win),
        _ => None,
    }
}

/// One message `WM_INPUT` of the hook thread.
pub(crate) fn on_message(input: isize) {
    let Some((handle, inputs, _)) = read_message(input) else { return };
    // Input that a program sends has no device. The path is read each time, because Windows gives an old number to a new device.
    let path = match handle {
        0 => IS_TEST.load(Ordering::Relaxed).then(|| TEST_PATH.to_string()),
        _ => raw_path(handle).ok(),
    };
    let tell = {
        let mut shared = shared();
        for input in &inputs {
            match input {
                Input::Key { code, is_pressed: true, .. } => {
                    if let Some(kind) = modifier_of(*code) {
                        shared.keys.on_source(kind, path.as_deref());
                    }
                }
                // The first byte is the number of the report. All other bytes are 0 at a release.
                Input::Report { data, .. } if data.iter().skip(1).any(|byte| *byte != 0) => shared.keys.on_report(path.as_deref(), Instant::now()),
                _ => {}
            }
        }
        shared.tell.clone()
    };
    if let (Some(path), Some(tell)) = (path, tell) {
        for input in inputs {
            tell(BackendEvent::Input(InputEvent { path: path.clone(), tick: tick(), route: Route::Observed, input }));
        }
    }
}

fn read_waiting() {
    let mut message = Message::default();
    while unsafe { PeekMessageW(&mut message, 0, WM_INPUT, WM_INPUT, PM_REMOVE) } != 0 {
        on_message(message.lparam);
        unsafe { DispatchMessageW(&message) };
    }
}

fn decide(key: Key, is_pressed: bool, engine: &SharedEngine, may_wait: bool) -> Verdict {
    let now = Instant::now();
    read_waiting();
    let may_swallow = !lock(engine).needs_all_keys();
    loop {
        let verdict = shared().keys.on_key(key, is_pressed, now, may_swallow);
        if verdict != Verdict::Wait {
            return verdict;
        }
        if !may_wait || now.elapsed() >= LONGEST_WAIT {
            shared().keys.give_up(key);
            return Verdict::Pass;
        }
        unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, 1, QS_ALLINPUT) };
        read_waiting();
    }
}

/// The keyboard hook asks this first. True: neither the programs nor the hotkeys get the event.
pub(crate) fn on_key(key: Key, is_pressed: bool, is_injected: bool, engine: &SharedEngine) -> bool {
    // Windows makes some media keys itself from a report, so only the other keys of a program are left out.
    if !IS_NEEDED.load(Ordering::Relaxed) || is_injected && !key.is_sided_modifier() && !is_media(key) && !IS_TEST.load(Ordering::Relaxed) {
        return false;
    }
    let is_nested = IS_BUSY.replace(true);
    let verdict = decide(key, is_pressed, engine, !is_nested);
    let is_swallowed = matches!(verdict, Verdict::Swallow(_));
    if let Verdict::Swallow(swallowed) = verdict {
        if !swallowed.lift.is_empty() {
            let seen: Vec<Key> = {
                let mut engine = lock(engine);
                swallowed.lift.iter().filter_map(|key| engine.forget(*key)).collect()
            };
            if let Err(problem) = release_quietly(&seen) {
                haribol_core::log::warning("DeviceInput", &problem);
                shared().keys.undo_lift();
            }
        }
        if let Some((path, id, is_pressed)) = swallowed.control {
            let tell = shared().tell.clone();
            if let Some(tell) = tell {
                tell(BackendEvent::Input(InputEvent { path, tick: tick(), route: Route::Observed, input: Input::Chord { id, is_pressed } }));
            }
        }
    }
    IS_NEEDED.store(shared().keys.is_needed(), Ordering::Relaxed);
    IS_BUSY.set(is_nested);
    is_swallowed
}
