//! The dock of Workspaces without its window: the requests of windows that wanted the focus, when the dock comes and goes, which entries it has and where they are.
//! It follows `plugins/Workspaces/WorkspaceDock.ahk`. A backend draws the dock and gives it the pointer.
//! Not here yet: the Stage view with live pictures, the preview of a window, the menu.

use crate::workspaces::{Monitor, Placed};
use crate::{Rect, WindowId};
use std::collections::HashMap;

/// The pointer rests this long at the edge before the dock comes, so a quick way to a tab or a menu at the edge does not open it.
pub const REVEAL_MS: u64 = 300;
pub const HIDE_MS: u64 = 700;
/// A new request opens the dock this long, also without the pointer, and its icon bounces.
pub const REQUEST_MS: u64 = 4000;
pub const BOUNCE_MS: u64 = 1800;
pub const REQUEST_COUNT: usize = 5;
/// A window that asks again and again bounces at most this often.
pub const REPEAT_MS: u64 = 10_000;
pub const LABEL_WIDTH: i32 = 300;
pub const LABEL_HEIGHT: i32 = 26;
/// The gap between the panel and the edge of the screen.
pub const MARGIN: i32 = 4;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Request {
    pub window: WindowId,
    pub workspace: u8,
    pub at: u64,
}

/// The windows of other workspaces that wanted the focus, the newest first.
#[derive(Default)]
pub struct Requests {
    list: Vec<Request>,
    /// The dock stays open until this time, also without the pointer.
    pub open_until: u64,
    pub bounce_at: u64,
}

impl Requests {
    pub fn list(&self) -> &[Request] {
        &self.list
    }

    /// A window of another workspace wanted the focus. Answers false for a window that asked a short time ago.
    pub fn add(&mut self, window: WindowId, workspace: u8, now: u64) -> bool {
        if let Some(place) = self.list.iter().position(|request| request.window == window) {
            if now.saturating_sub(self.list[place].at) < REPEAT_MS {
                return false;
            }
            self.list.remove(place);
        }
        self.list.insert(0, Request { window, workspace, at: now });
        self.list.truncate(REQUEST_COUNT);
        self.open_until = now + REQUEST_MS;
        self.bounce_at = now;
        true
    }

    /// A request is done when the user is on its workspace, when its window is on all workspaces, or when its window closed. `workspace_of` gives None for a closed window.
    pub fn drop_handled(&mut self, active: u8, workspace_of: impl Fn(WindowId) -> Option<u8>) {
        self.list.retain(|request| workspace_of(request.window).is_some_and(|workspace| workspace != 0 && workspace != active));
    }

    pub fn forget(&mut self, window: WindowId) {
        self.list.retain(|request| request.window != window);
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Edge {
    Left,
    Right,
    Top,
    Bottom,
}

impl Edge {
    pub fn from_name(name: &str) -> Edge {
        match name.trim().to_ascii_lowercase().as_str() {
            "right" => Edge::Right,
            "top" => Edge::Top,
            "bottom" => Edge::Bottom,
            _ => Edge::Left,
        }
    }

    /// The text of the setting `DockEdge`.
    pub fn name(self) -> &'static str {
        match self {
            Edge::Left => "left",
            Edge::Right => "right",
            Edge::Top => "top",
            Edge::Bottom => "bottom",
        }
    }

    pub fn is_vertical(self) -> bool {
        matches!(self, Edge::Left | Edge::Right)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Settings {
    pub edge: Edge,
    /// The place along the edge from 0 (left or top end) to 1000 (the other end). 500 is the middle. The setting `DockPlace` has it in percent.
    pub place: i32,
    /// The size of an icon in pixels.
    pub size: i32,
    pub auto_hide: bool,
    /// The size of the icon under the pointer, in percent of `size`. 100 is off.
    pub magnify: i32,
    /// The first button opens the overview.
    pub overview_button: bool,
    /// Where the color of the active workspace shows.
    pub desk_color: DeskColor,
    /// `DockView` Stage: live pictures of the windows in place of icons, and the window under the pointer comes above the others for a moment.
    pub is_stage: bool,
    /// Stage view: the width of a picture in pixels.
    pub stage_size: i32,
    /// Stage view: the pointer rests this long on a picture before its window comes forward.
    pub stage_delay_ms: u64,
}

/// `DockDeskColor`: the color that the user gave to the active workspace shows on its tile of the overview button, or as a light tint and rim of the dock, or not at all.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum DeskColor {
    Off,
    #[default]
    Icon,
    Dock,
}

impl DeskColor {
    pub fn from_name(name: &str) -> DeskColor {
        match name.trim().to_ascii_lowercase().as_str() {
            "off" => DeskColor::Off,
            "dock" => DeskColor::Dock,
            _ => DeskColor::Icon,
        }
    }
}

/// The pointer rests this long on an icon before the card with the live picture of its window comes.
pub const PREVIEW_DELAY_MS: u64 = 450;
const PREVIEW_WIDTH: f64 = 320.0;
const PREVIEW_HEIGHT: f64 = 200.0;

/// The card with the title and the live picture of a window, next to its icon.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Preview {
    /// The card on the screen: left, top, width and height.
    pub card: (i32, i32, i32, i32),
    /// The picture inside the card, or None for a window without a picture: left, top, width and height.
    pub picture: Option<(i32, i32, i32, i32)>,
}

impl Layout {
    /// `along`: the middle of the icon on the canvas. `source`: the size of the window, None when Windows has no picture (a minimized window). `is_auto`: the smaller card of a new request, beyond its bounce too. `bounds` has left, top, right and bottom of the monitor.
    pub fn preview(&self, along: f64, source: Option<(i32, i32)>, is_auto: bool, bounds: (i32, i32, i32, i32)) -> Preview {
        let scale = if is_auto { 0.75 } else { 1.0 };
        let width = (PREVIEW_WIDTH * scale).round() as i32;
        let (inner, mut height, mut picture) = (width - 20, 34, None);
        if let Some((source_width, source_height)) = source.filter(|size| size.0 > 0 && size.1 > 0) {
            let room = ((PREVIEW_HEIGHT * scale).round() as i32).min((f64::from(inner) * f64::from(source_height) / f64::from(source_width)).round() as i32);
            // The whole window fits the room and keeps its shape.
            let fit = (f64::from(inner) / f64::from(source_width)).min(f64::from(room) / f64::from(source_height));
            let (shown_width, shown_height) = ((f64::from(source_width) * fit).round() as i32, (f64::from(source_height) * fit).round() as i32);
            picture = Some((10 + (inner - shown_width) / 2, 32 + (room - shown_height) / 2, shown_width, shown_height));
            height += room + 10;
        }
        let size = f64::from(self.size);
        let away = MARGIN + self.thickness + (size * (self.grow - 1.0)).round() as i32 + 10 + if is_auto { (size * 0.6).round() as i32 } else { 0 };
        let (place, along) = (self.place, along.round() as i32);
        let (left, top) = match self.edge {
            Edge::Top => (place.0 + along - width / 2, place.1 + away),
            Edge::Bottom => (place.0 + along - width / 2, place.1 + place.3 - away - height),
            Edge::Right => (place.0 + place.2 - away - width, place.1 + along - height / 2),
            Edge::Left => (place.0 + away, place.1 + along - height / 2),
        };
        Preview { card: (left.min(bounds.2 - width).max(bounds.0), top.min(bounds.3 - height).max(bounds.1), width, height), picture }
    }
}

/// `Settings::place` for the middle of the edge.
pub const MIDDLE: i32 = 500;
/// A dragged dock this near to the middle of its edge goes to the middle, in pixels.
const MIDDLE_SNAP: f64 = 6.0;
/// The pointer moves this far with the button down before the dock goes with it. More on an icon, so a click with a small move stays a click.
const DRAG_START: i32 = 6;
const DRAG_START_ON_ICON: i32 = 16;
/// Another edge gets the dock when the pointer is nearer to it by this many pixels, so the dock does not jump in a corner.
const EDGE_HOLD: i32 = 40;

/// The middle of a panel of this length on an edge of this length. The panel keeps the margin at both ends.
fn middle_of(place: i32, extent: i32, length: i32) -> f64 {
    let room = extent - length - 2 * MARGIN;
    if room <= 0 || place == MIDDLE {
        return f64::from(extent) / 2.0;
    }
    f64::from(MARGIN) + f64::from(length) / 2.0 + f64::from(room) * f64::from(place.clamp(0, 1000)) / 1000.0
}

/// The other way: the place for a panel with this middle, or the middle of the edge when it is near.
fn place_of(middle: f64, extent: i32, length: i32) -> i32 {
    let room = extent - length - 2 * MARGIN;
    if room <= 0 || (middle - f64::from(extent) / 2.0).abs() <= MIDDLE_SNAP {
        return MIDDLE;
    }
    round((middle - f64::from(MARGIN) - f64::from(length) / 2.0) / f64::from(room) * 1000.0).clamp(0, 1000)
}

/// Left, top, right and bottom of the whole monitor.
pub fn bounds_of(monitor: &Monitor) -> Option<(i32, i32, i32, i32)> {
    let numbers: Vec<i32> = monitor.bounds.split(',').filter_map(|part| part.trim().parse().ok()).collect();
    (numbers.len() == 4).then(|| (numbers[0], numbers[1], numbers[2], numbers[3]))
}

/// The monitor at this point of the screen.
pub fn monitor_at(monitors: &[Monitor], point: (i32, i32)) -> Option<usize> {
    monitors.iter().position(|monitor| bounds_of(monitor).is_some_and(|(left, top, right, bottom)| point.0 >= left && point.0 < right && point.1 >= top && point.1 < bottom))
}

/// The monitor of the dock: the one of the setting `DockMonitor`, else the primary one. A monitor that is gone keeps its setting and gets the dock back when it returns.
pub fn monitor_for<'a>(monitors: &'a [Monitor], name: &str) -> Option<&'a Monitor> {
    let named = monitors.iter().find(|monitor| !name.trim().is_empty() && monitor.name.eq_ignore_ascii_case(name.trim()));
    named.or_else(|| monitors.iter().find(|monitor| monitor.primary)).or(monitors.first())
}

