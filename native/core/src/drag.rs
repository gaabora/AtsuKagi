//! Moves or resizes a window with the pointer, from any place on the window. The drag runs while the key of its hotkey is down.
//! The Escape key puts the window back. This module has the WinDrag actions. With a desk (`DragController::snap`) the window goes to the edges of the screen and of other windows; the rules are in `shape.rs`, the same as on the map of the workspaces.
//! A `DragFeedback` shows the zone under the pointer, the guide lines at the edges that attract the window, and the size text.
//! While the quick key is down in a move, the pointer alone gives the place and the size (`quick_position` of `shape.rs`).
//! While the sticky key is down in a resize, the windows that share the moving edge change with it (`links` of `shape.rs`).
//! Not here yet: and the colored overlay in place of the window content.

use crate::action_text::Param;
use crate::actions::{Action, ActionResult, Module, Trigger};
use crate::keys::Key;
use crate::runtime::{lock, SharedEngine};
use crate::window_actions::{may_change, BlockedClasses, WindowControl};
use crate::shape::{grab, limits, links, move_to, quick_position, resize, Grab, Link, Magnet, Minimum, Shaped};
use crate::snap::{guide_area, visible_edges, Axis, EdgePart, Edges, Snap};
use crate::{Rect, WindowId};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DragKind {
    Move,
    Resize,
}

/// Turns the pointer reports of a backend on and off. A backend sends pointer moves only during a drag.
pub trait PointerWatch {
    fn set(&self, wanted: bool);
}

/// What a drag asks the desktop for its magnet.
pub trait DragDesk {
    /// The part of the monitor without the taskbar, at a point.
    fn work_area_at(&self, x: i32, y: i32) -> Rect;
    /// The visible frames of the other windows on the screen, the top one first.
    fn neighbors(&self, dragged: WindowId) -> Vec<(WindowId, Rect)>;
    /// The invisible border of a window: how its visible frame differs from its frame in left, top, width and height.
    fn insets_of(&self, id: WindowId) -> (i32, i32, i32, i32);
    /// Gives another window a new visible frame. Only a resize with the sticky key calls it.
    fn place(&self, _id: WindowId, _visible: Rect) {}
    /// The key of the sticky resize is down now (`StickyResizeModifier` of WinDrag).
    fn is_sticky_held(&self) -> bool {
        false
    }
    /// The key of the quick position is down now (`QuickPositionHotkey` of WinDrag).
    fn is_quick_held(&self) -> bool {
        false
    }
}

/// The zones at the edges of the work area: a window that the user lets go there gets a place of the zone.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Zones {
    /// Off: no zone takes a window.
    pub on_release: bool,
    /// How near the pointer must be to an edge, in pixels.
    pub threshold: i32,
    pub half_screen: bool,
    pub quarter_corners: bool,
    pub maximize_on_top: bool,
    pub minimize_on_bottom: bool,
}

/// What a zone does with the window.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Zone {
    /// The visible frame of the window gets this place.
    Place(Rect),
    Minimize,
}

/// The zone under the pointer. Corners come before edges.
pub fn zone_at(pointer: (i32, i32), area: Rect, zones: Zones) -> Option<Zone> {
    if !zones.on_release || area.width <= 0 || area.height <= 0 {
        return None;
    }
    let threshold = zones.threshold.max(1);
    let (right, bottom) = (area.left + area.width, area.top + area.height);
    let (at_left, at_right, at_top, at_bottom) = (pointer.0 <= area.left + threshold, pointer.0 >= right - threshold, pointer.1 <= area.top + threshold, pointer.1 >= bottom - threshold);
    let (half_width, half_height) = ((f64::from(area.width) / 2.0).round() as i32, (f64::from(area.height) / 2.0).round() as i32);
    let place = |left: i32, top: i32, width: i32, height: i32| Some(Zone::Place(Rect { left, top, width, height }));
    if zones.quarter_corners && (at_left || at_right) && (at_top || at_bottom) {
        return place(if at_left { area.left } else { right - half_width }, if at_top { area.top } else { bottom - half_height }, half_width, half_height);
    }
    if zones.maximize_on_top && at_top {
        return place(area.left, area.top, area.width, area.height);
    }
    if zones.minimize_on_bottom && at_bottom {
        return Some(Zone::Minimize);
    }
    if zones.half_screen && (at_left || at_right) {
        return place(if at_left { area.left } else { right - half_width }, area.top, half_width, area.height);
    }
    None
}

/// The magnet of one drag.
struct Pull {
    /// The visible frame at the start.
    visible: Edges,
    insets: (i32, i32, i32, i32),
    neighbors: Vec<Edges>,
    neighbor_ids: Vec<WindowId>,
    /// The neighbors that the sticky resize changed, with their frames from the start.
    linked: Vec<(WindowId, Edges)>,
    /// The smallest visible sizes of neighbors, asked once.
    minimums: HashMap<WindowId, Minimum>,
    grab: Option<Grab>,
    /// The pointer moved in this drag. A press without a move changes nothing.
    moved: bool,
    /// The quick key was up in this drag. A key that is down from the start, as a part of the hotkey, does not count.
    quick_ready: bool,
    /// The place that the quick position gave last.
    quick: Option<Edges>,
    /// The frame that the window gets at the release, while only a colored frame shows it.
    waiting: Option<Rect>,
}

/// What the user sees in a drag beside the window itself.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Feedback {
    /// The frame of the window while its content stays where it was (`ShowWindowContentOnMove` and the like are off). The window gets this place at the release.
    pub overlay: Option<Rect>,
    /// The place that the window gets when the user lets it go now. For the minimize zone it is a band at the bottom of the screen.
    pub zone: Option<Rect>,
    /// Thin lines at the edges that attract the window.
    pub guides: Vec<Rect>,
    /// The place and the size of the window as text, and the point of its middle.
    pub tip: Option<(String, (i32, i32))>,
}

