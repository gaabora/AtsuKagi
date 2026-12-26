//! The icon of the workspaces in the tray, without its window: an arrow from the middle towards the active workspace, in its color.
//! It follows the drawing and the texts of `plugins/Workspaces/WorkspaceTray.ahk`.

use crate::overview::CELLS;

/// The shape of the icon in pixels of a square of `size`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Arrow {
    pub middle: f64,
    pub tip: (f64, f64),
    /// The two ends of the head: back from the tip and to each side.
    pub left: (f64, f64),
    pub right: (f64, f64),
    pub thickness: f64,
    /// The radius of the dot in the middle.
    pub dot: f64,
}

/// The tip goes near the edge, or into the corner for a corner workspace.
pub fn arrow(workspace: u8, size: f64) -> Arrow {
    let cell = CELLS[usize::from(workspace.clamp(1, 8)) - 1];
    let (across, down) = (f64::from(cell.0 - 1), f64::from(cell.1 - 1));
    let length = (across * across + down * down).sqrt();
    let (direction_x, direction_y) = (across / length, down / length);
    let (middle, thickness) = (size / 2.0, (size * 0.13).max(1.6));
    let reach = size / 2.0 - thickness - 1.0;
    let (tip, head) = ((middle + across * reach, middle + down * reach), size * 0.26);
    Arrow {
        middle,
        tip,
        left: (tip.0 - (direction_x - direction_y) * head, tip.1 - (direction_y + direction_x) * head),
        right: (tip.0 - (direction_x + direction_y) * head, tip.1 - (direction_y - direction_x) * head),
        thickness,
        dot: size * 0.13,
    }
}

/// The color of the arrow and of its thin outline, as AARRGGBB. `color` is RRGGBB of the workspace or empty. The outline makes the icon show on a dark and a light taskbar.
pub fn colors(color: &str, is_light: bool) -> (u32, u32) {
    let own = u32::from_str_radix(color, 16).ok().filter(|_| color.len() == 6);
    let main = 0xFF00_0000 | own.unwrap_or(if is_light { 0x20_2020 } else { 0xFF_FFFF });
    (main, if is_light && own.is_none() { 0x90FF_FFFF } else { 0xA000_0000 })
}

/// The text under the pointer.
pub fn tip(active: u8, name: &str) -> String {
    if name.is_empty() {
        format!("Workspace {active}")
    } else {
        format!("Workspace {active}: {name}")
    }
}

/// The line of a workspace in the menu. `&` is a sign of the menu, so a name has it two times.
pub fn menu_label(workspace: u8, name: &str) -> String {
    if name.is_empty() {
        format!("{workspace}. Workspace {workspace}")
    } else {
        format!("{workspace}. {}", name.replace('&', "&&"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_arrow_points_to_the_place_of_the_workspace_on_the_map() {
        // Workspace 1 is at the top of the map.
        let up = arrow(1, 16.0);
        assert_eq!((up.middle, up.tip.0, up.thickness), (8.0, 8.0, 16.0 * 0.13));
        assert!(up.tip.1 < 4.0 && up.left.1 > up.tip.1 && up.right.1 > up.tip.1 && (up.left.0 - 8.0 + up.right.0 - 8.0).abs() < 0.001);
        // Workspace 4 is the corner at the bottom right.
        let corner = arrow(4, 32.0);
        assert!(corner.tip.0 > 26.0 && corner.tip.1 > 26.0 && (corner.tip.0 - corner.tip.1).abs() < 0.001);
        assert!(arrow(7, 16.0).tip.0 < 4.0);
    }

    #[test]
    fn the_colors_and_the_texts_follow_the_workspace() {
        assert_eq!(colors("2080DD", false), (0xFF20_80DD, 0xA000_0000));
        assert_eq!(colors("", false), (0xFFFF_FFFF, 0xA000_0000));
        assert_eq!(colors("", true), (0xFF20_2020, 0x90FF_FFFF));
        assert_eq!(colors("blue", true).0, 0xFF20_2020);
        assert_eq!((tip(3, ""), tip(3, "Mail")), ("Workspace 3".to_string(), "Workspace 3: Mail".to_string()));
        assert_eq!((menu_label(2, ""), menu_label(2, "R&D")), ("2. Workspace 2".to_string(), "2. R&&D".to_string()));
    }
}
