//! The window of the key hints (`core/src/key_hints.rs`): a picture of the keyboard while the user holds Win, Alt or Ctrl.
//! It is a page window of the kind `Picture`: above the others, it never takes the focus, and clicks go through it. It uses the page of the hotkey
//! mode menu (`ui/dist/hotkey-mode.html`) with a message of its own, so there is one keyboard for both. The window opens hidden at the start, and it
//! shows when the page answers with its size. The input hook tells only the changes of the modifier keys and that something else was pressed.

use crate::api::Hwnd;
use crate::input::{is_anything_down, watch_hints, InputMessage, MODIFIER_CODES, MOUSE_CODES};
use crate::mode_menu::{place_of, room_of};
use crate::page_window::{PageEvent, PageKind, PageLook, PagePlaces, PageWindow};
use crate::window_api::GetForegroundWindow;
use crate::workspace_windows::{monitor_of, WindowsReader};
use haribol_core::json::{object, Json};
use haribol_core::key_hints::{HeldModifiers, HintSettings, HintStates, HintStep, Picture};
use haribol_core::window_patterns::matches;
use haribol_core::{Rect, WindowId};
use std::sync::mpsc::Sender;
use std::time::{Duration, Instant};

/// The name of the window in `InputMessage::Page`.
pub const HINT_PAGE: &str = "KeyHints";
/// While the picture shows, look this often if the modifier keys are really down. A release can get lost, for example on the lock screen.
const LOOK_MS: u64 = 1000;

pub(crate) const HINT_LOOK: PageLook = PageLook { title: "Haribol key hints", page: "ui/dist/hotkey-mode.html", size: (1000, 420), kind: PageKind::Picture, is_shown: false, app: None };

pub struct HintWindow {
    /// None: the hints cannot show in this run.
    places: Option<PagePlaces>,
    sender: Sender<InputMessage>,
    window: Option<PageWindow>,
    is_ready: bool,
    settings: HintSettings,
    states: HintStates,
    /// The state for the page while a picture must be on the screen.
    picture: Option<Json>,
    /// The number of the newest picture. The page sends it back with the size, so the size of an older picture does nothing.
    number: u32,
    monitor: (Rect, u32),
    started: Instant,
}

impl HintWindow {
    pub fn new(places: Option<PagePlaces>, sender: Sender<InputMessage>, settings: HintSettings) -> HintWindow {
        let mut hints = HintWindow { places, sender, window: None, is_ready: false, settings, states: HintStates::default(), picture: None, number: 0, monitor: (Rect { left: 0, top: 0, width: 0, height: 0 }, 96), started: Instant::now() };
        hints.follow_settings();
        hints
    }

    /// New settings count at once.
    pub fn set(&mut self, settings: HintSettings) {
        if settings != self.settings {
            self.block();
            self.settings = settings;
            self.follow_settings();
        }
    }

    fn follow_settings(&mut self) {
        let is_on = self.settings.is_on && !self.settings.openers.is_empty() && self.places.is_some();
        self.states = HintStates::default();
        watch_hints(is_on);
        if is_on {
            self.prewarm();
            if let Some(window) = &self.window {
                window.hide_from_capture(self.settings.is_out_of_capture);
            }
        } else {
            self.window = None;
        }
    }

    fn prewarm(&mut self) {
        if let (None, Some(places)) = (&self.window, self.places.clone()) {
            let sender = self.sender.clone();
            self.is_ready = false;
            let window = PageWindow::open(HINT_LOOK, places, move |event| {
                let _ = sender.send(InputMessage::Page(HINT_PAGE, event));
            });
            if self.settings.is_out_of_capture {
                window.hide_from_capture(true);
            }
            self.window = Some(window);
        }
    }

    pub fn is_shown(&self) -> bool {
        self.states.is_shown()
    }

    pub fn held(&self) -> HeldModifiers {
        self.states.held()
    }

    /// The user does something with the mouse, or this window is in the list of the programs without hints.
    pub fn is_closed_in(&self, active: Option<WindowId>) -> bool {
        is_anything_down(&MOUSE_CODES) || active.is_some_and(|id| matches(&self.settings.closed_in, id, &WindowsReader))
    }

    /// Other modifier keys are down. True: call `show` with the picture for `held`, or `block` when it may not show now.
    pub fn on_modifiers(&mut self, held: HeldModifiers) -> bool {
        let now = self.now();
        let step = self.states.on_modifiers(held, &self.settings, now);
        self.follow(step)
    }

    /// A wait ended. The answer is the one of `on_modifiers`.
    pub fn on_wait(&mut self) -> bool {
        let step = self.states.on_time(self.now());
        if self.is_shown() {
            if !is_anything_down(&MODIFIER_CODES) {
                return self.on_modifiers(HeldModifiers::default());
            }
            self.wait(LOOK_MS);
        }
        self.follow(step)
    }

    /// Another key or a button was pressed, or the hints may not show now.
    pub fn block(&mut self) {
        let step = self.states.block();
        self.follow(step);
    }

    fn follow(&mut self, step: HintStep) -> bool {
        match step {
            HintStep::Nothing => {}
            HintStep::Wait(milliseconds) => self.wait(milliseconds),
            HintStep::Show => return true,
            HintStep::Hide => self.hide(),
        }
        false
    }

    fn hide(&mut self) {
        self.number += 1;
        self.picture = None;
        if let Some(window) = &self.window {
            window.hide();
            window.post(&object([("type", "hide".into())]));
        }
    }

    /// Draws the picture. `labels` gives the name and the group of an action, `theme` is `[GENERAL] DarkTheme`.
    pub fn show(&mut self, picture: &Picture, labels: &dyn Fn(&str) -> (String, String), theme: i64) {
        // Without a hotkey for these keys there is nothing to say. The next modifier key can bring a picture again.
        if picture.is_empty() {
            return self.hide();
        }
        let active: Hwnd = unsafe { GetForegroundWindow() };
        self.monitor = monitor_of(active);
        self.number += 1;
        let Json::Object(mut fields) = picture.json(self.settings.view, labels) else {
            return;
        };
        fields.extend([("room".to_string(), room_of(self.monitor)), ("theme".to_string(), Json::Number(theme as f64)), ("picture".to_string(), self.number.into())]);
        self.picture = Some(Json::Object(fields));
        self.prewarm();
        self.post();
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
                if message.text_of("type") != "size" || self.picture.is_none() || message.number_of("picture") != Some(f64::from(self.number)) {
                    return;
                }
                if let (Some(window), Some(place)) = (&self.window, place_of(self.monitor, &message)) {
                    window.show(place);
                }
            }
            PageEvent::Failed(problem) => {
                haribol_core::log::warning(HINT_PAGE, &format!("the window of the key hints cannot work: {problem}"));
                self.window = None;
            }
            PageEvent::Closed => self.window = None,
            PageEvent::Left => {}
        }
    }

    fn post(&self) {
        if let (Some(window), Some(picture), true) = (&self.window, &self.picture, self.is_ready) {
            window.post(picture);
        }
    }

    fn now(&self) -> u64 {
        self.started.elapsed().as_millis() as u64
    }

    fn wait(&self, milliseconds: u64) {
        let sender = self.sender.clone();
        std::thread::spawn(move || {
            // One more millisecond: the state counts whole ones, and a wait that ends too early would do nothing.
            std::thread::sleep(Duration::from_millis(milliseconds + 1));
            let _ = sender.send(InputMessage::HintWait);
        });
    }
}

impl Drop for HintWindow {
    fn drop(&mut self) {
        watch_hints(false);
    }
}
