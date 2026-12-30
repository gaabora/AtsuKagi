//! The menu window of a hotkey mode (`[HOTKEY_MODES]`). The input engine holds the mode and takes its keys; this window only shows them.
//! It is a page window of the kind `Overlay`: above the others, without a title, and it never takes the focus, so the keys stay with the
//! window of the user. It opens hidden at the start, so the first menu needs no wait. The page (`ui/dist/hotkey-mode.html`) is the one of
//! the AutoHotkey version: it gets the state of the mode, answers with its size, and the window shows then, in the middle of the monitor of
//! the active window. The keys work also when the menu comes late or never.

use crate::input::InputMessage;
use crate::workspace_windows::monitor_of;
use crate::page_window::{PageEvent, PageKind, PageLook, PagePlaces, PageWindow};
use crate::window_api::GetForegroundWindow;
use crate::api::Hwnd;
use haribol_core::hotkey_modes::{Show, WATCHDOG_MS};
use haribol_core::json::{object, Json};
use haribol_core::Rect;
use std::sync::mpsc::Sender;
use std::time::Duration;

/// The name of the window in `InputMessage::Page`.
pub const MODE_PAGE: &str = "HotkeyMode";
/// The free room around the menu on the monitor, in pixels at 96 DPI.
const MARGIN: i32 = 24;

/// A wait of the menu that ended. The number names the step or the mode it is for, so an old wait does nothing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ModeWait {
    /// `@show` with a delay: the menu shows now.
    Show,
    /// `@timeout`: no key for this long, the mode ends.
    Timeout,
    /// The mode is on for too long: it ends, so no key stays taken.
    Watchdog,
}

/// The room for the page in the work area of a monitor, in CSS pixels. The page gets smaller when it does not fit.
pub(crate) fn room_of((work, dpi): (Rect, u32)) -> Json {
    let css = |pixels: i32| (pixels * 96 / dpi as i32 - 2 * MARGIN).max(200);
    object([("width", css(work.width).into()), ("height", css(work.height).into())])
}

/// The place in the middle of the work area for the size that the page tells. None: the size is not usable.
pub(crate) fn place_of((work, dpi): (Rect, u32), message: &Json) -> Option<Rect> {
    let pixels = |name: &str| (message.number_of(name).unwrap_or(0.0) * f64::from(dpi) / 96.0).ceil() as i32;
    let (width, height) = (pixels("width").min(work.width), pixels("height").min(work.height));
    (width > 0 && height > 0).then(|| Rect { left: work.left + (work.width - width) / 2, top: work.top + (work.height - height) / 2, width, height })
}

pub struct ModeMenu {
    places: Option<PagePlaces>,
    sender: Sender<InputMessage>,
    window: Option<PageWindow>,
    is_ready: bool,
    /// The state of the mode for the page, while a mode is on.
    state: Option<Json>,
    /// True when the menu must be on the screen now (not `@show=never`, and the delay is over).
    wants_shown: bool,
    /// Changes with each step of a mode. A size or a wait of an older step does nothing.
    stamp: u64,
    /// The stamp of the start of the mode on now, for the watchdog.
    started: u64,
    /// The window of the user when the mode started, and the work area and the DPI of its monitor.
    target: Hwnd,
    monitor: (Rect, u32),
}

impl ModeMenu {
    pub fn new(places: Option<PagePlaces>, sender: Sender<InputMessage>) -> ModeMenu {
        ModeMenu { places, sender, window: None, is_ready: false, state: None, wants_shown: false, stamp: 0, started: 0, target: 0, monitor: (Rect { left: 0, top: 0, width: 0, height: 0 }, 96) }
    }

    /// Opens the window hidden, so the page is ready before the first mode.
    pub fn prewarm(&mut self) {
        if self.window.is_none() {
            let Some(places) = self.places.clone() else {
                return;
            };
            let sender = self.sender.clone();
            let look = PageLook { title: "Haribol hotkey mode", page: "ui/dist/hotkey-mode.html", size: (1000, 420), kind: PageKind::Overlay, is_shown: false, app: None };
            self.window = Some(PageWindow::open(look, places, move |event| {
                let _ = sender.send(InputMessage::Page(MODE_PAGE, event));
            }));
            self.is_ready = false;
        }
    }

