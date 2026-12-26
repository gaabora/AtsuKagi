//! The magnet of a moving window: which edge of the screen or of another window is near enough to take it.
//! It follows `lib/WindowEdgeSnap.ahk`. All numbers are pixels of one desktop. No OS call belongs here.

use crate::Rect;

/// A part of an edge shorter than this is not an edge for the magnet.
const SHORT_PART: f64 = 24.0;

/// The visible rectangle of a window by its four edges. A drag on the small map gives parts of pixels, so the numbers are not whole.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Edges {
    pub left: f64,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
}

/// One edge of a rectangle.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Left,
    Top,
    Right,
    Bottom,
}

/// X: across, the left and right edges. Y: down, the top and bottom edges.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Axis {
    X,
    Y,
}

impl Side {
    pub fn axis(self) -> Axis {
        if matches!(self, Side::Left | Side::Right) {
            Axis::X
        } else {
            Axis::Y
        }
    }

    /// True for the left and the top edge.
    pub fn is_leading(self) -> bool {
        matches!(self, Side::Left | Side::Top)
    }
}

impl Edges {
    pub fn of(rect: Rect) -> Edges {
        Edges { left: f64::from(rect.left), top: f64::from(rect.top), right: f64::from(rect.left + rect.width), bottom: f64::from(rect.top + rect.height) }
    }

    /// The nearest whole pixels.
    pub fn rect(&self) -> Rect {
        Rect { left: self.left.round() as i32, top: self.top.round() as i32, width: (self.right - self.left).round() as i32, height: (self.bottom - self.top).round() as i32 }
    }

    pub fn width(&self) -> f64 {
        self.right - self.left
    }

    pub fn height(&self) -> f64 {
        self.bottom - self.top
    }

    pub fn side(&self, side: Side) -> f64 {
        match side {
            Side::Left => self.left,
            Side::Top => self.top,
            Side::Right => self.right,
            Side::Bottom => self.bottom,
        }
    }

    pub fn set_side(&mut self, side: Side, position: f64) {
        match side {
            Side::Left => self.left = position,
            Side::Top => self.top = position,
            Side::Right => self.right = position,
            Side::Bottom => self.bottom = position,
        }
    }

    pub fn shift(&self, delta_x: f64, delta_y: f64) -> Edges {
        Edges { left: self.left + delta_x, top: self.top + delta_y, right: self.right + delta_x, bottom: self.bottom + delta_y }
    }

    /// The two edges across the axis: the top and the bottom for X, the left and the right for Y.
    pub fn span(&self, axis: Axis) -> (f64, f64) {
        match axis {
            Axis::X => (self.top, self.bottom),
            Axis::Y => (self.left, self.right),
        }
    }

    /// True when the two rectangles share some area.
    pub fn overlaps(&self, other: &Edges) -> bool {
        self.right.min(other.right) > self.left.max(other.left) && self.bottom.min(other.bottom) > self.top.max(other.top)
    }
}

/// The edge that takes the window.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Snap {
    /// How far the window moves to it.
    pub offset: f64,
    /// Where the edge is.
    pub guide: f64,
    /// True for an edge of the screen, false for an edge of a window.
    pub screen: bool,
}

/// A visible part of an edge of a window: its place on the axis and its two ends across the axis.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct EdgePart {
    pub position: f64,
    pub start: f64,
    pub end: f64,
}

/// The visible edges of the windows of one desktop.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct VisibleEdges {
    /// The left and right edges.
    pub x: Vec<EdgePart>,
    /// The top and bottom edges.
    pub y: Vec<EdgePart>,
}

impl VisibleEdges {
    pub fn of(&self, axis: Axis) -> &[EdgePart] {
        match axis {
            Axis::X => &self.x,
            Axis::Y => &self.y,
        }
    }
}

/// The nearer edge wins. With the same distance an edge of the screen wins, then the edge with the smaller position.
fn prefer(best: Option<Snap>, offset: f64, guide: f64, screen: bool, distance: f64, limits: (f64, f64)) -> Option<Snap> {
    if offset.abs() > distance || offset < limits.0 || offset > limits.1 {
        return best;
    }
    let is_better = best.is_none_or(|best| offset.abs() < best.offset.abs() || (offset.abs() == best.offset.abs() && (screen && !best.screen || (screen == best.screen && guide < best.guide))));
    if is_better {
        Some(Snap { offset, guide, screen })
    } else {
        best
    }
}

