//! A short circle at the pointer for each click while the key history is on. The windows are layered: clicks go through them, and they never take the focus.

use crate::api::*;
use crate::drag_feedback::Layer;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::motion::is_still;
use crate::paint::Canvas;
use haribol_core::keys::Key;
use std::sync::mpsc;
use std::time::{Duration, Instant};

const WM_APP: u32 = 0x8000;
/// So many circles show at the same time. A new click takes the oldest one.
const MOST: usize = 4;
const LIFE: Duration = Duration::from_millis(450);
const FRAME_MS: u32 = 15;
/// At 96 DPI.
const RADIUS: f64 = 24.0;
const LINE: f64 = 4.0;
/// The size of a circle at its start.
const FIRST_SIZE: f64 = 0.45;

#[link(name = "user32")]
extern "system" {
    fn GetDpiForSystem() -> u32;
}

/// The color of a button as 0xRRGGBB. None: no circle, for example for the wheel.
fn color_of(key: Key) -> Option<u32> {
    match key.name().as_str() {
        "LButton" => Some(0x3B9EFF),
        "RButton" => Some(0xFF9F3B),
        "MButton" | "XButton1" | "XButton2" => Some(0x5BD07A),
        _ => None,
    }
}

/// The size and the opacity of a circle, each from 0 to 1. `part` is the part of its life that is over. Without motion it stays the same until its end.
fn look_at(part: f64, is_still: bool) -> (f64, f64) {
    if is_still {
        return (1.0, 1.0);
    }
    let part = part.clamp(0.0, 1.0);
    (FIRST_SIZE + (1.0 - FIRST_SIZE) * (1.0 - (1.0 - part).powi(3)), 1.0 - part * part)
}

struct Circle {
    layer: Layer,
    place: (i32, i32),
    color: u32,
    started: Option<Instant>,
}

impl Circle {
    fn paint(&mut self, scale: f64, is_first: bool, is_still: bool) {
        let Some(started) = self.started else {
            return;
        };
        let age = started.elapsed();
        if age >= LIFE {
            self.started = None;
            return self.layer.hide();
        }
        if is_still && !is_first {
            return;
        }
        let (size, opacity) = look_at(age.as_secs_f64() / LIFE.as_secs_f64(), is_still);
        let half = ((RADIUS + LINE) * scale).ceil();
        let (radius, line) = (RADIUS * scale * size, LINE * scale);
        let canvas = Canvas::new(half as i32 * 2, half as i32 * 2);
        canvas.clear();
        canvas.fill_round(half - radius, half - radius, radius * 2.0, radius * 2.0, radius, 0x5000_0000 | self.color);
        canvas.stroke_round(half - radius, half - radius, radius * 2.0, radius * 2.0, radius, 0xFF00_0000 | self.color, line);
        self.layer.show(&canvas, self.place.0 - half as i32, self.place.1 - half as i32, (opacity * 255.0).round() as u8);
    }
}

/// The thread of the circles. A drop ends it and takes the circles away.
pub struct ClickCircles {
    clicks: mpsc::Sender<(u32, (i32, i32))>,
    thread_id: u32,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl ClickCircles {
    pub fn start() -> ClickCircles {
        let (clicks, receiver) = mpsc::channel::<(u32, (i32, i32))>();
        let (ready_sender, ready) = mpsc::channel::<u32>();
        let thread = std::thread::spawn(move || unsafe {
            let mut circles: Vec<Circle> = (0..MOST).map(|_| Circle { layer: Layer::new(), place: (0, 0), color: 0, started: None }).collect();
            let scale = f64::from(GetDpiForSystem().max(96)) / 96.0;
            let mut message = Message::default();
            // The first read of the message queue makes it, so a wake before the first wait is not lost.
            PeekMessageW(&mut message, 0, 0, 0, 0);
            let _ = ready_sender.send(GetCurrentThreadId());
            'run: loop {
                let is_busy = circles.iter().any(|circle| circle.started.is_some());
                MsgWaitForMultipleObjects(0, std::ptr::null(), 0, if is_busy { FRAME_MS } else { 60_000 }, QS_ALLINPUT);
                while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                    if message.message == WM_QUIT {
                        break 'run;
                    }
                    DispatchMessageW(&message);
                }
                let is_still = is_still();
                for (color, place) in receiver.try_iter() {
                    // A free circle has no start, and None comes before each time.
                    if let Some(circle) = circles.iter_mut().min_by_key(|circle| circle.started) {
                        (circle.color, circle.place, circle.started) = (color, place, Some(Instant::now()));
                        circle.paint(scale, true, is_still);
                    }
                }
                for circle in &mut circles {
                    circle.paint(scale, false, is_still);
                }
            }
            for circle in &circles {
                crate::window_api::DestroyWindow(circle.layer.hwnd);
            }
        });
        ClickCircles { clicks, thread_id: ready.recv().unwrap_or(0), thread: Some(thread) }
    }

    /// Shows a circle for a button of the mouse. Another key does nothing.
    pub fn show(&self, key: Key, place: (i32, i32)) {
        if let Some(color) = color_of(key) {
            let _ = self.clicks.send((color, place));
            unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
        }
    }
}

impl Drop for ClickCircles {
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
    fn each_button_has_its_color_and_the_wheel_has_none() {
        let color = |name: &str| color_of(Key::from_name(name).unwrap());
        assert!(color("LButton").is_some() && color("RButton").is_some() && color("LButton") != color("RButton"));
        assert_eq!((color("WheelUp"), color("Enter")), (None, None));
    }

    #[test]
    fn a_circle_grows_and_fades_and_stays_the_same_without_motion() {
        assert_eq!(look_at(0.0, false), (FIRST_SIZE, 1.0));
        assert_eq!(look_at(1.0, false), (1.0, 0.0));
        assert_eq!((look_at(0.0, true), look_at(0.9, true)), ((1.0, 1.0), (1.0, 1.0)));
    }
}
