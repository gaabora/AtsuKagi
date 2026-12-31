//! Checks on a real desktop what unit tests cannot check: the hooks hold a key back, a remap sends the other key, and the window actions change a window.
//!
//! The input check presses F24 itself and remaps it to F23. In the live part the programs get one F23; in the observe part they get one F24.
//! The window check shows one small own window for a moment and never touches a window of another program.

use crate::api::{DispatchMessageW, GetWindow, GetWindowLongPtrW, GetWindowRect, IsIconic, IsWindow, IsWindowVisible, Message, NativeRect, PeekMessageW, GWL_EXSTYLE, GW_OWNER, PM_REMOVE};
use crate::dock_window::{DockEvent, DockScene, DockWindow};
use crate::input::{send_mask, tap_key, tap_unmarked, InputHooks, InputMessage, WindowsKeySender, SIGNATURE};
use crate::input_api::*;
use crate::window_api::*;
use crate::window_control::WindowsControl;
use haribol_core::actions::{ActionRegistry, Trigger};
use haribol_core::device_input::{BackendEvent, DeviceBackend, Input as DeviceEvent, InputEvent};
use haribol_core::dock::{Entry, Layout, Settings};
use haribol_core::drag::{DragController, DragKind};
use haribol_core::general::GeneralModule;
use haribol_core::input::KeyEvent;
use haribol_core::keys::Key;
use haribol_core::runtime::{Runtime, SharedEngine};
use crate::workspace_windows::{read_window, WindowsWorkspaceWindows, AWAY};
use haribol_core::window_actions::{WindowControl, WindowManagerModule};
use haribol_core::workspaces::WorkspaceWindows;
use haribol_core::{Rect, WindowId};
use std::rc::Rc;
use std::sync::{mpsc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

const F23: u16 = 0x86;
const F24: u16 = 0x87;

/// One F23 or F24 event that reached the programs: code, pressed, sent by Haribol.
type Seen = (u16, bool, bool);

static WITNESS: Mutex<Vec<Seen>> = Mutex::new(Vec::new());

unsafe extern "system" fn on_witness(code: i32, wparam: usize, lparam: isize) -> isize {
    if code == HC_ACTION {
        let info = &*(lparam as *const KeyboardHookInfo);
        if info.code == F23 as u32 || info.code == F24 as u32 {
            if let Ok(mut seen) = WITNESS.lock() {
                seen.push((info.code as u16, info.flags & LLKHF_UP == 0, info.extra_info == SIGNATURE));
            }
        }
    }
    CallNextHookEx(0, code, wparam, lparam)
}

/// A second keyboard hook. Windows calls the newest hook first, so a hook that starts before the Haribol hooks sees only what they let pass.
struct Witness {
    thread_id: u32,
    thread: Option<JoinHandle<()>>,
}

impl Witness {
    fn start() -> Result<Witness, String> {
        Witness::start_with(on_witness)
    }

    fn start_with(callback: HookCallback) -> Result<Witness, String> {
        let (ready_sender, ready) = mpsc::channel::<Option<u32>>();
        let thread = std::thread::spawn(move || unsafe {
            let hook = SetWindowsHookExW(WH_KEYBOARD_LL, callback, GetModuleHandleW(std::ptr::null()), 0);
            let _ = ready_sender.send((hook != 0).then(|| GetCurrentThreadId()));
            if hook != 0 {
                let mut message = Message::default();
                while GetMessageW(&mut message, 0, 0, 0) > 0 {}
                UnhookWindowsHookEx(hook);
            }
        });
        match ready.recv() {
            Ok(Some(thread_id)) => Ok(Witness { thread_id, thread: Some(thread) }),
            _ => Err("Windows refused the witness hook".to_string()),
        }
    }
}

impl Drop for Witness {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

/// Presses F24 as a user and returns how many hotkeys fired and what reached the programs.
fn press_f24(live: bool) -> Result<(usize, Vec<Seen>), String> {
    WITNESS.lock().map_err(|_| "the witness list is broken")?.clear();
    let witness = Witness::start()?;
    let engine = SharedEngine::default();
    let mut registry = ActionRegistry::default();
    registry.add_module(&GeneralModule { sender: Rc::new(WindowsKeySender { engine: engine.clone() }), launcher: Rc::new(crate::launch::WindowsLauncher), notices: Rc::new(haribol_core::notice::NoNotices), is_in_list: Rc::new(|_| false) })?;
    let mut runtime = Runtime::new(registry, engine.clone());
    runtime.bind("F24", "RemapKeyTo(F23)", None, false).map_err(|problems| problems.join("; "))?;
    let (sender, receiver) = mpsc::channel();
    let hooks = InputHooks::start(engine, sender, !live)?;

    tap_unmarked(Key::from_name("F24").ok_or("the core has no F24")?)?;
    let deadline = Instant::now() + Duration::from_millis(800);
    let mut fired = 0;
    while let Ok(message) = receiver.recv_timeout(deadline.saturating_duration_since(Instant::now())) {
        match message {
            InputMessage::Fired(id) => {
                fired += 1;
                if live {
                    runtime.fire(id).unwrap_or(Ok(false))?;
                }
            }
            InputMessage::Mask => send_mask()?,
            InputMessage::Replay(key) => tap_key(key)?,
            _ => {}
        }
    }
    drop(hooks);
    std::thread::sleep(Duration::from_millis(100));
    drop(witness);
    let seen = WITNESS.lock().map_err(|_| "the witness list is broken")?.clone();
    Ok((fired, seen))
}

/// The keys of the combination that the self test presses. LWin alone opens the Start menu, so the check also sees if the mask key came first.
static OWN_SEEN: Mutex<Vec<(u16, bool)>> = Mutex::new(Vec::new());
const LWIN: u16 = 0x5B;

unsafe extern "system" fn on_own_witness(code: i32, wparam: usize, lparam: isize) -> isize {
    if code == HC_ACTION {
        let info = &*(lparam as *const KeyboardHookInfo);
        if let Ok(mut seen) = OWN_SEEN.lock() {
            seen.push((info.code as u16, info.flags & LLKHF_UP == 0));
        }
    }
    CallNextHookEx(0, code, wparam, lparam)
}

/// The keys that the programs got (key, is down) and the controls that Device Input got (name, is down).
type ChordSeen = (Vec<(u16, bool)>, Vec<(String, bool)>);

/// Presses Win+F24 as a device whose combinations are only for Haribol, or as another one.
fn press_own_chord(is_chosen: bool) -> Result<ChordSeen, String> {
    OWN_SEEN.lock().map_err(|_| "the witness list is broken")?.clear();
    let witness = Witness::start_with(on_own_witness)?;
    let (sender, _messages) = mpsc::channel();
    let hooks = InputHooks::start(SharedEngine::default(), sender, false)?;
    let (sender, events) = mpsc::channel();
    let devices = crate::device_input::WindowsDevices::start(move |event| drop(sender.send(event)))?;
    let wait_for_list = Instant::now() + Duration::from_secs(10);
    while !matches!(events.recv_timeout(wait_for_list.saturating_duration_since(Instant::now())).map_err(|_| "no list of devices came")?, BackendEvent::Devices(_)) {}
    crate::own_keys::set_test(true);
    let path = if is_chosen { crate::own_keys::TEST_PATH } else { "ANOTHER-DEVICE" };
    let held = devices.hold_back(&[path.to_string()].into());
    let pressed = held.and_then(|()| {
        let key = |name| Key::from_name(name).ok_or("the core has no such key");
        crate::input::send_unmarked(&[KeyEvent::press(key("LWin")?)])?;
        std::thread::sleep(Duration::from_millis(12));
        crate::input::send_unmarked(&[KeyEvent::press(key("F24")?), KeyEvent::press(key("F24")?), KeyEvent::release(key("F24")?), KeyEvent::release(key("LWin")?)])
    });
    std::thread::sleep(Duration::from_millis(150));
    crate::own_keys::set_test(false);
    drop(devices);
    drop(hooks);
    drop(witness);
    pressed?;
    let controls = events.try_iter().filter_map(|event| match event {
        BackendEvent::Input(InputEvent { input: DeviceEvent::Chord { id, is_pressed }, .. }) => Some((id, is_pressed)),
        _ => None,
    }).collect();
    let seen = OWN_SEEN.lock().map_err(|_| "the witness list is broken")?.clone();
    Ok((seen, controls))
}

fn check_own_keys(lines: &mut Vec<String>) -> bool {
    let mut passed = true;
    let is_down = || unsafe { GetAsyncKeyState(i32::from(LWIN)) } < 0;
    match press_own_chord(true) {
        Ok((seen, controls)) => {
            let mask = crate::key_codes::MASK_CODE;
            passed &= check(lines, "own keys: the programs get no F24 and Win goes up behind the mask key", seen == [(LWIN, true), (mask, true), (mask, false), (LWIN, false)] && !is_down(), format!("the programs got {seen:?}, Win is down: {}", is_down()));
            let id = "Custom.Chord_Win_F24".to_string();
            passed &= check(lines, "own keys: Device Input gets the combination once", controls == [(id.clone(), true), (id, false)], format!("{controls:?}"));
        }
        Err(problem) => passed &= check(lines, "own keys", false, problem),
    }
    match press_own_chord(false) {
        Ok((seen, controls)) => passed &= check(lines, "own keys: the same combination of another device reaches the programs", seen == [(LWIN, true), (F24, true), (F24, true), (F24, false), (LWIN, false)] && controls.is_empty() && !is_down(), format!("the programs got {seen:?}, {controls:?}")),
        Err(problem) => passed &= check(lines, "own keys", false, problem),
    }
    passed
}

/// The begin and the end of one call of the slow hook.
type HookCall = (Instant, Instant);

/// The calls of the slow hook for F24, and whether it holds the key back.
static SLOW_CALLS: Mutex<(bool, Vec<HookCall>)> = Mutex::new((false, Vec::new()));
/// Longer than Windows needs to tell of a key, shorter than its limit for a hook.
const SLOW_HOOK: Duration = Duration::from_millis(100);

unsafe extern "system" fn on_slow_key(code: i32, wparam: usize, lparam: isize) -> isize {
    if code == HC_ACTION && (*(lparam as *const KeyboardHookInfo)).code == u32::from(F24) {
        let begin = Instant::now();
        std::thread::sleep(SLOW_HOOK);
        if let Ok(mut calls) = SLOW_CALLS.lock() {
            calls.1.push((begin, Instant::now()));
            if calls.0 {
                return 1;
            }
        }
    }
    CallNextHookEx(0, code, wparam, lparam)
}

/// Presses F24 while a hook takes its time. The answer has the calls of the hook and the times when Raw Input told of the key.
fn order_of_f24(is_blocked: bool) -> Result<(Vec<HookCall>, Vec<Instant>), String> {
    *SLOW_CALLS.lock().map_err(|_| "the list of the calls is broken")? = (is_blocked, Vec::new());
    let (sender, ready) = mpsc::channel();
    let raw = std::thread::spawn(move || crate::device_input::times_of_key(F24, sender, Duration::from_millis(900)));
    let is_ready = ready.recv().is_ok();
    let hook = Witness::start_with(on_slow_key)?;
    if is_ready {
        tap_unmarked(Key::from_name("F24").ok_or("the core has no F24")?)?;
    }
    let times = raw.join().map_err(|_| "the thread of Raw Input ended")??;
    drop(hook);
    let calls = SLOW_CALLS.lock().map_err(|_| "the list of the calls is broken")?.1.clone();
    Ok((calls, times))
}

/// Why Haribol cannot block the keys of one device with a hook: the hook must decide before Windows tells which device sent the key.
fn check_order(lines: &mut Vec<String>) -> bool {
    let mut passed = true;
    match order_of_f24(false) {
        Ok((calls, times)) => {
            let is_after = calls.len() == 2 && times.len() == 2 && calls.iter().zip(&times).all(|((_, end), time)| time >= end);
            let waits: Vec<_> = calls.iter().zip(&times).map(|((begin, _), time)| time.saturating_duration_since(*begin)).collect();
            passed &= check(lines, "order: Raw Input tells of a key only after the hook let it pass", is_after, format!("{} calls of the hook, {} of Raw Input, after {waits:?}", calls.len(), times.len()));
        }
        Err(problem) => passed &= check(lines, "order", false, problem),
    }
    match order_of_f24(true) {
        Ok((calls, times)) => passed &= check(lines, "order: Raw Input never tells of a key that the hook holds back", calls.len() == 2 && times.is_empty(), format!("{} calls of the hook, {} of Raw Input", calls.len(), times.len())),
        Err(problem) => passed &= check(lines, "order", false, problem),
    }
    passed
}

fn check(lines: &mut Vec<String>, name: &str, passed: bool, details: String) -> bool {
    lines.push(format!("{} {name}{}", if passed { "ok  " } else { "FAIL" }, if passed { String::new() } else { format!(": {details}") }));
    passed
}

/// Reads the list of the devices and the format of their reports. It reads no reports, sends nothing to a device and changes no mode.
pub fn run_devices() -> (Vec<String>, bool) {
    list_devices()
}

/// Lists the installed voices and speaks invented words with the volume 0, so nobody hears it. A computer without voices gets a line and no failure.
pub fn run_speech() -> (Vec<String>, bool) {
    use crate::speaker::{SpeechEvent, SystemSpeaker};
    use haribol_core::speech::{split_by_language, Language, Phrase, Speaker, SpeechSettings};
    let mut lines = Vec::new();
    let (events, receiver) = mpsc::channel();
    let speaker = SystemSpeaker::start(move |event| {
        let _ = events.send(match event {
            SpeechEvent::Voices => "voices".to_string(),
            SpeechEvent::Problem(problem) => problem,
        });
    });
    speaker.voices();
    let answer = receiver.recv_timeout(Duration::from_secs(20)).unwrap_or_else(|_| "no answer in 20 s".to_string());
    let voices = speaker.voices();
    lines.extend(voices.iter().map(|voice| format!("     {} ({})", voice.name, voice.language)));
    let mut passed = check(&mut lines, "speech: the engine starts and lists its voices", answer == "voices" && speaker.is_available(), answer);
    if voices.is_empty() || !passed {
        return (lines, passed);
    }
    let phrase = || Phrase { parts: split_by_language("one два 三 four", Language::Russian), settings: SpeechSettings { volume: 0, rate: 300, ..SpeechSettings::read(|_| None) } };
    // Each new phrase stops the old one. Without the drop of old phrases this takes much longer.
    let started = Instant::now();
    (0..20).for_each(|_| speaker.speak(phrase()));
    let asked = started.elapsed();
    speaker.stop();
    speaker.speak(phrase());
    let missing: Vec<String> = Language::ALL.into_iter().filter(|language| !voices.iter().any(|voice| voice.speaks(*language))).map(|language| language.code().to_string()).collect();
    let mut problems = Vec::new();
    while let Ok(problem) = receiver.recv_timeout(Duration::from_secs(3)) {
        problems.push(problem);
    }
    passed &= check(&mut lines, "speech: the caller does not wait", asked < Duration::from_millis(50), format!("{asked:?}"));
    passed &= check(&mut lines, "speech: many phrases without sound, and one sentence for each language without a voice", speaker.is_available() && problems.len() == missing.len(), format!("no voice for {missing:?}, told: {problems:?}"));
    (lines, passed)
}

fn list_devices() -> (Vec<String>, bool) {
    let mut lines = Vec::new();
    let found = crate::device_input::count_devices();
    let passed = check(&mut lines, "devices: the inputs and the formats of their reports", found.as_ref().is_ok_and(|(count, _)| *count > 0), format!("{found:?}"));
    if let Ok((count, known)) = found {
        lines.push(format!("     {count} inputs, {known} with a known physical device"));
    }
    (lines, passed)
}

/// Returns the report lines and true when every check passed.
pub fn run_input() -> (Vec<String>, bool) {
    let mut lines = Vec::new();
    let mut passed = true;
    match press_f24(false) {
        Ok((fired, seen)) => {
            passed &= check(&mut lines, "observe: the hotkey F24 is found once", fired == 1, format!("found {fired} times"));
            passed &= check(&mut lines, "observe: F24 reaches the programs and nothing is sent", seen == [(F24, true, false), (F24, false, false)], format!("the programs got {seen:?}"));
        }
        Err(problem) => passed &= check(&mut lines, "observe", false, problem),
    }
    match press_f24(true) {
        Ok((fired, seen)) => {
            passed &= check(&mut lines, "live: the hotkey F24 fires once", fired == 1, format!("fired {fired} times"));
            passed &= check(&mut lines, "live: press and release of F24 are held back and F23 is sent", seen == [(F23, true, true), (F23, false, true)], format!("the programs got {seen:?}"));
        }
        Err(problem) => passed &= check(&mut lines, "live", false, problem),
    }
    passed &= check_order(&mut lines);
    passed &= check_own_keys(&mut lines);
    // No device has this number, so the measurement must start, end and show no key.
    let quiet = crate::device_order::measure("FFFF:FFFF", Duration::from_millis(300));
    passed &= check(&mut lines, "order: the measurement for one device shows nothing of the others", quiet.as_ref().is_ok_and(|report| report.len() == 2 && report.iter().all(|line| line.contains(": 0 seen"))), format!("{quiet:?}"));
    (lines, passed)
}

#[link(name = "user32")]
extern "system" {
    fn SendNotifyMessageW(hwnd: isize, message: u32, wparam: usize, lparam: isize) -> i32;
}

/// Chooses line 3 of each menu of the tray without showing it: Exit in the menu of Haribol, workspace 3 in the menu of the workspaces.
fn third_line(_: isize, menu: isize) -> usize {
    let count = unsafe { crate::tray_icon::GetMenuItemCount(menu) };
    unsafe { crate::tray_icon::DestroyMenu(menu) };
    if count > 3 { 3 } else { 0 }
}

/// Sends clicks to both icons in the way of Explorer: to the window itself and not into its queue. The menus do not show, and nothing but this check gets the answers.
fn check_icon_clicks(lines: &mut Vec<String>, assets: std::path::PathBuf) -> bool {
    use crate::app_icon::{AppIcon, AppIconEvent};
    use crate::tray_icon::{TrayEvent, TrayIcon, ICON_MESSAGE};
    const LEFT_DOWN: isize = 0x201;
    const LEFT_UP: isize = 0x202;
    const LEFT_DOUBLE: isize = 0x203;
    const RIGHT_UP: isize = 0x205;
    let (sender, events) = mpsc::channel();
    // The next event of an icon. A single click waits for a second one, so this waits longer than a double click takes.
    let answer = |window: isize, clicks: &[isize]| {
        for click in clicks {
            unsafe { SendNotifyMessageW(window, ICON_MESSAGE, 1, *click) };
        }
        events.recv_timeout(Duration::from_secs(2)).ok()
    };
    let icon_of = |is_live: bool| AppIcon::start_with(sender.clone(), assets.clone(), &[], haribol_core::tray_clicks::read(&haribol_core::config::Ini::parse("")), is_live, third_line);
    let action = |name: &str| Some(InputMessage::AppIcon(AppIconEvent::Action(name.to_string())));
    let exit = Some(InputMessage::AppIcon(AppIconEvent::Exit));
    let mut passed = true;
    let found = icon_of(true).map(|icon| [answer(icon.window, &[LEFT_DOWN, LEFT_UP]), answer(icon.window, &[LEFT_DOWN, LEFT_UP, LEFT_DOUBLE, LEFT_UP]), answer(icon.window, &[RIGHT_UP])]);
    passed &= check(lines, "tray: a click, a double click and the menu of Haribol arrive", found == Ok([action("overview"), action("settings"), exit.clone()]), format!("{found:?}"));
    let found = icon_of(false).map(|icon| [answer(icon.window, &[LEFT_DOWN, LEFT_UP]), answer(icon.window, &[RIGHT_UP])]);
    passed &= check(lines, "tray: without --live both buttons open the menu with Exit", found == Ok([exit.clone(), exit]), format!("{found:?}"));
    let found = TrayIcon::start_with(sender.clone(), third_line).map(|icon| [answer(icon.window, &[LEFT_DOWN, LEFT_UP]), answer(icon.window, &[RIGHT_UP])]);
    passed &= check(lines, "tray: a click and the menu of the workspaces arrive", found == Ok([Some(InputMessage::Tray(TrayEvent::Overview)), Some(InputMessage::Tray(TrayEvent::Switch(3)))]), format!("{found:?}"));
    passed
}

/// Handles the messages of this thread until the condition is true, at most one second.
fn wait_until(condition: impl Fn() -> bool) -> bool {
    let deadline = Instant::now() + Duration::from_secs(1);
    loop {
        unsafe {
            let mut message = Message::default();
            while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                DispatchMessageW(&message);
            }
        }
        if condition() {
            return true;
        }
        if Instant::now() >= deadline {
            return false;
        }
        std::thread::sleep(Duration::from_millis(5));
    }
}

/// A control that always gives the test window and one fixed pointer place, with the real changes of Windows.
/// The pointer is fixed because the user can move the mouse during the check.
struct OneWindow {
    window: WindowId,
    pointer: Option<(i32, i32)>,
}

impl WindowControl for OneWindow {
    fn active(&self) -> Option<WindowId> {
        Some(self.window)
    }
    fn under_cursor(&self) -> Option<WindowId> {
        Some(self.window)
    }
    fn class_name(&self, id: WindowId) -> String {
        WindowsControl.class_name(id)
    }
    fn is_maximized(&self, id: WindowId) -> bool {
        WindowsControl.is_maximized(id)
    }
    fn is_topmost(&self, id: WindowId) -> bool {
        WindowsControl.is_topmost(id)
    }
    fn minimize(&self, id: WindowId) -> Result<(), String> {
        WindowsControl.minimize(id)
    }
    fn maximize(&self, id: WindowId) -> Result<(), String> {
        WindowsControl.maximize(id)
    }
    fn restore(&self, id: WindowId) -> Result<(), String> {
        WindowsControl.restore(id)
    }
    fn close(&self, id: WindowId) -> Result<(), String> {
        WindowsControl.close(id)
    }
    fn set_topmost(&self, id: WindowId, topmost: bool) -> Result<(), String> {
        WindowsControl.set_topmost(id, topmost)
    }
    fn opacity(&self, id: WindowId) -> Option<u8> {
        WindowsControl.opacity(id)
    }
    fn set_opacity(&self, id: WindowId, opacity: Option<u8>) -> Result<(), String> {
        WindowsControl.set_opacity(id, opacity)
    }
    fn has_caption(&self, id: WindowId) -> bool {
        WindowsControl.has_caption(id)
    }
    fn set_caption(&self, id: WindowId, caption: bool) -> Result<(), String> {
        WindowsControl.set_caption(id, caption)
    }
    fn has_size_border(&self, id: WindowId) -> bool {
        WindowsControl.has_size_border(id)
    }
    fn set_size_border(&self, id: WindowId, size_border: bool) -> Result<(), String> {
        WindowsControl.set_size_border(id, size_border)
    }
    fn pointer_below_top(&self, id: WindowId) -> Option<i32> {
        WindowsControl.pointer_below_top(id)
    }
    fn pointer(&self) -> Option<(i32, i32)> {
        self.pointer
    }
    fn frame(&self, id: WindowId) -> Option<Rect> {
        WindowsControl.frame(id)
    }
    fn normal_frame(&self, id: WindowId) -> Option<Rect> {
        WindowsControl.normal_frame(id)
    }
    fn set_frame(&self, id: WindowId, frame: Rect) -> Result<(), String> {
        WindowsControl.set_frame(id, frame)
    }
    fn min_size(&self, id: WindowId) -> (i32, i32) {
        WindowsControl.min_size(id)
    }
}

/// Drags the test window without real input: the engine gets a press of F24 as the hotkey key, and the pointer places are given by hand.
fn check_drag(lines: &mut Vec<String>, window: WindowId) -> bool {
    struct NoWatch;
    impl haribol_core::drag::PointerWatch for NoWatch {
        fn set(&self, _wanted: bool) {}
    }
    let (Some(key), Some(pointer)) = (Key::from_name("F24"), WindowsControl.pointer()) else {
        return check(lines, "drag: read the pointer", false, "Windows did not tell the place of the pointer".to_string());
    };
    let engine = SharedEngine::default();
    let controller = DragController::new(Rc::new(OneWindow { window, pointer: Some(pointer) }),engine.clone(), Rc::new(NoWatch), Default::default());
    let trigger = Trigger { key: Some(key), hotkey_text: "F24".to_string() };
    let frame_is = |wanted: Option<Rect>| wait_until(|| wanted.is_some() && WindowsControl.frame(window) == wanted);
    let before = WindowsControl.frame(window);
    let moved_by = |frame: Option<Rect>, x: i32, y: i32, width: i32, height: i32| frame.map(|frame| Rect { left: frame.left + x, top: frame.top + y, width: frame.width + width, height: frame.height + height });
    let mut passed = true;

    haribol_core::runtime::lock(&engine).on_event(KeyEvent::press(key));
    let started = controller.start(DragKind::Move, &trigger);
    let _ = controller.on_pointer((pointer.0 + 40, pointer.1 + 30));
    passed &= check(lines, "drag: a move follows the pointer", started == Ok(true) && frame_is(moved_by(before, 40, 30, 0, 0)), format!("start answered {started:?}, the frame is {:?}, before it was {before:?}", WindowsControl.frame(window)));
    let _ = controller.finish(true);
    passed &= check(lines, "drag: a cancel puts the window back", frame_is(before), format!("the frame is {:?}, before it was {before:?}", WindowsControl.frame(window)));

    // The window is not under the pointer, so the pointer is right of and below its middle: the right and bottom edges move.
    let started = controller.start(DragKind::Resize, &trigger);
    let _ = controller.on_pointer((pointer.0 + 50, pointer.1 + 20));
    let wanted = expected_resize(before, pointer, 50, 20);
    passed &= check(lines, "drag: a resize moves the nearest corner", started == Ok(true) && frame_is(wanted), format!("start answered {started:?}, the frame is {:?}, wanted {wanted:?}", WindowsControl.frame(window)));
    let _ = controller.finish(true);
    passed &= check(lines, "drag: a cancel of the resize puts the window back", frame_is(before), format!("the frame is {:?}, before it was {before:?}", WindowsControl.frame(window)));
    passed
}

/// Checks the dialog of `ShowResizeWindowDialog` on the test window. The dialog does not take the focus here.
fn check_resize_dialog(lines: &mut Vec<String>, window: WindowId) -> bool {
    let dialog = crate::resize_dialog::ResizeDialog::without_focus();
    let settings = || haribol_core::resize_dialog::ResizeSettings::read(|_| None);
    let before = WindowsControl.frame(window);
    let is_open = dialog.toggle(Some(window), settings()) && wait_until(|| dialog.window().is_some());
    dialog.press(Some((400, 260)));
    let is_new_size = wait_until(|| WindowsControl.frame(window).is_some_and(|frame| (frame.width, frame.height) == (400, 260)));
    dialog.press(None);
    let is_back = wait_until(|| dialog.window().is_none() && WindowsControl.frame(window) == before);
    let opens_again = dialog.toggle(Some(window), settings()) && wait_until(|| dialog.window().is_some());
    let closes = dialog.toggle(None, settings()) && wait_until(|| dialog.window().is_none());
    check(lines, "resize dialog: Apply gives the size, Revert takes it back, and the action closes the dialog", is_open && is_new_size && is_back && opens_again && closes, format!("open {is_open}, new size {is_new_size}, back {is_back}, open again {opens_again}, closed {closes}; the frame is {:?}, before it was {before:?}", WindowsControl.frame(window)))
}

/// Checks the Windows part of Workspaces on the test window only. The list of the windows of the user is read but no window of the user is moved.
fn check_workspaces(lines: &mut Vec<String>, window: WindowId) -> bool {
    let windows = WindowsWorkspaceWindows::default();
    let before = read_window(window);
    let mut passed = check(lines, "workspaces: the test window is read at its place", !before.away && WindowsControl.frame(window) == Some(before.frame), format!("{before:?}"));
    windows.hide(&before);
    let away_frame = Rect { left: before.frame.left + AWAY, ..before.frame };
    let is_away = wait_until(|| WindowsControl.frame(window) == Some(away_frame));
    let hidden = read_window(window);
    passed &= check(lines, "workspaces: a hidden window is away and keeps the frame that the user knows", is_away && hidden.away && hidden.frame == before.frame, format!("the frame is {:?}, read as {hidden:?}", WindowsControl.frame(window)));
    windows.show(&hidden, false);
    passed &= check(lines, "workspaces: a shown window is back", wait_until(|| WindowsControl.frame(window) == Some(before.frame)), format!("the frame is {:?}", WindowsControl.frame(window)));
    let monitors = windows.monitors();
    passed &= check(lines, "workspaces: the monitors are known and one is the primary", monitors.iter().filter(|monitor| monitor.primary).count() == 1 && monitors.iter().all(|monitor| !monitor.name.is_empty() && monitor.work_area.width > 0), format!("{monitors:?}"));
    let app = windows.app_of(window).to_lowercase();
    passed &= check(lines, "workspaces: the program and the class of a window are known", app.ends_with(".exe|static"), app.clone());
    let own_process = windows.process_of(window);
    let list = windows.list();
    passed &= check(lines, "workspaces: the list has windows and none of this program", !list.is_empty() && list.iter().all(|listed| windows.process_of(listed.id) != own_process), format!("{} windows", list.len()));
    passed
}

/// The word that makes the self test the program that checks "copy" of the clipboard panel. It runs in a window station of its own, which has its own clipboard: the clipboard of the user never changes.
pub const CLIPBOARD_STATION: &str = "clipboard-station";

mod station_api {
    use std::ffi::c_void;

    #[repr(C)]
    pub struct StartupInfo {
        pub size: u32,
        pub reserved: *const u16,
        pub desktop: *const u16,
        pub title: *const u16,
        pub numbers: [u32; 7],
        pub flags: u32,
        pub show: u16,
        pub reserved_size: u16,
        pub reserved_bytes: *const u8,
        pub handles: [isize; 3],
    }

    #[repr(C)]
    #[derive(Default)]
    pub struct ProcessInfo {
        pub process: isize,
        pub thread: isize,
        pub process_id: u32,
        pub thread_id: u32,
    }

    #[link(name = "user32")]
    extern "system" {
        pub fn CreateWindowStationW(name: *const u16, flags: u32, access: u32, security: *const c_void) -> isize;
        pub fn CreateDesktopW(name: *const u16, device: *const u16, mode: *const c_void, flags: u32, access: u32, security: *const c_void) -> isize;
        pub fn CloseWindowStation(station: isize) -> i32;
        pub fn CloseDesktop(desktop: isize) -> i32;
        pub fn GetProcessWindowStation() -> isize;
        pub fn SetProcessWindowStation(station: isize) -> i32;
        pub fn GetOpenClipboardWindow() -> isize;
        pub fn GetUserObjectInformationW(object: isize, index: i32, info: *mut u16, length: u32, needed: *mut u32) -> i32;
    }

    // launch.rs has the same function with its own types of the same form.
    #[allow(clashing_extern_declarations)]
    #[link(name = "kernel32")]
    extern "system" {
        pub fn CreateProcessW(application: *const u16, command: *mut u16, process_security: *const c_void, thread_security: *const c_void, inherits: i32, flags: u32, environment: *const c_void, folder: *const u16, startup: *const StartupInfo, info: *mut ProcessInfo) -> i32;
        pub fn WaitForSingleObject(handle: isize, milliseconds: u32) -> u32;
        pub fn TerminateProcess(process: isize, code: u32) -> i32;
        pub fn CloseHandle(handle: isize) -> i32;
        pub fn GetLastError() -> u32;
    }
}

/// The name of the window station of this process.
fn station_name() -> String {
    object_name(unsafe { station_api::GetProcessWindowStation() })
}

/// The name of a window station or a desktop.
fn object_name(object: isize) -> String {
    let mut name = [0u16; 128];
    let mut needed = 0;
    unsafe { station_api::GetUserObjectInformationW(object, 2, name.as_mut_ptr(), 256, &mut needed) };
    String::from_utf16_lossy(&name[..name.iter().position(|unit| *unit == 0).unwrap_or(0)])
}

/// Runs in the window station of the check, with a fake history in `folder`: two copies of another program, then "copy" of the first entry as the panel sends it. Writes the text on the clipboard after it to `result_file`.
pub fn run_clipboard_station(words: &[String]) {
    use station_api::GetOpenClipboardWindow;
    let [result_file, folder] = words else { return };
    let answer = |text: String| {
        let _ = std::fs::write(result_file, text);
    };
    // Never the clipboard of the user.
    if station_name().eq_ignore_ascii_case("WinSta0") || station_name().is_empty() {
        return answer(format!("not in an own window station: {}", station_name()));
    }
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    // HWND_MESSAGE: a window that never shows. It is the other program that copies.
    let writer = unsafe { CreateWindowExW(0, wide("STATIC").as_ptr(), std::ptr::null(), 0, 0, 0, 0, 0, -3, 0, 0, std::ptr::null()) };
    let put_text = |text: &str| -> Result<(), String> {
        crate::text_selection::open(writer)?;
        let bytes: Vec<u8> = text.encode_utf16().flat_map(u16::to_le_bytes).chain([0, 0]).collect();
        unsafe { crate::text_selection::EmptyClipboard() };
        let result = crate::text_selection::put(crate::text_selection::CF_UNICODETEXT, &bytes);
        unsafe { crate::text_selection::CloseClipboard() };
        result
    };
    // The copies for picture editors go to the temporary folder: here the folder of the check, not the one of the running Haribol.
    std::env::set_var("TMP", folder);
    std::env::set_var("TEMP", folder);
    let settings = haribol_core::clipboard::ClipboardSettings::read(|_| None);
    let (messages, _ignored) = mpsc::channel();
    let start = crate::clipboard::ClipboardStart { settings, config_path: String::new(), folder: std::path::PathBuf::from(folder), places: None };
    let history = crate::clipboard::WindowsClipboardHistory::start(start, messages);
    // The writer reads its messages while it waits: a new owner of the clipboard tells the old one with a sent message (WM_DESTROYCLIPBOARD), and a writer that only slept held the copy of Haribol back.
    let pause = || {
        let started = Instant::now();
        while started.elapsed() < Duration::from_millis(400) {
            let mut message = Message::default();
            while unsafe { PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) } != 0 {
                unsafe { DispatchMessageW(&message) };
            }
            std::thread::sleep(Duration::from_millis(10));
        }
    };
    let copied = put_text("first fake entry").and_then(|()| {
        pause();
        put_text("second fake entry")
    });
    if let Err(problem) = copied {
        return answer(format!("the fake copies failed: {problem}"));
    }
    pause();
    let before = crate::text_selection::read_text().map(Option::unwrap_or_default).unwrap_or_else(|problem| format!("unreadable: {problem}, open by {}", unsafe { GetOpenClipboardWindow() }));
    let _ = history.sender().send(haribol_core::clipboard_host::ClipboardEvent::Message(r#"{"type":"copy","id":"c1"}"#.to_string()));
    pause();
    let text = crate::text_selection::read_text().map(Option::unwrap_or_default).unwrap_or_else(|problem| format!("unreadable: {problem}, open by {} (writer {writer})", unsafe { GetOpenClipboardWindow() }));
    drop(history);
    answer(format!("before {before}, copied {text}"));
}

/// "Copy" of the clipboard panel puts the entry on the clipboard of Windows: the listener, the host with a fake history, the message of the page and the clipboard. In a window station of its own.
fn check_clipboard_copy(lines: &mut Vec<String>) -> bool {
    use station_api::*;
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let id = std::process::id();
    let (folder, result_file) = (std::env::temp_dir().join(format!("haribol-selftest-clipboard-{id}")), std::env::temp_dir().join(format!("haribol-selftest-clipboard-{id}.txt")));
    let _ = std::fs::create_dir_all(&folder);
    // WINSTA_ALL_ACCESS; the desktop is made in the station, so this process goes there for a moment.
    // Without a name: Windows gives one from the logon session, and a user without administrator rights may only do so.
    let station = unsafe { CreateWindowStationW(std::ptr::null(), 0, 0x37F, std::ptr::null()) };
    let name = object_name(station);
    if station == 0 {
        return check(lines, "clipboard: copy of the panel puts the entry on the clipboard", false, format!("Windows made no window station: error {}", unsafe { GetLastError() }));
    }
    let own = unsafe { GetProcessWindowStation() };
    let desktop = unsafe {
        SetProcessWindowStation(station);
        // GENERIC_ALL.
        let desktop = CreateDesktopW(wide("Default").as_ptr(), std::ptr::null(), std::ptr::null(), 0, 0x1000_0000, std::ptr::null());
        SetProcessWindowStation(own);
        desktop
    };
    let program = std::env::current_exe().unwrap_or_default();
    let mut command = wide(&format!("\"{}\" {CLIPBOARD_STATION} \"{}\" \"{}\"", program.display(), result_file.display(), folder.display()));
    let place = wide(&format!("{name}\\Default"));
    let startup = StartupInfo { size: std::mem::size_of::<StartupInfo>() as u32, reserved: std::ptr::null(), desktop: place.as_ptr(), title: std::ptr::null(), numbers: [0; 7], flags: 0, show: 0, reserved_size: 0, reserved_bytes: std::ptr::null(), handles: [0; 3] };
    let mut info = ProcessInfo::default();
    // CREATE_NO_WINDOW.
    let is_started = desktop != 0 && unsafe { CreateProcessW(std::ptr::null(), command.as_mut_ptr(), std::ptr::null(), std::ptr::null(), 0, 0x0800_0000, std::ptr::null(), std::ptr::null(), &startup, &mut info) } != 0;
    if is_started {
        unsafe {
            if WaitForSingleObject(info.process, 30_000) != 0 {
                TerminateProcess(info.process, 1);
            }
            CloseHandle(info.thread);
            CloseHandle(info.process);
        }
    }
    let result = std::fs::read_to_string(&result_file).unwrap_or_else(|_| "no answer".to_string());
    let _ = std::fs::remove_file(&result_file);
    let _ = std::fs::remove_dir_all(&folder);
    unsafe {
        if desktop != 0 {
            CloseDesktop(desktop);
        }
        CloseWindowStation(station);
    }
    check(lines, "clipboard: copy of the panel puts the entry on the clipboard (own window station, fake entries)", is_started && result == "before second fake entry, copied first fake entry", if is_started { result } else { "the test program did not start in the window station".to_string() })
}

/// The word that makes the self test the program that the guard check ends by force.
pub const VICTIM: &str = "guard-victim";

/// Does with two windows of the self test what Haribol does with hidden windows, and then waits for its end. Words: the window of another workspace, the stashed window, the log file, and `clean` for an end with notice.
pub fn run_victim(words: &[String]) {
    let [away, stashed, log_file, end] = words else { return };
    let (Ok(away), Ok(stashed)) = (away.parse::<WindowId>(), stashed.parse::<WindowId>()) else { return };
    crate::guard::start(std::path::Path::new(log_file), Some(away));
    WindowsWorkspaceWindows::default().hide(&read_window(away));
    crate::guard::note(stashed);
    let _ = WindowsControl.set_opacity(stashed, Some(0));
    unsafe { SetWindowPos(stashed as crate::api::Hwnd, 0, -5000, 100, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE) };
    if end == "tree" {
        // As the stash keeps a window that waits. 6: SW_MINIMIZE.
        unsafe { ShowWindowAsync(stashed as crate::api::Hwnd, 6) };
    }
    if end == "clean" {
        crate::guard::finish();
    }
    println!("ready");
    std::thread::sleep(Duration::from_secs(20));
}

/// The guard brings the windows back after a forced end, also when the whole process tree ends, and does nothing after an end with notice. Only two own windows take part.
fn check_guard(lines: &mut Vec<String>) -> bool {
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let make = |left: i32| unsafe {
        let hwnd = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, wide("STATIC").as_ptr(), wide("Haribol self test guard").as_ptr(), WS_OVERLAPPEDWINDOW, left, 160, 240, 160, 0, 0, 0, std::ptr::null());
        ShowWindowAsync(hwnd, SW_SHOWNOACTIVATE);
        hwnd as WindowId
    };
    let (away, stashed) = (make(160), make(440));
    let log_file = std::env::temp_dir().join(format!("haribol-selftest-guard-{}.log", std::process::id()));
    let state = || (WindowsControl.frame(away), WindowsControl.frame(stashed), WindowsControl.opacity(stashed));
    wait_until(|| unsafe { IsWindowVisible(stashed as crate::api::Hwnd) } != 0);
    let before = state();
    let wait_long = |condition: &dyn Fn() -> bool| (0..5).any(|_| wait_until(condition));
    let mut passed = true;
    for (end, name) in [("kill", "the windows come back after a forced end"), ("tree", "the windows, one of them minimized, come back after a forced end of the whole process tree"), ("clean", "an end with notice changes nothing")] {
        let started = std::env::current_exe().and_then(|program| std::process::Command::new(program).args([VICTIM, &away.to_string(), &stashed.to_string(), &log_file.to_string_lossy(), end]).stdout(std::process::Stdio::piped()).spawn());
        let Ok(mut victim) = started else {
            passed &= check(lines, &format!("guard: {name}"), false, "the test program did not start".to_string());
            continue;
        };
        let (sender, ready) = mpsc::channel();
        let output = victim.stdout.take();
        std::thread::spawn(move || {
            let mut line = String::new();
            let _ = output.map(|output| std::io::BufRead::read_line(&mut std::io::BufReader::new(output), &mut line));
            let _ = sender.send(line);
        });
        let is_ready = wait_long(&|| ready.try_recv().is_ok_and(|line| line.trim() == "ready"));
        let is_hidden = |state: (Option<Rect>, Option<Rect>, Option<u8>)| state.0.is_some_and(|frame| frame.left > AWAY / 2) && (if end == "tree" { unsafe { IsIconic(stashed as crate::api::Hwnd) != 0 } } else { state.1.is_some_and(|frame| frame.left == -5000) }) && state.2 == Some(0);
        let was_hidden = wait_until(|| is_hidden(state()));
        if end == "tree" {
            let _ = std::process::Command::new("taskkill.exe").args(["/PID", &victim.id().to_string(), "/T", "/F"]).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).status();
        }
        let _ = victim.kill();
        let _ = victim.wait();
        let ended = Instant::now();
        let is_good = if end == "clean" {
            // Longer than the guard needs in the other two cases.
            !wait_until(|| !is_hidden(state()))
        } else {
            wait_long(&|| state() == before)
        };
        passed &= check(lines, &format!("guard: {name}"), is_ready && was_hidden && is_good, format!("ready {is_ready}, hidden {was_hidden}, before {before:?}, now {:?}", state()));
        if end != "clean" && is_good {
            lines.push(format!("     it took {} ms", ended.elapsed().as_millis()));
        }
    }
    let reports = || std::fs::read_to_string(&log_file).unwrap_or_default().lines().filter(|line| line.contains("1 windows of workspaces and 1 stashed windows came back")).count();
    passed &= check(lines, "guard: it writes what it did", wait_long(&|| reports() == 2), format!("{:?}", std::fs::read_to_string(&log_file)));
    let _ = std::fs::remove_file(log_file);
    unsafe {
        DestroyWindow(away as crate::api::Hwnd);
        DestroyWindow(stashed as crate::api::Hwnd);
    }
    passed
}