    /// The menu window, so a focus change to it does not end the mode.
    pub fn hwnd(&self) -> Option<Hwnd> {
        self.window.as_ref().map(PageWindow::hwnd)
    }

    pub fn is_on(&self) -> bool {
        self.state.is_some()
    }

    /// A mode started (`is_new`) or changed its level or its layer. `theme` is `[GENERAL] DarkTheme`.
    pub fn show_state(&mut self, state: Json, show: Show, timeout_ms: u64, is_new: bool, theme: i64) {
        self.stamp += 1;
        if is_new || self.state.is_none() {
            self.started = self.stamp;
            self.target = unsafe { GetForegroundWindow() };
            self.monitor = monitor_of(self.target);
            self.wait(ModeWait::Watchdog, self.started, WATCHDOG_MS);
        }
        if timeout_ms > 0 {
            self.wait(ModeWait::Timeout, self.stamp, timeout_ms);
        }
        let Json::Object(mut fields) = state else {
            return;
        };
        fields.push(("room".to_string(), room_of(self.monitor)));
        fields.push(("theme".to_string(), Json::Number(theme as f64)));
        self.state = Some(Json::Object(fields));
        let was_shown = self.wants_shown;
        self.wants_shown = match show {
            Show::Never => false,
            Show::Always => true,
            Show::After(milliseconds) => {
                if !was_shown {
                    self.wait(ModeWait::Show, self.stamp, milliseconds);
                }
                was_shown
            }
        };
        self.post();
    }

    /// The mode ended: the menu goes away at once.
    pub fn hide(&mut self) {
        self.stamp += 1;
        self.state = None;
        self.wants_shown = false;
        if let Some(window) = &self.window {
            window.hide();
            window.post(&object([("type", "hide".into())]));
        }
    }

    /// A wait ended. True: the mode must end now.
    pub fn on_wait(&mut self, wait: ModeWait, stamp: u64) -> bool {
        if self.state.is_none() {
            return false;
        }
        match wait {
            ModeWait::Show if stamp == self.stamp => {
                self.wants_shown = true;
                self.post();
                false
            }
            ModeWait::Timeout => stamp == self.stamp,
            ModeWait::Watchdog => stamp == self.started,
            ModeWait::Show => false,
        }
    }

    pub fn on_page(&mut self, event: PageEvent) {
        match event {
            PageEvent::Ready => {
                self.is_ready = true;
                self.post();
            }
            PageEvent::Message(text) => {
                let Ok(message) = Json::parse(&text) else {
                    return;
                };
                if message.text_of("type") != "size" || !self.wants_shown || self.state.is_none() {
                    return;
                }
                if let (Some(window), Some(place)) = (&self.window, place_of(self.monitor, &message)) {
                    window.show(place);
                }
            }
            PageEvent::Failed(problem) => {
                haribol_core::log::warning("HotkeyModes", &format!("the menu window cannot work: {problem}"));
                self.window = None;
            }
            // The window has no title, so the user cannot close it. Windows can, at the end of the session.
            PageEvent::Closed => self.window = None,
            PageEvent::Left => {}
        }
    }

    /// Sends the state to the page when the menu must be seen. The window shows when the page answers with its size.
    fn post(&mut self) {
        if !self.wants_shown {
            return;
        }
        self.prewarm();
        if let (Some(window), Some(state), true) = (&self.window, &self.state, self.is_ready) {
            window.post(state);
        }
    }

    fn wait(&self, wait: ModeWait, stamp: u64, milliseconds: u64) {
        let sender = self.sender.clone();
        // The thread ends after the wait. A message for an old step does nothing.
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(milliseconds));
            let _ = sender.send(InputMessage::ModeWait(wait, stamp));
        });
    }
}
