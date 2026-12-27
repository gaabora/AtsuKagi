//! What the user sees in a window drag beside the window: the zone under the pointer, the guide lines and the size text.
//! `haribol_core::drag` decides what to show. This file draws it in layered windows that take no clicks and no focus, on one own thread.
//! The colors come from `OverlayColor` and `OverlayOpacity` of the section `WinDrag`; the look follows `plugins/WinDrag.ahk`.

use crate::api::*;
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::paint::Canvas;
use crate::paint_api::{ShowWindow, SW_HIDE, WS_EX_LAYERED_STYLE, WS_EX_TOPMOST_STYLE, WS_POPUP};
use crate::window_api::*;
use haribol_core::drag::{DragFeedback, Feedback};
use std::sync::mpsc;

const WM_APP: u32 = 0x8000;
/// The pointer goes through the window to the window below.
const WS_EX_TRANSPARENT: u32 = 0x0000_0020;
const GUIDE_OPACITY: u8 = 220;
const TIP_OPACITY: u8 = 220;
const TIP_BACK: u32 = 0xFF1A_1A2E;
const TIP_TEXT: u32 = 0xFFE0_E0E0;
/// The size of the text box at 96 DPI, and of its font in pixels.
const TIP_SIZE: (f64, f64) = (184.0, 52.0);
const TIP_FONT: f64 = 13.0;

#[link(name = "user32")]
extern "system" {
    fn GetDpiForSystem() -> u32;
}

/// One layered window that shows a picture or is hidden.
pub(crate) struct Layer {
    pub(crate) hwnd: Hwnd,
    is_shown: bool,
}

impl Layer {
    pub(crate) fn new() -> Layer {
        Layer::make(WS_EX_TRANSPARENT, 0)
    }

    /// A layer that takes clicks on its picture, but never the focus. `style` makes the window class report them.
    pub(crate) fn with_clicks(style: u32) -> Layer {
        Layer::make(0, style)
    }

    fn make(ex_style: u32, style: u32) -> Layer {
        let class: Vec<u16> = "STATIC".encode_utf16().chain([0]).collect();
        let hwnd = unsafe { CreateWindowExW(WS_EX_TOPMOST_STYLE | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED_STYLE | ex_style, class.as_ptr(), [0u16].as_ptr(), WS_POPUP | style, 0, 0, 1, 1, 0, 0, 0, std::ptr::null()) };
        Layer { hwnd, is_shown: false }
    }

    pub(crate) fn show(&mut self, canvas: &Canvas, left: i32, top: i32, opacity: u8) {
        canvas.commit(self.hwnd, left, top, opacity);
        if !self.is_shown {
            unsafe { ShowWindow(self.hwnd, SW_SHOWNOACTIVATE) };
            self.is_shown = true;
        }
    }

    pub(crate) fn hide(&mut self) {
        if self.is_shown {
            unsafe { ShowWindow(self.hwnd, SW_HIDE) };
            self.is_shown = false;
        }
    }
}

/// The colors of the zone and the guide lines.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FeedbackLook {
    /// 0xRRGGBB.
    pub color: u32,
    pub opacity: u8,
}

struct Painter {
    look: FeedbackLook,
    zone: Layer,
    overlay: Layer,
    guides: [Layer; 2],
    tip: Layer,
    shown: Feedback,
}

