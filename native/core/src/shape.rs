//! The new shape of a window that the user drags: move, resize, quick position, and the neighbors that share an edge.
//! It follows `lib/WindowShape.ahk`. The workspace overview uses it. A rectangle is the visible window on one desktop. No OS call belongs here.

use crate::snap::{find_axis, find_edge, near_edges, Axis, Edges, Side, Snap, VisibleEdges};

/// The parts of the area that a quick position gives, from the edge to the middle.
const QUICK_SIZES: [f64; 8] = [1.0 / 4.0, 1.0 / 3.0, 0.382, 1.0 / 2.0, 0.618, 2.0 / 3.0, 3.0 / 4.0, 1.0];
/// Edges this near to each other are one line.
const LINE_TOLERANCE: f64 = 5.0;
/// An edge this near to another edge touches it.
const DOCK_DISTANCE: f64 = 3.0;

/// The feel of a drag, in pixels.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Magnet {
    /// How near an edge of the screen must be to take the window.
    pub screen: f64,
    /// How near an edge of another window must be.
    pub windows: f64,
    /// How far the pointer goes before the second direction of a resize opens.
    pub resistance: f64,
}

/// The smallest size that a window accepts.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Minimum {
    pub width: f64,
    pub height: f64,
}

/// A new rectangle and the edges that took it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shaped {
    pub rect: Edges,
    pub snap_x: Option<Snap>,
    pub snap_y: Option<Snap>,
}

/// The window moves as a whole.
pub fn move_to(rect: &Edges, area: &Edges, edges: &VisibleEdges, magnet: Magnet) -> Shaped {
    let snap_x = find_axis(rect.left, rect.right, (area.left, area.right), magnet.screen, &near_edges(&edges.x, rect.span(Axis::X), magnet.windows), magnet.windows, false);
    let snap_y = find_axis(rect.top, rect.bottom, (area.top, area.bottom), magnet.screen, &near_edges(&edges.y, rect.span(Axis::Y), magnet.windows), magnet.windows, false);
    Shaped { rect: rect.shift(snap_x.map_or(0.0, |snap| snap.offset), snap_y.map_or(0.0, |snap| snap.offset)), snap_x, snap_y }
}

/// The two edges of a window that follow the pointer in a resize. One value is for one drag.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Grab {
    pub x: Side,
    pub y: Side,
    /// The pointer went far enough in this direction, so its edge moves.
    pub open_x: bool,
    pub open_y: bool,
    /// The edge touches the screen edge or a window at the start.
    pub docked_x: bool,
    pub docked_y: bool,
}

/// The two edges nearest to the pointer follow it.
pub fn grab(rect: &Edges, pointer: (f64, f64), area: &Edges, edges: &VisibleEdges) -> Grab {
    let x = if pointer.0 < (rect.left + rect.right) / 2.0 { Side::Left } else { Side::Right };
    let y = if pointer.1 < (rect.top + rect.bottom) / 2.0 { Side::Top } else { Side::Bottom };
    let is_docked = |side: Side| find_edge(rect.side(side), area.side(side), DOCK_DISTANCE, &near_edges(edges.of(side.axis()), rect.span(side.axis()), DOCK_DISTANCE), DOCK_DISTANCE).is_some();
    Grab { x, y, open_x: false, open_y: false, docked_x: is_docked(x), docked_y: is_docked(y) }
}

/// How far an edge can go.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Limit {
    pub from: f64,
    pub to: f64,
}

/// Only the direction that the pointer went further in is open. The other one opens after `resistance` pixels, twice as far when its edge touches the screen edge or a window. An open direction stays open, so an edge never jumps back.
fn unlock(grab: &mut Grab, delta: (f64, f64), resistance: f64) -> (f64, f64) {
    grab.open_x = grab.open_x || delta.0.abs() >= resistance * if grab.docked_x { 2.0 } else { 1.0 };
    grab.open_y = grab.open_y || delta.1.abs() >= resistance * if grab.docked_y { 2.0 } else { 1.0 };
    let main_is_x = delta.0.abs() >= delta.1.abs();
    let x = if !grab.open_x && (grab.open_y || !main_is_x) { 0.0 } else { delta.0 };
    let y = if !grab.open_y && (grab.open_x || main_is_x) { 0.0 } else { delta.1 };
    (x, y)
}

