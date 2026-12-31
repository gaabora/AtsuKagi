//! The strip of the key history (`core/src/key_history.rs`) for presentations and streams, and the circles at clicks.
//! It is a page window of the kind `Picture`: above the others, it never takes the focus, and clicks go through it. It opens when the user turns the history on and closes at the end, so nothing of the keys stays in a page. The input hook sends keys only between these two moments (`watch_history`).

use crate::api::Hwnd;
use crate::click_circles::ClickCircles;
use crate::input::{watch_history, HistoryPress, InputMessage};
use crate::mode_menu::room_of;
use crate::page_window::{PageEvent, PageKind, PageLook, PagePlaces, PageWindow};
use crate::password_focus::PasswordFocus;
use crate::window_api::GetForegroundWindow;
use crate::workspace_windows::monitor_of;
use haribol_core::json::Json;
use haribol_core::key_history::{strip_place, HistorySettings, KeyHistory, Secret};
use haribol_core::text_gate::TextGate;
use haribol_core::Rect;
use std::sync::mpsc::Sender;
use std::time::{Duration, Instant};

/// The name of the window in `InputMessage::Page`.
pub const HISTORY_PAGE: &str = "KeyHistory";
/// While entries show, look this often if the screen is locked.
const LOOK_MS: u64 = 500;
const DESKTOP_READOBJECTS: u32 = 1;

pub(crate) const HISTORY_LOOK: PageLook = PageLook { title: "Haribol key history", page: "ui/dist/hotkey-mode.html?page=history", size: (600, 80), kind: PageKind::Picture, is_shown: false, app: None };

#[link(name = "user32")]
extern "system" {
    fn OpenInputDesktop(flags: u32, inherit: i32, access: u32) -> isize;
    fn CloseDesktop(desktop: isize) -> i32;
}

/// The lock screen and the questions of Windows for an administrator have a desktop of their own, which a normal program cannot open.
fn is_desktop_away() -> bool {
    let desktop = unsafe { OpenInputDesktop(0, 0, DESKTOP_READOBJECTS) };
    if desktop != 0 {
        unsafe { CloseDesktop(desktop) };
    }
    desktop == 0
}

pub struct HistoryWindow {
    /// None: the strip cannot show in this run.
    places: Option<PagePlaces>,
    sender: Sender<InputMessage>,
    window: Option<PageWindow>,
    is_ready: bool,
    settings: HistorySettings,
    history: KeyHistory,
    gate: TextGate,
    /// Only while letters show.
    password: Option<PasswordFocus>,
    circles: Option<ClickCircles>,
    /// The hotkeys are off: the hook sends nothing, and the strip is away.
    is_paused: bool,
    /// The number of the newest state. The page sends it back with the size, so the size of an older state does nothing.
    number: u32,
    monitor: (Rect, u32),
    theme: i64,
    started: Instant,
    /// The time of the next `HistoryWait` that is on its way.
    wait_until: Option<u64>,
}

impl HistoryWindow {
    pub fn new(places: Option<PagePlaces>, sender: Sender<InputMessage>, settings: HistorySettings) -> HistoryWindow {
        HistoryWindow { places, sender, window: None, is_ready: false, settings, history: KeyHistory::default(), gate: TextGate::default(), password: None, circles: None, is_paused: false, number: 0, monitor: (Rect { left: 0, top: 0, width: 0, height: 0 }, 96), theme: 1, started: Instant::now(), wait_until: None }
    }

    /// Turns the history on or off and gives the new state. It stays on the monitor of the window that is active now. `theme` is `[GENERAL] DarkTheme`.
    pub fn toggle(&mut self, theme: i64) -> Result<bool, String> {
        if self.history.is_on() {
            self.end();
            return Ok(false);
        }
        let places = self.places.clone().ok_or("the strip cannot show in this run")?;
        if self.is_paused {
            return Err("the hotkeys are off".to_string());
        }
        let active: Hwnd = unsafe { GetForegroundWindow() };
        self.monitor = monitor_of(active);
        self.theme = theme;
        self.history.set_on(true);
        self.is_ready = false;
        let sender = self.sender.clone();
        self.window = Some(PageWindow::open(HISTORY_LOOK, places, move |event| {
            let _ = sender.send(InputMessage::Page(HISTORY_PAGE, event));
        }));
        self.follow();
        self.post();
        Ok(true)
    }

    /// Nothing stays after it: no entry, no page, no key on its way.
    fn end(&mut self) {
        self.history.set_on(false);
        self.window = None;
        self.follow();
    }

    /// New settings count at once.
    pub fn set(&mut self, settings: HistorySettings, theme: i64) {
        if settings != self.settings || theme != self.theme {
            // Letters that are on the screen go away with their setting.
            if settings.has_letters != self.settings.has_letters || settings.shows != self.settings.shows {
                self.history.clear();
            }
            (self.settings, self.theme) = (settings, theme);
            self.follow();
            self.post();
        }
    }

    /// While the hotkeys are off the hook sends nothing, and the strip is away.
    pub fn pause(&mut self, is_paused: bool) {
        self.is_paused = is_paused;
        self.history.clear();
        self.follow();
        self.post();
        if let Some(window) = self.window.as_ref().filter(|_| is_paused) {
            window.hide();
        }
    }

