//! The islands: the tray and the clock as small bars of their own, each at its own place at an edge of the screen. The windows are in the dock (`dock.rs`). Only this core has the islands, not the AutoHotkey version.
//! The rules are here: the settings, the places, the drag, the month of the clock and the cells of the tray. `windows/src/island_window.rs` draws them.

use crate::cron::{date_of, days_of};
use crate::dock::{bounds_of, monitor_at, Edge, Spot, MIDDLE};
use crate::options::is_on_text;
use crate::tray_icons::IconKeys;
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
    pub shape: TrayShape,
    /// The rows or the columns.
    pub lines: usize,
    /// The hidden icons go away after this many seconds without the pointer. 0: only by a click.
    pub hide_again: u64,
    /// The clock is a part of the tray island. See `is_joined`.
    pub joins_clock: bool,
    pub hidden: IconKeys,
    /// The icons of both sides in the order that the user gave them. Not on the settings page.
    pub order: IconKeys,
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
            shape: if get("TrayShape").unwrap_or_default().trim().eq_ignore_ascii_case("columns") { TrayShape::Columns } else { TrayShape::Rows },
            lines: get("TrayLines").and_then(|text| text.trim().parse::<usize>().ok()).unwrap_or(1).clamp(1, 4),
            hide_again: get("HideAgainAfter").and_then(|text| text.trim().parse::<u64>().ok()).unwrap_or(10).min(60),
            joins_clock: flag("JoinClock", false),
            hidden: IconKeys::parse(&get("HiddenIcons").unwrap_or_default()),
            order: IconKeys::parse(&get("IconOrder").unwrap_or_default()),
        }
    }

    /// The clock is in the tray island. Without one of the two there is nothing to join.
    pub fn is_joined(&self) -> bool {
        self.joins_clock && self.tray.is_on && self.clock.is_on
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

/// `TrayShape`: how the icons stand.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum TrayShape {
    /// `TrayLines` rows, the hidden icons on the left of the line.
    #[default]
    Rows,
    /// `TrayLines` icons beside each other, the hidden icons above the line.
    Columns,
}

impl TrayShape {
    pub fn name(self) -> &'static str {
        if self == TrayShape::Rows { "rows" } else { "columns" }
    }
}

/// A cell of the tray island. An icon has its place on its side of the line.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Cell {
    Hidden(usize),
    /// Opens and closes the side of the hidden icons.
    Arrow,
    Icon(usize),
    Layout,
    /// The clock, when it is joined with the tray.
    Clock,
}

/// What the tray island has.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TrayParts {
    /// The height of one row.
    pub height: i32,
    pub shape: TrayShape,
    pub lines: usize,
    /// The icons on both sides, with the gap of a dragged icon.
    pub hidden: usize,
    pub shown: usize,
    pub has_layout: bool,
    /// The hidden side is a drop place of this length, because no icon but the dragged one is there.
    pub drop_place: Option<i32>,
    /// The hidden side is at the other end. See `is_mirrored`.
    pub is_mirrored: bool,
}

/// The places in the open tray island. The closed one is its right or lower end of the size `closed`, so nothing that stays moves. In a mirrored plan everything is in the opposite order, and the closed one is the left or upper end.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrayPlan {
    pub shape: TrayShape,
    pub is_mirrored: bool,
    pub size: (i32, i32),
    pub closed: (i32, i32),
    pub cells: Vec<(Cell, Rect)>,
    /// The room of the line between the hidden icons and the arrow.
    pub line: Rect,
    pub drop_place: Option<Rect>,
    /// The room of the line before the clock.
    pub clock_line: Option<Rect>,
}

/// The side of one cell.
pub fn cell_side(height: i32) -> i32 {
    height * 3 / 4
}

/// The free room at the ends of the tray.
pub fn tray_pad(height: i32) -> i32 {
    height / 4
}

