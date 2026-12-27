//! The border that Haribol draws around a window itself, for a system that draws no colored border: a line, a glow in the border color, or a dark shadow.
//! This file decides where the border is and what its rings are; a backend paints them in a window of its own that takes no clicks (`BorderPainter`).
//! It follows the fallback border of `plugins/WindowManager.ahk`.

use crate::{Rect, WindowId, WindowReader};
use std::collections::HashMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BorderStyle {
    /// A line around the window.
    Outline,
    /// The border color fades out around the window.
    Glow,
    /// As the glow, in black.
    Shadow,
}

/// The settings `WindowBorder...` and `HideBorderWhileMoving` of the section `WindowManager`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BorderLook {
    /// In pixels, from 1 to 10.
    pub thickness: i32,
    /// In percent, from 10 to 100.
    pub opacity: i32,
    /// In pixels, from 0 to 10. Zero draws a square line on the edges of the window.
    pub radius: i32,
    pub style: BorderStyle,
    /// The border is a window of its own and can be one picture late, so it hides while its window moves.
    pub hide_while_moving: bool,
}

impl Default for BorderLook {
    fn default() -> BorderLook {
        BorderLook { thickness: 2, opacity: 60, radius: 8, style: BorderStyle::Outline, hide_while_moving: true }
    }
}

impl BorderLook {
    /// Reads the settings. `get` gives the text of a key of the section `WindowManager`.
    pub fn read(get: impl Fn(&str) -> Option<String>) -> BorderLook {
        let default = BorderLook::default();
        let number = |name: &str, fallback: i32, low: i32, high: i32| get(name).and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(fallback).clamp(low, high);
        BorderLook {
            thickness: number("WindowBorderThickness", default.thickness, 1, 10),
            opacity: number("WindowBorderOpacity", default.opacity, 10, 100),
            radius: number("WindowBorderRadius", default.radius, 0, 10),
            style: match get("WindowBorderStyle").unwrap_or_default().trim().to_ascii_lowercase().as_str() {
                "glow" => BorderStyle::Glow,
                "shadow" => BorderStyle::Shadow,
                _ => BorderStyle::Outline,
            },
            hide_while_moving: get("HideBorderWhileMoving").is_none_or(|text| !matches!(text.trim().to_ascii_lowercase().as_str(), "0" | "false" | "")),
        }
    }

    /// A thin line allows only a small radius.
    fn line_radius(&self) -> i32 {
        self.radius.min((f64::from(self.thickness) * 3.4).floor() as i32)
    }

    fn glow_size(&self) -> i32 {
        6 + 3 * self.thickness
    }

    /// From 0 to 255, for the whole border window.
    pub fn alpha(&self) -> u8 {
        (f64::from(self.opacity) * 2.55).round() as u8
    }
}

/// The sides of `Ring::square_sides`.
pub const LEFT: u8 = 1;
pub const TOP: u8 = 2;
pub const RIGHT: u8 = 4;
pub const BOTTOM: u8 = 8;

/// The place of the border window of one window.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Ring {
    pub place: Rect,
    /// The sides that are on the edge of the window and have square corners.
    pub square_sides: u8,
    /// How far the border window goes out of the window on the other sides.
    pub margin: i32,
}

/// One filled shape of a border: the box without the hole. The boxes are `[left, top, right, bottom]` in the border window; the radii go clockwise from the top left corner.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RingShape {
    pub outer: [i32; 4],
    pub outer_radii: [i32; 4],
    pub hole: [i32; 4],
    pub hole_radii: [i32; 4],
    pub alpha: u8,
}