/// The visible windows of this program with the class STATIC.
fn own_visible_windows() -> Vec<crate::api::Hwnd> {
    crate::list_windows().into_iter().filter(|id| crate::workspace_windows::process_of(*id as crate::api::Hwnd) == std::process::id() && WindowsControl.class_name(*id).eq_ignore_ascii_case("static")).map(|id| id as crate::api::Hwnd).filter(|hwnd| unsafe { IsWindowVisible(*hwnd) } != 0).collect()
}

/// Gives the test window a border that Haribol draws. A second own window covers the test window for a moment: the border must not bring its window to the front.
fn check_border(lines: &mut Vec<String>, window: WindowId) -> bool {
    if crate::window_control::set_system_border(window, None) {
        lines.push("     Windows draws the window borders itself here, so the check of the own border did not run".to_string());
        return true;
    }
    let hwnd = window as crate::api::Hwnd;
    let look = haribol_core::border::BorderLook::default();
    let borders = crate::border_window::OwnBorderWindows::start(look);
    let border = || own_visible_windows().into_iter().find(|own| unsafe { GetWindow(*own, GW_OWNER) } == hwnd);
    let is_around = || {
        let (Some(border), Some(frame)) = (border(), haribol_core::WindowReader::read_window(&crate::WindowsReader, window).and_then(|state| state.frame)) else { return false };
        let mut rect = NativeRect::default();
        unsafe { GetWindowRect(border, &mut rect) };
        (rect.left, rect.top, rect.right, rect.bottom) == (frame.left - look.thickness, frame.top - look.thickness, frame.left + frame.width + look.thickness, frame.top + frame.height + look.thickness)
    };
    WindowsControl.set_border_color(window, Some(0x2080DD));
    let mut passed = check(lines, "border: an own border shows around the window", wait_until(is_around), format!("the border window is {:?}", border()));

    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let cover = unsafe { CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, wide("STATIC").as_ptr(), wide("Haribol self test cover").as_ptr(), WS_OVERLAPPEDWINDOW, 140, 140, 320, 200, 0, 0, 0, std::ptr::null()) };
    // After the keys of the key check Windows opens a new window of this process below the others, so the test window goes below the cover.
    unsafe {
        ShowWindowAsync(cover, SW_SHOWNOACTIVATE);
        crate::window_api::SetWindowPos(hwnd, cover, 0, 0, 0, 0, crate::window_api::SWP_NOMOVE | crate::window_api::SWP_NOSIZE | crate::window_api::SWP_NOACTIVATE);
    }
    let is_cover_above = || {
        let order = crate::list_windows();
        let place_of = |wanted: crate::api::Hwnd| order.iter().position(|id| *id as crate::api::Hwnd == wanted);
        let (cover_place, border_place, window_place) = (place_of(cover), border().and_then(place_of), place_of(hwnd));
        cover_place.is_some() && cover_place < border_place && border_place < window_place
    };
    let was_above = wait_until(is_cover_above);
    let before = WindowsControl.frame(window);
    let moved = before.map(|frame| Rect { left: frame.left + 60, top: frame.top + 40, ..frame });
    let is_moved = moved.is_some_and(|frame| WindowsControl.set_frame(window, frame).is_ok()) && wait_until(|| WindowsControl.frame(window) == moved);
    // The border hides at the move and comes back when the window rests.
    let is_hidden = wait_until(|| border().is_none());
    passed &= check(lines, "border: the border hides in a move and comes back around the window", is_moved && is_hidden && wait_until(is_around), format!("moved {is_moved}, hidden {is_hidden}, the border window is {:?}", border()));
    passed &= check(lines, "border: the border stays below a window that covers its window", was_above && is_cover_above(), format!("before the move it was right: {was_above}"));
    unsafe { DestroyWindow(cover) };

    WindowsControl.set_border_color(window, None);
    passed &= check(lines, "border: the border goes away", wait_until(|| border().is_none()), format!("the border window is {:?}", border()));
    drop(borders);
    if let Some(frame) = before {
        let _ = WindowsControl.set_frame(window, frame);
        wait_until(|| WindowsControl.frame(window) == before);
    }
    passed
}