/// Where a dragged dock is: the number of the monitor in the list, the edge, and `Settings::place`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Spot {
    pub monitor: usize,
    pub edge: Edge,
    pub place: i32,
}

impl Spot {
    /// The text of the setting `DockPlace`: percent with one decimal.
    pub fn percent(&self) -> String {
        format!("{}", f64::from(self.place) / 10.0)
    }
}

/// The user holds the dock with the mouse.
#[derive(Clone, Debug, PartialEq)]
pub struct DockDrag {
    start: (i32, i32),
    threshold: i32,
    /// From the middle of the panel to the pointer, along the edge.
    grab: f64,
    edge: Edge,
    pub is_moving: bool,
}

impl DockDrag {
    pub fn new(pointer: (i32, i32), is_on_icon: bool, layout: &Layout) -> DockDrag {
        let grab = f64::from(if layout.edge.is_vertical() { pointer.1 } else { pointer.0 } - layout.middle_on_screen());
        DockDrag { start: pointer, threshold: if is_on_icon { DRAG_START_ON_ICON } else { DRAG_START }, grab, edge: layout.edge, is_moving: false }
    }

    /// Where the dock is for this pointer. None before the drag starts, and outside all monitors. `length_at`: the length of the panel on this monitor at this edge.
    pub fn follow(&mut self, pointer: (i32, i32), monitors: &[Monitor], length_at: impl Fn(usize, Edge) -> i32) -> Option<Spot> {
        self.is_moving |= (pointer.0 - self.start.0).abs().max((pointer.1 - self.start.1).abs()) >= self.threshold;
        let monitor = monitor_at(monitors, pointer).filter(|_| self.is_moving)?;
        let (left, top, right, bottom) = bounds_of(&monitors[monitor])?;
        let away = |edge: Edge| match edge {
            Edge::Left => pointer.0 - left,
            Edge::Right => right - 1 - pointer.0,
            Edge::Top => pointer.1 - top,
            Edge::Bottom => bottom - 1 - pointer.1,
        };
        let nearest = [Edge::Left, Edge::Right, Edge::Top, Edge::Bottom].into_iter().min_by_key(|edge| away(*edge))?;
        if away(nearest) + EDGE_HOLD < away(self.edge) {
            self.edge = nearest;
        }
        let (area, length) = (monitors[monitor].work_area, length_at(monitor, self.edge));
        let (along, extent) = if self.edge.is_vertical() { (pointer.1 - area.top, area.height) } else { (pointer.0 - area.left, area.width) };
        // At another edge the panel can be shorter. The pointer stays over it.
        let grab = self.grab.clamp(-f64::from(length) / 2.0, f64::from(length) / 2.0);
        Some(Spot { monitor, edge: self.edge, place: place_of(f64::from(along) - grab, extent, length) })
    }
}

/// The size of the mark at the edge while requests wait and the dock is away: along the edge and away from it.
pub const MARK: (i32, i32) = (80, 5);

/// The place of the mark at the edge of the monitor. `middle`: the middle of the dock on the screen, along the edge. `bounds` has left, top, right and bottom.
pub fn mark_place(edge: Edge, bounds: (i32, i32, i32, i32), middle: i32) -> (i32, i32, i32, i32) {
    let (width, height) = if edge.is_vertical() { (MARK.1, MARK.0) } else { MARK };
    let (middle_x, middle_y) = ((middle - width / 2).min(bounds.2 - width).max(bounds.0), (middle - height / 2).min(bounds.3 - height).max(bounds.1));
    match edge {
        Edge::Top => (middle_x, bounds.1, width, height),
        Edge::Bottom => (middle_x, bounds.3 - height, width, height),
        Edge::Right => (bounds.2 - width, middle_y, width, height),
        Edge::Left => (bounds.0, middle_y, width, height),
    }
}

