//! The icon of Haribol itself in the tray: `assets/app.ico`, and `assets/disabled.ico` while the hotkeys are off. The right click has the menu; the other clicks and the wheel run the actions of `haribol_core::tray_clicks`.
//! It has its own thread with a hidden window, like the icon of the workspaces. It follows `includes/TrayIconActions.ahk` and the tray menu of `includes/AKApp.ahk`.

use crate::api::*;
use crate::input::InputMessage;
use crate::input_api::{GetAsyncKeyState, GetCurrentThreadId, PostThreadMessageW, WM_LBUTTONDOWN, WM_MOUSEMOVE, WM_QUIT};
use crate::icon_window::{self, IconMessage};
use crate::tray_icon::{choose, notify, wide, AppendMenuW, Choose, CreatePopupMenu, DestroyIcon, LOOK_SECONDS, MF_CHECKED, MF_SEPARATOR, NIM_ADD, NIM_DELETE, NIM_MODIFY, SM_CXSMICON, WM_APP, WM_LBUTTONUP, WM_RBUTTONUP};
use crate::window_api::{DestroyWindow, GetCursorPos, GetSystemMetrics, Point};
use crate::workspace_windows::is_taskbar_window;
use haribol_core::automations::MenuLine;
use haribol_core::input::Condition;
use haribol_core::tray_clicks::{IconActions, IconClicks, IconMouse};
use haribol_core::WindowId;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

const WM_LBUTTONDBLCLK: isize = 0x203;
const WM_MBUTTONUP: isize = 0x208;
const IMAGE_ICON: u32 = 1;
const LR_LOADFROMFILE: u32 = 0x10;
/// The plain icon of a program, for a missing file.
const IDI_APPLICATION: usize = 32512;
const TIP: &str = "Haribol!";
const OBSERVE_TIP: &str = "Haribol! (only observes)";
/// The first line of the menu without `--live`.
const OBSERVE_LINE: &str = "Only observes: hotkeys and window actions are off";
const RELOAD_LINE: usize = 1;
const DISABLE_LINE: usize = 2;
const EXIT_LINE: usize = 3;
/// The first line of an action.
const ACTION_LINE: usize = 10;
/// The first line of the automations.
const AUTOMATION_LINE: usize = 1000;
const MF_GRAYED: u32 = 0x1;
const MF_POPUP: u32 = 0x10;
/// While the pointer is over the icon, its place is checked this often.
const HOVER_CHECK_MS: u64 = 100;
/// After a longer time without the pointer the window of the user from before is too old.
const HOVER_GAP: Duration = Duration::from_millis(2000);

/// NOTIFYICONIDENTIFIER, 64 bit.
#[repr(C)]
struct IconIdentifier {
    size: u32,
    hwnd: Hwnd,
    id: u32,
    guid: [u8; 16],
}

#[link(name = "shell32")]
extern "system" {
    fn Shell_NotifyIconGetRect(identifier: *const IconIdentifier, rect: *mut NativeRect) -> i32;
}

#[link(name = "user32")]
extern "system" {
    fn LoadImageW(instance: isize, name: *const u16, kind: u32, width: i32, height: i32, flags: u32) -> isize;
    fn LoadIconW(instance: isize, name: usize) -> isize;
    fn GetDoubleClickTime() -> u32;
    fn GetForegroundWindow() -> Hwnd;
}

/// What the icon tells the main thread.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum AppIconEvent {
    /// `settings`, `overview` or an action text.
    Action(String),
    Suspend,
    Reload,
    Exit,
}

#[derive(Default)]
struct Shared {
    actions: Mutex<IconActions>,
    /// The submenu of the automations. Empty: there is no submenu.
    automations: Mutex<Vec<MenuLine>>,
    is_suspended: AtomicBool,
    /// The place of the icon while the pointer is over it. The hook thread reads it for the wheel.
    place: Mutex<Option<NativeRect>>,
    /// The active window from before the pointer came over the icon: a click on the icon can make the taskbar active.
    user_window: Mutex<Option<WindowId>>,
    /// The tray took the icon, for a check.
    is_shown: AtomicBool,
}

