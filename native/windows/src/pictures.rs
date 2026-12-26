//! The SVG icons of the project folder `assets`: the arrow of the tray and the overview button of the dock. The user can change their colors and shapes; the next start shows them.

use haribol_core::svg::Picture;
use std::path::Path;
use std::sync::OnceLock;

pub struct Pictures {
    pub tray_arrow: Picture,
    pub overview_button: Picture,
}

static PICTURES: OnceLock<Pictures> = OnceLock::new();

/// Reads the files of the project folder. Call it once, before the tray icon and the dock start. A file that is missing or wrong is told, and the copy of the build stays in use.
pub fn load(project_folder: &Path) {
    let read = |name: &str, built_in: &str| {
        let file = project_folder.join("assets").join(name);
        let found = std::fs::read_to_string(&file).map_err(|error| error.to_string()).and_then(|text| Picture::read(&text));
        found.unwrap_or_else(|error| {
            eprintln!("the picture {} is not used: {error}", file.display());
            built_in_picture(built_in)
        })
    };
    let _ = PICTURES.set(Pictures { tray_arrow: read("workspace-tray-arrow.svg", TRAY_ARROW), overview_button: read("workspace-overview-button.svg", OVERVIEW_BUTTON) });
}

const TRAY_ARROW: &str = include_str!("../../../assets/workspace-tray-arrow.svg");
const OVERVIEW_BUTTON: &str = include_str!("../../../assets/workspace-overview-button.svg");

fn built_in_picture(text: &str) -> Picture {
    Picture::read(text).expect("the tests read the pictures of the build")
}

/// The pictures in use. Without `load` they are the ones of the build.
pub fn pictures() -> &'static Pictures {
    PICTURES.get_or_init(|| Pictures { tray_arrow: built_in_picture(TRAY_ARROW), overview_button: built_in_picture(OVERVIEW_BUTTON) })
}