/// Where the border window is. A system that cannot round a window gets a round line around the window that fills its corners.
/// At the edge of a monitor there is no room, so that side goes inside and has square corners. A glow or a shadow fades out around the window on all sides.
pub fn ring_of(look: &BorderLook, frame: Rect, monitors: &[Rect]) -> Ring {
    if look.style != BorderStyle::Outline {
        let margin = look.glow_size();
        return Ring { place: Rect { left: frame.left - margin, top: frame.top - margin, width: frame.width + 2 * margin, height: frame.height + 2 * margin }, square_sides: 0, margin };
    }
    if look.radius == 0 {
        return Ring { place: frame, square_sides: LEFT | TOP | RIGHT | BOTTOM, margin: 0 };
    }
    let (thickness, right, bottom) = (look.thickness, frame.left + frame.width, frame.top + frame.height);
    let mut sides = 0u8;
    for monitor in monitors {
        let (monitor_right, monitor_bottom) = (monitor.left + monitor.width, monitor.top + monitor.height);
        if frame.left >= monitor_right || right <= monitor.left || frame.top >= monitor_bottom || bottom <= monitor.top {
            continue;
        }
        let near = |first: i32, second: i32| (first - second).abs() < thickness;
        for (is_near, side) in [(near(frame.left, monitor.left), LEFT), (near(frame.top, monitor.top), TOP), (near(right, monitor_right), RIGHT), (near(bottom, monitor_bottom), BOTTOM)] {
            if is_near {
                sides |= side;
            }
        }
    }
    let out = |side: u8| if sides & side != 0 { 0 } else { thickness };
    let (left, top) = (frame.left - out(LEFT), frame.top - out(TOP));
    Ring { place: Rect { left, top, width: right + out(RIGHT) - left, height: bottom + out(BOTTOM) - top }, square_sides: sides, margin: thickness }
}

/// A full screen window: it has no visible edges, so it gets no border.
fn fills_monitor(frame: &Rect, monitors: &[Rect]) -> bool {
    let near = |first: i32, second: i32| (first - second).abs() <= 2;
    monitors.iter().any(|monitor| near(frame.left, monitor.left) && near(frame.top, monitor.top) && near(frame.left + frame.width, monitor.left + monitor.width) && near(frame.top + frame.height, monitor.top + monitor.height))
}

/// The shapes of a border, the first one nearest to the window.
pub fn shapes_of(look: &BorderLook, ring: &Ring) -> Vec<RingShape> {
    let (width, height) = (ring.place.width.max(1), ring.place.height.max(1));
    if look.style == BorderStyle::Outline {
        let thickness = look.thickness.min(width.min(height) / 2);
        let (sides, radius) = (ring.square_sides, if ring.square_sides == LEFT | TOP | RIGHT | BOTTOM { 0 } else { look.line_radius() });
        // A corner at a square side stays square. The hole is round too: the border lies on the square corner of the window, so the window looks round.
        let corner = |both: u8| if sides & both != 0 { 0 } else { radius };
        let outer_radii = [corner(LEFT | TOP), corner(TOP | RIGHT), corner(RIGHT | BOTTOM), corner(BOTTOM | LEFT)];
        return vec![RingShape { outer: [0, 0, width, height], outer_radii, hole: [thickness, thickness, width - thickness, height - thickness], hole_radii: outer_radii.map(|radius| (radius - thickness).max(0)), alpha: 255 }];
    }
    // Each ring is one pixel wide and fainter outward. The first hole is the square window itself.
    let margin = ring.margin;
    (0..margin)
        .map(|step| {
            let fade = 1.0 - f64::from(step) / f64::from(margin);
            RingShape {
                outer: [margin - step - 1, margin - step - 1, width - margin + step + 1, height - margin + step + 1],
                outer_radii: [step + 1; 4],
                hole: [margin - step, margin - step, width - margin + step, height - margin + step],
                hole_radii: [step; 4],
                alpha: (230.0 * fade * fade).round() as u8,
            }
        })
        .collect()
}

/// Paints the borders. Each operating system has its own painter; a border window takes no clicks and no focus.
pub trait BorderPainter {
    /// Puts the border of a window at this place. `shapes` is Some when the border needs a new picture: a new size, a new color or the first show. The color is 0xRRGGBB, `alpha` is for the whole border.
    /// False: the border cannot show, and the caller forgets it.
    fn show(&mut self, id: WindowId, place: Rect, shapes: Option<&[RingShape]>, color: u32, alpha: u8) -> bool;
    /// Hides the border; it can show again.
    fn hide(&mut self, id: WindowId);
    /// The border is gone.
    fn remove(&mut self, id: WindowId);
}

