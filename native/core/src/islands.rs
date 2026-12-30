//! The islands: the tray and the clock as small bars of their own, each at its own place at an edge of the screen. The windows are in the dock (`dock.rs`). Only this core has the islands, not the AutoHotkey version.
//! The rules are here: the settings, the places, the drag, the month of the clock and the cells of the tray. `windows/src/island_window.rs` draws them.

use crate::cron::{date_of, days_of};
use crate::dock::{bounds_of, monitor_at, Edge, Spot, MIDDLE};
use crate::options::is_on_text;
use crate::tray_icons::HiddenIcons;
use crate::workspaces::Monitor;
use crate::Rect;

/// The part of the config file, which is also the name of the page in the settings window.
pub const SECTION: &str = "Islands";
/// The distance of an island to the edges and to another island.
pub const GAP: i32 = 8;
/// A drag starts after this many pixels, so a click with a small move stays a click.
pub const DRAG_START: i32 = 6;
/// A dragged island this near to an end or to the middle of its edge goes there.
const END_SNAP: i32 = 12;
const MIDDLE_SNAP: i32 = 6;
/// Another edge gets the island when the pointer is nearer to it by this many pixels.
const EDGE_HOLD: i32 = 40;
/// The corners stay free for the hot corners.
const CORNER: i32 = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Clock,
    Tray,
}

impl Kind {
    /// The first one keeps its place when two islands meet.
    pub const ALL: [Kind; 2] = [Kind::Clock, Kind::Tray];

    /// The names of its settings: on or off, the edge, the place in percent and the monitor. The last three come from a drag and are not on the settings page.
    pub fn keys(self) -> [&'static str; 4] {
        match self {
            Kind::Clock => ["ShowClock", "ClockEdge", "ClockPlace", "ClockMonitor"],
            Kind::Tray => ["ShowTray", "TrayEdge", "TrayPlace", "TrayMonitor"],
        }
    }

    pub fn default_edge(self) -> Edge {
        if self == Kind::Clock { Edge::Top } else { Edge::Bottom }
    }
}