/// Shows a tip near the pointer for a moment and reads the keyboard layouts. The tip takes no clicks and no focus.
/// Selects a region of the screen without real input: the window of the selection gets the mouse messages by post, and it does not take the focus. The screen is a little dark for a moment.
fn check_region(lines: &mut Vec<String>) -> bool {
    const MOVE: u32 = 0x0200;
    const LEFT_DOWN: u32 = 0x0201;
    const LEFT_UP: u32 = 0x0202;
    const RIGHT_UP: u32 = 0x0205;
    use crate::region_select::{screen_parts, select, ScreenFrame};
    let Some(frame) = ScreenFrame::capture().map(std::sync::Arc::new) else {
        return check(lines, "region: take the picture of all monitors", false, "Windows gave no picture".to_string());
    };
    let (bounds, (parts, _active)) = (frame.bounds, screen_parts(frame.bounds));
    // The pointer goes from the first place to the second one, in the places of the window, and the last message ends the selection.
    let drag = |from: (i32, i32), to: (i32, i32), end: u32| {
        let (started, window) = mpsc::channel();
        let (frame, parts) = (frame.clone(), parts.clone());
        let thread = std::thread::spawn(move || select(&frame, &parts, Some(&started), false));
        let place = |at: (i32, i32)| (at.1 as isize) << 16 | at.0 as isize;
        let hwnd = window.recv_timeout(Duration::from_secs(5)).unwrap_or(0);
        // One more message ends a selection that did not end: the check must not leave the window over the screen.
        for (message, at) in [(MOVE, place(from)), (LEFT_DOWN, place(from)), (MOVE, place(to)), (end, place(to)), (RIGHT_UP, 0)] {
            unsafe { crate::window_api::PostMessageW(hwnd, message, 0, at) };
            std::thread::sleep(Duration::from_millis(40));
        }
        (hwnd != 0, thread.join().ok().flatten())
    };
    let wanted = Rect { left: bounds.left + 40, top: bounds.top + 30, width: 100, height: 60 };
    let taken = drag((40, 30), (140, 90), LEFT_UP);
    let size = taken.1.and_then(|part| frame.part(part)).map(|picture| (picture.info.width, picture.info.height));
    let mut passed = check(lines, "region: a drag gives the rectangle and its picture", taken == (true, Some(wanted)) && size == Some((100, 60)), format!("the window opened and the rectangle: {taken:?}, the size of the picture: {size:?}"));
    // The middle of the first monitor has a window or the monitor itself under it.
    let monitor = parts.iter().find(|part| part.kind == haribol_core::clipboard_views::PartKind::Monitor).map(|part| part.rect);
    let middle = monitor.map_or((50, 50), |monitor| (monitor.left - bounds.left + monitor.width / 2, monitor.top - bounds.top + monitor.height / 2));
    let under = haribol_core::clipboard_views::part_at(&parts, (middle.0 + bounds.left, middle.1 + bounds.top));
    let clicked = drag(middle, middle, LEFT_UP);
    passed &= check(lines, "region: a click takes the window or the monitor under the pointer", monitor.is_some() && under.is_some() && clicked == (true, under), format!("{} parts, under the pointer {under:?}, the click gave {clicked:?}", parts.len()));
    let given_up = drag((40, 30), (140, 90), RIGHT_UP);
    passed &= check(lines, "region: the right button gives up", given_up == (true, None), format!("{given_up:?}"));
    passed
}

