//! A drag on the map of the workspaces: the left button moves a window, also to another workspace, and the right button resizes it.
//! It follows the drag part of `plugins/Workspaces/WorkspaceOverview.ahk`. This module only tells what changes: the backend reads the pointer and the keys, moves the pictures and gives the real windows their size.

use crate::json::{object, Json};
use crate::overview::{page_rect, Item, Map, FRAME};
use crate::shape::{grab, limits, links, make_room, move_to, quick_position, resize, Grab, Limit, Link, Magnet, Minimum, Shaped};
use crate::snap::{guide_area, visible_edges, Axis, Edges, Snap, VisibleEdges};
use crate::{Rect, WindowId};
use std::collections::HashMap;

/// The pointer must go this far before a press is a drag, in pixels of the map.
pub const DRAG_START: i32 = 6;
/// While the user drags an edge, the real window gets its new size this often.
pub const RESIZE_MS: u64 = 40;

/// What the drag asks the desktop.
pub trait Desk {
    /// The part of the monitor without the taskbar, at a point of the desktop.
    fn work_area_at(&self, x: i32, y: i32) -> Edges;
    /// The smallest visible frame that the program of the window allows.
    fn minimum_of(&self, id: WindowId) -> Minimum;
}

/// The pointer on the map and the keys that change the mode of a drag.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Hand {
    pub pointer: (i32, i32),
    /// The key of the quick position is down.
    pub quick: bool,
    /// The key that moves the neighbors too is down.
    pub sticky: bool,
}

/// The other windows of a workspace, the top one first.
struct Nearby {
    edges: VisibleEdges,
    /// The window, its frame, and true when it is maximized.
    windows: Vec<(WindowId, Edges, bool)>,
}

/// What changes with one move of the pointer.
#[derive(Clone, Debug, PartialEq)]
pub struct Step {
    /// The first move of the drag: the picture of the window goes above the page.
    pub is_first: bool,
    /// The pictures that move: the window, its rectangle on the map, and the workspace on the map that cuts it. The dragged window is not cut.
    pub pictures: Vec<(WindowId, Rect, Option<Rect>)>,
    /// The real windows that get a new size now, with the new visible frame.
    pub sizes: Vec<(WindowId, Edges)>,
    /// Where the dragged window is on the map. A minimized window has no picture, so this is the pointer.
    pub sprite: Rect,
    /// The `drag` message for the page.
    pub message: Json,
}

/// What the end of a drag does to one real window.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Landing {
    pub window: WindowId,
    pub workspace: u8,
    /// The new visible frame. None: the window keeps its frame.
    pub rect: Option<Edges>,
    /// The map shows the window above the others, so the desktop must too.
    pub raise: bool,
}

/// One press of a button on the map, until the button goes up.
pub struct MapDrag {
    start: (i32, i32),
    /// The window under the pointer at the press.
    pub window: Option<WindowId>,
    /// The workspace under the pointer at the press.
    pub workspace: Option<u8>,
    pub is_resize: bool,
    /// The press was on the icon of the window in the row of its workspace, away from its picture. A move then starts with the middle of the window at the pointer.
    pub centered: bool,
    /// The pointer went far enough, so this is a drag and not a click.
    pub moved: bool,
    quick: bool,
    grab: Option<Grab>,
    nearby: HashMap<u8, Nearby>,
    /// The new frames on the desktop: of the dragged window and of the neighbors that change with it.
    shapes: Vec<(WindowId, Edges)>,
    guides: Vec<Rect>,
    resized_at: Option<u64>,
    /// The frame of the window on the plane at the start.
    source: Edges,
    /// The workspace that the frame of the dragged window belongs to now.
    place: u8,
    pointer: (i32, i32),
}

fn item_of(items: &[Item], id: WindowId) -> Option<&Item> {
    items.iter().find(|item| item.window.id == id)
}

fn shape_of(shapes: &[(WindowId, Edges)], id: WindowId) -> Option<Edges> {
    shapes.iter().find(|shape| shape.0 == id).map(|shape| shape.1)
}

