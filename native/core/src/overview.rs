//! The map of the eight workspaces without its window: where each workspace and each window is on the map, and how the picture zooms between the map and the desktop.
//! It follows `plugins/Workspaces/WorkspaceOverview.ahk`. The map is one big plane: each workspace is a full-size screen on it. A camera looks at the plane. Open and close only move the camera, so the end of a zoom is exactly the real desktop.
//! It also makes the list of the windows on the map and the state message for the page.
//! The drags on the map are in `map_drag.rs`.

use crate::actions::{Action, Module};
use crate::dock::Edge;
use crate::json::{object, Json};
use crate::quick::QuickMode;
use crate::snap::Edges;
use crate::{Rect, WindowId};

/// The column and the row of each workspace on the plane, from workspace 1 to 8. The middle of the map has no workspace.
pub const CELLS: [(i32, i32); 8] = [(1, 0), (2, 0), (2, 1), (2, 2), (1, 2), (0, 2), (0, 1), (0, 0)];
/// Between the workspaces and at the screen edges, in pixels of the page (96 DPI), when the settings have none.
pub const GAP: i32 = 40;
/// The frame of a window is inside its rectangle on the map, so its picture is smaller by this much.
pub const FRAME: f64 = 4.0;

/// A rectangle on the plane.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PlaneRect {
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

/// The part of the plane that fills the screen. Its height follows from the shape of the screen.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Camera {
    pub left: f64,
    pub top: f64,
    pub width: f64,
}

/// Where a live picture of a window goes on the screen, and which part of the window it shows.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Picture {
    /// On the screen of the map.
    pub place: Rect,
    /// The part of the source, in pixels of the source. None is the whole window.
    pub source: Option<Rect>,
}

/// The map for one screen and one pair of gaps.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Map {
    pub screen: Rect,
    /// The gaps across and between the rows, in pixels of the map.
    pub gap_x: i32,
    pub gap_y: i32,
    /// The room that the dock and the quick panel take at the edges of the screen. The map is in the middle of the rest.
    pub room: Room,
}