/// The edge that takes a window that moves along one axis. `leading` and `trailing` are its two edges there. A distance of 0 turns that magnet off.
/// With `keep_in_area` an edge is refused when it puts the window out of the area.
pub fn find_axis(leading: f64, trailing: f64, area: (f64, f64), screen_distance: f64, neighbor_edges: &[f64], neighbor_distance: f64, keep_in_area: bool) -> Option<Snap> {
    if trailing <= leading || area.1 <= area.0 {
        return None;
    }
    let limits = if keep_in_area { (area.0 - leading, area.1 - trailing) } else { (f64::NEG_INFINITY, f64::INFINITY) };
    let mut best = None;
    if screen_distance > 0.0 {
        best = prefer(best, area.0 - leading, area.0, true, screen_distance, limits);
        best = prefer(best, area.1 - trailing, area.1, true, screen_distance, limits);
    }
    if neighbor_distance > 0.0 {
        for edge in neighbor_edges {
            best = prefer(best, edge - leading, *edge, false, neighbor_distance, limits);
            best = prefer(best, edge - trailing, *edge, false, neighbor_distance, limits);
        }
    }
    best
}

/// The same choice for one edge, for a resize.
pub fn find_edge(position: f64, screen_edge: f64, screen_distance: f64, neighbor_edges: &[f64], neighbor_distance: f64) -> Option<Snap> {
    let limits = (f64::NEG_INFINITY, f64::INFINITY);
    let mut best = None;
    if screen_distance > 0.0 {
        best = prefer(best, screen_edge - position, screen_edge, true, screen_distance, limits);
    }
    if neighbor_distance > 0.0 {
        for edge in neighbor_edges {
            best = prefer(best, edge - position, *edge, false, neighbor_distance, limits);
        }
    }
    best
}

/// The positions of the edges next to the moving window. An edge far above, below or beside it does not attract it.
pub fn near_edges(edges: &[EdgePart], span: (f64, f64), distance: f64) -> Vec<f64> {
    edges.iter().filter(|edge| edge.start <= span.1 + distance && edge.end >= span.0 - distance).map(|edge| edge.position).collect()
}

/// The area of the guide line. The line is as long as the moving window together with the edge that attracts it, not as the screen.
pub fn guide_area(axis: Axis, snap: &Snap, visible: &Edges, edges: &[EdgePart], distance: f64, work_area: &Edges) -> Edges {
    let span = visible.span(axis);
    let (mut line_start, mut line_end) = span;
    if !snap.screen {
        for edge in edges.iter().filter(|edge| edge.position == snap.guide && edge.start <= span.1 + distance && edge.end >= span.0 - distance) {
            line_start = line_start.min(edge.start);
            line_end = line_end.max(edge.end);
        }
    }
    match axis {
        Axis::X => Edges { left: work_area.left, right: work_area.right, top: work_area.top.max(line_start), bottom: work_area.bottom.min(line_end) },
        Axis::Y => Edges { left: work_area.left.max(line_start), right: work_area.right.min(line_end), top: work_area.top, bottom: work_area.bottom },
    }
}

/// The parts of an edge that no window above covers. The frames are in z-order, the top window first.
fn visible_parts(frames: &[Edges], index: usize, axis: Axis, position: f64) -> Vec<(f64, f64)> {
    let mut parts = vec![frames[index].span(axis)];
    for above in &frames[..index] {
        let is_beside = match axis {
            Axis::X => above.left >= position || above.right <= position,
            Axis::Y => above.top >= position || above.bottom <= position,
        };
        if is_beside {
            continue;
        }
        let cover = above.span(axis);
        let mut remaining = Vec::new();
        for part in parts {
            if part.1 <= cover.0 || part.0 >= cover.1 {
                remaining.push(part);
                continue;
            }
            if cover.0 - part.0 >= SHORT_PART {
                remaining.push((part.0, cover.0));
            }
            if part.1 - cover.1 >= SHORT_PART {
                remaining.push((cover.1, part.1));
            }
        }
        parts = remaining;
        if parts.is_empty() {
            break;
        }
    }
    parts
}