/// What the user chose in the menu of an icon.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MenuChoice {
    /// Go to the workspace of a request.
    Open,
    /// Forget a request.
    Dismiss,
    Minimize,
    Restore,
    SetOnTop(bool),
    SetEverywhere(bool),
    /// The program of the window goes into the window list `AllWorkspaces`, or out of it.
    ProgramEverywhere,
    /// The program of the window goes into the window list of its workspace, or out of it.
    ProgramWorkspace,
    /// Open the card "Make a rule" of the overview for the window.
    MakeRule,
    /// The color of the program comes from its icon again.
    ColorAuto,
    /// The user clicks a color in a picture of the window.
    ColorPick,
    /// The user chooses a color for the program in the color dialog.
    ColorOwn,
    MoveTo(u8),
    Close,
}

/// One line of the menu of an icon. No choice: a line between groups.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MenuLine {
    pub text: String,
    pub checked: bool,
    pub choice: Option<MenuChoice>,
    /// The list in which the line is: `Move to` or `Color`. None: the menu itself.
    pub list: Option<&'static str>,
}

/// The name of a workspace for a label or a menu.
pub fn workspace_name(workspace: u8, names: &[String]) -> String {
    names.get(usize::from(workspace).wrapping_sub(1)).filter(|name| !name.is_empty()).cloned().unwrap_or_else(|| format!("Workspace {workspace}"))
}

/// The menu of an icon: the commands of the overview menu that make sense without the map. A request has only two.
/// `program`: the window is in the window list `AllWorkspaces`, and the workspace of its window rule or 0. None: no lines for the rules of the program.
/// `auto_color`: the color of the program comes from its icon. None: no color lines.
pub fn menu_lines(entry: &Entry, is_on_top: bool, active: u8, names: &[String], program: Option<(bool, u8)>, auto_color: Option<bool>) -> Vec<MenuLine> {
    let line = |text: &str, checked: bool, choice: MenuChoice| MenuLine { text: text.to_string(), checked, choice: Some(choice), list: None };
    if entry.request {
        return vec![line(&format!("Go to {}", workspace_name(entry.workspace, names)), false, MenuChoice::Open), line("Dismiss", false, MenuChoice::Dismiss)];
    }
    let mut lines = vec![
        if entry.minimized { line("Restore", false, MenuChoice::Restore) } else { line("Minimize", false, MenuChoice::Minimize) },
        line("Keep on top", is_on_top, MenuChoice::SetOnTop(!is_on_top)),
        line("Show on all workspaces", entry.everywhere, MenuChoice::SetEverywhere(!entry.everywhere)),
    ];
    if let Some((is_everywhere, ruled)) = program {
        lines.push(line("Always for this program", is_everywhere, MenuChoice::ProgramEverywhere));
        if entry.workspace >= 1 {
            let text = if ruled != 0 && ruled != entry.workspace { format!("Always open on {}", workspace_name(ruled, names)) } else { "Always open on this workspace".to_string() };
            lines.push(line(&text, ruled != 0, MenuChoice::ProgramWorkspace));
        }
        lines.push(line("Make a rule...", false, MenuChoice::MakeRule));
    }
    lines.extend((1..=8u8).filter(|workspace| *workspace != active).map(|workspace| MenuLine { text: workspace_name(workspace, names), checked: false, choice: Some(MenuChoice::MoveTo(workspace)), list: Some("Move to") }));
    if let Some(is_auto) = auto_color {
        lines.push(MenuLine { text: "Auto (from the icon)".to_string(), checked: is_auto, choice: Some(MenuChoice::ColorAuto), list: Some("Color") });
        // A minimized window has no picture.
        if !entry.minimized {
            lines.push(MenuLine { text: "Pick from the window...".to_string(), checked: false, choice: Some(MenuChoice::ColorPick), list: Some("Color") });
        }
        lines.push(MenuLine { text: "Own color...".to_string(), checked: false, choice: Some(MenuChoice::ColorOwn), list: Some("Color") });
    }
    lines.push(MenuLine { text: String::new(), checked: false, choice: None, list: None });
    lines.push(line("Close", false, MenuChoice::Close));
    lines
}

/// The place of the tile of a workspace on the overview button: column and row from 0 to 2. The middle has no workspace.
pub fn tile_of(workspace: u8) -> Option<(u8, u8)> {
    [(1, 0), (2, 0), (2, 1), (2, 2), (1, 2), (0, 2), (0, 1), (0, 0)].get(usize::from(workspace).wrapping_sub(1)).copied()
}

impl Default for Settings {
    fn default() -> Self {
        Settings { edge: Edge::Left, place: MIDDLE, size: 40, auto_hide: true, magnify: 150, overview_button: true, desk_color: DeskColor::Icon, is_stage: false, stage_size: 160, stage_delay_ms: 200 }
    }
}

/// What the dock must do after a look at the pointer.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Step {
    Stay,
    Show,
    Hide,
    /// Without animation, for a full screen window or the overview.
    HideNow,
}

/// What a look at the pointer found.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Look {
    pub now: u64,
    /// The dock must stay away, for example while a full screen window has the focus.
    pub blocked: bool,
    /// The pointer is at the edge of the dock, along the dock.
    pub at_edge: bool,
    /// The pointer is on the dock or on a card that belongs to it.
    pub inside: bool,
    pub menu_open: bool,
}

/// Decides when the dock comes and goes.
#[derive(Default)]
pub struct Reveal {
    pub shown: bool,
    edge_since: Option<u64>,
    away_since: Option<u64>,
}

impl Reveal {
    pub fn look(&mut self, look: Look, auto_hide: bool, open_until: u64) -> Step {
        if look.blocked {
            return if self.set_shown(false) { Step::HideNow } else { Step::Stay };
        }
        let forced = !auto_hide || look.now < open_until;
        if !self.shown {
            if forced {
                self.set_shown(true);
                return Step::Show;
            }
            if !look.at_edge {
                self.edge_since = None;
            } else if look.now.saturating_sub(*self.edge_since.get_or_insert(look.now)) >= REVEAL_MS {
                self.set_shown(true);
                return Step::Show;
            }
            return Step::Stay;
        }
        if look.inside || forced || look.menu_open {
            self.away_since = None;
        } else if look.now.saturating_sub(*self.away_since.get_or_insert(look.now)) >= HIDE_MS {
            self.set_shown(false);
            return Step::Hide;
        }
        Step::Stay
    }

    /// Answers true when the state changed.
    pub fn set_shown(&mut self, shown: bool) -> bool {
        let changed = self.shown != shown;
        self.shown = shown;
        self.edge_since = None;
        self.away_since = None;
        changed
    }
}

/// One icon of the dock.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Entry {
    /// None for the overview button.
    pub window: Option<WindowId>,
    pub workspace: u8,
    pub request: bool,
    pub minimized: bool,
    pub focused: bool,
    pub everywhere: bool,
}

/// Keeps the order in which the windows came to the dock, for each workspace.
#[derive(Default)]
pub struct Order {
    by_workspace: HashMap<u8, Vec<WindowId>>,
}

