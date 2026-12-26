//! The icon of the workspaces in the tray of Windows: an arrow towards the active workspace, in its color. A click opens and closes the overview, the right click has the workspaces.
//! It has its own thread with a hidden window, because Windows posts the clicks to a window. It follows `plugins/Workspaces/WorkspaceTray.ahk`.
//! Not here: `Hide this icon` of the menu, because the core does not write the config file.

#![allow(non_snake_case)]

use crate::api::*;
use crate::input::InputMessage;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::paint::Canvas;
use crate::paint_api::{RegisterWindowMessageW, WS_POPUP};
use crate::window_api::{CreateWindowExW, DestroyWindow, GetCursorPos, GetSystemMetrics, Point, WS_EX_TOOLWINDOW};
use haribol_core::tray::{arrow, colors, menu_label, tip};
use std::sync::mpsc;
use std::thread::JoinHandle;

/// The callback message of the icon, to the hidden window.
const ICON_MESSAGE: u32 = 0x8051;
const WM_APP: u32 = 0x8000;
const WM_LBUTTONUP: isize = 0x202;
const WM_RBUTTONUP: isize = 0x205;
const NIM_ADD: u32 = 0;
const NIM_MODIFY: u32 = 1;
const NIM_DELETE: u32 = 2;
/// The message, the icon and the tip of the data count.
const NIF_MESSAGE_ICON_TIP: u32 = 7;
const SM_CXSMICON: i32 = 49;
const MF_CHECKED: u32 = 0x8;
const MF_SEPARATOR: u32 = 0x800;
/// The menu gives the chosen line back and posts no message.
const TPM_RETURNCMD: u32 = 0x100;
const TPM_RIGHTBUTTON: u32 = 0x2;
const OVERVIEW_LINE: usize = 9;
/// The icon is set again this often.
const LOOK_SECONDS: u64 = 10;
const HKEY_CURRENT_USER: isize = 0x8000_0001u32 as i32 as isize;
/// Only a number is a right answer.
const RRF_RT_REG_DWORD: u32 = 0x10;

/// NOTIFYICONDATAW of Windows Vista and later, 64 bit.
#[repr(C)]
struct IconData {
    size: u32,
    hwnd: Hwnd,
    id: u32,
    flags: u32,
    callback_message: u32,
    icon: isize,
    tip: [u16; 128],
    state: u32,
    state_mask: u32,
    info: [u16; 256],
    version: u32,
    info_title: [u16; 64],
    info_flags: u32,
    guid: [u8; 16],
    balloon_icon: isize,
}

#[link(name = "shell32")]
extern "system" {
    fn Shell_NotifyIconW(command: u32, data: *const IconData) -> i32;
}

#[link(name = "user32")]
extern "system" {
    fn DestroyIcon(icon: isize) -> i32;
    fn CreatePopupMenu() -> isize;
    fn AppendMenuW(menu: isize, flags: u32, id: usize, text: *const u16) -> i32;
    fn TrackPopupMenu(menu: isize, flags: u32, x: i32, y: i32, reserved: i32, hwnd: Hwnd, rect: *const NativeRect) -> i32;
    fn DestroyMenu(menu: isize) -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn PostMessageW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> i32;
}

