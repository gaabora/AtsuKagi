//! The on-screen picture of a hardware control surface: its action and the Surface and Zone texts of the user. It follows `plugins/ControlSurface/ControlSurfaceFiles.ahk`.
//! The page (`plugins/ControlSurface/ui`) owns the Surface and Zone rules. The program reads the files, runs the action texts that the page sends, sets the volume, and tells the page the volume and which actions are on.

use crate::action_text::{bind, parse_call, Param};
use crate::actions::{Action, Module};
use crate::json::{object, Json};
use std::path::{Path, PathBuf};
use std::rc::Rc;

/// A larger file is not a Surface or Zone text.
const MAX_BYTES: u64 = 1_048_576;
const MAX_ZONE_FILES: usize = 200;

fn read_text(path: &Path, kind: &str, errors: &mut Vec<String>) -> Option<String> {
    let shown = path.display();
    let Some(facts) = std::fs::metadata(path).ok().filter(|facts| facts.is_file()) else {
        errors.push(format!("The {kind} '{shown}' does not exist. Set the full path of a file in the Control Surface settings, for example C:\\Surfaces\\Home.zon, or clear the setting to use the built-in text."));
        return None;
    };
    if facts.len() > MAX_BYTES {
        errors.push(format!("The {kind} '{shown}' is larger than 1 MB, so it is not a Surface or Zone text. Select the text file of the device or of the Zone."));
        return None;
    }
    match std::fs::read(path) {
        Ok(bytes) => Some(String::from_utf8_lossy(&bytes).trim_start_matches('\u{feff}').to_string()),
        Err(_) => {
            errors.push(format!("The {kind} '{shown}' could not be read. Close the program that has it open, then open the control surface again."));
            None
        }
    }
}

/// The .zon files of a folder and of the folders in it, sorted by name.
fn zone_files(folder: &Path, found: &mut Vec<PathBuf>) {
    let mut entries: Vec<_> = std::fs::read_dir(folder).into_iter().flatten().flatten().collect();
    entries.sort_by_key(|entry| entry.file_name());
    for entry in entries {
        // A link is not followed, so a circle of folders cannot run forever.
        let Ok(kind) = entry.file_type() else { continue };
        let path = entry.path();
        if kind.is_dir() {
            zone_files(&path, found);
        } else if path.extension().is_some_and(|extension| extension.eq_ignore_ascii_case("zon")) {
            found.push(path);
        }
        if found.len() > MAX_ZONE_FILES {
            return;
        }
    }
}

/// The message `files` for the page. An empty path means the built-in text of the page.
pub fn files_message(surface_path: &str, zone_path: &str) -> Json {
    let mut errors = Vec::new();
    let (surface_path, zone_path) = (surface_path.trim(), zone_path.trim());
    let surface = if surface_path.is_empty() { None } else { read_text(Path::new(surface_path), "Surface file", &mut errors) };
    let mut zone_paths = Vec::new();
    let folder = Path::new(zone_path);
    if !zone_path.is_empty() && folder.is_dir() {
        zone_files(folder, &mut zone_paths);
        if zone_paths.len() > MAX_ZONE_FILES {
            zone_paths.truncate(MAX_ZONE_FILES);
            errors.push(format!("The Zone folder '{zone_path}' has more than {MAX_ZONE_FILES} .zon files. Only the first {MAX_ZONE_FILES} are used. Move the other files to another folder."));
        }
        if zone_paths.is_empty() {
            errors.push(format!("The Zone folder '{zone_path}' has no .zon file. Put a file there, for example Home.zon, or clear the Zone setting to use the built-in Zone."));
        }
    } else if !zone_path.is_empty() {
        zone_paths.push(folder.to_path_buf());
    }
    // The Zone name is the file name without its extension.
    let zones: Vec<Json> = zone_paths.iter().filter_map(|path| {
        let text = read_text(path, "Zone file", &mut errors).filter(|text| !text.is_empty())?;
        Some(object([("name", path.file_stem().unwrap_or_default().to_string_lossy().into_owned().into()), ("text", text.into())]))
    }).collect();
    object([("type", "files".into()), ("hasSound", true.into()), ("surface", surface.unwrap_or_default().into()), ("zones", zones.into()), ("errors", errors.into_iter().map(Json::from).collect::<Vec<_>>().into())])
}

