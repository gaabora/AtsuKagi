//! Checks on a real desktop what unit tests cannot check: the hooks hold a key back, a remap sends the other key, and the window actions change a window.
//!
//! The input check presses F24 itself and remaps it to F23. In the live part the programs get one F23; in the observe part they get one F24.
//! The window check shows one small own window for a moment and never touches a window of another program.

use crate::api::{DispatchMessageW, IsIconic, IsWindow, Message, PeekMessageW, PM_REMOVE};
use crate::input::{send_mask, tap_key, tap_unmarked, InputHooks, InputMessage, WindowsKeySender, SIGNATURE};
use crate::input_api::*;
use crate::window_api::*;
use crate::window_control::WindowsControl;
use haribol_core::actions::{ActionRegistry, Trigger};
use haribol_core::general::GeneralModule;
use haribol_core::keys::Key;
use haribol_core::runtime::{Runtime, SharedEngine};
use haribol_core::window_actions::{WindowControl, WindowManagerModule};
use haribol_core::WindowId;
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
        let (ready_sender, ready) = mpsc::channel::<Option<u32>>();
        let thread = std::thread::spawn(move || unsafe {
            let hook = SetWindowsHookExW(WH_KEYBOARD_LL, on_witness, GetModuleHandleW(std::ptr::null()), 0);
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
    registry.add_module(&GeneralModule { sender: Rc::new(WindowsKeySender { engine: engine.clone() }), launcher: Rc::new(crate::launch::WindowsLauncher) })?;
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
        }
    }
    drop(hooks);
    std::thread::sleep(Duration::from_millis(100));
    drop(witness);
    let seen = WITNESS.lock().map_err(|_| "the witness list is broken")?.clone();
    Ok((fired, seen))
}

fn check(lines: &mut Vec<String>, name: &str, passed: bool, details: String) -> bool {
    lines.push(format!("{} {name}{}", if passed { "ok  " } else { "FAIL" }, if passed { String::new() } else { format!(": {details}") }));
    passed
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
    (lines, passed)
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

/// A control that always gives the test window, with the real changes of Windows.
struct OneWindow(WindowId);

impl WindowControl for OneWindow {
    fn active(&self) -> Option<WindowId> {
        Some(self.0)
    }
    fn under_cursor(&self) -> Option<WindowId> {
        Some(self.0)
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
    fn pointer_below_top(&self, id: WindowId) -> Option<i32> {
        WindowsControl.pointer_below_top(id)
    }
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
    let added = registry.add_module(&WindowManagerModule { control: Rc::new(OneWindow(window)), blocked_classes: Vec::new(), transparency: 120, titlebar_height: 32 });
    let run = |text: &str| registry.run(text, &Trigger::default());
    let steps: [(&str, &str, &dyn Fn() -> bool); 10] = [
        ("ToggleWindowOnTop", "the window goes on top", &|| WindowsControl.is_topmost(window)),
        ("ToggleWindowOnTop", "the window leaves the on-top state", &|| !WindowsControl.is_topmost(window)),
        ("ToggleWindowTransparency", "the window is transparent", &|| WindowsControl.opacity(window) == Some(120)),
        ("ToggleWindowTransparency(200)", "the window is normal again", &|| WindowsControl.opacity(window).is_none()),
        ("ToggleWindowFrame", "the title bar is hidden", &|| !WindowsControl.has_caption(window)),
        ("ToggleWindowFrame", "the title bar is back", &|| WindowsControl.has_caption(window)),
        ("ToggleWindowMaximized", "the window is maximized", &|| WindowsControl.is_maximized(window)),
        ("ToggleWindowMaximized(window=cursor)", "the window is restored", &|| !WindowsControl.is_maximized(window)),
        ("MinimizeWindow", "the window is minimized", &|| unsafe { IsIconic(hwnd) != 0 }),
        ("CloseWindow", "the window is closed", &|| unsafe { IsWindow(hwnd) == 0 }),
    ];
    let mut passed = check(&mut lines, "windows: the module adds its actions", added.is_ok(), format!("{added:?}"));
    for (action, name, reached) in steps {
        let result = run(action);
        let step_passed = result == Ok(true) && wait_until(reached);
        passed &= check(&mut lines, &format!("windows: {name}"), step_passed, format!("{action} answered {result:?}"));
    }
    if unsafe { IsWindow(hwnd) } != 0 {
        unsafe { DestroyWindow(hwnd) };
    }
    (lines, passed)
}