#[link(name = "advapi32")]
extern "system" {
    fn RegGetValueW(key: isize, sub_key: *const u16, value: *const u16, flags: u32, kind: *mut u32, data: *mut u32, size: *mut u32) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

/// True when the taskbar of Windows is light.
fn is_light_taskbar() -> bool {
    let (mut value, mut size) = (0u32, 4u32);
    let (key, name) = (wide("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"), wide("SystemUsesLightTheme"));
    unsafe { RegGetValueW(HKEY_CURRENT_USER, key.as_ptr(), name.as_ptr(), RRF_RT_REG_DWORD, std::ptr::null_mut(), &mut value, &mut size) == 0 && value == 1 }
}

/// The icon of a workspace: a dot in the middle and an arrow towards it, with a thin outline. Returns an icon of Windows that the caller destroys, or 0.
pub fn draw(workspace: u8, color: &str, size: i32, is_light: bool) -> isize {
    let canvas = Canvas::new(size, size);
    canvas.clear();
    let (shape, (main, outline)) = (arrow(workspace, f64::from(size)), colors(color, is_light));
    for (paint, thickness, dot) in [(outline, shape.thickness + 2.0, shape.dot + 1.0), (main, shape.thickness, shape.dot)] {
        canvas.fill_round(shape.middle - dot, shape.middle - dot, 2.0 * dot, 2.0 * dot, dot, paint);
        canvas.lines(&[(shape.middle, shape.middle), shape.tip], paint, thickness);
        canvas.lines(&[shape.left, shape.tip, shape.right], paint, thickness);
    }
    canvas.icon()
}

/// Gives an icon of `draw` back to Windows.
pub fn destroy(icon: isize) {
    if icon != 0 {
        unsafe { DestroyIcon(icon) };
    }
}

/// What the icon shows. The main thread makes it from the switcher.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct TrayScene {
    pub active: u8,
    /// RRGGBB of the active workspace, or empty.
    pub color: String,
    /// The names of the eight workspaces. Empty for a workspace without a name.
    pub names: Vec<String>,
}

/// What the icon tells the main thread.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TrayEvent {
    /// A click on the icon, or the overview line of the menu.
    Overview,
    /// A workspace from the menu.
    Switch(u8),
}

/// The icon. It goes away when this value is dropped.
pub struct TrayIcon {
    scenes: mpsc::Sender<TrayScene>,
    thread_id: u32,
    thread: Option<JoinHandle<()>>,
    last: Option<TrayScene>,
}

struct Shown {
    hwnd: Hwnd,
    icon: isize,
    scene: TrayScene,
    /// The scene and the theme that the tray has now.
    shown: Option<(TrayScene, bool)>,
}

impl Shown {
    fn notify(&self, command: u32, with_icon: bool) -> bool {
        let mut data: IconData = unsafe { std::mem::zeroed() };
        (data.size, data.hwnd, data.id) = (std::mem::size_of::<IconData>() as u32, self.hwnd, 1);
        if with_icon {
            (data.flags, data.callback_message, data.icon) = (NIF_MESSAGE_ICON_TIP, ICON_MESSAGE, self.icon);
            let name = self.scene.names.get(usize::from(self.scene.active).wrapping_sub(1)).map(String::as_str).unwrap_or_default();
            for (place, unit) in tip(self.scene.active, name).encode_utf16().take(127).enumerate() {
                data.tip[place] = unit;
            }
        }
        // A modify of an icon that Explorer lost adds it again.
        unsafe { Shell_NotifyIconW(command, &data) != 0 || (command == NIM_MODIFY && Shell_NotifyIconW(NIM_ADD, &data) != 0) }
    }

    /// Only a new workspace, name, color or theme draws the icon again.
    fn update(&mut self) {
        let now = (self.scene.clone(), is_light_taskbar());
        if self.scene.active == 0 || self.shown.as_ref() == Some(&now) {
            return;
        }
        let (is_new, old) = (self.shown.is_none(), self.icon);
        self.icon = draw(self.scene.active, &self.scene.color, unsafe { GetSystemMetrics(SM_CXSMICON) }, now.1);
        if self.notify(if is_new { NIM_ADD } else { NIM_MODIFY }, true) || is_new {
            self.shown = Some(now);
        }
        if old != 0 {
            unsafe { DestroyIcon(old) };
        }
    }

    /// The menu at the pointer. Returns the chosen line: 1 to 8 for a workspace, 0 for none.
    fn menu(&self) -> usize {
        unsafe {
            let menu = CreatePopupMenu();
            for workspace in 1..=8u8 {
                let name = self.scene.names.get(usize::from(workspace) - 1).map(String::as_str).unwrap_or_default();
                AppendMenuW(menu, if workspace == self.scene.active { MF_CHECKED } else { 0 }, usize::from(workspace), wide(&menu_label(workspace, name)).as_ptr());
            }
            AppendMenuW(menu, MF_SEPARATOR, 0, std::ptr::null());
            AppendMenuW(menu, 0, OVERVIEW_LINE, wide("Overview").as_ptr());
            let mut point = Point::default();
            GetCursorPos(&mut point);
            // Without the focus the menu does not close at a click beside it.
            SetForegroundWindow(self.hwnd);
            let chosen = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, point.x, point.y, 0, self.hwnd, std::ptr::null());
            PostMessageW(self.hwnd, 0, 0, 0);
            DestroyMenu(menu);
            chosen.max(0) as usize
        }
    }
}