struct Drawn {
    color: u32,
    frame: Option<Rect>,
    /// The size and the sides of the last picture.
    shape: Option<(i32, i32, u8, i32)>,
    is_visible: bool,
    /// The time of the last move, while the border hides for it.
    moved_at: Option<u64>,
}

/// How long a window must rest before its hidden border comes back, in milliseconds.
pub const REST_MS: u64 = 150;

/// The borders that Haribol draws itself. `update` is called often: it follows the windows, and it is the only place that talks to the painter after `set`.
pub struct OwnBorders {
    pub look: BorderLook,
    drawn: HashMap<WindowId, Drawn>,
}

impl OwnBorders {
    pub fn new(look: BorderLook) -> OwnBorders {
        OwnBorders { look, drawn: HashMap::new() }
    }

    pub fn is_empty(&self) -> bool {
        self.drawn.is_empty()
    }

    /// Gives a window a border of this color, or takes its border away. The next `update` shows it.
    pub fn set(&mut self, id: WindowId, color: Option<u32>, painter: &mut dyn BorderPainter) {
        match color {
            Some(color) => match self.drawn.get_mut(&id) {
                Some(drawn) if drawn.color == color => {}
                Some(drawn) => (drawn.color, drawn.shape) = (color, None),
                None => {
                    self.drawn.insert(id, Drawn { color, frame: None, shape: None, is_visible: false, moved_at: None });
                }
            },
            None => {
                if self.drawn.remove(&id).is_some() {
                    painter.remove(id);
                }
            }
        }
    }

    /// Takes all borders away, for the end of the program.
    pub fn clear(&mut self, painter: &mut dyn BorderPainter) {
        for (id, _) in self.drawn.drain() {
            painter.remove(id);
        }
    }

