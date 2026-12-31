//! Gives the keyboard and mouse events of Windows to the hotkey engine, and sends keys.
//!
//! The hooks run in their own thread, which does nothing else: Windows removes a hook that answers too slowly.
//! The hook only asks the engine and puts the result into a channel. Actions and key sending run in the thread that reads the channel.

use crate::api::{DispatchMessageW, Message};
use crate::gamepad::GamepadWatch;
use crate::input_api::*;
use crate::key_codes::{code_of, key_from_code, MASK_CODE};
use haribol_core::drag::PointerWatch;
use haribol_core::general::KeySender;
use haribol_core::input::{BindingId, CaptureEnd, KeyEvent};
use haribol_core::hotkey_modes::ModeStep;
use haribol_core::key_hints::HeldModifiers;
use haribol_core::key_history::{Pressed, Secret, Shows};
use haribol_core::keys::{Key, ModifierKind};
use haribol_core::runtime::{lock, SharedEngine};
use haribol_core::WindowId;
use std::cell::{Cell, RefCell};
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicU8, Ordering};
use std::sync::mpsc;
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

/// One press for the key history.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HistoryPress {
    pub pressed: Pressed,
    /// The own hotkey that this press ran, for the name of its action.
    pub binding: Option<BindingId>,
    /// The same for a key of a hotkey mode.
    pub action: Option<String>,
    /// The place of the pointer for a button of the mouse.
    pub place: Option<(i32, i32)>,
}