/// Pixels at the four edges of the screen that the map leaves free.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Room {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl Map {
    /// The map with the room of the dock above it and of the quick panel, and the strip of the quick panel in pixels of the map window.
    /// `dock`: the edge of the dock and its room. The quick panel is a strip as wide as the dock at the other side (at the right when the dock is at the top or the bottom); without a dock it is `quick_size` wide. With `QuickMode::Auto` it comes only when the map leaves that much room anyway, so the workspaces do not get smaller.
    pub fn with_rooms(screen: Rect, gap: i32, dock: Option<(Edge, i32)>, quick: QuickMode, quick_size: i32) -> (Map, Option<Rect>) {
        let mut map = Map { screen, gap_x: gap, gap_y: gap, room: Room::default() };
        if let Some((edge, size)) = dock {
            match edge {
                Edge::Left => map.room.left = size,
                Edge::Right => map.room.right = size,
                Edge::Top => map.room.top = size,
                Edge::Bottom => map.room.bottom = size,
            }
        }
        if quick == QuickMode::Off {
            return (map, None);
        }
        let size = dock.map_or(quick_size, |(_, size)| size);
        let free = f64::from(screen.width - map.room.left - map.room.right) - 3.0 * f64::from(screen.width) * map.zoom() - 4.0 * f64::from(gap);
        if quick == QuickMode::Auto && free < f64::from(size) {
            return (map, None);
        }
        let is_left = matches!(dock, Some((Edge::Right, _)));
        if is_left {
            map.room.left += size;
        } else {
            map.room.right += size;
        }
        let left = if is_left { map.room.left - size } else { screen.width - map.room.right };
        (map, Some(Rect { left, top: 0, width: size, height: screen.height }))
    }

    /// As large as three screens and four gaps allow.
    pub fn zoom(&self) -> f64 {
        let (width, height) = (f64::from(self.screen.width), f64::from(self.screen.height));
        let (across, down) = (f64::from(self.room.left + self.room.right), f64::from(self.room.top + self.room.bottom));
        ((width - across - 4.0 * f64::from(self.gap_x)) / (3.0 * width)).min((height - down - 4.0 * f64::from(self.gap_y)) / (3.0 * height))
    }

    /// The place of a screen on the plane, by column and row.
    pub fn plane_rect(&self, column: i32, row: i32) -> PlaneRect {
        let (zoom, width, height) = (self.zoom(), f64::from(self.screen.width), f64::from(self.screen.height));
        PlaneRect { left: f64::from(column) * (width + f64::from(self.gap_x) / zoom), top: f64::from(row) * (height + f64::from(self.gap_y) / zoom), width, height }
    }

    /// The place of a workspace (1 to 8) on the plane.
    pub fn cell_rect(&self, workspace: u8) -> PlaneRect {
        let (column, row) = CELLS[usize::from(workspace.clamp(1, 8)) - 1];
        self.plane_rect(column, row)
    }

    /// The place on the plane of a window with this frame on the desktop.
    pub fn item_rect(&self, workspace: u8, frame: Rect) -> PlaneRect {
        let cell = self.cell_rect(workspace);
        PlaneRect { left: cell.left + f64::from(frame.left - self.screen.left), top: cell.top + f64::from(frame.top - self.screen.top), width: f64::from(frame.width), height: f64::from(frame.height) }
    }

    /// The camera that shows one workspace as the desktop.
    pub fn camera_of(&self, workspace: u8) -> Camera {
        let cell = self.cell_rect(workspace);
        Camera { left: cell.left, top: cell.top, width: cell.width }
    }

    /// The camera that shows the whole map in the middle of the screen.
    pub fn map_camera(&self) -> Camera {
        let (last, zoom, room) = (self.plane_rect(2, 2), self.zoom(), self.room);
        // The middle of the screen without the room of the dock and the quick panel.
        let middle_x = f64::from(room.left) + f64::from(self.screen.width - room.left - room.right) / 2.0;
        let middle_y = f64::from(room.top) + f64::from(self.screen.height - room.top - room.bottom) / 2.0;
        Camera { left: (last.left + last.width) / 2.0 - middle_x / zoom, top: (last.top + last.height) / 2.0 - middle_y / zoom, width: f64::from(self.screen.width) / zoom }
    }

    /// A rectangle of the plane as the camera shows it, in pixels from the corner of the map window.
    pub fn to_screen(&self, camera: Camera, rect: PlaneRect) -> Rect {
        let zoom = f64::from(self.screen.width) / camera.width;
        let round = |value: f64| value.round() as i32;
        Rect { left: round((rect.left - camera.left) * zoom), top: round((rect.top - camera.top) * zoom), width: round(rect.width * zoom), height: round(rect.height * zoom) }
    }

    /// The workspace under a point of the map, when the camera shows the whole map.
    pub fn workspace_at(&self, x: i32, y: i32) -> Option<u8> {
        let camera = self.map_camera();
        (1..=8u8).find(|workspace| {
            let cell = self.to_screen(camera, self.cell_rect(*workspace));
            x >= cell.left && x < cell.left + cell.width && y >= cell.top && y < cell.top + cell.height
        })
    }

    /// From a point of the map to the same point on the desktop of a workspace.
    pub fn to_desktop(&self, workspace: u8, x: i32, y: i32) -> (f64, f64) {
        let (camera, cell, zoom) = (self.map_camera(), self.cell_rect(workspace), self.zoom());
        (camera.left + f64::from(x) / zoom - cell.left + f64::from(self.screen.left), camera.top + f64::from(y) / zoom - cell.top + f64::from(self.screen.top))
    }

    /// From the desktop of a workspace to the plane.
    pub fn to_plane(&self, workspace: u8, rect: &Edges) -> Edges {
        let cell = self.cell_rect(workspace);
        rect.shift(cell.left - f64::from(self.screen.left), cell.top - f64::from(self.screen.top))
    }

    /// From the plane to the desktop of a workspace.
    pub fn from_plane(&self, workspace: u8, rect: &Edges) -> Edges {
        let cell = self.cell_rect(workspace);
        rect.shift(f64::from(self.screen.left) - cell.left, f64::from(self.screen.top) - cell.top)
    }

    /// A rectangle on the desktop of a workspace, as the map shows it.
    pub fn on_map(&self, workspace: u8, rect: &Edges) -> Rect {
        let plane = self.to_plane(workspace, rect);
        self.to_screen(self.map_camera(), PlaneRect { left: plane.left, top: plane.top, width: plane.width(), height: plane.height() })
    }

    /// The camera on the way from one camera to another. `part` is from 0 to 1; the move is fast first and slow at the end.
    pub fn camera_between(&self, from: Camera, to: Camera, part: f64) -> Camera {
        let eased = 1.0 - (1.0 - part.clamp(0.0, 1.0)).powi(3);
        let mix = |start: f64, end: f64| start + (end - start) * eased;
        Camera { left: mix(from.left, to.left), top: mix(from.top, to.top), width: mix(from.width, to.width) }
    }

    /// The width of the frame around a window for this camera. The frames grow with the zoom, so an opened workspace is exactly the desktop.
    pub fn frame_width(&self, camera: Camera) -> f64 {
        let width = f64::from(self.screen.width);
        FRAME * (camera.width - width) / (width / self.zoom() - width)
    }

    /// The picture of a window for this camera. `framed`: the window has a frame on the map, so its picture is smaller. `clipped`: a window that hangs over the edge of its screen must not cover the next workspace.
    /// `source_size` is the size of the window that Windows gives the picture from. None when nothing of the window is on its workspace.
    pub fn picture(&self, camera: Camera, workspace: u8, frame: Rect, framed: bool, clipped: bool, source_size: (i32, i32)) -> Option<Picture> {
        let mut rect = self.to_screen(camera, self.item_rect(workspace, frame));
        if framed {
            let inset = self.frame_width(camera).round() as i32;
            rect = Rect { left: rect.left + inset, top: rect.top + inset, width: (rect.width - 2 * inset).max(1), height: (rect.height - 2 * inset).max(1) };
        }
        if !clipped {
            return Some(Picture { place: rect, source: None });
        }
        let clip = self.to_screen(camera, self.cell_rect(workspace));
        let (left, top) = (rect.left.max(clip.left), rect.top.max(clip.top));
        let (right, bottom) = ((rect.left + rect.width).min(clip.left + clip.width), (rect.top + rect.height).min(clip.top + clip.height));
        if right <= left || bottom <= top {
            return None;
        }
        let place = Rect { left, top, width: right - left, height: bottom - top };
        if place == rect {
            return Some(Picture { place, source: None });
        }
        let (scale_x, scale_y) = (f64::from(source_size.0) / f64::from(rect.width), f64::from(source_size.1) / f64::from(rect.height));
        let round = |value: f64| value.round() as i32;
        Some(Picture { place, source: Some(Rect { left: round(f64::from(left - rect.left) * scale_x), top: round(f64::from(top - rect.top) * scale_y), width: round(f64::from(right - left) * scale_x), height: round(f64::from(bottom - top) * scale_y) }) })
    }
}