impl Order {
    /// The overview button, the windows of the active workspace without their dialogs in the order they came, then the requests.
    pub fn entries(&mut self, list: &[Placed], active: u8, foreground: Option<WindowId>, requests: &[Request], overview_button: bool) -> Vec<Entry> {
        let shown: Vec<&Placed> = list.iter().filter(|placed| placed.workspace == active && placed.window.root == placed.window.id).collect();
        let is_shown = |id: WindowId| shown.iter().any(|placed| placed.window.id == id);
        let known = self.by_workspace.remove(&active).unwrap_or_default();
        let mut order: Vec<WindowId> = known.iter().copied().filter(|id| is_shown(*id)).collect();
        order.extend(shown.iter().map(|placed| placed.window.id).filter(|id| !known.contains(id)));
        let mut entries = Vec::new();
        if overview_button {
            entries.push(Entry { window: None, workspace: active, request: false, minimized: false, focused: false, everywhere: false });
        }
        for id in &order {
            if let Some(placed) = shown.iter().find(|placed| placed.window.id == *id) {
                entries.push(Entry { window: Some(*id), workspace: active, request: false, minimized: placed.window.minimized, focused: Some(*id) == foreground, everywhere: placed.everywhere });
            }
        }
        for request in requests {
            let minimized = list.iter().any(|placed| placed.window.id == request.window && placed.window.minimized);
            entries.push(Entry { window: Some(request.window), workspace: request.workspace, request: true, minimized, focused: false, everywhere: false });
        }
        self.by_workspace.insert(active, order);
        entries
    }
}

/// A box or a point on the canvas of the dock window, in pixels.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Box {
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

/// The sizes of the dock, its window on the screen and its icons at rest. "Along" is along the edge, "away" is the distance from the edge.
#[derive(Clone, Debug, PartialEq)]
pub struct Layout {
    pub edge: Edge,
    pub size: i32,
    /// How much the icon under the pointer grows: 1 is not at all.
    pub grow: f64,
    pub pad: i32,
    pub gap: i32,
    pub separator: i32,
    pub thickness: i32,
    pub radius: i32,
    pub is_stage: bool,
    /// Stage view: the size of the picture of a window along the edge and across it. Icons view: the size of an icon two times.
    pub picture: (i32, i32),
    /// The size of the canvas along the edge and away from it.
    pub along: i32,
    pub away: i32,
    /// The window on the screen: left, top, width, height.
    pub place: (i32, i32, i32, i32),
    /// The panel at rest, along the edge: start and length.
    pub panel: (f64, f64),
    /// The middle of the panel on the canvas, along the edge. Near an end of the screen it is not the middle of the canvas.
    pub middle: f64,
    /// The middle of each icon at rest, along the edge.
    pub rest: Vec<f64>,
}

/// The places of the parts of the dock in one frame, along the edge.
#[derive(Clone, Debug, PartialEq)]
pub struct Frame {
    /// The panel: start and length.
    pub panel: (f64, f64),
    /// The distance of the panel from the edge. Negative while the dock slides.
    pub away: f64,
    /// From 0 to 1: how much of the dock shows.
    pub fade: f64,
    /// The start and the size of each icon.
    pub icons: Vec<(f64, f64)>,
    /// The place of each thin line between two groups.
    pub lines: Vec<f64>,
}

impl Frame {
    /// The entry at this place along the edge. The gap between two icons belongs half to each.
    pub fn cell_at(&self, along: f64, gap: i32) -> Option<usize> {
        let half = f64::from(gap) / 2.0;
        self.icons.iter().position(|(start, size)| along >= start - half && along < start + size + half)
    }
}

/// Stage view: a picture has the shape of the monitor and is `stage_size` wide. With many windows the pictures get smaller, so that all of them fit along the edge. Answers the size along the edge and across it.
fn fit_pictures(settings: &Settings, entries: &[Entry], area: Rect, pad: i32, gap: i32) -> (i32, i32) {
    let is_vertical = settings.edge.is_vertical();
    let width = f64::from(settings.stage_size);
    let height = width * f64::from(area.height) / f64::from(area.width.max(1));
    let (mut along, mut across) = if is_vertical { (height, width) } else { (width, height) };
    let (mut fixed, mut count) = (2 * pad, 0);
    for (place, entry) in entries.iter().enumerate() {
        fixed += if place > 0 { gap } else { 0 } + if starts_group(entries, place) { 2 * gap + 1 } else { 0 } + if entry.window.is_none() { settings.size } else { 0 };
        count += i32::from(entry.window.is_some());
    }
    let room = if is_vertical { area.height } else { area.width - LABEL_WIDTH } - 40;
    if count > 0 && f64::from(fixed) + f64::from(count) * along > f64::from(room) {
        let scale = (f64::from(room - fixed) / (f64::from(count) * along)).max(0.2);
        (along, across) = (along * scale, across * scale);
    }
    (round(along), round(across).max(settings.size))
}

/// The biggest place for a picture of this size inside the room, in the same shape and in the middle. `room` and the answer have left, top, width and height.
pub fn fit_picture(source: (i32, i32), room: (f64, f64, f64, f64)) -> Option<(i32, i32, i32, i32)> {
    if source.0 <= 0 || source.1 <= 0 || room.2 < 1.0 || room.3 < 1.0 {
        return None;
    }
    let scale = (room.2 / f64::from(source.0)).min(room.3 / f64::from(source.1));
    let (width, height) = (f64::from(source.0) * scale, f64::from(source.1) * scale);
    Some((round(room.0 + (room.2 - width) / 2.0), round(room.1 + (room.3 - height) / 2.0), round(width).max(1), round(height).max(1)))
}

/// Stage view: where a window goes after it came above the others for a moment. `stack` is the order of the windows from before, the top one first. The answer is the window that it goes directly under: the nearest window that was above it and that can still take it (`is_usable`), else the window that came forward now (`peeked`). None: it stays.
pub fn put_back_under(stack: &[WindowId], window: WindowId, peeked: Option<WindowId>, is_usable: impl Fn(WindowId) -> bool) -> Option<WindowId> {
    let place = stack.iter().position(|stacked| *stacked == window)?;
    stack[..place].iter().rev().copied().find(|above| Some(*above) != peeked && is_usable(*above)).or(peeked.filter(|peeked| *peeked != window))
}

/// A group starts at the first window after the overview button and at the first request.
pub fn starts_group(entries: &[Entry], place: usize) -> bool {
    place > 0 && (entries[place - 1].window.is_none() || (entries[place].request && !entries[place - 1].request))
}

fn round(value: f64) -> i32 {
    value.round() as i32
}