/// `HideIslands`: when an island goes away. It comes back when the mouse rests at its edge.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Hiding {
    Never,
    /// While the active window is under it, so it never covers the close button of a maximized window.
    #[default]
    Covered,
    Always,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place {
    pub is_on: bool,
    pub edge: Edge,
    /// Along the edge, from 0 to 1000, as `Settings::place` of the dock.
    pub along: i32,
    pub monitor: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct IslandSettings {
    pub clock: Place,
    pub tray: Place,
    pub hiding: Hiding,
    pub height: i32,
    pub shows_date: bool,
    pub shows_seconds: bool,
    pub shows_layout: bool,
    pub hidden: HiddenIcons,
}

impl IslandSettings {
    /// `get` gives the text of a setting, None when the config has none.
    pub fn read(get: impl Fn(&str) -> Option<String>) -> IslandSettings {
        let flag = |key: &str, default: bool| get(key).map_or(default, |text| is_on_text(&text));
        let place = |kind: Kind| {
            let [is_on, edge, along, monitor] = kind.keys();
            let percent = get(along).and_then(|text| text.trim().parse::<f64>().ok()).filter(|percent| percent.is_finite()).unwrap_or(100.0);
            Place {
                is_on: flag(is_on, true),
                edge: get(edge).filter(|text| !text.trim().is_empty()).map_or(kind.default_edge(), |text| Edge::from_name(&text)),
                along: (percent.clamp(0.0, 100.0) * 10.0).round() as i32,
                monitor: get(monitor).unwrap_or_default().trim().to_string(),
            }
        };
        IslandSettings {
            clock: place(Kind::Clock),
            tray: place(Kind::Tray),
            hiding: match get("HideIslands").unwrap_or_default().trim().to_ascii_lowercase().as_str() {
                "never" => Hiding::Never,
                "always" => Hiding::Always,
                _ => Hiding::Covered,
            },
            height: get("IslandHeight").and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(38).clamp(28, 64),
            shows_date: flag("ShowDate", true),
            shows_seconds: flag("ShowSeconds", false),
            shows_layout: flag("ShowLayout", true),
            hidden: HiddenIcons::parse(&get("HiddenIcons").unwrap_or_default()),
        }
    }

    pub fn place(&self, kind: Kind) -> &Place {
        if kind == Kind::Clock { &self.clock } else { &self.tray }
    }

    pub fn place_mut(&mut self, kind: Kind) -> &mut Place {
        if kind == Kind::Clock { &mut self.clock } else { &mut self.tray }
    }
}

/// The place of an island of this size (width, height) on the work area of its monitor.
pub fn place_on(area: &Rect, edge: Edge, along: i32, size: (i32, i32)) -> Rect {
    let at = |start: i32, extent: i32, length: i32| {
        let room = extent - length - 2 * GAP;
        if room <= 0 || along == MIDDLE { start + (extent - length) / 2 } else { start + GAP + (f64::from(room) * f64::from(along) / 1000.0).round() as i32 }
    };
    let (left, top) = match edge {
        Edge::Top => (at(area.left, area.width, size.0), area.top + GAP),
        Edge::Bottom => (at(area.left, area.width, size.0), area.top + area.height - GAP - size.1),
        Edge::Left => (area.left + GAP, at(area.top, area.height, size.1)),
        Edge::Right => (area.left + area.width - GAP - size.0, at(area.top, area.height, size.1)),
    };
    Rect { left, top, width: size.0, height: size.1 }
}

fn meet(first: &Rect, second: &Rect, gap: i32) -> bool {
    first.left < second.left + second.width + gap && second.left < first.left + first.width + gap && first.top < second.top + second.height + gap && second.top < first.top + first.height + gap
}

pub fn holds(rect: &Rect, point: (i32, i32)) -> bool {
    point.0 >= rect.left && point.0 < rect.left + rect.width && point.1 >= rect.top && point.1 < rect.top + rect.height
}

/// Two rectangles share a part of the screen.
pub fn overlap(first: &Rect, second: &Rect) -> bool {
    meet(first, second, 0)
}

/// Moves an island beside the one that it would cover, so two islands at one end of an edge stand in a row.
pub fn beside(fixed: &Rect, island: Rect, area: &Rect, edge: Edge) -> Rect {
    if !meet(fixed, &island, GAP) {
        return island;
    }
    let fits = |rect: &Rect| rect.left >= area.left && rect.top >= area.top && rect.left + rect.width <= area.left + area.width && rect.top + rect.height <= area.top + area.height;
    let (before, after) = if edge.is_vertical() {
        (Rect { top: fixed.top - GAP - island.height, ..island }, Rect { top: fixed.top + fixed.height + GAP, ..island })
    } else {
        (Rect { left: fixed.left - GAP - island.width, ..island }, Rect { left: fixed.left + fixed.width + GAP, ..island })
    };
    let is_before = if edge.is_vertical() { 2 * island.top + island.height < 2 * fixed.top + fixed.height } else { 2 * island.left + island.width < 2 * fixed.left + fixed.width };
    let order = if is_before { [before, after] } else { [after, before] };
    order.into_iter().find(fits).unwrap_or(island)
}

/// The place of a list, a month or a text next to an island or an icon: on its inner side, inside the area.
pub fn popup_place(anchor: &Rect, size: (i32, i32), edge: Edge, area: &Rect) -> Rect {
    let (middle_left, middle_top) = (anchor.left + (anchor.width - size.0) / 2, anchor.top + (anchor.height - size.1) / 2);
    let (left, top) = match edge {
        Edge::Top => (middle_left, anchor.top + anchor.height + GAP),
        Edge::Bottom => (middle_left, anchor.top - GAP - size.1),
        Edge::Left => (anchor.left + anchor.width + GAP, middle_top),
        Edge::Right => (anchor.left - GAP - size.0, middle_top),
    };
    let into = |value: i32, start: i32, extent: i32, length: i32| value.min(start + extent - GAP - length).max(start + GAP);
    Rect { left: into(left, area.left, area.width, size.0), top: into(top, area.top, area.height, size.1), width: size.0, height: size.1 }
}

/// The pointer is at the last pixels of the screen beside a hidden island. `bounds`: left, top, right and bottom of the monitor.
pub fn is_at_edge(island: &Rect, edge: Edge, bounds: (i32, i32, i32, i32), point: (i32, i32)) -> bool {
    let is_there = match edge {
        Edge::Left => point.0 <= bounds.0 + 1,
        Edge::Right => point.0 >= bounds.2 - 2,
        Edge::Top => point.1 <= bounds.1 + 1,
        Edge::Bottom => point.1 >= bounds.3 - 2,
    };
    let is_on_monitor = point.0 >= bounds.0 && point.0 < bounds.2 && point.1 >= bounds.1 && point.1 < bounds.3;
    let (along, start, length, first, last) = if edge.is_vertical() { (point.1, island.top, island.height, bounds.1, bounds.3) } else { (point.0, island.left, island.width, bounds.0, bounds.2) };
    is_there && is_on_monitor && along >= start && along < start + length && along >= first + CORNER && along < last - CORNER
}

/// The user holds an island with the mouse.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct IslandDrag {
    start: (i32, i32),
    /// From the left top corner of the island to the pointer.
    grab: (i32, i32),
    edge: Edge,
    pub is_moving: bool,
}