/// The colored frame of the stash moves in place of the test window, and the window comes back to its place.
fn check_stash_ghost(lines: &mut Vec<String>, window: WindowId) -> bool {
    let Some(before) = WindowsControl.frame(window) else { return check(lines, "stash: the test window has a frame", false, String::new()) };
    let result = crate::stash_window::check_ghost(window, Rect { left: before.left + 30, ..before });
    let _ = WindowsControl.set_frame(window, before);
    check(lines, "stash: a colored frame moves in place of the window", result.is_ok(), format!("{result:?}"))
}

fn check_notices(lines: &mut Vec<String>) -> bool {
    use haribol_core::notice::Notices;
    use haribol_core::text_locale::LayoutControl;
    let known = own_visible_windows();
    let is_tip_shown = || own_visible_windows().iter().any(|hwnd| !known.contains(hwnd) && unsafe { GetWindowLongPtrW(*hwnd, GWL_EXSTYLE) } & WS_EX_LAYERED != 0);
    let notices = crate::notice_window::NoticeWindows::start();
    notices.tip("Haribol self test", 300);
    let is_shown = wait_until(is_tip_shown);
    let mut passed = check(lines, "notices: a tip shows and goes away after its time", is_shown && wait_until(|| !is_tip_shown()), format!("shown {is_shown}"));
    // The posted message is a click only for this window. The pointer of the user does not move.
    let (click_sender, clicks) = std::sync::mpsc::channel();
    notices.note("Haribol self test", "A note that closes on a click", 5000, Box::new(move || {
        let _ = click_sender.send(());
    }));
    let is_shown = wait_until(is_tip_shown);
    if let Some(note) = own_visible_windows().into_iter().find(|hwnd| !known.contains(hwnd)) {
        unsafe { crate::window_api::PostMessageW(note, 0x0202, 0, 0) };
    }
    let is_clicked = clicks.recv_timeout(std::time::Duration::from_secs(2)).is_ok();
    passed &= check(lines, "notices: a click on a note runs its action and closes it", is_shown && is_clicked && wait_until(|| !is_tip_shown()), format!("shown {is_shown}, clicked {is_clicked}"));
    let bar = haribol_core::notice::Bar { percent: 60, urgency: haribol_core::notice::Urgency::Warning };
    notices.note_with_bar("Haribol self test", "A note with a bar", 700, bar);
    let is_shown = wait_until(is_tip_shown);
    passed &= check(lines, "notices: a note with a bar shows and goes away", is_shown && wait_until(|| !is_tip_shown()), format!("shown {is_shown}"));
    drop(notices);
    // It only reads. A monitor without DDC/CI and a remote desktop give a sentence for the user.
    let levels = crate::brightness::read_all();
    passed &= check(lines, "brightness: the monitors answer, or say why not", !levels.is_empty() && levels.iter().all(|(name, _)| !name.is_empty()), format!("{levels:?}"));
    let layouts = crate::layout::WindowsLayouts;
    let (current, installed) = (layouts.current(), layouts.installed());
    passed &= check(lines, "layouts: the current layout and the layouts of the user are known", current.is_some() && !installed.is_empty(), format!("current {current:?}, installed {installed:?}"));
    passed
}
/// Shows the dock for a moment with the test window as its only icon. The dock never takes the focus and changes no window.
fn check_dock(lines: &mut Vec<String>, window: WindowId) -> bool {
    let (sender, receiver) = mpsc::channel();
    let dock = match DockWindow::start(sender) {
        Ok(dock) => dock,
        Err(problem) => return check(lines, "dock: make the window", false, problem),
    };
    let monitors = WindowsWorkspaceWindows::default().monitors();
    let Some(monitor) = monitors.iter().find(|monitor| monitor.primary).cloned() else {
        return check(lines, "dock: find the primary monitor", false, format!("{monitors:?}"));
    };
    let foreground = unsafe { GetForegroundWindow() };
    let settings = Settings { auto_hide: false, ..Settings::default() };
    let entries = vec![Entry { window: Some(window), workspace: 1, request: false, minimized: false, focused: false, everywhere: false }];
    let place = Layout::new(&settings, &entries, &monitor).place;
    let scene = DockScene { active: 1, workspace_colors: Vec::new(), names: Vec::new(), desk_color: None, colors_file: std::path::PathBuf::new(), enabled: true, settings, entries, labels: vec!["Haribol self test".to_string()], monitor: Some(monitor), ..DockScene::default() };
    dock.set_scene(scene.clone());
    let hwnd = dock.window() as crate::api::Hwnd;
    let read = || {
        let mut rect = NativeRect::default();
        unsafe { GetWindowRect(hwnd, &mut rect) };
        (unsafe { IsWindowVisible(hwnd) } != 0, (rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top))
    };
    let is_shown = wait_until(|| read() == (true, place));
    let mut passed = check(lines, "dock: the dock shows at the left edge of the primary monitor", is_shown, format!("visible and place are {:?}, the place must be {place:?}. A full screen window in front keeps the dock away", read()));
    let told = receiver.try_iter().any(|message| matches!(message, InputMessage::Dock(DockEvent::Shown)));
    passed &= check(lines, "dock: the dock says that it comes and takes no focus", told && unsafe { GetForegroundWindow() } == foreground, format!("told {told}"));
    passed &= check_dock_drag(lines, &dock, &receiver, &scene);
    // The live picture of the test window inside the dock window: Windows accepts it and knows the size of its source.
    let picture = crate::thumbnail::Thumbnail::register(dock.window(), window);
    let size = picture.as_ref().map(|picture| picture.source_size());
    let is_placed = picture.as_ref().is_some_and(|picture| picture.show(Rect { left: 0, top: 0, width: 32, height: 20 }, None, 1.0) && picture.hide());
    passed &= check(lines, "pictures: Windows gives a live picture of a window", is_placed && size.is_some_and(|(width, height)| width > 0 && height > 0), format!("the size of the source is {size:?}"));
    drop(picture);
    // The standard icon of Windows as pixels and as a picture for a page. Some of its pixels are solid and some are clear.
    let pixels = crate::paint::icon_pixels(0, 32).unwrap_or_default();
    let (solid, clear) = (pixels.iter().skip(3).step_by(4).filter(|alpha| **alpha == 255).count(), pixels.iter().skip(3).step_by(4).filter(|alpha| **alpha == 0).count());
    let address = haribol_core::png::png_address(32, 32, &pixels).unwrap_or_default();
    passed &= check(lines, "pictures: an icon becomes a picture for a page", pixels.len() == 32 * 32 * 4 && solid > 20 && clear > 20 && address.starts_with("data:image/png;base64,"), format!("{} bytes, {solid} solid and {clear} clear pixels", pixels.len()));
    // The icon of the tray: an arrow to workspace 3, at the right of the map. So the right half has more of it than the left half.
    let icon = crate::tray_icon::draw(3, "2080DD", 32, false);
    let arrow = crate::paint::icon_pixels(icon, 32).unwrap_or_default();
    crate::tray_icon::destroy(icon);
    let solid_in = |columns: std::ops::Range<usize>| arrow.chunks(4).enumerate().filter(|(place, pixel)| columns.contains(&(place % 32)) && pixel[3] > 128).count();
    passed &= check(lines, "pictures: the tray icon is an arrow towards the workspace", icon != 0 && solid_in(16..32) > solid_in(0..16) + 20, format!("{} solid pixels at the left, {} at the right", solid_in(0..16), solid_in(16..32)));
    // The icon of Haribol itself is there for a moment and goes away again.
    let assets = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join("..").join("assets");
    let icon_result = crate::app_icon::AppIcon::start(std::sync::mpsc::channel().0, assets.clone(), &[], haribol_core::tray_clicks::IconActions::default(), true).map(|icon| {
        icon.set_suspended(true);
        std::thread::sleep(Duration::from_millis(300));
        icon.is_shown()
    });
    passed &= check(lines, "tray: the icon of Haribol comes and goes", icon_result == Ok(true), format!("{icon_result:?}"));
    passed &= check_icon_clicks(lines, assets);
    // The drags of the overview keep a window in the work area of its monitor.
    let (whole, work_area) = (crate::workspace_windows::WindowsWorkspaceWindows::default().work_area_at(-30000, -30000), crate::workspace_windows::WindowsWorkspaceWindows::default().work_area_at(100, 100));
    passed &= check(lines, "screens: each point has the work area of the nearest monitor", whole.is_some_and(|area| area.width > 0 && area.height > 0) && work_area.is_some_and(|area| area.width > 0 && area.height > 0), format!("{whole:?} and {work_area:?}"));
    drop(dock);
    passed &= check(lines, "dock: the dock is gone after its end", unsafe { IsWindow(hwnd) } == 0, String::new());
    passed
}

