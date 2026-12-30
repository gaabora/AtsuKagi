//! The places of a window that waits at a screen edge: where it is when the user sees it, where it is when it is hidden, and where its handle is.
//! It follows the geometry of `plugins/WindowStash.ahk`. No OS call belongs here. The frames are whole windows, with the invisible border of the system.
//! `Stash` knows the windows at the edges and decides when one comes and goes; a `StashDesk` does the work on the desktop.
//! The user can also hold a handle with the mouse: a click shows or hides the window, a pull out of the edge gives it back, a pull along the edge moves it.

use crate::actions::{Action, Module};
use crate::{Rect, WindowId};
use std::rc::Rc;

/// The screen edge that a window waits at.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Edge {
    Left,
    Right,
    Top,
    Bottom,
}

impl Edge {
    pub fn from_name(name: &str) -> Option<Edge> {
        match name.trim().to_ascii_lowercase().as_str() {
            "left" => Some(Edge::Left),
            "right" => Some(Edge::Right),
            "top" => Some(Edge::Top),
            "bottom" => Some(Edge::Bottom),
            _ => None,
        }
    }

    /// True for the left and the right edge.
    pub fn is_side(self) -> bool {
        matches!(self, Edge::Left | Edge::Right)
    }
}

/// One monitor: its place in the list of the system, its part without the taskbar, and its whole rectangle.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Screen {
    pub index: usize,
    pub work: Rect,
    pub full: Rect,
}

/// The invisible border of a window at each side, never negative.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Border {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

fn right(rect: Rect) -> i32 {
    rect.left + rect.width
}

fn bottom(rect: Rect) -> i32 {
    rect.top + rect.height
}

/// The monitor of a rectangle: the one with its middle, else the one with the largest part of it, else the nearest. `screens` must not be empty; `primary` is the place of the main monitor in it.
pub fn screen_of(frame: Rect, screens: &[Screen], primary: usize) -> Option<Screen> {
    let middle = (f64::from(frame.left) + f64::from(frame.width) / 2.0, f64::from(frame.top) + f64::from(frame.height) / 2.0);
    let mut best = (*screens.get(primary).or(screens.first())?, -1i64, f64::MAX);
    for screen in screens {
        let full = screen.full;
        let (left, top, right_side, bottom_side) = (f64::from(full.left), f64::from(full.top), f64::from(right(full)), f64::from(bottom(full)));
        if middle.0 >= left && middle.0 < right_side && middle.1 >= top && middle.1 < bottom_side {
            return Some(*screen);
        }
        let overlap = i64::from((right(frame).min(right(full)) - frame.left.max(full.left)).max(0)) * i64::from((bottom(frame).min(bottom(full)) - frame.top.max(full.top)).max(0));
        let away_x = if middle.0 < left { left - middle.0 } else if middle.0 >= right_side { middle.0 - right_side } else { 0.0 };
        let away_y = if middle.1 < top { top - middle.1 } else if middle.1 >= bottom_side { middle.1 - bottom_side } else { 0.0 };
        let distance = away_x * away_x + away_y * away_y;
        if overlap > best.1 || (overlap == best.1 && distance < best.2) {
            best = (*screen, overlap, distance);
        }
    }
    Some(best.0)
}

/// The last monitor in the direction of the edge, so a window never waits at an edge between two monitors. Only monitors beside the current one count: they share at least 100 pixels along the edge.
pub fn screen_for_edge(current: Screen, edge: Edge, screens: &[Screen]) -> Screen {
    let mut target = current;
    for candidate in screens {
        let shared = if edge.is_side() {
            bottom(current.full).min(bottom(candidate.full)) - current.full.top.max(candidate.full.top)
        } else {
            right(current.full).min(right(candidate.full)) - current.full.left.max(candidate.full.left)
        };
        if shared < 100 {
            continue;
        }
        let is_further = match edge {
            Edge::Left => candidate.full.left < target.full.left,
            Edge::Right => right(candidate.full) > right(target.full),
            Edge::Top => candidate.full.top < target.full.top,
            Edge::Bottom => bottom(candidate.full) > bottom(target.full),
        };
        if is_further {
            target = *candidate;
        }
    }
    target
}

/// The frame inside the work area, smaller when it does not fit.
pub fn clamped(frame: Rect, work: Rect) -> Rect {
    let (width, height) = (frame.width.min(work.width), frame.height.min(work.height));
    Rect { left: frame.left.max(work.left).min(right(work) - width), top: frame.top.max(work.top).min(bottom(work) - height), width, height }
}

/// Where the window is when the user sees it: at its edge, with its visible border `offset` pixels from the edge when the work area has that much room.
pub fn revealed_frame(frame: Rect, work: Rect, edge: Edge, border: Border, offset: i32) -> Rect {
    let mut result = clamped(frame, work);
    let visible = ((result.width - border.left - border.right).max(1), (result.height - border.top - border.bottom).max(1));
    let room = if edge.is_side() { work.width - visible.0 } else { work.height - visible.1 };
    let offset = offset.max(0).min(room.max(0));
    match edge {
        Edge::Left => result.left = work.left + offset - border.left,
        Edge::Right => result.left = right(work) - result.width - offset + border.right,
        Edge::Top => result.top = work.top + offset - border.top,
        Edge::Bottom => result.top = bottom(work) - result.height - offset + border.bottom,
    }
    result
}

/// Where the window is when it is hidden: wholly beyond its edge of the work area.
pub fn hidden_frame(revealed: Rect, work: Rect, edge: Edge) -> Rect {
    match edge {
        Edge::Left => Rect { left: work.left - revealed.width, ..revealed },
        Edge::Right => Rect { left: right(work), ..revealed },
        Edge::Top => Rect { top: work.top - revealed.height, ..revealed },
        Edge::Bottom => Rect { top: bottom(work), ..revealed },
    }
}

/// True when two hidden windows of one edge would have their handles at the same place.
pub fn overlap_along_edge(first: Rect, second: Rect, edge: Edge) -> bool {
    if edge.is_side() {
        first.top < bottom(second) && second.top < bottom(first)
    } else {
        first.left < right(second) && second.left < right(first)
    }
}

/// The sizes of a handle from the settings, in pixels.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HandleSize {
    /// The visible thickness of the tab. A deeper part stays beyond the screen edge for pulling.
    pub thickness: i32,
    /// The length along the screen edge.
    pub length: i32,
    /// How far the handle must be pulled inward to give the window back.
    pub drag_distance: i32,
}

/// How far a pull is on its way, from 0 to 1.
pub fn pull_progress(inward: i32, size: HandleSize) -> f64 {
    (f64::from(inward) / f64::from(size.drag_distance.max(1))).clamp(0.0, 1.0)
}