fn drag_edge(position: f64, screen_edge: f64, edges: &[f64], magnet: Magnet, limit: Limit) -> (f64, Option<Snap>) {
    let position = position.min(limit.to).max(limit.from);
    let snap = find_edge(position, screen_edge, magnet.screen, edges, magnet.windows).filter(|snap| snap.guide >= limit.from && snap.guide <= limit.to);
    (snap.map_or(position, |snap| snap.guide), snap)
}

/// The grabbed edges follow the pointer by `delta` from the start of the drag. `limits` are for the X edge and the Y edge, from `limits`.
pub fn resize(rect: &Edges, grab: &mut Grab, delta: (f64, f64), area: &Edges, edges: &VisibleEdges, magnet: Magnet, limits: (Limit, Limit)) -> Shaped {
    let delta = unlock(grab, delta, magnet.resistance);
    let mut result = Shaped { rect: *rect, snap_x: None, snap_y: None };
    if delta.0 != 0.0 {
        let (position, snap) = drag_edge(rect.side(grab.x) + delta.0, area.side(grab.x), &near_edges(&edges.x, rect.span(Axis::X), magnet.windows), magnet, limits.0);
        result.rect.set_side(grab.x, position);
        result.snap_x = snap;
    }
    if delta.1 != 0.0 {
        let (position, snap) = drag_edge(rect.side(grab.y) + delta.1, area.side(grab.y), &near_edges(&edges.y, rect.span(Axis::Y), magnet.windows), magnet, limits.1);
        result.rect.set_side(grab.y, position);
        result.snap_y = snap;
    }
    result
}

/// An edge of another window on the same line as the moving edge.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Link {
    /// The place of the window in the list that `links` got.
    pub item: usize,
    pub rect: Edges,
    pub edge: Side,
}

/// How far an edge can go: the window and its linked neighbors keep their minimum size and stay in the area. Each link comes with the minimum of its window.
pub fn limits(rect: &Edges, edge: Side, minimum: Minimum, area: &Edges, links: &[(Link, Minimum)]) -> Limit {
    let is_across = edge.axis() == Axis::X;
    let (area_from, area_to) = if is_across { (area.left, area.right) } else { (area.top, area.bottom) };
    let moving = rect.side(edge);
    let mut limit = Limit { from: area_from.min(moving), to: area_to.max(moving) };
    let own = (rect, edge, minimum);
    for (other, side, least) in std::iter::once(own).chain(links.iter().map(|(link, least)| (&link.rect, link.edge, *least))) {
        let size = if is_across { least.width } else { least.height };
        // The offset keeps the small difference between edges that are nearly on one line.
        let offset = moving - other.side(side);
        if side.is_leading() {
            limit.to = limit.to.min(moving.max(other.side(if is_across { Side::Right } else { Side::Bottom }) - size + offset));
        } else {
            limit.from = limit.from.max(moving.min(other.side(if is_across { Side::Left } else { Side::Top }) + size + offset));
        }
    }
    limit
}

/// The edges of other windows on the same line as the moving edge. They touch each other along the line, so in a grid the whole line moves. A window behind the moving one is not a neighbor.
pub fn links(rect: &Edges, edge: Side, items: &[Edges]) -> Vec<Link> {
    let axis = edge.axis();
    let (mut line_start, mut line_end) = rect.span(axis);
    let sides = if axis == Axis::X { [Side::Left, Side::Right] } else { [Side::Top, Side::Bottom] };
    let mut found: Vec<Link> = Vec::new();
    loop {
        let before = found.len();
        for (item, other) in items.iter().enumerate() {
            let span = other.span(axis);
            if found.iter().any(|link| link.item == item) || span.0 > line_end + LINE_TOLERANCE || span.1 < line_start - LINE_TOLERANCE {
                continue;
            }
            if rect.right.min(other.right) - rect.left.max(other.left) > LINE_TOLERANCE && rect.bottom.min(other.bottom) - rect.top.max(other.top) > LINE_TOLERANCE {
                continue;
            }
            if let Some(side) = sides.into_iter().find(|side| (other.side(*side) - rect.side(edge)).abs() <= LINE_TOLERANCE) {
                found.push(Link { item, rect: *other, edge: side });
                line_start = line_start.min(span.0);
                line_end = line_end.max(span.1);
            }
        }
        if found.len() == before {
            return found;
        }
    }
}