/// The clock and the tray for a moment, with a hand of its own. The window for the icons has another class than the taskbar, so no program of the user hears about it.
fn check_islands(lines: &mut Vec<String>) -> bool {
    use crate::dock_window::{Hand, TEST_HAND};
    use crate::island_window::{IslandEvent, Islands};
    use haribol_core::dock::{bounds_of, Edge};
    use haribol_core::islands::{IslandSettings, Kind, GAP};
    const CLASS: &str = "HaribolTestTray";
    const ICON_MESSAGE: u32 = 0x8052;
    const WM_LBUTTONUP: u32 = 0x0202;
    // The sizes of the tray with its default height.
    const CELL: i32 = 28;
    const PAD: i32 = 9;
    let monitors = WindowsWorkspaceWindows::default().monitors();
    let Some((area, bounds)) = monitors.iter().find(|monitor| monitor.primary).and_then(|monitor| Some((monitor.work_area, bounds_of(monitor)?))) else {
        return check(lines, "islands: find the primary monitor", false, format!("{monitors:?}"));
    };
    let hold = |hand: Option<Hand>| {
        if let Ok(mut test_hand) = TEST_HAND.lock() {
            *test_hand = hand;
        }
    };
    let hand_at = |pointer: (i32, i32), is_down: bool| hold(Some(Hand { pointer, is_down, is_escape: false }));
    let middle = (area.left + area.width / 2, area.top + area.height / 2);
    hand_at(middle, false);
    let foreground = unsafe { GetForegroundWindow() };
    let (sender, receiver) = mpsc::channel();
    // The clock at the left end, so it is not over the close button of a window of the user. An active window never hides the islands here.
    let settings = |more: &[(&str, &str)]| IslandSettings::read(|name| [("HideIslands", "never"), ("ClockPlace", "0")].iter().chain(more).find(|(known, _)| *known == name).map(|(_, text)| text.to_string()));
    let islands = match Islands::start_for(CLASS, settings(&[]), sender) {
        Ok(islands) => islands,
        Err(problem) => {
            hold(None);
            return check(lines, "islands: make the windows", false, problem);
        }
    };
    let [clock, tray, popup] = islands.windows().map(|window| window as crate::api::Hwnd);
    let frame = |hwnd: crate::api::Hwnd| {
        let mut rect = NativeRect::default();
        unsafe { GetWindowRect(hwnd, &mut rect) };
        (rect.left, rect.top, rect.right, rect.bottom)
    };
    let is_visible = |hwnd: crate::api::Hwnd| unsafe { IsWindowVisible(hwnd) } != 0;
    let post = |hwnd: crate::api::Hwnd, message: u32, point: (i32, i32)| {
        let (x, y) = (point.0 - frame(hwnd).0, point.1 - frame(hwnd).1);
        unsafe { PostMessageW(hwnd, message, 0, ((y as u16 as isize) << 16) | x as u16 as isize) };
    };
    let click = |hwnd: crate::api::Hwnd, point: (i32, i32)| {
        hand_at(point, true);
        post(hwnd, WM_LBUTTONDOWN, point);
        std::thread::sleep(Duration::from_millis(60));
        hand_at(point, false);
        post(hwnd, WM_LBUTTONUP, point);
    };
    let corner = |hwnd: crate::api::Hwnd| (frame(hwnd).0, frame(hwnd).1);
    let is_shown = wait_until(|| is_visible(clock) && is_visible(tray) && corner(clock) == (area.left + GAP, area.top + GAP) && frame(tray).2 == area.left + area.width - GAP);
    let mut passed = check(lines, "islands: the clock and the tray show at their edges and take no focus", is_shown && unsafe { GetForegroundWindow() } == foreground, format!("clock {:?}, tray {:?}. A full screen window in front keeps them away", frame(clock), frame(tray)));
    // The icon belongs to a hidden window of the self test, which gets the click.
    let owner = crate::icon_window::open_for("Haribol self test icon", ICON_MESSAGE);
    let width = || frame(tray).2 - frame(tray).0;
    let before = width();
    // The tray opens and gets wider in some steps.
    let rests = || {
        let first = frame(tray);
        std::thread::sleep(Duration::from_millis(400));
        frame(tray) == first
    };
    let add = |id: u32| crate::tray_host::send_test_icon(CLASS, owner, id, ICON_MESSAGE, "Haribol self test");
    let is_added = add(7) && wait_until(|| width() == before + CELL);
    let with_icon = width();
    let is_same = add(7) && !wait_until(|| width() != with_icon);
    passed &= check(lines, "islands: an icon of a program comes to the tray one time", owner != 0 && is_added && is_same, format!("the width was {before}, then {with_icon} and {}", width()));
    // The first cell after the arrow.
    let icon = (frame(tray).0 + PAD + CELL + CELL / 2, (frame(tray).1 + frame(tray).3) / 2);
    click(tray, icon);
    let mut told = Vec::new();
    let is_told = wait_until(crate::icon_window::has_next);
    while let Some(message) = crate::icon_window::next() {
        told.push(message);
    }
    passed &= check(lines, "islands: a click on an icon goes to its program", is_told && told.contains(&crate::icon_window::IconMessage::Mouse(WM_LBUTTONUP as isize)), format!("{told:?}"));
    passed &= check_tray(lines, &islands, &receiver, &settings, &add, &rests);
    unsafe { DestroyWindow(owner) };
    let on_clock = (frame(clock).0 + 20, (frame(clock).1 + frame(clock).3) / 2);
    click(clock, on_clock);
    let is_open = wait_until(|| is_visible(popup) && frame(popup).1 == frame(clock).3 + GAP);
    click(clock, on_clock);
    let is_closed = wait_until(|| !is_visible(popup));
    passed &= check(lines, "islands: a click on the clock opens and closes the month", is_open && is_closed, format!("open {is_open}, closed {is_closed}"));
    // To the right end of the lower edge, where the tray is: the tray goes beside it.
    let events = || receiver.try_iter().filter_map(|message| if let InputMessage::Island(event) = message { Some(event) } else { None }).collect::<Vec<_>>();
    let _ = events();
    let end = (bounds.2 - 5, bounds.3 - 5);
    hand_at(on_clock, true);
    post(clock, WM_LBUTTONDOWN, on_clock);
    std::thread::sleep(Duration::from_millis(60));
    hand_at(end, true);
    let is_there = wait_until(|| frame(clock).2 == area.left + area.width - GAP && frame(clock).3 == area.top + area.height - GAP && frame(tray).2 == frame(clock).0 - GAP);
    hand_at(end, false);
    post(clock, WM_LBUTTONUP, end);
    std::thread::sleep(Duration::from_millis(100));
    let told = events();
    let is_told = matches!(told[..], [IslandEvent::Placed(Kind::Clock, spot, corner)] if spot.edge == Edge::Bottom && spot.place == 1000 && corner == (bounds.0, bounds.1));
    passed &= check(lines, "islands: a drag moves the clock beside the tray and tells its place once", is_there && is_told, format!("clock {:?}, tray {:?}, told {told:?}", frame(clock), frame(tray)));
    drop(islands);
    hold(None);
    passed &= check(lines, "islands: the windows are gone after their end", unsafe { IsWindow(clock) == 0 && IsWindow(tray) == 0 }, String::new());
    passed
}