/// What the hook thread asks the main thread to do.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum InputMessage {
    Fired(BindingId),
    /// Send the key without meaning, so that the release of Alt or Win opens no menu.
    Mask,
    /// Send one press and release of a key that was held back.
    Replay(Key),
    /// The pointer moved to this place of the screen. Sent only while a pointer watch is on.
    Pointer(i32, i32),
    /// The user pressed a letter key that goes to the program, with the state of Caps Lock. Which key it was stays unknown. Sent only while someone watches the typing.
    Typing(bool),
    /// The key hints: other modifier keys are down now. Sent only while the hints are on (`watch_hints`).
    HintModifiers(HeldModifiers),
    /// The key hints: another key, a button or the wheel was pressed while a modifier key is down. Which one it was stays unknown. One time until all modifier keys are up.
    HintKey,
    /// A wait of the key hints ended.
    HintWait,
    /// The key history: a real key, a button or a wheel step. Unlike all messages above, this one says which key it was. The hook sends it only while the user has the history on (`watch_history`), and a letter, a digit or a sign only with the setting `Letters`.
    HistoryPress(HistoryPress),
    /// The answer of a check for a password field, with its number.
    HistoryFocus(u64, Secret),
    /// A wait of the key history ended.
    HistoryWait,
    /// The mouse came to a hot corner, or left it (None). Sent only while a corner has an action.
    Corner(Option<haribol_core::hot_corners::Corner>),
    /// A button or the wheel was used in a hot corner.
    CornerClick,
    /// A wait in a hot corner ended. The number names the visit.
    CornerWait(u64),
    /// The installed voices are known now.
    Voices,
    /// The active window has another keyboard layout now, by its short name. Sent only while a feedback rule for a layout exists.
    Layout(String),
    /// The test button of a feedback rule: the rule as JSON.
    TestFeedback(String),
    /// The capture of an action ended: by the release of its key (false) or by the cancel key (true).
    CaptureEnded(bool),
    /// A window got the focus.
    Foreground(WindowId),
    /// A short time after that: is the keyboard layout of this window still right?
    LayoutCheck(WindowId),
    /// A top-level window got a new title.
    TitleChanged(WindowId),
    /// A top-level window appeared, also one that is shown only for a moment.
    Shown(WindowId),
    /// The dock of Workspaces: the user clicked it, it comes, or a window flashes.
    Dock(crate::dock_window::DockEvent),
    /// The islands: the user moved one, hid an icon, or wants the settings.
    Island(crate::island_window::IslandEvent),
    /// A click on the workspace icon in the tray, or a line of its menu.
    Tray(crate::tray_icon::TrayEvent),
    /// The same for the icon of Haribol itself.
    AppIcon(crate::app_icon::AppIconEvent),
    /// The user wants Haribol to end and start again.
    Reload,
    /// The overview of Workspaces: a message of its page, or a problem.
    Overview(crate::overview_window::OverviewEvent),
    /// A window with a page (`page_window.rs`), by its name.
    Page(&'static str, crate::page_window::PageEvent),
    /// The user wants the settings window, with this page or with the last one (empty).
    ShowSettings(String),
    /// The user wants the on-screen control surface, or wants it to close.
    ToggleControlSurface,
    /// The user wants the overview, or wants it to close.
    ToggleOverview,
    /// The user wants the card "Make a rule" in the overview, for this window or without one.
    MakeRule(Option<WindowId>),
    /// The user clicked the note of a window that a rule of AutoClose closed: this rule goes off.
    DropCloseRule(String),
    /// The user picked a new item for the quick panel of the overview in a dialog of Windows: its kind (app, folder or file) and its path.
    QuickPicked(String, String),
    /// The program search of the overview has a new list or an icon.
    Programs(crate::program_search::ProgramNews),
    /// The wait for a second direction key is over. The number names the wait, so only the newest one counts.
    GoDirection(u64),
    /// A thread of a module has a title and a sentence for the user.
    Tell(&'static str, String),
    /// A key of a hotkey mode did something: run an action, change the level or the layer, or end the mode.
    Mode(haribol_core::hotkey_modes::ModeStep),
    /// The action EnterHotkeyMode started a mode in the engine. The menu comes now.
    ModeEntered,
    /// A wait of the menu of a hotkey mode ended, for this step.
    ModeWait(crate::mode_menu::ModeWait, u64),
    /// The user wants the window of Device Input.
    ShowDevices,
    /// The user wants all devices of Device Input to stop.
    PauseDevices,
    /// Device Input: a new list, an event of a device, or a problem.
    Device(haribol_core::device_input::BackendEvent),
    /// The thread of the monitors has a new brightness, or a problem.
    Brightness(haribol_core::brightness::Report),
    /// The volume of Windows, while the on-screen control surface is open.
    Sound(haribol_core::control_surface::SoundReport),
    /// More actions of devices wait for their turn.
    DeviceActions,
    /// Another program, or Haribol itself, changed the config file.
    ConfigChanged,
    /// The settings window records a hotkey: its text for the config and its text for the user.
    Recorded(haribol_core::hotkey_record::Recorded),
    /// It is time to look at the automations.
    Automations,
    /// Five seconds passed. Workspaces looks at the windows and the monitors.
    Tick,
    /// The user ends the program.
    Quit,
}

/// True while Ctrl is down, for the safe start without hotkeys.
pub fn is_ctrl_down() -> bool {
    unsafe { GetAsyncKeyState(0x11) < 0 }
}

/// Turns the pointer reports of the mouse hook on and off.
pub struct WindowsPointerWatch;

impl PointerWatch for WindowsPointerWatch {
    fn set(&self, wanted: bool) {
        POINTER_WANTED.store(wanted, Ordering::Relaxed);
    }
}

/// Turns the `Typing` messages on and off.
pub fn watch_typing(wanted: bool) {
    TYPING_WANTED.store(wanted, Ordering::Relaxed);
}

/// Turns the messages of the key hints on and off.
pub fn watch_hints(wanted: bool) {
    HINT_HELD.store(0, Ordering::Relaxed);
    HINT_IS_TOLD.store(false, Ordering::Relaxed);
    HINTS_WANTED.store(wanted, Ordering::Relaxed);
}

/// Turns the messages of the key history on with these settings, or off. The filter for typed text runs in the hook, so the main thread never gets a letter that may not show.
pub(crate) fn watch_history(wanted: Option<(Shows, bool)>) {
    let bits = wanted.map_or(0, |(shows, has_letters)| 1 | u8::from(has_letters) << 1 | (shows as u8) << 2);
    HISTORY_WANTED.store(bits, Ordering::Relaxed);
}

/// What the key history may get now.
fn history_wish() -> Option<(Shows, bool)> {
    let bits = HISTORY_WANTED.load(Ordering::Relaxed);
    let shows = [Shows::All, Shows::Keys, Shows::Mouse].into_iter().find(|shows| *shows as u8 == bits >> 2)?;
    (bits & 1 != 0).then_some((shows, bits & 2 != 0))
}

/// Shift, Ctrl, Alt and both Win keys, as Windows knows them.
pub(crate) const MODIFIER_CODES: [i32; 5] = [0x10, 0x11, 0x12, 0x5B, 0x5C];
/// The five buttons of a mouse.
pub(crate) const MOUSE_CODES: [i32; 5] = [0x01, 0x02, 0x04, 0x05, 0x06];

pub(crate) fn is_anything_down(codes: &[i32]) -> bool {
    codes.iter().any(|code| unsafe { GetAsyncKeyState(*code) } < 0)
}

/// Tells the key hints what changed: at most one message for each change of the modifier keys, and one for the first other key.
fn tell_hints(sender: &mpsc::Sender<InputMessage>, held: HeldModifiers, is_other_key: bool) {
    if HINT_HELD.swap(held.bits(), Ordering::Relaxed) != held.bits() {
        let _ = sender.send(InputMessage::HintModifiers(held));
    }
    if held.is_empty() {
        HINT_IS_TOLD.store(false, Ordering::Relaxed);
    } else if is_other_key && !HINT_IS_TOLD.swap(true, Ordering::Relaxed) {
        let _ = sender.send(InputMessage::HintKey);
    }
}

/// Reads the next message for the main thread. Pointer moves that wait in a row become one, the newest: a window needs only the last place.
pub fn next_message(receiver: &mpsc::Receiver<InputMessage>, waiting: &mut Option<InputMessage>) -> Option<InputMessage> {
    let mut message = match waiting.take() {
        Some(message) => message,
        None => receiver.recv().ok()?,
    };
    while matches!(message, InputMessage::Pointer(..)) {
        match receiver.try_recv() {
            Ok(next @ InputMessage::Pointer(..)) => message = next,
            Ok(next) => {
                *waiting = Some(next);
                break;
            }
            Err(_) => break,
        }
    }
    Some(message)
}

/// Marks the events that Haribol sends. The hooks let them pass and do not give them to the engine. The value is "HARI".
pub(crate) const SIGNATURE: usize = 0x4841_5249;

/// A lost release is searched only after a pause this long. During fast typing the state that Windows tells can be older than the events.
const REPAIR_PAUSE: Duration = Duration::from_secs(2);

static SENDING: AtomicBool = AtomicBool::new(false);
static POINTER_WANTED: AtomicBool = AtomicBool::new(false);
static TYPING_WANTED: AtomicBool = AtomicBool::new(false);
static HINTS_WANTED: AtomicBool = AtomicBool::new(false);
/// The modifier keys that the key hints know, and that they know of another key. All threads that call `handle` share them.
static HINT_HELD: AtomicU8 = AtomicU8::new(0);
static HINT_IS_TOLD: AtomicBool = AtomicBool::new(false);
/// The key history: 0 is off, see `watch_history`.
static HISTORY_WANTED: AtomicU8 = AtomicU8::new(0);
/// The time of the last key, button or move of a real device, from `GetTickCount64`. 0: the hooks saw nothing yet.
static USED_AT: AtomicU64 = AtomicU64::new(0);
/// The top-level window of the last press of a mouse button, and its time from `GetTickCount64`.
static CLICKED_WINDOW: AtomicU64 = AtomicU64::new(0);
static CLICKED_AT: AtomicU64 = AtomicU64::new(0);
/// A window gets the focus at most this long after the click on it.
const CLICK_MS: u64 = 1000;

/// LASTINPUTINFO of Windows.
#[repr(C)]
struct LastInput {
    size: u32,
    time: u32,
}

#[link(name = "user32")]
extern "system" {
    fn GetLastInputInfo(info: *mut LastInput) -> i32;
    fn GetKeyState(code: i32) -> i16;
}

#[link(name = "kernel32")]
extern "system" {
    fn GetTickCount64() -> u64;
}

/// The user just clicked in this window, or holds Alt or Win: a shortcut of the system for another window.
pub(crate) fn is_wanted(window: WindowId) -> bool {
    let is_clicked = CLICKED_WINDOW.load(Ordering::Relaxed) == window && unsafe { GetTickCount64() }.saturating_sub(CLICKED_AT.load(Ordering::Relaxed)) < CLICK_MS;
    is_clicked || is_anything_down(&[0x12, 0x5B, 0x5C])
}

/// The time without a real key or mouse, in milliseconds. Keys that programs send do not count. Before the hooks saw something Windows gives the time of any input.
pub fn idle_ms() -> u64 {
    let now = unsafe { GetTickCount64() };
    match USED_AT.load(Ordering::Relaxed) {
        0 => {
            let mut last = LastInput { size: 8, time: 0 };
            unsafe { GetLastInputInfo(&mut last) };
            // Both numbers start again after 49 days.
            u64::from((now as u32).wrapping_sub(last.time))
        }
        used_at => now.saturating_sub(used_at),
    }
}

fn note_use(is_injected: bool) {
    if !is_injected {
        USED_AT.store(unsafe { GetTickCount64() }, Ordering::Relaxed);
    }
}

struct HookState {
    engine: SharedEngine,
    sender: mpsc::Sender<InputMessage>,
    observe: bool,
    last_event: Cell<Instant>,
}

thread_local! {
    static STATE: RefCell<Option<HookState>> = const { RefCell::new(None) };
}

fn is_physically_down(key: Key) -> bool {
    code_of(key).is_some_and(|(code, _)| unsafe { GetAsyncKeyState(code as i32) } < 0)
}

/// Where an event comes from. The key history shows only the real keyboard and the real mouse.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Origin {
    Keyboard,
    /// With the place of the pointer.
    Mouse(i32, i32),
    /// A gamepad, or a program that sends the event.
    Other,
}