/// The window of the handle: in the middle of the side of the revealed frame, inside the work area. It gets shorter while the user pulls it `inward`.
pub fn handle_frame(revealed: Rect, work: Rect, edge: Edge, size: HandleSize, inward: i32) -> Rect {
    let hidden_depth = (size.thickness * 2).max(size.drag_distance);
    let pulled = (size.thickness * 2).max((f64::from(size.length) * (1.0 - 0.55 * pull_progress(inward, size))).round() as i32);
    let deep = hidden_depth + size.thickness + inward;
    if edge.is_side() {
        let length = pulled.min(work.height);
        let top = (f64::from(revealed.top) + f64::from(revealed.height - length) / 2.0).round() as i32;
        let left = if edge == Edge::Left { work.left - hidden_depth } else { right(work) - size.thickness - inward };
        Rect { left, top: top.max(work.top).min(bottom(work) - length), width: deep, height: length }
    } else {
        let length = pulled.min(work.width);
        let left = (f64::from(revealed.left) + f64::from(revealed.width - length) / 2.0).round() as i32;
        let top = if edge == Edge::Top { work.top - hidden_depth } else { bottom(work) - size.thickness - inward };
        Rect { left: left.max(work.left).min(right(work) - length), top, width: length, height: deep }
    }
}

/// True while the pointer is on the revealed window, between it and its edge, or within `tolerance` pixels of them. Outside this area the window hides again.
pub fn in_reveal_area(pointer: (i32, i32), revealed: Rect, work: Rect, edge: Edge, tolerance: i32) -> bool {
    let (mut from, mut to) = ((revealed.left, revealed.top), (right(revealed), bottom(revealed)));
    match edge {
        Edge::Left => from.0 = work.left,
        Edge::Right => to.0 = right(work),
        Edge::Top => from.1 = work.top,
        Edge::Bottom => to.1 = bottom(work),
    }
    pointer.0 >= from.0 - tolerance && pointer.0 < to.0 + tolerance && pointer.1 >= from.1 - tolerance && pointer.1 < to.1 + tolerance
}

/// The settings of the stash, from the section `WindowStash` of the config file.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StashSettings {
    /// Extra room around a revealed window before it hides, in pixels.
    pub hover_tolerance: i32,
    /// Another window gets the focus when the active window hides, and a revealed window gets it.
    pub shift_focus: bool,
    /// A window that leaves the stash goes back to its place from before.
    pub restore_position: bool,
    /// Between a revealed window and its screen edge, in pixels.
    pub edge_offset: i32,
    /// 0: a window jumps to its place.
    pub animation_ms: u64,
    /// A wait before a parked window shows or minimizes, so it does not blink.
    pub settle_ms: u64,
    pub handle: HandleSize,
    /// A pull of a handle goes only out of the edge or only along it, by its first direction.
    pub lock_pull_axis: bool,
}

/// Why a window is revealed. It decides when the window hides again.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RevealMode {
    /// The pointer came to the handle: the window hides when the pointer leaves it.
    Hover,
    /// The window became active, for example from the taskbar: it hides when another window is active and the pointer is away.
    Activation,
    /// The user holds the handle.
    Handle,
}

/// What the stash does on the desktop. Each operating system has its own desk.
pub trait StashDesk {
    fn exists(&self, id: WindowId) -> bool;
    fn active(&self) -> Option<WindowId>;
    fn pointer(&self) -> (i32, i32);
    fn frame(&self, id: WindowId) -> Option<Rect>;
    fn is_minimized(&self, id: WindowId) -> bool;
    fn is_maximized(&self, id: WindowId) -> bool;
    fn minimize(&self, id: WindowId);
    fn maximize(&self, id: WindowId);
    /// Makes a minimized or maximized window normal again.
    fn restore(&self, id: WindowId);
    fn move_to(&self, id: WindowId, frame: Rect);
    /// Moves the window from its place to the frame in this time, in step with the screen. The call returns at the end.
    fn glide(&self, id: WindowId, frame: Rect, milliseconds: u64);
    /// The user pulls a revealed window along its edge. A desk can show a colored frame there in place of the window; `end_drag` takes it away, and the window comes with `move_to`.
    fn drag_to(&self, id: WindowId, frame: Rect) {
        self.move_to(id, frame);
    }
    fn end_drag(&self) {}
    fn border(&self, id: WindowId, frame: Rect) -> Border;
    /// All monitors, and the place of the main one in the list.
    fn screens(&self) -> (Vec<Screen>, usize);
    /// A window that the user must not see for a moment is fully transparent. False gives it its own look back.
    fn set_unseen(&self, id: WindowId, unseen: bool);
    /// Without the minimize and restore animations of the system. False gives the window its own setting back.
    fn set_still(&self, id: WindowId, still: bool);
    fn activate(&self, id: WindowId);
    /// Gives the focus to the top window that is not in `skipped`.
    fn focus_other(&self, skipped: &[WindowId]);
    /// Shows the handle of a window at this frame, or moves it there. `pulled` is 0 for a handle at rest and 1 for a handle that the user pulled out fully.
    fn show_handle(&self, id: WindowId, frame: Rect, edge: Edge, pulled: f64);
    fn drop_handle(&self, id: WindowId);
    fn sleep(&self, milliseconds: u64);
    fn now_ms(&self) -> u64;
}

/// One window in the stash.
#[derive(Clone, Debug, PartialEq)]
pub struct Stashed {
    pub window: WindowId,
    pub edge: Edge,
    pub screen: Screen,
    /// The frame from before the stash.
    pub original: Rect,
    pub was_maximized: bool,
    pub border: Border,
    pub revealed_frame: Rect,
    pub hidden_frame: Rect,
    pub revealed: bool,
    pub mode: Option<RevealMode>,
    activation_until: u64,
    restore_until: u64,
    /// The pointer is still on the handle after a hide, so the handle does not reveal the window again at once.
    quiet_handle: bool,
    /// The user minimized the window: its activation must not reveal it.
    quiet_activation: bool,
    /// The window is minimized while it is hidden, so Alt+Tab and the taskbar show it as a minimized window.
    parked: bool,
    still: bool,
    unseen: bool,
    handle: Option<Rect>,
}

/// The user holds a handle with the mouse.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Pull {
    window: WindowId,
    start: (i32, i32),
    /// The revealed frame at the press.
    base: Rect,
    was_revealed: bool,
    /// None before the first clear move. With a free pull both are true.
    goes: Option<(bool, bool)>,
    farthest: i32,
    inward: i32,
}

/// A press that moved less than this is a click, in pixels.
const CLICK_MOVE: i32 = 4;

/// The windows that wait at the screen edges.
pub struct Stash {
    pub desk: Rc<dyn StashDesk>,
    pub settings: StashSettings,
    windows: Vec<Stashed>,
    revealed: Option<WindowId>,
    last_pointer: Option<(i32, i32)>,
    last_active: Option<WindowId>,
    pull: Option<Pull>,
}

