//! The window of Device Input and its life in the program: the devices are read from the first opening of the window until the program ends, and the window can close while a device goes on.
//! What the calls of the page mean is in `haribol_core::device_host`.

use crate::device_input::{WindowsDevices, WindowsK20};
use crate::input::InputMessage;
use crate::page_window::{AppLook, PageEvent, PageKind, PageLook, PagePlaces, PageWindow};
use crate::settings_host::{background_of, is_dark, page_place};
use crate::workspace_windows::{is_savable, read_config};
use haribol_core::actions::ActionRegistry;
use haribol_core::descriptions::Descriptions;
use haribol_core::device_bindings::{action_text, Bindings, FileStore};
use haribol_core::device_host::DeviceInputHost;
use haribol_core::device_input::BackendEvent;
use haribol_core::device_k20::K20Mode;
use haribol_core::hotkey_settings::check_action;
use haribol_core::json::Json;
use haribol_core::settings_page::Now;
use haribol_core::settings_window::{bridge, reply, DEFAULT_SIZE, PAGE_SCRIPT};
use haribol_core::theme_files::ThemeFiles;
use std::path::{Path, PathBuf};
use std::sync::mpsc;
use std::time::{Duration, Instant};

/// The name of the window in `InputMessage::Page`.
pub const DEVICE_PAGE: &str = "DeviceInput";
const PAGE: &str = "ui/dist/device-input.html";
/// The actions of the devices take at most this much of one turn of the main loop.
const MOST_ACTIONS: usize = 8;
const LONGEST_TURN: Duration = Duration::from_millis(8);

pub struct DevicePage {
    config_path: PathBuf,
    places: Option<PagePlaces>,
    sender: mpsc::Sender<InputMessage>,
    is_running: Box<dyn Fn(&str) -> bool>,
    /// None until the user opens the window for the first time.
    host: Option<DeviceInputHost>,
    is_suspended: bool,
    window: Option<PageWindow>,
    descriptions: Option<Descriptions>,
    /// The end of the running wait for a gesture.
    wakes_at: Option<Instant>,
    /// False only in the self test.
    pub is_shown: bool,
}

impl DevicePage {
    pub fn new(config_path: &str, places: Option<PagePlaces>, sender: mpsc::Sender<InputMessage>, is_running: Box<dyn Fn(&str) -> bool>) -> DevicePage {
        DevicePage { config_path: PathBuf::from(config_path), places, sender, is_running, host: None, is_suspended: false, window: None, descriptions: None, wakes_at: None, is_shown: true }
    }

    fn beside_config(&self, name: &str) -> PathBuf {
        self.config_path.with_file_name(name)
    }

    /// Starts to read the devices. It reads no input for actions and changes nothing on a device.
    fn start_host(&self) -> Result<DeviceInputHost, String> {
        let sender = self.sender.clone();
        let backend = WindowsDevices::start(move |event| {
            let _ = sender.send(InputMessage::Device(event));
        })?;
        let bindings = Bindings::new(Box::new(FileStore(self.beside_config("device-input-bindings.json"))));
        let mut host = DeviceInputHost::new(Box::new(backend), bindings, K20Mode::new(self.beside_config("DeviceInputPrototype.k20-recovery.ini"), Box::new(WindowsK20)));
        host.is_suspended = self.is_suspended;
        Ok(host)
    }

    /// Opens the window, or brings the open one to the front.
    pub fn show(&mut self) -> Result<(), String> {
        if let Some(window) = &self.window {
            window.focus();
            return Ok(());
        }
        let places = self.places.clone().ok_or("The window needs the WebView2 loader of the project folder")?;
        if !places.project_folder.join(PAGE).is_file() {
            return Err(format!("The page is not built: {PAGE} is missing. Run bun run build:browser in the folder ui."));
        }
        if self.host.is_none() {
            self.host = Some(self.start_host()?);
        }
        let ini = read_config(&self.config_path.to_string_lossy()).map_err(|error| format!("cannot read {}: {error}", self.config_path.display()))?;
        let app = AppLook { place: page_place(None), start_script: PAGE_SCRIPT, bounds_file: None };
        let sender = self.sender.clone();
        let window = PageWindow::open(PageLook { title: "Haribol! \u{2014} Device input", page: PAGE, size: DEFAULT_SIZE, kind: PageKind::App, is_shown: self.is_shown, app: Some(app) }, places, move |event| {
            let _ = sender.send(InputMessage::Page(DEVICE_PAGE, event));
        });
        window.set_background(background_of(is_dark(&ini)));
        self.window = Some(window);
        Ok(())
    }

    /// Stops all devices and their actions.
    pub fn pause(&mut self, reason: &str) {
        if let Some(host) = &mut self.host {
            host.pause(reason);
        }
    }

    /// The hotkeys of Haribol went off or on. Devices never start again on their own.
    pub fn set_suspended(&mut self, is_suspended: bool) {
        self.is_suspended = is_suspended;
        if let Some(host) = &mut self.host {
            host.is_suspended = is_suspended;
            if is_suspended {
                host.pause("Haribol is disabled, so all devices stopped.");
            }
        }
    }

