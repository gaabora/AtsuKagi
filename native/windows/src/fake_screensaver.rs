//! Black windows over the monitors that look like a screensaver. This is no lock: each program still gets its keys and clicks. It follows `plugins/Automations/WindowsFakeScreensaver.ahk`.
//! While the pointer is on a black monitor, a picture of an eye shows in its middle: a click ends everything, a right click ends only this monitor, and the pointer over the eye lets the user look through the black.

use crate::api::*;
use crate::input::tap_key;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::paint::{start as start_paint, Canvas};
use crate::paint_api::{GdipCreateBitmapFromStream, GdipDisposeImage, SHCreateMemStream, WS_POPUP};
use crate::window_api::*;
use haribol_core::automations::ScreensaverStart;
use haribol_core::hotkey::Hotkey;
use haribol_core::input::BindingId;
use haribol_core::runtime::{lock, SharedEngine};
use haribol_core::Rect;
use std::cell::RefCell;
use std::sync::mpsc;
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

const EYE: &[u8] = include_bytes!("../../../assets/eye.png");
/// A static control that is only black, and one that gets mouse messages.
const SS_BLACKRECT: u32 = 0x4;
const SS_NOTIFY: u32 = 0x100;
const WM_LBUTTONUP: u32 = 0x202;
const WM_RBUTTONUP: u32 = 0x205;
const LWA_ALPHA: u32 = 2;
const SW_HIDE: i32 = 0;
const CLICKS_GO_THROUGH: u32 = 0x20;
/// The black while the pointer is over the eye.
const THIN: u8 = 51;
const LOOK_MS: u32 = 100;
/// Above the others, not on the taskbar, with an opacity, and never with the focus.
const CARD_STYLE: u32 = WS_EX_TOPMOST as u32 | WS_EX_TOOLWINDOW | WS_EX_LAYERED as u32 | WS_EX_NOACTIVATE;
/// The window with the eye, in units of 96 dots per inch.
const CARD: (f64, f64) = (420.0, 132.0);
const EYE_PLACE: (f64, f64, f64) = (178.0, 60.0, 64.0);
const LINES: [&str; 2] = ["This is not a lock or security screen.", "Click the eye to exit all screens. Right-click it to exit this screen."];

#[link(name = "user32")]
extern "system" {
    fn GetDpiForSystem() -> u32;
    fn ShowWindow(hwnd: Hwnd, command: i32) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn holds(area: &Rect, point: &Point) -> bool {
    point.x >= area.left && point.x < area.left + area.width && point.y >= area.top && point.y < area.top + area.height
}

/// The monitors with these numbers from 1, each once. An empty list means all.
fn chosen(monitors: &[Rect], numbers: &[usize]) -> Vec<Rect> {
    if numbers.is_empty() {
        return monitors.to_vec();
    }
    let mut known = Vec::new();
    numbers.iter().filter(|number| {
        let is_new = !known.contains(*number);
        known.push(**number);
        is_new
    }).filter_map(|number| monitors.get(number.checked_sub(1)?).cloned()).collect()
}

/// One black monitor.
struct Screen {
    area: Rect,
    black: Hwnd,
    card: Hwnd,
    card_place: (i32, i32),
    eye: Rect,
    is_card_shown: bool,
    is_thin: bool,
}

impl Screen {
    fn new(area: Rect, scale: f64) -> Screen {
        unsafe {
            let class = wide("STATIC");
            let black = CreateWindowExW(CARD_STYLE | CLICKS_GO_THROUGH, class.as_ptr(), wide("Haribol fake screensaver").as_ptr(), WS_POPUP | SS_BLACKRECT, area.left, area.top, area.width, area.height, 0, 0, 0, std::ptr::null());
            SetLayeredWindowAttributes(black, 0, 255, LWA_ALPHA);
            ShowWindow(black, SW_SHOWNOACTIVATE);
            let card = CreateWindowExW(CARD_STYLE, class.as_ptr(), wide("Haribol fake screensaver controls").as_ptr(), WS_POPUP | SS_NOTIFY, 0, 0, 1, 1, 0, 0, 0, std::ptr::null());
            let units = |size: f64| (size * scale).round() as i32;
            let card_place = (area.left + (area.width - units(CARD.0)) / 2, area.top + (area.height - units(CARD.1)) / 2);
            let eye = Rect { left: card_place.0 + units(EYE_PLACE.0), top: card_place.1 + units(EYE_PLACE.1), width: units(EYE_PLACE.2), height: units(EYE_PLACE.2) };
            Screen { area, black, card, card_place, eye, is_card_shown: false, is_thin: false }
        }
    }

    fn look(&mut self, pointer: &Point, picture: &Canvas) {
        let is_inside = holds(&self.area, pointer);
        unsafe {
            if is_inside != self.is_card_shown {
                self.is_card_shown = is_inside;
                if is_inside {
                    picture.commit(self.card, self.card_place.0, self.card_place.1, 255);
                }
                ShowWindow(self.card, if is_inside { SW_SHOWNOACTIVATE } else { SW_HIDE });
            }
            let is_thin = is_inside && holds(&self.eye, pointer);
            if is_thin != self.is_thin {
                self.is_thin = is_thin;
                SetLayeredWindowAttributes(self.black, 0, if is_thin { THIN } else { 255 }, LWA_ALPHA);
            }
        }
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        unsafe {
            DestroyWindow(self.card);
            DestroyWindow(self.black);
        }
    }
}

/// The card with the text and the eye. It is the same for all monitors.
fn card_picture(scale: f64) -> Canvas {
    start_paint();
    let mut canvas = Canvas::new((CARD.0 * scale).round() as i32, (CARD.1 * scale).round() as i32);
    canvas.clear();
    for (place, line) in LINES.iter().enumerate() {
        canvas.draw_text(line, 0.0, (4.0 + place as f64 * 22.0) * scale, CARD.0 * scale, 22.0 * scale, 0xFFFF_FFFF, (13.0 * scale).round() as i32, true, false);
    }
    let mut image = 0;
    // The small stream is never released, as for the other pictures in the program.
    unsafe { GdipCreateBitmapFromStream(SHCreateMemStream(EYE.as_ptr(), EYE.len() as u32), &mut image) };
    // A place that is fully clear lets the clicks through, so the whole eye gets a color that nobody sees.
    canvas.fill_round(EYE_PLACE.0 * scale, EYE_PLACE.1 * scale, EYE_PLACE.2 * scale, EYE_PLACE.2 * scale, 0.0, 0x0100_0000);
    canvas.draw_image(image, EYE_PLACE.0 * scale, EYE_PLACE.1 * scale, EYE_PLACE.2 * scale, EYE_PLACE.2 * scale);
    unsafe { GdipDisposeImage(image) };
    canvas
}

fn run(monitors: Vec<Rect>, start: &ScreensaverStart) {
    let scale = f64::from(unsafe { GetDpiForSystem() }.max(96)) / 96.0;
    let picture = card_picture(scale);
    let mut screens: Vec<Screen> = monitors.into_iter().map(|area| Screen::new(area, scale)).collect();
    let mut awake_at = Instant::now() + Duration::from_millis(start.awake_ms);
    let mut message = Message::default();
    while !screens.is_empty() {
        unsafe {
            MsgWaitForMultipleObjects(0, std::ptr::null(), 0, LOOK_MS, QS_ALLINPUT);
            let mut pointer = Point::default();
            GetCursorPos(&mut pointer);
            while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                let is_on_eye = screens.iter().any(|screen| screen.card == message.hwnd && holds(&screen.eye, &pointer));
                match message.message {
                    WM_QUIT => return,
                    WM_LBUTTONUP if is_on_eye => return,
                    WM_RBUTTONUP if is_on_eye => screens.retain(|screen| screen.card != message.hwnd),
                    _ => {
                        DispatchMessageW(&message);
                    }
                }
            }
            for screen in &mut screens {
                screen.look(&pointer, &picture);
            }
        }
        if Instant::now() >= awake_at {
            let _ = tap_key(start.awake_key);
            awake_at = Instant::now() + Duration::from_millis(start.awake_ms);
        }
    }
}