/// One window as the map needs it. The backend reads it.
#[derive(Clone, Debug, PartialEq)]
pub struct MapWindow {
    pub id: WindowId,
    pub root: WindowId,
    pub workspace: u8,
    /// The frame that the user sees, without the invisible borders of Windows.
    pub frame: Rect,
    pub minimized: bool,
    pub maximized: bool,
    pub everywhere: bool,
    /// The program of the window is on all workspaces by the settings.
    pub always: bool,
    /// The workspace of the window rule of its program, or 0.
    pub ruled: u8,
    pub title: String,
    /// The name of the program file.
    pub app: String,
    /// The window fills its monitor.
    pub full: bool,
    /// The window is always on top.
    pub pinned: bool,
    /// The window had the focus on its workspace.
    pub focused: bool,
}

/// A window on the map.
#[derive(Clone, Debug, PartialEq)]
pub struct Item {
    pub window: MapWindow,
    /// An owned window without a title is a shadow or a tool part of its owner, not a window for the user: it has no name on the map.
    pub labelled: bool,
    /// A window that fills its monitor has a frame only when it is always on top.
    pub framed: bool,
    /// The window is wholly behind a larger one. On the map it is directly above that one, so the user can take it.
    pub covered: bool,
}

/// True when a window is wholly behind a clearly larger one. Only the part on the screen counts.
pub fn is_behind(rect: Rect, other: Rect, screen: Rect) -> bool {
    let edges = |rect: Rect| (rect.left, rect.top, rect.left + rect.width, rect.top + rect.height);
    let ((left, top, right, bottom), other_edges, screen_edges) = (edges(rect), edges(other), edges(screen));
    f64::from(rect.width) * f64::from(rect.height) < 0.9 * f64::from(other.width) * f64::from(other.height) && left.max(screen_edges.0) >= other_edges.0 && top.max(screen_edges.1) >= other_edges.1 && right.min(screen_edges.2) <= other_edges.2 && bottom.min(screen_edges.3) <= other_edges.3
}