/// The width of the rows together, or of the columns.
pub fn tray_breadth(height: i32, lines: usize) -> i32 {
    height + (lines.max(1) as i32 - 1) * cell_side(height)
}

/// The icons of one side: the length of the side in cells, and for each icon its cell along the island and across it.
fn grid(count: usize, lines: usize, shape: TrayShape) -> (usize, Vec<(usize, usize)>) {
    let places = if shape == TrayShape::Columns {
        (0..count).map(|place| (place / lines, place % lines)).collect()
    } else {
        // The first rows are the longer ones, and no row stays empty while another one has two icons.
        (0..lines).flat_map(|row| (0..count / lines + usize::from(row < count % lines)).map(move |column| (column, row))).collect()
    };
    (count.div_ceil(lines), places)
}

/// `clock` is the size of the joined clock.
pub fn tray_plan(parts: &TrayParts, clock: Option<(i32, i32)>) -> TrayPlan {
    let (lines, is_rows) = (parts.lines.max(1), parts.shape == TrayShape::Rows);
    let (cell, pad, line, breadth) = (cell_side(parts.height), tray_pad(parts.height), parts.height / 6, tray_breadth(parts.height, lines));
    let inset = (parts.height - cell) / 2;
    let rect = |along: i32, length: i32, across: i32, width: i32| if is_rows { Rect { left: along, top: across, width: length, height: width } } else { Rect { left: across, top: along, width, height: length } };
    // The arrow, the lines and the layout go through all rows.
    let whole = |along: i32, length: i32| rect(along, length, inset, breadth - 2 * inset);
    let mut cells = Vec::new();
    let mut at = pad;
    let mut add_side = |start: i32, count: usize, make: fn(usize) -> Cell| {
        let (length, places) = grid(count, lines, parts.shape);
        // Fewer icons than rows stand in the middle.
        let shift = lines.saturating_sub(count) as i32 * cell / 2;
        cells.extend(places.into_iter().enumerate().map(|(place, (along, across))| (make(place), rect(start + along as i32 * cell, cell, inset + shift + across as i32 * cell, cell))));
        length as i32 * cell
    };
    let drop_place = parts.drop_place.map(|length| whole(at, length.max(cell)));
    if let Some(length) = parts.drop_place {
        at += length.max(cell);
        // The gap of the dragged icon is next to the line.
        add_side(at - cell, parts.hidden.min(1), Cell::Hidden);
    } else {
        at += add_side(at, parts.hidden, Cell::Hidden);
    }
    let line_place = whole(at, line);
    let arrow = at + line;
    at = arrow + cell;
    at += add_side(at, parts.shown, Cell::Icon);
    cells.push((Cell::Arrow, whole(arrow, cell)));
    if parts.has_layout {
        cells.push((Cell::Layout, whole(at, cell)));
        at += cell;
    }
    let mut clock_line = None;
    if let Some(size) = clock {
        let length = if is_rows { size.0 } else { size.1 };
        clock_line = Some(whole(at, line));
        // The clock has its own room at both ends.
        cells.push((Cell::Clock, whole(at + line, length)));
        at += line + length;
    } else {
        at += pad;
    }
    let size = |length: i32| if is_rows { (length, breadth) } else { (breadth, length) };
    let plan = TrayPlan { shape: parts.shape, is_mirrored: false, size: size(at), closed: size(at - (arrow - pad)), cells, line: line_place, drop_place, clock_line };
    if parts.is_mirrored { plan.mirrored() } else { plan }
}

/// The hidden side opens to the right or down, because the island is in the left or upper half and has no room on the other side.
pub fn is_mirrored(edge: Edge, along: i32, shape: TrayShape) -> bool {
    match shape {
        TrayShape::Rows if edge.is_vertical() => edge == Edge::Left,
        TrayShape::Columns if !edge.is_vertical() => edge == Edge::Top,
        _ => along < MIDDLE,
    }
}