    pub fn on_device(&mut self, event: BackendEvent, registry: &ActionRegistry) {
        if let Some(host) = &mut self.host {
            host.on_event(event, registry);
        }
    }

    /// Runs the actions that the devices asked for. The rest waits for the next turn, so the hotkeys stay fast.
    pub fn run_actions(&mut self, registry: &ActionRegistry, run: &dyn Fn(&str) -> Result<(), String>) {
        let Some(host) = &mut self.host else { return };
        let started = Instant::now();
        for _ in 0..MOST_ACTIONS {
            let Some(request) = host.next_action() else { break };
            let text = action_text(&request.action, registry);
            let problem = run(&text).err();
            host.finished(&request, &text, problem);
            if started.elapsed() >= LONGEST_TURN {
                break;
            }
        }
        if host.has_actions() {
            let _ = self.sender.send(InputMessage::DeviceActions);
        }
        self.wait_for_gesture();
    }

    /// A held button and the time after a short press send no event, so a thread tells when the gesture has its next step.
    fn wait_for_gesture(&mut self) {
        let Some(wait) = self.host.as_ref().and_then(DeviceInputHost::next_wake) else { return };
        // The clock of the device events has steps of 16 ms, so a wait of 0 must not send messages without a pause.
        let wait = Duration::from_millis(wait.max(5));
        let now = Instant::now();
        if self.wakes_at.is_some_and(|time| time > now && time <= now + wait) {
            return;
        }
        self.wakes_at = Some(now + wait);
        let sender = self.sender.clone();
        std::thread::spawn(move || {
            std::thread::sleep(wait);
            let _ = sender.send(InputMessage::DeviceActions);
        });
    }

    pub fn on_page(&mut self, event: PageEvent, registry: &ActionRegistry) -> Result<(), String> {
        match event {
            PageEvent::Ready => self.post_state(registry),
            PageEvent::Message(text) => {
                let message = Json::parse(&text)?;
                if message.text_of("type") == "call" {
                    let id = message.number_of("id").unwrap_or(0.0);
                    let answer = self.answer(message.text_of("name"), message.get("arguments").and_then(Json::list).unwrap_or_default(), registry);
                    if let (Some(value), Some(window)) = (answer, &self.window) {
                        window.post(&reply(id, value));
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

    fn close(&mut self) {
        self.window = None;
        if let Some(host) = &mut self.host {
            host.leave_page();
        }
    }

    /// Gives the page the theme and the list of the actions. The devices come with its first `GetState`.
    fn post_state(&mut self, registry: &ActionRegistry) -> Result<(), String> {
        if self.descriptions.is_none() {
            self.descriptions = Some(Descriptions::read(&crate::layout::choices())?);
        }
        let state = self.with_now(registry, |now| now.state(Vec::new()))?;
        let ini = read_config(&self.config_path.to_string_lossy()).map_err(|error| error.to_string())?;
        let own_theme = ThemeFiles { folder: self.config_path.parent().map(Path::to_path_buf).unwrap_or_default() }.active().unwrap_or_default();
        let part = |name: &str| state.get(name).cloned().unwrap_or(Json::Null);
        let shown = haribol_core::json::object([("generalPage", part("generalPage")), ("plugins", part("plugins")), ("theme", if is_dark(&ini) { "dark" } else { "light" }.into()), ("ownTheme", own_theme.into())]);
        if let Some(window) = &self.window {
            window.post(&bridge("applyState", vec![shown]));
        }
        Ok(())
    }

    fn with_now(&self, registry: &ActionRegistry, read: impl Fn(&Now) -> Json) -> Result<Json, String> {
        let ini = read_config(&self.config_path.to_string_lossy()).map_err(|error| error.to_string())?;
        let descriptions = self.descriptions.as_ref().ok_or("The page is not ready")?;
        Ok(read(&Now { ini: &ini, registry, descriptions, is_running: &self.is_running, can_keep: &is_savable, are_rules_paused: false }))
    }

    /// None: the page is gone, so it needs no answer.
    fn answer(&mut self, name: &str, arguments: &[Json], registry: &ActionRegistry) -> Option<Json> {
        let window = self.window.as_ref()?;
        match name {
            "Minimize" => window.minimize(),
            "SetCloseGuard" => window.set_guard(arguments.first().and_then(Json::bool) == Some(true)),
            "OpenDevTools" => window.open_developer_tools(),
            "CloseWindow" => {
                self.close();
                return None;
            }
            "CheckAction" => {
                let text = arguments.first().and_then(Json::text).unwrap_or_default();
                return Some(self.with_now(registry, |now| check_action(text, now)).unwrap_or_else(|problem| haribol_core::settings_page::failure(&problem)));
            }
            _ => {
                let answer = self.host.as_mut().and_then(|host| host.call(name, arguments, registry));
                return Some(answer.unwrap_or_else(|| haribol_core::settings_page::failure(&format!("{name} is not in this version yet"))));
            }
        }
        Some(true.into())
    }
}