impl MapDrag {
    pub fn new(pointer: (i32, i32), window: Option<WindowId>, workspace: Option<u8>, is_resize: bool) -> MapDrag {
        let nowhere = Edges { left: 0.0, top: 0.0, right: 0.0, bottom: 0.0 };
        MapDrag { start: pointer, window, workspace, is_resize, centered: false, moved: false, quick: false, grab: None, nearby: HashMap::new(), shapes: Vec::new(), guides: Vec::new(), resized_at: None, source: nowhere, place: workspace.unwrap_or(1), pointer }
    }

    /// The pointer moved, or a key of the drag changed. `items` are the windows of the map from the bottom to the top. `magnet` is in pixels of the desktop. None: nothing changes.
    pub fn on_move(&mut self, map: &Map, items: &[Item], hand: Hand, magnet: Magnet, now_ms: u64, desk: &dyn Desk) -> Option<Step> {
        let item = item_of(items, self.window?)?;
        let pointer = hand.pointer;
        if !self.moved && (pointer.0 - self.start.0).abs().max((pointer.1 - self.start.1).abs()) < DRAG_START {
            return None;
        }
        let is_first = !self.moved;
        if is_first {
            self.moved = true;
            self.source = map.to_plane(item.window.workspace, &Edges::of(item.window.frame));
            self.place = item.window.workspace;
            if self.centered && !self.is_resize {
                let (frame, at) = (Edges::of(item.window.frame), map.to_desktop(item.window.workspace, self.start.0, self.start.1));
                self.source = map.to_plane(item.window.workspace, &frame.shift(at.0 - (frame.left + frame.right) / 2.0, at.1 - (frame.top + frame.bottom) / 2.0));
            }
        }
        self.pointer = pointer;
        let (mut pictures, mut sizes, mut size, mut rects) = (Vec::new(), Vec::new(), String::new(), Vec::new());
        if !item.window.minimized {
            self.drag_to(map, items, item, hand, magnet, desk);
            for (id, rect) in &self.shapes {
                let is_dragged = *id == item.window.id;
                let Some(workspace) = (if is_dragged { Some(self.place) } else { item_of(items, *id).map(|other| other.window.workspace) }) else { continue };
                let on_map = map.on_map(workspace, rect);
                // The names move with the pictures.
                rects.push((id.to_string(), page_rect(on_map)));
                pictures.push((*id, on_map, (!is_dragged).then(|| map.to_screen(map.map_camera(), map.cell_rect(workspace)))));
                if is_dragged {
                    size = format!("{} × {}", rect.width().round(), rect.height().round());
                }
            }
            if self.resized_at.is_none_or(|at| now_ms.saturating_sub(at) >= RESIZE_MS) {
                self.resized_at = Some(now_ms);
                // A maximized neighbor changes only at the end, because Esc could not maximize it again.
                sizes = self.shapes.iter().filter(|shape| shape.0 == item.window.id || item_of(items, shape.0).is_some_and(|other| !other.window.maximized)).copied().collect();
            }
        }
        let drag = object([
            ("id", item.window.id.into()),
            ("resize", self.is_resize.into()),
            ("left", pointer.0.into()),
            ("top", pointer.1.into()),
            ("size", size.as_str().into()),
            ("guides", self.guides.iter().map(|guide| page_rect(*guide)).collect::<Vec<Json>>().into()),
            ("rects", Json::Object(rects)),
        ]);
        Some(Step { is_first, pictures, sizes, sprite: self.sprite(map, item), message: object([("type", "drag".into()), ("drag", drag)]) })
    }

    /// Where the dragged window is on the map now.
    pub fn sprite(&self, map: &Map, item: &Item) -> Rect {
        if item.window.minimized {
            return Rect { left: self.pointer.0, top: self.pointer.1, width: 0, height: 0 };
        }
        match shape_of(&self.shapes, item.window.id) {
            Some(rect) => map.on_map(self.place, &rect),
            None => map.on_map(item.window.workspace, &Edges::of(item.window.frame)),
        }
    }

