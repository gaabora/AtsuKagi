//! The hot corners on Windows (`core/src/hot_corners.rs`). The mouse hook compares each move with a few pixels and sends a message only when the mouse comes to a corner or leaves it. Everything else is on the main thread.

use crate::border_window::monitors;
use crate::input::{is_anything_down, InputMessage, MOUSE_CODES};
use crate::window_api::GetForegroundWindow;
use crate::workspace_windows::WindowsReader;
use haribol_core::hot_corners::{Corner, CornerMap, CornerSettings, CornerVisit};
use haribol_core::window_patterns::matches;
use haribol_core::{Rect, WindowId};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::mpsc::Sender;
use std::sync::Mutex;
use std::time::Duration;

static IS_WANTED: AtomicBool = AtomicBool::new(false);
static MAP: Mutex<Option<CornerMap>> = Mutex::new(None);
/// The place of the corner with the mouse in the list of `MAP`, plus one. 0: the mouse is in no corner.
static INSIDE: AtomicUsize = AtomicUsize::new(0);

/// For the mouse hook: the corner that the mouse came to, or Some(None) when it left one. None: nothing changed.
pub(crate) fn on_move(x: i32, y: i32) -> Option<Option<Corner>> {
    if !IS_WANTED.load(Ordering::Relaxed) {
        return None;
    }
    // The hook never waits: while the main thread changes the map, the next move of the mouse is soon enough.
    let found = MAP.try_lock().ok()?.as_ref()?.at(x, y);
    let inside = found.map_or(0, |(place, _)| place + 1);
    (INSIDE.swap(inside, Ordering::Relaxed) != inside).then(|| found.map(|(_, corner)| corner))
}

/// For the mouse hook: true when a button or the wheel is used in a corner.
pub(crate) fn is_inside() -> bool {
    INSIDE.load(Ordering::Relaxed) != 0
}

fn watch(map: Option<CornerMap>) {
    IS_WANTED.store(map.is_some(), Ordering::Relaxed);
    INSIDE.store(0, Ordering::Relaxed);
    *MAP.lock().unwrap_or_else(|poison| poison.into_inner()) = map;
}

/// The corners for the main thread.
pub struct HotCorners {
    settings: CornerSettings,
    monitors: Vec<Rect>,
    map: CornerMap,
    visit: CornerVisit,
    sender: Sender<InputMessage>,
}

impl HotCorners {
    pub fn new(settings: CornerSettings, sender: Sender<InputMessage>) -> HotCorners {
        let mut corners = HotCorners { map: CornerMap::default(), settings, monitors: monitors(), visit: CornerVisit::default(), sender };
        corners.follow();
        corners
    }

    /// New settings count at once.
    pub fn set(&mut self, settings: CornerSettings) {
        if settings != self.settings {
            self.settings = settings;
            self.follow();
        }
    }

    /// The user can add a monitor or change its size. Call it from time to time.
    pub fn look_at_monitors(&mut self) {
        if self.settings.is_on() {
            self.set_monitors(monitors());
        }
    }

    fn set_monitors(&mut self, monitors: Vec<Rect>) {
        if monitors != self.monitors {
            self.monitors = monitors;
            self.follow();
        }
    }

    fn follow(&mut self) {
        self.visit.block();
        self.map = CornerMap::new(&self.monitors, &self.settings);
        watch(self.settings.is_on().then(|| self.map.clone()));
    }

    /// The mouse came to a corner or left it.
    pub fn on_corner(&mut self, corner: Option<Corner>) {
        if let Some(stamp) = self.visit.on_move(corner, is_anything_down(&MOUSE_CODES)) {
            let (sender, delay) = (self.sender.clone(), self.settings.delay_ms);
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(delay));
                let _ = sender.send(InputMessage::CornerWait(stamp));
            });
        }
    }

    /// A button or the wheel was used in the corner.
    pub fn block(&mut self) {
        self.visit.block();
    }

    /// The wait is over: the action to run, if nothing speaks against it. `pointer` is the place of the mouse now, `is_map_open` tells that the overview covers the screen.
    pub fn on_wait(&mut self, stamp: u64, pointer: Option<(i32, i32)>, is_map_open: bool) -> Option<String> {
        let corner = self.visit.on_wait(stamp)?;
        let (x, y) = pointer?;
        // Another program can move the mouse without a message to the hook.
        let is_there = self.map.at(x, y).is_some_and(|(_, known)| known == corner);
        if !is_there || is_anything_down(&MOUSE_CODES) || !is_map_open && self.is_taken(x, y) {
            return None;
        }
        self.settings.action(corner).map(str::to_string)
    }

    /// Something else has this corner now: a full screen program, a program of the list, the dock, or the handle of a stashed window.
    fn is_taken(&self, x: i32, y: i32) -> bool {
        let active = unsafe { GetForegroundWindow() };
        let is_covered = |monitor: Rect| crate::dock_window::is_full_screen(active, (monitor.left, monitor.top, monitor.left + monitor.width, monitor.top + monitor.height));
        self.settings.is_off_in_full_screen && self.map.monitor_at(x, y).is_some_and(is_covered)
            || active != 0 && matches(&self.settings.closed_in, active as WindowId, &WindowsReader)
            || crate::dock_window::is_own_bar_at(x, y)
    }
}

impl Drop for HotCorners {
    fn drop(&mut self) {
        watch(None);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;

    /// One test for the statics, because tests run at the same time.
    #[test]
    fn the_hook_tells_only_the_changes() {
        let read = |action: &'static str| CornerSettings::read(move |name| (name == "TopLeft").then(|| action.to_string()));
        let (sender, _receiver) = mpsc::channel();
        let mut corners = HotCorners::new(read("none"), sender);
        corners.set_monitors(vec![Rect { left: 0, top: 0, width: 800, height: 600 }]);
        assert_eq!((on_move(0, 0), is_inside()), (None, false));
        corners.set(read("overview"));
        assert_eq!([on_move(400, 300), on_move(1, 1), on_move(0, 0), on_move(-9, 2)], [None, Some(Some(Corner::TopLeft)), None, None]);
        assert!(is_inside());
        assert_eq!([on_move(50, 0), on_move(51, 0)], [Some(None), None]);
        // The monitor changed: the mouse can be in a corner of the new one.
        on_move(0, 0);
        corners.set_monitors(vec![Rect { left: 0, top: 0, width: 400, height: 300 }]);
        assert!(!is_inside());
        // The mouse is not in the corner any more when the wait ends.
        assert_eq!(corners.visit.on_move(Some(Corner::TopLeft), false).and_then(|stamp| corners.on_wait(stamp, Some((200, 200)), true)), None);
        drop(corners);
        assert_eq!((on_move(0, 0), is_inside()), (None, false));
    }
}