/// Returns true when the event must not reach the programs.
fn handle(key: Key, pressed: bool, origin: Origin) -> bool {
    STATE.with(|state| {
        let state = state.borrow();
        let Some(state) = state.as_ref() else {
            return false;
        };
        let (outcome, hints, history) = {
            let mut engine = lock(&state.engine);
            let now = Instant::now();
            if now.duration_since(state.last_event.replace(now)) >= REPAIR_PAUSE && !key.is_gamepad() && !SENDING.load(Ordering::Relaxed) {
                engine.release_missing(&is_physically_down);
            }
            let outcome = engine.on_event(KeyEvent { key, pressed });
            let hints = HINTS_WANTED.load(Ordering::Relaxed).then(|| (engine.held_sides(), pressed && !engine.logical_key(key).is_sided_modifier()));
            // A changed key counts as the key that comes out: a letter must stay a letter for the filter.
            let history = history_wish().filter(|_| pressed && origin != Origin::Other).and_then(|(shows, has_letters)| {
                let is_own = outcome.block && (!outcome.fired.is_empty() || outcome.mode.is_some());
                Some(Pressed { key: engine.logical_key(key), held: engine.held_sides(), is_own }).filter(|pressed| pressed.may_show(shows, has_letters))
            });
            (outcome, hints, history)
        };
        if let Some(pressed) = history {
            let action = match &outcome.mode {
                Some(ModeStep::Run { action, .. }) => Some(action.clone()),
                _ => None,
            };
            let place = if let Origin::Mouse(x, y) = origin { Some((x, y)) } else { None };
            let _ = state.sender.send(InputMessage::HistoryPress(HistoryPress { pressed, binding: outcome.fired.first().copied(), action, place }));
        }
        if let Some((held, is_other_key)) = hints {
            tell_hints(&state.sender, held, is_other_key);
        }
        for id in &outcome.fired {
            let _ = state.sender.send(InputMessage::Fired(*id));
        }
        if state.observe {
            return false;
        }
        if let Some(recorded) = outcome.recorded {
            let _ = state.sender.send(InputMessage::Recorded(recorded));
        }
        // The changed key goes out from here and not from the main thread, so an action that runs never delays a button.
        if let Err(problem) = send_events(&outcome.send) {
            haribol_core::log::warning("SwapButtonsHandler", &problem);
        }
        if let Some(end) = outcome.capture {
            let _ = state.sender.send(InputMessage::CaptureEnded(end == CaptureEnd::Cancelled));
        }
        if outcome.mask {
            let _ = state.sender.send(InputMessage::Mask);
        }
        if let Some(key) = outcome.replay {
            let _ = state.sender.send(InputMessage::Replay(key));
        }
        if let Some(step) = outcome.mode {
            let _ = state.sender.send(InputMessage::Mode(step));
        }
        outcome.block
    })
}