/// Makes the settings of the islands from some names and values.
type MakeSettings<'a> = &'a dyn Fn(&[(&str, &str)]) -> haribol_core::islands::IslandSettings;

/// The hidden side of the tray, the drags of its icons, its shapes and the joined clock. The tray has one icon at the start and is at the right end of the lower edge.
fn check_tray(lines: &mut Vec<String>, islands: &crate::island_window::Islands, receiver: &mpsc::Receiver<InputMessage>, settings: MakeSettings, add: &dyn Fn(u32) -> bool, rests: &dyn Fn() -> bool) -> bool {
    use crate::dock_window::{Hand, TEST_HAND};
    use crate::island_window::IslandEvent;
    const WM_LBUTTONUP: u32 = 0x0202;
    const CELL: i32 = 28;
    const PAD: i32 = 9;
    const LINE: i32 = 6;
    let [clock, tray, popup] = islands.windows().map(|window| window as crate::api::Hwnd);
    let foreground = unsafe { GetForegroundWindow() };
    let frame = |hwnd: crate::api::Hwnd| {
        let mut rect = NativeRect::default();
        unsafe { GetWindowRect(hwnd, &mut rect) };
        (rect.left, rect.top, rect.right, rect.bottom)
    };
    // The clock is at the left end of the upper edge.
    let left_end = frame(clock).0;
    let size = || (frame(tray).2 - frame(tray).0, frame(tray).3 - frame(tray).1);
    let is_visible = |hwnd: crate::api::Hwnd| unsafe { IsWindowVisible(hwnd) } != 0;
    let hand = |pointer: (i32, i32), is_down: bool, is_escape: bool| {
        if let Ok(mut hand) = TEST_HAND.lock() {
            *hand = Some(Hand { pointer, is_down, is_escape });
        }
    };
    let post = |message: u32, point: (i32, i32)| {
        let (x, y) = (point.0 - frame(tray).0, point.1 - frame(tray).1);
        unsafe { PostMessageW(tray, message, 0, ((y as u16 as isize) << 16) | x as u16 as isize) };
    };
    let pause = |ms: u64| std::thread::sleep(Duration::from_millis(ms));
    let away = (frame(tray).0 - 600, frame(tray).1 - 400);
    // The programs and the numbers of the icons on the hidden side, and the order of all of them.
    let events = || receiver.try_iter().filter_map(|message| if let InputMessage::Island(event) = message { Some(event) } else { None }).collect::<Vec<_>>();
    let ids = |text: &str| text.split('|').filter_map(|key| key.rsplit('#').next()).collect::<Vec<_>>().join(" ");
    let icons_of = |told: &[IslandEvent]| match told {
        [IslandEvent::Icons(hidden, order)] => Some((ids(hidden), ids(order))),
        _ => None,
    };
    let drag = |from: (i32, i32), to: (i32, i32), is_escape: bool| {
        let _ = events();
        hand(from, true, false);
        post(WM_LBUTTONDOWN, from);
        pause(80);
        hand(to, true, false);
        pause(500);
        if is_escape {
            hand(to, true, true);
            pause(80);
        }
        hand(to, false, false);
        post(WM_LBUTTONUP, to);
        pause(150);
        hand(away, false, false);
        events()
    };
    let click = |point: (i32, i32)| {
        hand(point, true, false);
        post(WM_LBUTTONDOWN, point);
        pause(80);
        hand(point, false, false);
        post(WM_LBUTTONUP, point);
        pause(80);
    };
    let one = size().0;
    let is_added = add(8) && add(9) && wait_until(|| size().0 == one + 2 * CELL);
    let closed = frame(tray);
    let middle = (closed.1 + closed.3) / 2;
    // The arrow and the icons stay at these places while the hidden side opens on the left.
    let arrow = (closed.0 + PAD + CELL / 2, middle);
    let icon = |place: i32| (arrow.0 + CELL * (place + 1), middle);
    let hidden_side = (arrow.0 - CELL / 2 - LINE - CELL / 2, middle);
    let told = drag(icon(2), icon(0), false);
    let mut passed = check(lines, "islands: a drag gives an icon another place", is_added && icons_of(&told) == Some((String::new(), "9 7 8".to_string())), format!("told {told:?}"));
    let told = drag(icon(1), hidden_side, true);
    passed &= check(lines, "islands: Esc ends the drag of an icon and changes nothing", told.is_empty(), format!("told {told:?}"));
    let told = drag(icon(0), (arrow.0 - 900, middle - 300), false);
    passed &= check(lines, "islands: a drop beside the tray changes nothing", told.is_empty(), format!("told {told:?}"));
    let told = drag(icon(0), hidden_side, false);
    let is_hidden = icons_of(&told) == Some(("9".to_string(), "9 7 8".to_string()));
    let is_closed = (0..4).any(|_| wait_until(|| size().0 == closed.2 - closed.0 - CELL));
    passed &= check(lines, "islands: a drag across the line hides an icon, and the hidden side closes again", is_hidden && is_closed, format!("told {told:?}, the tray was {closed:?} and is {:?}", frame(tray)));
    // One icon less stays, so the arrow is one cell nearer to the end.
    let arrow = (arrow.0 + CELL, middle);
    let small = frame(tray);
    click(arrow);
    let is_open = wait_until(|| size().0 == small.2 - small.0 + CELL + LINE) && rests();
    let open = frame(tray);
    let is_alone = !is_visible(popup) && unsafe { GetForegroundWindow() } == foreground;
    click(arrow);
    let is_closed = wait_until(|| frame(tray) == small);
    passed &= check(lines, "islands: the arrow opens and closes the hidden side in the tray, without a second window and without the focus", is_open && is_alone && is_closed && open.2 == small.2, format!("closed {small:?}, open {open:?}, no second window {is_alone}, closed again {is_closed}"));
    hand(away, false, false);
    let state = |more: &[(&'static str, &'static str)]| {
        let mut all = vec![("HideAgainAfter", "1")];
        all.extend(more);
        islands.set(settings(&all));
    };
    // All three icons stay now.
    state(&[]);
    let is_wide = wait_until(|| frame(tray) == closed);
    click(arrow_of(frame(tray), PAD, CELL));
    hand(away, false, false);
    let is_open = wait_until(|| size().0 > closed.2 - closed.0 + CELL);
    let is_closed = (0..3).any(|_| wait_until(|| frame(tray) == closed));
    passed &= check(lines, "islands: the hidden side has a place for a drop, and closes by itself after HideAgainAfter", is_wide && is_open && is_closed, format!("three icons {is_wide}, open {is_open}, closed {is_closed}"));
    state(&[("TrayLines", "2")]);
    // Three icons in two rows need two cells, and the arrow and the layout go through both rows.
    let is_right = wait_until(|| size() == (2 * PAD + 4 * CELL, 38 + CELL)) && rests();
    passed &= check(lines, "islands: two rows", is_right && frame(tray).3 == closed.3, format!("{:?}", frame(tray)));
    state(&[("TrayShape", "columns")]);
    let is_right = wait_until(|| size() == (38, 2 * PAD + 5 * CELL)) && rests();
    passed &= check(lines, "islands: one column", is_right && (frame(tray).2, frame(tray).3) == (closed.2, closed.3), format!("{:?}", frame(tray)));
    // At the left end the hidden side is on the right, so the arrow stays under the pointer.
    state(&[("TrayPlace", "0")]);
    let is_there = wait_until(|| frame(tray).0 == left_end) && rests();
    let left = frame(tray);
    let arrow = (left.2 - PAD - CELL / 2, middle);
    click(arrow);
    let is_open = wait_until(|| size().0 > left.2 - left.0 + CELL) && rests() && frame(tray).0 == left.0;
    click(arrow);
    let is_closed = wait_until(|| frame(tray) == left);
    passed &= check(lines, "islands: at the left end the tray opens to the right, and the same arrow closes it", is_there && is_open && is_closed, format!("closed {left:?}, open {is_open}, closed again {is_closed}"));
    hand(away, false, false);
    state(&[("JoinClock", "1")]);
    let is_joined = wait_until(|| !is_visible(clock) && size().0 > closed.2 - closed.0 + 40) && rests();
    let whole = frame(tray);
    // The clock is at the end of the island.
    let on_clock = (whole.2 - 30, middle);
    click(on_clock);
    let is_open = wait_until(|| is_visible(popup) && frame(popup).3 == whole.1 - haribol_core::islands::GAP);
    let month = frame(popup);
    click(on_clock);
    let is_closed = wait_until(|| !is_visible(popup));
    passed &= check(lines, "islands: the clock is in the tray, and a click on it opens and closes the month above it", is_joined && is_open && is_closed && month.2 == whole.2, format!("joined {is_joined}, open {is_open}, closed {is_closed}, tray {whole:?}, month {month:?}"));
    hand(away, false, false);
    state(&[]);
    let is_back = wait_until(|| is_visible(clock) && frame(tray) == closed);
    passed & check(lines, "islands: the clock goes back to its own place", is_back, format!("clock {:?}, tray {:?}", frame(clock), frame(tray)))
}

/// The middle of the arrow of a closed tray in one row.
fn arrow_of(tray: (i32, i32, i32, i32), pad: i32, cell: i32) -> (i32, i32) {
    (tray.0 + pad + cell / 2, (tray.1 + tray.3) / 2)
}

/// Drags the dock of the self test with a hand of its own: the mouse of the user stays free and no config file is written.
fn check_dock_drag(lines: &mut Vec<String>, dock: &DockWindow, receiver: &mpsc::Receiver<InputMessage>, scene: &DockScene) -> bool {
    use crate::dock_window::{Hand, TEST_HAND};
    use haribol_core::dock::{bounds_of, Edge};
    let hwnd = dock.window() as crate::api::Hwnd;
    let Some((monitor, bounds)) = scene.monitor.as_ref().and_then(|monitor| Some((monitor, bounds_of(monitor)?))) else { return false };
    let layout_at = |edge: Edge, place: i32| Layout::new(&Settings { edge, place, ..scene.settings }, &scene.entries, monitor);
    let frame = || {
        let mut rect = NativeRect::default();
        unsafe { GetWindowRect(hwnd, &mut rect) };
        (rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top)
    };
    let hold = |pointer: (i32, i32), is_down: bool, is_escape: bool| {
        if let Ok(mut hand) = TEST_HAND.lock() {
            *hand = Some(Hand { pointer, is_down, is_escape });
        }
    };
    // The low half has x, the high half has y, as Windows sends them.
    let post = |message: u32, pointer: (i32, i32)| {
        let (x, y) = (pointer.0 - frame().0, pointer.1 - frame().1);
        unsafe { PostMessageW(hwnd, message, 0, ((y as u16 as isize) << 16) | x as u16 as isize) };
    };
    let at_rest = layout_at(scene.settings.edge, scene.settings.place);
    // Before the first icon. The icon grows under the pointer, so a click here can be a click on it.
    let handle = (at_rest.panel_on_screen().0 + 20, at_rest.panel_on_screen().1 + 3);
    let events = || receiver.try_iter().filter_map(|message| if let InputMessage::Dock(event) = message { Some(event) } else { None }).filter(|event| *event != DockEvent::Shown).collect::<Vec<_>>();
    let _ = events();
    let press = || {
        hold(handle, true, false);
        post(WM_LBUTTONDOWN, handle);
        std::thread::sleep(Duration::from_millis(60));
    };
    let is_at = |edge: Edge, is_place: &dyn Fn(i32) -> bool| wait_until(|| (0..=1000).any(|place| is_place(place) && layout_at(edge, place).place == frame()));
    press();
    hold((bounds.0 + 40, bounds.1 + (bounds.3 - bounds.1) / 4), true, false);
    let mut passed = check(lines, "dock: a drag moves the dock along its edge", is_at(Edge::Left, &|place| (50..450).contains(&place)), format!("{:?}", frame()));
    let low = (bounds.0 + (bounds.2 - bounds.0) * 3 / 4, bounds.3 - 60);
    hold(low, true, false);
    passed &= check(lines, "dock: a drag moves the dock to another edge", is_at(Edge::Bottom, &|place| (600..950).contains(&place)), format!("{:?}", frame()));
    hold(low, true, true);
    let is_back = wait_until(|| frame() == at_rest.place);
    hold(low, false, false);
    post(WM_LBUTTONUP, low);
    std::thread::sleep(Duration::from_millis(100));
    let told = events();
    passed &= check(lines, "dock: Esc puts a dragged dock back, and nothing is saved or clicked", is_back && told.is_empty(), format!("back {is_back}, told {told:?}"));
    press();
    hold(low, true, false);
    let is_there = is_at(Edge::Bottom, &|_| true);
    hold(low, false, false);
    post(WM_LBUTTONUP, low);
    std::thread::sleep(Duration::from_millis(100));
    let told = events();
    let is_told = matches!(told[..], [DockEvent::Placed(spot, corner)] if spot.edge == Edge::Bottom && corner == (bounds.0, bounds.1) && layout_at(spot.edge, spot.place).place == frame());
    passed &= check(lines, "dock: a dropped dock stays and tells its new place once", is_there && is_told, format!("there {is_there}, told {told:?}, frame {:?}", frame()));
    // No scene has the new place, as after a config file that cannot be written: the dock goes back by itself.
    let is_back = (0..4).any(|_| wait_until(|| frame() == at_rest.place));
    passed &= check(lines, "dock: without a saved place the dock goes back", is_back, format!("{:?}", frame()));
    press();
    hold(handle, false, false);
    post(WM_LBUTTONUP, handle);
    std::thread::sleep(Duration::from_millis(100));
    let told = events();
    passed &= check(lines, "dock: a press without a move is a click and no drag", told.iter().all(|event| matches!(event, DockEvent::Window(_))) && told.len() <= 1 && frame() == at_rest.place, format!("{told:?}"));
    if let Ok(mut hand) = TEST_HAND.lock() {
        *hand = None;
    }
    passed
}

