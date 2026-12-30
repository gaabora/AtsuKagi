//! The other windows of the clipboard history without their windows: the screenshot editor, the small preview after a screenshot and the selection of a region of the screen. It follows `plugins/Clipboard/ClipboardEditor.ahk`, `plugins/Clipboard/ScreenshotThumb.ahk` and `plugins/Clipboard/RegionSelect.ahk`.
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

/// A drag that is shorter than this in one direction is a click, and a click takes no picture.
const REGION_MIN: i32 = 3;
/// The room between the selected region and the text with its size.
const LABEL_GAP: i32 = 6;

/// The rectangle between the two ends of a drag, inside `bounds` (all monitors together). None for a drag that is too short.
pub fn region_between(start: (i32, i32), end: (i32, i32), bounds: Rect) -> Option<Rect> {
    let inside = |point: (i32, i32)| (point.0.clamp(bounds.left, bounds.left + bounds.width), point.1.clamp(bounds.top, bounds.top + bounds.height));
    let (start, end) = (inside(start), inside(end));
    let region = Rect { left: start.0.min(end.0), top: start.1.min(end.1), width: (start.0 - end.0).abs(), height: (start.1 - end.1).abs() };
    (region.width >= REGION_MIN && region.height >= REGION_MIN).then_some(region)
}

/// The size of the region as the user reads it.
pub fn region_label(region: Rect) -> String {
    format!("{} x {}", region.width, region.height)
}

/// The corner of the text with the size: under the region, else above it, else inside it at the top.
pub fn label_place(region: Rect, label: (i32, i32), bounds: Rect) -> (i32, i32) {
    let (bottom, edge) = (region.top + region.height, bounds.top + bounds.height);
    let top = if bottom + LABEL_GAP + label.1 <= edge {
        bottom + LABEL_GAP
    } else if region.top - LABEL_GAP - label.1 >= bounds.top {
        region.top - LABEL_GAP - label.1
    } else {
        region.top + LABEL_GAP
    };
    (region.left.min(bounds.left + bounds.width - label.0).max(bounds.left), top)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PartKind {
    Window,
    Monitor,
}

/// A window or a monitor on the screen, at the moment of a screenshot.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ScreenPart {
    pub kind: PartKind,
    pub rect: Rect,
}

/// What the system knows about its picture of all monitors. The pixels stay in the system.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Frame {
    /// All monitors together.
    pub bounds: Rect,
    /// The windows from the top one down, then the monitors. A window has its visible frame, without the part outside of `bounds`.
    pub parts: Vec<ScreenPart>,
    /// The visible frame of the active window.
    pub active: Option<Rect>,
    pub pointer: (i32, i32),
}

/// The part of `rect` that is inside `bounds`. None when nothing of it is inside.
pub fn inside_of(rect: Rect, bounds: Rect) -> Option<Rect> {
    let (left, top) = (rect.left.max(bounds.left), rect.top.max(bounds.top));
    let (right, bottom) = ((rect.left + rect.width).min(bounds.left + bounds.width), (rect.top + rect.height).min(bounds.top + bounds.height));
    (right > left && bottom > top).then_some(Rect { left, top, width: right - left, height: bottom - top })
}

/// The window under the point, else the monitor: the first part of the list that has the point.
pub fn part_at(parts: &[ScreenPart], point: (i32, i32)) -> Option<Rect> {
    parts.iter().map(|part| part.rect).find(|rect| is_inside(*rect, point))
}

/// The monitor with the point. None when the point is on no monitor.
pub fn monitor_at(parts: &[ScreenPart], point: (i32, i32)) -> Option<Rect> {
    parts.iter().filter(|part| part.kind == PartKind::Monitor).map(|part| part.rect).find(|rect| is_inside(*rect, point))
}