    /// Puts each border where its window is now. `is_button_down`: the user holds a pointer button, so a moving window is not at rest yet.
    pub fn update(&mut self, reader: &dyn WindowReader, monitors: &[Rect], is_button_down: bool, now_ms: u64, painter: &mut dyn BorderPainter) {
        let look = self.look;
        let mut closed = Vec::new();
        for (id, drawn) in self.drawn.iter_mut() {
            let Some(window) = reader.read_window(*id) else {
                closed.push(*id);
                continue;
            };
            let frame = window.frame.filter(|frame| window.visible && !window.minimized && !window.maximized && !window.cloaked && frame.width > 0 && frame.height > 0 && !fills_monitor(frame, monitors));
            let Some(frame) = frame else {
                if drawn.is_visible {
                    painter.hide(*id);
                    drawn.is_visible = false;
                }
                continue;
            };
            let has_moved = drawn.frame.is_some_and(|before| before != frame);
            if look.hide_while_moving && (has_moved || drawn.moved_at.is_some()) {
                if has_moved || is_button_down {
                    if drawn.is_visible {
                        painter.hide(*id);
                        drawn.is_visible = false;
                    }
                    (drawn.frame, drawn.moved_at) = (Some(frame), Some(now_ms));
                    continue;
                }
                if drawn.moved_at.is_some_and(|at| now_ms.saturating_sub(at) < REST_MS) {
                    continue;
                }
                drawn.moved_at = None;
            } else if drawn.frame == Some(frame) && drawn.is_visible && drawn.shape.is_some() {
                continue;
            }
            let ring = ring_of(&look, frame, monitors);
            let shape = (ring.place.width, ring.place.height, ring.square_sides, ring.margin);
            let shapes = (drawn.shape != Some(shape)).then(|| shapes_of(&look, &ring));
            let color = if look.style == BorderStyle::Shadow { 0 } else { drawn.color };
            if painter.show(*id, ring.place, shapes.as_deref(), color, look.alpha()) {
                (drawn.frame, drawn.shape, drawn.is_visible) = (Some(frame), Some(shape), true);
            } else {
                closed.push(*id);
            }
        }
        for id in closed {
            self.drawn.remove(&id);
            painter.remove(id);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::WindowState;
    use std::cell::RefCell;

    const SCREEN: Rect = Rect { left: 0, top: 0, width: 1920, height: 1080 };

    #[derive(Default)]
    struct FakePainter {
        calls: Vec<String>,
    }

    impl BorderPainter for FakePainter {
        fn show(&mut self, id: WindowId, place: Rect, shapes: Option<&[RingShape]>, color: u32, alpha: u8) -> bool {
            self.calls.push(format!("show {id} {},{} {}x{} {} {color:06x} {alpha}", place.left, place.top, place.width, place.height, shapes.map_or("move".to_string(), |shapes| format!("paint{}", shapes.len()))));
            true
        }
        fn hide(&mut self, id: WindowId) {
            self.calls.push(format!("hide {id}"));
        }
        fn remove(&mut self, id: WindowId) {
            self.calls.push(format!("remove {id}"));
        }
    }

    struct FakeReader {
        windows: RefCell<Vec<WindowState>>,
    }

    impl WindowReader for FakeReader {
        fn read_all(&self) -> Vec<WindowState> {
            self.windows.borrow().clone()
        }
        fn read_window(&self, id: WindowId) -> Option<WindowState> {
            self.windows.borrow().iter().find(|window| window.id == id).cloned()
        }
    }

    fn window(id: WindowId, frame: Rect) -> WindowState {
        WindowState { id, owner: 0, root_owner: id, process_id: 1, title: "Window".to_string(), frame: Some(frame), visible: true, minimized: false, maximized: false, topmost: false, cloaked: false, responsive: true }
    }

    #[test]
    fn a_round_line_goes_around_the_window_and_inside_at_a_monitor_edge() {
        let look = BorderLook::default();
        let ring = ring_of(&look, Rect { left: 100, top: 100, width: 400, height: 300 }, &[SCREEN]);
        assert_eq!(ring, Ring { place: Rect { left: 98, top: 98, width: 404, height: 304 }, square_sides: 0, margin: 2 });
        // Thickness 2 allows a radius of 6.
        assert_eq!(shapes_of(&look, &ring), [RingShape { outer: [0, 0, 404, 304], outer_radii: [6; 4], hole: [2, 2, 402, 302], hole_radii: [4; 4], alpha: 255 }]);
        // A window at the left and the top edge of the monitor.
        let ring = ring_of(&look, Rect { left: 0, top: 1, width: 400, height: 300 }, &[SCREEN]);
        assert_eq!(ring, Ring { place: Rect { left: 0, top: 1, width: 402, height: 302 }, square_sides: LEFT | TOP, margin: 2 });
        assert_eq!(shapes_of(&look, &ring)[0].outer_radii, [0, 0, 6, 0]);
        // Radius 0: a square line on the edges of the window.
        let square = BorderLook { radius: 0, ..look };
        let ring = ring_of(&square, Rect { left: 100, top: 100, width: 400, height: 300 }, &[SCREEN]);
        assert_eq!((ring.place, ring.square_sides, shapes_of(&square, &ring)[0].outer_radii), (Rect { left: 100, top: 100, width: 400, height: 300 }, 15, [0; 4]));
    }

    #[test]
    fn a_glow_fades_out_around_the_window() {
        let look = BorderLook { style: BorderStyle::Glow, thickness: 1, ..BorderLook::default() };
        let ring = ring_of(&look, Rect { left: 100, top: 100, width: 400, height: 300 }, &[SCREEN]);
        assert_eq!(ring, Ring { place: Rect { left: 91, top: 91, width: 418, height: 318 }, square_sides: 0, margin: 9 });
        let shapes = shapes_of(&look, &ring);
        assert_eq!(shapes.len(), 9);
        assert_eq!(shapes[0], RingShape { outer: [8, 8, 410, 310], outer_radii: [1; 4], hole: [9, 9, 409, 309], hole_radii: [0; 4], alpha: 230 });
        assert_eq!((shapes[8].outer, shapes[8].alpha), ([0, 0, 418, 318], 3));
        assert!(shapes.windows(2).all(|pair| pair[0].alpha > pair[1].alpha));
    }

    #[test]
    fn the_settings_are_read_with_their_limits() {
        let get = |name: &str| match name {
            "WindowBorderThickness" => Some("40".to_string()),
            "WindowBorderOpacity" => Some("100".to_string()),
            "WindowBorderStyle" => Some("Shadow".to_string()),
            "HideBorderWhileMoving" => Some("0".to_string()),
            _ => None,
        };
        let look = BorderLook::read(get);
        assert_eq!(look, BorderLook { thickness: 10, opacity: 100, radius: 8, style: BorderStyle::Shadow, hide_while_moving: false });
        assert_eq!((look.alpha(), BorderLook::default().alpha()), (255, 153));
    }

    #[test]
    fn a_border_follows_its_window_and_hides_while_it_moves() {
        let reader = FakeReader { windows: RefCell::new(vec![window(7, Rect { left: 100, top: 100, width: 400, height: 300 })]) };
        let (mut borders, mut painter) = (OwnBorders::new(BorderLook::default()), FakePainter::default());
        borders.set(7, Some(0x00FF_0000), &mut painter);
        borders.update(&reader, &[SCREEN], false, 0, &mut painter);
        borders.update(&reader, &[SCREEN], false, 50, &mut painter);
        assert_eq!(painter.calls, ["show 7 98,98 404x304 paint1 ff0000 153"]);
        // The window moves: the border hides, and comes back when the window rests and no button is down.
        reader.windows.borrow_mut()[0].frame = Some(Rect { left: 200, top: 100, width: 400, height: 300 });
        borders.update(&reader, &[SCREEN], true, 100, &mut painter);
        borders.update(&reader, &[SCREEN], true, 400, &mut painter);
        borders.update(&reader, &[SCREEN], false, 450, &mut painter);
        borders.update(&reader, &[SCREEN], false, 560, &mut painter);
        assert_eq!(painter.calls[1..], ["hide 7", "show 7 198,98 404x304 move ff0000 153"]);
        // A new color paints again. A minimized window has no border. A closed window loses it.
        painter.calls.clear();
        borders.set(7, Some(0x0000_FF00), &mut painter);
        borders.update(&reader, &[SCREEN], false, 600, &mut painter);
        reader.windows.borrow_mut()[0].minimized = true;
        borders.update(&reader, &[SCREEN], false, 650, &mut painter);
        reader.windows.borrow_mut().clear();
        borders.update(&reader, &[SCREEN], false, 700, &mut painter);
        assert_eq!(painter.calls, ["show 7 198,98 404x304 paint1 00ff00 153", "hide 7", "remove 7"]);
        assert!(borders.is_empty());
    }

    #[test]
    fn a_maximized_or_full_screen_window_has_no_border() {
        let normal = Rect { left: 100, top: 100, width: 400, height: 300 };
        let reader = FakeReader { windows: RefCell::new(vec![window(7, normal)]) };
        let (mut borders, mut painter) = (OwnBorders::new(BorderLook { hide_while_moving: false, ..BorderLook::default() }), FakePainter::default());
        borders.set(7, Some(0x00FF_0000), &mut painter);
        borders.update(&reader, &[SCREEN], false, 0, &mut painter);
        reader.windows.borrow_mut()[0].maximized = true;
        borders.update(&reader, &[SCREEN], false, 50, &mut painter);
        reader.windows.borrow_mut()[0].maximized = false;
        borders.update(&reader, &[SCREEN], false, 100, &mut painter);
        reader.windows.borrow_mut()[0].frame = Some(SCREEN);
        borders.update(&reader, &[SCREEN], false, 150, &mut painter);
        assert_eq!(painter.calls, ["show 7 98,98 404x304 paint1 ff0000 153", "hide 7", "show 7 98,98 404x304 move ff0000 153", "hide 7"]);
    }

    #[test]
    fn a_shadow_is_black_and_a_border_goes_away_on_request() {
        let reader = FakeReader { windows: RefCell::new(vec![window(7, Rect { left: 100, top: 100, width: 400, height: 300 })]) };
        let (mut borders, mut painter) = (OwnBorders::new(BorderLook { style: BorderStyle::Shadow, ..BorderLook::default() }), FakePainter::default());
        borders.set(7, Some(0x00FF_0000), &mut painter);
        borders.update(&reader, &[SCREEN], false, 0, &mut painter);
        borders.set(7, None, &mut painter);
        borders.set(8, Some(1), &mut painter);
        borders.clear(&mut painter);
        assert_eq!(painter.calls, ["show 7 88,88 424x324 paint12 000000 153", "remove 7", "remove 8"]);
    }
}