    /// Brings the hook and the threads in line with the settings.
    fn follow(&mut self) {
        let is_working = self.history.is_on() && !self.is_paused;
        self.gate = TextGate::default();
        watch_history(is_working.then_some((self.settings.shows, self.settings.has_letters)));
        if !is_working || !self.settings.has_letters {
            self.password = None;
        } else {
            if self.password.is_none() {
                let sender = self.sender.clone();
                self.password = Some(PasswordFocus::start(move |number, secret| {
                    let _ = sender.send(InputMessage::HistoryFocus(number, secret));
                }));
            }
            self.gate.move_focus(self.now());
            self.wait();
        }
        if !is_working || !self.settings.has_circles || self.settings.shows == haribol_core::key_history::Shows::Keys {
            self.circles = None;
        } else if self.circles.is_none() {
            self.circles = Some(ClickCircles::start());
        }
    }

    pub fn is_on(&self) -> bool {
        self.history.is_on()
    }

    /// For the self test: the window is on the screen.
    pub(crate) fn shown_window(&self) -> Option<Hwnd> {
        self.window.as_ref().map(PageWindow::hwnd).filter(|hwnd| unsafe { crate::api::IsWindowVisible(*hwnd) } != 0)
    }

    /// A key, a button or a wheel step of the hook. `label` is the name of the action of an own hotkey.
    pub fn on_press(&mut self, press: &HistoryPress, label: Option<String>) {
        // A press can still be on its way after the end.
        if !self.history.is_on() || self.is_paused {
            return;
        }
        if let (Some(circles), Some(place)) = (&self.circles, press.place) {
            circles.show(press.pressed.key, place);
        }
        let now = self.now();
        if let Some(password) = &self.password {
            if let Some(number) = self.gate.press(press.pressed, label, now) {
                password.check(number);
            }
            self.take_ready();
        } else if self.history.push(press.pressed, label, Secret::Unknown, &self.settings, now) {
            self.post();
        }
        self.wait();
    }

    /// Another window is active.
    pub fn on_foreground(&mut self) {
        if self.password.is_some() {
            self.gate.move_focus(self.now());
            self.wait();
        }
    }

    pub fn on_focus(&mut self, number: u64, secret: Secret) {
        self.gate.answer(number, secret);
        self.take_ready();
        self.wait();
    }

    fn take_ready(&mut self) {
        let now = self.now();
        let mut is_new = false;
        for (pressed, label, secret) in self.gate.take_ready(now) {
            is_new |= self.history.push(pressed, label, secret, &self.settings, now);
        }
        if is_new {
            self.post();
        }
    }

    pub fn on_wait(&mut self) {
        let now = self.now();
        // An earlier wait came between: the newest one counts.
        if self.wait_until.is_some_and(|time| now < time) {
            return;
        }
        self.wait_until = None;
        if !self.history.is_on() {
            return;
        }
        if let (Some(password), Some(number)) = (&self.password, self.gate.take_check(now)) {
            password.check(number);
        }
        self.take_ready();
        if is_desktop_away() {
            self.history.clear();
            self.gate = TextGate::default();
            self.gate.move_focus(now);
            self.post();
        } else if self.history.expire(&self.settings, now) {
            self.post();
        }
        self.wait();
    }

    /// Asks for the next `HistoryWait`, when there is something to wait for and no earlier one is on its way.
    fn wait(&mut self) {
        let now = self.now();
        let end = self.history.next_end(&self.settings, now).map(|end| end.min(LOOK_MS));
        let step = self.gate.next_step(now).filter(|_| self.password.is_some());
        let Some(milliseconds) = end.into_iter().chain(step).min() else {
            return;
        };
        let time = now + milliseconds;
        if self.wait_until.is_some_and(|known| known <= time) {
            return;
        }
        self.wait_until = Some(time);
        let sender = self.sender.clone();
        std::thread::spawn(move || {
            // One more millisecond: the state counts whole ones, and a wait that ends too early would do nothing.
            std::thread::sleep(Duration::from_millis(milliseconds + 1));
            let _ = sender.send(InputMessage::HistoryWait);
        });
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
                if message.text_of("type") != "size" || self.is_paused || message.number_of("picture") != Some(f64::from(self.number)) {
                    return;
                }
                let pixels = |name: &str| (message.number_of(name).unwrap_or(0.0) * f64::from(self.monitor.1) / 96.0).ceil() as i32;
                if let (Some(window), Some(place)) = (&self.window, strip_place(self.monitor, (pixels("width"), pixels("height")), &self.settings.place)) {
                    window.show(place);
                }
            }
            PageEvent::Failed(problem) => {
                haribol_core::log::warning(HISTORY_PAGE, &format!("the strip of the key history cannot work: {problem}"));
                self.end();
            }
            PageEvent::Closed => self.end(),
            PageEvent::Left => {}
        }
    }

    fn post(&mut self) {
        self.number += 1;
        let (Some(window), Json::Object(mut fields), true) = (&self.window, self.history.json(&self.settings), self.is_ready) else {
            return;
        };
        fields.extend([("room".to_string(), room_of(self.monitor)), ("theme".to_string(), Json::Number(self.theme as f64)), ("picture".to_string(), self.number.into())]);
        window.post(&Json::Object(fields));
    }

    fn now(&self) -> u64 {
        self.started.elapsed().as_millis() as u64
    }
}

impl Drop for HistoryWindow {
    fn drop(&mut self) {
        watch_history(None);
    }
}