impl Stash {
    pub fn new(desk: Rc<dyn StashDesk>, settings: StashSettings) -> Stash {
        Stash { desk, settings, windows: Vec::new(), revealed: None, last_pointer: None, last_active: None, pull: None }
    }

    pub fn windows(&self) -> &[Stashed] {
        &self.windows
    }

    pub fn is_empty(&self) -> bool {
        self.windows.is_empty()
    }

    fn place(&self, id: WindowId) -> Option<usize> {
        self.windows.iter().position(|info| info.window == id)
    }

    fn set_unseen(&mut self, place: usize, unseen: bool) {
        if self.windows[place].unseen != unseen {
            self.desk.set_unseen(self.windows[place].window, unseen);
            self.windows[place].unseen = unseen;
        }
    }

    fn set_still(&mut self, place: usize, still: bool) {
        if self.windows[place].still != still {
            self.desk.set_still(self.windows[place].window, still);
            self.windows[place].still = still;
        }
    }

    fn show_handle(&mut self, place: usize) {
        self.show_pulled_handle(place, 0);
    }

    fn show_pulled_handle(&mut self, place: usize, inward: i32) {
        let info = &self.windows[place];
        let frame = handle_frame(info.revealed_frame, info.screen.work, info.edge, self.settings.handle, inward);
        self.desk.show_handle(info.window, frame, info.edge, pull_progress(inward, self.settings.handle));
        self.windows[place].handle = Some(frame);
    }

    fn set_revealed_frame(&mut self, place: usize, frame: Rect, screen: Option<Screen>) {
        let info = &mut self.windows[place];
        if let Some(screen) = screen {
            info.screen = screen;
        }
        info.revealed_frame = frame;
        info.hidden_frame = hidden_frame(frame, info.screen.work, info.edge);
    }

    /// Moves the window to a frame, with the animation of the settings.
    fn glide(&self, id: WindowId, frame: Rect) {
        match self.desk.frame(id) {
            Some(start) if start != frame && self.settings.animation_ms > 0 => self.desk.glide(id, frame, self.settings.animation_ms),
            Some(_) => self.desk.move_to(id, frame),
            None => {}
        }
    }

    /// A parked window becomes a normal window at `frame`. Returns true when it was parked or minimized.
    fn unpark(&mut self, place: usize, frame: Rect) -> bool {
        let id = self.windows[place].window;
        let (was_parked, is_minimized) = (self.windows[place].parked, self.desk.is_minimized(id));
        if was_parked || is_minimized {
            self.desk.move_to(id, frame);
            if is_minimized {
                self.desk.restore(id);
            }
            self.desk.move_to(id, frame);
        }
        self.windows[place].parked = false;
        was_parked || is_minimized
    }

    /// The window comes back from its parking place to `start`, unseen until it is there.
    fn prepare(&mut self, place: usize, start: Rect) -> bool {
        let id = self.windows[place].window;
        if self.windows[place].parked || self.desk.is_minimized(id) {
            self.set_unseen(place, true);
        }
        let restored = self.unpark(place, start);
        self.desk.move_to(id, start);
        if restored && self.settings.settle_ms > 0 {
            self.desk.sleep(self.settings.settle_ms);
        }
        self.set_unseen(place, false);
        restored
    }

    /// The hidden window is minimized at its revealed frame, without the animation of the system. A window that does not minimize stays beyond the edge.
    fn park(&mut self, place: usize) {
        let (id, revealed, hidden) = (self.windows[place].window, self.windows[place].revealed_frame, self.windows[place].hidden_frame);
        if !self.desk.exists(id) {
            return;
        }
        self.set_unseen(place, true);
        self.unpark(place, revealed);
        self.desk.move_to(id, revealed);
        if self.settings.settle_ms > 0 {
            self.desk.sleep(self.settings.settle_ms);
        }
        self.set_still(place, true);
        self.desk.minimize(id);
        self.windows[place].parked = self.desk.is_minimized(id);
        if !self.windows[place].parked {
            self.desk.move_to(id, hidden);
            self.set_still(place, false);
        }
        self.set_unseen(place, false);
    }

    fn mark_hidden(&mut self, place: usize) {
        let info = &mut self.windows[place];
        (info.revealed, info.mode, info.activation_until, info.restore_until) = (false, None, 0, 0);
        if self.revealed == Some(info.window) {
            self.revealed = None;
        }
    }

    fn apply(&mut self, place: usize) {
        if self.windows[place].revealed {
            self.desk.move_to(self.windows[place].window, self.windows[place].revealed_frame);
        } else {
            self.park(place);
        }
        self.show_handle(place);
    }

    /// The window goes beyond its edge. `shift_focus`: another window gets the focus when this one has it.
    pub fn hide(&mut self, id: WindowId, shift_focus: bool) -> bool {
        let Some(place) = self.place(id).filter(|_| self.desk.exists(id)) else {
            self.unstash(id, false);
            return false;
        };
        if shift_focus && self.settings.shift_focus && self.desk.active() == Some(id) {
            let skipped: Vec<WindowId> = self.windows.iter().map(|info| info.window).collect();
            self.desk.focus_other(&skipped);
        }
        self.glide(id, self.windows[place].hidden_frame);
        self.mark_hidden(place);
        self.apply(place);
        let pointer = self.desk.pointer();
        self.windows[place].quiet_handle = self.windows[place].handle.is_some_and(|frame| pointer.0 >= frame.left && pointer.0 < right(frame) && pointer.1 >= frame.top && pointer.1 < bottom(frame));
        true
    }

    /// The window comes back from beyond its edge.
    pub fn reveal(&mut self, id: WindowId, mode: RevealMode) -> bool {
        let Some(place) = self.place(id).filter(|_| self.desk.exists(id)) else {
            self.unstash(id, false);
            return false;
        };
        if let Some(other) = self.revealed.filter(|other| *other != id) {
            self.hide(other, false);
        }
        let Some(place) = self.place(id).or(Some(place)).filter(|place| self.windows.get(*place).is_some_and(|info| info.window == id)) else { return false };
        let was_parked = self.windows[place].parked || self.desk.is_minimized(id);
        let restored = if mode == RevealMode::Activation && was_parked {
            // The system restores the window itself, at its revealed frame. After a hotkey the stash asks for it.
            if self.desk.is_minimized(id) {
                self.desk.restore(id);
            }
            self.windows[place].parked = false;
            self.set_unseen(place, false);
            true
        } else {
            let restored = self.prepare(place, self.windows[place].hidden_frame);
            self.glide(id, self.windows[place].revealed_frame);
            restored
        };
        self.set_still(place, false);
        let now = self.desk.now_ms();
        let info = &mut self.windows[place];
        (info.revealed, info.mode, info.quiet_activation) = (true, Some(mode), false);
        info.restore_until = if restored { now + 300 } else { 0 };
        info.activation_until = if mode == RevealMode::Activation { now + (self.settings.animation_ms + 250).max(500) } else { 0 };
        self.revealed = Some(id);
        self.show_handle(place);
        if self.settings.shift_focus {
            self.desk.activate(id);
        }
        true
    }

