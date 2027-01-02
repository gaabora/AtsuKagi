//! The settings window: it opens the page of `ui/`, gives it the state, answers its calls and writes the changes to the config file.
//! What a call means is in `haribol_core::settings_page`. A saved change works at once, because the program reads the config file again after it (`InputMessage::ConfigChanged`).

use crate::dock_window::DockEvent;
use crate::input::InputMessage;
use crate::page_window::{AppLook, PageEvent, PageKind, PageLook, PagePlaces, PageWindow};
use crate::program_search::ProgramReader;
use crate::programs_host::{is_programs_call, ProgramsHost};
use crate::quick_panel::browse;
use crate::tray_icon::theme_value;
use crate::window_colors;
use crate::workspace_windows::{is_savable, open_windows, read_config, write_change, WindowsReader, WindowsWorkspaceWindows};
use haribol_core::actions::ActionRegistry;
use haribol_core::automations::{is_page_call, Automations};
use haribol_core::config::Ini;
use haribol_core::descriptions::{Descriptions, Layouts, GENERAL};
use haribol_core::hotkey_record::{RecordOptions, Recorded};
use haribol_core::json::{object, Json};
use haribol_core::log;
use haribol_core::runtime::{lock, SharedEngine};
use haribol_core::settings_page::{failure, success, Now};
use haribol_core::speech::Speaker;
use haribol_core::settings_window::{bridge, fit, open_parts, parse_bounds, reply, DEFAULT_SIZE, PAGE_SCRIPT};
use haribol_core::theme_files::ThemeFiles;
use haribol_core::window_color::{color_choice, program_name};
use haribol_core::window_lists::programs;
use haribol_core::window_patterns::WindowReader;
use haribol_core::workspaces::WorkspaceWindows;
use haribol_core::Rect;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::atomic::Ordering;
use std::sync::mpsc;

/// The name of the window in `InputMessage::Page`.
pub const SETTINGS_PAGE: &str = "Settings";
const PAGE: &str = "ui/dist/index.html";
/// The color around the page before it is drawn, as 0xBBGGRR.
const DARK_BACK: u32 = 0x001E_1E1E;
const LIGHT_BACK: u32 = 0x00F3_F3F3;

#[link(name = "user32")]
extern "system" {
    fn GetDpiForSystem() -> u32;
}

/// True when the page starts dark. `DarkTheme` is -1 for the theme of Windows, 0 for light, and a larger number for one of the dark themes.
pub(crate) fn is_dark(ini: &Ini) -> bool {
    match ini.get(GENERAL, "DarkTheme").and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(-1) {
        -1 => theme_value("AppsUseLightTheme") == Some(0),
        theme => theme != 0,
    }
}

/// The color around the page before it is drawn.
pub(crate) fn background_of(is_dark: bool) -> u32 {
    if is_dark { DARK_BACK } else { LIGHT_BACK }
}

/// Where a window of this size opens: at its saved place, or in the middle of the main monitor.
pub(crate) fn page_place(saved: Option<Rect>) -> Rect {
    let monitors = WindowsWorkspaceWindows::default().monitors();
    let areas: Vec<Rect> = monitors.iter().map(|monitor| monitor.work_area).collect();
    let fallback = monitors.iter().find(|monitor| monitor.primary).or(monitors.first()).map_or(Rect { left: 0, top: 0, width: 1280, height: 720 }, |monitor| monitor.work_area);
    fit(saved, &areas, fallback, f64::from(unsafe { GetDpiForSystem() }.max(96)) / 96.0)
}

pub struct SettingsHost {
    config_path: String,
    places: PagePlaces,
    sender: mpsc::Sender<InputMessage>,
    engine: SharedEngine,
    is_running: Box<dyn Fn(&str) -> bool>,
    /// Read at the first opening, because most runs of Haribol never open the settings.
    descriptions: Option<Descriptions>,
    window: Option<PageWindow>,
    is_ready: bool,
    /// What to open when the window is ready (`open_parts`). Empty: the page that the user saw last.
    open_page: String,
    /// Grows with each opening.
    token: u32,
    needs_state: bool,
    /// None while the plugin is off.
    pub automations: Option<Rc<Automations>>,
    /// The page `Programs`. It starts with its first call and ends with the window.
    programs: Option<ProgramsHost>,
    /// The program search of the overview, which reads the same file.
    pub search: Option<ProgramReader>,
    /// Knows the voices for the page of text to speech. None while the plugin is off.
    pub speaker: Option<Rc<dyn Speaker>>,
    /// `window_colors::CHANGES` as the page knows it.
    seen_colors: u64,
    /// The page `Logs` is open, and the number of the newest line that the page has.
    is_log_open: bool,
    seen_log: i64,
    /// False only in the self test.
    pub is_shown: bool,
}

