//! The two more windows of the clipboard history without their windows: the screenshot editor and the small preview after a screenshot. It follows `plugins/Clipboard/ClipboardEditor.ahk` and `plugins/Clipboard/ScreenshotThumb.ahk`.
//! The sizes are for a screen at 100 %. The ones of the preview are the same as in `plugins/Clipboard/ui/src/thumb/Thumb.svelte`.

use crate::Rect;

const EDITOR_WIDTH: i32 = 1200;
const EDITOR_HEIGHT: i32 = 800;
/// The part of the work area that the editor can take at its first place.
const EDITOR_AREA_PART: f64 = 0.9;
const THUMB_WIDTH: i32 = 264;
const PICTURE_MIN: i32 = 60;
const PICTURE_MAX: i32 = 170;
const PADDING: i32 = 8;
const GAP: i32 = 6;
const BUTTONS: i32 = 28;
/// The room between the preview and the edges of the work area.
const MARGIN: i32 = 16;
/// The preview looks at the pointer this often.
pub const THUMB_TICK_MS: u64 = 200;
/// After the pointer leaves the preview, it stays at least this long.
const LEAVE_MS: i64 = 1500;
/// The command names of the setting `ThumbnailCommands` with their texts. `editor1`, `editor2` and so on are the programs of the setting `ImageEditors`.
const LABELS: [(&str, &str); 6] = [("edit", "Edit"), ("copy", "Copy again"), ("saveAs", "Save as..."), ("panel", "Show in the clipboard panel"), ("delete", "Delete"), ("close", "Close")];

/// The corner of the work area for the preview.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Corner {
    pub is_left: bool,
    pub is_top: bool,
}

impl Corner {
    /// `bottomRight`, `bottomLeft`, `topRight` or `topLeft`. Another text is the bottom right corner.
    pub fn read(text: &str) -> Corner {
        let text = text.trim().to_lowercase();
        Corner { is_left: text.ends_with("left"), is_top: text.starts_with("top") }
    }
}

/// What the user wants with the result of the editor.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ResultUse {
    /// To the history and the clipboard, and the editor closes.
    Done,
    /// To the history and the clipboard, and the editor stays.
    Copy,
    SaveAs,
}

/// The parts of a result text of the editor page, `png|<use>|<Base64 of the PNG file>`. None for another text.
pub fn editor_result(text: &str) -> Option<(ResultUse, &str)> {
    let (name, encoded) = text.strip_prefix("png|")?.split_once('|')?;
    let result_use = match name {
        "done" => ResultUse::Done,
        "copy" => ResultUse::Copy,
        "saveAs" => ResultUse::SaveAs,
        _ => return None,
    };
    (!encoded.is_empty()).then_some((result_use, encoded))
}

/// The first rectangle of the editor: in the middle of the work area, not larger than a part of it.
pub fn editor_place(area: Rect, scale: f64) -> Rect {
    let fitted = |size: i32, room: i32| ((f64::from(size) * scale).round() as i32).min((f64::from(room) * EDITOR_AREA_PART).round() as i32);
    let (width, height) = (fitted(EDITOR_WIDTH, area.width), fitted(EDITOR_HEIGHT, area.height));
    Rect { left: area.left + (area.width - width) / 2, top: area.top + (area.height - height) / 2, width, height }
}

/// The number of the editor of a command name such as `editor2`. None for another name.
pub fn editor_number(id: &str) -> Option<usize> {
    let digits = id.get(..6).filter(|start| start.eq_ignore_ascii_case("editor")).map(|_| &id[6..])?;
    ((1..=3).contains(&digits.len()) && digits.bytes().all(|digit| digit.is_ascii_digit())).then(|| digits.parse().ok()).flatten()
}

/// The commands of the setting, in its order, each with its id and its text. A name that is not known, a second copy of a name and an editor number without a program are left out.
pub fn thumb_commands(setting: &str, editors: &[(String, String)]) -> Vec<(String, String)> {
    let mut commands: Vec<(String, String)> = Vec::new();
    for name in setting.split(',').map(|name| name.trim_matches([' ', '\t'])) {
        let known = LABELS.iter().find(|(id, _)| id.eq_ignore_ascii_case(name)).map(|(id, label)| (id.to_string(), label.to_string()));
        let editor = || {
            let number = editor_number(name)?;
            let (editor_name, _) = editors.get(number.checked_sub(1)?)?;
            Some((format!("editor{number}"), format!("Open in {editor_name}")))
        };
        if let Some(command) = known.or_else(editor) {
            if commands.iter().all(|(id, _)| *id != command.0) {
                commands.push(command);
            }
        }
    }
    commands
}

/// The rectangle of the preview in a corner of the work area. The window is as high as the picture needs.
pub fn thumb_place(area: Rect, scale: f64, corner: Corner, picture: (i32, i32), command_count: usize) -> Rect {
    let scaled = |size: i32| (f64::from(size) * scale).round() as i32;
    let box_width = THUMB_WIDTH - 2 * PADDING;
    let box_height = ((f64::from(box_width) * f64::from(picture.1) / f64::from(picture.0.max(1))).round() as i32).clamp(PICTURE_MIN, PICTURE_MAX);
    let width = scaled(THUMB_WIDTH).min(area.width);
    let height = scaled(box_height + 2 * PADDING + if command_count > 0 { GAP + BUTTONS } else { 0 }).min(area.height);
    let margin = scaled(MARGIN);
    let left = if corner.is_left { area.left + margin } else { area.left + area.width - margin - width };
    let top = if corner.is_top { area.top + margin } else { area.top + area.height - margin - height };
    Rect { left: left.max(area.left), top: top.max(area.top), width, height }
}