/// Shows the feedback of a drag. Each operating system has its own.
pub trait DragFeedback {
    fn show(&self, feedback: &Feedback);
    fn hide(&self);
}

/// The thickness of a guide line, in pixels.
const GUIDE: i32 = 2;

/// The line at the edge that took the window on one axis.
fn guide_line(axis: Axis, snap: &Snap, visible: &Edges, edges: &[EdgePart], distance: f64, area: &Edges) -> Rect {
    let line = guide_area(axis, snap, visible, edges, distance, area).rect();
    match axis {
        Axis::X => Rect { left: (snap.guide.round() as i32).min(line.left + line.width - GUIDE).max(line.left), width: GUIDE, ..line },
        Axis::Y => Rect { top: (snap.guide.round() as i32).min(line.top + line.height - GUIDE).max(line.top), height: GUIDE, ..line },
    }
}

/// The picture of a zone before the release.
fn zone_picture(zone: Zone, area: Rect) -> Rect {
    match zone {
        Zone::Place(place) => place,
        Zone::Minimize => {
            let height = ((f64::from(area.height) * 0.18).round() as i32).max(60);
            Rect { top: area.top + area.height - height, height, ..area }
        }
    }
}

/// One drag from its start. All frames are computed from the start, so no error adds up.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Drag {
    pub kind: DragKind,
    pub window: WindowId,
    pub start_pointer: (i32, i32),
    pub start_frame: Rect,
    /// A resize moves the left edge when the drag started on the left half of the window; otherwise the right edge.
    pub left_edge: bool,
    /// The same for the top half and the top edge.
    pub top_edge: bool,
    pub min_size: (i32, i32),
    /// The frame and the maximized state to put back at a cancel.
    pub original_frame: Rect,
    pub was_maximized: bool,
}

/// One axis of a resize: the start and size after the pointer moved by `moved`. The edge that does not move stays in its place at the smallest size.
fn resize_axis(start: i32, size: i32, moved: i32, first_edge: bool, min: i32) -> (i32, i32) {
    let min = min.max(1).min(size.max(1));
    if first_edge {
        let new_size = (size - moved).max(min);
        (start + size - new_size, new_size)
    } else {
        (start, (size + moved).max(min))
    }
}

impl Drag {
    pub fn frame_at(&self, pointer: (i32, i32)) -> Rect {
        let (moved_x, moved_y) = (pointer.0 - self.start_pointer.0, pointer.1 - self.start_pointer.1);
        let frame = self.start_frame;
        match self.kind {
            DragKind::Move => Rect { left: frame.left + moved_x, top: frame.top + moved_y, ..frame },
            DragKind::Resize => {
                let (left, width) = resize_axis(frame.left, frame.width, moved_x, self.left_edge, self.min_size.0);
                let (top, height) = resize_axis(frame.top, frame.height, moved_y, self.top_edge, self.min_size.1);
                Rect { left, top, width, height }
            }
        }
    }
}

/// If the real window follows the pointer, for each kind of drag.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ShowContent {
    pub on_move: bool,
    pub on_resize: bool,
    pub on_quick: bool,
}

impl Default for ShowContent {
    fn default() -> Self {
        ShowContent { on_move: true, on_resize: true, on_quick: true }
    }
}

/// The settings of WinDrag that can change while the program runs. A drag that already runs uses the new ones too.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct DragOptions {
    /// The zones at the screen edges for a moved window. They need the desk of `snap`.
    pub zones: Option<Zones>,
    /// `ShowGeometryTooltip`.
    pub show_tip: bool,
    /// `BringToFront`: the window gets the focus when its drag starts.
    pub bring_to_front: bool,
    /// `ShowWindowContentOnMove`, `ShowWindowContentOnResize` and `ShowWindowContentOnQuickPosition`. With false the window stays during the drag and a colored frame shows its new place. This needs `feedback`.
    pub show_content: ShowContent,
}

/// Runs one drag at a time. The actions start it; the program gives it the pointer moves and the end from the input backend.
pub struct DragController {
    pub control: Rc<dyn WindowControl>,
    pub engine: SharedEngine,
    pub pointer_watch: Rc<dyn PointerWatch>,
    pub blocked_classes: BlockedClasses,
    /// The desk and the feel of the magnet, which can change while the program runs. None: a window follows the pointer exactly.
    pub snap: Option<(Rc<dyn DragDesk>, Cell<Magnet>)>,
    pub options: Cell<DragOptions>,
    /// Shows the zone under the pointer, the guide lines and the size text. None: the user sees only the window.
    pub feedback: RefCell<Option<Rc<dyn DragFeedback>>>,
    /// The sizes that windows had before a zone gave them a place. The next move of such a window gives the size back.
    before_zone: RefCell<HashMap<WindowId, (i32, i32)>>,
    active: RefCell<Option<Drag>>,
    pull: RefCell<Option<Pull>>,
}

impl DragController {
    pub fn new(control: Rc<dyn WindowControl>, engine: SharedEngine, pointer_watch: Rc<dyn PointerWatch>, blocked_classes: BlockedClasses) -> DragController {
        DragController { control, engine, pointer_watch, blocked_classes, snap: None, options: Cell::default(), feedback: RefCell::new(None), before_zone: RefCell::default(), active: RefCell::new(None), pull: RefCell::new(None) }
    }

    pub fn is_active(&self) -> bool {
        self.active.borrow().is_some()
    }