impl SettingsHost {
    /// `is_running` is true for a plugin that runs since the start of the program.
    pub fn new(config_path: &str, places: PagePlaces, sender: mpsc::Sender<InputMessage>, engine: SharedEngine, is_running: Box<dyn Fn(&str) -> bool>) -> SettingsHost {
        SettingsHost { config_path: config_path.to_string(), places, sender, engine, is_running, descriptions: None, window: None, is_ready: false, open_page: String::new(), token: 0, needs_state: false, automations: None, programs: None, search: None, speaker: None, seen_colors: 0, is_log_open: false, seen_log: -1, is_shown: true }
    }

    pub fn is_open(&self) -> bool {
        self.window.is_some()
    }

    fn bounds_file(&self) -> PathBuf {
        PathBuf::from(format!("{}.settings-window.ini", self.config_path))
    }

    fn colors_file(&self) -> PathBuf {
        Path::new(&self.config_path).with_file_name("window-colors.ini")
    }

    fn themes(&self) -> ThemeFiles {
        ThemeFiles { folder: Path::new(&self.config_path).parent().map(Path::to_path_buf).unwrap_or_default() }
    }

    /// Tells the page about a new window color, also when a menu of the dock or of a stash handle changed it. The main loop calls it after each message.
    pub fn look_at_colors(&mut self) {
        let changes = window_colors::CHANGES.load(Ordering::Relaxed);
        if std::mem::replace(&mut self.seen_colors, changes) != changes && self.is_ready {
            if let Some(window) = &self.window {
                window.post(&bridge("windowColorsChanged", Vec::new()));
            }
        }
    }

    /// Gives new lines of the log to the open page `Logs`. The main loop calls it after each message.
    pub fn look_at_log(&mut self) {
        let Some(window) = self.window.as_ref().filter(|_| self.is_ready && self.is_log_open) else { return };
        let (lines, newest) = log::since(self.seen_log);
        self.seen_log = newest;
        if !lines.is_empty() {
            window.post(&bridge("appendLogs", vec![lines.into()]));
        }
    }

    fn read_ini(&self) -> Result<Ini, String> {
        read_config(&self.config_path).map_err(|error| format!("cannot read {}: {error}", self.config_path))
    }

    /// Reads the descriptions with the choices of this computer. The voices come later when nobody asked for them before (`on_voices`).
    fn read_descriptions(&mut self) -> Result<(), String> {
        let voices = self.speaker.as_ref().map(|speaker| speaker.voices()).unwrap_or_default();
        self.descriptions = Some(Descriptions::read(&Layouts { voices, ..crate::layout::choices() })?);
        Ok(())
    }

    /// The voices are known now, so the page gets them.
    pub fn on_voices(&mut self, registry: &ActionRegistry) -> Result<(), String> {
        if self.descriptions.is_none() {
            return Ok(());
        }
        self.read_descriptions()?;
        if self.is_ready { self.post_state(registry, true) } else { Ok(()) }
    }

    /// Opens the window, or brings the open one to the front. `open_page` is a target of `open_parts`, or empty.
    pub fn show(&mut self, open_page: &str, registry: &ActionRegistry) -> Result<(), String> {
        self.open_page = open_page.to_string();
        if let Some(window) = &self.window {
            window.focus();
            if self.is_ready {
                return self.post_state(registry, open_page.is_empty());
            }
            return Ok(());
        }
        if !self.places.project_folder.join(PAGE).is_file() {
            return Err(format!("The settings page is not built: {PAGE} is missing. Run bun run build:browser in the folder ui."));
        }
        if self.descriptions.is_none() {
            self.read_descriptions()?;
        }
        let ini = self.read_ini()?;
        let bounds_file = self.bounds_file();
        let saved = std::fs::read(&bounds_file).ok().and_then(|bytes| Ini::parse(&haribol_core::config::decode(&bytes)).get("SettingsWindow", "Bounds").and_then(parse_bounds));
        let app = AppLook { place: page_place(saved), start_script: PAGE_SCRIPT, bounds_file: Some(bounds_file) };
        let look = PageLook { title: "Haribol! \u{2014} Settings", page: PAGE, size: DEFAULT_SIZE, kind: PageKind::App, is_shown: self.is_shown, app: Some(app) };
        let sender = self.sender.clone();
        let window = PageWindow::open(look, self.places.clone(), move |event| {
            let _ = sender.send(InputMessage::Page(SETTINGS_PAGE, event));
        });
        window.set_background(background_of(is_dark(&ini)));
        self.is_ready = false;
        self.window = Some(window);
        Ok(())
    }