/// The count of rows or columns with which the open island fits on the work area. `clock` gives the size of the joined clock for a count.
pub fn lines_that_fit(parts: &TrayParts, area: &Rect, mut clock: impl FnMut(usize) -> Option<(i32, i32)>) -> usize {
    let is_rows = parts.shape == TrayShape::Rows;
    let (room, width) = if is_rows { (area.width, area.height) } else { (area.height, area.width) };
    let first = parts.lines.max(1);
    let fits = |lines: &usize| {
        let size = tray_plan(&TrayParts { lines: *lines, ..*parts }, clock(*lines)).size;
        (if is_rows { size.0 } else { size.1 }) <= room - 2 * GAP
    };
    let most = (first..).take_while(|lines| tray_breadth(parts.height, *lines) <= width - 2 * GAP).last().unwrap_or(first);
    (first..=most).find(fits).unwrap_or(most)
}

impl TrayPlan {
    /// The same plan in the opposite order.
    fn mirrored(&self) -> TrayPlan {
        let flip = |rect: &Rect| match self.shape {
            TrayShape::Rows => Rect { left: self.size.0 - rect.left - rect.width, ..*rect },
            TrayShape::Columns => Rect { top: self.size.1 - rect.top - rect.height, ..*rect },
        };
        TrayPlan {
            is_mirrored: !self.is_mirrored,
            cells: self.cells.iter().map(|(cell, rect)| (*cell, flip(rect))).collect(),
            line: flip(&self.line),
            drop_place: self.drop_place.as_ref().map(flip),
            clock_line: self.clock_line.as_ref().map(flip),
            ..self.clone()
        }
    }

    fn along(&self, point: (i32, i32)) -> i32 {
        if self.shape == TrayShape::Rows { point.0 } else { point.1 }
    }

    /// The start and the end of a rectangle along the island.
    pub fn span(&self, rect: &Rect) -> (i32, i32) {
        if self.shape == TrayShape::Rows { (rect.left, rect.left + rect.width) } else { (rect.top, rect.top + rect.height) }
    }

    pub fn cell(&self, cell: Cell) -> Option<Rect> {
        self.cells.iter().find(|(known, _)| *known == cell).map(|(_, rect)| *rect)
    }

    /// The cell under a point of the island. The free room beside the outer rows belongs to them, so the edge of the screen is easy to hit.
    pub fn cell_at(&self, point: (i32, i32)) -> Option<Cell> {
        let (first, last) = if self.shape == TrayShape::Rows { (self.line.top, self.line.top + self.line.height - 1) } else { (self.line.left, self.line.left + self.line.width - 1) };
        let point = if self.shape == TrayShape::Rows { (point.0, point.1.clamp(first, last)) } else { (point.0.clamp(first, last), point.1) };
        self.cells.iter().find(|(_, rect)| holds(rect, point)).map(|(cell, _)| *cell)
    }

    /// Where a dragged icon lands at this point: true for the hidden side, and its place there. `gap` is the side that has the gap now. None on the line and the arrow: the gap stays.
    pub fn landing(&self, point: (i32, i32), gap: bool) -> Option<(bool, usize)> {
        if self.is_mirrored {
            let point = if self.shape == TrayShape::Rows { (self.size.0 - 1 - point.0, point.1) } else { (point.0, self.size.1 - 1 - point.1) };
            return self.mirrored().landing(point, gap);
        }
        let along = self.along(point);
        let is_hidden = along < self.span(&self.line).0;
        if !is_hidden && along < self.span(&self.cell(Cell::Arrow)?).1 {
            return None;
        }
        if is_hidden && self.drop_place.is_some() {
            return Some((true, 0));
        }
        let away = |rect: &Rect| (point.0 - rect.left - rect.width / 2).pow(2) + (point.1 - rect.top - rect.height / 2).pow(2);
        let side = self.cells.iter().filter_map(|(cell, rect)| match cell {
            Cell::Hidden(place) if is_hidden => Some((*place, *rect)),
            Cell::Icon(place) if !is_hidden => Some((*place, *rect)),
            _ => None,
        });
        let count = side.clone().count();
        let Some((place, rect)) = side.min_by_key(|(_, rect)| away(rect)) else {
            return Some((is_hidden, 0));
        };
        // Behind the last icon of the other side.
        let (is_right, is_below) = (point.0 > rect.left + rect.width / 2, point.1 > rect.top + rect.height / 2);
        let is_after = match self.shape {
            TrayShape::Rows => is_right,
            TrayShape::Columns if self.line.width == rect.width => is_below,
            TrayShape::Columns => is_right || point.1 >= rect.top + rect.height,
        };
        let is_behind = gap != is_hidden && place + 1 == count && is_after;
        Some((is_hidden, place + usize::from(is_behind)))
    }
}