    /// Starts a drag of the window under the pointer. Answers false when there is nothing to drag or the key of the hotkey is not down any more.
    pub fn start(&self, kind: DragKind, trigger: &Trigger) -> ActionResult {
        let end_key = trigger.key.ok_or("a window drag must start from a hotkey: it runs until the release of the hotkey key")?;
        let cancel_key = Key::from_name("Escape").ok_or("the core has no Escape key")?;
        if self.is_active() || lock(&self.engine).is_capturing() {
            return Ok(false);
        }
        let control = self.control.as_ref();
        let Some(window) = control.under_cursor().filter(|id| may_change(control, &self.blocked_classes.borrow(), *id)) else {
            return Ok(false);
        };
        let (Some(pointer), Some(frame)) = (control.pointer(), control.frame(window)) else {
            return Ok(false);
        };
        let was_maximized = control.is_maximized(window);
        let (mut start_frame, mut original_frame) = (frame, frame);
        if kind == DragKind::Move && self.before_zone.borrow().contains_key(&window) {
            // The window leaves its zone, so it gets the corners of the system again.
            control.set_square_corners(window, false);
        }
        if let Some((width, height)) = self.before_zone.borrow_mut().remove(&window).filter(|_| kind == DragKind::Move && !was_maximized) {
            // The window leaves its zone with the size from before, and the pointer keeps its part of the window.
            let part = |from: i32, size: i32, point: i32| if size > 0 { f64::from(point - from) / f64::from(size) } else { 0.5 };
            let (part_x, part_y) = (part(frame.left, frame.width, pointer.0), part(frame.top, frame.height, pointer.1));
            start_frame = Rect { left: pointer.0 - (f64::from(width) * part_x).round() as i32, top: pointer.1 - (f64::from(height) * part_y).round() as i32, width, height };
            original_frame = start_frame;
        }
        if was_maximized && kind == DragKind::Move {
            // The window leaves the maximized state and comes under the pointer, at the same part of its width.
            let normal = control.normal_frame(window).unwrap_or(frame);
            let part = f64::from(pointer.0 - frame.left) / f64::from(frame.width.max(1));
            start_frame = Rect { left: pointer.0 - (f64::from(normal.width) * part).round() as i32, top: frame.top, width: normal.width, height: normal.height };
        }
        if !lock(&self.engine).begin_capture(end_key, cancel_key) {
            return Ok(false);
        }
        if was_maximized || start_frame != frame {
            // A resize continues from the frame of the maximized window.
            let prepared = if was_maximized { control.restore(window) } else { Ok(()) }.and_then(|()| control.set_frame(window, start_frame));
            if let Err(problem) = prepared {
                lock(&self.engine).end_capture();
                return Err(problem);
            }
        }
        let drag = Drag {
            kind,
            window,
            start_pointer: pointer,
            start_frame,
            left_edge: pointer.0 < start_frame.left + start_frame.width / 2,
            top_edge: pointer.1 < start_frame.top + start_frame.height / 2,
            min_size: if kind == DragKind::Resize { control.min_size(window) } else { (0, 0) },
            original_frame,
            was_maximized,
        };
        *self.pull.borrow_mut() = self.snap.as_ref().map(|(desk, _)| {
            let insets = desk.insets_of(window);
            let visible = Rect { left: start_frame.left + insets.0, top: start_frame.top + insets.1, width: start_frame.width + insets.2, height: start_frame.height + insets.3 };
            let neighbors = desk.neighbors(window);
            Pull { visible: Edges::of(visible), insets, neighbors: neighbors.iter().map(|neighbor| Edges::of(neighbor.1)).collect(), neighbor_ids: neighbors.iter().map(|neighbor| neighbor.0).collect(), linked: Vec::new(), minimums: HashMap::new(), grab: None, moved: false, quick_ready: false, quick: None, waiting: None }
        });
        *self.active.borrow_mut() = Some(drag);
        self.pointer_watch.set(true);
        if self.options.get().bring_to_front {
            control.bring_to_front(window);
        }
        Ok(true)
    }