impl Painter {
    fn paint(&mut self, feedback: Feedback) {
        let color = 0xFF00_0000 | self.look.color;
        if feedback.zone != self.shown.zone {
            match feedback.zone {
                Some(zone) if zone.width > 0 && zone.height > 0 => {
                    let canvas = Canvas::new(zone.width, zone.height);
                    canvas.clear();
                    canvas.fill_round(0.0, 0.0, f64::from(zone.width), f64::from(zone.height), 8.0, color);
                    self.zone.show(&canvas, zone.left, zone.top, self.look.opacity);
                }
                _ => self.zone.hide(),
            }
        }
        if feedback.overlay != self.shown.overlay {
            match feedback.overlay {
                Some(frame) if frame.width > 0 && frame.height > 0 => {
                    let canvas = Canvas::new(frame.width, frame.height);
                    canvas.clear();
                    canvas.fill_round(0.0, 0.0, f64::from(frame.width), f64::from(frame.height), 8.0, color);
                    self.overlay.show(&canvas, frame.left, frame.top, self.look.opacity);
                }
                _ => self.overlay.hide(),
            }
        }
        if feedback.guides != self.shown.guides {
            for (place, layer) in self.guides.iter_mut().enumerate() {
                match feedback.guides.get(place) {
                    Some(line) => {
                        let canvas = Canvas::new(line.width, line.height);
                        canvas.clear();
                        canvas.fill_round(0.0, 0.0, f64::from(line.width), f64::from(line.height), 0.0, color);
                        layer.show(&canvas, line.left, line.top, GUIDE_OPACITY);
                    }
                    None => layer.hide(),
                }
            }
        }
        if feedback.tip != self.shown.tip {
            match &feedback.tip {
                Some((text, middle)) => {
                    let scale = f64::from(unsafe { GetDpiForSystem() }.max(96)) / 96.0;
                    let (width, height) = (TIP_SIZE.0 * scale, TIP_SIZE.1 * scale);
                    let mut canvas = Canvas::new(width.round() as i32, height.round() as i32);
                    canvas.clear();
                    canvas.fill_round(0.0, 0.0, width, height, 8.0 * scale, TIP_BACK);
                    canvas.draw_text(text, 0.0, 8.0 * scale, width, height - 16.0 * scale, TIP_TEXT, (TIP_FONT * scale).round() as i32, true, false);
                    self.tip.show(&canvas, middle.0 - (width / 2.0).round() as i32, middle.1 - (height / 2.0).round() as i32, TIP_OPACITY);
                }
                None => self.tip.hide(),
            }
        }
        self.shown = feedback;
    }
}

/// The thread of the feedback windows. A drop ends it.
pub struct DragFeedbackWindows {
    pictures: mpsc::Sender<Feedback>,
    thread_id: u32,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl DragFeedbackWindows {
    pub fn start(look: FeedbackLook) -> DragFeedbackWindows {
        let (pictures, receiver) = mpsc::channel::<Feedback>();
        let (ready_sender, ready) = mpsc::channel::<u32>();
        let thread = std::thread::spawn(move || unsafe {
            let mut painter = Painter { look, zone: Layer::new(), overlay: Layer::new(), guides: [Layer::new(), Layer::new()], tip: Layer::new(), shown: Feedback::default() };
            let mut message = Message::default();
            // The first read of the message queue makes it, so a wake before the first wait is not lost.
            PeekMessageW(&mut message, 0, 0, 0, 0);
            let _ = ready_sender.send(GetCurrentThreadId());
            'run: loop {
                MsgWaitForMultipleObjects(0, std::ptr::null(), 0, 60_000, QS_ALLINPUT);
                while PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) != 0 {
                    if message.message == WM_QUIT {
                        break 'run;
                    }
                    DispatchMessageW(&message);
                }
                // Only the newest picture counts.
                if let Some(feedback) = receiver.try_iter().last() {
                    painter.paint(feedback);
                }
            }
            for layer in [&painter.zone, &painter.guides[0], &painter.guides[1], &painter.tip] {
                DestroyWindow(layer.hwnd);
            }
        });
        DragFeedbackWindows { pictures, thread_id: ready.recv().unwrap_or(0), thread: Some(thread) }
    }

    fn send(&self, feedback: Feedback) {
        let _ = self.pictures.send(feedback);
        unsafe { PostThreadMessageW(self.thread_id, WM_APP, 0, 0) };
    }
}

impl DragFeedback for DragFeedbackWindows {
    fn show(&self, feedback: &Feedback) {
        self.send(feedback.clone());
    }

    fn hide(&self) {
        self.send(Feedback::default());
    }
}

impl Drop for DragFeedbackWindows {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}