impl Shared {
    fn is_pointer_over(&self) -> bool {
        let Some(place) = self.place.lock().ok().and_then(|place| place.as_ref().map(|rect| (rect.left, rect.top, rect.right, rect.bottom))) else {
            return false;
        };
        let mut point = Point::default();
        unsafe { GetCursorPos(&mut point) != 0 && point.x >= place.0 && point.x < place.2 && point.y >= place.1 && point.y < place.3 }
    }
}

/// The icon. It goes away when this value is dropped.
pub struct AppIcon {
    shared: Arc<Shared>,
    thread_id: u32,
    /// The hidden window that gets the clicks.
    pub(crate) window: Hwnd,
    thread: Option<JoinHandle<()>>,
}

/// An icon file at the small icon size, or the plain icon of a program. The second value is true for an icon that must be given back.
fn load(file: &Path) -> (isize, bool) {
    let size = unsafe { GetSystemMetrics(SM_CXSMICON) };
    match unsafe { LoadImageW(0, wide(&file.to_string_lossy()).as_ptr(), IMAGE_ICON, size, size, LR_LOADFROMFILE) } {
        0 => (unsafe { LoadIconW(0, IDI_APPLICATION) }, false),
        icon => (icon, true),
    }
}

fn held_modifiers() -> Vec<&'static str> {
    [("Ctrl", 0x11), ("Shift", 0x10), ("Alt", 0x12), ("Win", 0x5B), ("Win", 0x5C)].into_iter().filter(|(_, code)| unsafe { GetAsyncKeyState(*code) } < 0).map(|(name, _)| name).fold(Vec::new(), |mut names, name| {
        if !names.contains(&name) {
            names.push(name);
        }
        names
    })
}

/// Adds lines and their own menus. Each action goes to the end of `actions`, and its place there is its number.
fn add_lines<'line>(menu: isize, lines: &'line [MenuLine], actions: &mut Vec<&'line str>) {
    for line in lines {
        let checked = if line.is_checked { MF_CHECKED } else { 0 };
        let label = wide(&line.label.replace('&', "&&"));
        unsafe {
            if !line.lines.is_empty() {
                let inner = CreatePopupMenu();
                add_lines(inner, &line.lines, actions);
                AppendMenuW(menu, MF_POPUP | checked, inner as usize, label.as_ptr());
            } else if let Some(action) = &line.action {
                AppendMenuW(menu, checked, AUTOMATION_LINE + actions.len(), label.as_ptr());
                actions.push(action);
            } else {
                AppendMenuW(menu, MF_GRAYED | checked, 0, label.as_ptr());
            }
        }
    }
}

/// The menu of the icon. `actions` gets the actions of the automations. Without `is_live` only Reload and Exit can be chosen.
fn menu<'line>(lines: &[(&str, &str)], automations: &'line [MenuLine], actions: &mut Vec<&'line str>, is_suspended: bool, is_live: bool) -> isize {
    let off = if is_live { 0 } else { MF_GRAYED };
    unsafe {
        let menu = CreatePopupMenu();
        if !is_live {
            AppendMenuW(menu, MF_GRAYED, 0, wide(OBSERVE_LINE).as_ptr());
            AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null());
        }
        for (place, (label, _)) in lines.iter().enumerate() {
            AppendMenuW(menu, off, ACTION_LINE + place, wide(label).as_ptr());
        }
        if !automations.is_empty() {
            let inner = CreatePopupMenu();
            add_lines(inner, automations, actions);
            AppendMenuW(menu, MF_POPUP, inner as usize, wide("Automations").as_ptr());
        }
        if !lines.is_empty() || !automations.is_empty() {
            AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null());
        }
        AppendMenuW(menu, 0, RELOAD_LINE, wide("Reload").as_ptr());
        AppendMenuW(menu, off | if is_suspended { MF_CHECKED } else { 0 }, DISABLE_LINE, wide("Disable").as_ptr());
        AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null());
        AppendMenuW(menu, 0, EXIT_LINE, wide("Exit").as_ptr());
        menu
    }
}