/// The windows of the map from the bottom to the top, as Windows draws the pictures. `windows` has the top window first, as the switcher reads them.
pub fn items(windows: Vec<MapWindow>, screen: Rect) -> Vec<Item> {
    let mut items: Vec<Item> = windows
        .into_iter()
        .rev()
        .map(|window| {
            let labelled = !window.title.is_empty() || window.root == window.id;
            Item { labelled, framed: labelled && (!window.full || window.pinned), covered: false, window }
        })
        .collect();
    // A covered window comes directly above the highest window that covers it. Only on the map: the desktop does not change.
    for place in (0..items.len()).rev() {
        let item = &items[place];
        let covers = |other: &Item| item.labelled && other.labelled && other.window.workspace == item.window.workspace && !item.window.minimized && !other.window.minimized && is_behind(item.window.frame, other.window.frame, screen);
        if let Some(above) = (place + 1..items.len()).rev().find(|other| covers(&items[*other])) {
            let mut item = items.remove(place);
            item.covered = true;
            items.insert(above, item);
        }
    }
    items
}

pub(crate) fn page_rect(rect: Rect) -> Json {
    object([("left", rect.left.into()), ("top", rect.top.into()), ("width", rect.width.into()), ("height", rect.height.into())])
}

impl Map {
    /// The state message for the page: all places in pixels of the map, the top window first. `looks` has the name and the color of each workspace from 1 to 8. `settings` is the settings object of the page.
    /// `rule`: the card "Make a rule" while it is open (`recent`, `pick`, `matches`, `problem`). `quick`: the strip of the quick panel and its items for the page.
    pub fn state(&self, items: &[Item], looks: &[(String, String)], active: u8, settings: Json, rule: Option<&Json>, quick: Option<(Rect, Json)>) -> Json {
        let camera = self.map_camera();
        let cells = (1..=8u8).map(|workspace| {
            let (name, color) = looks.get(usize::from(workspace) - 1).cloned().unwrap_or_default();
            object([("workspace", workspace.into()), ("rect", page_rect(self.to_screen(camera, self.cell_rect(workspace)))), ("name", name.into()), ("color", color.into()), ("active", (workspace == active).into())])
        });
        let windows = items.iter().rev().map(|item| {
            let window = &item.window;
            Json::Object(
                [
                    ("id", window.id.into()),
                    ("workspace", window.workspace.into()),
                    ("rect", page_rect(self.to_screen(camera, self.item_rect(window.workspace, window.frame)))),
                    ("title", window.title.as_str().into()),
                    ("minimized", window.minimized.into()),
                    ("pinned", window.pinned.into()),
                    ("full", window.full.into()),
                    ("framed", item.framed.into()),
                    ("focused", window.focused.into()),
                    ("labelled", item.labelled.into()),
                    ("covered", item.covered.into()),
                    ("maximized", window.maximized.into()),
                    ("everywhere", window.everywhere.into()),
                    ("always", i32::from(window.always).into()),
                    ("ruled", window.ruled.into()),
                    ("app", window.app.as_str().into()),
                ]
                .into_iter()
                .map(|(name, value): (&str, Json)| (name.to_string(), value))
                .collect(),
            )
        });
        let mut state = object([("cells", cells.collect::<Vec<_>>().into()), ("height", self.screen.height.into()), ("center", page_rect(self.to_screen(camera, self.plane_rect(1, 1)))), ("items", windows.collect::<Vec<_>>().into()), ("settings", settings)]);
        if let (Json::Object(fields), Some((rect, items))) = (&mut state, quick) {
            fields.push(("quick".to_string(), object([("rect", page_rect(rect)), ("items", items)])));
        }
        if let (Json::Object(fields), Some(rule)) = (&mut state, rule) {
            fields.push(("rule".to_string(), rule.clone()));
        }
        object([("type", "state".into()), ("state", state)])
    }
}