    /// Takes the window out of the stash. `restore`: the window comes back to the screen; false for a closed window.
    pub fn unstash(&mut self, id: WindowId, restore: bool) -> bool {
        self.unstash_from(id, restore, false)
    }

    /// `is_on_screen`: the window is at its revealed place now, so it does not come from beyond the edge.
    fn unstash_from(&mut self, id: WindowId, restore: bool, is_on_screen: bool) -> bool {
        let Some(place) = self.place(id) else { return false };
        self.desk.drop_handle(id);
        if restore && self.desk.exists(id) {
            if is_on_screen {
                self.set_unseen(place, false);
            } else {
                self.prepare(place, self.windows[place].hidden_frame);
            }
            let info = &self.windows[place];
            self.glide(id, if self.settings.restore_position { info.original } else { info.revealed_frame });
            if self.windows[place].was_maximized {
                self.desk.maximize(id);
            }
            self.set_still(place, false);
        }
        self.windows.remove(place);
        if self.revealed == Some(id) {
            self.revealed = None;
        }
        true
    }

    /// Windows of the same edge whose handle would be at the same place leave the stash.
    fn make_room(&mut self, id: WindowId, edge: Edge, screen: Screen, hidden: Rect) {
        let overlapping: Vec<WindowId> = self.windows.iter().filter(|info| info.window != id && info.edge == edge && info.screen.index == screen.index && overlap_along_edge(hidden, info.hidden_frame, edge)).map(|info| info.window).collect();
        for other in overlapping {
            self.unstash(other, true);
        }
    }

    /// Puts the window at an edge and hides it. A window that is there already hides or comes back; a window of another edge changes its edge. None is the active window.
    pub fn stash(&mut self, id: Option<WindowId>, edge: Edge) -> Result<bool, String> {
        let Some(id) = id.or_else(|| self.desk.active()).filter(|id| self.desk.exists(*id)) else { return Ok(false) };
        let (screens, primary) = self.desk.screens();
        if let Some(place) = self.place(id) {
            if self.windows[place].edge == edge {
                return Ok(if self.windows[place].revealed { self.hide(id, true) } else { self.reveal(id, RevealMode::Activation) });
            }
            let info = &self.windows[place];
            let current = Some(info.revealed).filter(|revealed| *revealed && !self.desk.is_minimized(id)).and_then(|_| self.desk.frame(id)).unwrap_or(info.revealed_frame);
            let Some(now_on) = screen_of(current, &screens, primary) else { return Ok(false) };
            let target = screen_for_edge(now_on, edge, &screens);
            let border = info.border;
            self.windows[place].edge = edge;
            self.set_revealed_frame(place, revealed_frame(current, target.work, edge, border, self.settings.edge_offset), Some(target));
            self.make_room(id, edge, target, self.windows[place].hidden_frame);
            let Some(place) = self.place(id) else { return Ok(false) };
            if self.windows[place].revealed {
                self.hide(id, true);
            } else {
                self.apply(place);
            }
            return Ok(true);
        }
        if self.desk.is_minimized(id) {
            return Err("a minimized window cannot wait at a screen edge".to_string());
        }
        let was_maximized = self.desk.is_maximized(id);
        if was_maximized {
            self.desk.restore(id);
        }
        let Some(original) = self.desk.frame(id) else { return Ok(false) };
        let Some(now_on) = screen_of(original, &screens, primary) else { return Ok(false) };
        let screen = screen_for_edge(now_on, edge, &screens);
        let border = self.desk.border(id, original);
        let revealed = if was_maximized {
            // It was as large as the work area, and it is again when the user sees it.
            Rect { left: screen.work.left - border.left, top: screen.work.top - border.top, width: screen.work.width + border.left + border.right, height: screen.work.height + border.top + border.bottom }
        } else {
            revealed_frame(original, screen.work, edge, border, self.settings.edge_offset)
        };
        let hidden = hidden_frame(revealed, screen.work, edge);
        self.make_room(id, edge, screen, hidden);
        self.windows.push(Stashed { window: id, edge, screen, original, was_maximized, border, revealed_frame: revealed, hidden_frame: hidden, revealed: true, mode: None, activation_until: 0, restore_until: 0, quiet_handle: false, quiet_activation: false, parked: false, still: false, unseen: false, handle: None });
        self.hide(id, true);
        Ok(true)
    }

    /// Gives a window back: this one, else the revealed one, else the only one. None is the active window.
    pub fn unstash_window(&mut self, id: Option<WindowId>) -> bool {
        let wanted = id.or_else(|| self.desk.active()).filter(|id| self.place(*id).is_some());
        let only = (self.windows.len() == 1).then(|| self.windows[0].window);
        match wanted.or(self.revealed).or(only) {
            Some(id) => self.unstash(id, true),
            None => false,
        }
    }

    /// The stashed window under a point: a hidden one by its handle, and with `with_revealed` a revealed one by its frame.
    pub fn window_at(&self, point: (i32, i32), with_revealed: bool) -> Option<WindowId> {
        let is_in = |frame: Rect| point.0 >= frame.left && point.0 < right(frame) && point.1 >= frame.top && point.1 < bottom(frame);
        let by_handle = self.windows.iter().find(|info| !info.revealed && !info.quiet_handle && info.handle.is_some_and(is_in));
        by_handle.or_else(|| self.windows.iter().find(|info| with_revealed && info.revealed && is_in(info.revealed_frame))).map(|info| info.window)
    }

    pub fn unstash_hovered(&mut self) -> bool {
        match self.window_at(self.desk.pointer(), true) {
            Some(id) => self.unstash(id, true),
            None => false,
        }
    }

    /// Every window comes back, for example at the end of the program.
    pub fn restore_all(&mut self) {
        for id in self.windows.iter().map(|info| info.window).collect::<Vec<_>>() {
            self.unstash(id, true);
        }
    }

    pub fn is_pulling(&self) -> bool {
        self.pull.is_some()
    }

    /// The user pressed the handle of a window. Until `release` the caller tells each move of the pointer with `pull_to`, and does not call `poll`.
    pub fn press(&mut self, id: WindowId, pointer: (i32, i32)) -> bool {
        let Some(place) = self.place(id).filter(|_| self.pull.is_none()) else { return false };
        let mut was_revealed = self.windows[place].revealed;
        if was_revealed && self.desk.is_minimized(id) {
            was_revealed = false;
            self.mark_hidden(place);
            self.windows[place].parked = true;
        }
        let Some(base) = (if was_revealed { self.desk.frame(id) } else { Some(self.windows[place].revealed_frame) }) else { return false };
        self.set_revealed_frame(place, base, None);
        self.pull = Some(Pull { window: id, start: pointer, base, was_revealed, goes: None, farthest: 0, inward: 0 });
        true
    }

