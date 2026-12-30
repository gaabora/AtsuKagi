//! The settings in the middle of the overview: their names, texts and limits, for the page and for the check of its answers.
//! It follows the settings of `plugins/Workspaces.ahk` that have a control, and the snapping of `plugins/WinDrag.ahk` (`Workspaces.DRAG_SETTINGS`). `DockGlass` is left out: the dock of the core has no glass.

use crate::json::{object, Json};

/// Value, label, and the short label for a narrow button.
type Choice = (&'static str, &'static str, &'static str);

enum Control {
    Switch(bool),
    /// The default, the smallest and the largest value, and the step.
    Number(i32, i32, i32, i32),
    Choice(&'static str, &'static [Choice]),
}

struct Setting {
    plugin: &'static str,
    key: &'static str,
    label: &'static str,
    description: &'static str,
    control: Control,
}

const fn setting(key: &'static str, label: &'static str, description: &'static str, control: Control) -> Setting {
    Setting { plugin: "Workspaces", key, label, description, control }
}

const fn drag_setting(key: &'static str, label: &'static str, description: &'static str, control: Control) -> Setting {
    Setting { plugin: "WinDrag", key, label, description, control }
}

const MIDDLE_ACTIONS: &[Choice] = &[("none", "Nothing", ""), ("close", "Close the window", ""), ("minimize", "Minimize or restore", ""), ("pin", "Keep on top, or not", "")];
const BUTTON: &str = "In the overview, on the window under the pointer";
const HIDDEN_BUTTON: &str = "Else it is only in the ... menu of the window. A pin that is on always has its own button";

const SETTINGS: [Setting; 40] = [
    Setting { plugin: "GENERAL", key: "Motion", label: "Motion", description: "The short fades and slides in the windows of Haribol!. auto follows the animation setting of Windows. off keeps the delays and shows a change at once", control: Control::Choice("auto", &[("auto", "auto", ""), ("on", "on", ""), ("off", "off", "")]) },
    setting("OverviewAnimationMs", "Overview open and close time (ms)", "How long the overview zooms in and out. Zero opens and closes it at once", Control::Number(150, 0, 500, 10)),
    setting("OverviewGap", "Overview gap (px)", "The space between the workspaces of the overview and at the screen edges, the same in all directions. The toolbar of a workspace stands upright in the gap at its left and needs 40. From the next open", Control::Number(40, 4, 80, 2)),
    setting("QuickPanel", "Quick panel", "In the overview, at the side away from the dock: shortcuts, Haribol actions, switches and a clock. auto: only where the map leaves room, so the workspaces stay as large. Right click on an item to move or remove it", Control::Choice("auto", &[("auto", "auto", ""), ("on", "on", ""), ("off", "off", "")])),
    setting("OverviewMenuOpen", "Open the ... menus", "In the overview: the more menu of a window and the menus of the workspace toolbar. A click outside or Esc closes them", Control::Choice("Click", &[("Click", "On a click", "click"), ("Hover", "Under the pointer", "hover")])),
    setting("TrayIcon", "Workspace icon in the tray", "A second tray icon: an arrow from the middle towards the current workspace, in its color. A click opens and closes the overview, the right click has the workspaces", Control::Switch(true)),
    setting("OutlineActiveWindow", "Outline the active window", "In the overview: a thin line around the last active window of each workspace, white under the pointer, grey on the others", Control::Switch(false)),
    setting("OverviewHoverAccent", "Accent color on the workspace under the pointer", "In the overview: its outline, its name and its toolbar take the accent color. Off: they keep the color of the workspace", Control::Switch(true)),
    setting("OverviewHoverFrame", "Outline of the window under the pointer", "In the overview", Control::Choice("off", &[("off", "off", ""), ("accent", "Accent color", "accent"), ("white", "White", "white")])),
    setting("OverviewShade", "Darken the other windows (%)", "In the overview: while the pointer is on a window, the other windows of its workspace get darker. Zero turns it off", Control::Number(25, 0, 80, 5)),
    setting("OverviewDim", "Darken the other workspaces (%)", "In the overview: the workspaces that are neither the current one nor under the pointer", Control::Number(38, 0, 80, 2)),
    setting("OverviewWindowFrames", "Frame around every window", "In the overview: a dark frame around each window picture", Control::Switch(false)),
    setting("OverviewPinnedOutline", "Outline the windows kept on top", "In the overview: a thin line in the color of the always on top border", Control::Switch(false)),
    setting("OverviewToolsDelay", "Window buttons delay (ms)", "In the overview: how long the pointer rests on a window before its buttons come", Control::Number(300, 0, 1000, 50)),
    setting("OverviewMenuDelay", "Hover menu delay (ms)", "In the overview: how long the pointer rests on a button before a menu opens under it", Control::Number(400, 0, 1500, 50)),
    setting("MiddleClickAction", "Middle click on a window", "In the overview", Control::Choice("close", MIDDLE_ACTIONS)),
    setting("ShiftMiddleClickAction", "Shift and middle click on a window", "In the overview", Control::Choice("pin", MIDDLE_ACTIONS)),
    setting("DockEnabled", "Dock", "A small bar at the edge of the screen with the windows of the current workspace", Control::Switch(true)),
    setting("DockInOverview", "Dock in the overview", "The dock stays open above the overview, and the map makes room for it. A click on a window there closes the overview and opens the window. From the next open", Control::Switch(true)),
    setting("DockEdge", "Dock edge", "The edge of the monitor. You can also drag the dock with the mouse to another edge or monitor; Esc puts it back", Control::Choice("left", &[("left", "Left", ""), ("top", "Top", ""), ("right", "Right", ""), ("bottom", "Bottom", "")])),
    setting("DockPlace", "Dock place along the edge (%)", "From the left or top end (0) to the other end (100). 50 is the middle. A drag of the dock changes it too", Control::Number(50, 0, 100, 1)),
    setting("DockView", "Dock view", "Icons, or Stage: live pictures of the windows, and the window under the pointer comes above the others for a moment, without the focus. A click keeps it in front", Control::Choice("Icons", &[("Icons", "Icons", ""), ("Stage", "Stage", "")])),
    setting("DockStageSize", "Dock picture width (px)", "In the Stage view. With many windows the pictures get smaller", Control::Number(160, 80, 320, 10)),
    setting("DockStageDelay", "Dock window delay (ms)", "In the Stage view: how long the pointer rests on a picture before its window comes forward", Control::Number(200, 0, 1000, 50)),
    setting("DockIconSize", "Dock icon size (px)", "", Control::Number(40, 16, 64, 4)),
    setting("DockMagnify", "Dock magnification (%)", "The size of the icon under the pointer. 100 is off", Control::Number(150, 100, 200, 10)),
    setting("DockOverviewButton", "Dock overview button", "The first button of the dock opens and closes the overview of the workspaces", Control::Switch(true)),
    setting("DockDeskColor", "Dock workspace color", "The color of the active workspace (Name and color in the overview): on its tile of the overview button, or as a light tint and rim of the dock. Without a color the accent color stays", Control::Choice("Icon", &[("Icon", "Overview button", "Button"), ("Dock", "Dock", ""), ("Off", "Off", "")])),
    setting("DockAutoHide", "Hide the dock", "It comes when the pointer rests at the edge", Control::Switch(true)),
    setting("FocusRequests", "Ask in the dock before a switch", "When a window of another workspace takes the focus by itself, stay here and show it in the dock. The taskbar, Alt+Tab, the tray and the overview still switch", Control::Switch(true)),
    setting("WindowButtonMove", "Window button: send to a workspace", HIDDEN_BUTTON, Control::Switch(false)),
    setting("WindowButtonEverywhere", "Window button: show on all workspaces", HIDDEN_BUTTON, Control::Switch(false)),
    setting("WindowButtonPin", "Window button: keep on top", HIDDEN_BUTTON, Control::Switch(false)),
    setting("WindowButtonMinimize", "Window button: minimize", BUTTON, Control::Switch(true)),
    setting("WindowButtonMaximize", "Window button: maximize and places", BUTTON, Control::Switch(true)),
    setting("WindowButtonClose", "Window button: close", BUTTON, Control::Switch(true)),
    drag_setting("EnableSnapping", "Enable snapping", "Snap dragged or resized windows to monitor edges", Control::Switch(true)),
    drag_setting("SnappingDistance", "Magnetic snap distance (px)", "Pixel distance threshold for magnetic edge snapping during drag", Control::Number(10, 10, 100, 2)),
    drag_setting("SnapToWindows", "Snap to other windows", "Magnetically snap to edges of other visible windows during move and resize", Control::Switch(true)),
    drag_setting("SnapToWindowsDistance", "Window snap distance (px)", "Pixel threshold for snapping to other window edges. Larger values = stronger pull", Control::Number(20, 10, 100, 2)),
];

/// False for the texts that turn a boolean setting off.
pub fn is_on_text(text: &str) -> bool {
    !matches!(text.trim().to_ascii_lowercase().as_str(), "0" | "false" | "")
}

/// True when a boolean setting of the overview is on without a line in the config file. Other settings are off then.
pub fn is_on_by_default(plugin: &str, key: &str) -> bool {
    SETTINGS.iter().any(|setting| setting.plugin == plugin && setting.key == key && matches!(setting.control, Control::Switch(true)))
}

/// True for a setting of the overview. The program uses a new value of it at once.
pub fn is_known(plugin: &str, key: &str) -> bool {
    SETTINGS.iter().any(|setting| setting.plugin == plugin && setting.key == key)
}

/// The list `options` of the page. `get` reads one value of the config file by section and key.
pub fn for_page(get: impl Fn(&str, &str) -> Option<String>) -> Json {
    let entries = SETTINGS.iter().map(|setting| {
        let saved = get(setting.plugin, setting.key).map(|text| text.trim().to_string());
        let mut fields = vec![("plugin", Json::from(setting.plugin)), ("key", setting.key.into()), ("label", setting.label.into())];
        if !setting.description.is_empty() {
            fields.push(("description", setting.description.into()));
        }
        match &setting.control {
            Control::Switch(default) => fields.extend([("type", "boolean".into()), ("value", i32::from(saved.map_or(*default, |text| is_on_text(&text))).into())]),
            Control::Number(default, least, most, step) => {
                let value = saved.and_then(|text| text.parse::<f64>().ok()).filter(|value| value.is_finite()).map_or(*default, |value| value.round() as i32);
                fields.extend([("type", "integer".into()), ("value", value.into()), ("validation", object([("min", (*least).into()), ("max", (*most).into()), ("step", (*step).into())]))]);
            }
            Control::Choice(default, choices) => {
                // A text in another case is the same choice, as in the code that reads the setting.
                let value = saved.and_then(|text| choices.iter().find(|choice| choice.0.eq_ignore_ascii_case(&text))).map_or(*default, |choice| choice.0);
                let list: Vec<Json> = choices.iter().map(|(value, label, short)| if short.is_empty() { object([("value", (*value).into()), ("label", (*label).into())]) } else { object([("value", (*value).into()), ("label", (*label).into()), ("short", (*short).into())]) }).collect();
                fields.extend([("type", "string".into()), ("value", value.into()), ("options", list.into())]);
            }
        }
        Json::Object(fields.into_iter().map(|(name, value)| (name.to_string(), value)).collect())
    });
    entries.collect::<Vec<Json>>().into()
}

/// The text for the config file when the page changes a setting. None: the page may not change this setting, or the value does not fit it.
pub fn text_of(plugin: &str, key: &str, value: &Json) -> Option<String> {
    let setting = SETTINGS.iter().find(|setting| setting.plugin == plugin && setting.key == key)?;
    let number = || value.number().or_else(|| value.text().and_then(|text| text.trim().parse().ok())).filter(|number: &f64| number.is_finite());
    match &setting.control {
        Control::Switch(_) => value.bool().or_else(|| number().map(|number| number != 0.0)).map(|is_on| i32::from(is_on).to_string()),
        Control::Number(_, least, most, _) => number().map(|number| (number.round() as i32).clamp(*least, *most).to_string()),
        Control::Choice(_, choices) => choices.iter().find(|choice| value.text() == Some(choice.0)).map(|choice| choice.0.to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_page_gets_each_setting_with_its_value_and_limits() {
        let options = for_page(|section, key| match (section, key) {
            ("Workspaces", "DockAutoHide") => Some("false".to_string()),
            ("Workspaces", "DockEdge") => Some("Bottom".to_string()),
            ("WinDrag", "SnappingDistance") => Some("24".to_string()),
            ("Workspaces", "DockIconSize") => Some("big".to_string()),
            ("Workspaces", "DockPlace") => Some("37.4".to_string()),
            _ => None,
        });
        let list = options.list().unwrap();
        let find = |key: &str| list.iter().find(|option| option.text_of("key") == key).unwrap();
        assert_eq!(list.len(), 40);
        assert_eq!(find("DockPlace").number_of("value"), Some(37.0), "a drag saves tenths, the page shows whole percents");
        assert_eq!((find("DockAutoHide").number_of("value"), find("DockEnabled").number_of("value"), find("WindowButtonPin").number_of("value")), (Some(0.0), Some(1.0), Some(0.0)));
        assert_eq!((find("DockEdge").text_of("value"), find("OverviewMenuOpen").text_of("value")), ("bottom", "Click"));
        assert_eq!((find("SnappingDistance").text_of("plugin"), find("SnappingDistance").number_of("value"), find("DockIconSize").number_of("value")), ("WinDrag", Some(24.0), Some(40.0)));
        assert_eq!(find("SnappingDistance").get("validation").unwrap().write(), r#"{"min":10,"max":100,"step":2}"#);
        assert_eq!(find("OverviewMenuOpen").get("options").unwrap().list().unwrap()[1].write(), r#"{"value":"Hover","label":"Under the pointer","short":"hover"}"#);
        let last: Vec<&str> = list[36..].iter().map(|option| option.text_of("key")).collect();
        assert_eq!(last, ["EnableSnapping", "SnappingDistance", "SnapToWindows", "SnapToWindowsDistance"]);
        assert!(list.iter().all(|option| !option.text_of("key").contains("Glass")));
    }

    #[test]
    fn the_page_changes_only_these_settings_to_values_that_fit() {
        assert_eq!(text_of("Workspaces", "DockAutoHide", &Json::from(1)).as_deref(), Some("1"));
        assert_eq!(text_of("Workspaces", "DockIconSize", &Json::from(500)).as_deref(), Some("64"));
        assert_eq!(text_of("Workspaces", "DockIconSize", &Json::from("32")).as_deref(), Some("32"));
        assert_eq!(text_of("Workspaces", "DockEdge", &Json::from("right")).as_deref(), Some("right"));
        assert_eq!(text_of("GENERAL", "Motion", &Json::from("off")).as_deref(), Some("off"));
        for (plugin, key, value) in [("Workspaces", "DockEdge", "middle"), ("Workspaces", "QuickItems", "[]"), ("GENERAL", "DockEdge", "left"), ("GENERAL", "Motion", "slow"), ("Workspaces", "DockIconSize", "x")] {
            assert_eq!(text_of(plugin, key, &Json::from(value)), None, "{key}");
        }
        assert!(is_on_by_default("Workspaces", "TrayIcon") && !is_on_by_default("Workspaces", "WindowButtonPin") && !is_on_by_default("Clipboard", "TrayIcon"));
    }
}