impl Layout {
    /// The window has room for the grown icons, the bounce and a label; its empty pixels let the clicks through.
    pub fn new(settings: &Settings, entries: &[Entry], monitor: &Monitor) -> Layout {
        let (edge, size) = (settings.edge, settings.size);
        let is_stage = settings.is_stage;
        let grow = if is_stage { 1.0 } else { (f64::from(settings.magnify) / 100.0).max(1.0) };
        let (pad, gap) = (round(f64::from(size) * 0.2), round(f64::from(size) * 0.18));
        let separator = 2 * gap + 1;
        let (area, is_vertical) = (monitor.work_area, edge.is_vertical());
        let picture = if is_stage { fit_pictures(settings, entries, area, pad, gap) } else { (size, size) };
        let thickness = picture.1 + 2 * pad;
        let mut rest = Vec::new();
        let mut cursor = pad;
        for place in 0..entries.len() {
            if starts_group(entries, place) {
                cursor += separator;
            }
            let length = if is_stage && entries[place].window.is_some() { picture.0 } else { size };
            rest.push(f64::from(cursor) + f64::from(length) / 2.0);
            cursor += length + gap;
        }
        let rest_length = if entries.is_empty() { 2 * pad + 100 } else { cursor - gap + pad };
        let along = (rest_length + round(f64::from(size) * (grow - 1.0) * 2.6) + if is_vertical { 40 } else { LABEL_WIDTH }).min(if is_vertical { area.height } else { area.width });
        let away = MARGIN + thickness + round(f64::from(size) * (grow - 1.0)) + round(f64::from(size) * 0.6) + 12 + if is_vertical { LABEL_WIDTH } else { LABEL_HEIGHT + 8 };
        let (width, height) = if is_vertical { (away, along) } else { (along, away) };
        let extent = if is_vertical { area.height } else { area.width };
        // The canvas goes with the panel, but not beyond the screen.
        let wanted = (middle_of(settings.place, extent, rest_length) - f64::from(along) / 2.0).floor() as i32;
        let start = wanted.min(extent - along).max(0);
        let middle = f64::from(along) / 2.0 + f64::from(wanted - start);
        let place = match edge {
            Edge::Top => (area.left + start, area.top, width, height),
            Edge::Bottom => (area.left + start, area.top + area.height - height, width, height),
            Edge::Right => (area.left + area.width - width, area.top + start, width, height),
            Edge::Left => (area.left, area.top + start, width, height),
        };
        let rest_start = middle - f64::from(rest_length) / 2.0;
        rest.iter_mut().for_each(|middle| *middle += rest_start);
        Layout { edge, size, grow, pad, gap, separator, thickness, radius: if is_stage { 14 } else { round(f64::from(thickness) * 0.3) }, is_stage, picture, along, away, place, panel: (rest_start, f64::from(rest_length)), middle, rest }
    }

    /// A box given along the edge and away from it, on the canvas.
    pub fn canvas_box(&self, along: f64, away: f64, along_length: f64, away_length: f64) -> Box {
        match self.edge {
            Edge::Top => Box { left: along, top: away, width: along_length, height: away_length },
            Edge::Bottom => Box { left: along, top: f64::from(self.away) - away - away_length, width: along_length, height: away_length },
            Edge::Right => Box { left: f64::from(self.away) - away - away_length, top: along, width: away_length, height: along_length },
            Edge::Left => Box { left: away, top: along, width: away_length, height: along_length },
        }
    }

    /// The panel at rest on the screen: left, top, right, bottom.
    pub fn panel_on_screen(&self) -> (i32, i32, i32, i32) {
        let panel = self.canvas_box(self.panel.0, f64::from(MARGIN), self.panel.1, f64::from(self.thickness));
        let (left, top) = (self.place.0 + round(panel.left), self.place.1 + round(panel.top));
        (left, top, left + round(panel.width), top + round(panel.height))
    }

    /// The middle of the panel on the screen, along the edge.
    pub fn middle_on_screen(&self) -> i32 {
        (if self.edge.is_vertical() { self.place.1 } else { self.place.0 }) + round(self.middle)
    }

    /// A point of the screen as (along, away) on the canvas.
    pub fn point_of(&self, screen_x: i32, screen_y: i32) -> (f64, f64) {
        let (x, y) = (f64::from(screen_x - self.place.0), f64::from(screen_y - self.place.1));
        match self.edge {
            Edge::Top => (x, y),
            Edge::Bottom => (x, f64::from(self.place.3) - y),
            Edge::Right => (y, f64::from(self.place.2) - x),
            Edge::Left => (y, x),
        }
    }

    /// True when the point is on the panel or a little around it. `panel` is the panel of the last frame. `hover` is from 0 to 1: how far the icons have grown.
    pub fn is_inside(&self, panel: (f64, f64), point: (f64, f64), hover: f64) -> bool {
        let (along, away) = point;
        along >= panel.0 - 10.0 && along < panel.0 + panel.1 + 10.0 && away >= -2.0 && away < f64::from(MARGIN + self.thickness) + f64::from(self.size) * (self.grow - 1.0) * hover + 10.0
    }

    /// The places of one frame. `slide`: 0 is away beyond the edge, 1 is in place. `pointer`: the place of the pointer along the edge, or None when the icons keep their size.
    pub fn frame(&self, entries: &[Entry], slide: f64, hover: f64, pointer: Option<f64>) -> Frame {
        let (size, gap, pad) = (f64::from(self.size), f64::from(self.gap), f64::from(self.pad));
        // Icons near the pointer grow, along a bell curve over about three icons.
        let grown = |place: usize| {
            // A picture of the Stage view is longer than an icon.
            let length = if self.is_stage && entries[place].window.is_some() { f64::from(self.picture.0) } else { size };
            pointer.map_or(length, |pointer| length * (1.0 + (self.grow - 1.0) * hover * (-((self.rest[place] - pointer) / (size * 1.5)).powi(2)).exp()))
        };
        let sizes: Vec<f64> = (0..entries.len().min(self.rest.len())).map(grown).collect();
        let separators = (0..sizes.len()).filter(|place| starts_group(entries, *place)).count();
        let total = if sizes.is_empty() { self.panel.1 } else { 2.0 * pad + sizes.iter().sum::<f64>() + gap * (sizes.len() - 1) as f64 + f64::from(self.separator) * separators as f64 };
        // Icons that grow near an end of the screen make the panel longer only towards the other side.
        let free = f64::from(self.along) - total;
        let start = if free < 0.0 { free / 2.0 } else { (self.middle - total / 2.0).clamp(0.0, free) };
        let away = f64::from(MARGIN) - (1.0 - slide) * (f64::from(MARGIN + self.thickness) + size * self.grow);
        let mut frame = Frame { panel: (start, total), away, fade: (slide * 1.6).clamp(0.0, 1.0), icons: Vec::new(), lines: Vec::new() };
        let mut cursor = start + pad;
        for (place, grown) in sizes.into_iter().enumerate() {
            if starts_group(entries, place) {
                frame.lines.push(cursor + gap);
                cursor += f64::from(self.separator);
            }
            frame.icons.push((cursor, grown));
            cursor += grown + gap;
        }
        frame
    }