    /// Gives the window the frame for a new place of the pointer.
    pub fn on_pointer(&self, pointer: (i32, i32)) -> Result<(), String> {
        let Some(mut drag) = *self.active.borrow() else {
            return Ok(());
        };
        let mut pull = self.pull.borrow_mut();
        let (Some((desk, magnet)), Some(pull)) = (self.snap.as_ref().map(|(desk, magnet)| (desk, magnet.get())), pull.as_mut()) else {
            return self.control.set_frame(drag.window, drag.frame_at(pointer));
        };
        pull.moved |= pointer != drag.start_pointer;
        let area = Edges::of(desk.work_area_at(pointer.0, pointer.1));
        let is_quick_held = desk.is_quick_held();
        pull.quick_ready |= !is_quick_held;
        let is_quick = drag.kind == DragKind::Move && is_quick_held && pull.quick_ready;
        if let (false, Some(place)) = (is_quick, pull.quick.take()) {
            // The key is up again: the move goes on from the quick position, with the corners of the system.
            self.control.set_square_corners(drag.window, false);
            pull.visible = place;
            drag.start_pointer = pointer;
            *self.active.borrow_mut() = Some(drag);
        }
        let edges = visible_edges(&pull.neighbors, Some(&area));
        let delta = (f64::from(pointer.0 - drag.start_pointer.0), f64::from(pointer.1 - drag.start_pointer.1));
        let shaped = match drag.kind {
            DragKind::Move if is_quick => {
                // The pointer alone gives the place and the size. The next move gives the size from before back.
                let place = quick_position((f64::from(pointer.0), f64::from(pointer.1)), &area);
                pull.quick = Some(place);
                self.before_zone.borrow_mut().entry(drag.window).or_insert((drag.start_frame.width, drag.start_frame.height));
                self.control.set_square_corners(drag.window, true);
                Shaped { rect: place, snap_x: None, snap_y: None }
            }
            DragKind::Move => move_to(&pull.visible.shift(delta.0, delta.1), &area, &edges, magnet),
            DragKind::Resize => {
                let start = (f64::from(drag.start_pointer.0), f64::from(drag.start_pointer.1));
                let mut hold = pull.grab.unwrap_or_else(|| grab(&pull.visible, start, &area, &edges));
                // The program tells the smallest size of the whole window. The visible frame is smaller by the invisible border.
                let least = Minimum { width: f64::from((drag.min_size.0 + pull.insets.2).max(1)), height: f64::from((drag.min_size.1 + pull.insets.3).max(1)) };
                // With the sticky key, the neighbors on the same line move with the edge.
                let is_sticky = desk.is_sticky_held();
                let mut linked = |edge| -> Vec<(Link, Minimum)> {
                    let found = if is_sticky { links(&pull.visible, edge, &pull.neighbors) } else { Vec::new() };
                    found.into_iter().map(|link| {
                        let id = pull.neighbor_ids[link.item];
                        let minimum = *pull.minimums.entry(id).or_insert_with(|| {
                            let (smallest, insets) = (self.control.min_size(id), desk.insets_of(id));
                            Minimum { width: f64::from((smallest.0 + insets.2).max(1)), height: f64::from((smallest.1 + insets.3).max(1)) }
                        });
                        (link, minimum)
                    }).collect()
                };
                let (links_x, links_y) = (linked(hold.x), linked(hold.y));
                let both = (limits(&pull.visible, hold.x, least, &area, &links_x), limits(&pull.visible, hold.y, least, &area, &links_y));
                let shaped = resize(&pull.visible, &mut hold, delta, &area, &edges, magnet, both);
                let mut changed: Vec<(WindowId, Edges)> = Vec::new();
                for (edge, list) in [(hold.x, &links_x), (hold.y, &links_y)] {
                    for (link, _) in list {
                        let id = pull.neighbor_ids[link.item];
                        if !changed.iter().any(|other| other.0 == id) {
                            changed.push((id, link.rect));
                        }
                        if let Some(shape) = changed.iter_mut().find(|other| other.0 == id) {
                            shape.1.set_side(link.edge, shape.1.side(link.edge) + shaped.rect.side(edge) - pull.visible.side(edge));
                        }
                    }
                }
                // A neighbor that does not change any more goes back.
                for (id, original) in pull.linked.iter().filter(|old| !changed.iter().any(|other| other.0 == old.0)) {
                    desk.place(*id, original.rect());
                }
                pull.linked = changed.iter().filter_map(|(id, _)| pull.neighbor_ids.iter().position(|other| other == id).map(|place| (*id, pull.neighbors[place]))).collect();
                for (id, rect) in &changed {
                    desk.place(*id, rect.rect());
                }
                pull.grab = Some(hold);
                shaped
            }
        };
        let visible = shaped.rect.rect();
        let frame = Rect { left: visible.left - pull.insets.0, top: visible.top - pull.insets.1, width: visible.width - pull.insets.2, height: visible.height - pull.insets.3 };
        // Without the content the window stays, a colored frame shows the new place, and the release gives it to the window.
        let (options, feedback) = (self.options.get(), self.feedback.borrow().clone());
        let shows_content = feedback.is_none() || if is_quick { options.show_content.on_quick } else if drag.kind == DragKind::Move { options.show_content.on_move } else { options.show_content.on_resize };
        pull.waiting = (!shows_content).then_some(frame);
        if let Some(feedback) = &feedback {
            let mut picture = Feedback { overlay: (!shows_content).then_some(visible), ..Feedback::default() };
            if drag.kind == DragKind::Move && !is_quick {
                let free = pull.visible.shift(delta.0, delta.1);
                picture.guides.extend(shaped.snap_x.map(|snap| guide_line(Axis::X, &snap, &free, &edges.x, magnet.windows, &area)));
                picture.guides.extend(shaped.snap_y.map(|snap| guide_line(Axis::Y, &snap, &free, &edges.y, magnet.windows, &area)));
                let work_area = area.rect();
                picture.zone = options.zones.and_then(|zones| zone_at(pointer, work_area, zones)).map(|zone| zone_picture(zone, work_area));
            }
            if options.show_tip {
                picture.tip = Some((format!("x: {}, y: {}\n({} x {})", frame.left, frame.top, frame.width, frame.height), (frame.left + frame.width / 2, frame.top + frame.height / 2)));
            }
            feedback.show(&picture);
        }
        if !shows_content {
            return Ok(());
        }
        self.control.set_frame(drag.window, frame)
    }

