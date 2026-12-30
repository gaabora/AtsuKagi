//! Hot corners: the mouse rests in a corner of the screen for a moment, and an action runs. Only this core has them, not the AutoHotkey version.
//! All corners are off until the user gives them an action. The rules are here: which points are a corner, and one run for each visit. The backend tells the moves of the mouse and looks at the windows.

use crate::options::is_on_text;
use crate::window_patterns::{parse_list, Pattern};
use crate::Rect;

/// The part of the config file, which is also the name of the page in the settings window.
pub const SECTION: &str = "HotCorners";
const DEFAULT_DELAY_MS: u64 = 250;
const LEAST_DELAY_MS: u64 = 50;
const MOST_DELAY_MS: u64 = 3000;
/// The size of a corner in pixels. A mouse that is pushed into the corner is on its last pixel.
const SIZE: i32 = 3;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Corner {
    TopLeft,
    TopRight,
    BottomLeft,
    BottomRight,
}

impl Corner {
    const ALL: [Corner; 4] = [Corner::TopLeft, Corner::TopRight, Corner::BottomLeft, Corner::BottomRight];

    /// The name of its setting. The value is an action, as for a click on the icon in the tray: `none`, `settings`, `overview` or an action text.
    fn setting(self) -> &'static str {
        ["TopLeft", "TopRight", "BottomLeft", "BottomRight"][self as usize]
    }

    /// The last pixel of this corner of an area.
    fn pixel(self, area: &Rect) -> (i32, i32) {
        let (right, bottom) = (area.left + area.width - 1, area.top + area.height - 1);
        match self {
            Corner::TopLeft => (area.left, area.top),
            Corner::TopRight => (right, area.top),
            Corner::BottomLeft => (area.left, bottom),
            Corner::BottomRight => (right, bottom),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct CornerSettings {
    /// In the order of `Corner::ALL`. None: the corner is off.
    actions: [Option<String>; 4],
    pub delay_ms: u64,
    /// The corners of each monitor, not only the four of the whole desktop.
    is_each_monitor: bool,
    pub is_off_in_full_screen: bool,
    /// The programs where the corners are off.
    pub closed_in: Vec<Pattern>,
}

impl CornerSettings {
    /// `get` gives the text of a setting, None when the config has none.
    pub fn read(get: impl Fn(&str) -> Option<String>) -> CornerSettings {
        let action = |corner: Corner| get(corner.setting()).map(|text| text.trim().to_string()).filter(|text| !text.is_empty() && text != "none");
        let delay = get("DelayMs").and_then(|text| text.trim().parse::<u64>().ok()).unwrap_or(DEFAULT_DELAY_MS);
        CornerSettings {
            actions: Corner::ALL.map(action),
            delay_ms: delay.clamp(LEAST_DELAY_MS, MOST_DELAY_MS),
            is_each_monitor: get("Monitors").is_some_and(|text| text.trim().eq_ignore_ascii_case("each")),
            is_off_in_full_screen: get("OffInFullScreen").is_none_or(|text| is_on_text(&text)),
            closed_in: parse_list(&get("OffIn").unwrap_or_default()),
        }
    }

    pub fn action(&self, corner: Corner) -> Option<&str> {
        self.actions[corner as usize].as_deref()
    }

    pub fn is_on(&self) -> bool {
        self.actions.iter().any(Option::is_some)
    }
}

/// The corners with an action, ready for a fast check at each move of the mouse.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CornerMap {
    monitors: Vec<Rect>,
    /// Each corner with its last pixel.
    corners: Vec<(Corner, (i32, i32))>,
}

fn holds(area: &Rect, x: i32, y: i32) -> bool {
    x >= area.left && x < area.left + area.width && y >= area.top && y < area.top + area.height
}

/// The nearest point of the area.
fn into_area(area: &Rect, x: i32, y: i32) -> (i32, i32) {
    (x.clamp(area.left, area.left + area.width - 1), y.clamp(area.top, area.top + area.height - 1))
}

impl CornerMap {
    pub fn new(monitors: &[Rect], settings: &CornerSettings) -> CornerMap {
        let monitors: Vec<Rect> = monitors.iter().filter(|monitor| monitor.width > 0 && monitor.height > 0).copied().collect();
        let wanted = Corner::ALL.into_iter().filter(|corner| settings.action(*corner).is_some());
        let corners = if settings.is_each_monitor {
            wanted.flat_map(|corner| monitors.iter().map(move |monitor| (corner, corner.pixel(monitor)))).collect()
        } else {
            // Monitors of different sizes leave no monitor in some corners of the desktop. The nearest corner of a monitor counts then.
            let (left, top) = (monitors.iter().map(|monitor| monitor.left).min().unwrap_or(0), monitors.iter().map(|monitor| monitor.top).min().unwrap_or(0));
            let (right, bottom) = (monitors.iter().map(|monitor| monitor.left + monitor.width).max().unwrap_or(0), monitors.iter().map(|monitor| monitor.top + monitor.height).max().unwrap_or(0));
            let desktop = Rect { left, top, width: right - left, height: bottom - top };
            wanted.filter_map(|corner| {
                let end = corner.pixel(&desktop);
                let pixels = monitors.iter().map(|monitor| corner.pixel(monitor));
                pixels.min_by_key(|pixel| i64::from(pixel.0.abs_diff(end.0)) + i64::from(pixel.1.abs_diff(end.1))).map(|pixel| (corner, pixel))
            }).collect()
        };
        CornerMap { monitors, corners }
    }

    /// The place in the list and the corner at this point. A point outside all monitors, which a hook can tell, counts where the system puts the mouse.
    pub fn at(&self, x: i32, y: i32) -> Option<(usize, Corner)> {
        let monitor = self.monitors.iter().min_by_key(|monitor| {
            let near = into_area(monitor, x, y);
            i64::from(near.0.abs_diff(x)) + i64::from(near.1.abs_diff(y))
        })?;
        let (x, y) = into_area(monitor, x, y);
        // The next monitor begins at the pixel beside an inner corner, so the corner must be on the monitor of the point.
        let place = self.corners.iter().position(|(_, pixel)| holds(monitor, pixel.0, pixel.1) && pixel.0.abs_diff(x) < SIZE as u32 && pixel.1.abs_diff(y) < SIZE as u32)?;
        Some((place, self.corners[place].0))
    }

    /// The monitor at this point.
    pub fn monitor_at(&self, x: i32, y: i32) -> Option<Rect> {
        self.monitors.iter().find(|monitor| holds(monitor, x, y)).copied()
    }
}

/// One visit of the mouse in a corner: it waits, and it runs one action at most. The mouse must leave the corner before the next one.
#[derive(Debug, Default)]
pub struct CornerVisit {
    waiting: Option<Corner>,
    /// The number of the newest visit, so the wait of an older one does nothing.
    stamp: u64,
}

impl CornerVisit {
    /// The mouse came to a corner, or left it (None). `is_busy`: a button is down. The answer is the number of a wait that must start now.
    pub fn on_move(&mut self, corner: Option<Corner>, is_busy: bool) -> Option<u64> {
        self.stamp += 1;
        self.waiting = corner.filter(|_| !is_busy);
        self.waiting.map(|_| self.stamp)
    }

    /// The user uses the corner for something else, for example a click on the button of the Start menu. This visit runs nothing.
    pub fn block(&mut self) {
        self.waiting = None;
    }

    /// A wait ended. The answer is the corner whose action runs now, when nothing else speaks against it. The visit is over.
    pub fn on_wait(&mut self, stamp: u64) -> Option<Corner> {
        if stamp == self.stamp { self.waiting.take() } else { None }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settings(pairs: &[(&str, &str)]) -> CornerSettings {
        CornerSettings::read(|name| pairs.iter().find(|(known, _)| *known == name).map(|(_, text)| text.to_string()))
    }

    const ALL_ON: [(&str, &str); 4] = [("TopLeft", "overview"), ("TopRight", "settings"), ("BottomLeft", "CloseWindow"), ("BottomRight", "Run(calc.exe)")];

    fn screen(left: i32, top: i32, width: i32, height: i32) -> Rect {
        Rect { left, top, width, height }
    }

    #[test]
    fn all_corners_are_off_until_they_have_an_action() {
        let empty = settings(&[]);
        assert!(!empty.is_on() && !settings(&[("TopLeft", "none"), ("TopRight", " ")]).is_on());
        assert_eq!((empty.delay_ms, empty.is_each_monitor, empty.is_off_in_full_screen, empty.closed_in.len()), (250, false, true, 0));
        assert_eq!(CornerMap::new(&[screen(0, 0, 100, 100)], &empty).at(0, 0), None);
        let some = settings(&[("BottomLeft", " Run(calc.exe) "), ("DelayMs", "1"), ("Monitors", "each"), ("OffInFullScreen", "0"), ("OffIn", "exe:game.exe")]);
        assert_eq!((some.is_on(), some.action(Corner::BottomLeft), some.action(Corner::TopLeft)), (true, Some("Run(calc.exe)"), None));
        assert_eq!((some.delay_ms, some.is_each_monitor, some.is_off_in_full_screen, some.closed_in.len()), (50, true, false, 1));
    }

    #[test]
    fn a_corner_has_some_pixels_and_the_edge_beside_it_is_free() {
        let map = CornerMap::new(&[screen(0, 0, 1920, 1080)], &settings(&ALL_ON));
        let at = |x, y| map.at(x, y).map(|(_, corner)| corner);
        assert_eq!([at(0, 0), at(1919, 0), at(0, 1079), at(1919, 1079)], [Some(Corner::TopLeft), Some(Corner::TopRight), Some(Corner::BottomLeft), Some(Corner::BottomRight)]);
        assert_eq!([at(2, 2), at(3, 0), at(0, 3), at(960, 0), at(500, 500)], [Some(Corner::TopLeft), None, None, None, None]);
        // The hook tells where the hand wants to go, also outside the screen.
        assert_eq!([at(-40, -7), at(2500, -1), at(-3, 500)], [Some(Corner::TopLeft), Some(Corner::TopRight), None]);
        assert_eq!(map.monitor_at(5, 5), Some(screen(0, 0, 1920, 1080)));
    }

    #[test]
    fn two_monitors_have_four_corners_or_eight() {
        let monitors = [screen(0, 0, 1000, 800), screen(1000, 0, 1000, 800)];
        let desktop = CornerMap::new(&monitors, &settings(&ALL_ON));
        assert_eq!([desktop.at(999, 0), desktop.at(1000, 0)], [None, None]);
        assert_eq!(desktop.at(1999, 799).map(|(_, corner)| corner), Some(Corner::BottomRight));
        let each = CornerMap::new(&monitors, &settings(&[ALL_ON.as_slice(), &[("Monitors", "each")]].concat()));
        // The two corners in the middle are beside each other, and each one is on its own monitor.
        let (left, right) = (each.at(999, 0).unwrap(), each.at(1000, 0).unwrap());
        assert_eq!((left.1, right.1), (Corner::TopRight, Corner::TopLeft));
        assert_ne!(left.0, right.0);
        assert_ne!(right.0, each.at(0, 0).unwrap().0, "the same corner of another monitor is another visit");
    }

    #[test]
    fn a_smaller_monitor_still_gives_the_desktop_four_corners() {
        // The left monitor begins lower, so no monitor is in the left top corner of the desktop.
        let map = CornerMap::new(&[screen(0, 100, 500, 400), screen(500, 0, 1000, 800)], &settings(&ALL_ON));
        assert_eq!(map.at(0, 100).map(|(_, corner)| corner), Some(Corner::TopLeft));
        assert_eq!(map.at(500, 0), None);
        assert_eq!(map.at(1499, 799).map(|(_, corner)| corner), Some(Corner::BottomRight));
    }

    #[test]
    fn a_visit_runs_once_and_only_after_its_own_wait() {
        let mut visit = CornerVisit::default();
        let first = visit.on_move(Some(Corner::TopLeft), false).unwrap();
        assert_eq!((visit.on_wait(first), visit.on_wait(first)), (Some(Corner::TopLeft), None));
        // The mouse goes away and comes back before the old wait ends.
        visit.on_move(None, false);
        let second = visit.on_move(Some(Corner::TopRight), false).unwrap();
        assert_eq!(visit.on_move(None, false), None);
        let third = visit.on_move(Some(Corner::TopRight), false).unwrap();
        assert_eq!((visit.on_wait(second), visit.on_wait(third)), (None, Some(Corner::TopRight)));
    }

    #[test]
    fn a_click_or_a_held_button_ends_the_visit() {
        let mut visit = CornerVisit::default();
        let stamp = visit.on_move(Some(Corner::BottomLeft), false).unwrap();
        visit.block();
        assert_eq!(visit.on_wait(stamp), None);
        assert_eq!(visit.on_move(Some(Corner::BottomLeft), true), None, "a drag into the corner");
    }

    /// The dock comes when the mouse is at its edge. Its panel keeps a distance to the corners, so one place never does both.
    #[test]
    fn the_dock_leaves_the_corners_free() {
        use crate::dock::{Edge, Layout, Settings};
        let bounds = (0, 0, 1920, 1080);
        let monitor = crate::workspaces::Monitor { name: String::new(), bounds: "0,0,1920,1080".to_string(), work_area: screen(0, 0, 1920, 1080), primary: true };
        for edge in [Edge::Left, Edge::Top, Edge::Right, Edge::Bottom] {
            for place in [0, 1000] {
                let layout = Layout::new(&Settings { edge, place, ..Settings::default() }, &[], &monitor);
                for corner in Corner::ALL {
                    let (x, y) = corner.pixel(&screen(0, 0, 1920, 1080));
                    for (x, y) in [(x, y), (x.clamp(SIZE - 1, 1920 - SIZE), y), (x, y.clamp(SIZE - 1, 1080 - SIZE))] {
                        assert!(!layout.is_at_edge((x, y), bounds), "{edge:?} {place} {corner:?}");
                    }
                }
            }
        }
    }
}