    /// A pull out of the edge makes the handle shorter and paler; a pull along the edge moves the window and its handle along it.
    pub fn pull_to(&mut self, pointer: (i32, i32)) {
        let Some(mut pull) = self.pull else { return };
        let Some(place) = self.place(pull.window) else { return };
        let (edge, work) = (self.windows[place].edge, self.windows[place].screen.work);
        let (moved_x, moved_y) = (pointer.0 - pull.start.0, pointer.1 - pull.start.1);
        pull.farthest = pull.farthest.max(moved_x.abs()).max(moved_y.abs());
        let along = if edge.is_side() { moved_y } else { moved_x };
        let inward = match edge {
            Edge::Left => moved_x,
            Edge::Right => -moved_x,
            Edge::Top => moved_y,
            Edge::Bottom => -moved_y,
        }
        .max(0);
        if !self.settings.lock_pull_axis {
            pull.goes = Some((true, true));
        } else if pull.goes.is_none() && pull.farthest > CLICK_MOVE {
            let is_inward = f64::from(inward) > f64::from(along.abs()) * 1.15;
            pull.goes = Some((is_inward, !is_inward));
        }
        let (goes_inward, goes_along) = pull.goes.unwrap_or((false, false));
        let mut moved = pull.base;
        if goes_along && edge.is_side() {
            moved.top = (moved.top + along).min(bottom(work) - moved.height).max(work.top);
        } else if goes_along {
            moved.left = (moved.left + along).min(right(work) - moved.width).max(work.left);
        }
        self.set_revealed_frame(place, moved, None);
        pull.inward = if goes_inward { inward.min(self.settings.handle.drag_distance.max(1)) } else { 0 };
        if goes_along && pull.was_revealed {
            self.desk.drag_to(pull.window, moved);
        }
        self.show_pulled_handle(place, pull.inward);
        self.pull = Some(pull);
    }

    /// The end of a press: a full pull gives the window back, a click shows or hides it, and a pull along the edge keeps the new place.
    pub fn release(&mut self) {
        let Some(pull) = self.pull.take() else { return };
        self.desk.end_drag();
        let Some(place) = self.place(pull.window) else { return };
        let id = pull.window;
        if pull.inward >= self.settings.handle.drag_distance.max(1) {
            self.unstash_from(id, true, pull.was_revealed);
        } else if pull.farthest <= CLICK_MOVE {
            self.set_revealed_frame(place, pull.base, None);
            if pull.was_revealed {
                self.hide(id, true);
                if let Some(place) = self.place(id) {
                    self.windows[place].quiet_handle = true;
                }
            } else {
                self.windows[place].quiet_handle = false;
                self.reveal(id, RevealMode::Handle);
            }
        } else {
            let (goes_along, info) = (pull.goes.is_some_and(|goes| goes.1), self.windows[place].clone());
            if goes_along {
                self.make_room(id, info.edge, info.screen, info.hidden_frame);
            }
            let Some(place) = self.place(id) else { return };
            if pull.was_revealed {
                self.desk.move_to(id, info.revealed_frame);
            } else if goes_along {
                self.park(place);
            }
            self.show_handle(place);
        }
    }

    /// The monitors changed: each window goes to the edge of a monitor that is there now.
    pub fn on_screens_changed(&mut self) {
        let (screens, primary) = self.desk.screens();
        let ids: Vec<WindowId> = self.windows.iter().map(|info| info.window).filter(|id| self.desk.exists(*id)).collect();
        for id in &ids {
            let Some(place) = self.place(*id) else { continue };
            let info = self.windows[place].clone();
            if let Some(screen) = screen_of(info.original, &screens, primary) {
                self.windows[place].original = clamped(info.original, screen.work);
            }
            let Some(now_on) = screen_of(info.revealed_frame, &screens, primary) else { continue };
            let target = screen_for_edge(now_on, info.edge, &screens);
            self.set_revealed_frame(place, revealed_frame(info.revealed_frame, target.work, info.edge, info.border, self.settings.edge_offset), Some(target));
            self.apply(place);
        }
        for id in ids {
            if let Some(info) = self.place(id).map(|place| self.windows[place].clone()) {
                self.make_room(id, info.edge, info.screen, info.hidden_frame);
            }
        }
    }

    /// The user moved or minimized the revealed window.
    fn follow_revealed(&mut self, id: WindowId) {
        let Some(place) = self.place(id).filter(|place| self.windows[*place].revealed) else { return };
        if self.desk.is_minimized(id) {
            self.mark_hidden(place);
            (self.windows[place].quiet_activation, self.windows[place].parked) = (true, true);
            self.set_still(place, true);
            self.show_handle(place);
            return;
        }
        let Some(current) = self.desk.frame(id).filter(|frame| *frame != self.windows[place].revealed_frame) else { return };
        let (screens, primary) = self.desk.screens();
        self.windows[place].border = self.desk.border(id, current);
        self.set_revealed_frame(place, current, screen_of(current, &screens, primary));
        self.show_handle(place);
    }

    /// Looks at the pointer and the active window, some times each second while windows wait: a handle under the pointer reveals its window, and a revealed window hides when the pointer leaves it.
    pub fn poll(&mut self) {
        for id in self.windows.iter().map(|info| info.window).filter(|id| !self.desk.exists(*id)).collect::<Vec<_>>() {
            self.unstash(id, false);
        }
        if self.windows.is_empty() {
            return;
        }
        let (pointer, active) = (self.desk.pointer(), self.desk.active());
        let (pointer_moved, active_changed) = (self.last_pointer != Some(pointer), self.last_active != active);
        (self.last_pointer, self.last_active) = (Some(pointer), active);
        let is_in = |frame: Rect| pointer.0 >= frame.left && pointer.0 < right(frame) && pointer.1 >= frame.top && pointer.1 < bottom(frame);
        for info in &mut self.windows {
            if info.quiet_handle && !info.handle.is_some_and(is_in) {
                info.quiet_handle = false;
            }
            if info.quiet_activation && active.is_some_and(|active| active != info.window) {
                info.quiet_activation = false;
            }
        }
        // A hidden window that became active, for example from the taskbar, comes to the screen.
        if let Some(info) = active.and_then(|active| self.place(active)).map(|place| &self.windows[place]).filter(|info| !info.revealed) {
            if !info.quiet_activation && !self.desk.is_minimized(info.window) {
                self.reveal(info.window, RevealMode::Activation);
                return;
            }
        }
        if let Some(revealed) = self.revealed {
            self.follow_revealed(revealed);
        }
        if pointer_moved {
            if let Some(hovered) = self.window_at(pointer, false) {
                self.reveal(hovered, RevealMode::Hover);
                return;
            }
        }
        let Some(info) = self.revealed.and_then(|id| self.place(id)).map(|place| &self.windows[place]) else { return };
        let (id, now) = (info.window, self.desk.now_ms());
        let is_outside = !in_reveal_area(pointer, info.revealed_frame, info.screen.work, info.edge, self.settings.hover_tolerance);
        match info.mode {
            Some(RevealMode::Handle) => {}
            Some(RevealMode::Activation) => {
                if active.is_some_and(|active| active != id) && is_outside && now >= info.activation_until && (active_changed || pointer_moved) {
                    self.hide(id, false);
                }
            }
            _ => {
                if is_outside && now >= info.restore_until && (pointer_moved || active_changed) {
                    self.hide(id, active == Some(id));
                }
            }
        }
    }
}