/// The other windows give their place to `rect`. Each one keeps the largest part that `rect` leaves free. When nothing is left, one window goes to `home`, the old place of the dragged window.
/// Returns the windows that change, by their place in `items`, with the new rectangle. A window that has no place stays where it is, behind.
pub fn make_room(rect: &Edges, items: &[(Edges, Minimum)], home: Option<Edges>) -> Vec<(usize, Edges)> {
    let mut home = home.filter(|home| !home.overlaps(rect));
    let mut moved = Vec::new();
    for (item, (old, minimum)) in items.iter().enumerate() {
        if !old.overlaps(rect) {
            continue;
        }
        let mut best: Option<(Edges, f64)> = None;
        for (side, position) in [(Side::Right, rect.left), (Side::Left, rect.right), (Side::Bottom, rect.top), (Side::Top, rect.bottom)] {
            let mut free = *old;
            free.set_side(side, position);
            let area = free.width() * free.height();
            if free.width() >= minimum.width && free.height() >= minimum.height && area > best.map_or(0.0, |best| best.1) {
                best = Some((free, area));
            }
        }
        if let Some(place) = best.map(|best| best.0).or_else(|| home.take()) {
            moved.push((item, place));
        }
    }
    moved
}

/// A part of the area: each number is a share from 0 to 1.
pub fn part(area: &Edges, left: f64, top: f64, right: f64, bottom: f64) -> Edges {
    let (width, height) = (area.width(), area.height());
    Edges { left: area.left + (left * width).round(), top: area.top + (top * height).round(), right: area.left + (right * width).round(), bottom: area.top + (bottom * height).round() }
}

/// Equal columns, at most as many as fit the shape of the screen. The last columns have one window more when the count does not divide.
pub fn tile(count: usize, area: &Edges) -> Vec<Edges> {
    if count == 0 || area.height() <= 0.0 {
        return Vec::new();
    }
    let columns = count.min(((count as f64 * area.width() / area.height() / 1.6).sqrt().round() as usize).max(1));
    let mut rects = Vec::new();
    for column in 0..columns {
        let rows = count / columns + usize::from(column + 1 > columns - count % columns);
        for row in 0..rows {
            rects.push(part(area, column as f64 / columns as f64, row as f64 / rows as f64, (column + 1) as f64 / columns as f64, (row + 1) as f64 / rows as f64));
        }
    }
    rects
}