impl TrayIcon {
    pub fn start(events: mpsc::Sender<InputMessage>) -> Result<TrayIcon, String> {
        let (scenes, receiver) = mpsc::channel::<TrayScene>();
        let (ready_sender, ready) = mpsc::channel::<Option<u32>>();
        let thread = std::thread::spawn(move || unsafe {
            let hwnd = CreateWindowExW(WS_EX_TOOLWINDOW, wide("STATIC").as_ptr(), wide("Haribol workspace icon").as_ptr(), WS_POPUP, 0, 0, 1, 1, 0, 0, 0, std::ptr::null());
            let _ = ready_sender.send((hwnd != 0).then(|| GetCurrentThreadId()));
            if hwnd == 0 {
                return;
            }
            // Explorer started again: its tray has no icons of other programs any more.
            let taskbar_created = RegisterWindowMessageW(wide("TaskbarCreated").as_ptr());
            let mut shown = Shown { hwnd, icon: 0, scene: TrayScene::default(), shown: None };
            let mut message = Message::default();
            let mut checked_at = std::time::Instant::now();
            'run: loop {
                MsgWaitForMultipleObjects(0, std::ptr::null(), 0, 2000, QS_ALLINPUT);
                while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                    match (message.message, message.lparam) {
                        (WM_QUIT, _) => break 'run,
                        (ICON_MESSAGE, WM_LBUTTONUP) if message.hwnd == hwnd => {
                            let _ = events.send(InputMessage::Tray(TrayEvent::Overview));
                        }
                        (ICON_MESSAGE, WM_RBUTTONUP) if message.hwnd == hwnd => {
                            let _ = match shown.menu() {
                                OVERVIEW_LINE => events.send(InputMessage::Tray(TrayEvent::Overview)),
                                line @ 1..=8 => events.send(InputMessage::Tray(TrayEvent::Switch(line as u8))),
                                _ => Ok(()),
                            };
                        }
                        (code, _) if code == taskbar_created && message.hwnd == hwnd => shown.shown = None,
                        _ => {
                            DispatchMessageW(&message);
                        }
                    }
                }
                if let Some(scene) = receiver.try_iter().last() {
                    shown.scene = scene;
                }
                // The theme of the taskbar can change without a word, so each wait ends with a look.
                shown.update();
                // Explorer can tell its new start to the window itself and not to this loop. So now and then the icon is set again; that adds an icon that Explorer lost.
                if shown.shown.is_some() && checked_at.elapsed() >= std::time::Duration::from_secs(LOOK_SECONDS) {
                    checked_at = std::time::Instant::now();
                    shown.notify(NIM_MODIFY, true);
                }
            }
            shown.notify(NIM_DELETE, false);
            DestroyWindow(hwnd);
            if shown.icon != 0 {
                DestroyIcon(shown.icon);
            }
        });
        match ready.recv() {
            Ok(Some(thread_id)) => Ok(TrayIcon { scenes, thread_id, thread: Some(thread), last: None }),
            _ => Err("Windows made no window for the workspace icon".to_string()),
        }
    }

    /// After a change of the workspaces. The same scene again costs nothing.
    pub fn set_scene(&mut self, scene: TrayScene) {
        if self.last.as_ref() != Some(&scene) {
            self.last = Some(scene.clone());
            let _ = self.scenes.send(scene);
            unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
        }
    }
}

impl Drop for TrayIcon {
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
    fn the_icon_data_has_the_size_of_windows() {
        assert_eq!(std::mem::size_of::<IconData>(), 976);
    }
}