/// What an action asks from the stash. The stash works on its own thread, so an action only sends the wish.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StashCommand {
    /// The active window goes to this edge.
    Stash(Edge),
    Unstash,
    UnstashHovered,
    RestoreAll,
}

/// The actions of the stash. A backend gives the function that sends a command.
pub struct StashModule {
    pub send: Rc<dyn Fn(StashCommand)>,
}

impl Module for StashModule {
    fn id(&self) -> &'static str {
        "WindowStash"
    }

    fn actions(&self) -> Vec<Action> {
        let action = |name: &'static str, description: &'static str, command: StashCommand| {
            let send = self.send.clone();
            Action {
                name,
                description,
                params: vec![],
                handler: Box::new(move |_| {
                    send(command);
                    Ok(true)
                }),
            }
        };
        vec![
            action("StashWindowLeft", "Hide the active window at the left screen edge", StashCommand::Stash(Edge::Left)),
            action("StashWindowRight", "Hide the active window at the right screen edge", StashCommand::Stash(Edge::Right)),
            action("StashWindowTop", "Hide the active window at the top screen edge", StashCommand::Stash(Edge::Top)),
            action("StashWindowBottom", "Hide the active window at the bottom screen edge", StashCommand::Stash(Edge::Bottom)),
            action("UnstashWindow", "Give the active, shown or only stashed window back", StashCommand::Unstash),
            action("UnstashHoveredWindow", "Give the stashed window under the pointer back", StashCommand::UnstashHovered),
            action("RestoreAllStashedWindows", "Give all stashed windows back", StashCommand::RestoreAll),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::{Cell, RefCell};
    use std::collections::HashMap;

    fn rect(left: i32, top: i32, width: i32, height: i32) -> Rect {
        Rect { left, top, width, height }
    }

    const WORK: Rect = Rect { left: 0, top: 0, width: 1920, height: 1040 };
    const BORDER: Border = Border { left: 7, top: 0, right: 7, bottom: 7 };
    const SIZE: HandleSize = HandleSize { thickness: 14, length: 72, drag_distance: 120 };

    fn screens() -> Vec<Screen> {
        vec![Screen { index: 1, work: WORK, full: rect(0, 0, 1920, 1080) }, Screen { index: 2, work: rect(1920, 0, 1280, 984), full: rect(1920, 0, 1280, 1024) }, Screen { index: 3, work: rect(0, -1080, 1920, 1080), full: rect(0, -1080, 1920, 1080) }]
    }

    /// A desktop with one window per number. It writes down what the stash does.
    #[derive(Default)]
    struct FakeDesk {
        frames: RefCell<HashMap<WindowId, Rect>>,
        minimized: RefCell<Vec<WindowId>>,
        maximized: RefCell<Vec<WindowId>>,
        active: Cell<Option<WindowId>>,
        pointer: Cell<(i32, i32)>,
        now: Cell<u64>,
        handles: RefCell<HashMap<WindowId, (Rect, f64)>>,
        done: RefCell<Vec<String>>,
    }

    impl StashDesk for FakeDesk {
        fn exists(&self, id: WindowId) -> bool {
            self.frames.borrow().contains_key(&id)
        }
        fn active(&self) -> Option<WindowId> {
            self.active.get()
        }
        fn pointer(&self) -> (i32, i32) {
            self.pointer.get()
        }
        fn frame(&self, id: WindowId) -> Option<Rect> {
            self.frames.borrow().get(&id).copied()
        }
        fn is_minimized(&self, id: WindowId) -> bool {
            self.minimized.borrow().contains(&id)
        }
        fn is_maximized(&self, id: WindowId) -> bool {
            self.maximized.borrow().contains(&id)
        }
        fn minimize(&self, id: WindowId) {
            self.minimized.borrow_mut().push(id);
        }
        fn maximize(&self, id: WindowId) {
            self.maximized.borrow_mut().push(id);
        }
        fn restore(&self, id: WindowId) {
            self.minimized.borrow_mut().retain(|other| *other != id);
            self.maximized.borrow_mut().retain(|other| *other != id);
        }
        fn move_to(&self, id: WindowId, frame: Rect) {
            self.frames.borrow_mut().insert(id, frame);
        }
        fn glide(&self, id: WindowId, frame: Rect, _milliseconds: u64) {
            self.done.borrow_mut().push(format!("glide {id}"));
            self.frames.borrow_mut().insert(id, frame);
        }
        fn drag_to(&self, id: WindowId, frame: Rect) {
            self.done.borrow_mut().push(format!("drag {id} {}", frame.top));
        }
        fn end_drag(&self) {
            self.done.borrow_mut().push("end drag".to_string());
        }
        fn border(&self, _id: WindowId, _frame: Rect) -> Border {
            BORDER
        }
        fn screens(&self) -> (Vec<Screen>, usize) {
            (screens(), 0)
        }
        fn set_unseen(&self, _id: WindowId, _unseen: bool) {}
        fn set_still(&self, _id: WindowId, _still: bool) {}
        fn activate(&self, id: WindowId) {
            self.active.set(Some(id));
        }
        fn focus_other(&self, skipped: &[WindowId]) {
            self.active.set(self.frames.borrow().keys().copied().filter(|id| !skipped.contains(id)).min());
        }
        fn show_handle(&self, id: WindowId, frame: Rect, _edge: Edge, pulled: f64) {
            self.handles.borrow_mut().insert(id, (frame, pulled));
        }
        fn drop_handle(&self, id: WindowId) {
            self.handles.borrow_mut().remove(&id);
        }
        fn sleep(&self, milliseconds: u64) {
            self.now.set(self.now.get() + milliseconds);
        }
        fn now_ms(&self) -> u64 {
            self.now.get()
        }
    }

    const SETTINGS: StashSettings = StashSettings { hover_tolerance: 15, shift_focus: true, restore_position: false, edge_offset: 0, animation_ms: 180, settle_ms: 200, handle: SIZE, lock_pull_axis: true };

    fn stash_with(windows: &[(WindowId, Rect)]) -> (Rc<FakeDesk>, Stash) {
        let desk = Rc::new(FakeDesk::default());
        desk.frames.borrow_mut().extend(windows.iter().copied());
        desk.active.set(windows.first().map(|window| window.0));
        (desk.clone(), Stash::new(desk, SETTINGS))
    }

    #[test]
    fn a_stashed_window_hides_and_comes_back_by_its_handle() {
        let (desk, mut stash) = stash_with(&[(1, rect(400, 200, 814, 607)), (2, rect(0, 0, 500, 500))]);
        desk.pointer.set((900, 500));
        assert_eq!(stash.stash(None, Edge::Left), Ok(true));
        let info = stash.windows()[0].clone();
        assert_eq!((info.revealed_frame, info.hidden_frame, info.revealed), (rect(-7, 200, 814, 607), rect(-814, 200, 814, 607), false));
        // The hidden window is minimized, another window has the focus, and the handle is at the edge.
        assert!(desk.is_minimized(1) && desk.active() == Some(2));
        assert_eq!(desk.handles.borrow().get(&1), Some(&(rect(-120, 468, 134, 72), 0.0)));
        stash.poll();
        assert!(!stash.windows()[0].revealed);
        // The pointer comes to the handle: the window comes back and gets the focus.
        desk.pointer.set((5, 500));
        stash.poll();
        assert!(stash.windows()[0].revealed && !desk.is_minimized(1) && desk.active() == Some(1));
        assert_eq!(desk.frame(1), Some(rect(-7, 200, 814, 607)));
        // The pointer is on the window: it stays. A moment after the restore the pointer may also be outside.
        desk.pointer.set((400, 500));
        stash.poll();
        desk.pointer.set((1200, 500));
        stash.poll();
        assert!(stash.windows()[0].revealed);
        // Later the pointer leaves the window and its tolerance: it hides again.
        desk.now.set(desk.now.get() + 400);
        desk.pointer.set((1201, 500));
        stash.poll();
        assert!(!stash.windows()[0].revealed && desk.is_minimized(1) && desk.active() == Some(2));
        // The same action again shows the window, and once more hides it.
        assert_eq!(stash.stash(Some(1), Edge::Left), Ok(true));
        assert!(stash.windows()[0].revealed);
        assert_eq!(stash.stash(Some(1), Edge::Left), Ok(true));
        assert!(!stash.windows()[0].revealed);
        // The window leaves the stash at its revealed place.
        assert!(stash.unstash_window(None));
        assert!(stash.is_empty() && desk.handles.borrow().is_empty() && !desk.is_minimized(1));
        assert_eq!(desk.frame(1), Some(rect(-7, 200, 814, 607)));
    }

    #[test]
    fn a_window_from_the_taskbar_stays_until_another_window_is_active() {
        let (desk, mut stash) = stash_with(&[(1, rect(400, 200, 814, 607)), (2, rect(0, 0, 500, 500))]);
        stash.stash(Some(1), Edge::Left).unwrap();
        stash.poll();
        // The user clicks the window in the taskbar: the system restores and activates it.
        desk.restore(1);
        desk.active.set(Some(1));
        stash.poll();
        assert_eq!((stash.windows()[0].revealed, stash.windows()[0].mode), (true, Some(RevealMode::Activation)));
        // The pointer is far away, but the window is active: it stays.
        desk.now.set(desk.now.get() + 1000);
        desk.pointer.set((1500, 900));
        stash.poll();
        assert!(stash.windows()[0].revealed);
        desk.active.set(Some(2));
        stash.poll();
        assert!(!stash.windows()[0].revealed);
        // The user minimizes a revealed window: its handle stays, and its activation alone does not reveal it.
        stash.reveal(1, RevealMode::Hover);
        desk.minimize(1);
        stash.poll();
        assert!(!stash.windows()[0].revealed && desk.handles.borrow().contains_key(&1));
        // A closed window leaves the stash.
        desk.frames.borrow_mut().remove(&1);
        stash.poll();
        assert!(stash.is_empty() && desk.handles.borrow().is_empty());
    }

    #[test]
    fn a_handle_is_a_button_and_a_grip() {
        let (desk, mut stash) = stash_with(&[(1, rect(400, 200, 814, 607)), (2, rect(0, 0, 500, 500))]);
        stash.stash(Some(1), Edge::Left).unwrap();
        // A click shows the window, and it stays while the pointer is away. A second click hides it.
        assert!(stash.press(1, (5, 500)) && stash.is_pulling());
        stash.pull_to((6, 501));
        stash.release();
        assert_eq!((stash.windows()[0].revealed, stash.windows()[0].mode), (true, Some(RevealMode::Handle)));
        desk.now.set(5000);
        desk.pointer.set((1500, 900));
        stash.poll();
        assert!(stash.windows()[0].revealed);
        stash.press(1, (5, 500));
        stash.release();
        assert!(!stash.windows()[0].revealed && desk.is_minimized(1));
        // A pull along the edge moves the hidden window and its handle down, not out of the work area.
        stash.press(1, (5, 500));
        stash.pull_to((7, 600));
        assert_eq!((stash.windows()[0].revealed_frame.top, desk.handles.borrow()[&1].0.top), (300, 568));
        stash.pull_to((90, 2000));
        stash.release();
        assert_eq!((stash.windows()[0].revealed_frame.top, desk.handles.borrow()[&1].1), (1040 - 607, 0.0));
        assert!(desk.is_minimized(1));
        // A pull out of the edge: the handle gets shorter. At the full distance the window comes back.
        stash.press(1, (5, 700));
        stash.pull_to((65, 705));
        assert_eq!(desk.handles.borrow()[&1].1, 0.5);
        stash.release();
        assert_eq!(stash.windows().len(), 1);
        stash.press(1, (5, 700));
        stash.pull_to((300, 705));
        stash.release();
        assert!(stash.is_empty() && !desk.is_minimized(1));
        assert_eq!(desk.frame(1), Some(rect(-7, 433, 814, 607)));
    }

    #[test]
    fn a_revealed_window_gets_its_new_place_at_the_end_of_a_pull() {
        let (desk, mut stash) = stash_with(&[(1, rect(400, 200, 814, 607)), (2, rect(0, 0, 500, 500))]);
        stash.stash(Some(1), Edge::Left).unwrap();
        stash.reveal(1, RevealMode::Handle);
        desk.done.borrow_mut().clear();
        stash.press(1, (5, 500));
        stash.pull_to((7, 600));
        assert_eq!(desk.frame(1), Some(rect(-7, 200, 814, 607)), "the desk shows only a frame");
        stash.release();
        assert_eq!((desk.frame(1), stash.windows()[0].revealed), (Some(rect(-7, 300, 814, 607)), true));
        assert_eq!(*desk.done.borrow(), ["drag 1 300", "end drag"]);
    }

    #[test]
    fn windows_share_an_edge_only_at_different_places() {
        let (desk, mut stash) = stash_with(&[(1, rect(400, 100, 800, 300)), (2, rect(300, 500, 800, 300)), (3, rect(500, 300, 800, 300)), (4, rect(100, 100, 1920, 1040))]);
        stash.stash(Some(1), Edge::Left).unwrap();
        stash.stash(Some(2), Edge::Left).unwrap();
        assert_eq!(stash.windows().len(), 2);
        // The third one overlaps both along the edge: they leave the stash.
        stash.stash(Some(3), Edge::Left).unwrap();
        assert_eq!(stash.windows().iter().map(|info| info.window).collect::<Vec<_>>(), [3]);
        assert!(!desk.is_minimized(1) && !desk.is_minimized(2));
        // The window changes its edge: to the top edge of the monitor above.
        stash.stash(Some(3), Edge::Top).unwrap();
        assert_eq!((stash.windows()[0].edge, stash.windows()[0].screen.index, stash.windows()[0].revealed_frame.top), (Edge::Top, 3, -1080));
        // A maximized window is as large as the work area when the user sees it, and maximized again after the stash.
        desk.maximized.borrow_mut().push(4);
        stash.stash(Some(4), Edge::Bottom).unwrap();
        let info = stash.windows().iter().find(|info| info.window == 4).cloned().unwrap();
        assert_eq!(info.revealed_frame, rect(-7, 0, 1934, 1047));
        stash.restore_all();
        assert!(stash.is_empty() && desk.is_maximized(4));
        desk.minimize(2);
        assert!(stash.stash(Some(2), Edge::Left).unwrap_err().contains("minimized"));
        assert_eq!(stash.stash(Some(99), Edge::Left), Ok(false));
    }

    #[test]
    fn a_window_waits_at_its_edge_and_hides_beyond_it() {
        let frame = rect(400, 200, 814, 607);
        assert_eq!(revealed_frame(frame, WORK, Edge::Left, BORDER, 0), rect(-7, 200, 814, 607));
        assert_eq!(revealed_frame(frame, WORK, Edge::Right, BORDER, 10), rect(1103, 200, 814, 607));
        assert_eq!(revealed_frame(frame, WORK, Edge::Top, BORDER, 5), rect(400, 5, 814, 607));
        assert_eq!(revealed_frame(frame, WORK, Edge::Bottom, BORDER, 0), rect(400, 440, 814, 607));
        // A window larger than the work area gets its size, and an offset that has no room is smaller.
        assert_eq!(revealed_frame(rect(-50, -50, 3000, 500), WORK, Edge::Left, Border::default(), 40), rect(0, 0, 1920, 500));
        let revealed = revealed_frame(frame, WORK, Edge::Right, BORDER, 0);
        assert_eq!(hidden_frame(revealed, WORK, Edge::Right), rect(1920, 200, 814, 607));
        assert_eq!(hidden_frame(rect(-7, 200, 814, 607), WORK, Edge::Left), rect(-814, 200, 814, 607));
        assert_eq!(hidden_frame(rect(400, 0, 814, 607), WORK, Edge::Top).top, -607);
        assert!(overlap_along_edge(rect(0, 100, 10, 300), rect(0, 399, 10, 50), Edge::Left) && !overlap_along_edge(rect(0, 100, 10, 300), rect(0, 400, 10, 50), Edge::Right));
        assert!(overlap_along_edge(rect(100, 0, 300, 10), rect(350, 0, 300, 10), Edge::Top));
    }

    #[test]
    fn the_edge_is_on_the_last_monitor_in_its_direction() {
        let screens = screens();
        assert_eq!(screen_of(rect(100, 100, 800, 600), &screens, 0).map(|screen| screen.index), Some(1));
        assert_eq!(screen_of(rect(1700, 100, 800, 600), &screens, 0).map(|screen| screen.index), Some(2));
        // Outside every monitor: the nearest one.
        assert_eq!(screen_of(rect(5000, 100, 800, 600), &screens, 0).map(|screen| screen.index), Some(2));
        assert_eq!(screen_for_edge(screens[0], Edge::Right, &screens).index, 2);
        assert_eq!(screen_for_edge(screens[0], Edge::Left, &screens).index, 1);
        assert_eq!(screen_for_edge(screens[0], Edge::Top, &screens).index, 3);
        // The monitor above is not beside the right monitor.
        assert_eq!(screen_for_edge(screens[2], Edge::Right, &screens).index, 3);
        assert_eq!(screen_of(rect(0, 0, 10, 10), &[], 0), None);
    }

    #[test]
    fn the_handle_is_at_the_edge_beside_its_window() {
        let revealed = rect(1103, 200, 814, 607);
        // A tab of 14 pixels at the right edge, 72 long, at the middle of the window. 120 more pixels are beyond the edge.
        assert_eq!(handle_frame(revealed, WORK, Edge::Right, SIZE, 0), rect(1906, 468, 134, 72));
        assert_eq!(handle_frame(rect(-7, 200, 814, 607), WORK, Edge::Left, SIZE, 0), rect(-120, 468, 134, 72));
        // Pulled half the way: it comes inward and gets shorter.
        assert_eq!(handle_frame(revealed, WORK, Edge::Right, SIZE, 60), rect(1846, 478, 194, 52));
        assert_eq!(handle_frame(rect(400, 440, 814, 607), WORK, Edge::Bottom, SIZE, 0), rect(771, 1026, 72, 134));
        // The handle stays inside the work area.
        assert_eq!(handle_frame(rect(-7, -300, 814, 320), WORK, Edge::Left, SIZE, 0).top, 0);
        assert_eq!((pull_progress(60, SIZE), pull_progress(500, SIZE), pull_progress(-5, SIZE)), (0.5, 1.0, 0.0));
    }

    #[test]
    fn the_window_stays_while_the_pointer_is_between_it_and_its_edge() {
        let revealed = rect(1093, 200, 814, 607);
        assert!(in_reveal_area((1500, 500), revealed, WORK, Edge::Right, 15));
        // The gap between the window and its edge counts too.
        assert!(in_reveal_area((1915, 500), revealed, WORK, Edge::Right, 15));
        assert!(in_reveal_area((1080, 190), revealed, WORK, Edge::Right, 15));
        assert!(!in_reveal_area((1070, 500), revealed, WORK, Edge::Right, 15) && !in_reveal_area((1500, 830), revealed, WORK, Edge::Right, 15));
        assert!(in_reveal_area((500, -10), rect(400, 5, 814, 607), WORK, Edge::Top, 15));
        assert_eq!((Edge::from_name(" Left "), Edge::from_name("up"), Edge::Bottom.is_side()), (Some(Edge::Left), None, false));
    }
}