/// The time that is left after one look at the pointer. It does not run while the pointer is over the preview, and the preview stays a moment after the pointer leaves.
pub fn thumb_remaining(remaining_ms: i64, is_pointer_over: bool) -> i64 {
    if is_pointer_over { remaining_ms.max(LEAVE_MS) } else { remaining_ms - THUMB_TICK_MS as i64 }
}

pub fn is_inside(place: Rect, point: (i32, i32)) -> bool {
    (place.left..place.left + place.width).contains(&point.0) && (place.top..place.top + place.height).contains(&point.1)
}

#[cfg(test)]
mod tests {
    use super::*;

    const AREA: Rect = Rect { left: 0, top: 0, width: 1920, height: 1040 };

    #[test]
    fn the_result_of_the_editor_is_read() {
        assert_eq!(editor_result("png|done|QUJD"), Some((ResultUse::Done, "QUJD")));
        assert_eq!(editor_result("png|copy|QQ=="), Some((ResultUse::Copy, "QQ==")));
        assert_eq!(editor_result("png|saveAs|a|b"), Some((ResultUse::SaveAs, "a|b")));
        for text in ["", "png|done|", "png|Done|QUJD", "png|delete|QUJD", "gif|done|QUJD", "png|done", "xpng|done|QUJD"] {
            assert_eq!(editor_result(text), None, "{text}");
        }
    }

    #[test]
    fn the_editor_starts_in_the_middle() {
        assert_eq!(editor_place(AREA, 1.0), Rect { left: 360, top: 120, width: 1200, height: 800 });
        assert_eq!(editor_place(AREA, 1.5), Rect { left: 96, top: 52, width: 1728, height: 936 });
        assert_eq!(editor_place(Rect { left: -800, top: 100, width: 800, height: 600 }, 1.0), Rect { left: -760, top: 130, width: 720, height: 540 });
    }

    #[test]
    fn the_commands_of_the_preview_come_from_the_setting() {
        let editors = [("Paint".to_string(), "mspaint.exe".to_string()), ("GIMP".to_string(), "gimp.exe".to_string())];
        let ids = |setting: &str| thumb_commands(setting, &editors).into_iter().map(|(id, _)| id).collect::<Vec<_>>().join(" ");
        assert_eq!(ids("edit, saveAs, panel, delete"), "edit saveAs panel delete");
        assert_eq!(ids(" SAVEAS ,edit,, saveas, nothing, Editor2, editor3, editor0, editor02, editorx, close"), "saveAs edit editor2 close");
        assert_eq!(ids(""), "");
        assert_eq!(thumb_commands("editor1,copy", &editors), [("editor1".to_string(), "Open in Paint".to_string()), ("copy".to_string(), "Copy again".to_string())]);
        assert_eq!((editor_number("editor12"), editor_number("EDITOR3"), editor_number("editor"), editor_number("editor1234"), editor_number("edit"), editor_number("éditor1")), (Some(12), Some(3), None, None, None, None));
    }

    #[test]
    fn the_preview_stays_in_its_corner() {
        let corner = Corner::read;
        assert_eq!(corner("bottomRight"), Corner { is_left: false, is_top: false });
        assert_eq!((corner(" TopLeft "), corner("nonsense")), (Corner { is_left: true, is_top: true }, Corner { is_left: false, is_top: false }));
        // 248 * 1080 / 1920 is 140 (rounded), with the padding and the buttons 190.
        assert_eq!(thumb_place(AREA, 1.0, corner("bottomRight"), (1920, 1080), 4), Rect { left: 1640, top: 834, width: 264, height: 190 });
        assert_eq!(thumb_place(AREA, 1.0, corner("topLeft"), (1920, 1080), 0), Rect { left: 16, top: 16, width: 264, height: 156 });
        // A high picture and a flat one keep to the limits, and a scaled screen makes all larger.
        assert_eq!(thumb_place(AREA, 1.5, corner("bottomLeft"), (100, 2000), 1), Rect { left: 24, top: 686, width: 396, height: 330 });
        assert_eq!(thumb_place(AREA, 1.0, corner("topRight"), (2000, 10), 1).height, 110);
        assert_eq!(thumb_place(Rect { left: 100, top: 50, width: 200, height: 120 }, 1.0, corner("bottomRight"), (0, 0), 1), Rect { left: 100, top: 50, width: 200, height: 110 });
    }

    #[test]
    fn the_preview_waits_while_the_pointer_is_over_it() {
        assert_eq!((thumb_remaining(6000, false), thumb_remaining(100, false)), (5800, -100));
        assert_eq!((thumb_remaining(6000, true), thumb_remaining(100, true), thumb_remaining(-100, true)), (6000, 1500, 1500));
        let place = Rect { left: 10, top: 20, width: 30, height: 40 };
        assert!(is_inside(place, (10, 20)) && is_inside(place, (39, 59)) && !is_inside(place, (40, 59)) && !is_inside(place, (39, 60)) && !is_inside(place, (9, 20)));
    }
}