/// The device that plays sound by default. The level is in thousandths.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Sound {
    pub level: u16,
    pub is_muted: bool,
}

/// What the page wants. The page counts its wishes, so it knows which one a `SoundReport` already has.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SoundChange {
    pub id: u32,
    pub level: Option<u16>,
    pub is_muted: Option<bool>,
}

impl SoundChange {
    /// Reads the message `sound` of the page. None when it has no good value.
    pub fn read(message: &Json) -> Option<SoundChange> {
        let level = message.number_of("level").filter(|level| level.is_finite()).map(|level| (level.clamp(0.0, 1.0) * 1000.0).round() as u16);
        let is_muted = message.get("isMuted").and_then(Json::bool);
        (level.is_some() || is_muted.is_some()).then(|| SoundChange { id: message.number_of("id").unwrap_or(0.0) as u32, level, is_muted })
    }

    /// A moved fader sends many values. Only the last level and the last mute count.
    pub fn join(self, next: SoundChange) -> SoundChange {
        SoundChange { id: next.id, level: next.level.or(self.level), is_muted: next.is_muted.or(self.is_muted) }
    }
}

/// The sound now and the last wish of the page that is done. None: the computer has no device that plays sound.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct SoundReport {
    pub id: u32,
    pub sound: Option<Sound>,
}

/// What the lights of the buttons show.
pub struct Facts<'a> {
    pub workspace: u8,
    pub are_key_rules_on: bool,
    pub is_overview_open: bool,
    pub is_clipboard_recording: bool,
    /// The active window.
    pub is_window_on_top: bool,
    pub is_window_maximized: bool,
    pub is_automation_on: &'a dyn Fn(&str) -> bool,
}

/// True when the thing that this action turns on is on now. An action without a known state has no light.
pub fn is_lit(action: &str, facts: &Facts) -> bool {
    let call = parse_call(action);
    let value_of = |param: Param| bind(&call.name, &call.arguments, &[param]).0.into_iter().next().flatten();
    match call.name.to_ascii_lowercase().as_str() {
        "switchworkspace" => value_of(Param::optional("workspace", "1")).map_or(Ok(1), |text| text.trim().parse::<u8>()) == Ok(facts.workspace),
        "toggleswaprules" => facts.are_key_rules_on,
        "toggleworkspaceoverview" => facts.is_overview_open,
        "toggleclipboardrecording" => facts.is_clipboard_recording,
        "togglewindowontop" => facts.is_window_on_top,
        "togglewindowmaximized" => facts.is_window_maximized,
        "toggleautomation" => value_of(Param::required("automationId")).is_some_and(|id| (facts.is_automation_on)(&id)),
        _ => false,
    }
}

/// The message `state` for the page.
pub fn state_message(report: SoundReport, watched: &[String], is_lit: &dyn Fn(&str) -> bool) -> Json {
    let sound = report.sound.map_or(Json::Null, |sound| object([("level", (f64::from(sound.level) / 1000.0).into()), ("isMuted", sound.is_muted.into())]));
    let active: Vec<Json> = watched.iter().filter(|action| is_lit(action)).map(|action| action.as_str().into()).collect();
    object([("type", "state".into()), ("soundId", report.id.into()), ("sound", sound), ("active", active.into())])
}

pub struct ControlSurfaceModule {
    /// Asks the program to open or close the window. The action must be over before the page runs actions of its own.
    pub toggle: Rc<dyn Fn()>,
}