impl IslandDrag {
    pub fn new(pointer: (i32, i32), island: &Rect, edge: Edge) -> IslandDrag {
        IslandDrag { start: pointer, grab: (pointer.0 - island.left, pointer.1 - island.top), edge, is_moving: false }
    }

    /// Where the island is for this pointer. None before the drag starts, and outside all monitors.
    pub fn follow(&mut self, pointer: (i32, i32), monitors: &[Monitor], size: (i32, i32)) -> Option<Spot> {
        self.is_moving |= (pointer.0 - self.start.0).abs().max((pointer.1 - self.start.1).abs()) >= DRAG_START;
        let monitor = monitor_at(monitors, pointer).filter(|_| self.is_moving)?;
        let (left, top, right, bottom) = bounds_of(&monitors[monitor])?;
        let away = |edge: Edge| match edge {
            Edge::Left => pointer.0 - left,
            Edge::Right => right - 1 - pointer.0,
            Edge::Top => pointer.1 - top,
            Edge::Bottom => bottom - 1 - pointer.1,
        };
        let nearest = [Edge::Top, Edge::Bottom, Edge::Left, Edge::Right].into_iter().min_by_key(|edge| away(*edge))?;
        if away(nearest) + EDGE_HOLD < away(self.edge) {
            self.edge = nearest;
        }
        let area = monitors[monitor].work_area;
        let (start, extent, length) = if self.edge.is_vertical() { (pointer.1 - self.grab.1 - area.top, area.height, size.1) } else { (pointer.0 - self.grab.0 - area.left, area.width, size.0) };
        let room = extent - length - 2 * GAP;
        let place = if room <= 0 || (2 * start + length - extent).abs() <= 2 * MIDDLE_SNAP {
            MIDDLE
        } else if start - GAP <= END_SNAP {
            0
        } else if start - GAP >= room - END_SNAP {
            1000
        } else {
            (f64::from(start - GAP) / f64::from(room) * 1000.0).round() as i32
        };
        Some(Spot { monitor, edge: self.edge, place })
    }
}

/// A cell of the tray island.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Cell {
    /// Opens the list of the hidden icons.
    Arrow,
    /// An icon, by its place in the list of the icons that are not hidden.
    Icon(usize),
    Layout,
}

/// The width of the tray island and its cells, each with its left side and its width.
pub fn tray_cells(icons: usize, has_arrow: bool, has_layout: bool, height: i32) -> (i32, Vec<(Cell, i32, i32)>) {
    let (pad, width) = (height / 4, height * 3 / 4);
    let kinds = has_arrow.then_some(Cell::Arrow).into_iter().chain((0..icons).map(Cell::Icon)).chain(has_layout.then_some(Cell::Layout));
    let cells: Vec<(Cell, i32, i32)> = kinds.enumerate().map(|(place, cell)| (cell, pad + place as i32 * width, width)).collect();
    // An empty island is still there, as a place for the first icon.
    (2 * pad + width * cells.len().max(1) as i32, cells)
}

/// The list of the hidden icons: three in a row.
pub const LIST_COLUMNS: usize = 3;
pub const LIST_CELL: (i32, i32) = (92, 64);
pub const LIST_PAD: i32 = 12;

pub fn list_size(count: usize) -> (i32, i32) {
    let columns = count.clamp(1, LIST_COLUMNS) as i32;
    let rows = count.div_ceil(LIST_COLUMNS).max(1) as i32;
    // An empty list has room for its sentence.
    (2 * LIST_PAD + LIST_CELL.0 * if count == 0 { 2 } else { columns }, 2 * LIST_PAD + LIST_CELL.1 * rows)
}

