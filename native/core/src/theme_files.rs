//! The own themes of the settings page, as `includes/ThemeFiles.ahk` keeps them: each theme is one file `themes/<name>.ini` beside the config file, and `theme.ini` has the colors in use.
//! The page writes and reads the text of these files. This module only keeps them, so it does not know the color names.

use crate::clipboard_files::write_whole;
use crate::json::{object, Json};
use crate::settings_page::{failure, success};
use std::fs;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};

const LONGEST_TEXT: usize = 65_536;

pub struct ThemeFiles {
    pub folder: PathBuf,
}

/// A text above the limit comes back with one letter more than the limit, so the page reports it.
fn read(path: &Path) -> Result<String, String> {
    let bytes = fs::read(path).map_err(|error| format!("cannot read {}: {error}", path.display()))?;
    Ok(String::from_utf8_lossy(&bytes).trim_start_matches('\u{FEFF}').chars().take(LONGEST_TEXT + 1).collect())
}

fn write(path: &Path, text: &str) -> Result<(), String> {
    if text.chars().count() > LONGEST_TEXT {
        return Err("Cannot save the theme: the file is larger than 64 KB. Use an ini file that the theme editor saved.".to_string());
    }
    write_whole(path, text.as_bytes())
}

/// The names that Windows keeps for devices, also with an ending.
fn is_device(name: &str) -> bool {
    let name = name.split('.').next().unwrap_or_default().to_ascii_lowercase();
    let is_port = |start: &str| name.strip_prefix(start).is_some_and(|rest| rest.len() == 1 && rest.chars().all(|letter| letter.is_ascii_digit()));
    matches!(name.as_str(), "con" | "prn" | "aux" | "nul") || is_port("com") || is_port("lpt")
}

impl ThemeFiles {
    /// The same rules as the page has, so a name never leaves the folder with the themes.
    fn path_of(&self, name: &str) -> Result<PathBuf, String> {
        let is_bad = |letter: char| r#"\/:*?"<>|"#.contains(letter) || letter.is_control();
        if name.is_empty() || name.chars().count() > 60 || name.trim() != name || name.contains(is_bad) || name.starts_with('.') || name.ends_with('.') || is_device(name) {
            return Err(format!("Cannot use the theme name \"{name}\". Use 1-60 characters without \\ / : * ? \" < > |, for example \"My theme\"."));
        }
        Ok(self.folder.join("themes").join(format!("{name}.ini")))
    }

    /// The colors in use. Empty without the file.
    pub fn active(&self) -> Result<String, String> {
        let path = self.folder.join("theme.ini");
        if path.exists() { read(&path) } else { Ok(String::new()) }
    }

    fn list(&self) -> Result<Json, String> {
        let entries = match fs::read_dir(self.folder.join("themes")) {
            Ok(entries) => entries,
            Err(error) if error.kind() == ErrorKind::NotFound => return Ok(Vec::new().into()),
            Err(error) => return Err(error.to_string()),
        };
        let mut paths: Vec<PathBuf> = entries.flatten().map(|entry| entry.path()).filter(|path| path.is_file() && path.extension().is_some_and(|ending| ending.eq_ignore_ascii_case("ini"))).collect();
        paths.sort();
        Ok(paths.iter().map(|path| Ok(object([("name", path.file_stem().unwrap_or_default().to_string_lossy().into_owned().into()), ("text", read(path)?.into())]))).collect::<Result<Vec<Json>, String>>()?.into())
    }

    fn save(&self, name: &str, text: &str) -> Result<(), String> {
        let path = self.path_of(name)?;
        fs::create_dir_all(self.folder.join("themes")).map_err(|error| format!("cannot make the folder for themes: {error}"))?;
        write(&path, text)
    }

    fn delete(&self, name: &str) -> Result<(), String> {
        match fs::remove_file(self.path_of(name)?) {
            Err(error) if error.kind() != ErrorKind::NotFound => Err(format!("cannot delete the theme {name}: {error}")),
            _ => Ok(()),
        }
    }

    /// Answers a call of the settings page. None: the call is not about themes.
    pub fn page_call(&self, name: &str, arguments: &[Json]) -> Option<Json> {
        let text = |place: usize| arguments.get(place).and_then(Json::text).unwrap_or_default();
        let changed = match name {
            "GetThemeFiles" => return Some(self.list().map_or_else(|problem| failure(&format!("Cannot read the themes folder: {problem}")), |themes| success(vec![("themes", themes)]))),
            "SaveOwnTheme" => write(&self.folder.join("theme.ini"), text(0)),
            "SaveThemeFile" => self.save(text(0), text(1)),
            "DeleteThemeFile" => self.delete(text(0)),
            _ => return None,
        };
        Some(changed.map_or_else(|problem| failure(&problem), |()| success(Vec::new())))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn themes_are_files_beside_the_config() {
        let files = ThemeFiles { folder: std::env::temp_dir().join(format!("haribol-themes-test-{}", std::process::id())) };
        fs::create_dir_all(&files.folder).unwrap();
        let call = |name: &str, arguments: &[&str]| files.page_call(name, &arguments.iter().map(|text| Json::from(*text)).collect::<Vec<_>>()).unwrap().write();
        assert_eq!((files.active(), call("GetThemeFiles", &[])), (Ok(String::new()), "{\"ok\":true,\"themes\":[]}".to_string()));
        assert_eq!(call("SaveOwnTheme", &["[Colors]\nback=#112233\n"]), "{\"ok\":true}");
        assert_eq!(files.active().unwrap(), "[Colors]\nback=#112233\n");
        assert_eq!((call("SaveThemeFile", &["Ночь", "a=1"]), call("SaveThemeFile", &["Day", "a=2"])), ("{\"ok\":true}".to_string(), "{\"ok\":true}".to_string()));
        assert_eq!(call("GetThemeFiles", &[]), "{\"ok\":true,\"themes\":[{\"name\":\"Day\",\"text\":\"a=2\"},{\"name\":\"Ночь\",\"text\":\"a=1\"}]}");
        assert!(call("SaveThemeFile", &["Big", &"a".repeat(LONGEST_TEXT + 1)]).contains("larger than 64 KB"));
        // A theme that is gone already is no problem.
        assert_eq!((call("DeleteThemeFile", &["Day"]), call("DeleteThemeFile", &["Day"])), ("{\"ok\":true}".to_string(), "{\"ok\":true}".to_string()));
        assert!(files.page_call("GetAutomations", &[]).is_none());
        fs::remove_dir_all(&files.folder).unwrap();
    }

    #[test]
    fn a_name_never_leaves_the_folder() {
        let files = ThemeFiles { folder: PathBuf::from("folder") };
        for name in ["", " a", "..", "a.", ".a", "a/b", "a\\b", "c:a", "con", "COM1.x", "lpt9", "a\nb", &"a".repeat(61)] {
            assert!(files.path_of(name).is_err_and(|problem| problem.starts_with("Cannot use the theme name")), "{name}");
        }
        assert!(["My theme", "Ночь", "console", "com10", "a.b"].iter().all(|name| files.path_of(name).is_ok()));
    }
}