/// The pointer is over the icon: the window of the user and the place of the icon are kept.
fn on_hover(hwnd: Hwnd, shared: &Shared, hovered_at: &mut Option<Instant>) {
    let active = unsafe { GetForegroundWindow() };
    if let Ok(mut user_window) = shared.user_window.lock() {
        if active != 0 && !is_taskbar_window(active as WindowId) {
            *user_window = Some(active as WindowId);
        } else if hovered_at.is_none_or(|time| time.elapsed() > HOVER_GAP) {
            *user_window = None;
        }
    }
    *hovered_at = Some(Instant::now());
    if let Ok(mut place) = shared.place.lock() {
        if place.is_none() {
            let identifier = IconIdentifier { size: std::mem::size_of::<IconIdentifier>() as u32, hwnd, id: 1, guid: [0; 16] };
            let mut rect = NativeRect::default();
            *place = (unsafe { Shell_NotifyIconGetRect(&identifier, &mut rect) } == 0).then_some(rect);
        }
    }
}

impl AppIcon {
    /// `folder` has the two icon files. `lines` are the labels and actions of more lines of the menu. Without `is_live` the icon runs no action, and the left click opens the menu too.
    pub fn start(events: mpsc::Sender<InputMessage>, folder: PathBuf, lines: &'static [(&'static str, &'static str)], actions: IconActions, is_live: bool) -> Result<AppIcon, String> {
        AppIcon::start_with(events, folder, lines, actions, is_live, choose)
    }