/// Left and top of a cell of the list.
pub fn list_cell(place: usize) -> (i32, i32) {
    (LIST_PAD + (place % LIST_COLUMNS) as i32 * LIST_CELL.0, LIST_PAD + (place / LIST_COLUMNS) as i32 * LIST_CELL.1)
}

pub fn list_cell_at(count: usize, x: i32, y: i32) -> Option<usize> {
    (0..count).find(|place| {
        let (left, top) = list_cell(*place);
        x >= left && x < left + LIST_CELL.0 && y >= top && y < top + LIST_CELL.1
    })
}

/// The month that the clock shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Month {
    pub year: i64,
    /// From 1 to 12.
    pub month: i64,
}

impl Month {
    pub fn moved(self, months: i64) -> Month {
        let count = self.year * 12 + self.month - 1 + months;
        Month { year: count.div_euclid(12), month: count.rem_euclid(12) + 1 }
    }

    /// The empty cells before the first day and the count of the days. `first_day` is the first day of a week: 0 for Monday to 6 for Sunday.
    pub fn days(self, first_day: i64) -> (usize, usize) {
        let (first, next) = (days_of(self.year, self.month, 1), self.moved(1));
        // 1970-01-01 was a Thursday.
        let weekday = (first + 3).rem_euclid(7);
        ((weekday - first_day).rem_euclid(7) as usize, (days_of(next.year, next.month, 1) - first) as usize)
    }