/// The visible edges of the frames. The frames are in z-order, the top window first. With an area: only the edges in it.
pub fn visible_edges(frames: &[Edges], area: Option<&Edges>) -> VisibleEdges {
    let mut found = VisibleEdges::default();
    for (index, frame) in frames.iter().enumerate() {
        if area.is_some_and(|area| frame.left >= area.right || frame.right <= area.left || frame.top >= area.bottom || frame.bottom <= area.top) {
            continue;
        }
        for edge in [frame.left, frame.right] {
            if area.is_none_or(|area| edge >= area.left && edge <= area.right) {
                found.x.extend(visible_parts(frames, index, Axis::X, edge).into_iter().map(|(start, end)| EdgePart { position: edge, start, end }));
            }
        }
        for edge in [frame.top, frame.bottom] {
            if area.is_none_or(|area| edge >= area.top && edge <= area.bottom) {
                found.y.extend(visible_parts(frames, index, Axis::Y, edge).into_iter().map(|(start, end)| EdgePart { position: edge, start, end }));
            }
        }
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    fn edges(left: f64, top: f64, right: f64, bottom: f64) -> Edges {
        Edges { left, top, right, bottom }
    }

    #[test]
    fn the_nearest_edge_takes_the_window_and_the_screen_wins_a_tie() {
        // The window is 8 pixels from the left of the screen and 5 from a neighbor edge at 205.
        let snap = find_axis(8.0, 200.0, (0.0, 1000.0), 20.0, &[205.0], 20.0, false).unwrap();
        assert_eq!((snap.offset, snap.guide, snap.screen), (5.0, 205.0, false));
        // The same distance to the screen and to a window: the screen.
        let snap = find_axis(10.0, 200.0, (0.0, 1000.0), 20.0, &[20.0], 20.0, false).unwrap();
        assert_eq!((snap.offset, snap.screen), (-10.0, true));
        assert_eq!(find_axis(100.0, 200.0, (0.0, 1000.0), 20.0, &[400.0], 20.0, false), None);
        assert_eq!(find_axis(100.0, 200.0, (0.0, 1000.0), 0.0, &[195.0], 0.0, false), None);
        // The edge at -3 would pull the window out of the area.
        assert_eq!(find_axis(5.0, 100.0, (0.0, 1000.0), 0.0, &[-3.0], 20.0, true), None);
        assert_eq!(find_axis(5.0, 100.0, (0.0, 1000.0), 0.0, &[-3.0], 20.0, false).map(|snap| snap.offset), Some(-8.0));
        assert_eq!(find_edge(497.0, 1000.0, 20.0, &[500.0, 480.0], 20.0).map(|snap| snap.guide), Some(500.0));
    }

    #[test]
    fn only_edges_beside_the_window_attract_it() {
        let list = [EdgePart { position: 300.0, start: 0.0, end: 100.0 }, EdgePart { position: 400.0, start: 500.0, end: 900.0 }];
        assert_eq!(near_edges(&list, (90.0, 200.0), 10.0), [300.0]);
        assert_eq!(near_edges(&list, (120.0, 480.0), 10.0), Vec::<f64>::new());
        assert_eq!(near_edges(&list, (120.0, 495.0), 10.0), [400.0]);
    }

    #[test]
    fn a_window_above_hides_a_part_of_an_edge() {
        // The top window covers the middle of the left edge of the bottom window.
        let frames = [edges(50.0, 100.0, 300.0, 200.0), edges(100.0, 0.0, 500.0, 400.0)];
        let found = visible_edges(&frames, None);
        let left_of_bottom: Vec<(f64, f64)> = found.x.iter().filter(|edge| edge.position == 100.0).map(|edge| (edge.start, edge.end)).collect();
        assert_eq!(left_of_bottom, [(0.0, 100.0), (200.0, 400.0)]);
        // The top window has all its edges. The right edge of the bottom window is free.
        assert_eq!(found.x.iter().filter(|edge| edge.position == 50.0 || edge.position == 300.0 || edge.position == 500.0).count(), 3);
        // A part of 20 pixels is too short.
        let frames = [edges(50.0, 20.0, 300.0, 400.0), edges(100.0, 0.0, 500.0, 400.0)];
        assert!(visible_edges(&frames, None).x.iter().all(|edge| edge.position != 100.0));
        // With an area, a window outside it has no edges.
        let found = visible_edges(&[edges(2000.0, 0.0, 2500.0, 400.0)], Some(&edges(0.0, 0.0, 1920.0, 1080.0)));
        assert!(found.x.is_empty() && found.y.is_empty());
    }

    #[test]
    fn the_guide_is_as_long_as_the_window_and_its_neighbor() {
        let work_area = edges(0.0, 0.0, 1920.0, 1040.0);
        let visible = edges(500.0, 300.0, 900.0, 600.0);
        let list = [EdgePart { position: 500.0, start: 100.0, end: 320.0 }, EdgePart { position: 500.0, start: 800.0, end: 900.0 }];
        let snap = Snap { offset: 0.0, guide: 500.0, screen: false };
        assert_eq!(guide_area(Axis::X, &snap, &visible, &list, 10.0, &work_area), edges(0.0, 100.0, 1920.0, 600.0));
        let snap = Snap { offset: 0.0, guide: 0.0, screen: true };
        assert_eq!(guide_area(Axis::Y, &snap, &visible, &list, 10.0, &work_area), edges(500.0, 0.0, 900.0, 1040.0));
    }

    #[test]
    fn edges_and_rectangles_change_into_each_other() {
        let rect = Rect { left: -10, top: 20, width: 300, height: 200 };
        let both = Edges::of(rect);
        assert_eq!((both.right, both.bottom, both.width(), both.side(Side::Top)), (290.0, 220.0, 300.0, 20.0));
        assert_eq!(both.shift(0.4, 0.4).rect(), rect);
        assert!(both.overlaps(&edges(280.0, 210.0, 400.0, 400.0)) && !both.overlaps(&edges(290.0, 0.0, 400.0, 400.0)));
        assert_eq!((Side::Left.axis(), Side::Bottom.axis(), Side::Top.is_leading(), Side::Right.is_leading()), (Axis::X, Axis::Y, true, false));
    }
}