    /// Ends the drag. A cancel puts the window back.
    pub fn finish(&self, cancelled: bool) -> Result<(), String> {
        let Some(drag) = self.active.borrow_mut().take() else {
            return Ok(());
        };
        self.pointer_watch.set(false);
        lock(&self.engine).end_capture();
        if let Some(feedback) = self.feedback.borrow().as_ref() {
            feedback.hide();
        }
        let pull = self.pull.borrow_mut().take();
        if !cancelled {
            // The window was only a colored frame during the drag: now it gets the place of the frame.
            if let Some(frame) = pull.as_ref().and_then(|pull| pull.waiting) {
                self.control.set_frame(drag.window, frame)?;
            }
            // A moved window that the user lets go at an edge of the screen gets the place of that zone.
            let (Some((desk, _)), Some(zones), Some(pull), DragKind::Move, Some(pointer)) = (self.snap.as_ref(), self.options.get().zones, pull.filter(|pull| pull.moved && pull.quick.is_none()), drag.kind, self.control.pointer()) else { return Ok(()) };
            return match zone_at(pointer, desk.work_area_at(pointer.0, pointer.1), zones) {
                Some(Zone::Minimize) => self.control.minimize(drag.window),
                Some(Zone::Place(visible)) => {
                    // The window gets the frame that waited only later, so its own frame can still be the old one.
                    if let Some(frame) = pull.waiting.or_else(|| self.control.frame(drag.window)) {
                        self.before_zone.borrow_mut().insert(drag.window, (frame.width, frame.height));
                    }
                    self.control.set_square_corners(drag.window, true);
                    self.control.set_frame(drag.window, Rect { left: visible.left - pull.insets.0, top: visible.top - pull.insets.1, width: visible.width - pull.insets.2, height: visible.height - pull.insets.3 })
                }
                None => Ok(()),
            };
        }
        if let (Some((desk, _)), Some(pull)) = (self.snap.as_ref(), &pull) {
            // The neighbors of a sticky resize go back too.
            for (id, original) in &pull.linked {
                desk.place(*id, original.rect());
            }
        }
        if drag.was_maximized {
            return self.control.maximize(drag.window);
        }
        self.control.set_frame(drag.window, drag.original_frame)
    }
}

pub struct WinDragModule {
    pub controller: Rc<DragController>,
}