/// The pointer alone gives the place and the size. The area is a 16x16 grid: the nearer the pointer is to the middle, the larger the window. Near the exact middle there are three centered sizes.
pub fn quick_position(pointer: (f64, f64), area: &Edges) -> Edges {
    let (width, height) = (area.width(), area.height());
    let (local_x, local_y) = ((pointer.0 - area.left).min(width - 1.0).max(0.0), (pointer.1 - area.top).min(height - 1.0).max(0.0));
    let from_middle = 16.0 * ((local_x - width / 2.0).abs() / width).max((local_y - height / 2.0).abs() / height);
    if from_middle < 1.0 {
        let margin = if from_middle < 0.33 {
            0.33
        } else if from_middle < 0.66 {
            0.25
        } else {
            0.382 * 0.382
        };
        return Edges { left: area.left + (margin * width).round(), top: area.top + (margin * height).round(), right: area.right - (margin * width).round(), bottom: area.bottom - (margin * height).round() };
    }
    let (cell_x, cell_y) = ((16.0 * local_x / width).floor() as usize, (16.0 * local_y / height).floor() as usize);
    let size_of = |cell: usize| QUICK_SIZES[if cell < 8 { cell } else { 15 - cell }];
    let (quick_width, quick_height) = ((width * size_of(cell_x)).round(), (height * size_of(cell_y)).round());
    let left = if cell_x < 8 { area.left } else { area.right - quick_width };
    let top = if cell_y < 8 { area.top } else { area.bottom - quick_height };
    Edges { left, top, right: left + quick_width, bottom: top + quick_height }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::snap::visible_edges;

    const AREA: Edges = Edges { left: 0.0, top: 0.0, right: 1920.0, bottom: 1040.0 };
    const MAGNET: Magnet = Magnet { screen: 20.0, windows: 10.0, resistance: 30.0 };
    const SMALL: Minimum = Minimum { width: 100.0, height: 50.0 };

    fn edges(left: f64, top: f64, right: f64, bottom: f64) -> Edges {
        Edges { left, top, right, bottom }
    }

    #[test]
    fn a_moving_window_goes_to_the_screen_edge_and_to_a_neighbor() {
        let neighbors = visible_edges(&[edges(1000.0, 0.0, 1920.0, 1040.0)], Some(&AREA));
        let moved = move_to(&edges(12.0, 300.0, 994.0, 800.0), &AREA, &neighbors, MAGNET);
        // The right edge is 6 pixels from the neighbor, the left edge 12 from the screen: the neighbor is nearer.
        assert_eq!(moved.rect, edges(18.0, 300.0, 1000.0, 800.0));
        assert_eq!((moved.snap_x.map(|snap| snap.guide), moved.snap_y), (Some(1000.0), None));
        let moved = move_to(&edges(400.0, 15.0, 800.0, 500.0), &AREA, &VisibleEdges::default(), MAGNET);
        assert_eq!((moved.rect.top, moved.snap_y.map(|snap| snap.screen)), (0.0, Some(true)));
    }

    #[test]
    fn a_resize_opens_one_direction_first() {
        let rect = edges(400.0, 200.0, 1000.0, 700.0);
        let none = VisibleEdges::default();
        let mut hold = grab(&rect, (950.0, 650.0), &AREA, &none);
        assert_eq!((hold.x, hold.y, hold.docked_x, hold.docked_y), (Side::Right, Side::Bottom, false, false));
        let free = (limits(&rect, hold.x, SMALL, &AREA, &[]), limits(&rect, hold.y, SMALL, &AREA, &[]));
        assert_eq!((free.0, free.1), (Limit { from: 500.0, to: 1920.0 }, Limit { from: 250.0, to: 1040.0 }));
        // 40 across and 10 down with a resistance of 30 pixels: only the right edge moves.
        let shaped = resize(&rect, &mut hold, (40.0, 10.0), &AREA, &none, MAGNET, free);
        assert_eq!(shaped.rect, edges(400.0, 200.0, 1040.0, 700.0));
        // Then 35 down: the bottom edge opens and stays open when the pointer comes back.
        let shaped = resize(&rect, &mut hold, (40.0, 35.0), &AREA, &none, MAGNET, free);
        assert_eq!(shaped.rect, edges(400.0, 200.0, 1040.0, 735.0));
        let shaped = resize(&rect, &mut hold, (40.0, 5.0), &AREA, &none, MAGNET, free);
        assert_eq!(shaped.rect.bottom, 705.0);
        // The edge stops at its limit and takes the screen edge.
        let shaped = resize(&rect, &mut hold, (-900.0, 325.0), &AREA, &none, MAGNET, free);
        assert_eq!((shaped.rect.right, shaped.rect.bottom, shaped.snap_y.map(|snap| snap.screen)), (500.0, 1040.0, Some(true)));
        // An edge at the screen edge is docked: as the second direction it needs twice the way.
        let docked = edges(0.0, 0.0, 960.0, 1040.0);
        let mut hold = grab(&docked, (900.0, 1000.0), &AREA, &none);
        assert!(hold.docked_y && !hold.docked_x);
        let shaped = resize(&docked, &mut hold, (50.0, -40.0), &AREA, &none, MAGNET, (free.0, Limit { from: 50.0, to: 1040.0 }));
        assert_eq!(shaped.rect, edges(0.0, 0.0, 1010.0, 1040.0));
        let shaped = resize(&docked, &mut hold, (50.0, -60.0), &AREA, &none, MAGNET, (free.0, Limit { from: 50.0, to: 1040.0 }));
        assert_eq!(shaped.rect, edges(0.0, 0.0, 1010.0, 980.0));
    }

    #[test]
    fn neighbors_on_one_line_move_together_and_keep_their_minimum() {
        // A grid: the dragged window at the top left, one beside it, two below. The line is the right edge at 960.
        let rect = edges(0.0, 0.0, 960.0, 520.0);
        let others = [edges(960.0, 0.0, 1920.0, 520.0), edges(0.0, 520.0, 958.0, 1040.0), edges(962.0, 520.0, 1920.0, 1040.0), edges(200.0, 600.0, 400.0, 700.0)];
        let found = links(&rect, Side::Right, &others);
        let sides: Vec<(usize, Side)> = found.iter().map(|link| (link.item, link.edge)).collect();
        // The window beside it, then along the line the two below. The small window far from the line is not linked.
        assert_eq!(sides, [(0, Side::Left), (1, Side::Right), (2, Side::Left)]);
        let with_minimum: Vec<(Link, Minimum)> = found.iter().map(|link| (*link, Minimum { width: 300.0, height: 50.0 })).collect();
        let limit = limits(&rect, Side::Right, SMALL, &AREA, &with_minimum);
        // The windows at the right keep 300 pixels. The window below at the left keeps 300, with its 2 pixels of difference.
        assert_eq!(limit, Limit { from: 302.0, to: 1618.0 });
        // A window that overlaps the dragged one is behind it, not beside it.
        assert!(links(&rect, Side::Right, &[edges(500.0, 100.0, 960.0, 400.0)]).is_empty());
    }

    #[test]
    fn the_other_windows_make_room() {
        let rect = edges(0.0, 0.0, 960.0, 1040.0);
        let items = [(edges(400.0, 100.0, 1500.0, 900.0), SMALL), (edges(100.0, 100.0, 500.0, 500.0), SMALL), (edges(1200.0, 0.0, 1900.0, 500.0), SMALL), (edges(50.0, 50.0, 300.0, 300.0), SMALL)];
        let moved = make_room(&rect, &items, Some(edges(1000.0, 600.0, 1800.0, 1000.0)));
        // The first keeps its part at the right. The second has no part left and takes the old place of the dragged window. The third does not overlap. The fourth has no place and stays.
        assert_eq!(moved, [(0, edges(960.0, 100.0, 1500.0, 900.0)), (1, edges(1000.0, 600.0, 1800.0, 1000.0))]);
        // A home under the new place is no home.
        assert_eq!(make_room(&rect, &items[1..2], Some(edges(100.0, 100.0, 500.0, 500.0))), []);
    }

    #[test]
    fn tiles_fill_the_area_in_columns() {
        assert_eq!(tile(1, &AREA), [AREA]);
        assert_eq!(tile(2, &AREA), [edges(0.0, 0.0, 960.0, 1040.0), edges(960.0, 0.0, 1920.0, 1040.0)]);
        // Five windows on a wide screen: two columns, the last one has three.
        let five = tile(5, &AREA);
        assert_eq!((five.len(), five[0], five[1], five[2].left, five[4]), (5, edges(0.0, 0.0, 960.0, 520.0), edges(0.0, 520.0, 960.0, 1040.0), 960.0, edges(960.0, 693.0, 1920.0, 1040.0)));
        // A tall screen gets one column.
        assert_eq!(tile(3, &edges(0.0, 0.0, 1080.0, 1920.0)).iter().filter(|rect| rect.left == 0.0 && rect.right == 1080.0).count(), 3);
        assert!(tile(0, &AREA).is_empty());
        assert_eq!(part(&AREA, 0.5, 0.0, 1.0, 0.5), edges(960.0, 0.0, 1920.0, 520.0));
    }

    #[test]
    fn the_pointer_gives_a_quick_position() {
        // The corner: a quarter of the area. Nearer to the middle: larger.
        assert_eq!(quick_position((10.0, 10.0), &AREA), edges(0.0, 0.0, 480.0, 260.0));
        assert_eq!(quick_position((1900.0, 10.0), &AREA), edges(1440.0, 0.0, 1920.0, 260.0));
        assert_eq!(quick_position((500.0, 1030.0), &AREA), edges(0.0, 780.0, 1187.0, 1040.0));
        // The left edge at half height: the whole height.
        assert_eq!(quick_position((10.0, 500.0), &AREA), edges(0.0, 0.0, 480.0, 1040.0));
        // The exact middle: a centered window.
        assert_eq!(quick_position((960.0, 520.0), &AREA), edges(634.0, 343.0, 1286.0, 697.0));
        // A pointer outside counts as the nearest place inside.
        assert_eq!(quick_position((-50.0, -50.0), &AREA), edges(0.0, 0.0, 480.0, 260.0));
    }
}