    /// Gives the page the config file as it is now. `keeps_view`: the page stays where the user is.
    fn post_state(&mut self, registry: &ActionRegistry, keeps_view: bool) -> Result<(), String> {
        let ini = self.read_ini()?;
        let (Some(descriptions), Some(window)) = (&self.descriptions, &self.window) else { return Ok(()) };
        let mut more = vec![("theme", if is_dark(&ini) { "dark" } else { "light" }.into()), ("title", "Haribol! \u{2014} Settings".into())];
        let own_theme = self.themes().active().unwrap_or_else(|problem| {
            log::warning("core", &format!("Cannot read the own theme colors: {problem}"));
            String::new()
        });
        more.push(("ownTheme", own_theme.into()));
        // The AutoHotkey version has no page `Programs`, so the page shows it only with this field.
        more.push(("hasPrograms", true.into()));
        let (lines, newest) = log::since(-1);
        self.seen_log = newest;
        more.push(("logs", lines.into()));
        let mut open_page = std::mem::take(&mut self.open_page);
        // Problems of the hotkeys show one time, at the first opening after they came.
        if !keeps_view && open_page.is_empty() && log::take_problems() {
            open_page = "logs".to_string();
            more.push(("logLevelFilter", Json::List(vec![log::ERROR.into(), log::WARNING.into()])));
        }
        if !keeps_view && !open_page.is_empty() {
            self.token += 1;
            more.extend(open_parts(&open_page, self.token));
        }
        let state = Now { ini: &ini, registry, descriptions, is_running: &self.is_running, can_keep: &is_savable, are_rules_paused: lock(&self.engine).are_mappings_paused() }.state(more);
        window.post(&bridge("applyState", vec![state, object([("preserveView", keeps_view.into())])]));
        Ok(())
    }

    /// The program read the config file again. A save that changes more than its own field needs a new state in the page.
    pub fn on_config(&mut self, registry: &ActionRegistry) -> Result<(), String> {
        if std::mem::take(&mut self.needs_state) && self.is_ready {
            return self.post_state(registry, true);
        }
        Ok(())
    }

    pub fn on_event(&mut self, event: PageEvent, registry: &ActionRegistry) -> Result<(), String> {
        match event {
            PageEvent::Ready => {
                self.is_ready = true;
                self.post_state(registry, false)
            }
            PageEvent::Message(text) => {
                let message = Json::parse(&text)?;
                if message.text_of("type") == "call" {
                    let answer = self.answer(message.text_of("name"), message.get("arguments").and_then(Json::list).unwrap_or_default(), message.number_of("id").unwrap_or(0.0), registry);
                    if let (Some(value), Some(window)) = (answer, &self.window) {
                        window.post(&reply(message.number_of("id").unwrap_or(0.0), value));
                    }
                }
                Ok(())
            }
            PageEvent::Closed => {
                self.close();
                Ok(())
            }
            PageEvent::Failed(problem) => {
                self.close();
                Err(problem)
            }
            PageEvent::Left => Ok(()),
        }
    }

    /// A recording ends with the window, so the hotkeys work again.
    fn close(&mut self) {
        lock(&self.engine).end_recording();
        self.window = None;
        self.programs = None;
        self.is_log_open = false;
    }

    /// The user pressed a key while the window records a hotkey.
    pub fn on_recorded(&self, recorded: Recorded) {
        if let Some(window) = &self.window {
            window.post(&object([("type", "recorded".into()), ("value", object([("raw", recorded.raw.into()), ("display", recorded.display.into()), ("final", recorded.is_final.into())]))]));
        }
    }