/// True for the keys A to Z and the sign keys, which are letters too in many layouts, for example Russian.
fn is_letter_key(code: u32) -> bool {
    matches!(code, 0x41..=0x5A | 0xBA..=0xC0 | 0xDB..=0xDF | 0xE2)
}

/// Tells the main thread that the user types. A shortcut with Ctrl, Alt or Win is no typing.
fn note_typing() {
    let is_down = |code: i32| unsafe { GetAsyncKeyState(code) } < 0;
    if [0x11, 0x12, 0x5B, 0x5C].into_iter().any(is_down) {
        return;
    }
    let has_caps_lock = unsafe { GetKeyState(0x14) } & 1 != 0;
    STATE.with(|state| {
        if let Some(state) = state.borrow().as_ref() {
            let _ = state.sender.send(InputMessage::Typing(has_caps_lock));
        }
    });
}

/// True: the key belongs to a device whose keys are only for Haribol (`own_keys.rs`).
fn is_own_key(key: Key, flags: u32) -> bool {
    let engine = STATE.with(|state| state.borrow().as_ref().filter(|state| !state.observe).map(|state| state.engine.clone()));
    let is_own = engine.is_some_and(|engine| crate::own_keys::on_key(key, flags & LLKHF_UP == 0, flags & LLKHF_INJECTED != 0, &engine));
    if is_own && flags & LLKHF_UP == 0 && HINTS_WANTED.load(Ordering::Relaxed) {
        // The engine does not see this key, but for the key hints it is another key.
        STATE.with(|state| {
            if let Some(state) = state.borrow().as_ref() {
                tell_hints(&state.sender, HeldModifiers::from_bits(HINT_HELD.load(Ordering::Relaxed)), true);
            }
        });
    }
    is_own
}

unsafe extern "system" fn on_keyboard(code: i32, wparam: usize, lparam: isize) -> isize {
    if code == HC_ACTION {
        let info = &*(lparam as *const KeyboardHookInfo);
        note_use(info.flags & LLKHF_INJECTED != 0);
        if info.extra_info != SIGNATURE {
            if let Some(key) = key_from_code(info.code as u16, info.flags & LLKHF_EXTENDED != 0) {
                if is_own_key(key, info.flags) {
                    return 1;
                }
                if handle(key, info.flags & LLKHF_UP == 0, if info.flags & LLKHF_INJECTED != 0 { Origin::Other } else { Origin::Keyboard }) {
                    return 1;
                }
            }
        }
        if TYPING_WANTED.load(Ordering::Relaxed) && info.flags & (LLKHF_UP | LLKHF_INJECTED) == 0 && is_letter_key(info.code) {
            note_typing();
        }
    }
    CallNextHookEx(0, code, wparam, lparam)
}

/// The key name and the pressed state of a mouse message. A pointer move is None.
fn mouse_event(message: u32, data: u32) -> Option<(&'static str, bool)> {
    let high = (data >> 16) as u16;
    let extra_button = if high == 2 { "XButton2" } else { "XButton1" };
    match message {
        WM_LBUTTONDOWN => Some(("LButton", true)),
        WM_LBUTTONUP => Some(("LButton", false)),
        WM_RBUTTONDOWN => Some(("RButton", true)),
        WM_RBUTTONUP => Some(("RButton", false)),
        WM_MBUTTONDOWN => Some(("MButton", true)),
        WM_MBUTTONUP => Some(("MButton", false)),
        WM_XBUTTONDOWN => Some((extra_button, true)),
        WM_XBUTTONUP => Some((extra_button, false)),
        WM_MOUSEWHEEL => Some((if (high as i16) > 0 { "WheelUp" } else { "WheelDown" }, true)),
        WM_MOUSEHWHEEL => Some((if (high as i16) > 0 { "WheelRight" } else { "WheelLeft" }, true)),
        _ => None,
    }
}