impl Module for WinDragModule {
    fn id(&self) -> &'static str {
        "WinDrag"
    }

    fn actions(&self) -> Vec<Action> {
        let action = |name: &'static str, description: &'static str, kind: DragKind| {
            let controller = self.controller.clone();
            Action { name, description, params: Vec::<Param>::new(), handler: Box::new(move |invocation| controller.start(kind, invocation.trigger).map_err(|problem| format!("{name}: {problem}"))) }
        };
        vec![
            action("EnterWindowMovingMode", "Move the window under the pointer while the hotkey key is down. Escape puts it back", DragKind::Move),
            action("EnterWindowResizingMode", "Resize the window under the pointer by its nearest corner while the hotkey key is down. Escape puts it back", DragKind::Resize),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::actions::ActionRegistry;
    use crate::hotkey::Hotkey;
    use crate::input::{CaptureEnd, KeyEvent};

    struct FakeDesktop {
        pointer: Cell<(i32, i32)>,
        frame: Cell<Rect>,
        normal: Rect,
        maximized: Cell<bool>,
        class: &'static str,
        done: RefCell<Vec<String>>,
    }

    impl WindowControl for FakeDesktop {
        fn active(&self) -> Option<WindowId> {
            Some(1)
        }
        fn under_cursor(&self) -> Option<WindowId> {
            Some(1)
        }
        fn class_name(&self, _id: WindowId) -> String {
            self.class.to_string()
        }
        fn is_maximized(&self, _id: WindowId) -> bool {
            self.maximized.get()
        }
        fn is_topmost(&self, _id: WindowId) -> bool {
            false
        }
        fn minimize(&self, _id: WindowId) -> Result<(), String> {
            Ok(())
        }
        fn maximize(&self, _id: WindowId) -> Result<(), String> {
            self.maximized.set(true);
            self.done.borrow_mut().push("maximize".to_string());
            Ok(())
        }
        fn restore(&self, _id: WindowId) -> Result<(), String> {
            self.maximized.set(false);
            self.done.borrow_mut().push("restore".to_string());
            Ok(())
        }
        fn close(&self, _id: WindowId) -> Result<(), String> {
            Ok(())
        }
        fn set_topmost(&self, _id: WindowId, _topmost: bool) -> Result<(), String> {
            Ok(())
        }
        fn opacity(&self, _id: WindowId) -> Option<u8> {
            None
        }
        fn set_opacity(&self, _id: WindowId, _opacity: Option<u8>) -> Result<(), String> {
            Ok(())
        }
        fn has_caption(&self, _id: WindowId) -> bool {
            true
        }
        fn set_caption(&self, _id: WindowId, _caption: bool) -> Result<(), String> {
            Ok(())
        }
        fn has_size_border(&self, _id: WindowId) -> bool {
            true
        }
        fn set_size_border(&self, _id: WindowId, _size_border: bool) -> Result<(), String> {
            Ok(())
        }
        fn pointer_below_top(&self, _id: WindowId) -> Option<i32> {
            None
        }
        fn pointer(&self) -> Option<(i32, i32)> {
            Some(self.pointer.get())
        }
        fn frame(&self, _id: WindowId) -> Option<Rect> {
            Some(self.frame.get())
        }
        fn normal_frame(&self, _id: WindowId) -> Option<Rect> {
            Some(self.normal)
        }
        fn set_frame(&self, _id: WindowId, frame: Rect) -> Result<(), String> {
            self.frame.set(frame);
            Ok(())
        }
        fn min_size(&self, _id: WindowId) -> (i32, i32) {
            (200, 100)
        }
        fn set_square_corners(&self, _id: WindowId, square: bool) {
            self.done.borrow_mut().push(format!("square {square}"));
        }
        fn bring_to_front(&self, _id: WindowId) {
            self.done.borrow_mut().push("front".to_string());
        }
    }

    #[derive(Default)]
    struct FakeWatch {
        wanted: Cell<bool>,
    }

    impl PointerWatch for FakeWatch {
        fn set(&self, wanted: bool) {
            self.wanted.set(wanted);
        }
    }

    fn rect(left: i32, top: i32, width: i32, height: i32) -> Rect {
        Rect { left, top, width, height }
    }

    struct Scene {
        desktop: Rc<FakeDesktop>,
        watch: Rc<FakeWatch>,
        controller: Rc<DragController>,
        registry: ActionRegistry,
        engine: SharedEngine,
    }

    fn scene(pointer: (i32, i32), frame: Rect, maximized: bool, class: &'static str) -> Scene {
        let desktop = Rc::new(FakeDesktop { pointer: Cell::new(pointer), frame: Cell::new(frame), normal: rect(300, 200, 800, 600), maximized: Cell::new(maximized), class, done: RefCell::new(Vec::new()) });
        let watch = Rc::new(FakeWatch::default());
        let engine = SharedEngine::default();
        lock(&engine).subscribe(Hotkey::parse("LButton").unwrap(), None, false);
        let controller = Rc::new(DragController::new(desktop.clone(), engine.clone(), watch.clone(), Rc::new(RefCell::new(vec!["Shell_TrayWnd".to_string()]))));
        let mut registry = ActionRegistry::default();
        registry.add_module(&WinDragModule { controller: controller.clone() }).unwrap();
        Scene { desktop, watch, controller, registry, engine }
    }

    fn button() -> Key {
        Key::from_name("LButton").unwrap()
    }

    fn start(scene: &Scene, action: &str) -> ActionResult {
        lock(&scene.engine).on_event(KeyEvent::press(button()));
        scene.registry.run(action, &Trigger { key: Some(button()), hotkey_text: "LButton".to_string() })
    }

    #[test]
    fn a_move_follows_the_pointer_until_the_release() {
        let scene = scene((500, 400), rect(100, 100, 800, 600), false, "Editor");
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        assert!(scene.watch.wanted.get());
        scene.controller.on_pointer((530, 360)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(130, 60, 800, 600));
        assert_eq!(lock(&scene.engine).on_event(KeyEvent::release(button())).capture, Some(CaptureEnd::Done));
        scene.controller.finish(false).unwrap();
        assert!(!scene.watch.wanted.get() && !scene.controller.is_active());
        scene.controller.on_pointer((0, 0)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(130, 60, 800, 600), "the window stays after the drag");
    }

    #[test]
    fn a_resize_moves_the_nearest_corner_and_stops_at_the_smallest_size() {
        let scene = scene((200, 600), rect(100, 100, 800, 600), false, "Editor");
        assert_eq!(start(&scene, "EnterWindowResizingMode"), Ok(true));
        scene.controller.on_pointer((250, 650)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(150, 100, 750, 650), "the left and bottom edges move");
        scene.controller.on_pointer((2000, -2000)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(700, 100, 200, 100), "the right and top edges stay");
        scene.controller.finish(true).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(100, 100, 800, 600), "a cancel puts the window back");
    }

    #[derive(Default)]
    struct FakeFeedback {
        last: RefCell<Option<Feedback>>,
    }

    impl DragFeedback for FakeFeedback {
        fn show(&self, feedback: &Feedback) {
            *self.last.borrow_mut() = Some(feedback.clone());
        }

        fn hide(&self) {
            *self.last.borrow_mut() = None;
        }
    }

    #[derive(Default)]
    struct FakeDesk {
        quick: Cell<bool>,
        sticky: Cell<bool>,
        placed: RefCell<Vec<(WindowId, Rect)>>,
    }

    impl DragDesk for FakeDesk {
        fn work_area_at(&self, _x: i32, _y: i32) -> Rect {
            rect(0, 0, 1920, 1040)
        }

        fn neighbors(&self, _dragged: WindowId) -> Vec<(WindowId, Rect)> {
            vec![(7, rect(1000, 0, 920, 1040))]
        }

        fn place(&self, id: WindowId, visible: Rect) {
            self.placed.borrow_mut().push((id, visible));
        }

        fn is_sticky_held(&self) -> bool {
            self.sticky.get()
        }

        fn insets_of(&self, _id: WindowId) -> (i32, i32, i32, i32) {
            (7, 0, -14, -7)
        }

        fn is_quick_held(&self) -> bool {
            self.quick.get()
        }
    }

    #[test]
    fn the_sticky_key_resizes_the_neighbor_at_the_same_edge() {
        // The window touches its neighbor at x = 1000. The pointer holds the right bottom corner.
        let mut scene = scene((950, 600), rect(193, 100, 814, 607), false, "Editor");
        let desk = Rc::new(FakeDesk::default());
        let mut controller = DragController::new(scene.desktop.clone(), scene.engine.clone(), scene.watch.clone(), BlockedClasses::default());
        controller.snap = Some((desk.clone(), Cell::new(Magnet { screen: 10.0, windows: 20.0, resistance: 50.0 })));
        scene.controller = Rc::new(controller);
        scene.registry = ActionRegistry::default();
        scene.registry.add_module(&WinDragModule { controller: scene.controller.clone() }).unwrap();
        desk.sticky.set(true);
        assert_eq!(start(&scene, "EnterWindowResizingMode"), Ok(true));
        scene.controller.on_pointer((850, 600)).unwrap();
        // The edge between the two windows went 100 to the left, for both.
        assert_eq!(scene.desktop.frame.get(), rect(193, 100, 714, 607));
        assert_eq!(desk.placed.borrow().last(), Some(&(7, rect(900, 0, 1020, 1040))));
        // A cancel puts both back.
        scene.controller.finish(true).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(193, 100, 814, 607));
        assert_eq!(desk.placed.borrow().last(), Some(&(7, rect(1000, 0, 920, 1040))));
    }

    #[test]
    fn the_quick_key_gives_a_place_by_the_pointer_alone() {
        let mut scene = scene((500, 400), rect(93, 100, 814, 607), false, "Editor");
        let desk = Rc::new(FakeDesk::default());
        let mut controller = DragController::new(scene.desktop.clone(), scene.engine.clone(), scene.watch.clone(), BlockedClasses::default());
        controller.snap = Some((desk.clone(), Cell::new(Magnet { screen: 10.0, windows: 20.0, resistance: 50.0 })));
        scene.controller = Rc::new(controller);
        scene.registry = ActionRegistry::default();
        scene.registry.add_module(&WinDragModule { controller: scene.controller.clone() }).unwrap();
        // A key that is down from the start is a part of the hotkey: it does not count.
        desk.quick.set(true);
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        scene.controller.on_pointer((510, 400)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(103, 100, 814, 607));
        desk.quick.set(false);
        scene.controller.on_pointer((511, 400)).unwrap();
        // Down again near the left top corner: a small tile there, with the invisible border around it.
        desk.quick.set(true);
        scene.controller.on_pointer((10, 10)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(-7, 0, 494, 267));
        // The key is up: the window moves on from that place with that size, and its corners are normal again.
        desk.quick.set(false);
        scene.controller.on_pointer((10, 10)).unwrap();
        assert_eq!(*scene.desktop.done.borrow(), ["square true", "square false"]);
        scene.controller.on_pointer((310, 110)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(293, 100, 494, 267));
        scene.controller.finish(false).unwrap();
        // The next move gives the size from before the quick position back.
        scene.desktop.pointer.set((540, 200));
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        assert_eq!((scene.desktop.frame.get().width, scene.desktop.frame.get().height), (814, 607));
        scene.controller.finish(true).unwrap();
    }

    #[test]
    fn with_a_desk_the_window_goes_to_the_edges_of_the_screen_and_of_windows() {
        let mut scene = scene((500, 400), rect(93, 100, 814, 607), false, "Editor");
        let mut controller = DragController::new(scene.desktop.clone(), scene.engine.clone(), scene.watch.clone(), BlockedClasses::default());
        controller.snap = Some((Rc::new(FakeDesk::default()), Cell::new(Magnet { screen: 10.0, windows: 20.0, resistance: 50.0 })));
        scene.controller = Rc::new(controller);
        scene.registry = ActionRegistry::default();
        scene.registry.add_module(&WinDragModule { controller: scene.controller.clone() }).unwrap();
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        // The visible frame is from 100 to 900. 88 pixels to the right: its right edge is 12 pixels from the neighbor at 1000, so it goes there. The top is 6 pixels from the screen edge.
        scene.controller.on_pointer((588, 306)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(193, 0, 814, 607));
        // Far from all edges the window follows the pointer.
        scene.controller.on_pointer((540, 500)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(133, 200, 814, 607));
        scene.controller.finish(true).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(93, 100, 814, 607));
    }

    #[test]
    fn a_window_let_go_at_a_screen_edge_gets_the_place_of_the_zone() {
        let all = Zones { on_release: true, threshold: 50, half_screen: true, quarter_corners: true, maximize_on_top: true, minimize_on_bottom: true };
        let area = rect(0, 0, 1920, 1040);
        assert_eq!(zone_at((10, 500), area, all), Some(Zone::Place(rect(0, 0, 960, 1040))));
        assert_eq!(zone_at((1900, 500), area, all), Some(Zone::Place(rect(960, 0, 960, 1040))));
        assert_eq!(zone_at((1900, 1030), area, all), Some(Zone::Place(rect(960, 520, 960, 520))));
        assert_eq!(zone_at((900, 5), area, all), Some(Zone::Place(area)));
        assert_eq!(zone_at((900, 1000), area, all), Some(Zone::Minimize));
        assert_eq!(zone_at((900, 500), area, all), None);
        // Without the corners the top wins over the side.
        assert_eq!(zone_at((10, 10), area, Zones { quarter_corners: false, ..all }), Some(Zone::Place(area)));
        assert_eq!(zone_at((10, 500), area, Zones { on_release: false, ..all }), None);

        let mut scene = scene((500, 400), rect(93, 100, 814, 607), false, "Editor");
        let mut controller = DragController::new(scene.desktop.clone(), scene.engine.clone(), scene.watch.clone(), BlockedClasses::default());
        controller.snap = Some((Rc::new(FakeDesk::default()), Cell::new(Magnet { screen: 10.0, windows: 20.0, resistance: 50.0 })));
        controller.options.set(DragOptions { zones: Some(all), show_tip: true, ..DragOptions::default() });
        let shown = Rc::new(FakeFeedback::default());
        controller.feedback.replace(Some(shown.clone()));
        scene.controller = Rc::new(controller);
        scene.registry = ActionRegistry::default();
        scene.registry.add_module(&WinDragModule { controller: scene.controller.clone() }).unwrap();
        // A press and a release at the edge without a move change nothing.
        scene.desktop.pointer.set((5, 500));
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        lock(&scene.engine).on_event(KeyEvent::release(button()));
        scene.controller.finish(false).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(93, 100, 814, 607));
        scene.desktop.pointer.set((500, 400));
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        scene.desktop.pointer.set((5, 500));
        scene.controller.on_pointer((5, 500)).unwrap();
        // Before the release the user sees the zone, the line at the screen edge that took the window, and the place of the window as text.
        let picture = shown.last.borrow().clone().unwrap();
        assert_eq!(picture.zone, Some(rect(0, 0, 960, 1040)));
        assert_eq!(picture.tip, Some(("x: -402, y: 200\n(814 x 607)".to_string(), (5, 503))));
        assert!(picture.guides.is_empty(), "the window is half out of the screen: no edge takes it");
        scene.controller.on_pointer((405, 500)).unwrap();
        assert_eq!(shown.last.borrow().clone().unwrap().guides, [rect(0, 200, 2, 600)]);
        scene.controller.on_pointer((5, 500)).unwrap();
        scene.controller.finish(false).unwrap();
        assert_eq!(*shown.last.borrow(), None);
        // The left half of the work area, with the invisible border around it.
        assert_eq!(scene.desktop.frame.get(), rect(-7, 0, 974, 1047));
        // The next move takes the window out of the zone with its size from before, and the pointer keeps its part of the window.
        scene.desktop.pointer.set((480, 520));
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        assert_eq!(scene.desktop.frame.get(), rect(73, 219, 814, 607));
        scene.controller.on_pointer((600, 520)).unwrap();
        scene.controller.finish(true).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(73, 219, 814, 607), "a cancel puts it back to the place out of the zone");
        // The bottom zone shows a band, not a window place.
        assert_eq!(zone_picture(Zone::Minimize, area), rect(0, 853, 1920, 187));
    }

    #[test]
    fn without_the_content_a_frame_shows_the_place_and_a_zone_makes_the_corners_square() {
        let mut scene = scene((500, 400), rect(93, 100, 814, 607), false, "Editor");
        let mut controller = DragController::new(scene.desktop.clone(), scene.engine.clone(), scene.watch.clone(), BlockedClasses::default());
        controller.snap = Some((Rc::new(FakeDesk::default()), Cell::new(Magnet { screen: 0.0, windows: 0.0, resistance: 50.0 })));
        let zones = Some(Zones { on_release: true, threshold: 50, half_screen: true, quarter_corners: true, maximize_on_top: true, minimize_on_bottom: true });
        controller.options.set(DragOptions { zones, bring_to_front: true, show_content: ShowContent { on_move: false, ..ShowContent::default() }, ..DragOptions::default() });
        let shown = Rc::new(FakeFeedback::default());
        controller.feedback.replace(Some(shown.clone()));
        scene.controller = Rc::new(controller);
        scene.registry = ActionRegistry::default();
        scene.registry.add_module(&WinDragModule { controller: scene.controller.clone() }).unwrap();
        let done = |scene: &Scene| std::mem::take(&mut *scene.desktop.done.borrow_mut()).into_iter().filter(|line| line == "front" || line.starts_with("square")).collect::<Vec<String>>();
        // The window stays during the move. The frame is its visible part at the new place.
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        assert_eq!(done(&scene), ["front"]);
        scene.desktop.pointer.set((530, 360));
        scene.controller.on_pointer((530, 360)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(93, 100, 814, 607));
        assert_eq!(shown.last.borrow().clone().unwrap().overlay, Some(rect(130, 60, 800, 600)));
        // A cancel leaves it there. A release gives it the place of the frame.
        scene.controller.finish(true).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(93, 100, 814, 607));
        scene.desktop.pointer.set((500, 400));
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        scene.desktop.pointer.set((530, 360));
        scene.controller.on_pointer((530, 360)).unwrap();
        lock(&scene.engine).on_event(KeyEvent::release(button()));
        scene.controller.finish(false).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(123, 60, 814, 607));
        // A resize shows the content here, so the window follows at once.
        scene.desktop.pointer.set((900, 650));
        assert_eq!(start(&scene, "EnterWindowResizingMode"), Ok(true));
        scene.controller.on_pointer((910, 660)).unwrap();
        assert_eq!((scene.desktop.frame.get().width, shown.last.borrow().clone().unwrap().overlay), (824, None));
        scene.controller.finish(true).unwrap();
        // A zone makes the corners square, and the next move gives the corners of the system back.
        let _ = done(&scene);
        scene.desktop.pointer.set((500, 400));
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        scene.desktop.pointer.set((5, 500));
        scene.controller.on_pointer((5, 500)).unwrap();
        scene.controller.finish(false).unwrap();
        assert_eq!((scene.desktop.frame.get(), done(&scene)), (rect(-7, 0, 974, 1047), vec!["front".to_string(), "square true".to_string()]));
        scene.desktop.pointer.set((480, 520));
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        assert_eq!(done(&scene), ["square false", "front"]);
        scene.controller.finish(true).unwrap();
    }

    #[test]
    fn a_maximized_window_comes_under_the_pointer_and_a_cancel_maximizes_it_again() {
        let scene = scene((1440, 10), rect(0, 0, 1920, 1080), true, "Editor");
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        assert_eq!(scene.desktop.frame.get(), rect(840, 0, 800, 600), "the pointer keeps three quarters of the width on its left");
        scene.controller.on_pointer((1450, 30)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(850, 20, 800, 600));
        scene.controller.finish(true).unwrap();
        assert_eq!(*scene.desktop.done.borrow(), ["restore", "maximize"]);
    }

    #[test]
    fn nothing_starts_on_a_blocked_window_or_after_the_release_or_without_a_hotkey() {
        let taskbar = scene((5, 5), rect(0, 0, 100, 40), false, "Shell_TrayWnd");
        assert_eq!(start(&taskbar, "EnterWindowMovingMode"), Ok(false));
        assert!(!lock(&taskbar.engine).is_capturing());

        let late = scene((500, 400), rect(100, 100, 800, 600), false, "Editor");
        assert_eq!(late.registry.run("EnterWindowMovingMode", &Trigger { key: Some(button()), hotkey_text: String::new() }), Ok(false), "the key is up already");
        assert!(late.registry.run("EnterWindowMovingMode", &Trigger::default()).unwrap_err().contains("must start from a hotkey"));
        assert!(!late.watch.wanted.get());

        let twice = scene((500, 400), rect(100, 100, 800, 600), false, "Editor");
        assert_eq!(start(&twice, "EnterWindowMovingMode"), Ok(true));
        assert_eq!(start(&twice, "EnterWindowResizingMode"), Ok(false), "one drag at a time");
    }
}