impl Module for ControlSurfaceModule {
    fn id(&self) -> &'static str {
        "ControlSurface"
    }

    fn actions(&self) -> Vec<Action> {
        let toggle = self.toggle.clone();
        vec![Action {
            name: "ToggleControlSurface",
            description: "Open the on-screen control surface window, or close it when it is open",
            params: vec![],
            handler: Box::new(move |_| {
                toggle();
                Ok(true)
            }),
        }]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn names(message: &Json) -> Vec<&str> {
        message.get("zones").and_then(Json::list).unwrap().iter().map(|zone| zone.text_of("name")).collect()
    }

    fn errors(message: &Json) -> Vec<&str> {
        message.get("errors").and_then(Json::list).unwrap().iter().filter_map(Json::text).collect()
    }

    #[test]
    fn a_wish_for_the_sound_is_read_and_the_last_one_counts() {
        let read = |text: &str| SoundChange::read(&Json::parse(text).unwrap());
        assert_eq!(read(r#"{"type":"sound","id":3,"level":0.4567}"#), Some(SoundChange { id: 3, level: Some(457), is_muted: None }));
        assert_eq!(read(r#"{"type":"sound","id":4,"level":7}"#).unwrap().level, Some(1000));
        assert_eq!(read(r#"{"type":"sound","id":5}"#), None);
        let joined = read(r#"{"id":1,"level":0.1}"#).unwrap().join(read(r#"{"id":2,"isMuted":true}"#).unwrap()).join(read(r#"{"id":3,"level":0.3}"#).unwrap());
        assert_eq!(joined, SoundChange { id: 3, level: Some(300), is_muted: Some(true) });
    }

    #[test]
    fn a_button_is_lit_while_its_thing_is_on() {
        let facts = Facts { workspace: 3, are_key_rules_on: true, is_overview_open: false, is_clipboard_recording: true, is_window_on_top: false, is_window_maximized: true, is_automation_on: &|id| id == "night" };
        let lit = |action: &str| is_lit(action, &facts);
        assert!(lit("SwitchWorkspace(3)") && lit("SwitchWorkspace(workspace=3)") && !lit("SwitchWorkspace(2)") && !lit("SwitchWorkspace") && !lit("SwitchWorkspace(x)"));
        assert!(lit("ToggleSwapRules") && lit("toggleswaprules()") && !lit("ToggleWorkspaceOverview") && lit("ToggleClipboardRecording"));
        assert!(!lit("ToggleWindowOnTop") && lit("ToggleWindowMaximized"));
        assert!(lit("ToggleAutomation(night)") && lit("ToggleAutomation(automationId=\"night\")") && !lit("ToggleAutomation(day)") && !lit("ToggleAutomation"));
        assert!(!lit("RachanaCommand(play)"));
        let watched = ["SwitchWorkspace(3)", "RachanaCommand(play)"].map(str::to_string);
        assert_eq!(state_message(SoundReport { id: 2, sound: Some(Sound { level: 250, is_muted: false }) }, &watched, &lit).write(), r#"{"type":"state","soundId":2,"sound":{"level":0.25,"isMuted":false},"active":["SwitchWorkspace(3)"]}"#);
        assert_eq!(state_message(SoundReport::default(), &[], &lit).get("sound"), Some(&Json::Null));
    }

    #[test]
    fn the_files_of_the_user_go_to_the_page() {
        assert_eq!(files_message(" ", "").write(), r#"{"type":"files","hasSound":true,"surface":"","zones":[],"errors":[]}"#);
        let folder = std::env::temp_dir().join(format!("haribol-surface-test-{}", std::process::id()));
        std::fs::create_dir_all(folder.join("more")).unwrap();
        let folder_text = folder.to_string_lossy().into_owned();
        assert!(errors(&files_message("", &folder_text))[0].contains("has no .zon file"));
        std::fs::write(folder.join("Home.zon"), "\u{feff}Zone Home").unwrap();
        std::fs::write(folder.join("more/Track.ZON"), "Zone Track").unwrap();
        std::fs::write(folder.join("notes.txt"), "no zone").unwrap();
        let message = files_message(&folder.join("notes.txt").to_string_lossy(), &folder_text);
        assert_eq!((message.text_of("surface"), names(&message), errors(&message).len()), ("no zone", vec!["Home", "Track"], 0));
        assert_eq!(message.get("zones").and_then(Json::list).unwrap()[0].text_of("text"), "Zone Home");
        let one = files_message("missing.txt", &folder.join("Home.zon").to_string_lossy());
        assert!(names(&one) == ["Home"] && errors(&one)[0].contains("The Surface file 'missing.txt' does not exist"));
        std::fs::write(folder.join("large.zon"), vec![b' '; MAX_BYTES as usize + 1]).unwrap();
        assert!(errors(&files_message("", &folder.join("large.zon").to_string_lossy()))[0].contains("larger than 1 MB"));
        std::fs::remove_dir_all(folder).unwrap();
    }
}