/// The open island for the closed one at `rest`: its right and lower end stay, or for a mirrored one its left and upper end, as long as it does not leave the area.
pub fn opened(rest: &Rect, size: (i32, i32), area: &Rect, is_mirrored: bool) -> Rect {
    let into = |value: i32, start: i32, extent: i32, length: i32| value.min(start + extent - GAP - length).max(start + GAP);
    let (left, top) = if is_mirrored { (rest.left, rest.top) } else { (rest.left + rest.width - size.0, rest.top + rest.height - size.1) };
    Rect { left: into(left, area.left, area.width, size.0), top: into(top, area.top, area.height, size.1), width: size.0, height: size.1 }
}

/// The side of the screen that a list or a text beside the tray goes away from, as the edge for `popup_place`: above or below rows, beside columns, also when the tray is at another edge.
pub fn popup_edge(edge: Edge, shape: TrayShape, island: &Rect, area: &Rect) -> Edge {
    match shape {
        TrayShape::Rows if edge.is_vertical() => if 2 * island.top + island.height < 2 * area.top + area.height { Edge::Top } else { Edge::Bottom },
        TrayShape::Columns if !edge.is_vertical() => if 2 * island.left + island.width < 2 * area.left + area.width { Edge::Left } else { Edge::Right },
        _ => edge,
    }
}

