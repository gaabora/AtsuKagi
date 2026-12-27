//! Puts simulated fingers on the screen, and writes the gestures of the precision touchpad into the registry of the user.
//! Windows drops a finger that sends nothing for a moment, so an own thread sends the last place again and again while the fingers are down.

use crate::api::NativeRect;
use crate::window_api::Point;
use haribol_core::touch::{TouchScreen, FINGER_LIMIT};
use std::sync::mpsc;
use std::time::Duration;

const PT_TOUCH: u32 = 2;
const FEEDBACK_DEFAULT: u32 = 1;
const IN_RANGE: u32 = 0x2;
const IN_CONTACT: u32 = 0x4;
const DOWN: u32 = 0x1_0000;
const UPDATE: u32 = 0x2_0000;
const UP: u32 = 0x4_0000;
/// The contact area, the orientation and the pressure are valid.
const MASK: u32 = 1 | 2 | 4;
const FRAME: Duration = Duration::from_millis(17);
const HKEY_CURRENT_USER: isize = 0x8000_0001_u32 as i32 as isize;
const REG_DWORD: u32 = 4;
const TOUCHPAD_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\PrecisionTouchPad";

/// POINTER_TOUCH_INFO of Windows, with POINTER_INFO at its start.
#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Finger {
    pointer_type: u32,
    id: u32,
    frame: u32,
    flags: u32,
    device: isize,
    target: isize,
    place: Point,
    place_himetric: Point,
    place_raw: Point,
    place_himetric_raw: Point,
    time: u32,
    history: u32,
    input_data: i32,
    key_states: u32,
    performance: u64,
    button_change: i32,
    /// POINTER_INFO ends at a multiple of eight bytes.
    padding: u32,
    touch_flags: u32,
    touch_mask: u32,
    contact: NativeRect,
    contact_raw: NativeRect,
    orientation: u32,
    pressure: u32,
}

#[link(name = "user32")]
extern "system" {
    fn InitializeTouchInjection(count: u32, feedback: u32) -> i32;
    fn InjectTouchInput(count: u32, fingers: *const Finger) -> i32;
}

#[link(name = "advapi32")]
extern "system" {
    fn RegSetKeyValueW(key: isize, sub_key: *const u16, name: *const u16, kind: u32, data: *const u32, size: u32) -> i32;
}

enum Command {
    Down { fingers: i32, radius: i32, point: (i32, i32) },
    Move((i32, i32)),
    Up,
}

fn inject(fingers: i32, radius: i32, (left, top): (i32, i32), flags: u32) -> bool {
    let contact = NativeRect { left: left - radius, top: top - radius, right: left + radius, bottom: top + radius };
    let list: Vec<Finger> = (0..fingers as u32).map(|id| Finger { pointer_type: PT_TOUCH, id, flags, place: Point { x: left, y: top }, touch_mask: MASK, contact, orientation: 90, pressure: 250, ..Finger::default() }).collect();
    unsafe { InjectTouchInput(list.len() as u32, list.as_ptr()) != 0 }
}

fn run(commands: &mpsc::Receiver<Command>, on_problem: impl Fn(String)) {
    let mut is_started = false;
    let mut touching: Option<(i32, i32, (i32, i32))> = None;
    loop {
        let command = if touching.is_some() {
            commands.recv_timeout(FRAME)
        } else {
            commands.recv().map_err(|_| mpsc::RecvTimeoutError::Disconnected)
        };
        match command {
            Ok(Command::Down { fingers, radius, point }) => {
                is_started = is_started || unsafe { InitializeTouchInjection(FINGER_LIMIT as u32, FEEDBACK_DEFAULT) } != 0;
                if is_started && inject(fingers, radius, point, DOWN | IN_RANGE | IN_CONTACT) {
                    touching = Some((fingers, radius, point));
                } else {
                    on_problem(format!("Windows did not take the touch input: {}", std::io::Error::last_os_error()));
                }
            }
            Ok(Command::Move(point)) => {
                // The next frame sends it, so a fast mouse does not send more than Windows takes.
                if let Some((_, _, last)) = touching.as_mut() {
                    *last = point;
                }
            }
            Ok(Command::Up) | Err(mpsc::RecvTimeoutError::Disconnected) => {
                if let Some((fingers, radius, point)) = touching.take() {
                    inject(fingers, radius, point, UPDATE | IN_RANGE | IN_CONTACT);
                    inject(fingers, radius, point, UP);
                }
                if matches!(command, Err(mpsc::RecvTimeoutError::Disconnected)) {
                    return;
                }
                continue;
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {}
        }
        if let Some((fingers, radius, point)) = touching {
            // Windows can end the touch itself, for example on the lock screen.
            if !inject(fingers, radius, point, UPDATE | IN_RANGE | IN_CONTACT) {
                touching = None;
            }
        }
    }
}

pub struct WindowsTouch {
    commands: mpsc::Sender<Command>,
}

impl WindowsTouch {
    /// `on_problem` gets a sentence for the user, on the thread of the fingers.
    pub fn start(on_problem: impl Fn(String) + Send + 'static) -> WindowsTouch {
        let (commands, receiver) = mpsc::channel();
        std::thread::spawn(move || run(&receiver, on_problem));
        WindowsTouch { commands }
    }

    fn send(&self, command: Command) {
        let _ = self.commands.send(command);
    }
}

impl TouchScreen for WindowsTouch {
    fn down(&self, fingers: i32, radius: i32, point: (i32, i32)) {
        self.send(Command::Down { fingers, radius, point });
    }

    fn move_to(&self, point: (i32, i32)) {
        self.send(Command::Move(point));
    }

    fn up(&self) {
        self.send(Command::Up);
    }
}

/// Writes one setting of the precision touchpad for this user.
pub fn write_touchpad_setting(name: &str, value: u32) -> Result<(), String> {
    let wide = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<u16>>();
    match unsafe { RegSetKeyValueW(HKEY_CURRENT_USER, wide(TOUCHPAD_KEY).as_ptr(), wide(name).as_ptr(), REG_DWORD, &value, 4) } {
        0 => Ok(()),
        error => Err(format!("cannot write the touchpad setting {name}: {}", std::io::Error::from_raw_os_error(error))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_finger_has_the_layout_of_windows() {
        assert_eq!(std::mem::size_of::<Finger>(), 144);
        assert_eq!((std::mem::offset_of!(Finger, performance), std::mem::offset_of!(Finger, touch_flags), std::mem::offset_of!(Finger, contact), std::mem::offset_of!(Finger, pressure)), (80, 96, 104, 140));
    }
}