/// The action that opens and closes the map. A backend gives the function that does it.
pub struct OverviewModule {
    pub toggle: std::rc::Rc<dyn Fn()>,
    /// Opens the card "Make a rule" for a window, or without one. With the control that finds the window. None: no action for it.
    pub make_rule: Option<MakeRule>,
}

/// The control that finds the window of the action, and the function that opens the rule card.
pub type MakeRule = (std::rc::Rc<dyn crate::window_actions::WindowControl>, std::rc::Rc<dyn Fn(Option<WindowId>)>);

impl Module for OverviewModule {
    fn id(&self) -> &'static str {
        "WorkspaceOverview"
    }

    fn actions(&self) -> Vec<Action> {
        let toggle = self.toggle.clone();
        let mut actions = vec![Action {
            name: "ToggleWorkspaceOverview",
            description: "Open or close the workspace overview",
            params: vec![],
            handler: Box::new(move |_| {
                toggle();
                Ok(true)
            }),
        }];
        if let Some((control, make_rule)) = self.make_rule.clone() {
            actions.push(Action {
                name: "MakeWindowRule",
                description: "Open the overview with a card for a rule of the window: open on a workspace, on all workspaces, do not manage, or close at once",
                params: vec![crate::window_actions::window_param()],
                handler: Box::new(move |invocation| {
                    make_rule(crate::window_actions::target(control.as_ref(), &[], invocation).map_err(|problem| format!("MakeWindowRule: {problem}"))?);
                    Ok(true)
                }),
            });
        }
        actions
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn map() -> Map {
        Map { screen: Rect { left: 0, top: 0, width: 1920, height: 1080 }, gap_x: 16, gap_y: 44, room: Room::default() }
    }

    #[test]
    fn the_camera_of_a_workspace_shows_exactly_the_desktop() {
        let map = map();
        for workspace in 1..=8 {
            let camera = map.camera_of(workspace);
            assert_eq!(map.to_screen(camera, map.cell_rect(workspace)), map.screen);
            let frame = Rect { left: 100, top: 50, width: 800, height: 600 };
            assert_eq!(map.picture(camera, workspace, frame, true, true, (800, 600)), Some(Picture { place: frame, source: None }), "no frame and no clip on the desktop");
        }
        assert_eq!(map.frame_width(map.map_camera()), FRAME);
    }

    #[test]
    fn the_map_is_in_the_middle_with_the_gaps_around_the_workspaces() {
        let map = map();
        // The height decides: (1080 - 4 * 44) / (3 * 1080).
        assert!((map.zoom() - 904.0 / 3240.0).abs() < 1e-12);
        let camera = map.map_camera();
        let cells: Vec<Rect> = (1..=8).map(|workspace| map.to_screen(camera, map.cell_rect(workspace))).collect();
        // Workspace 8 is the top left one, workspace 4 the bottom right one.
        assert_eq!((cells[7].top, cells[7].height), (44, 301));
        assert_eq!(cells[7].left, 1920 - (cells[3].left + cells[3].width), "the same room at the left and at the right");
        assert_eq!(cells[0].left - (cells[7].left + cells[7].width), 16);
        assert_eq!(cells[6].top - (cells[7].top + cells[7].height), 44);
        assert_eq!(cells[3].top + cells[3].height, 1080 - 44);
        assert_eq!(map.workspace_at(cells[0].left + 5, cells[0].top + 5), Some(1));
        assert_eq!(map.workspace_at(960, 540), None, "the middle of the map has no workspace");
        assert_eq!(map.workspace_at(cells[7].left + cells[7].width + 3, cells[7].top + 5), None, "a gap");
        let point = map.to_desktop(1, cells[0].left, cells[0].top);
        assert!(point.0.abs() < 2.0 && point.1.abs() < 2.0, "the corner of a workspace on the map is the corner of its desktop: {point:?}");
    }

    #[test]
    fn the_dock_and_the_quick_panel_take_room_from_the_map() {
        let screen = Rect { left: 0, top: 0, width: 1920, height: 1080 };
        let cells_of = |map: &Map| (1..=8).map(|workspace| map.to_screen(map.map_camera(), map.cell_rect(workspace))).collect::<Vec<Rect>>();
        // A dock at the left: the map is in the middle of the rest. With this gap the height decides the zoom, so the panel has room at the right.
        let (map, quick) = Map::with_rooms(screen, 44, Some((Edge::Left, 60)), QuickMode::Auto, 60);
        assert_eq!((map.room, quick), (Room { left: 60, top: 0, right: 60, bottom: 0 }, Some(Rect { left: 1860, top: 0, width: 60, height: 1080 })));
        let cells = cells_of(&map);
        assert!(((cells[7].left - 60) - (1860 - (cells[3].left + cells[3].width))).abs() <= 1, "the same room between the dock and the map as between the map and the panel");
        assert_eq!((cells[7].top, cells[3].top + cells[3].height), (44, 1080 - 44));
        // A dock at the right has the panel at the left. A dock at the bottom makes the map smaller, and the panel is as wide as the dock is high.
        let (map, quick) = Map::with_rooms(screen, 44, Some((Edge::Right, 60)), QuickMode::On, 60);
        assert_eq!((map.room, quick), (Room { left: 60, top: 0, right: 60, bottom: 0 }, Some(Rect { left: 0, top: 0, width: 60, height: 1080 })));
        let (map, quick) = Map::with_rooms(screen, 44, Some((Edge::Bottom, 70)), QuickMode::Auto, 60);
        assert_eq!((map.room, quick.map(|rect| rect.left)), (Room { left: 0, top: 0, right: 70, bottom: 70 }, Some(1850)));
        let cells = cells_of(&map);
        assert_eq!(cells[3].top + cells[3].height, 1080 - 70 - 44);
        // A screen where the width decides leaves no room: auto gives no panel, on makes the workspaces smaller.
        assert_eq!(Map::with_rooms(screen, 16, Some((Edge::Left, 60)), QuickMode::Auto, 60).1, None, "with a small gap the width decides");
        let tall = Rect { left: 0, top: 0, width: 1000, height: 1080 };
        assert_eq!(Map::with_rooms(tall, 16, None, QuickMode::Auto, 60), (Map { screen: tall, gap_x: 16, gap_y: 16, room: Room::default() }, None));
        let (map, quick) = Map::with_rooms(tall, 16, None, QuickMode::On, 60);
        assert_eq!((map.room.right, quick), (60, Some(Rect { left: 940, top: 0, width: 60, height: 1080 })));
        assert_eq!(Map::with_rooms(screen, 16, None, QuickMode::Off, 60).1, None);
        let message = map.state(&[], &[], 1, Json::Null, None, quick.map(|rect| (rect, Json::List(Vec::new())))).write();
        assert!(message.contains(r#""quick":{"rect":{"left":940,"top":0,"width":60,"height":1080},"items":[]}"#), "{message}");
    }

    #[test]
    fn a_picture_on_the_map_has_a_frame_and_stays_inside_its_workspace() {
        let map = map();
        let camera = map.map_camera();
        let cell = map.to_screen(camera, map.cell_rect(1));
        let whole = map.picture(camera, 1, map.screen, true, true, (1920, 1080)).unwrap();
        assert_eq!(whole, Picture { place: Rect { left: cell.left + 4, top: cell.top + 4, width: cell.width - 8, height: cell.height - 8 }, source: None });
        // The right half of the window hangs over the edge of the screen.
        let hanging = map.picture(camera, 1, Rect { left: 960, top: 0, width: 1920, height: 1080 }, false, true, (1920, 1080)).unwrap();
        assert_eq!(hanging.place.left + hanging.place.width, cell.left + cell.width);
        let source = hanging.source.unwrap();
        assert!(source.left == 0 && (source.width - 960).abs() <= 4 && source.height == 1080, "about the left half of the window: {source:?}");
        assert_eq!(map.picture(camera, 1, Rect { left: 5000, top: 0, width: 300, height: 300 }, false, true, (300, 300)), None);
        assert!(map.picture(camera, 1, Rect { left: 5000, top: 0, width: 300, height: 300 }, false, false, (300, 300)).is_some(), "a dragged window has no clip");
    }

    fn window(id: WindowId, workspace: u8, frame: (i32, i32, i32, i32), title: &str) -> MapWindow {
        MapWindow { id, root: id, workspace, frame: Rect { left: frame.0, top: frame.1, width: frame.2, height: frame.3 }, minimized: false, maximized: false, everywhere: false, always: false, ruled: 0, title: title.to_string(), app: "app.exe".to_string(), full: false, pinned: false, focused: false }
    }

    #[test]
    fn a_covered_window_comes_directly_above_the_window_that_covers_it() {
        let screen = map().screen;
        // The top window first: a big one, another big one, a small one behind both, and a small one of another workspace.
        let mut dialog = window(5, 1, (0, 0, 10, 10), "");
        dialog.root = 1;
        let list = vec![window(1, 1, (0, 0, 1000, 800), "big"), dialog, window(2, 1, (100, 100, 900, 700), "second"), window(3, 1, (200, 200, 300, 200), "small"), window(4, 2, (200, 200, 300, 200), "other")];
        let items = items(list, screen);
        assert_eq!(items.iter().map(|item| item.window.id).collect::<Vec<_>>(), [4, 5, 1, 2, 3], "from the bottom: 2 is behind 1 and came above it, then 3 came above 2, its highest cover");
        assert_eq!(items.iter().map(|item| item.covered).collect::<Vec<_>>(), [false, false, false, true, true]);
        assert!(!items[1].labelled && !items[1].framed, "an owned window without a title has no name and no frame");
        assert!(is_behind(Rect { left: -50, top: 10, width: 100, height: 100 }, Rect { left: 0, top: 0, width: 500, height: 500 }, screen), "only the part on the screen counts");
    }

    #[test]
    fn the_state_message_has_the_cells_and_the_windows_with_the_top_one_first() {
        let map = map();
        let mut full = window(7, 3, (0, 0, 1920, 1080), "full");
        full.full = true;
        let items = items(vec![window(9, 1, (0, 0, 960, 540), "top"), full], map.screen);
        let looks: Vec<(String, String)> = (1..=8).map(|workspace| (if workspace == 3 { "Mail".to_string() } else { String::new() }, String::new())).collect();
        let message = map.state(&items, &looks, 3, object([("middle", "close".into())]), None, None);
        assert_eq!(message.text_of("type"), "state");
        let state = message.get("state").unwrap();
        let cells = state.get("cells").and_then(Json::list).unwrap();
        assert_eq!(cells.len(), 8);
        assert_eq!((cells[2].text_of("name"), cells[2].get("active"), cells[0].get("active")), ("Mail", Some(&Json::Bool(true)), Some(&Json::Bool(false))));
        let windows = state.get("items").and_then(Json::list).unwrap();
        assert_eq!((windows[0].number_of("id"), windows[1].number_of("id")), (Some(9.0), Some(7.0)));
        assert_eq!((windows[1].get("framed"), windows[0].get("framed")), (Some(&Json::Bool(false)), Some(&Json::Bool(true))), "a window that fills its monitor has no frame");
        let (cell, rect) = (cells[0].get("rect").unwrap(), windows[0].get("rect").unwrap());
        assert_eq!((rect.number_of("left"), rect.number_of("top")), (cell.number_of("left"), cell.number_of("top")), "a window in the corner of its desktop is in the corner of its workspace");
        assert_eq!(state.number_of("height"), Some(1080.0));
        assert_eq!(state.get("settings").map(|settings| settings.text_of("middle")), Some("close"));
        assert!(Json::parse(&message.write()).is_ok());
    }

    #[test]
    fn the_zoom_starts_and_ends_at_its_cameras() {
        let map = map();
        let (from, to) = (map.camera_of(3), map.map_camera());
        let near = |one: Camera, other: Camera| (one.left - other.left).abs() < 1e-6 && (one.top - other.top).abs() < 1e-6 && (one.width - other.width).abs() < 1e-6;
        assert!(near(map.camera_between(from, to, 0.0), from) && near(map.camera_between(from, to, 1.0), to));
        let middle = map.camera_between(from, to, 0.5);
        assert!(middle.width > from.width + (to.width - from.width) * 0.8, "fast first");
    }
}