    fn nearby(&mut self, items: &[Item], dragged: WindowId, workspace: u8, area: &Edges) -> &Nearby {
        self.nearby.entry(workspace).or_insert_with(|| {
            let windows: Vec<(WindowId, Edges, bool)> = items.iter().rev().filter(|other| other.window.id != dragged && other.window.workspace == workspace && !other.window.minimized).map(|other| (other.window.id, Edges::of(other.window.frame), other.window.maximized)).collect();
            let frames: Vec<Edges> = windows.iter().map(|window| window.1).collect();
            Nearby { edges: visible_edges(&frames, Some(area)), windows }
        })
    }

    /// The new rectangles of the dragged window and of the neighbors that change with it, on the desktop of one workspace.
    fn drag_to(&mut self, map: &Map, items: &[Item], item: &Item, hand: Hand, magnet: Magnet, desk: &dyn Desk) {
        let (id, home) = (item.window.id, item.window.workspace);
        let workspace = if self.is_resize { Some(home) } else { map.workspace_at(hand.pointer.0, hand.pointer.1) };
        let base = workspace.unwrap_or(home);
        let pointer = map.to_desktop(base, hand.pointer.0, hand.pointer.1);
        let area = desk.work_area_at(pointer.0.round() as i32, pointer.1.round() as i32);
        self.nearby(items, id, base, &area);
        let nearby = &self.nearby[&base];
        let mut shapes: Vec<(WindowId, Edges)> = Vec::new();
        self.guides.clear();
        if workspace.is_some() && hand.quick {
            self.quick = true;
            let quick = quick_position(pointer, &area);
            shapes.push((id, quick));
            if hand.sticky {
                let others: Vec<(Edges, Minimum)> = nearby.windows.iter().map(|window| (window.1, desk.minimum_of(window.0))).collect();
                let old_place = (base == home).then(|| Edges::of(item.window.frame));
                shapes.extend(make_room(&quick, &others, old_place).into_iter().map(|(place, rect)| (nearby.windows[place].0, rect)));
            }
        } else {
            if self.quick {
                // The key is up again: go on from the quick position.
                self.quick = false;
                self.start = hand.pointer;
                self.grab = None;
                if let Some(rect) = shape_of(&self.shapes, id) {
                    self.source = map.to_plane(self.place, &rect);
                }
            }
            let zoom = map.zoom();
            let delta = (f64::from(hand.pointer.0 - self.start.0) / zoom, f64::from(hand.pointer.1 - self.start.1) / zoom);
            // The hand works on the small map, so the magnet is as wide there as it is on the desktop.
            let on_map = Magnet { screen: magnet.screen / zoom, windows: magnet.windows / zoom, resistance: magnet.resistance };
            let source = map.from_plane(base, &self.source);
            let result = if self.is_resize {
                let start = map.to_desktop(home, self.start.0, self.start.1);
                let mut hold = self.grab.unwrap_or_else(|| grab(&source, start, &area, &nearby.edges));
                // With the sticky key, the neighbors on the same line move with the edge.
                let sizable: Vec<(WindowId, Edges)> = nearby.windows.iter().filter(|window| !window.2).map(|window| (window.0, window.1)).collect();
                let frames: Vec<Edges> = sizable.iter().map(|window| window.1).collect();
                let linked = |edge| -> Vec<(Link, Minimum)> { if hand.sticky { links(&source, edge, &frames).into_iter().map(|link| (link, desk.minimum_of(sizable[link.item].0))).collect() } else { Vec::new() } };
                let (links_x, links_y) = (linked(hold.x), linked(hold.y));
                let own = desk.minimum_of(id);
                let both: (Limit, Limit) = (limits(&source, hold.x, own, &area, &links_x), limits(&source, hold.y, own, &area, &links_y));
                let result = resize(&source, &mut hold, delta, &area, &nearby.edges, on_map, both);
                for (edge, list) in [(hold.x, &links_x), (hold.y, &links_y)] {
                    for (link, _) in list {
                        let neighbor = sizable[link.item].0;
                        if shape_of(&shapes, neighbor).is_none() {
                            shapes.push((neighbor, link.rect));
                        }
                        if let Some(shape) = shapes.iter_mut().find(|shape| shape.0 == neighbor) {
                            shape.1.set_side(link.edge, shape.1.side(link.edge) + result.rect.side(edge) - source.side(edge));
                        }
                    }
                }
                self.grab = Some(hold);
                result
            } else {
                let moved = source.shift(delta.0, delta.1);
                if workspace.is_some() {
                    move_to(&moved, &area, &nearby.edges, on_map)
                } else {
                    Shaped { rect: moved, snap_x: None, snap_y: None }
                }
            };
            shapes.insert(0, (id, result.rect));
            let mut add_guide = |axis: Axis, snap: Option<Snap>| {
                if let Some(snap) = snap {
                    let mut line = guide_area(axis, &snap, &result.rect, nearby.edges.of(axis), on_map.windows, &area);
                    match axis {
                        Axis::X => (line.left, line.right) = (snap.guide, snap.guide),
                        Axis::Y => (line.top, line.bottom) = (snap.guide, snap.guide),
                    }
                    self.guides.push(map.on_map(base, &line));
                }
            };
            add_guide(Axis::X, result.snap_x);
            add_guide(Axis::Y, result.snap_y);
        }
        // A neighbor that does not change any more goes back.
        for (other, _) in &self.shapes {
            if shape_of(&shapes, *other).is_none() {
                if let Some(frame) = item_of(items, *other).map(|other| Edges::of(other.window.frame)) {
                    shapes.push((*other, frame));
                }
            }
        }
        self.shapes = shapes;
        self.place = base;
    }