struct Running {
    thread_id: u32,
    thread: JoinHandle<()>,
    exit_id: Option<BindingId>,
}

/// The screensaver of the program. At most one runs.
pub struct FakeScreensaver {
    engine: SharedEngine,
    running: RefCell<Option<Running>>,
}

impl FakeScreensaver {
    pub fn new(engine: SharedEngine) -> FakeScreensaver {
        FakeScreensaver { engine, running: RefCell::new(None) }
    }

    pub fn start(&self, start: ScreensaverStart, monitors: &[Rect]) -> Result<(), String> {
        let monitors = chosen(monitors, &start.monitors);
        if monitors.is_empty() {
            return Err("no monitor for the fake screensaver: check the setting FakeScreensaverMonitors".to_string());
        }
        let hotkey = if start.exit_hotkey.is_empty() { None } else { Some(Hotkey::parse(&start.exit_hotkey).map_err(|problem| format!("the exit key is not usable: {problem}"))?) };
        self.stop();
        // The exit key works also while the hotkeys are suspended.
        let exit_id = hotkey.map(|hotkey| lock(&self.engine).subscribe(hotkey, None, true));
        let (ready_sender, ready) = mpsc::channel();
        let engine = self.engine.clone();
        let thread = std::thread::spawn(move || {
            // The first read of the message queue makes it, so an early end is not lost.
            unsafe { PeekMessageW(&mut Message::default(), 0, 0, 0, 0) };
            let _ = ready_sender.send(unsafe { GetCurrentThreadId() });
            run(monitors, &start);
            if let Some(id) = exit_id {
                lock(&engine).unsubscribe(id);
            }
        });
        let thread_id = ready.recv().unwrap_or(0);
        *self.running.borrow_mut() = Some(Running { thread_id, thread, exit_id });
        Ok(())
    }

    /// False when it did not run.
    pub fn stop(&self) -> bool {
        let Some(running) = self.running.borrow_mut().take() else { return false };
        let was_on = !running.thread.is_finished();
        unsafe { PostThreadMessageW(running.thread_id, WM_QUIT, 0, 0) };
        let _ = running.thread.join();
        was_on
    }

    /// Ends the screensaver when this hotkey is its exit key. False for another hotkey.
    pub fn on_fired(&self, id: BindingId) -> bool {
        let is_exit = self.running.borrow().as_ref().is_some_and(|running| running.exit_id == Some(id));
        is_exit && {
            self.stop();
            true
        }
    }
}

impl Drop for FakeScreensaver {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn monitors_are_chosen_by_their_numbers() {
        let monitors = [0, 100, 200].map(|left| Rect { left, top: 0, width: 100, height: 50 });
        let lefts = |numbers: &[usize]| chosen(&monitors, numbers).iter().map(|area| area.left).collect::<Vec<i32>>();
        assert_eq!((lefts(&[]), lefts(&[3, 1, 3, 9, 0]), lefts(&[7])), (vec![0, 100, 200], vec![200, 0], vec![]));
        assert!(holds(&monitors[1], &Point { x: 100, y: 49 }) && !holds(&monitors[1], &Point { x: 200, y: 0 }));
    }

    #[test]
    fn the_card_has_its_picture() {
        let picture = card_picture(1.0);
        assert_eq!((picture.width, picture.height), (420, 132));
    }
}