/// The frame after a resize by the corner nearest to the pointer.
fn expected_resize(before: Option<Rect>, pointer: (i32, i32), x: i32, y: i32) -> Option<Rect> {
    let frame = before?;
    let (left_edge, top_edge) = (pointer.0 < frame.left + frame.width / 2, pointer.1 < frame.top + frame.height / 2);
    Some(Rect {
        left: if left_edge { frame.left + x } else { frame.left },
        top: if top_edge { frame.top + y } else { frame.top },
        width: if left_edge { frame.width - x } else { frame.width + x },
        height: if top_edge { frame.height - y } else { frame.height + y },
    })
}

/// Starts one web view in a window that never shows and checks that a page and Haribol can talk in both directions. Returns the report lines and true when every check passed.
pub fn run_web() -> (Vec<String>, bool) {
    use crate::page_window::{AppLook, PageEvent, PageKind, PageLook, PagePlaces, PageWindow};
    use crate::web_view::{find_loader, WebView, WebViewSetup};
    let mut lines = Vec::new();
    let folder = std::env::current_exe().ok().and_then(|path| path.parent().map(|folder| folder.to_path_buf())).unwrap_or_default();
    let Some(loader) = find_loader(&folder) else {
        check(&mut lines, "web: find the WebView2 loader", false, format!("no lib/WebViewToo-main/Lib/64bit/WebView2Loader.dll above {}", folder.display()));
        return (lines, false);
    };
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let (class, title) = (wide("STATIC"), wide("Haribol self test page"));
    let hwnd = unsafe { CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, class.as_ptr(), title.as_ptr(), WS_OVERLAPPEDWINDOW, 120, 120, 320, 200, 0, 0, 0, std::ptr::null()) };
    let messages: Rc<std::cell::RefCell<Vec<String>>> = Rc::default();
    let (received, refused) = (messages.clone(), Rc::new(std::cell::Cell::new(0)));
    let refused_inside = refused.clone();
    let setup = WebViewSetup {
        parent: hwnd,
        loader,
        data_folder: std::env::temp_dir().join("haribol-selftest-webview"),
        project_folder: None,
        // The test page is a text, not a file. Each other page is refused and counted.
        allows_page: Box::new(move |uri| {
            let allowed = uri.starts_with("data:") || uri.starts_with("about:");
            if !allowed {
                refused_inside.set(refused_inside.get() + 1);
            }
            allowed
        }),
        start_script: None,
        is_app: false,
        on_message: Box::new(move |text| received.borrow_mut().push(text)),
    };
    let started = Instant::now();
    let view = match WebView::create(setup) {
        Ok(view) => view,
        Err(problem) => {
            check(&mut lines, "web: start WebView2", false, problem);
            unsafe { DestroyWindow(hwnd) };
            return (lines, false);
        }
    };
    let mut passed = check(&mut lines, "web: start WebView2", true, String::new());
    lines.push(format!("     the start took {} ms", started.elapsed().as_millis()));
    let page = r#"<script>
        chrome.webview.addEventListener('message', event => {
            if (event.data.type === 'leave') location.href = 'https://example.invalid/';
            else chrome.webview.postMessage({type: 'echo', got: event.data.type});
        });
        chrome.webview.postMessage({type: 'ready'});
    </script>"#;
    view.set_bounds(320, 200);
    view.navigate_to_text(page);
    // A page needs more time than a window, so this wait is longer than `wait_until`.
    let wait_long = |condition: &dyn Fn() -> bool| (0..10).any(|_| wait_until(condition));
    let has = |part: &str| messages.borrow().iter().any(|text| text.contains(part));
    passed &= check(&mut lines, "web: the page sends a message to Haribol", wait_long(&|| has("ready")), format!("{:?}", messages.borrow()));
    view.post(r#"{"type":"ping"}"#);
    passed &= check(&mut lines, "web: Haribol sends a message to the page", wait_long(&|| has("\"got\":\"ping\"")), format!("{:?}", messages.borrow()));
    view.post(r#"{"type":"leave"}"#);
    passed &= check(&mut lines, "web: the page cannot open another page", wait_long(&|| refused.get() > 0), format!("{} refused", refused.get()));
    drop(view);
    // The page of the overview loads from the project folder and says that it is ready. Its window never shows.
    let project_folder = folder.ancestors().find(|folder| folder.join("plugins/Workspaces/ui/dist/index.html").is_file()).map(|folder| folder.to_path_buf());
    if let Some(project_folder) = project_folder {
        let page_folder = project_folder.clone();
        let page_messages: Rc<std::cell::RefCell<Vec<String>>> = Rc::default();
        let page_received = page_messages.clone();
        let setup = WebViewSetup {
            parent: hwnd,
            loader: find_loader(&folder).unwrap_or_default(),
            data_folder: std::env::temp_dir().join("haribol-selftest-webview"),
            project_folder: Some(project_folder),
            allows_page: Box::new(crate::web_view::is_project_page),
            start_script: None,
            is_app: false,
            on_message: Box::new(move |text| page_received.borrow_mut().push(text)),
        };
        match WebView::create(setup) {
            Ok(view) => {
                view.navigate(&format!("{}plugins/Workspaces/ui/dist/index.html", crate::web_view::PROJECT_ORIGIN));
                let is_ready = wait_long(&|| page_messages.borrow().iter().any(|text| text.contains("ready")));
                passed &= check(&mut lines, "web: the page of the overview loads from the project folder", is_ready, format!("{:?}", page_messages.borrow()));
            }
            Err(problem) => passed &= check(&mut lines, "web: start WebView2 a second time", false, problem),
        }
        // The same for the control surface, through its own window, which stays hidden here.
        let (events, receiver) = std::sync::mpsc::channel();
        let places = PagePlaces { loader: find_loader(&folder).unwrap_or_default(), data_folder: std::env::temp_dir().join("haribol-selftest-webview"), project_folder: page_folder };
        let window = PageWindow::open(PageLook { title: "Haribol self test surface", page: "plugins/ControlSurface/ui/dist/index.html", size: (320, 200), kind: PageKind::Tool, is_shown: false, app: None }, places.clone(), move |event| {
            let _ = events.send(event);
        });
        window.post(&haribol_core::control_surface::files_message("", ""));
        let answer = receiver.recv_timeout(Duration::from_secs(20));
        passed &= check(&mut lines, "web: the page of the control surface loads in a page window", answer == Ok(PageEvent::Ready), format!("{answer:?}"));
        drop(window);
        // The panel of the clipboard history, also hidden. The real clipboard and the real history are not used here.
        let (events, receiver) = std::sync::mpsc::channel();
        let window = PageWindow::open(crate::clipboard::PANEL_LOOK, places.clone(), move |event| {
            let _ = events.send(event);
        });
        let answer = receiver.recv_timeout(Duration::from_secs(20));
        passed &= check(&mut lines, "web: the page of the clipboard history loads in a hidden panel", answer == Ok(PageEvent::Ready), format!("{answer:?}"));
        drop(window);
        // The screenshot editor and the small preview after a screenshot, both hidden. The editor gets no picture.
        for (name, look) in [("screenshot editor", crate::clipboard::EDITOR_LOOK), ("small preview of a screenshot", crate::clipboard::THUMB_LOOK)] {
            let (events, receiver) = std::sync::mpsc::channel();
            let window = PageWindow::open(look, places.clone(), move |event| {
                let _ = events.send(event);
            });
            let answer = receiver.recv_timeout(Duration::from_secs(20));
            passed &= check(&mut lines, &format!("web: the page of the {name} loads in a hidden window"), answer == Ok(PageEvent::Ready) && window.is_page_visible() == Some(false), format!("{answer:?}"));
            if name == "screenshot editor" {
                unsafe { SetWindowPos(window.hwnd(), 0, 0, 0, 50, 50, SWP_NOMOVE | SWP_NOACTIVATE | SWP_NOZORDER) };
                let frame = WindowsControl.frame(window.hwnd() as WindowId);
                let least = crate::page_window::LEAST_SIZE;
                passed &= check(&mut lines, "web: the screenshot editor has a least size", frame.is_some_and(|frame| frame.width >= least.0 && frame.height >= least.1), format!("{frame:?}"));
            }
            drop(window);
        }
        // A window that starts hidden (the clipboard panel, the menu of a hotkey mode) must draw its page when it shows. It shows far outside the screens and never takes the focus.
        let (events, receiver) = std::sync::mpsc::channel();
        let window = PageWindow::open(PageLook { title: "Haribol self test hidden start", page: "ui/dist/hotkey-mode.html", size: (400, 200), kind: PageKind::Overlay, is_shown: false, app: None }, places.clone(), move |event| {
            let _ = events.send(event);
        });
        let answer = receiver.recv_timeout(Duration::from_secs(20));
        let hidden = window.is_page_visible();
        window.show(Rect { left: -20000, top: -20000, width: 400, height: 200 });
        let shown = wait_until(|| window.is_page_visible() == Some(true));
        window.hide();
        let hidden_again = wait_until(|| window.is_page_visible() == Some(false));
        passed &= check(&mut lines, "web: a page window that starts hidden draws its page only while it is shown", answer == Ok(PageEvent::Ready) && hidden == Some(false) && shown && hidden_again, format!("{answer:?}, hidden {hidden:?}, shown {shown}, hidden again {hidden_again}"));
        drop(window);
        passed &= check_key_hints(&mut lines, places.clone());
        passed &= check_key_history(&mut lines, places.clone());
        // The settings page calls its host as in the AutoHotkey version. The start script of the core makes messages of these calls.
        if places.project_folder.join("ui/dist/index.html").is_file() {
            let (events, receiver) = std::sync::mpsc::channel();
            let app = AppLook { place: Rect { left: 120, top: 120, width: 820, height: 560 }, start_script: haribol_core::settings_window::PAGE_SCRIPT, bounds_file: None };
            let window = PageWindow::open(PageLook { title: "Haribol self test settings", page: "ui/dist/index.html", size: (820, 560), kind: PageKind::App, is_shown: false, app: Some(app) }, places.clone(), move |event| {
                let _ = events.send(event);
            });
            let ready = receiver.recv_timeout(Duration::from_secs(20));
            let state = haribol_core::json::object([("title", "Self test".into()), ("hotkeys", Vec::new().into())]);
            window.post(&haribol_core::settings_window::bridge("applyState", vec![state]));
            window.post(&haribol_core::settings_window::bridge("requestClose", Vec::new()));
            let is_close_call = |event: &PageEvent| matches!(event, PageEvent::Message(text) if text.contains("CloseSettings"));
            let answer = std::iter::from_fn(|| receiver.recv_timeout(Duration::from_secs(20)).ok()).find(is_close_call);
            passed &= check(&mut lines, "web: the settings page calls the core through the start script", ready == Ok(PageEvent::Ready) && answer.is_some(), format!("{ready:?}, {answer:?}"));
            drop(window);
            // The whole way with a config file for the test: the page gets its state, opens the page Logs from it and says so.
            let config = std::env::temp_dir().join(format!("haribol-selftest-settings-{}.ini", std::process::id()));
            let _ = std::fs::write(&config, "[GENERAL]\r\nDebugLevel=3\r\n");
            let (sender, receiver) = std::sync::mpsc::channel();
            let registry = haribol_core::actions::ActionRegistry::default();
            let device_places = places.clone();
            let mut host = crate::settings_host::SettingsHost::new(&config.to_string_lossy(), places, sender, Default::default(), Box::new(|_| true));
            host.is_shown = false;
            let mut problem = host.show("logs", &registry).err();
            let mut has_state = false;
            while let (None, false, Ok(InputMessage::Page(_, event))) = (&problem, has_state, receiver.recv_timeout(Duration::from_secs(20))) {
                has_state = matches!(&event, PageEvent::Message(text) if text.contains("SetLogPageActive") && text.contains("[1]"));
                problem = host.on_event(event, &registry).err();
            }
            passed &= check(&mut lines, "web: the settings page shows the state of the core", has_state && problem.is_none(), format!("{problem:?}"));
            // Device Input in its hidden window, with files of its own: the page asks for the state again with the number of the state that it got. The devices are only listed.
            let folder = std::env::temp_dir().join(format!("haribol-selftest-devices-{}", std::process::id()));
            let _ = std::fs::create_dir_all(&folder).and_then(|()| std::fs::write(folder.join("config.ini"), "[GENERAL]\r\nDebugLevel=3\r\n"));
            let (sender, receiver) = std::sync::mpsc::channel();
            let mut devices = crate::device_page::DevicePage::new(&folder.join("config.ini").to_string_lossy(), Some(device_places), sender, Box::new(|_| true));
            devices.is_shown = false;
            let mut problem = devices.show().err();
            let mut has_devices = false;
            while let (None, false, Ok(message)) = (&problem, has_devices, receiver.recv_timeout(Duration::from_secs(20))) {
                match message {
                    InputMessage::Device(event) => devices.on_device(event, &registry),
                    InputMessage::Page(_, event) => {
                        has_devices = matches!(&event, PageEvent::Message(text) if text.contains("GetState") && !text.contains("[0,"));
                        problem = devices.on_page(event, &registry).err();
                    }
                    _ => {}
                }
            }
            passed &= check(&mut lines, "web: the page of Device Input shows the state of the core", has_devices && problem.is_none(), format!("{problem:?}"));
            drop(devices);
            let _ = std::fs::remove_dir_all(folder);
            let rows = crate::window_colors::page_rows(std::path::Path::new("no such file"));
            let rows = rows.list().unwrap_or_default();
            let is_good = rows.iter().all(|row| !row.text_of("program").is_empty() && row.text_of("color").len() == 7 && row.text_of("icon").starts_with("data:image/png"));
            passed &= check(&mut lines, "web: the page of window colors gets every open program with its icon", is_good, format!("{} programs", rows.len()));
            drop(host);
            let _ = std::fs::remove_file(format!("{}.settings-window.ini", config.to_string_lossy()));
            let _ = std::fs::remove_file(config);
        } else {
            lines.push("     the settings page is not built (ui/dist), so its check did not run".to_string());
        }
    } else {
        lines.push("     the page of the overview is not built (plugins/Workspaces/ui/dist), so its check did not run".to_string());
    }
    unsafe { DestroyWindow(hwnd) };
    passed &= check_clipboard_copy(&mut lines);
    (lines, passed)
}

#[link(name = "user32")]
extern "system" {
    fn GetDC(hwnd: isize) -> isize;
    fn ReleaseDC(hwnd: isize, context: isize) -> i32;
}

#[link(name = "gdi32")]
extern "system" {
    fn GetPixel(context: isize, x: i32, y: i32) -> u32;
}

/// Turns the strip of the key history on without a hook, gives it invented keys and a click, and turns it off. It sends no input and takes no focus.
fn check_key_history(lines: &mut Vec<String>, places: crate::page_window::PagePlaces) -> bool {
    use crate::history_window::{HistoryWindow, HISTORY_PAGE};
    use crate::input::HistoryPress;
    use haribol_core::key_hints::HeldModifiers;
    use haribol_core::key_history::{HistorySettings, Pressed};
    let (sender, receiver) = mpsc::channel();
    let mut strip = HistoryWindow::new(Some(places), sender, HistorySettings::read(|_| None));
    let active = unsafe { GetForegroundWindow() };
    let follow = |strip: &mut HistoryWindow, time: Duration, is_done: &dyn Fn(&HistoryWindow) -> bool| {
        let end = Instant::now() + time;
        while !is_done(strip) && Instant::now() < end {
            match receiver.recv_timeout(Duration::from_millis(50)) {
                Ok(InputMessage::Page(HISTORY_PAGE, event)) => strip.on_page(event),
                Ok(InputMessage::HistoryWait) => strip.on_wait(),
                _ => {}
            }
        }
        is_done(strip)
    };
    let answer = strip.toggle(1);
    let is_shown = follow(&mut strip, Duration::from_secs(20), &|strip| strip.shown_window().is_some());
    let mut passed = check(lines, "web: the key history shows its sign when it is on", answer == Ok(true) && is_shown, format!("{answer:?}, shown: {is_shown}"));
    let width = |strip: &HistoryWindow| {
        let mut rect = NativeRect::default();
        strip.shown_window().map_or(0, |hwnd| unsafe { GetWindowRect(hwnd, &mut rect) } * (rect.right - rect.left))
    };
    let empty = width(&strip);
    for (held, key, place) in [("LCtrl", "C", None), ("", "LButton", Some((200, 200)))] {
        let pressed = Pressed { key: Key::from_name(key).expect("a known key"), held: HeldModifiers::of(Key::from_name(held)), is_own: false };
        strip.on_press(&HistoryPress { pressed, binding: None, action: None, place }, None);
    }
    let is_wider = follow(&mut strip, Duration::from_secs(5), &|strip| width(strip) > empty);
    passed &= check(lines, "web: the key history gets wider with its entries", is_wider, format!("{empty} px, then {} px", width(&strip)));
    let is_narrow = follow(&mut strip, Duration::from_secs(8), &|strip| width(strip) == empty);
    passed &= check(lines, "web: the entries go away after their time", is_narrow, format!("{} px", width(&strip)));
    let answer = strip.toggle(1);
    passed &= check(lines, "web: the key history goes away, and the focus stayed", answer == Ok(false) && strip.shown_window().is_none() && unsafe { GetForegroundWindow() } == active, format!("{answer:?}"));
    passed
}

/// Shows the key hints with invented keys for a moment above an own small window: the page answers with its size, the picture is on the screen, clicks go through it, and the focus stays.
fn check_key_hints(lines: &mut Vec<String>, places: crate::page_window::PagePlaces) -> bool {
    use crate::page_window::{PageEvent, PageWindow};
    use haribol_core::key_hints::{picture, HeldModifiers, Hint, HintHotkey};
    let hotkeys = [("#E", "Invented one"), ("#F24", "Invented two"), ("+#E", "Invented three")].map(|(hotkey, words)| HintHotkey { hotkey: haribol_core::hotkey::Hotkey::parse(hotkey).expect("an invented hotkey"), condition: None, hint: Hint::Words(words.to_string(), "Self test".to_string()) });
    let state = picture(&hotkeys, HeldModifiers::of(Key::from_name("LWin"))).json(haribol_core::hotkey_modes::View::Keyboard, &|name| (name.to_string(), String::new()));
    let haribol_core::json::Json::Object(mut fields) = state else {
        return check(lines, "web: the key hints", false, "no state".to_string());
    };
    fields.extend([("picture".to_string(), 7u32.into()), ("theme".to_string(), 1.into())]);
    let (events, receiver) = mpsc::channel();
    let window = PageWindow::open(crate::hint_window::HINT_LOOK, places, move |event| {
        let _ = events.send(event);
    });
    let ready = receiver.recv_timeout(Duration::from_secs(20));
    window.post(&haribol_core::json::Json::Object(fields));
    let answer = receiver.recv_timeout(Duration::from_secs(5));
    let is_size = matches!(&answer, Ok(PageEvent::Message(text)) if haribol_core::json::Json::parse(text).is_ok_and(|size| size.text_of("type") == "size" && size.number_of("picture") == Some(7.0) && size.number_of("width") > Some(100.0) && size.number_of("height") > Some(100.0)));
    let mut passed = check(lines, "web: the page of the key hints answers with its size", ready == Ok(PageEvent::Ready) && is_size, format!("{ready:?}, {answer:?}"));

    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let place = Rect { left: 120, top: 120, width: 320, height: 200 };
    // Without SS_NOTIFY a STATIC window lets clicks through itself, so WindowFromPoint would never name it.
    const SS_NOTIFY: u32 = 0x100;
    let below = unsafe { CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, wide("STATIC").as_ptr(), wide("Haribol self test below").as_ptr(), WS_OVERLAPPEDWINDOW | SS_NOTIFY, place.left, place.top, place.width, place.height, 0, 0, 0, std::ptr::null()) };
    const SWP_SHOWWINDOW: u32 = 0x40;
    unsafe { SetWindowPos(below, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW) };
    // The middle of the window, away from its title.
    let points: Vec<Point> = (0..12).map(|idx| Point { x: place.left + 30 + idx * 20, y: place.top + 100 }).collect();
    let colors = || unsafe {
        let screen = GetDC(0);
        let colors: Vec<u32> = points.iter().map(|point| GetPixel(screen, point.x, point.y)).collect();
        ReleaseDC(0, screen);
        colors
    };
    let is_below = || points.iter().all(|point| unsafe { WindowFromPoint(*point) } == below);
    let is_below_first = wait_until(is_below);
    std::thread::sleep(Duration::from_millis(100));
    let (before, active) = (colors(), unsafe { GetForegroundWindow() });
    window.show(place);
    let is_drawn = wait_until(|| colors().iter().zip(&before).all(|(now, old)| now != old));
    let after = colors();
    let is_visible = unsafe { IsWindowVisible(window.hwnd()) != 0 };
    passed &= check(lines, "web: the key hints are on the screen", is_below_first && is_visible && is_drawn, format!("the window below was free: {is_below_first}, shown: {is_visible}, colors before {before:X?}, after {after:X?}"));
    passed &= check(lines, "web: clicks go through the key hints, and the focus stays", is_below() && unsafe { GetForegroundWindow() } == active, format!("the window at the points is the one below: {}, the active window stayed: {}", is_below(), unsafe { GetForegroundWindow() } == active));
    window.hide();
    passed &= check(lines, "web: the key hints go away", wait_until(|| unsafe { IsWindowVisible(window.hwnd()) == 0 }), String::new());
    drop(window);
    unsafe { DestroyWindow(below) };
    passed
}