    /// True when the pointer is at the edge of the monitor, along the dock. `bounds` is the whole monitor: left, top, right, bottom.
    pub fn is_at_edge(&self, pointer: (i32, i32), bounds: (i32, i32, i32, i32)) -> bool {
        let ((x, y), (left, top, right, bottom)) = (pointer, bounds);
        if x < left || x >= right || y < top || y >= bottom {
            return false;
        }
        let panel = self.panel_on_screen();
        match self.edge {
            Edge::Top => y <= top && x >= panel.0 && x < panel.2,
            Edge::Bottom => y >= bottom - 1 && x >= panel.0 && x < panel.2,
            Edge::Right => x >= right - 1 && y >= panel.1 && y < panel.3,
            Edge::Left => x <= left && y >= panel.1 && y < panel.3,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::workspaces::SpaceWindow;
    use crate::Rect;

    #[test]
    fn a_request_opens_the_dock_and_is_done_on_its_workspace() {
        let mut requests = Requests::default();
        assert!(requests.add(7, 3, 1000));
        assert!(!requests.add(7, 3, 5000), "the same window does not bounce again so soon");
        assert!(requests.add(7, 3, 12_000));
        assert_eq!((requests.open_until, requests.bounce_at, requests.list().len()), (16_000, 12_000, 1));
        for window in 10..16 {
            requests.add(window, 2, 13_000);
        }
        assert_eq!(requests.list().len(), REQUEST_COUNT);
        assert_eq!(requests.list()[0].window, 15, "the newest first");
        requests.drop_handled(1, |window| match window {
            15 => Some(2),
            14 => Some(1),
            13 => Some(0),
            _ => None,
        });
        assert_eq!(requests.list().iter().map(|request| request.window).collect::<Vec<_>>(), [15], "the others are on the active workspace, on all workspaces, or closed");
    }

    #[test]
    fn the_dock_comes_after_a_rest_at_the_edge_and_goes_after_the_pointer_left() {
        let mut reveal = Reveal::default();
        let look = |now, at_edge, inside| Look { now, at_edge, inside, ..Look::default() };
        assert_eq!(reveal.look(look(0, true, false), true, 0), Step::Stay);
        assert_eq!(reveal.look(look(150, false, false), true, 0), Step::Stay, "the pointer left the edge");
        assert_eq!(reveal.look(look(300, true, false), true, 0), Step::Stay);
        assert_eq!(reveal.look(look(600, true, false), true, 0), Step::Show);
        assert_eq!(reveal.look(look(750, false, true), true, 0), Step::Stay);
        assert_eq!(reveal.look(look(900, false, false), true, 0), Step::Stay);
        assert_eq!(reveal.look(look(1500, false, true), true, 0), Step::Stay, "back on the dock");
        assert_eq!(reveal.look(look(1650, false, false), true, 0), Step::Stay);
        assert_eq!(reveal.look(look(2400, false, false), true, 0), Step::Hide);
    }

    #[test]
    fn a_request_or_no_auto_hide_keeps_the_dock_and_a_block_removes_it_at_once() {
        let mut reveal = Reveal::default();
        let away = |now| Look { now, ..Look::default() };
        assert_eq!(reveal.look(away(0), true, 4000), Step::Show, "a new request opens the dock without the pointer");
        assert_eq!(reveal.look(away(3000), true, 4000), Step::Stay);
        assert_eq!(reveal.look(away(4100), true, 4000), Step::Stay);
        assert_eq!(reveal.look(away(4900), true, 4000), Step::Hide);
        assert_eq!(reveal.look(away(5000), false, 0), Step::Show);
        assert_eq!(reveal.look(away(9000), false, 0), Step::Stay);
        assert_eq!(reveal.look(Look { now: 9100, blocked: true, ..Look::default() }, false, 0), Step::HideNow);
        assert_eq!(reveal.look(Look { now: 9200, blocked: true, ..Look::default() }, false, 0), Step::Stay);
    }

    fn placed(id: WindowId, root: WindowId, workspace: u8) -> Placed {
        Placed { window: SpaceWindow { id, root, frame: Rect { left: 0, top: 0, width: 10, height: 10 }, minimized: false, maximized: false, away: false }, workspace, everywhere: false }
    }

    #[test]
    fn the_entries_keep_the_order_in_which_the_windows_came() {
        let mut order = Order::default();
        let windows = |entries: &[Entry]| entries.iter().map(|entry| entry.window.unwrap_or(0)).collect::<Vec<_>>();
        // The list has the top window first. The dock keeps its own order.
        let first = order.entries(&[placed(2, 2, 1), placed(1, 1, 1), placed(9, 9, 4)], 1, Some(2), &[], true);
        assert_eq!(windows(&first), [0, 2, 1]);
        assert!(first[1].focused && !first[2].focused);
        let requests = [Request { window: 9, workspace: 4, at: 0 }];
        let second = order.entries(&[placed(3, 3, 1), placed(11, 1, 1), placed(1, 1, 1), placed(2, 2, 1), placed(9, 9, 4)], 1, Some(3), &requests, false);
        assert_eq!(windows(&second), [2, 1, 3, 9], "a new window comes at the end, a dialog has no icon, the request is last");
        assert!(second[3].request && second[3].workspace == 4);
        let third = order.entries(&[placed(1, 1, 1), placed(3, 3, 1)], 1, None, &[], false);
        assert_eq!(windows(&third), [1, 3], "a closed window leaves");
    }

    #[test]
    fn the_layout_puts_the_panel_in_the_middle_of_its_edge() {
        let monitor = Monitor { name: "ONE".to_string(), bounds: "0,0,1920,1080".to_string(), work_area: Rect { left: 0, top: 0, width: 1920, height: 1040 }, primary: true };
        let mut order = Order::default();
        let requests = [Request { window: 9, workspace: 4, at: 0 }];
        let entries = order.entries(&[placed(1, 1, 1), placed(2, 2, 1)], 1, None, &requests, true);
        let layout = Layout::new(&Settings::default(), &entries, &monitor);
        // Size 40: pad 8, gap 7, separator 15. Overview, separator, two windows, separator, one request.
        assert_eq!((layout.pad, layout.gap, layout.separator, layout.thickness, layout.radius), (8, 7, 15, 56, 17));
        assert_eq!(layout.panel.1, 227.0, "8 + 40 + 7 + 15 + 40 + 7 + 40 + 7 + 15 + 40 + 8");
        assert_eq!((layout.along, layout.away), (227 + 52 + 40, 4 + 56 + 20 + 24 + 12 + 300));
        assert_eq!(layout.place, (0, (1040 - 319) / 2, 416, 319));
        assert_eq!(layout.rest, [74.0, 136.0, 183.0, 245.0], "the middle of each icon, after the start of the panel at 46");
        let panel = layout.panel_on_screen();
        assert_eq!(panel, (4, 360 + 46, 60, 360 + 46 + 227));
        assert!(layout.is_at_edge((0, 500), (0, 0, 1920, 1080)) && !layout.is_at_edge((0, 100), (0, 0, 1920, 1080)) && !layout.is_at_edge((5, 500), (0, 0, 1920, 1080)));
        let point = layout.point_of(30, 500);
        assert_eq!(point, (140.0, 30.0));
        assert!(layout.is_inside(layout.panel, point, 0.0) && !layout.is_inside(layout.panel, (140.0, 75.0), 0.0) && layout.is_inside(layout.panel, (140.0, 75.0), 1.0), "grown icons make the dock thicker");

        // At rest the frame is the layout: the icons have their middle at `rest`.
        let rest = layout.frame(&entries, 1.0, 0.0, None);
        assert_eq!((rest.panel, rest.away, rest.fade), (layout.panel, 4.0, 1.0));
        assert_eq!(rest.icons.iter().map(|(start, size)| start + size / 2.0).collect::<Vec<_>>(), layout.rest);
        assert_eq!(rest.lines, [46.0 + 8.0 + 40.0 + 7.0 + 7.0, 46.0 + 8.0 + 40.0 + 7.0 + 15.0 + 94.0 + 7.0]);
        assert_eq!((rest.cell_at(136.0, 7), rest.cell_at(60.0, 7), rest.cell_at(160.0, 7)), (Some(1), Some(0), Some(2)));
        // The icon under the pointer has the full size, the panel is longer and stays in the middle.
        let grown = layout.frame(&entries, 1.0, 1.0, Some(136.0));
        assert_eq!(grown.icons[1].1, 60.0);
        assert!(grown.icons[2].1 > 40.0 && grown.icons[2].1 < 60.0 && grown.panel.1 > 227.0);
        assert_eq!(grown.panel.0 + grown.panel.1 / 2.0, 319.0 / 2.0);
        // Away: the whole panel and a grown icon are beyond the edge.
        assert_eq!(layout.frame(&entries, 0.0, 0.0, None).away, -(56.0 + 60.0));

        // The card of a window: beside the grown icons, with the picture in the shape of the window. A minimized window has only its title.
        let card = layout.preview(500.0, Some((1600, 900)), false, (0, 0, 1920, 1080));
        assert_eq!((card.card.2, card.card.3, card.picture), (320, 34 + 169 + 10, Some((10, 32, 300, 169))));
        assert_eq!(card.card.0, 4 + 56 + 20 + 10);
        let small = layout.preview(500.0, None, true, (0, 0, 1920, 1080));
        assert_eq!((small.card.0, small.card.2, small.card.3, small.picture), (4 + 56 + 20 + 10 + 24, 240, 34, None));
        // A high window stays inside the room, and the card stays on the monitor.
        let high = layout.preview(5.0, Some((400, 1000)), false, (0, 400, 1920, 1080));
        assert_eq!((high.picture, high.card.1 >= 400), (Some((10 + (300 - 80) / 2, 32, 80, 200)), true));

        // Stage view: pictures in the shape of the monitor, no growth; the overview button keeps its size.
        let stage = Layout::new(&Settings { is_stage: true, ..Settings::default() }, &entries, &monitor);
        assert_eq!((stage.picture, stage.grow, stage.thickness, stage.radius), ((87, 160), 1.0, 160 + 16, 14));
        let still = stage.frame(&entries, 1.0, 0.0, None);
        assert_eq!((still.icons[0].1, still.icons[1].1, still.icons[3].1), (40.0, 87.0, 87.0));
        assert_eq!(stage.rest[1] - stage.rest[0], 20.0 + 7.0 + 15.0 + 43.5);
        // Many windows: the pictures get smaller, so all of them fit along the edge.
        let many: Vec<_> = (1..=20).map(|id| placed(id, id, 1)).collect();
        let many = Order::default().entries(&many, 1, None, &[], true);
        let tight = Layout::new(&Settings { is_stage: true, ..Settings::default() }, &many, &monitor);
        assert!(tight.picture.0 < 87 && tight.picture.0 >= 17 && tight.along <= 1040 && tight.picture.1 >= 40);
        assert_eq!(fit_picture((1600, 900), (10.0, 20.0, 98.0, 154.0)), Some((10, 69, 98, 55)));
        assert_eq!(fit_picture((0, 900), (10.0, 20.0, 98.0, 154.0)), None);
        // A window goes back under the nearest window that was above it. The top one goes under the one that came forward.
        assert_eq!(put_back_under(&[5, 6, 7, 8], 7, Some(8), |id| id != 6), Some(5));
        assert_eq!(put_back_under(&[5, 6, 7, 8], 5, Some(8), |_| true), Some(8));
        assert_eq!(put_back_under(&[5, 6, 7, 8], 6, Some(5), |_| true), Some(5), "under the one that came forward, when nothing else was above");
        assert_eq!((put_back_under(&[5, 6], 5, None, |_| true), put_back_under(&[5, 6], 9, Some(5), |_| true)), (None, None));

        let bottom = Layout::new(&Settings { edge: Edge::Bottom, magnify: 100, ..Settings::default() }, &entries, &monitor);
        assert_eq!((bottom.along, bottom.away, bottom.place), (527, 130, ((1920 - 527) / 2, 1040 - 130, 527, 130)));
        assert_eq!(bottom.panel_on_screen().3, 1040 - 4, "the panel keeps the margin to the edge");
    }

    fn two_monitors() -> Vec<Monitor> {
        let monitor = |name: &str, left: i32, width: i32, height: i32, primary| Monitor { name: name.to_string(), bounds: format!("{left},0,{},{height}", left + width), work_area: Rect { left, top: 0, width, height: height - 40 }, primary };
        vec![monitor("ONE", 0, 1920, 1080, true), monitor("TWO", 1920, 1280, 1024, false)]
    }

    #[test]
    fn the_dock_is_anywhere_along_its_edge_and_stays_on_the_screen() {
        let (monitors, entries) = (two_monitors(), Order::default().entries(&[placed(1, 1, 1), placed(2, 2, 1)], 1, None, &[], true));
        for edge in [Edge::Left, Edge::Right, Edge::Top, Edge::Bottom] {
            for (place, monitor) in [0, 130, 500, 870, 1000].into_iter().flat_map(|place| monitors.iter().map(move |monitor| (place, monitor))) {
                let layout = Layout::new(&Settings { edge, place, ..Settings::default() }, &entries, monitor);
                let (area, panel) = (monitor.work_area, layout.panel_on_screen());
                assert!(layout.place.0 >= area.left && layout.place.1 >= area.top && layout.place.0 + layout.place.2 <= area.left + area.width && layout.place.1 + layout.place.3 <= area.top + area.height, "{edge:?} {place}");
                let (start, end, first, last) = if edge.is_vertical() { (panel.1, panel.3, area.top, area.top + area.height) } else { (panel.0, panel.2, area.left, area.left + area.width) };
                match place {
                    0 => assert_eq!(start, first + MARGIN),
                    1000 => assert!((end - (last - MARGIN)).abs() <= 1),
                    500 => assert!(((start + end) / 2 - (first + last) / 2).abs() <= 1),
                    _ => assert!(start > first + MARGIN && end < last - MARGIN),
                }
                // The way back gives the same place, and grown icons stay on the canvas.
                let (middle, extent) = (f64::from(start + end) / 2.0 - f64::from(first), last - first);
                assert!((place_of(middle, extent, end - start) - place).abs() <= 2, "{edge:?} {place}");
                let grown = layout.frame(&entries, 1.0, 1.0, Some(layout.rest[0]));
                assert!(grown.panel.0 >= 0.0 && grown.panel.0 + grown.panel.1 <= f64::from(layout.along));
            }
        }
        assert_eq!(middle_of(0, 100, 200), 50.0, "a dock that is longer than the edge is in the middle");
    }

    #[test]
    fn a_drag_takes_the_dock_to_the_nearest_edge_of_the_monitor_under_the_pointer() {
        let monitors = two_monitors();
        let entries = Order::default().entries(&[placed(1, 1, 1)], 1, None, &[], true);
        let layout = Layout::new(&Settings::default(), &entries, &monitors[0]);
        let middle = layout.middle_on_screen();
        let length = |_: usize, _: Edge| 200;
        let mut drag = DockDrag::new((30, middle + 50), false, &layout);
        assert_eq!(drag.follow((33, middle + 54), &monitors, length), None, "a small move is a click");
        let first = drag.follow((36, middle + 54), &monitors, length).unwrap();
        assert_eq!((first.monitor, first.edge, first.place), (0, Edge::Left, MIDDLE), "near the middle it stays there");
        assert!(drag.follow((36, middle + 58), &monitors, length).is_some_and(|spot| spot.place > MIDDLE && spot.place < 520), "a place just beside the middle is possible");
        assert!(drag.follow((30, middle + 250), &monitors, length).unwrap().place > 600);
        assert_eq!(drag.follow((30, 0), &monitors, length).map(|spot| (spot.edge, spot.place)), Some((Edge::Left, 0)), "no jump in the corner");
        assert_eq!(drag.follow((500, 60), &monitors, length).map(|spot| spot.edge), Some(Edge::Top));
        assert_eq!(drag.follow((1008, 900), &monitors, length).map(|spot| (spot.edge, spot.place)), Some((Edge::Bottom, MIDDLE)), "50 pixels from the middle of the panel, as at the press: 958 is near 960");
        assert_eq!(drag.follow((3190, 500), &monitors, length).map(|spot| (spot.monitor, spot.edge)), Some((1, Edge::Right)));
        assert_eq!(drag.follow((3190, 1060), &monitors, length), None, "below the smaller monitor");
        let mut on_icon = DockDrag::new((30, middle), true, &layout);
        assert!(on_icon.follow((30, middle + 12), &monitors, length).is_none() && on_icon.follow((30, middle + 16), &monitors, length).is_some());
        assert_eq!(Spot { monitor: 0, edge: Edge::Left, place: 126 }.percent(), "12.6");
    }

    #[test]
    fn a_monitor_that_is_gone_gives_the_dock_to_the_primary_one() {
        let monitors = two_monitors();
        let name_for = |name: &str| monitor_for(&monitors, name).map(|monitor| monitor.name.clone()).unwrap_or_default();
        assert_eq!((name_for("two"), name_for(""), name_for("THREE")), ("TWO".to_string(), "ONE".to_string(), "ONE".to_string()));
        assert_eq!((Edge::from_name(Edge::Right.name()), Edge::from_name(Edge::Top.name()), Edge::from_name(Edge::Bottom.name()), Edge::from_name(Edge::Left.name())), (Edge::Right, Edge::Top, Edge::Bottom, Edge::Left));
    }

    #[test]
    fn the_menu_of_an_icon_has_the_commands_of_its_window() {
        let names: Vec<String> = ["Mail", "", "Code"].iter().map(|name| name.to_string()).collect();
        let window = Entry { window: Some(5), workspace: 1, request: false, minimized: false, focused: true, everywhere: true };
        let lines = menu_lines(&window, false, 1, &names, None, None);
        let texts: Vec<&str> = lines.iter().map(|line| line.text.as_str()).collect();
        assert_eq!(texts, ["Minimize", "Keep on top", "Show on all workspaces", "Workspace 2", "Code", "Workspace 4", "Workspace 5", "Workspace 6", "Workspace 7", "Workspace 8", "", "Close"]);
        assert_eq!((lines[1].choice, lines[2].checked, lines[2].choice), (Some(MenuChoice::SetOnTop(true)), true, Some(MenuChoice::SetEverywhere(false))));
        assert!(lines[3..10].iter().all(|line| line.list == Some("Move to")) && lines[4].choice == Some(MenuChoice::MoveTo(3)));
        let colored = menu_lines(&window, false, 1, &names, None, Some(true));
        assert_eq!(colored[10..13].iter().map(|line| (line.text.as_str(), line.checked, line.choice, line.list)).collect::<Vec<_>>(), [("Auto (from the icon)", true, Some(MenuChoice::ColorAuto), Some("Color")), ("Pick from the window...", false, Some(MenuChoice::ColorPick), Some("Color")), ("Own color...", false, Some(MenuChoice::ColorOwn), Some("Color"))]);
        assert!(menu_lines(&Entry { minimized: true, ..window }, false, 1, &names, None, Some(true)).iter().all(|line| line.choice != Some(MenuChoice::ColorPick)));
        assert_eq!(menu_lines(&Entry { minimized: true, ..window }, true, 1, &names, None, None)[0].choice, Some(MenuChoice::Restore));
        let request = menu_lines(&Entry { request: true, workspace: 3, ..window }, false, 1, &names, Some((true, 3)), None);
        // The rules of the program: on all workspaces, and the workspace where its new windows open.
        let ruled = menu_lines(&window, false, 1, &names, Some((true, 3)), None);
        assert_eq!(ruled[3..5].iter().map(|line| (line.text.as_str(), line.checked, line.choice)).collect::<Vec<_>>(), [("Always for this program", true, Some(MenuChoice::ProgramEverywhere)), ("Always open on Code", true, Some(MenuChoice::ProgramWorkspace))]);
        assert_eq!(menu_lines(&window, false, 1, &names, Some((false, 0)), None)[4].text, "Always open on this workspace");
        assert_eq!((ruled[5].text.as_str(), ruled[5].choice), ("Make a rule...", Some(MenuChoice::MakeRule)));
        assert_eq!(request.iter().map(|line| (line.text.as_str(), line.choice)).collect::<Vec<_>>(), [("Go to Code", Some(MenuChoice::Open)), ("Dismiss", Some(MenuChoice::Dismiss))]);
    }

    #[test]
    fn the_overview_button_has_a_tile_for_each_workspace() {
        // Workspace 1 is above the middle, and the others go around it with the clock.
        assert_eq!((tile_of(1), tile_of(3), tile_of(5), tile_of(8)), (Some((1, 0)), Some((2, 1)), Some((1, 2)), Some((0, 0))));
        assert_eq!((tile_of(0), tile_of(9)), (None, None));
        assert_eq!((mark_place(Edge::Left, (0, 0, 1920, 1080), 540), mark_place(Edge::Bottom, (0, 0, 1920, 1080), 1910)), ((0, 500, 5, 80), (1840, 1075, 80, 5)));
        assert_eq!((DeskColor::from_name("Dock"), DeskColor::from_name(" off "), DeskColor::from_name(""), DeskColor::from_name("Icon")), (DeskColor::Dock, DeskColor::Off, DeskColor::Icon, DeskColor::Icon));
    }
}