    /// None: the answer comes later from another thread, or the window is gone.
    fn answer(&mut self, name: &str, arguments: &[Json], id: f64, registry: &ActionRegistry) -> Option<Json> {
        let text = |place: usize| arguments.get(place).and_then(Json::text).unwrap_or_default().to_string();
        let is_yes = arguments.first().is_some_and(|value| value.number() == Some(1.0) || value.bool() == Some(true) || matches!(value.text(), Some("1" | "true")));
        let window = self.window.as_ref()?;
        match name {
            "Minimize" => window.minimize(),
            "SetCloseGuard" => window.set_guard(is_yes),
            "OpenDevTools" => window.open_developer_tools(),
            // The lines come with `look_at_log`.
            "SetLogPageActive" => self.is_log_open = is_yes,
            "ClearLogs" => log::clear(),
            "GetMetricsHistory" | "GetDriveVolumes" if !(self.is_running)("MetricsLogger") => return Some(failure("Metrics Logger plugin is not loaded")),
            // The database and the devices can be slow, so another thread asks them.
            "GetMetricsHistory" => {
                let (poster, history, request) = (window.poster()?, Path::new(&self.config_path).with_file_name("metrics-history.sqlite3"), text(0));
                std::thread::spawn(move || poster.post(&reply(id, crate::metrics::history_reply(&history, &request))));
                return None;
            }
            "GetDriveVolumes" => {
                let poster = window.poster()?;
                std::thread::spawn(move || poster.post(&reply(id, crate::metrics::drives_now())));
                return None;
            }
            "CloseSettings" => {
                self.close();
                return None;
            }
            "StartHotkeyRecording" => {
                lock(&self.engine).begin_recording(RecordOptions::read(&text(0)));
                return Some(object([("success", true.into())]));
            }
            "StopHotkeyRecording" => {
                let recorded = lock(&self.engine).end_recording();
                let is_stopped = recorded.is_some();
                let recorded = recorded.unwrap_or_default();
                return Some(object([("success", is_stopped.into()), ("raw", recorded.raw.into()), ("display", recorded.display.into())]));
            }
            "GetOpenWindows" => {
                let windows: Vec<(String, String)> = open_windows().into_iter().map(|id| (WindowsReader.program(id), WindowsReader.title(id))).collect();
                return Some(success(vec![("windows", programs(&windows))]));
            }
            "GetWindowColors" => {
                let (poster, file) = (window.poster()?, self.colors_file());
                std::thread::spawn(move || poster.post(&reply(id, success(vec![("programs", window_colors::page_rows(&file))]))));
                return None;
            }
            "SetWindowColor" => {
                let saved = program_name(&text(0)).and_then(|program| window_colors::set_program(&self.colors_file(), &program, color_choice(&text(1))?));
                self.refresh_dock();
                return Some(saved.map_or_else(|problem| failure(&problem), |()| success(Vec::new())));
            }
            // The user clicks a color in a picture of the window. The page hears of it by `look_at_colors`.
            "PickWindowColor" => {
                let sender = self.sender.clone();
                let picked = program_name(&text(0)).and_then(|program| window_colors::window_to_pick(&program)).map(|id| {
                    crate::color_pick_window::pick(&self.colors_file(), id, move || {
                        let _ = sender.send(InputMessage::Dock(DockEvent::Shown));
                    });
                });
                return Some(picked.map_or_else(|problem| failure(&problem), |()| success(Vec::new())));
            }
            // The dialog waits for the user, so it has its own thread. The answer is the text of the path, empty without a choice.
            "BrowseForFile" => {
                let (poster, owner, folder) = (window.poster()?, window.hwnd(), self.places.project_folder.clone());
                let (current, kind) = (text(0), text(1));
                std::thread::spawn(move || {
                    let filter = match kind.as_str() {
                        "program" => "Programs\0*.exe;*.lnk;*.bat;*.cmd;*.ahk\0\0",
                        "wav" => "WAV files\0*.wav\0\0",
                        _ => "Audio Files\0*.wav;*.mp3;*.ogg;*.flac\0\0",
                    };
                    let path = browse(owner, "Select file", filter, &start_folder(&current, &folder)).unwrap_or_default();
                    poster.post(&reply(id, shorter(&path, &folder).into()));
                });
                return None;
            }
            // Only this version has it. The main loop plays and shows the rule.
            "TestFeedback" => {
                let rule = Json::parse(&text(0)).and_then(|rule| haribol_core::feedback::Rule::read(&rule));
                return Some(rule.map_or_else(|problem| failure(&problem), |_| {
                    let _ = self.sender.send(InputMessage::TestFeedback(text(0)));
                    success(Vec::new())
                }));
            }
            // The programs and their file have a thread of their own.
            _ if is_programs_call(name) => {
                let (poster, owner, file) = (window.poster()?, window.hwnd(), Path::new(&self.config_path).with_file_name("programs.json"));
                let search = self.search.clone();
                self.programs.get_or_insert_with(|| ProgramsHost::start(file, search)).call(name, arguments, id, poster, owner);
                return None;
            }
            _ if is_page_call(name) => return Some(self.automations.as_ref().map_or_else(|| failure("Automations plugin is not loaded"), |automations| automations.page_call(name, arguments, registry))),
            _ => return Some(self.themes().page_call(name, arguments).unwrap_or_else(|| self.save(name, arguments, registry))),
        }
        Some(true.into())
    }