/// The lines of the clock in a narrow column. `dates` are the forms of the date, the longest first; the last one is for no room. `fits` measures a text of the time (true) or of the date.
pub fn column_clock(time: &str, dates: &[Vec<String>], mut fits: impl FnMut(&str, bool) -> bool) -> (Vec<String>, Vec<String>) {
    let times = if fits(time, true) { vec![time.to_string()] } else { time.split(|sign: char| !sign.is_alphanumeric()).filter(|part| !part.is_empty()).map(str::to_string).collect() };
    let date = dates.iter().find(|lines| lines.iter().all(|line| fits(line, false))).or(dates.last()).cloned().unwrap_or_default();
    (times, date)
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

    fn parts(shape: TrayShape, lines: usize, hidden: usize, shown: usize) -> TrayParts {
        TrayParts { height: 40, shape, lines, hidden, shown, has_layout: true, drop_place: None, is_mirrored: false }
    }

    /// Left, top, width and height of a cell.
    fn place_of(plan: &TrayPlan, cell: Cell) -> (i32, i32, i32, i32) {
        plan.cell(cell).map(|rect| (rect.left, rect.top, rect.width, rect.height)).unwrap()
    }

    #[test]
    fn one_row_has_the_hidden_icons_the_arrow_the_icons_and_the_layout() {
        let plan = tray_plan(&parts(TrayShape::Rows, 1, 2, 2), None);
        assert_eq!((place_of(&plan, Cell::Hidden(1)), plan.line.left, place_of(&plan, Cell::Arrow), place_of(&plan, Cell::Icon(0)), place_of(&plan, Cell::Layout)), ((40, 5, 30, 30), 70, (76, 5, 30, 30), (106, 5, 30, 30), (166, 5, 30, 30)));
        // The closed island ends at the same place and has only the arrow before the icons.
        assert_eq!((plan.size, plan.closed), ((206, 40), (140, 40)));
        assert_eq!((plan.cell_at((41, 0)), plan.cell_at((41, 39)), plan.cell_at((3, 20)), plan.cell_at((72, 20))), (Some(Cell::Hidden(1)), Some(Cell::Hidden(1)), None, None));
    }

    #[test]
    fn rows_share_the_icons_and_none_stays_empty() {
        let plan = tray_plan(&parts(TrayShape::Rows, 3, 1, 4), None);
        assert_eq!((plan.size.1, place_of(&plan, Cell::Arrow).3, place_of(&plan, Cell::Layout).3), (100, 90, 90));
        let start = place_of(&plan, Cell::Icon(0)).0;
        assert_eq!((0..4).map(|place| place_of(&plan, Cell::Icon(place))).map(|(left, top, ..)| ((left - start) / 30, top)).collect::<Vec<_>>(), [(0, 5), (1, 5), (0, 35), (0, 65)]);
        // One icon stands in the middle of the three rows.
        assert_eq!(place_of(&plan, Cell::Hidden(0)).1, 35);
        assert_eq!(plan.size.0 - plan.closed.0, 30 + 6);
    }

    #[test]
    fn columns_have_the_hidden_side_above_the_line() {
        let plan = tray_plan(&parts(TrayShape::Columns, 2, 3, 2), None);
        assert_eq!((place_of(&plan, Cell::Hidden(1)), place_of(&plan, Cell::Hidden(2)), plan.line.top), ((35, 10, 30, 30), (5, 40, 30, 30), 70));
        assert_eq!((place_of(&plan, Cell::Arrow), place_of(&plan, Cell::Icon(1)), place_of(&plan, Cell::Layout)), ((5, 76, 60, 30), (35, 106, 30, 30), (5, 136, 60, 30)));
        assert_eq!((plan.size, plan.closed), ((70, 176), (70, 110)));
    }

    #[test]
    fn the_joined_clock_is_at_the_end() {
        let row = tray_plan(&parts(TrayShape::Rows, 2, 0, 2), Some((90, 70)));
        assert_eq!((place_of(&row, Cell::Clock).0 + 90, row.size.1, row.clock_line.unwrap().left + 6), (row.size.0, 70, place_of(&row, Cell::Clock).0));
        let column = tray_plan(&parts(TrayShape::Columns, 1, 0, 2), Some((40, 80)));
        assert_eq!((place_of(&column, Cell::Clock).1 + 80, column.size.0), (column.size.1, 40));
        let mut some = settings(&[("JoinClock", "1")]);
        assert!(some.is_joined() && !settings(&[]).is_joined());
        some.tray.is_on = false;
        assert!(!some.is_joined());
    }

    #[test]
    fn too_many_icons_get_more_lines_and_stay_on_the_screen() {
        let many = parts(TrayShape::Rows, 1, 40, 30);
        let lines = lines_that_fit(&many, &AREA, |_| None);
        assert_eq!(lines, 2);
        assert!(tray_plan(&TrayParts { lines, ..many }, None).size.0 <= AREA.width - 2 * GAP);
        assert_eq!(lines_that_fit(&parts(TrayShape::Columns, 1, 20, 20), &AREA, |_| None), 2);
        assert_eq!(lines_that_fit(&parts(TrayShape::Rows, 3, 1, 1), &AREA, |_| None), 3);
    }

    #[test]
    fn the_open_island_keeps_its_end_and_stays_on_the_area() {
        let rest = place_on(&AREA, Edge::Bottom, 1000, (140, 40));
        let open = opened(&rest, (206, 40), &AREA, false);
        assert_eq!((open.left + open.width, open.top), (rest.left + rest.width, rest.top));
        assert_eq!(opened(&place_on(&AREA, Edge::Bottom, 100, (140, 40)), (706, 40), &AREA, false).left, GAP);
        let column = opened(&place_on(&AREA, Edge::Right, 0, (40, 140)), (40, 206), &AREA, true);
        assert_eq!((column.top, column.height), (GAP, 206));
    }

    #[test]
    fn a_tray_in_the_left_or_upper_half_opens_to_the_other_side() {
        use TrayShape::{Columns, Rows};
        assert_eq!([is_mirrored(Edge::Bottom, 0, Rows), is_mirrored(Edge::Top, MIDDLE, Rows), is_mirrored(Edge::Left, 1000, Rows), is_mirrored(Edge::Right, 0, Rows)], [true, false, true, false]);
        assert_eq!([is_mirrored(Edge::Right, 0, Columns), is_mirrored(Edge::Left, 1000, Columns), is_mirrored(Edge::Top, 1000, Columns), is_mirrored(Edge::Bottom, 0, Columns)], [true, false, true, false]);
        for shape in [Rows, Columns] {
            let parts = parts(shape, 2, 3, 4);
            let (plain, mirrored) = (tray_plan(&parts, Some((60, 60))), tray_plan(&TrayParts { is_mirrored: true, ..parts }, Some((60, 60))));
            assert_eq!((mirrored.size, mirrored.closed, mirrored.mirrored()), (plain.size, plain.closed, plain.clone()));
            // The arrow of the closed island is at its end, and it stays there.
            assert_eq!(mirrored.span(&mirrored.cell(Cell::Arrow).unwrap()).1 + tray_pad(40), if shape == Rows { mirrored.closed.0 } else { mirrored.closed.1 });
            let arrow = mirrored.span(&mirrored.cell(Cell::Arrow).unwrap());
            assert!(mirrored.span(&mirrored.line).0 == arrow.1 && mirrored.span(&mirrored.cell(Cell::Hidden(0)).unwrap()).0 > arrow.1 && mirrored.span(&mirrored.cell(Cell::Clock).unwrap()).0 == 0);
            for place in 0..3 {
                let rect = mirrored.cell(Cell::Hidden(place)).unwrap();
                assert_eq!(mirrored.landing((rect.left + 15, rect.top + 15), true), Some((true, place)));
            }
        }
    }

    #[test]
    fn a_dragged_icon_finds_its_place_on_both_sides() {
        // The gap is on the side that stays.
        let plan = tray_plan(&parts(TrayShape::Rows, 1, 2, 3), None);
        assert_eq!([plan.landing((0, 20), false), plan.landing((50, 20), false), plan.landing((68, 20), false)], [Some((true, 0)), Some((true, 1)), Some((true, 2))]);
        assert_eq!([plan.landing((80, 20), false), plan.landing((110, 20), false), plan.landing((190, 20), false)], [None, Some((false, 0)), Some((false, 2))]);
        // The gap is on the hidden side: behind the last icon that stays is a place too.
        assert_eq!(plan.landing((190, 20), true), Some((false, 3)));
        let rows = tray_plan(&parts(TrayShape::Rows, 2, 0, 5), None);
        let (left, top, ..) = place_of(&rows, Cell::Icon(4));
        assert_eq!(rows.landing((left + 5, top + 5), false), Some((false, 4)));
        let columns = tray_plan(&parts(TrayShape::Columns, 1, 2, 2), None);
        let (_, first, ..) = place_of(&columns, Cell::Icon(0));
        assert_eq!([columns.landing((20, 12), false), columns.landing((20, first + 31), false), columns.landing((20, first + 58), true)], [Some((true, 0)), Some((false, 1)), Some((false, 2))]);
        let empty = tray_plan(&TrayParts { drop_place: Some(150), ..parts(TrayShape::Rows, 1, 1, 2) }, None);
        assert_eq!((empty.landing((20, 20), true), place_of(&empty, Cell::Hidden(0)).0 + 30, empty.size.0 - empty.closed.0), (Some((true, 0)), empty.line.left, 156));
    }

    /// The gap follows the pointer. At each place of the pointer it comes to rest, so nothing flickers.
    #[test]
    fn the_gap_comes_to_rest_at_every_place_of_the_pointer() {
        for (shape, lines, place) in [(TrayShape::Rows, 1, 1000), (TrayShape::Rows, 2, 1000), (TrayShape::Rows, 3, 1000), (TrayShape::Rows, 2, 0), (TrayShape::Rows, 2, 400), (TrayShape::Columns, 1, 1000), (TrayShape::Columns, 2, 1000), (TrayShape::Columns, 3, 1000)] {
            for (hidden, shown) in [(0, 0), (0, 4), (1, 3), (3, 2), (4, 5)] {
                let plan_for = |gap: bool| tray_plan(&TrayParts { drop_place: (hidden == 0).then_some(120), is_mirrored: is_mirrored(Edge::Bottom, place, shape), ..parts(shape, lines, hidden + usize::from(gap), shown + usize::from(!gap)) }, None);
                let rect_for = |gap: bool| {
                    let plan = plan_for(gap);
                    opened(&place_on(&AREA, Edge::Bottom, place, plan.closed), plan.size, &AREA, plan.is_mirrored)
                };
                let whole = rect_for(false);
                for x in (whole.left..whole.left + whole.width).step_by(3) {
                    for y in (whole.top..whole.top + whole.height).step_by(7) {
                        let mut gap = (false, 0);
                        let mut steps = 0;
                        loop {
                            let rect = rect_for(gap.0);
                            let next = plan_for(gap.0).landing((x - rect.left, y - rect.top), gap.0).unwrap_or(gap);
                            steps += 1;
                            if next == gap {
                                break;
                            }
                            assert!(steps < 5, "{shape:?} {lines}, {hidden} and {shown}, pointer {x} {y}: {gap:?} and {next:?}");
                            gap = next;
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn a_list_goes_beside_columns_and_above_rows() {
        let low = place_on(&AREA, Edge::Bottom, 1000, (40, 300));
        assert_eq!((popup_edge(Edge::Bottom, TrayShape::Columns, &low, &AREA), popup_edge(Edge::Bottom, TrayShape::Rows, &low, &AREA)), (Edge::Right, Edge::Bottom));
        assert_eq!(popup_edge(Edge::Left, TrayShape::Rows, &place_on(&AREA, Edge::Left, 0, (200, 40)), &AREA), Edge::Top);
    }

    #[test]
    fn a_narrow_clock_has_the_hours_above_the_minutes() {
        let dates = [vec!["Wed, 30 Dec".to_string()], vec!["Wed".to_string(), "30 Dec".to_string()], vec!["Wed".to_string(), "30".to_string()]];
        let lines = |room: usize| {
            let (time, date) = column_clock("9:05 PM", &dates, |text, _| text.chars().count() <= room);
            (time.join("/"), date.join("/"))
        };
        assert_eq!((lines(3), lines(7), lines(20)), (("9/05/PM".into(), "Wed/30".into()), ("9:05 PM".into(), "Wed/30 Dec".into()), ("9:05 PM".into(), "Wed, 30 Dec".into())));
        assert_eq!(column_clock("15:04", &[], |_, _| false), (vec!["15".to_string(), "04".to_string()], vec![]));
    }

    #[test]
    fn the_shape_the_wait_and_the_order_come_from_the_config() {
        let empty = settings(&[]);
        assert_eq!((empty.shape, empty.lines, empty.hide_again, empty.joins_clock), (TrayShape::Rows, 1, 10, false));
        let some = settings(&[("TrayShape", "Columns"), ("TrayLines", "9"), ("HideAgainAfter", "0"), ("IconOrder", "b.exe#1|A.exe#2")]);
        assert_eq!((some.shape, some.lines, some.hide_again, some.order.text().as_str()), (TrayShape::Columns, 4, 0, "b.exe#1|a.exe#2"));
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