/// The frame for the page of the editor (`frame` of the message `picture`): the part of the screenshot, the windows and the monitors, in the pixels of the full picture.
pub fn frame_message(frame: &Frame, chosen: Rect) -> crate::json::Json {
    use crate::json::{object, Json};
    let (x, y) = (|rect: Rect| Json::from(rect.left - frame.bounds.left), |rect: Rect| Json::from(rect.top - frame.bounds.top));
    let area = |part: &ScreenPart| object([("kind", if part.kind == PartKind::Window { "window" } else { "monitor" }.into()), ("x", x(part.rect)), ("y", y(part.rect)), ("width", part.rect.width.into()), ("height", part.rect.height.into())]);
    let areas: Vec<Json> = frame.parts.iter().map(area).collect();
    object([("chosen", object([("x", x(chosen)), ("y", y(chosen)), ("width", chosen.width.into()), ("height", chosen.height.into())])), ("areas", areas.into())])
}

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
    fn a_drag_gives_a_region_inside_the_screens() {
        let screens = Rect { left: -1920, top: 0, width: 3840, height: 1080 };
        assert_eq!(region_between((100, 50), (400, 250), screens), Some(Rect { left: 100, top: 50, width: 300, height: 200 }));
        assert_eq!(region_between((400, 250), (-100, 50), screens), Some(Rect { left: -100, top: 50, width: 500, height: 200 }));
        assert_eq!(region_between((1800, 1000), (5000, 5000), screens), Some(Rect { left: 1800, top: 1000, width: 120, height: 80 }));
        assert_eq!(region_between((-5000, -5), (-1900, 30), screens), Some(Rect { left: -1920, top: 0, width: 20, height: 30 }));
        for (start, end) in [((10, 10), (10, 10)), ((10, 10), (12, 300)), ((10, 10), (300, 12)), ((3000, 10), (4000, 500))] {
            assert_eq!(region_between(start, end, screens), None, "{start:?} {end:?}");
        }
        assert_eq!(region_between((10, 10), (13, 13), screens).map(region_label).as_deref(), Some("3 x 3"));
    }

    #[test]
    fn the_size_text_stays_near_the_region_and_on_the_screens() {
        let screens = Rect { left: -1920, top: 0, width: 3840, height: 1080 };
        let label = (90, 24);
        assert_eq!(label_place(Rect { left: 100, top: 50, width: 300, height: 200 }, label, screens), (100, 256));
        assert_eq!(label_place(Rect { left: 100, top: 700, width: 300, height: 370 }, label, screens), (100, 670));
        assert_eq!(label_place(Rect { left: 1900, top: 0, width: 20, height: 1080 }, label, screens), (1830, 6));
        assert_eq!(label_place(Rect { left: -1920, top: 10, width: 5, height: 5 }, label, screens), (-1920, 21));
    }

    #[test]
    fn the_part_under_the_pointer_is_the_top_window_else_the_monitor() {
        let rect = |left, top, width, height| Rect { left, top, width, height };
        let screens = rect(-1920, 0, 3840, 1080);
        let part = |kind, rect| ScreenPart { kind, rect };
        let parts = [part(PartKind::Window, rect(100, 100, 300, 200)), part(PartKind::Window, rect(0, 0, 1920, 1040)), part(PartKind::Monitor, rect(-1920, 0, 1920, 1080)), part(PartKind::Monitor, rect(0, 0, 1920, 1080))];
        assert_eq!(part_at(&parts, (150, 150)), Some(rect(100, 100, 300, 200)));
        assert_eq!(part_at(&parts, (50, 50)), Some(rect(0, 0, 1920, 1040)));
        assert_eq!(part_at(&parts, (50, 1060)), Some(rect(0, 0, 1920, 1080)));
        assert_eq!(part_at(&parts, (-5, 5)), Some(rect(-1920, 0, 1920, 1080)));
        assert_eq!((part_at(&parts, (5000, 5)), part_at(&[], (5, 5))), (None, None));
        assert_eq!((monitor_at(&parts, (150, 150)), monitor_at(&parts, (-1, 0)), monitor_at(&parts, (0, 2000))), (Some(rect(0, 0, 1920, 1080)), Some(rect(-1920, 0, 1920, 1080)), None));
        // A window with a part outside of the screens loses that part.
        assert_eq!(inside_of(rect(-1928, -8, 500, 400), screens), Some(rect(-1920, 0, 492, 392)));
        assert_eq!((inside_of(rect(1900, 1000, 500, 400), screens), inside_of(rect(1920, 0, 100, 100), screens)), (Some(rect(1900, 1000, 20, 80)), None));
        // The page gets places in the full picture, whose corner is the corner of the screens.
        let frame = Frame { bounds: screens, parts: parts[..1].to_vec(), active: None, pointer: (0, 0) };
        assert_eq!(frame_message(&frame, rect(-1900, 10, 30, 40)).write(), r#"{"chosen":{"x":20,"y":10,"width":30,"height":40},"areas":[{"kind":"window","x":2020,"y":100,"width":300,"height":200}]}"#);
    }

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