    /// The dock shows the color of a program too, so it gets a new scene.
    fn refresh_dock(&self) {
        let _ = self.sender.send(InputMessage::Dock(DockEvent::Shown));
    }

    /// The config file is read for each call, so two fast saves see each other.
    fn save(&mut self, name: &str, arguments: &[Json], registry: &ActionRegistry) -> Json {
        let ini = match self.read_ini() {
            Ok(ini) => ini,
            Err(problem) => return failure(&problem),
        };
        let outcome = self.descriptions.as_ref().and_then(|descriptions| Now { ini: &ini, registry, descriptions, is_running: &self.is_running, can_keep: &is_savable, are_rules_paused: lock(&self.engine).are_mappings_paused() }.call(name, arguments));
        let Some(outcome) = outcome else {
            return failure(&format!("{name} is not in this version yet"));
        };
        // One save can change more than one line, so all of them are checked before the first one is written.
        if let Some(change) = outcome.changes.iter().find(|change| !is_savable(&change.key) || !is_savable(change.value.as_deref().unwrap_or_default())) {
            return failure(&format!("The config file cannot keep all letters of this text: {}", change.value.as_deref().unwrap_or(&change.key)));
        }
        for change in &outcome.changes {
            if let Err(problem) = write_change(&self.config_path, change) {
                log::warning("core", &format!("Failed saving {}.{}: {problem}", change.section, change.key));
                return failure(&problem);
            }
            log::debug("core", &format!("Setting saved: {}.{} = {}", change.section, change.key, change.value.as_deref().unwrap_or("(removed)")));
        }
        if !outcome.changes.is_empty() {
            self.needs_state |= outcome.needs_state;
            let _ = self.sender.send(InputMessage::ConfigChanged);
        }
        outcome.reply
    }
}

/// The folder where the file dialog starts: the one of the current file, or the project folder.
fn start_folder(current: &str, project_folder: &Path) -> PathBuf {
    let path = project_folder.join(current.trim());
    if current.trim().is_empty() || !path.exists() {
        project_folder.to_path_buf()
    } else if path.is_dir() {
        path
    } else {
        path.parent().map_or_else(|| project_folder.to_path_buf(), Path::to_path_buf)
    }
}

/// A path inside the project folder without the project folder, so it stays right when the folder moves.
fn shorter(path: &str, project_folder: &Path) -> String {
    let folder = format!("{}\\", project_folder.to_string_lossy().trim_end_matches('\\'));
    match path.get(..folder.len()) {
        Some(start) if start.eq_ignore_ascii_case(&folder) => path[folder.len()..].to_string(),
        _ => path.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_file_of_the_project_has_a_short_path() {
        let folder = Path::new(r"C:\apps\Haribol!");
        assert_eq!(shorter(r"c:\APPS\haribol!\assets\a.wav", folder), r"assets\a.wav");
        assert_eq!(shorter(r"C:\apps\Haribol!2\a.wav", folder), r"C:\apps\Haribol!2\a.wav");
        assert_eq!(shorter("", folder), "");
        let temporary = std::env::temp_dir();
        assert_eq!(start_folder("", &temporary), temporary);
        assert_eq!(start_folder(r"no such file.wav", &temporary), temporary);
    }

    #[test]
    fn the_theme_of_the_settings_wins_over_the_one_of_windows() {
        let dark = |value: &str| is_dark(&Ini::parse(&format!("[GENERAL]\nDarkTheme={value}\n")));
        assert_eq!([dark("0"), dark("1"), dark("4")], [false, true, true]);
    }
}