    /// The end of a drag: what each real window gets. `workspace` is under the pointer, None outside the map. `resized` tells whether a window got another size in this drag.
    pub fn landings(&self, map: &Map, items: &[Item], is_cancelled: bool, workspace: Option<u8>, resized: &dyn Fn(WindowId) -> bool) -> Vec<Landing> {
        let Some(item) = self.window.and_then(|id| item_of(items, id)).filter(|_| self.moved) else { return Vec::new() };
        let workspace = if self.is_resize { Some(item.window.workspace) } else { workspace };
        let home_of = |id: WindowId| item_of(items, id).map(|other| (other.window.workspace, Edges::of(other.window.frame)));
        match workspace.filter(|_| !is_cancelled) {
            // The windows that changed get their old size again.
            None => self.shapes.iter().filter(|shape| resized(shape.0)).filter_map(|shape| home_of(shape.0).map(|(home, frame)| Landing { window: shape.0, workspace: home, rect: Some(frame), raise: false })).collect(),
            Some(workspace) if item.window.minimized => vec![Landing { window: item.window.id, workspace, rect: None, raise: false }],
            Some(workspace) => self.shapes.iter().filter_map(|(id, rect)| {
                if *id == item.window.id {
                    let rect = if self.is_resize || self.quick { *rect } else { keep_inside(rect, &Edges::of(map.screen)) };
                    Some(Landing { window: *id, workspace, rect: Some(rect), raise: true })
                } else {
                    home_of(*id).map(|(home, _)| Landing { window: *id, workspace: home, rect: Some(*rect), raise: false })
                }
            }).collect(),
        }
    }
}

/// A window that the user let go over the edge of all screens comes back, as far as its size allows.
fn keep_inside(rect: &Edges, screen: &Edges) -> Edges {
    rect.shift((screen.left - rect.left).max((screen.right - rect.right).min(0.0)), (screen.top - rect.top).max((screen.bottom - rect.bottom).min(0.0)))
}