    /// A date with this day of the week, for the names above the columns.
    pub fn date_of_weekday(weekday: i64) -> (i64, i64, i64) {
        // 1970-01-05 was a Monday.
        date_of(4 + weekday)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const AREA: Rect = Rect { left: 0, top: 0, width: 1600, height: 900 };

    fn settings(pairs: &[(&str, &str)]) -> IslandSettings {
        IslandSettings::read(|name| pairs.iter().find(|(known, _)| *known == name).map(|(_, text)| text.to_string()))
    }

    fn monitors() -> Vec<Monitor> {
        vec![Monitor { name: "one".into(), bounds: "0,0,1600,940".into(), work_area: AREA, primary: true }, Monitor { name: "two".into(), bounds: "1600,0,2600,800".into(), work_area: Rect { left: 1600, top: 0, width: 1000, height: 800 }, primary: false }]
    }

    #[test]
    fn the_clock_is_above_and_the_tray_below_at_the_right_end() {
        let empty = settings(&[]);
        assert_eq!((empty.clock.edge, empty.tray.edge, empty.clock.along, empty.hiding, empty.height), (Edge::Top, Edge::Bottom, 1000, Hiding::Covered, 38));
        assert!(empty.clock.is_on && empty.tray.is_on && empty.shows_date && !empty.shows_seconds && empty.shows_layout);
        assert_eq!(place_on(&AREA, Edge::Top, 1000, (150, 38)), Rect { left: 1442, top: 8, width: 150, height: 38 });
        assert_eq!(place_on(&AREA, Edge::Bottom, 1000, (200, 38)), Rect { left: 1392, top: 854, width: 200, height: 38 });
        let some = settings(&[("ShowTray", "0"), ("ClockEdge", "left"), ("ClockPlace", "12.5"), ("HideIslands", "never"), ("IslandHeight", "900"), ("HiddenIcons", "a.exe#1")]);
        assert_eq!((some.tray.is_on, some.clock.edge, some.clock.along, some.hiding, some.height, some.hidden.text().as_str()), (false, Edge::Left, 125, Hiding::Never, 64, "a.exe#1"));
        assert_eq!(settings(&[("ClockPlace", "NaN")]).clock.along, 1000);
    }

    #[test]
    fn two_islands_at_one_end_stand_in_a_row() {
        let clock = place_on(&AREA, Edge::Bottom, 1000, (150, 38));
        let tray = beside(&clock, place_on(&AREA, Edge::Bottom, 1000, (200, 38)), &AREA, Edge::Bottom);
        assert_eq!(tray.left + tray.width + GAP, clock.left);
        let left_clock = place_on(&AREA, Edge::Bottom, 0, (150, 38));
        assert_eq!(beside(&left_clock, place_on(&AREA, Edge::Bottom, 0, (200, 38)), &AREA, Edge::Bottom).left, 166);
        let side = beside(&place_on(&AREA, Edge::Right, 0, (150, 38)), place_on(&AREA, Edge::Right, 0, (200, 38)), &AREA, Edge::Right);
        assert_eq!((side.top, side.left), (54, 1392));
        let free = place_on(&AREA, Edge::Top, 0, (200, 38));
        assert_eq!(beside(&clock, free, &AREA, Edge::Top), free);
    }

    #[test]
    fn a_list_opens_on_the_inner_side_and_stays_on_the_screen() {
        let tray = place_on(&AREA, Edge::Bottom, 1000, (200, 38));
        let list = popup_place(&tray, (300, 88), Edge::Bottom, &AREA);
        assert_eq!((list.left + list.width, list.top + list.height), (1592, tray.top - GAP));
        let clock = place_on(&AREA, Edge::Top, 1000, (150, 38));
        assert_eq!(popup_place(&clock, (290, 260), Edge::Top, &AREA).top, 54);
        assert!(!overlap(&list, &tray) && overlap(&tray, &tray));
    }

    #[test]
    fn the_edge_beside_a_hidden_island_calls_it_and_the_corner_does_not() {
        let (clock, bounds) = (place_on(&AREA, Edge::Top, 1000, (150, 38)), (0, 0, 1600, 900));
        let at = |x, y| is_at_edge(&clock, Edge::Top, bounds, (x, y));
        assert_eq!([at(1500, 0), at(1500, 5), at(1000, 0), at(1599, 0), at(1500, -5)], [true, false, false, false, false]);
    }

    #[test]
    fn a_drag_goes_along_an_edge_to_its_ends_and_to_other_edges_and_monitors() {
        let clock = place_on(&AREA, Edge::Top, 1000, (150, 38));
        let mut drag = IslandDrag::new((1450, 20), &clock, Edge::Top);
        assert_eq!(drag.follow((1453, 20), &monitors(), (150, 38)), None, "a click with a small move");
        let spot = |drag: &mut IslandDrag, x, y| drag.follow((x, y), &monitors(), (150, 38)).map(|spot| (spot.monitor, spot.edge, spot.place));
        assert_eq!(spot(&mut drag, 733, 20), Some((0, Edge::Top, 500)));
        assert_eq!(spot(&mut drag, 20, 5), Some((0, Edge::Top, 0)));
        assert_eq!(spot(&mut drag, 800, 930), Some((0, Edge::Bottom, 547)));
        assert_eq!(spot(&mut drag, 2590, 400), Some((1, Edge::Right, 509)));
        assert_eq!(spot(&mut drag, 5000, 5000), None);
        // The place gives the same pixels back.
        let place = place_on(&AREA, Edge::Bottom, 547, (150, 38));
        assert!((place.left - 792).abs() <= 1, "{place:?}");
    }

    #[test]
    fn the_cells_of_the_tray_are_in_a_row() {
        let (width, cells) = tray_cells(2, true, true, 40);
        assert_eq!((width, cells), (140, vec![(Cell::Arrow, 10, 30), (Cell::Icon(0), 40, 30), (Cell::Icon(1), 70, 30), (Cell::Layout, 100, 30)]));
        assert_eq!(tray_cells(0, false, false, 40).0, 50);
        assert_eq!((list_size(0), list_size(2), list_size(4)), ((208, 88), (208, 88), (300, 152)));
        assert_eq!((list_cell_at(4, 20, 80), list_cell_at(4, 150, 80), list_cell_at(4, 5, 5)), (Some(3), None, None));
    }

    #[test]
    fn a_month_knows_its_days() {
        let december = Month { year: 2026, month: 12 };
        assert_eq!((december.days(0), december.days(6)), ((1, 31), (2, 31)));
        assert_eq!((december.moved(1), december.moved(-12)), (Month { year: 2027, month: 1 }, Month { year: 2025, month: 12 }));
        assert_eq!(Month { year: 2028, month: 2 }.days(0), (1, 29));
        assert_eq!((Month::date_of_weekday(0), Month::date_of_weekday(6)), ((1970, 1, 5), (1970, 1, 11)));
    }
}
