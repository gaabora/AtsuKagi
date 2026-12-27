//! The on-screen picture of a hardware control surface: its action and the Surface and Zone texts of the user. It follows `plugins/ControlSurface/ControlSurfaceFiles.ahk`.
//! The page (`plugins/ControlSurface/ui`) owns the Surface and Zone rules. The program only reads the files and runs the action texts that the page sends.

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
    object([("type", "files".into()), ("surface", surface.unwrap_or_default().into()), ("zones", zones.into()), ("errors", errors.into_iter().map(Json::from).collect::<Vec<_>>().into())])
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
    fn the_files_of_the_user_go_to_the_page() {
        assert_eq!(files_message(" ", "").write(), r#"{"type":"files","surface":"","zones":[],"errors":[]}"#);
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