    pub(crate) fn start_with(events: mpsc::Sender<InputMessage>, folder: PathBuf, lines: &'static [(&'static str, &'static str)], actions: IconActions, is_live: bool, choose: Choose) -> Result<AppIcon, String> {
        let shared = Arc::new(Shared { actions: Mutex::new(actions), ..Shared::default() });
        let (thread_shared, (ready_sender, ready)) = (shared.clone(), mpsc::channel::<Option<(u32, Hwnd)>>());
        let thread = std::thread::spawn(move || unsafe {
            let shared = thread_shared;
            let hwnd = icon_window::open("Haribol icon");
            let _ = ready_sender.send((hwnd != 0).then(|| (GetCurrentThreadId(), hwnd)));
            if hwnd == 0 {
                return;
            }
            let icons = [load(&folder.join("app.ico")), load(&folder.join("disabled.ico"))];
            let send = |event| {
                let _ = events.send(InputMessage::AppIcon(event));
            };
            let (started, mut clicks) = (Instant::now(), IconClicks::default());
            // The state that the tray shows now.
            let mut shown: Option<bool> = None;
            let (mut checked_at, mut hovered_at) = (Instant::now(), None);
            let mut message = Message::default();
            'run: loop {
                let is_over = shared.place.lock().is_ok_and(|place| place.is_some());
                let now = started.elapsed().as_millis() as u64;
                let wait = clicks.wait(now).unwrap_or(2000).min(if is_over { HOVER_CHECK_MS } else { 2000 });
                if !icon_window::has_next() {
                    MsgWaitForMultipleObjects(0, std::ptr::null(), 0, wait as u32, QS_ALLINPUT);
                }
                while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                    if message.message == WM_QUIT {
                        break 'run;
                    }
                    DispatchMessageW(&message);
                }
                while let Some(arrived) = icon_window::next() {
                    let mouse = match arrived {
                        IconMessage::Mouse(event) => match event {
                            WM_RBUTTONUP | WM_LBUTTONUP if event == WM_RBUTTONUP || !is_live => {
                                let automations = shared.automations.lock().map(|lines| lines.clone()).unwrap_or_default();
                                let mut automation_actions = Vec::new();
                                match choose(hwnd, menu(lines, &automations, &mut automation_actions, shared.is_suspended.load(Ordering::Relaxed), is_live)) {
                                    RELOAD_LINE => send(AppIconEvent::Reload),
                                    DISABLE_LINE => send(AppIconEvent::Suspend),
                                    EXIT_LINE => send(AppIconEvent::Exit),
                                    line if line >= AUTOMATION_LINE => {
                                        if let Some(action) = automation_actions.get(line - AUTOMATION_LINE) {
                                            send(AppIconEvent::Action(action.to_string()));
                                        }
                                    }
                                    line => {
                                        if let Some((_, action)) = line.checked_sub(ACTION_LINE).and_then(|place| lines.get(place)) {
                                            send(AppIconEvent::Action(action.to_string()));
                                        }
                                    }
                                }
                                None
                            }
                            WM_LBUTTONUP => Some(IconMouse::LeftUp),
                            WM_LBUTTONDBLCLK => Some(IconMouse::LeftDoubleClick),
                            WM_MBUTTONUP => Some(IconMouse::MiddleUp),
                            event if event == WM_LBUTTONDOWN as isize => Some(IconMouse::LeftDown),
                            event if event == WM_MOUSEMOVE as isize => {
                                on_hover(hwnd, &shared, &mut hovered_at);
                                None
                            }
                            _ => None,
                        },
                        IconMessage::TaskbarCreated => {
                            shown = None;
                            None
                        }
                    };
                    if let (Some(mouse), Ok(actions)) = (mouse, shared.actions.lock()) {
                        if let Some(action) = clicks.on_mouse(mouse, &held_modifiers(), &actions, started.elapsed().as_millis() as u64, u64::from(GetDoubleClickTime())) {
                            send(AppIconEvent::Action(action));
                        }
                    }
                }
                if let Some(action) = clicks.due(started.elapsed().as_millis() as u64) {
                    send(AppIconEvent::Action(action));
                }
                if is_over && !shared.is_pointer_over() {
                    if let Ok(mut place) = shared.place.lock() {
                        *place = None;
                    }
                }
                let is_suspended = shared.is_suspended.load(Ordering::Relaxed);
                // Now and then the icon is set again; that adds an icon that Explorer lost.
                if shown != Some(is_suspended) || checked_at.elapsed() >= Duration::from_secs(LOOK_SECONDS) {
                    let is_taken = notify(if shown.is_none() { NIM_ADD } else { NIM_MODIFY }, hwnd, Some((icons[usize::from(is_suspended)].0, if is_live { TIP } else { OBSERVE_TIP })));
                    shared.is_shown.store(is_taken, Ordering::Relaxed);
                    (shown, checked_at) = (Some(is_suspended), Instant::now());
                }
            }
            notify(NIM_DELETE, hwnd, None);
            DestroyWindow(hwnd);
            for (icon, _) in icons.into_iter().filter(|(_, is_own)| *is_own) {
                DestroyIcon(icon);
            }
        });
        match ready.recv() {
            Ok(Some((thread_id, window))) => Ok(AppIcon { shared, thread_id, window, thread: Some(thread) }),
            _ => Err("Windows made no window for the icon of Haribol".to_string()),
        }
    }

    pub fn set_suspended(&self, is_suspended: bool) {
        self.shared.is_suspended.store(is_suspended, Ordering::Relaxed);
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
    }

    /// The submenu of the automations for the next opening of the menu.
    pub fn set_automations(&self, lines: Vec<MenuLine>) {
        if let Ok(mut known) = self.shared.automations.lock() {
            *known = lines;
        }
    }

    /// True when the tray took the icon.
    pub fn is_shown(&self) -> bool {
        self.shared.is_shown.load(Ordering::Relaxed)
    }

    /// The config changed.
    pub fn set_actions(&self, actions: IconActions) {
        if let Ok(mut known) = self.shared.actions.lock() {
            *known = actions;
        }
    }

    /// True while the pointer is over the icon, for its wheel hotkeys.
    pub fn is_pointer_over(&self) -> Condition {
        let shared = self.shared.clone();
        Arc::new(move || shared.is_pointer_over())
    }

    /// The window to put back in front before an action runs, because the action is for the active window and the click made the taskbar active. None: nothing to do.
    pub fn window_to_return_to(&self) -> Option<WindowId> {
        let active = unsafe { GetForegroundWindow() };
        self.shared.user_window.lock().ok().and_then(|window| *window).filter(|_| active == 0 || is_taskbar_window(active as WindowId))
    }
}

impl Drop for AppIcon {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_two_icon_files_load() {
        assert_eq!(std::mem::size_of::<IconIdentifier>(), 40);
        let folder = Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join("..").join("assets");
        for name in ["app.ico", "disabled.ico"] {
            let (icon, is_own) = load(&folder.join(name));
            assert!(icon != 0 && is_own, "{name}");
            unsafe { DestroyIcon(icon) };
        }
        let (plain, is_own) = load(&folder.join("no such file.ico"));
        assert!(plain != 0 && !is_own);
    }
}