/// Returns the report lines and true when every check passed.
pub fn run_windows() -> (Vec<String>, bool) {
    let mut lines = Vec::new();
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let (class, title) = (wide("STATIC"), wide("Haribol self test"));
    // A tool window that never takes the focus: it has no taskbar button and the active window of the user stays active.
    let hwnd = unsafe { CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, class.as_ptr(), title.as_ptr(), WS_OVERLAPPEDWINDOW, 120, 120, 320, 200, 0, 0, 0, std::ptr::null()) };
    if hwnd == 0 {
        check(&mut lines, "windows: make the test window", false, "Windows refused the window".to_string());
        return (lines, false);
    }
    unsafe { ShowWindowAsync(hwnd, SW_SHOWNOACTIVATE) };
    let window = hwnd as WindowId;
    let mut registry = ActionRegistry::default();
    let added = registry.add_module(&WindowManagerModule { control: Rc::new(OneWindow { window, pointer: WindowsControl.pointer() }), blocked_classes: Default::default(), options: Rc::new(std::cell::Cell::new(haribol_core::window_actions::ManagerOptions::read(|_| None))), full_screen: Rc::default(), borders: None });
    let run = |text: &str| registry.run(text, &Trigger::default());
    let steps: [(&str, &str, &dyn Fn() -> bool); 12] = [
        ("ToggleWindowOnTop", "the window goes on top", &|| WindowsControl.is_topmost(window)),
        ("ToggleWindowOnTop", "the window leaves the on-top state", &|| !WindowsControl.is_topmost(window)),
        ("ToggleWindowTransparency", "the window is transparent", &|| WindowsControl.opacity(window) == Some(120)),
        ("ToggleWindowTransparency(200)", "the window is normal again", &|| WindowsControl.opacity(window).is_none()),
        ("ToggleWindowFrame", "the title bar is hidden", &|| !WindowsControl.has_caption(window)),
        ("ToggleWindowFrame", "the title bar is back", &|| WindowsControl.has_caption(window)),
        ("ToggleWindowFullScreen", "the window is full screen", &|| WindowsControl.is_maximized(window) && !WindowsControl.has_caption(window) && !WindowsControl.has_size_border(window)),
        ("ToggleWindowFullScreen", "the window is back from full screen", &|| !WindowsControl.is_maximized(window) && WindowsControl.has_caption(window) && WindowsControl.has_size_border(window)),
        ("ToggleWindowMaximized", "the window is maximized", &|| WindowsControl.is_maximized(window)),
        ("ToggleWindowMaximized(window=cursor)", "the window is restored", &|| !WindowsControl.is_maximized(window)),
        ("MinimizeWindow", "the window is minimized", &|| unsafe { IsIconic(hwnd) != 0 }),
        ("CloseWindow", "the window is closed", &|| unsafe { IsWindow(hwnd) == 0 }),
    ];
    let mut passed = check(&mut lines, "windows: the module adds its actions", added.is_ok(), format!("{added:?}"));
    passed &= check_drag(&mut lines, window);
    passed &= check_resize_dialog(&mut lines, window);
    passed &= check_workspaces(&mut lines, window);
    passed &= check_stash_ghost(&mut lines, window);
    passed &= check_guard(&mut lines);
    passed &= check_border(&mut lines, window);
    passed &= check_notices(&mut lines);
    passed &= check_region(&mut lines);
    passed &= check_dock(&mut lines, window);
    passed &= check_islands(&mut lines);
    for (action, name, reached) in steps {
        // The state from before says what went wrong: a window that some other program already put on top leaves that state at the toggle.
        let before = (WindowsControl.is_topmost(window), reached());
        let result = run(action);
        let step_passed = result == Ok(true) && wait_until(reached);
        passed &= check(&mut lines, &format!("windows: {name}"), step_passed, format!("{action} answered {result:?}; before the action the window was on top: {}, the check was true: {}; now on top: {}", before.0, before.1, WindowsControl.is_topmost(window)));
    }
    if unsafe { IsWindow(hwnd) } != 0 {
        unsafe { DestroyWindow(hwnd) };
    }
    (lines, passed)
}