/// Sends a message from the hook to the main thread.
fn tell(message: InputMessage) {
    STATE.with(|state| {
        if let Some(state) = state.borrow().as_ref() {
            let _ = state.sender.send(message);
        }
    });
}

unsafe extern "system" fn on_mouse(code: i32, wparam: usize, lparam: isize) -> isize {
    if code == HC_ACTION {
        let info = &*(lparam as *const MouseHookInfo);
        note_use(info.flags & LLMHF_INJECTED != 0);
        if wparam as u32 == WM_MOUSEMOVE {
            if POINTER_WANTED.load(Ordering::Relaxed) {
                tell(InputMessage::Pointer(info.x, info.y));
            }
            if let Some(corner) = crate::hot_corners::on_move(info.x, info.y) {
                tell(InputMessage::Corner(corner));
            }
        } else if info.extra_info != SIGNATURE {
            if let Some((name, pressed)) = mouse_event(wparam as u32, info.data) {
                if pressed && matches!(name, "LButton" | "RButton" | "MButton") {
                    let window = crate::api::GetAncestor(crate::window_api::WindowFromPoint(crate::window_api::Point { x: info.x, y: info.y }), crate::api::GA_ROOT);
                    CLICKED_WINDOW.store(window as WindowId, Ordering::Relaxed);
                    CLICKED_AT.store(GetTickCount64(), Ordering::Relaxed);
                }
                if crate::hot_corners::is_inside() {
                    tell(InputMessage::CornerClick);
                }
                let origin = if info.flags & LLMHF_INJECTED != 0 { Origin::Other } else { Origin::Mouse(info.x, info.y) };
                if Key::from_name(name).is_some_and(|key| handle(key, pressed, origin)) {
                    return 1;
                }
            }
        }
    }
    CallNextHookEx(0, code, wparam, lparam)
}

/// The keyboard and mouse hooks, and the thread that reads gamepads. They stop when this value is dropped.
pub struct InputHooks {
    thread_id: u32,
    thread: Option<JoinHandle<()>>,
    _gamepads: Option<GamepadWatch>,
}

impl InputHooks {
    /// Starts the hook thread. With `observe` no event is ever held back and only `Fired` messages are sent.
    pub fn start(engine: SharedEngine, sender: mpsc::Sender<InputMessage>, observe: bool) -> Result<InputHooks, String> {
        let (pad_engine, pad_sender) = (engine.clone(), sender.clone());
        let (ready_sender, ready) = mpsc::channel::<Result<u32, String>>();
        let thread = std::thread::Builder::new().name("haribol-input".to_string()).spawn(move || unsafe {
            STATE.with(|state| *state.borrow_mut() = Some(HookState { engine, sender, observe, last_event: Cell::new(Instant::now()) }));
            let module = GetModuleHandleW(std::ptr::null());
            let keyboard = SetWindowsHookExW(WH_KEYBOARD_LL, on_keyboard, module, 0);
            let mouse = SetWindowsHookExW(WH_MOUSE_LL, on_mouse, module, 0);
            if keyboard == 0 || mouse == 0 {
                let _ = ready_sender.send(Err("Windows refused the keyboard or mouse hook".to_string()));
            } else {
                if !observe {
                    crate::own_keys::open();
                }
                let _ = ready_sender.send(Ok(GetCurrentThreadId()));
                let mut message = Message::default();
                while GetMessageW(&mut message, 0, 0, 0) > 0 {
                    if message.message == crate::device_input::WM_INPUT {
                        crate::own_keys::on_message(message.lparam);
                    }
                    DispatchMessageW(&message);
                }
                if !observe {
                    crate::own_keys::close();
                }
            }
            for hook in [keyboard, mouse] {
                if hook != 0 {
                    UnhookWindowsHookEx(hook);
                }
            }
            STATE.with(|state| *state.borrow_mut() = None);
        });
        let thread = thread.map_err(|error| format!("the input thread did not start: {error}"))?;
        match ready.recv() {
            Ok(Ok(thread_id)) => {
                // The gamepad thread has its own state for `handle`. Its answer does not matter: a press of a gamepad cannot be held back.
                let state_engine = pad_engine.clone();
                let prepare = move || STATE.with(|state| *state.borrow_mut() = Some(HookState { engine: state_engine, sender: pad_sender, observe, last_event: Cell::new(Instant::now()) }));
                let gamepads = GamepadWatch::start(pad_engine, prepare, |event| {
                    handle(event.key, event.pressed, Origin::Other);
                });
                if let Err(problem) = &gamepads {
                    haribol_core::log::warning("Gamepad", problem);
                }
                Ok(InputHooks { thread_id, thread: Some(thread), _gamepads: gamepads.ok() })
            }
            Ok(Err(problem)) => Err(problem),
            Err(_) => Err("the input thread stopped before the hooks were ready".to_string()),
        }
    }
}