/// The picture of a window at a rectangle of the map. A framed window has its frame around the picture. `clip` cuts it; None when nothing of it is in the clip.
pub fn picture_at(rect: Rect, framed: bool, clip: Option<Rect>, source_size: (i32, i32)) -> Option<crate::overview::Picture> {
    let inset = if framed { FRAME.round() as i32 } else { 0 };
    let rect = Rect { left: rect.left + inset, top: rect.top + inset, width: (rect.width - 2 * inset).max(1), height: (rect.height - 2 * inset).max(1) };
    let Some(clip) = clip else { return Some(crate::overview::Picture { place: rect, source: None }) };
    let (left, top) = (rect.left.max(clip.left), rect.top.max(clip.top));
    let (right, bottom) = ((rect.left + rect.width).min(clip.left + clip.width), (rect.top + rect.height).min(clip.top + clip.height));
    if right <= left || bottom <= top {
        return None;
    }
    let place = Rect { left, top, width: right - left, height: bottom - top };
    if place == rect {
        return Some(crate::overview::Picture { place, source: None });
    }
    let (scale_x, scale_y) = (f64::from(source_size.0) / f64::from(rect.width), f64::from(source_size.1) / f64::from(rect.height));
    let round = |value: f64| value.round() as i32;
    Some(crate::overview::Picture { place, source: Some(Rect { left: round(f64::from(left - rect.left) * scale_x), top: round(f64::from(top - rect.top) * scale_y), width: round(f64::from(right - left) * scale_x), height: round(f64::from(bottom - top) * scale_y) }) })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::overview::MapWindow;

    struct OneScreen;

    impl Desk for OneScreen {
        fn work_area_at(&self, _x: i32, _y: i32) -> Edges {
            Edges { left: 0.0, top: 0.0, right: 1920.0, bottom: 1040.0 }
        }

        fn minimum_of(&self, _id: WindowId) -> Minimum {
            Minimum { width: 200.0, height: 100.0 }
        }
    }

    const MAGNET: Magnet = Magnet { screen: 16.0, windows: 16.0, resistance: 30.0 };

    fn map() -> Map {
        Map { screen: Rect { left: 0, top: 0, width: 1920, height: 1080 }, gap_x: 16, gap_y: 16, room: Default::default() }
    }

    fn item(id: WindowId, workspace: u8, frame: (i32, i32, i32, i32)) -> Item {
        let window = MapWindow { id, root: id, workspace, frame: Rect { left: frame.0, top: frame.1, width: frame.2, height: frame.3 }, minimized: false, maximized: false, everywhere: false, always: false, ruled: 0, title: format!("Window {id}"), app: "app.exe".to_string(), full: false, pinned: false, focused: false };
        Item { window, labelled: true, framed: true, covered: false }
    }

    fn middle_of(map: &Map, workspace: u8, frame: (i32, i32, i32, i32)) -> (i32, i32) {
        let rect = map.on_map(workspace, &Edges::of(Rect { left: frame.0, top: frame.1, width: frame.2, height: frame.3 }));
        (rect.left + rect.width / 2, rect.top + rect.height / 2)
    }

    fn hand(pointer: (i32, i32)) -> Hand {
        Hand { pointer, quick: false, sticky: false }
    }

    #[test]
    fn a_small_move_is_a_click_and_a_larger_one_moves_the_window() {
        let (map, items) = (map(), vec![item(7, 1, (400, 300, 800, 500))]);
        let start = middle_of(&map, 1, (400, 300, 800, 500));
        let mut drag = MapDrag::new(start, Some(7), Some(1), false);
        assert_eq!(drag.on_move(&map, &items, hand((start.0 + 3, start.1 + 2)), MAGNET, 0, &OneScreen), None);
        assert!(!drag.moved && drag.landings(&map, &items, false, Some(1), &|_| false).is_empty());
        // 30 pixels of the map are about 93 pixels of the desktop.
        let step = drag.on_move(&map, &items, hand((start.0 + 30, start.1)), MAGNET, 10, &OneScreen).unwrap();
        assert!(step.is_first && drag.moved);
        let moved = step.sizes[0].1;
        assert!((moved.left - (400.0 + 30.0 / map.zoom())).abs() < 0.001 && (moved.width() - 800.0).abs() < 0.001 && moved.top == 300.0);
        assert_eq!((step.pictures.len(), step.pictures[0].0, step.pictures[0].2, step.sprite), (1, 7, None, step.pictures[0].1));
        assert_eq!((step.message.text_of("type"), step.message.get("drag").map(|drag| drag.text_of("size")), step.message.get("drag").and_then(|drag| drag.number_of("id"))), ("drag", Some("800 × 500"), Some(7.0)));
        // The next step comes too soon for a new size of the real window.
        let step = drag.on_move(&map, &items, hand((start.0 + 31, start.1)), MAGNET, 20, &OneScreen).unwrap();
        assert!(!step.is_first && step.sizes.is_empty() && step.pictures.len() == 1);
        let landings = drag.landings(&map, &items, false, Some(1), &|_| false);
        assert_eq!((landings.len(), landings[0].workspace, landings[0].raise), (1, 1, true));
        // Esc: the window did not get another size, so nothing changes.
        assert!(drag.landings(&map, &items, true, Some(1), &|_| false).is_empty());
        assert_eq!(drag.landings(&map, &items, true, Some(1), &|_| true), [Landing { window: 7, workspace: 1, rect: Some(Edges::of(items[0].window.frame)), raise: false }]);
    }

    #[test]
    fn a_drag_from_the_icon_in_the_row_takes_the_window_by_its_middle() {
        let (map, items) = (map(), vec![item(7, 1, (1000, 100, 800, 500))]);
        // The icon is away from the middle of the window, at this point of the desktop. The window stays far from the edges, so no magnet takes it.
        let start = middle_of(&map, 1, (900, 600, 2, 2));
        let mut drag = MapDrag::new(start, Some(7), Some(1), false);
        drag.centered = true;
        let step = drag.on_move(&map, &items, hand((start.0 - 30, start.1 - 30)), MAGNET, 0, &OneScreen).unwrap();
        let (moved, at) = (step.sizes[0].1, map.to_desktop(1, start.0 - 30, start.1 - 30));
        assert!(((moved.left + moved.right) / 2.0 - at.0).abs() < 0.001 && ((moved.top + moved.bottom) / 2.0 - at.1).abs() < 0.001);
        assert!((moved.width() - 800.0).abs() < 0.001 && (moved.height() - 500.0).abs() < 0.001);
    }

    #[test]
    fn a_window_goes_to_another_workspace_and_to_the_edge_of_its_screen() {
        let (map, items) = (map(), vec![item(7, 1, (400, 300, 800, 500)), item(8, 2, (0, 0, 960, 1040))]);
        let start = middle_of(&map, 1, (400, 300, 800, 500));
        let mut drag = MapDrag::new(start, Some(7), Some(1), false);
        // To workspace 2, with the left edge 9 pixels of the desktop from the right edge of window 8.
        let target = middle_of(&map, 2, (969, 300, 800, 500));
        let step = drag.on_move(&map, &items, hand(target), MAGNET, 0, &OneScreen).unwrap();
        let landings = drag.landings(&map, &items, false, map.workspace_at(target.0, target.1), &|_| false);
        let rect = landings[0].rect.unwrap();
        assert_eq!((landings[0].workspace, rect.left, rect.width()), (2, 960.0, 800.0));
        // The guide line is at the edge that took the window.
        let guides = step.message.get("drag").and_then(|drag| drag.get("guides")).and_then(Json::list).map(|guides| guides.len());
        assert_eq!(guides, Some(1));
        // Outside the map the window goes nowhere.
        assert!(drag.landings(&map, &items, false, None, &|_| false).is_empty());
    }

    #[test]
    fn the_right_button_resizes_and_the_sticky_key_takes_the_neighbor() {
        let (map, items) = (map(), vec![item(8, 1, (960, 0, 960, 1040)), item(7, 1, (0, 0, 960, 1040))]);
        // Near the right edge of window 7, at half height.
        let start = middle_of(&map, 1, (900, 480, 20, 20));
        let mut drag = MapDrag::new(start, Some(7), Some(1), true);
        let pointer = (start.0 - 40, start.1);
        let step = drag.on_move(&map, &items, Hand { pointer, quick: false, sticky: true }, MAGNET, 0, &OneScreen).unwrap();
        let moved_by = -40.0 / map.zoom();
        let shapes: Vec<(WindowId, f64, f64)> = step.sizes.iter().map(|shape| (shape.0, shape.1.left, shape.1.right)).collect();
        assert_eq!(shapes.len(), 2);
        assert!(shapes[0].0 == 7 && (shapes[0].2 - (960.0 + moved_by)).abs() < 0.001 && shapes[0].1 == 0.0);
        assert!(shapes[1].0 == 8 && (shapes[1].1 - (960.0 + moved_by)).abs() < 0.001 && shapes[1].2 == 1920.0);
        // The neighbor is cut by its workspace, the dragged window is not.
        assert!(step.pictures[0].2.is_none() && step.pictures[1].2.is_some());
        // Without the key the neighbor goes back.
        let step = drag.on_move(&map, &items, hand(pointer), MAGNET, 100, &OneScreen).unwrap();
        assert_eq!(step.sizes.iter().find(|shape| shape.0 == 8).map(|shape| shape.1), Some(Edges::of(items[0].window.frame)));
        // A resize stays on its workspace, wherever the pointer is.
        let landings = drag.landings(&map, &items, false, None, &|_| true);
        assert_eq!(landings.iter().map(|landing| (landing.window, landing.workspace, landing.raise)).collect::<Vec<_>>(), [(7, 1, true), (8, 1, false)]);
    }

    #[test]
    fn the_quick_key_gives_a_place_by_the_pointer_alone() {
        let (map, items) = (map(), vec![item(7, 1, (400, 300, 800, 500))]);
        let start = middle_of(&map, 1, (400, 300, 800, 500));
        let mut drag = MapDrag::new(start, Some(7), Some(1), false);
        let corner = middle_of(&map, 3, (0, 0, 40, 40));
        let step = drag.on_move(&map, &items, Hand { pointer: corner, quick: true, sticky: false }, MAGNET, 0, &OneScreen).unwrap();
        assert_eq!(step.sizes, [(7, Edges { left: 0.0, top: 0.0, right: 480.0, bottom: 260.0 })]);
        let landings = drag.landings(&map, &items, false, Some(3), &|_| true);
        assert_eq!((landings[0].workspace, landings[0].rect), (3, Some(Edges { left: 0.0, top: 0.0, right: 480.0, bottom: 260.0 })));
    }

    #[test]
    fn a_picture_has_its_frame_and_its_clip() {
        let rect = Rect { left: 100, top: 100, width: 208, height: 108 };
        assert_eq!(picture_at(rect, true, None, (800, 400)).map(|picture| (picture.place, picture.source)), Some((Rect { left: 104, top: 104, width: 200, height: 100 }, None)));
        let clip = Rect { left: 0, top: 0, width: 204, height: 500 };
        let cut = picture_at(rect, true, Some(clip), (800, 400)).unwrap();
        assert_eq!((cut.place, cut.source), (Rect { left: 104, top: 104, width: 100, height: 100 }, Some(Rect { left: 0, top: 0, width: 400, height: 400 })));
        assert!(picture_at(rect, false, Some(Rect { left: 400, top: 0, width: 100, height: 100 }), (800, 400)).is_none());
        assert_eq!(keep_inside(&Edges { left: -50.0, top: 1000.0, right: 350.0, bottom: 1300.0 }, &Edges { left: 0.0, top: 0.0, right: 1920.0, bottom: 1080.0 }), Edges { left: 0.0, top: 780.0, right: 400.0, bottom: 1080.0 });
    }
}
