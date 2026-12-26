//! The map of the eight workspaces without its window: where each workspace and each window is on the map, and how the picture zooms between the map and the desktop.
//! It follows `plugins/Workspaces/WorkspaceOverview.ahk`. The map is one big plane: each workspace is a full-size screen on it. A camera looks at the plane. Open and close only move the camera, so the end of a zoom is exactly the real desktop.
//! Not here yet: the items of the map, drags, the commands of the page.

use crate::Rect;

/// The column and the row of each workspace on the plane, from workspace 1 to 8. The middle of the map has no workspace.
pub const CELLS: [(i32, i32); 8] = [(1, 0), (2, 0), (2, 1), (2, 2), (1, 2), (0, 2), (0, 1), (0, 0)];
/// Between the workspaces, in pixels of the map, when the settings have none.
pub const GAP: i32 = 16;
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
}

impl Map {
    /// As large as three screens and four gaps allow.
    pub fn zoom(&self) -> f64 {
        let (width, height) = (f64::from(self.screen.width), f64::from(self.screen.height));
        ((width - 4.0 * f64::from(self.gap_x)) / (3.0 * width)).min((height - 4.0 * f64::from(self.gap_y)) / (3.0 * height))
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
        let (last, zoom) = (self.plane_rect(2, 2), self.zoom());
        let (width, height) = (f64::from(self.screen.width) / zoom, f64::from(self.screen.height) / zoom);
        Camera { left: (last.left + last.width - width) / 2.0, top: (last.top + last.height - height) / 2.0, width }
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

#[cfg(test)]
mod tests {
    use super::*;

    fn map() -> Map {
        Map { screen: Rect { left: 0, top: 0, width: 1920, height: 1080 }, gap_x: 16, gap_y: 44 }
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