impl Drop for InputHooks {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

fn keyboard_input(code: u16, extended: bool, pressed: bool) -> Input {
    let scan = unsafe { MapVirtualKeyW(code as u32, 0) } as u16;
    let flags = if extended { KEYEVENTF_EXTENDEDKEY } else { 0 } | if pressed { 0 } else { KEYEVENTF_KEYUP };
    Input { kind: INPUT_KEYBOARD, data: InputData { keyboard: KeyboardInput { code, scan, flags, time: 0, extra_info: SIGNATURE } } }
}

fn mouse_input(flags: u32, data: i32) -> Input {
    Input { kind: INPUT_MOUSE, data: InputData { mouse: MouseInput { dx: 0, dy: 0, data: data as u32, flags, time: 0, extra_info: SIGNATURE } } }
}

/// The input for a press or a release of one key. A wheel step has only a press.
fn key_input(key: Key, pressed: bool) -> Option<Input> {
    if let Some((code, extended)) = code_of(key) {
        return Some(keyboard_input(code, extended, pressed));
    }
    let (down, up, data) = match key.name().as_str() {
        "LButton" => (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, 0),
        "RButton" => (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, 0),
        "MButton" => (MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP, 0),
        "XButton1" => (MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, 1),
        "XButton2" => (MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, 2),
        "WheelUp" => (MOUSEEVENTF_WHEEL, 0, WHEEL_DELTA),
        "WheelDown" => (MOUSEEVENTF_WHEEL, 0, -WHEEL_DELTA),
        "WheelRight" => (MOUSEEVENTF_HWHEEL, 0, WHEEL_DELTA),
        "WheelLeft" => (MOUSEEVENTF_HWHEEL, 0, -WHEEL_DELTA),
        _ => return None,
    };
    let flags = if pressed { down } else { up };
    (flags != 0).then(|| mouse_input(flags, data))
}

/// Sends all inputs as one block, so no key of the user comes between them.
fn send(inputs: &[Input]) -> Result<(), String> {
    if inputs.is_empty() {
        return Ok(());
    }
    SENDING.store(true, Ordering::Relaxed);
    let sent = unsafe { SendInput(inputs.len() as u32, inputs.as_ptr(), std::mem::size_of::<Input>() as i32) };
    SENDING.store(false, Ordering::Relaxed);
    if sent as usize == inputs.len() {
        Ok(())
    } else {
        Err(format!("Windows took only {sent} of {} input events", inputs.len()))
    }
}

/// Sends presses and releases of keys, for the rules that change keys.
pub fn send_events(events: &[KeyEvent]) -> Result<(), String> {
    let inputs: Vec<Input> = events.iter().filter_map(|event| key_input(event.key, event.pressed)).collect();
    send(&inputs)
}

fn mask_inputs() -> [Input; 2] {
    [keyboard_input(MASK_CODE, false, true), keyboard_input(MASK_CODE, false, false)]
}

/// Sends the key without meaning. See `InputMessage::Mask`.
pub fn send_mask() -> Result<(), String> {
    send(&mask_inputs())
}

/// Releases modifier keys for the programs while the user still holds them. The key without meaning comes first, so that no menu opens.
pub(crate) fn release_quietly(keys: &[Key]) -> Result<(), String> {
    let releases: Vec<Input> = keys.iter().filter_map(|key| key_input(*key, false)).collect();
    if releases.is_empty() { Ok(()) } else { send(&[&mask_inputs()[..], &releases].concat()) }
}

/// Sends a key together with one modifier key, for example Ctrl+C, also while the user holds other modifier keys for a hotkey. Those go up for the moment and come down again, so the program sees only the two keys.
pub fn send_chord(modifier: Key, key: Key) -> Result<(), String> {
    let wanted = modifier.modifier_kind();
    let held: Vec<Key> = Key::all().into_iter().filter(|other| other.is_sided_modifier() && code_of(*other).is_some_and(|(code, _)| unsafe { GetAsyncKeyState(code as i32) } < 0)).collect();
    let (same, others): (Vec<Key>, Vec<Key>) = held.into_iter().partition(|other| other.modifier_kind() == wanted);
    let mut inputs: Vec<Input> = others.iter().filter_map(|other| key_input(*other, false)).collect();
    if same.is_empty() {
        inputs.extend(key_input(modifier, true));
    }
    inputs.extend([true, false].into_iter().filter_map(|pressed| key_input(key, pressed)));
    if same.is_empty() {
        inputs.extend(key_input(modifier, false));
    }
    inputs.extend(others.iter().filter_map(|other| key_input(*other, true)));
    send(&inputs)
}

/// Sends one press and release of a key, with the modifier keys as they are.
pub fn tap_key(key: Key) -> Result<(), String> {
    let inputs: Vec<Input> = [true, false].into_iter().filter_map(|pressed| key_input(key, pressed)).collect();
    if inputs.is_empty() {
        return Err(format!("Windows cannot send the key {}", key.name()));
    }
    send(&inputs)
}

/// Sends one press and release of a keyboard key without the mark of Haribol, so the hooks take it as a key of the user. Only the self test uses it.
pub(crate) fn tap_unmarked(key: Key) -> Result<(), String> {
    if code_of(key).is_none() {
        return Err(format!("{} is not a keyboard key", key.name()));
    }
    send_unmarked(&[KeyEvent::press(key), KeyEvent::release(key)])
}

/// The same for some presses and releases of keyboard keys in one block.
pub(crate) fn send_unmarked(events: &[KeyEvent]) -> Result<(), String> {
    let mut inputs: Vec<Input> = events.iter().filter_map(|event| code_of(event.key).map(|(code, extended)| keyboard_input(code, extended, event.pressed))).collect();
    for input in &mut inputs {
        input.data.keyboard.extra_info = 0;
    }
    send(&inputs)
}

/// The key sender for actions.
pub struct WindowsKeySender {
    pub engine: SharedEngine,
}

impl KeySender for WindowsKeySender {
    fn tap(&self, key: Key, keep_modifiers: bool) -> Result<(), String> {
        if keep_modifiers {
            return tap_key(key);
        }
        let held = lock(&self.engine).held_modifiers();
        let mut inputs = Vec::new();
        let needs_mask = held.iter().any(|modifier| matches!(modifier.modifier_kind(), Some(ModifierKind::Alt | ModifierKind::Win)));
        if needs_mask {
            inputs.extend(mask_inputs());
        }
        inputs.extend(held.iter().filter_map(|modifier| key_input(*modifier, false)));
        let tap: Vec<Input> = [true, false].into_iter().filter_map(|pressed| key_input(key, pressed)).collect();
        if tap.is_empty() {
            return Err(format!("Windows cannot send the key {}", key.name()));
        }
        inputs.extend(tap);
        inputs.extend(held.iter().filter_map(|modifier| key_input(*modifier, true)));
        if needs_mask {
            // Alt or Win is pressed again here. Without a key after it, its release by the user opens a menu.
            inputs.extend(mask_inputs());
        }
        send(&inputs)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_input_block_has_the_size_that_windows_expects() {
        let expected = if cfg!(target_pointer_width = "64") { 40 } else { 28 };
        assert_eq!(std::mem::size_of::<Input>(), expected);
    }

    #[test]
    fn mouse_messages_become_key_names() {
        assert_eq!(mouse_event(WM_XBUTTONDOWN, 2 << 16), Some(("XButton2", true)));
        assert_eq!(mouse_event(WM_XBUTTONUP, 1 << 16), Some(("XButton1", false)));
        assert_eq!(mouse_event(WM_MOUSEWHEEL, (120u16 as u32) << 16), Some(("WheelUp", true)));
        assert_eq!(mouse_event(WM_MOUSEWHEEL, ((-120i16) as u16 as u32) << 16), Some(("WheelDown", true)));
        assert_eq!(mouse_event(0x0200, 0), None, "a pointer move is not a key");
    }

    #[test]
    fn the_key_hints_hear_each_change_once_and_never_which_key() {
        let (sender, receiver) = mpsc::channel();
        let held = |names: &[&str]| HeldModifiers::of(names.iter().filter_map(|name| Key::from_name(name)));
        watch_hints(false);
        // Typing without modifier keys, then Win with repeats, two other keys, the release, and Win with one key again.
        for (names, is_other_key) in [(&[][..], true), (&["LWin"], false), (&["LWin"], false), (&["LWin"], true), (&["LWin"], true), (&["LWin", "LShift"], false), (&[], false), (&["LWin"], false), (&["LWin"], true)] {
            tell_hints(&sender, held(names), is_other_key);
        }
        let win = || InputMessage::HintModifiers(held(&["LWin"]));
        assert_eq!(receiver.try_iter().collect::<Vec<_>>(), [win(), InputMessage::HintKey, InputMessage::HintModifiers(held(&["LWin", "LShift"])), InputMessage::HintModifiers(held(&[])), win(), InputMessage::HintKey]);
        watch_hints(false);
    }

    /// The wish of the history is one for the whole process, so two tests that change it must not run at the same time.
    static HISTORY_TEST: std::sync::Mutex<()> = std::sync::Mutex::new(());

    /// The whole way through the hook function, with an engine of its own and invented keys. Nothing is sent to Windows.
    #[test]
    fn the_key_history_gets_no_letter_and_nothing_while_it_is_off() {
        let _alone = HISTORY_TEST.lock().unwrap_or_else(|error| error.into_inner());
        let (sender, receiver) = mpsc::channel();
        let engine: SharedEngine = Default::default();
        let id = lock(&engine).subscribe(haribol_core::hotkey::Hotkey::parse("^E").unwrap(), None, false);
        STATE.with(|state| *state.borrow_mut() = Some(HookState { engine, sender, observe: false, last_event: Cell::new(Instant::now()) }));
        let key = |name: &str| Key::from_name(name).unwrap();
        let tap = |name: &str, origin: Origin| [true, false].map(|pressed| handle(key(name), pressed, origin));
        // The other messages (a hotkey, the key without meaning) do not matter here.
        let told = || receiver.try_iter().filter_map(|message| if let InputMessage::HistoryPress(press) = message { Some(press) } else { None }).map(|press| (press.pressed.key.name(), press.binding, press.place)).collect::<Vec<_>>();
        let type_all = || {
            tap("P", Origin::Keyboard);
            tap("F5", Origin::Keyboard);
            tap("F6", Origin::Other);
            handle(key("LShift"), true, Origin::Keyboard);
            tap("1", Origin::Keyboard);
            handle(key("LShift"), false, Origin::Keyboard);
            handle(key("LCtrl"), true, Origin::Keyboard);
            tap("E", Origin::Keyboard);
            handle(key("LCtrl"), false, Origin::Keyboard);
            tap("LButton", Origin::Mouse(3, 4));
        };
        let entry = |name: &str| (name.to_string(), None, None);
        let (hotkey, click) = (("E".to_string(), Some(id), None), ("LButton".to_string(), None, Some((3, 4))));
        watch_history(None);
        type_all();
        assert_eq!(told(), []);
        watch_history(Some((Shows::All, false)));
        type_all();
        assert_eq!(told(), [entry("F5"), hotkey.clone(), click.clone()]);
        watch_history(Some((Shows::Mouse, true)));
        type_all();
        assert_eq!(told(), [click.clone()]);
        watch_history(Some((Shows::All, true)));
        type_all();
        assert_eq!(told(), [entry("P"), entry("F5"), entry("1"), hotkey, click]);
        watch_history(None);
        STATE.with(|state| *state.borrow_mut() = None);
    }

    /// Typed text never leaves the hook with the default settings: alone, with Shift, with AltGr, and after each new start of the history.
    #[test]
    fn typed_text_stays_in_the_hook_also_after_the_history_went_off_and_on() {
        let _alone = HISTORY_TEST.lock().unwrap_or_else(|error| error.into_inner());
        let (sender, receiver) = mpsc::channel();
        STATE.with(|state| *state.borrow_mut() = Some(HookState { engine: Default::default(), sender, observe: false, last_event: Cell::new(Instant::now()) }));
        let key = |name: &str| Key::from_name(name).unwrap();
        let typed: Vec<Key> = ('A'..='Z').chain('0'..='9').map(|sign| sign.to_string()).chain(["Space", ";", "/", "`", "[", "\\", "]", "'", ",", "-", ".", "="].map(String::from)).chain((0..10).map(|digit| format!("Numpad{digit}"))).map(|name| key(&name)).collect();
        let type_all = || {
            for held in [&[][..], &["LShift"], &["RShift"], &["RAlt"], &["LCtrl", "RAlt"], &["LShift", "LCtrl", "RAlt"]] {
                held.iter().for_each(|name| { handle(key(name), true, Origin::Keyboard); });
                typed.iter().for_each(|typed_key| [true, true, false].into_iter().for_each(|pressed| { handle(*typed_key, pressed, Origin::Keyboard); }));
                held.iter().rev().for_each(|name| { handle(key(name), false, Origin::Keyboard); });
            }
        };
        let presses = || receiver.try_iter().filter(|message| matches!(message, InputMessage::HistoryPress(_))).count();
        let defaults = haribol_core::key_history::HistorySettings::read(|_| None);
        for has_letters_before in [false, true, false] {
            // The user had letters on, turned the history off, and starts it again with the default settings.
            watch_history(Some((Shows::All, has_letters_before)));
            watch_history(None);
            type_all();
            assert_eq!(presses(), 0, "nothing while it is off");
            // Shift is already down at the start of the history.
            handle(key("LShift"), true, Origin::Keyboard);
            watch_history(Some((defaults.shows, defaults.has_letters)));
            handle(key("P"), true, Origin::Keyboard);
            handle(key("P"), false, Origin::Keyboard);
            handle(key("LShift"), false, Origin::Keyboard);
            type_all();
            assert_eq!(presses(), 0, "no typed text with the default settings");
            // The history does work: a key that writes nothing comes out.
            handle(key("F5"), true, Origin::Keyboard);
            handle(key("F5"), false, Origin::Keyboard);
            assert_eq!(presses(), 1);
        }
        watch_history(None);
        STATE.with(|state| *state.borrow_mut() = None);
    }

    #[test]
    fn letters_and_signs_are_typing() {
        assert!([0x41, 0x5A, 0xBA, 0xDE, 0xE2].into_iter().all(is_letter_key));
        // Space, a digit, Win, a number of the number block, F1 and Shift.
        assert!(![0x20, 0x31, 0x5B, 0x60, 0x70, 0xA0].into_iter().any(is_letter_key));
    }

    #[test]
    fn a_wheel_step_has_no_release_input() {
        let wheel = Key::from_name("WheelUp").unwrap();
        assert!(key_input(wheel, true).is_some() && key_input(wheel, false).is_none());
    }
}
