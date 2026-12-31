//! The Haribol core as a console program: it reads the hotkeys of a config file and runs the actions that the Rust core has.
//!
//! Usage: haribol --config <file> [--live]
//!
//! Without `--live` it only observes: every key reaches the programs, no action runs, and each matched hotkey is printed.
//! This is safe while the AutoHotkey version runs. With `--live` the hotkeys hold their keys back and run their actions.
//! Hotkeys with an action that the core does not have yet are skipped and stay with the AutoHotkey version.
//! Stop it with Ctrl+C in its console.

use haribol_core::actions::ActionRegistry;
use haribol_core::config::Ini;
use haribol_core::auto_layout::{AutoLayout, AutoLayoutSettings, CHECK_WAITS_MS};
use haribol_core::automations::{Automations, AutomationsModule};
use haribol_core::brightness::{self, BrightnessModule};
use haribol_core::clipboard::ClipboardSettings;
use haribol_core::clipboard_host::{ClipboardEvent, ClipboardModule};
use haribol_core::control_surface::{is_lit, ControlSurfaceModule, Facts};
use haribol_core::hotkey_modes::{HotkeyModesModule, Leave, ModeStep, ModeTable};
use haribol_core::key_hints::{self, Hint, HintHotkey, HintSettings};
use haribol_core::key_history::{self, HistorySettings, KeyHistoryModule};
use haribol_core::hot_corners::{self, CornerSettings};
use haribol_core::feedback::{self, Feedback, FeedbackSettings, Given, Place};
use haribol_core::islands::{self, IslandSettings};
use haribol_windows::hint_window::{HintWindow, HINT_PAGE};
use haribol_windows::history_window::{HistoryWindow, HISTORY_PAGE};
use haribol_windows::hot_corners::HotCorners;
use haribol_windows::island_window::{IslandEvent, Islands};
use haribol_windows::mode_menu::{ModeMenu, MODE_PAGE};
use haribol_core::device_host::DeviceInputModule;
use haribol_core::dock::{Order, Requests};
use haribol_core::drag::{DragController, DragOptions, WinDragModule, Zones};
use haribol_core::general::GeneralModule;
use haribol_core::log;
use haribol_core::notice::{Bar, Urgency};
use haribol_core::overview::OverviewModule;
use haribol_windows::workspace_windows::WindowsDragDesk;
use haribol_windows::app_icon::{AppIcon, AppIconEvent};
use haribol_windows::automations::WindowsAutomations;
use haribol_windows::clipboard::{ClipboardStart, WindowsClipboardHistory};
use haribol_windows::metrics::{MetricsCollector, MetricsSettings};
use haribol_windows::page_window::{PageEvent, PagePlaces};
use haribol_windows::tray_icon::{TrayEvent, TrayIcon, TrayScene};
use haribol_windows::overview_window::{OverviewEvent, OverviewHost, OverviewSettings, OverviewWindow};
use haribol_windows::web_view::find_loader;
use haribol_core::runtime::{AppModule, Runtime, SharedEngine};
use haribol_core::window_actions::{may_change, parse_border_color, parse_classes, Borders, BlockedClasses, ManagerOptions, WindowControl, WindowManagerModule};
use haribol_windows::drag_feedback::{DragFeedbackWindows, FeedbackLook};
use haribol_windows::device_page::{DevicePage, DEVICE_PAGE};
use haribol_windows::dock_window::{settings_of, DockEvent, DockScene, DockWindow};
use haribol_windows::input::{next_message, send_events, send_mask, tap_key, InputHooks, InputMessage, WindowsKeySender, WindowsPointerWatch};
use haribol_core::dock::MenuChoice;
use haribol_core::rachana::RachanaModule;
use haribol_core::resize_dialog::{ResizeDialogModule, ResizeSettings};
use haribol_core::swap_rules::SwapModule;
use haribol_core::stash::{StashCommand, StashModule};
use haribol_core::sounds::{SoundModule, Sounds};
use haribol_core::speech::{say_feedback, Speaker, SpeechModule, SpeechSettings};
use haribol_core::text_locale::TextLocaleModule;
use haribol_core::touch::{GestureController, TouchModule};
use haribol_windows::settings_host::{SettingsHost, SETTINGS_PAGE};
use haribol_windows::stash_window::{StashOptions, StashWindows};
use haribol_windows::surface_page::SurfacePage;
use haribol_windows::launch::{open_with_explorer, WindowsLauncher};
use haribol_core::program_search::{actions_for_search, Choice};
use haribol_windows::program_search::SearchHost;
use haribol_windows::quick_panel::{pick, variable};
use haribol_core::quick::Run;
use haribol_core::hotkey::Hotkey;
use haribol_core::keys::Key;
use haribol_core::runtime::lock;
use haribol_windows::layout::WindowsLayouts;
use haribol_windows::layout_watch::LayoutWatch;
use haribol_windows::sound_player::SoundPlayer;
use haribol_windows::speaker::{SpeechEvent, SystemSpeaker};
use haribol_windows::window_control::WindowsControl;
use haribol_core::json::{object, Json};
use haribol_core::window_patterns::{preview, RecentWindow, Rules, WindowReader, CLOSE_LIST};
use haribol_core::workspaces::{Switcher, WorkspaceWindows, WorkspacesModule};
use haribol_core::WindowId;
use haribol_windows::workspace_events::{quit_on_console_end, WorkspaceEvents};
use haribol_windows::workspace_windows::{can_show_active_border, local_time_text, open_windows, ask_to_close, read_config, read_window, write_config_value, write_window_list, WindowsReader, WindowsWorkspaceWindows};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::path::Path;
use std::rc::Rc;
use std::time::{Duration, Instant};
use std::sync::mpsc;

/// Gives a field of the rule card a new value.
fn set_field(card: &mut Option<Json>, name: &str, value: Json) {
    if let Some(Json::Object(fields)) = card {
        fields.retain(|(known, _)| known != name);
        fields.push((name.to_string(), value));
    }
}

/// False for a plugin in the list `DisabledPlugins` of the section `[GENERAL]`.
fn is_plugin_on(ini: &Ini, name: &str) -> bool {
    !ini.get("GENERAL", "DisabledPlugins").unwrap_or_default().split(',').any(|disabled| disabled.trim().eq_ignore_ascii_case(name))
}

fn clipboard_settings(ini: &Ini) -> ClipboardSettings {
    ClipboardSettings::read(|name| ini.get("Clipboard", name).map(str::to_string))
}

/// The card "Make a rule" for the page: the windows that appeared lately, the given window first, and nothing chosen yet.
fn rule_card(rules: &Rules, pick: Option<WindowId>, windows: &WindowsWorkspaceWindows) -> Json {
    let pick = pick.filter(|id| windows.exists(*id) && windows.process_of(*id) != std::process::id());
    let first = pick.map(|id| RecentWindow { id, time: local_time_text(), program: WindowsReader.program(id), class_name: WindowsReader.class_name(id), title: WindowsReader.title(id) });
    let recent = rules.rule_windows(first).into_iter().map(|window| {
        object([("id", window.id.into()), ("time", window.time.into()), ("program", window.program.into()), ("className", window.class_name.into()), ("title", window.title.into()), ("open", i32::from(windows.exists(window.id)).into())])
    });
    object([("recent", recent.collect::<Vec<_>>().into()), ("pick", pick.unwrap_or(0).into()), ("hasFocusRules", true.into()), ("matches", Vec::<Json>::new().into()), ("problem", "".into())])
}

/// A window rule closed a window: the request, one line for the log and a note. A click on the note turns the rule off.
fn close_by_rule(id: WindowId, rule: &str, notices: &dyn haribol_core::notice::Notices, sender: &mpsc::Sender<InputMessage>) {
    let (title, program) = (WindowsReader.title(id), WindowsReader.program(id));
    log::info("Workspaces", &format!("Window rule {rule} closed the window '{title}' of {program}"));
    ask_to_close(id);
    let (entry, sender) = (rule.to_string(), sender.clone());
    notices.note("Closed by a window rule", &format!("{program}: {title}\nClick here to turn this rule off: {rule}"), CLOSE_NOTE_MS, Box::new(move || {
        let _ = sender.send(InputMessage::DropCloseRule(entry));
    }));
}

/// How long the note of a closed window and the tips of the window rules stay.
const CLOSE_NOTE_MS: u32 = 6000;
const RULE_TIP_MS: u32 = 1500;
/// How long the note of a window that did not get the focus stays.
const FOCUS_NOTE_MS: u32 = 4000;
/// How long the note with a new brightness stays.
const BRIGHTNESS_MS: u32 = 1500;
/// How long a sentence of a module stays.
const TELL_MS: u32 = 7000;

/// How long a tip of a feedback rule stays: longer for a long text.
fn reading_ms(text: &str) -> u32 {
    (RULE_TIP_MS + 40 * text.chars().count() as u32).min(TELL_MS)
}

/// The rules for the feedback of actions. The log gets the rules that cannot work.
fn feedback_settings(ini: &Ini) -> FeedbackSettings {
    let settings = FeedbackSettings::read(|name| ini.get(feedback::SECTION, name).map(str::to_string));
    for problem in &settings.problems {
        log::warning(feedback::SECTION, problem);
    }
    settings
}

/// The label of an action and the module that has it, for the menu of a hotkey mode, the key hints and the feedback.
fn action_name(descriptions: Option<&haribol_core::descriptions::Descriptions>, modules: &[(&'static str, &'static str)], name: &str) -> (String, String) {
    let label = descriptions.and_then(|descriptions| descriptions.action(name)).map(|action| action.text_of("label").to_string()).filter(|label| !label.is_empty()).unwrap_or_else(|| name.to_string());
    let module = modules.iter().find(|(_, action)| action.eq_ignore_ascii_case(name)).map_or("", |(module, _)| *module);
    (label, module.to_string())
}

fn speech_settings(ini: &Ini) -> SpeechSettings {
    SpeechSettings::read(|name| ini.get(haribol_core::speech::SECTION, name).map(str::to_string))
}

fn hint_settings(ini: &Ini) -> HintSettings {
    HintSettings::read(|name| ini.get(key_hints::SECTION, name).map(str::to_string))
}

fn history_settings(ini: &Ini) -> HistorySettings {
    HistorySettings::read(|name| ini.get(key_history::SECTION, name).map(str::to_string))
}

fn theme_of(ini: &Ini) -> i64 {
    ini.get("GENERAL", "DarkTheme").and_then(|text| text.trim().parse::<i64>().ok()).unwrap_or(1)
}

fn corner_settings(ini: &Ini) -> CornerSettings {
    CornerSettings::read(|name| ini.get(hot_corners::SECTION, name).map(str::to_string))
}

fn island_settings(ini: &Ini) -> IslandSettings {
    IslandSettings::read(|name| ini.get(islands::SECTION, name).map(str::to_string))
}

/// The window classes that get no Ctrl+C.
fn no_copy_of(ini: &Ini) -> &str {
    ini.get("BLOCKLISTS", "NoCtrlCHotkey").or_else(|| ini.get("BLACKLISTS", "NoCtrlCHotkey")).unwrap_or_default()
}

/// The direction keys of Workspaces: the switch keys with W, D, S or A go to the workspace in that direction, and two of them name a corner.
struct Chord {
    /// The subscriptions of the switch keys, with their directions.
    ids: HashMap<haribol_core::input::BindingId, u32>,
    /// `SwitchModifier` of Workspaces.
    modifier: String,
    /// Up 1, right 2, down 4, left 8.
    bits: u32,
    /// The number of the newest wait.
    stamp: u64,
    keys: Vec<(Key, u32)>,
    engine: SharedEngine,
    sender: mpsc::Sender<InputMessage>,
}

impl Chord {
    /// Subscribes the switch keys with this text in front of them, and takes the old ones away.
    fn bind(&mut self, modifier: &str) {
        for (id, _) in self.ids.drain() {
            lock(&self.engine).unsubscribe(id);
        }
        self.keys.clear();
        self.modifier = modifier.to_string();
        for (name, bit) in [("w", 1), ("d", 2), ("s", 4), ("a", 8)] {
            match (Hotkey::parse(&format!("{modifier}{name}")), Key::from_name(name)) {
                (Ok(hotkey), Some(key)) => {
                    self.ids.insert(lock(&self.engine).subscribe(hotkey, None, false), bit);
                    self.keys.push((key, bit));
                }
                (Err(problem), _) => log::warning("Workspaces", &format!("the switch key {modifier}{name} is not usable: {problem}")),
                _ => {}
            }
        }
    }

    /// The direction keys for the key hints.
    fn hints(&self) -> Vec<HintHotkey> {
        let words = [("w", "Workspace up"), ("d", "Workspace right"), ("s", "Workspace down"), ("a", "Workspace left")];
        words.into_iter().filter_map(|(name, label)| Some(HintHotkey { hotkey: Hotkey::parse(&format!("{}{name}", self.modifier)).ok()?, condition: None, hint: Hint::Words(label.to_string(), "Workspaces".to_string()) })).filter(|_| !self.ids.is_empty()).collect()
    }

    /// A direction key went down. Keys that are still down count too: hold W and press D for the top right corner. The answer comes as `InputMessage::GoDirection` after the wait for a second key.
    fn press(&mut self, bit: u32) {
        self.bits |= bit;
        {
            let engine = lock(&self.engine);
            self.bits |= self.keys.iter().filter(|(key, _)| engine.is_held(*key)).fold(0, |bits, (_, held)| bits | held);
        }
        self.stamp += 1;
        let (stamp, sender) = (self.stamp, self.sender.clone());
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(CHORD_MS));
            let _ = sender.send(InputMessage::GoDirection(stamp));
        });
    }
}

/// The look of the borders that Haribol draws itself.
fn border_look(ini: &Ini) -> haribol_core::border::BorderLook {
    haribol_core::border::BorderLook::read(|name| ini.get("WindowManager", name).map(str::to_string))
}

/// The border color of the active window. None: it has no color of its own.
fn active_border_color(ini: &Ini) -> Option<u32> {
    let is_on = |name: &str| ini.get("WindowManager", name).is_none_or(haribol_core::options::is_on_text);
    let own_color = || ini.get("WindowManager", "ActiveWindowBorderColor").and_then(parse_border_color).unwrap_or(0x0000_78D7);
    is_on("ActiveWindowBorderEnabled").then(|| if is_on("ActiveWindowBorderUseAccent") { haribol_windows::border_window::accent_color() } else { own_color() })
}

fn manager_options(ini: &Ini) -> ManagerOptions {
    ManagerOptions::read(|name| ini.get("WindowManager", name).map(str::to_string))
}

fn overview_settings(ini: &Ini) -> OverviewSettings {
    OverviewSettings::read(|section, key| ini.get(section, key).map(str::to_string))
}

fn drag_options(ini: &Ini) -> DragOptions {
    let flag = |name: &str| ini.get("WinDrag", name).is_none_or(haribol_core::options::is_on_text);
    let threshold = ini.get("WinDrag", "SnapEdgeThreshold").and_then(|text| text.trim().parse().ok()).unwrap_or(50);
    DragOptions {
        zones: Some(Zones { on_release: flag("SnapOnRelease"), threshold, half_screen: flag("SnapHalfScreen"), quarter_corners: flag("SnapQuarterCorners"), maximize_on_top: flag("SnapMaximizeOnTop"), minimize_on_bottom: flag("SnapMinimizeOnBottom") }),
        show_tip: flag("ShowGeometryTooltip"),
        bring_to_front: ini.get("WinDrag", "BringToFront").is_some_and(haribol_core::options::is_on_text),
        show_content: haribol_core::drag::ShowContent { on_move: flag("ShowWindowContentOnMove"), on_resize: flag("ShowWindowContentOnResize"), on_quick: flag("ShowWindowContentOnQuickPosition") },
    }
}

/// The zone under the pointer, the guide lines and the size text of a drag.
fn drag_feedback(ini: &Ini) -> Rc<DragFeedbackWindows> {
    let color = ini.get("WinDrag", "OverlayColor").and_then(haribol_core::window_color::parse_color).unwrap_or(0x2080DD);
    let opacity = ini.get("WinDrag", "OverlayOpacity").and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(80).clamp(0, 255) as u8;
    Rc::new(DragFeedbackWindows::start(FeedbackLook { color, opacity }))
}

/// The window classes that no window action touches.
fn blocked_classes_of(ini: &Ini) -> Vec<String> {
    parse_classes(ini.get("GENERAL", "BlocklistGlobalWindowClasses").unwrap_or_default())
}

fn stash_options(ini: &Ini, config_path: &str) -> StashOptions {
    let mut options = StashOptions::read(|name| ini.get("WindowStash", name).map(str::to_string), Path::new(config_path).with_file_name("window-colors.ini"));
    let no_move = ini.get("BLOCKLISTS", "NoMoveResize").or_else(|| ini.get("BLACKLISTS", "NoMoveResize")).unwrap_or_default();
    options.blocked_classes = blocked_classes_of(ini).into_iter().chain(parse_classes(no_move).into_iter().filter(|entry| !entry.contains(':'))).collect();
    options
}

fn card_look(ini: &Ini) -> haribol_core::notice::CardLook {
    haribol_core::notice::CardLook::read(|name| ini.get("GENERAL", name).map(str::to_string))
}

const APP_NAME: &str = "Haribol!";
/// Actions with their own line in the menu of the icon in the tray.
const ICON_LINES: &[(&str, &str)] = &[("Settings", "settings"), ("Show or hide the control surface", "ToggleControlSurface"), ("Key rules on/off", "ToggleSwapRules"), ("Device input", "ShowDeviceInput"), ("Stop all device input", "PauseDeviceInput")];
/// The wheel over the icon in the tray runs its action not more often than this.
const WHEEL_PAUSE: Duration = Duration::from_millis(50);

/// Two direction keys name a corner. Wait this long for the second one.
const CHORD_MS: u64 = 70;

/// Sends the releases of keys that a rule held down and that is off now.
fn send_waiting(engine: &SharedEngine) {
    let events = lock(engine).take_waiting();
    if let Err(problem) = send_events(&events) {
        log::warning("SwapButtonsHandler", &problem);
    }
}

/// The hotkeys of the config file were subscribed.
fn tell_hotkeys(count: usize, skipped: &[String]) {
    log::info("hotkeys", &format!("{count} subscribed, {} skipped", skipped.len()));
    for line in skipped {
        log::warning("hotkeys", &format!("skipped: {line}"));
    }
    log::set_problems(!skipped.is_empty());
}

/// The text in front of the switch keys of Workspaces.
fn switch_modifier_of(ini: &Ini) -> String {
    ini.get("Workspaces", "SwitchModifier").map(str::trim).filter(|text| !text.is_empty()).unwrap_or("!+").to_string()
}

/// Returns true when the user wants Haribol to start again.
fn run() -> Result<bool, String> {
    haribol_windows::use_real_pixels();
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let live = arguments.iter().any(|argument| argument == "--live");
    let config_path = arguments.iter().position(|argument| argument == "--config").and_then(|place| arguments.get(place + 1)).ok_or("Usage: haribol --config <file> [--live]")?;
    let ini = read_config(config_path).map_err(|error| format!("cannot read {config_path}: {error}"))?;
    log::set_clock(haribol_windows::workspace_windows::local_time);
    // Only the live program writes the file of `LogToFile`.
    let log_folder = live.then(|| Path::new(config_path).with_file_name("logs"));
    log::configure(&ini, log_folder.as_deref());
    // A plugin of `DisabledPlugins` has no actions and no windows until the next start.
    let is_on = |name: &str| is_plugin_on(&ini, name);
    // Workspaces moves windows only in the live mode.
    let has_workspaces = live && is_on("Workspaces");

    let (sender, receiver) = mpsc::channel();
    let engine = SharedEngine::default();
    let mut registry = ActionRegistry::default();
    let reload_sender = sender.clone();
    registry.add_module(&AppModule { engine: engine.clone(), reload: Rc::new(move || {
        let _ = reload_sender.send(InputMessage::Reload);
    }) })?;
    let notice_windows = Rc::new(haribol_windows::notice_window::NoticeWindows::start());
    haribol_windows::motion::configure(ini.get("GENERAL", "Motion").unwrap_or_default());
    notice_windows.set_look(card_look(&ini));
    let notices: Rc<dyn haribol_core::notice::Notices> = notice_windows.clone();
    // `SkipIfBlocklisted` asks if the window under the pointer is in a window list.
    // The config as it is now: another program can change the file while Haribol runs.
    let current = Rc::new(RefCell::new(ini.clone()));
    let list_ini = current.clone();
    let is_in_list: Rc<dyn Fn(&str) -> bool> = Rc::new(move |name| {
        let patterns = haribol_core::hotkey_exclusions::list_text(&list_ini.borrow(), name).map(|text| haribol_core::window_patterns::parse_list(&text)).unwrap_or_default();
        WindowsControl.under_cursor().is_some_and(|id| haribol_core::window_patterns::matches(&patterns, id, &WindowsReader))
    });
    registry.add_module(&GeneralModule { sender: Rc::new(WindowsKeySender { engine: engine.clone() }), launcher: Rc::new(WindowsLauncher), notices: notices.clone(), is_in_list })?;
    let blocked_classes: BlockedClasses = Rc::new(RefCell::new(blocked_classes_of(&ini)));
    // A window on top has a colored border, and the active window too when `ActiveWindowBorderEnabled` is on. Borders show only in the live mode.
    let has_borders = live && is_on("WindowManager");
    // Windows 11 draws the colored border. On an older Windows Haribol draws it itself, with the look of the settings `WindowBorder...`.
    let mut own_borders = has_borders.then(|| haribol_windows::border_window::OwnBorderWindows::start(border_look(&ini)));
    let borders = Rc::new(Borders::new(Rc::new(WindowsControl), active_border_color(&ini).filter(|_| has_borders)));
    let manager = Rc::new(Cell::new(manager_options(&ini)));
    if is_on("WindowManager") {
        registry.add_module(&WindowManagerModule { borders: has_borders.then(|| borders.clone()), control: Rc::new(WindowsControl), blocked_classes: blocked_classes.clone(), options: manager.clone(), full_screen: Rc::default() })?;
    }
    let control: Rc<dyn WindowControl> = Rc::new(WindowsControl);
    let space_windows = Rc::new(WindowsWorkspaceWindows::default());
    let mut drags = DragController::new(control.clone(), engine.clone(), Rc::new(WindowsPointerWatch), blocked_classes.clone());
    // A dragged window goes to the edges of the screen and of other windows, with the settings of WinDrag.
    let drag_settings = overview_settings(&ini);
    let drag_desk = Rc::new(WindowsDragDesk(space_windows.clone(), Cell::new(drag_settings.quick_code()), Cell::new(drag_settings.sticky_code())));
    drags.snap = Some((drag_desk.clone(), Cell::new(drag_settings.magnet)));
    drags.options.set(drag_options(&ini));
    // The zone under the pointer, the guide lines and the size text show only in the live mode: without it no drag starts.
    let has_drags = live && is_on("WinDrag");
    if has_drags {
        drags.feedback.replace(Some(drag_feedback(&ini)));
    }
    let drags = Rc::new(drags);
    if is_on("WinDrag") {
        registry.add_module(&WinDragModule { controller: drags.clone() })?;
    }
    let (touch_config, touch_sender, touch_control) = (current.clone(), sender.clone(), control.clone());
    let touch_settings = move || {
        let number = |name: &str, default: i32| touch_config.borrow().get("TouchGesturesSimulator", name).and_then(|text| text.trim().parse().ok()).unwrap_or(default);
        (number("MaxTouchPoints", 10), number("TouchRadiusInPixels", 50))
    };
    let touch_screen = haribol_windows::touch::WindowsTouch::start(move |problem| {
        let _ = touch_sender.send(InputMessage::Tell("Touch gestures", problem));
    });
    let gestures = Rc::new(GestureController::new(engine.clone(), Rc::new(WindowsPointerWatch), Rc::new(move || touch_control.pointer()), Rc::new(touch_screen), Rc::new(WindowsKeySender { engine: engine.clone() }), Rc::new(touch_settings)));
    if is_on("TouchGesturesSimulator") {
        registry.add_module(&TouchModule { controller: gestures.clone(), write_setting: Rc::new(haribol_windows::touch::write_touchpad_setting) })?;
    }
    let switcher = Rc::new(RefCell::new(Switcher::new(space_windows.clone())));
    let rules = Rc::new(RefCell::new(Rules::new(|name| ini.get("BLOCKLISTS", name).map(str::to_string))));
    for problem in &rules.borrow().problems {
        log::warning("Workspaces", problem);
    }
    let state_is_new = Rc::new(Cell::new(false));
    {
        let mut switcher = switcher.borrow_mut();
        let state_is_new = state_is_new.clone();
        switcher.on_changed = Some(Box::new(move || state_is_new.set(true)));
        switcher.on_log = Some(Box::new(|line| log::info("Workspaces", line)));
        // The window rules of the user, from the window lists: AllWorkspaces, NotManaged and OnWorkspace1 to OnWorkspace8. The answers for each window are kept, so a switch reads no program names.
        let rules_for = |use_rules: fn(&mut Rules, WindowId) -> bool| {
            let rules = rules.clone();
            Some(Box::new(move |root| use_rules(&mut rules.borrow_mut(), root)) as Box<dyn Fn(WindowId) -> bool>)
        };
        switcher.is_everywhere = rules_for(|rules, root| rules.is_everywhere(root, &WindowsReader));
        switcher.is_ignored = rules_for(|rules, root| rules.is_ignored(root, &WindowsReader));
        let desk_rules = rules.clone();
        switcher.rule_of = Some(Box::new(move |root, fresh| desk_rules.borrow_mut().workspace_of(root, &WindowsReader, fresh)));
        let focus_rules = rules.clone();
        switcher.focus_rule = Some(Box::new(move |id, is_same_program| focus_rules.borrow().focus_rule(id, is_same_program, &WindowsReader)));
        let (denied_notices, denied_sender) = (notices.clone(), sender.clone());
        switcher.on_denied = Some(Box::new(move |id| {
            let (title, program, sender) = (WindowsReader.title(id), WindowsReader.program(id), denied_sender.clone());
            log::info("Workspaces", &format!("A window rule kept the focus from '{title}' of {program}"));
            denied_notices.note(&format!("{program} wanted the focus"), &format!("{title}\nClick here to go to this window"), FOCUS_NOTE_MS, Box::new(move || {
                let _ = sender.send(InputMessage::Dock(DockEvent::Request(id)));
            }));
        }));
    }
    // A change of a window list goes into the config file at once, as the settings page of the AutoHotkey version writes it.
    let save_lists = {
        let config_path = config_path.clone();
        // The answer is the first problem, for the rule card. Every problem is printed.
        move |saved: &[(String, String)]| {
            let mut first = None;
            for (name, text) in saved {
                if let Err(problem) = write_window_list(&config_path, name, text) {
                    log::warning("Workspaces", &problem);
                    first.get_or_insert(problem);
                }
            }
            first
        }
    };
    // The program of the window goes into the list AllWorkspaces, or out of it. Its windows follow at once: a window that is away comes back.
    // The answer is the text of the tip, None when there is no window of a program.
    let toggle_program: Rc<dyn Fn(WindowId) -> Option<String>> = {
        let (rules, switcher, windows, save_lists) = (rules.clone(), switcher.clone(), space_windows.clone(), save_lists.clone());
        Rc::new(move |id| {
            let root = windows.root_of(id);
            let program = WindowsReader.program(root);
            if program.is_empty() || windows.process_of(root) == std::process::id() {
                return None;
            }
            let change = rules.borrow_mut().toggle_everywhere(&program);
            save_lists(&change.saved);
            let is_still = rules.borrow_mut().is_everywhere(root, &WindowsReader);
            let mut switcher = switcher.borrow_mut();
            if change.is_removed && !is_still {
                let process = windows.process_of(root);
                for placed in switcher.read() {
                    if windows.process_of(placed.window.root) == process {
                        switcher.set_everywhere(placed.window.id, false);
                    }
                }
            }
            switcher.arrange();
            log::info("Workspaces", &format!("{program} {}", if is_still { "is on all workspaces" } else { "is on one workspace again" }));
            Some(change.everywhere_tip(&program, is_still))
        })
    };
    // Only the action shows a tip. In a menu the user sees the change.
    let toggle_with_tip: Rc<dyn Fn(WindowId) -> bool> = {
        let (toggle_program, notices) = (toggle_program.clone(), notices.clone());
        Rc::new(move |id| {
            let tip = toggle_program(id);
            notices.tip(tip.as_deref().unwrap_or("No window of a program here"), RULE_TIP_MS);
            tip.is_some()
        })
    };
    // "Always open on this workspace": the program of the window goes into the list of its workspace, or out of it.
    let toggle_program_workspace = {
        let (rules, switcher, windows, save_lists) = (rules.clone(), switcher.clone(), space_windows.clone(), save_lists.clone());
        move |id: WindowId| {
            let root = windows.root_of(id);
            let (program, title) = (WindowsReader.program(root), WindowsReader.title(root));
            let workspace = switcher.borrow().workspace_of(root).unwrap_or(0);
            if program.is_empty() || workspace < 1 || windows.process_of(root) == std::process::id() {
                return;
            }
            let change = rules.borrow_mut().toggle_workspace(&program, &title, workspace);
            save_lists(&change.saved);
            if change.left_everywhere {
                switcher.borrow_mut().set_everywhere(root, false);
            }
            log::info("Workspaces", &format!("{} {}", change.entry, if change.is_removed { "opens on any workspace again".to_string() } else { format!("opens on workspace {workspace}") }));
        }
    };
    if is_on("Workspaces") {
        registry.add_module(&WorkspacesModule { switcher: switcher.clone(), control: control.clone(), blocked_classes: blocked_classes.clone(), toggle_program: Some(toggle_with_tip) })?;
    }
    // The action only asks: the main loop opens the map, because the switcher is busy while an action runs.
    let toggle_sender = sender.clone();
    let rule_sender = sender.clone();
    let make_rule: Rc<dyn Fn(Option<WindowId>)> = Rc::new(move |window| {
        let _ = rule_sender.send(InputMessage::MakeRule(window));
    });
    let overview_module = OverviewModule { toggle: Rc::new(move || {
        let _ = toggle_sender.send(InputMessage::ToggleOverview);
    }), make_rule: Some((control.clone() as Rc<dyn WindowControl>, make_rule)) };
    if is_on("Workspaces") {
        registry.add_module(&overview_module)?;
    }
    let selection = Rc::new(haribol_windows::text_selection::WindowsSelection::new(no_copy_of(&ini)));
    if is_on("TextLocaleManager") {
        registry.add_module(&TextLocaleModule { layouts: Rc::new(WindowsLayouts), selection: selection.clone(), notices: notices.clone() })?;
    }
    // The voice starts at the first phrase, on its own thread.
    let speaker: Option<Rc<dyn Speaker>> = is_on(haribol_core::speech::SECTION).then(|| {
        let speech_sender = sender.clone();
        Rc::new(SystemSpeaker::start(move |event| {
            let _ = speech_sender.send(match event {
                SpeechEvent::Voices => InputMessage::Voices,
                SpeechEvent::Problem(problem) => InputMessage::Tell("Text to speech", problem),
            });
        })) as Rc<dyn Speaker>
    });
    if let Some(speaker) = &speaker {
        let speech_config = current.clone();
        registry.add_module(&SpeechModule { speaker: speaker.clone(), selection: selection.clone(), notices: notices.clone(), settings: Rc::new(move || speech_settings(&speech_config.borrow())), clock: haribol_windows::workspace_windows::local_time })?;
    }
    // The sounds have a thread of their own. While the hotkeys are off, Haribol makes no sound.
    let sounds: Option<Rc<dyn Sounds>> = is_on(feedback::SECTION).then(|| {
        let sound_sender = sender.clone();
        Rc::new(SoundPlayer::start(haribol_windows::web_view::plain_folder(Path::new(config_path)), move |problem| {
            let _ = sound_sender.send(InputMessage::Tell("Sound", problem));
        })) as Rc<dyn Sounds>
    });
    if let Some(sounds) = &sounds {
        let (volume_config, volume_engine) = (current.clone(), engine.clone());
        let volume = move || {
            let is_quiet = lock(&volume_engine).is_suspended();
            (!is_quiet).then(|| FeedbackSettings::read(|name| volume_config.borrow().get(feedback::SECTION, name).map(str::to_string)).volume)
        };
        registry.add_module(&SoundModule { sounds: sounds.clone(), volume: Rc::new(volume) })?;
    }
    // The layout that follows the active window, and the tip when typing starts. Only in the live mode.
    let read_auto_layout = |ini: &Ini| {
        let settings = AutoLayoutSettings::read(|name| ini.get("TextLocaleManager", name).map(str::to_string));
        for problem in &settings.problems {
            log::warning("TextLocaleManager", problem);
        }
        haribol_windows::input::watch_typing(settings.has_tip);
        settings
    };
    let mut auto_layout = (live && is_on("TextLocaleManager")).then(|| AutoLayout::new(Rc::new(WindowsLayouts), notices.clone(), read_auto_layout(&ini)));
    // Before the first window is hidden: a small second program brings the windows back when this one ends by force.
    if live && (is_on("Workspaces") || is_on("WindowStash")) {
        haribol_windows::guard::start(&Path::new(config_path).with_file_name("logs").join("guard.log"), None);
    }
    // Windows wait at the screen edges only in the live mode. Without it the actions are known and do nothing.
    let stash = (live && is_on("WindowStash")).then(|| StashWindows::start(stash_options(&ini, config_path)));
    let send_to_stash: Rc<dyn Fn(StashCommand)> = match &stash {
        Some(stash) => Rc::new(stash.sender()),
        None => Rc::new(|_| {}),
    };
    if is_on("WindowStash") {
        registry.add_module(&StashModule { send: send_to_stash })?;
    }
    let has_key_rules = live && is_on("SwapButtonsHandler");
    if is_on("SwapButtonsHandler") {
        registry.add_module(&SwapModule { engine: engine.clone(), notices: notices.clone() })?;
    }
    if has_key_rules {
        lock(&engine).active_program = Some(std::sync::Arc::new(haribol_windows::workspace_windows::active_program));
        for problem in haribol_core::swap_rules::load(&engine, &ini) {
            log::warning("SwapButtonsHandler", &problem);
        }
    }
    let project_folder = haribol_windows::web_view::plain_folder(Path::new(config_path));
    let data_folder = std::env::var_os("LOCALAPPDATA").map_or_else(std::env::temp_dir, std::path::PathBuf::from).join("Haribol").join("WebView2");
    let page_places = find_loader(&project_folder).map(|loader| PagePlaces { loader, data_folder, project_folder: project_folder.clone() });
    // The key history is off until the user turns it on.
    let key_history = Rc::new(RefCell::new(HistoryWindow::new(page_places.clone().filter(|_| live), sender.clone(), history_settings(&ini))));
    if is_on(key_history::SECTION) {
        let (strip, strip_config) = (key_history.clone(), current.clone());
        registry.add_module(&KeyHistoryModule { toggle: Rc::new(move || strip.borrow_mut().toggle(theme_of(&strip_config.borrow()))) })?;
    }
    // The history of the clipboard. It has its own threads, so a large picture does not stop the hotkeys.
    let clipboard = (live && is_on("Clipboard")).then(|| WindowsClipboardHistory::start(ClipboardStart { settings: clipboard_settings(&ini), config_path: config_path.to_string(), folder: project_folder.clone(), places: page_places.clone() }, sender.clone()));
    let clipboard_sender = clipboard.as_ref().map(WindowsClipboardHistory::sender);
    let clipboard_module = ClipboardModule { send: Rc::new(move |event| {
        if let Some(sender) = &clipboard_sender {
            let _ = sender.send(event);
        }
    }) };
    if is_on("Clipboard") {
        registry.add_module(&clipboard_module)?;
    }
    let metrics_settings = |ini: &Ini| MetricsSettings::read(|name| ini.get("MetricsLogger", name).map(str::to_string));
    let metrics = (live && is_on("MetricsLogger")).then(|| MetricsCollector::start(Path::new(config_path).with_file_name("metrics-history.sqlite3"), metrics_settings(&ini)));
    // Automations run on the main thread, as hotkeys do. The history of the battery is next to the config file.
    let automation_system = Rc::new(WindowsAutomations::new(Path::new(config_path).with_file_name("automation-history.sqlite3"), blocked_classes.clone(), notices.clone(), haribol_windows::fake_screensaver::FakeScreensaver::new(engine.clone())));
    let automation_config = current.clone();
    let automations = Rc::new(Automations::new(automation_system.clone(), Path::new(config_path).with_file_name("automations.json"), Rc::new(move |name| automation_config.borrow().get("Automations", name).map(str::to_string))));
    if is_on("Automations") {
        registry.add_module(&AutomationsModule { automations: automations.clone() })?;
    }
    let automation_period = std::sync::Arc::new(std::sync::atomic::AtomicU64::new(automations.period_ms()));
    if live && is_on("Automations") {
        let (automation_sender, period) = (sender.clone(), automation_period.clone());
        // The thread ends when the main thread no longer reads.
        std::thread::spawn(move || while automation_sender.send(InputMessage::Automations).is_ok() {
            std::thread::sleep(Duration::from_millis(period.load(std::sync::atomic::Ordering::Relaxed)));
        });
    }
    let surface_sender = sender.clone();
    if is_on("ControlSurface") {
        registry.add_module(&ControlSurfaceModule { toggle: Rc::new(move || {
            let _ = surface_sender.send(InputMessage::ToggleControlSurface);
        }) })?;
    }
    if is_on(brightness::MODULE) {
        let (pointer_control, report_sender) = (control.clone(), sender.clone());
        registry.add_module(&BrightnessModule { pointer: Rc::new(move || pointer_control.pointer()), send: Rc::new(haribol_windows::brightness::sender(move |report| {
            let _ = report_sender.send(InputMessage::Brightness(report));
        })) })?;
    }
    let (show_sender, pause_sender) = (sender.clone(), sender.clone());
    if is_on("DeviceInput") {
        registry.add_module(&DeviceInputModule { show: Rc::new(move || {
            let _ = show_sender.send(InputMessage::ShowDevices);
        }), pause: Rc::new(move || {
            let _ = pause_sender.send(InputMessage::PauseDevices);
        }) })?;
    }
    let (rachana_config, rachana_sender) = (current.clone(), sender.clone());
    let rachana_folder = move || haribol_core::rachana::profile_folder(rachana_config.borrow().get("Rachana", "ProfileFolder").unwrap_or_default(), &std::env::var("LOCALAPPDATA").unwrap_or_default());
    if is_on("Rachana") {
        registry.add_module(&RachanaModule::start(Rc::new(rachana_folder), move |problem| {
            let _ = rachana_sender.send(InputMessage::Tell("Rachana", problem));
        }))?;
    }
    // The settings are read at each opening, so a change of the config file counts.
    let (resize_dialog, resize_config) = (Rc::new(haribol_windows::resize_dialog::ResizeDialog::default()), current.clone());
    let opened_dialog = resize_dialog.clone();
    if is_on("WindowResizeDialog") {
        registry.add_module(&ResizeDialogModule { control: control.clone(), blocked_classes: blocked_classes.clone(), toggle: Rc::new(move |window| {
            let settings = ResizeSettings::read(|key| resize_config.borrow().get("WindowResizeDialog", key).map(str::to_string));
            resize_dialog.toggle(window, settings)
        }) })?;
    }
    // The modes of [HOTKEY_MODES]. The table is read after the actions are known, and again when the config file changes.
    let mode_table = Rc::new(RefCell::new(std::sync::Arc::new(ModeTable::default())));
    let (mode_sender, mode_engine, mode_tables) = (sender.clone(), engine.clone(), mode_table.clone());
    if is_on("HotkeyModes") {
        registry.add_module(&HotkeyModesModule { enter: Rc::new(move |name| {
            let mut engine = lock(&mode_engine);
            // The same action while its mode is on ends it.
            if engine.end_mode() {
                drop(engine);
                let _ = mode_sender.send(InputMessage::Mode(ModeStep::Left(Leave::Ended)));
                return Ok(());
            }
            engine.start_mode(mode_tables.borrow().clone(), name)?;
            drop(engine);
            let _ = mode_sender.send(InputMessage::ModeEntered);
            Ok(())
        }) })?;
    }
    let mut runtime = Runtime::new(registry, engine.clone());
    let read_modes = |ini: &Ini, runtime: &Runtime| {
        let (table, problems) = ModeTable::parse(ini.section(haribol_core::hotkey_modes::SECTION), &|text| runtime.registry().problems(text));
        for problem in problems {
            log::warning("HotkeyModes", &problem);
        }
        *mode_table.borrow_mut() = std::sync::Arc::new(table);
    };
    read_modes(&ini, &runtime);
    // A hotkey can be off in some windows (`HOTKEY_EXCLUSIONS`).
    runtime.exclusions = Some(haribol_core::hotkey_exclusions::ExclusionSource { windows: std::sync::Arc::new(haribol_windows::window_control::HotkeyWindowsOfWindows), reader: std::sync::Arc::new(WindowsReader) });
    let skipped = runtime.bind_config(&ini);
    tell_hotkeys(runtime.bound_count(), &skipped);
    println!("{}", if live { "LIVE: hotkeys hold their keys back and run actions. Ctrl+C stops." } else { "OBSERVE: all keys reach the programs and no action runs. Ctrl+C stops." });

    // The state file of Workspaces is not the file of the AutoHotkey version.
    let state_path = Path::new(config_path).with_file_name("workspaces-native.state");
    let mut _events = None;
    if has_workspaces {
        if let Ok(text) = std::fs::read_to_string(&state_path) {
            switcher.borrow_mut().restore(&text);
        }
        switcher.borrow_mut().arrange();
    }
    if live {
        quit_on_console_end(sender.clone());
        _events = Some(WorkspaceEvents::start(sender.clone())?);
    }
    // The dock shows the windows of the active workspace and the windows of other workspaces that wanted the focus. Like Workspaces, only in the live mode.
    let dock_settings = Cell::new(settings_of(|name| ini.get("Workspaces", name).map(|text| text.to_string())));
    // The overview, its quick panel and other programs change settings while Haribol runs, so a setting is read from the config as it is now.
    let is_setting_on = {
        let current = current.clone();
        move |plugin: &str, key: &str| current.borrow().get(plugin, key).map_or_else(|| haribol_core::options::is_on_by_default(plugin, key), haribol_core::options::is_on_text)
    };
    let flag = |name: &str| has_workspaces && is_setting_on("Workspaces", name);
    // A new value goes to the config file and to the config as it is now. False: the file did not take it, so the old value stays.
    let save_setting = |plugin: &str, key: &str, text: &str| match write_config_value(config_path, plugin, key, text) {
        Ok(()) => {
            current.borrow_mut().set(plugin, key, text);
            true
        }
        Err(problem) => {
            log::warning("core", &format!("Failed saving {plugin}.{key}: {problem}"));
            false
        }
    };
    let requests = Rc::new(RefCell::new(Requests::default()));
    let mut dock = if live && flag("DockEnabled") { Some(DockWindow::start(sender.clone())?) } else { None };
    // Requests need the dock: without it a window that takes the focus brings the user to its workspace.
    let ask_in_dock = |is_on: bool| {
        let (requests, windows) = (requests.clone(), space_windows.clone());
        let on_request: Box<dyn Fn(WindowId, u8)> = Box::new(move |id, workspace| {
            requests.borrow_mut().add(id, workspace, windows.now_ms());
        });
        switcher.borrow_mut().on_request = is_on.then_some(on_request);
    };
    ask_in_dock(dock.is_some() && flag("FocusRequests"));
    // The overview needs the page of the project and the WebView2 loader. Without them the action says why it cannot open.
    let mut overview = None;
    let mut control_surface = SurfacePage::new(sender.clone());
    let surface_files = || {
        let current = current.borrow();
        let path = |key: &str| current.get("ControlSurface", key).unwrap_or_default().to_string();
        haribol_core::control_surface::files_message(&path("SurfaceFile"), &path("ZoneFile"))
    };
    if has_workspaces {
        match page_places.clone() {
            Some(PagePlaces { loader, data_folder, project_folder }) => {
                let mut host = OverviewHost::new(OverviewWindow::start(sender.clone(), loader, data_folder, project_folder), overview_settings(&ini));
                let map_rules = rules.clone();
                host.program_rules = Some(Box::new(move |root| {
                    let mut rules = map_rules.borrow_mut();
                    (rules.is_everywhere(root, &WindowsReader), rules.workspace_of(root, &WindowsReader, false))
                }));
                host.is_on = Some(Box::new(is_setting_on.clone()));
                if live {
                    host.search = Some(SearchHost::start(Path::new(config_path).with_file_name("programs.json"), sender.clone()));
                }
                overview = Some(host);
            }
            None => log::warning("Workspaces", &format!("the overview is off: no WebView2 loader in {}", project_folder.display())),
        }
    }
    let mut dock_order = Order::default();
    let has_overview = overview.is_some();
    // A second icon in the tray shows the active workspace.
    let mut tray = if live && flag("TrayIcon") { Some(TrayIcon::start(sender.clone())?) } else { None };
    let tray_scene = |switcher: &Switcher| {
        let looks: Vec<haribol_core::workspaces::Look> = (1..=8).map(|workspace| switcher.look_of(workspace)).collect();
        let active = switcher.active();
        TrayScene { active, color: looks[usize::from(active.clamp(1, 8)) - 1].color.clone(), names: looks.into_iter().map(|look| look.name).collect() }
    };
    if let Some(tray) = tray.as_mut() {
        tray.set_scene(tray_scene(&switcher.borrow()));
    }
    let colors_file = Path::new(config_path).with_file_name("window-colors.ini");
    let mut refresh_dock = |dock: &DockWindow, enabled: bool, held: bool| {
        let dock_settings = dock_settings.get();
        let mut switcher = switcher.borrow_mut();
        let (list, active) = (switcher.read(), switcher.active());
        let mut requests = requests.borrow_mut();
        requests.drop_handled(active, |window| space_windows.exists(window).then(|| switcher.workspace_of(window).unwrap_or(0)));
        let entries = dock_order.entries(&list, active, space_windows.foreground(), requests.list(), dock_settings.overview_button && has_overview);
        let label_of = |entry: &haribol_core::dock::Entry| {
            let title = entry.window.map(|window| space_windows.title_of(window)).unwrap_or_default();
            if !entry.request {
                return title;
            }
            let name = switcher.look_of(entry.workspace).name;
            format!("{}: {}", if name.is_empty() { format!("Workspace {}", entry.workspace) } else { name }, if title.is_empty() { "Window" } else { &title })
        };
        let labels = entries.iter().map(label_of).collect();
        let program_rules = {
            let mut rules = rules.borrow_mut();
            entries.iter().map(|entry| entry.window.filter(|_| !entry.request).map(|window| (rules.is_everywhere(window, &WindowsReader), rules.workspace_of(window, &WindowsReader, false)))).collect()
        };
        let monitors = space_windows.monitors();
        let monitor = haribol_core::dock::monitor_for(&monitors, current.borrow().get("Workspaces", "DockMonitor").unwrap_or_default()).cloned();
        let newest = requests.list().first().map(|request| request.window);
        let desk_color = haribol_core::window_color::parse_color(&switcher.look_of(active).color);
        let names = (1..=8).map(|workspace| switcher.look_of(workspace).name).collect();
        let workspace_colors = (1..=8).map(|workspace| haribol_core::window_color::parse_color(&switcher.look_of(workspace).color)).collect();
        dock.set_scene(DockScene { program_rules, active, workspace_colors, names, desk_color, colors_file: colors_file.clone(), enabled, held, settings: dock_settings, entries, labels, newest, open_until: requests.open_until, bounce_at: requests.bounce_at, now: space_windows.now_ms(), stamp: Instant::now(), monitor });
    };
    if let Some(dock) = &dock {
        refresh_dock(dock, true, false);
    }
    let save = |switcher: &RefCell<Switcher>| {
        state_is_new.set(false);
        if let Err(error) = std::fs::write(&state_path, switcher.borrow_mut().serialize()) {
            log::warning("Workspaces", &format!("cannot write {}: {error}", state_path.display()));
        }
    };
    let mut saved_at = Instant::now();
    let quick_sender = sender.clone();
    // The switch keys of Workspaces (`SwitchModifier`, Alt and Shift by default) with W, D, S and A. They are hotkeys without a line in the config file.
    let mut chord = Chord { ids: HashMap::new(), modifier: String::new(), bits: 0, stamp: 0, keys: Vec::new(), engine: engine.clone(), sender: sender.clone() };
    if is_on("Workspaces") {
        chord.bind(&switch_modifier_of(&ini));
    }
    if live {
        haribol_windows::workspace_windows::mark_running();
    }
    haribol_windows::config_watch::start(std::path::PathBuf::from(config_path), sender.clone());
    // The icon of Haribol itself. Its wheel hotkeys work only while the pointer is over it.
    // Without `--live` the icon has only its menu, so that the user sees what runs and can end it.
    let icon_actions_of = |ini: &Ini| if live { haribol_core::tray_clicks::read(ini) } else { Default::default() };
    let icon_actions = icon_actions_of(&ini);
    let app_icon = Some(AppIcon::start(sender.clone(), project_folder.join("assets"), ICON_LINES, icon_actions.clone(), live)?);
    let mut icon_wheel: HashMap<haribol_core::input::BindingId, String> = HashMap::new();
    let icon_engine = engine.clone();
    let bind_icon_wheel = |wheel: &mut HashMap<haribol_core::input::BindingId, String>, actions: &haribol_core::tray_clicks::IconActions| {
        for (id, _) in wheel.drain() {
            lock(&icon_engine).unsubscribe(id);
        }
        if let Some(icon) = &app_icon {
            for (hotkey_text, action) in haribol_core::tray_clicks::wheel_hotkeys(actions) {
                if let Ok(hotkey) = Hotkey::parse(&hotkey_text) {
                    wheel.insert(lock(&icon_engine).subscribe(hotkey, Some(icon.is_pointer_over()), false), action);
                }
            }
        }
    };
    bind_icon_wheel(&mut icon_wheel, &icon_actions);
    if live {
        if haribol_windows::input::is_ctrl_down() {
            lock(&engine).set_suspended(true);
            notices.tip("Safe launch mode: Ctrl was held, hotkeys are suspended. The menu of the icon in the tray turns them on.", 6000);
        } else {
            notices.tip("Tip: Hold Ctrl while launching to start with hotkeys suspended", 4000);
        }
        let welcome = ini.get("GENERAL", "WelcomeMessage").unwrap_or(APP_NAME);
        if !welcome.is_empty() {
            notices.info(welcome);
        }
    }
    // The config as it was at the start tells which plugins run.
    let started = ini.clone();
    let mut settings_host = page_places.clone().filter(|_| live).map(|places| SettingsHost::new(config_path, places, sender.clone(), engine.clone(), Box::new(move |name| is_plugin_on(&started, name))));
    if let Some(host) = settings_host.as_mut().filter(|_| is_on("Automations")) {
        host.automations = Some(automations.clone());
    }
    if let Some(host) = settings_host.as_mut() {
        host.speaker = speaker.clone();
    }
    let started = ini.clone();
    // Device Input reads no device before the user opens its window.
    let mut devices = DevicePage::new(config_path, page_places.clone(), sender.clone(), Box::new(move |name| is_plugin_on(&started, name)));
    if let Some(host) = settings_host.as_mut() {
        host.search = overview.as_ref().and_then(|overview| overview.search.as_ref()).map(|search| search.reader.clone());
    }
    // What the user gets after an action. Only the live mode runs actions.
    let has_feedback = live && sounds.is_some();
    let watch_layouts = |settings: &FeedbackSettings| {
        let layout_sender = quick_sender.clone();
        (has_feedback && settings.wants_layouts()).then(|| LayoutWatch::start(move |layout| {
            let _ = layout_sender.send(InputMessage::Layout(layout));
        }))
    };
    let mut feedback_rules = feedback_settings(&ini);
    let mut layout_watch = watch_layouts(&feedback_rules);
    let mut action_feedback = Feedback::default();
    let give = |given: &Given, volume: u32| {
        if let (Some(sounds), Some(sound)) = (&sounds, &given.sound) {
            sounds.play(sound, volume);
        }
        match &given.show {
            Some((Place::Tip, text)) => notices.tip(text, reading_ms(text)),
            Some((Place::Card, text)) => notices.note(APP_NAME, text, reading_ms(text), Box::new(|| {})),
            None => {}
        }
        if let (Some(speaker), Some(phrase)) = (&speaker, &given.speak) {
            say_feedback(phrase, speech_settings(&current.borrow()), speaker.as_ref());
        }
    };
    let mut was_quiet = false;
    let mut was_suspended = false;
    let mut mode_menu = ModeMenu::new(page_places.clone().filter(|_| live), sender.clone());
    if is_on("HotkeyModes") && !mode_table.borrow().levels().is_empty() {
        mode_menu.prewarm();
    }
    // The key hints show only while the hotkeys work.
    let mut key_hints = HintWindow::new(page_places.clone().filter(|_| live && is_on(key_hints::SECTION)), sender.clone(), hint_settings(&ini));
    let mut corners = (live && is_on(hot_corners::SECTION)).then(|| HotCorners::new(corner_settings(&ini), sender.clone()));
    // Without the islands the rest of Haribol still works.
    let island_windows = (live && is_on(islands::SECTION)).then(|| Islands::start(island_settings(&ini), sender.clone())).and_then(|started| started.map_err(|problem| log::warning(islands::SECTION, &problem)).ok());
    // The names of the actions in the menu come from the descriptions of the settings window, read once at the first menu.
    let mut action_labels: Option<haribol_core::descriptions::Descriptions> = None;
    let mode_engine = engine.clone();
    let _hooks = InputHooks::start(engine, sender, !live)?;
    let has_active_border = |id: &WindowId| may_change(control.as_ref(), &blocked_classes.borrow(), *id) && can_show_active_border(*id);
    // The window that is active at the start sends no event.
    borders.follow(control.active().filter(has_active_border));
    let mut waiting = None;
    let mut is_reload = false;
    let mut wheel_at = Instant::now();
    while let Some(message) = next_message(&receiver, &mut waiting) {
        // With DockInOverview the dock stays above the overview, and a click on a window there closes the overview and opens the window. The map leaves room for the dock, and the room must be known before the map opens.
        let dock_in_overview = dock.is_some() && flag("DockInOverview");
        if let Some(overview) = overview.as_mut() {
            overview.dock_room = dock.as_ref().filter(|_| dock_in_overview).and_then(DockWindow::room);
        }
        // The hotkeys go off and on by their own hotkey, by an action or by the menu of the icon.
        let is_suspended = lock(&chord.engine).is_suspended();
        if is_suspended != was_suspended {
            was_suspended = is_suspended;
            if is_suspended {
                control_surface.close();
                mode_menu.hide();
                key_hints.block();
            }
            key_history.borrow_mut().pause(is_suspended);
            devices.set_suspended(is_suspended);
            if let Some(icon) = &app_icon {
                icon.set_suspended(is_suspended);
            }
            borders.pause(is_suspended);
            borders.follow(control.active().filter(has_active_border));
            notices.info(&format!("{APP_NAME} {}", if is_suspended { "DISABLED" } else { "ENABLED" }));
        }
        let mut is_settings_new = false;
        let mut icon_action = None;
        // The problem of an action from a place that always tells it. It shows when no feedback rule shows it.
        let mut problem_tip = None;
        let mut is_corner = false;
        let mut wants_hints = false;
        // After these messages the windows, the focus or the requests can be different.
        let changes_dock = matches!(message, InputMessage::GoDirection(_) | InputMessage::Fired(_) | InputMessage::Foreground(_) | InputMessage::TitleChanged(_) | InputMessage::Tick | InputMessage::CornerWait(_) | InputMessage::ConfigChanged | InputMessage::DropCloseRule(_) | InputMessage::Dock(_) | InputMessage::Tray(_) | InputMessage::AppIcon(_) | InputMessage::Overview(_) | InputMessage::ToggleOverview | InputMessage::MakeRule(_)) && !matches!(message, InputMessage::Overview(OverviewEvent::Hand { is_down: true, is_escape: false, .. }));
        let source = if matches!(message, InputMessage::Fired(_)) { "hotkeys" } else { "core" };
        let result = match message {
            InputMessage::Fired(id) if chord.ids.contains_key(&id) => {
                if !live {
                    println!("matched {} with a direction key = workspace direction {}", chord.modifier, chord.ids[&id]);
                    continue;
                }
                // Nothing changed yet. A held key repeats faster than the dock can read all windows, so the dock gets no new scene here.
                chord.press(chord.ids[&id]);
                continue;
            }
            InputMessage::Fired(id) if automation_system.screensaver.on_fired(id) => Ok(()),
            InputMessage::Automations => {
                automations.poll(runtime.registry());
                automation_period.store(automations.period_ms(), std::sync::atomic::Ordering::Relaxed);
                if let Some(icon) = &app_icon {
                    icon.set_automations(automations.menu());
                }
                Ok(())
            }
            InputMessage::Fired(id) if icon_wheel.contains_key(&id) => {
                // Windows can send many wheel steps at once.
                if wheel_at.elapsed() >= WHEEL_PAUSE {
                    wheel_at = Instant::now();
                    icon_action = Some(icon_wheel[&id].clone());
                }
                Ok(())
            }
            InputMessage::GoDirection(stamp) => {
                if stamp != chord.stamp {
                    continue;
                }
                let workspace = haribol_windows::overview_window::workspace_in(std::mem::take(&mut chord.bits));
                let mut switcher = switcher.borrow_mut();
                match (workspace, overview.as_mut().filter(|overview| overview.is_open)) {
                    // The map closes on the workspace that the user chose.
                    (Some(workspace), Some(overview)) => overview.close(&mut switcher, workspace, None),
                    (Some(workspace), None) if workspace != switcher.active() => {
                        space_windows.note_hotkey();
                        switcher.switch(workspace, None);
                    }
                    _ => {}
                }
                Ok(())
            }
            InputMessage::Fired(id) => {
                let Some(bound) = runtime.bound(id) else {
                    continue;
                };
                if !live {
                    println!("matched {} = {}", bound.hotkey_text, bound.action_text);
                    continue;
                }
                log::debug("hotkeys", &format!("Action started: hotkey={} action={}", bound.hotkey_text, bound.action_text));
                space_windows.note_hotkey();
                let active_before = switcher.borrow().active();
                let result = runtime.fire(id).unwrap_or(Ok(false)).map(|_| ()).map_err(|problem| format!("{} = {}: {problem}", bound.hotkey_text, bound.action_text));
                // A hotkey that goes to another workspace while the map is open closes the map there.
                let active = switcher.borrow().active();
                if let Some(overview) = overview.as_mut().filter(|overview| overview.is_open && active != active_before) {
                    overview.close(&mut switcher.borrow_mut(), active, None);
                }
                result
            }
            InputMessage::Mode(ModeStep::Run { action, .. }) => {
                mode_menu.hide();
                if live {
                    log::debug("hotkeys", &format!("Action started: hotkey mode, action={action}"));
                    space_windows.note_hotkey();
                    runtime.run(&action).map(|_| ()).map_err(|problem| format!("hotkey mode, {action}: {problem}"))
                } else {
                    println!("hotkey mode = {action}");
                    Ok(())
                }
            }
            InputMessage::Mode(ModeStep::Left(_)) => {
                mode_menu.hide();
                Ok(())
            }
            InputMessage::ModeEntered | InputMessage::Mode(ModeStep::Level | ModeStep::Layer) => {
                let is_new = matches!(message, InputMessage::ModeEntered);
                if action_labels.is_none() {
                    action_labels = haribol_core::descriptions::Descriptions::read(&haribol_windows::layout::choices()).ok();
                }
                let modules = runtime.registry().names();
                let labels = |name: &str| action_name(action_labels.as_ref(), &modules, name);
                key_hints.block();
                let engine = lock(&mode_engine);
                match (engine.mode(), engine.mode_layer()) {
                    (Some(run), Some((layer, held))) => {
                        let (state, level) = (run.menu_json(layer, &held, &labels), run.level().clone());
                        drop(engine);
                        let theme = current.borrow().get("GENERAL", "DarkTheme").and_then(|text| text.trim().parse::<i64>().ok()).unwrap_or(1);
                        mode_menu.show_state(state, level.show, level.timeout_ms, is_new, theme);
                    }
                    _ => {
                        drop(engine);
                        mode_menu.hide();
                    }
                }
                Ok(())
            }
            InputMessage::ModeWait(wait, stamp) => {
                if mode_menu.on_wait(wait, stamp) {
                    lock(&mode_engine).end_mode();
                    mode_menu.hide();
                }
                Ok(())
            }
            InputMessage::Page(MODE_PAGE, event) => {
                mode_menu.on_page(event);
                Ok(())
            }
            InputMessage::HintModifiers(held) => {
                wants_hints = key_hints.on_modifiers(held);
                Ok(())
            }
            InputMessage::HintWait => {
                wants_hints = key_hints.on_wait();
                Ok(())
            }
            InputMessage::Voices => settings_host.as_mut().map_or(Ok(()), |host| host.on_voices(runtime.registry())),
            InputMessage::Layout(layout) => {
                if !is_suspended {
                    give(&feedback_rules.for_layout(&layout), feedback_rules.volume);
                }
                Ok(())
            }
            InputMessage::TestFeedback(text) => Json::parse(&text).and_then(|rule| feedback::Rule::read(&rule)).map(|rule| {
                if action_labels.is_none() {
                    action_labels = haribol_core::descriptions::Descriptions::read(&haribol_windows::layout::choices()).ok();
                }
                let mut given = feedback::test_rule(&rule, |name| action_name(action_labels.as_ref(), &[], name).0);
                if is_suspended {
                    (given.sound, given.speak) = (None, None);
                }
                give(&given, feedback_rules.volume);
            }),
            InputMessage::HintKey => {
                key_hints.block();
                Ok(())
            }
            InputMessage::Page(HINT_PAGE, event) => {
                key_hints.on_page(event);
                Ok(())
            }
            InputMessage::HistoryPress(press) => {
                let action = press.action.clone().or_else(|| press.binding.and_then(|id| runtime.bound(id)).map(|bound| bound.action_text.to_string()));
                let label = match action {
                    Some(action) => {
                        if action_labels.is_none() {
                            action_labels = haribol_core::descriptions::Descriptions::read(&haribol_windows::layout::choices()).ok();
                        }
                        Some(key_history::label_of(&action, |name| action_name(action_labels.as_ref(), &[], name).0))
                    }
                    // The direction keys of Workspaces have no line in the config.
                    None => press.binding.filter(|id| chord.ids.contains_key(id)).and_then(|_| chord.hints().into_iter().find(|hint| hint.hotkey.key == press.pressed.key)).and_then(|hint| match hint.hint {
                        Hint::Words(label, _) => Some(label),
                        _ => None,
                    }),
                };
                key_history.borrow_mut().on_press(&press, label);
                Ok(())
            }
            InputMessage::HistoryFocus(number, secret) => {
                key_history.borrow_mut().on_focus(number, secret);
                Ok(())
            }
            InputMessage::HistoryWait => {
                key_history.borrow_mut().on_wait();
                Ok(())
            }
            InputMessage::Page(HISTORY_PAGE, event) => {
                key_history.borrow_mut().on_page(event);
                Ok(())
            }
            InputMessage::Corner(corner) => {
                if let Some(corners) = &mut corners {
                    corners.on_corner(corner);
                }
                Ok(())
            }
            InputMessage::CornerClick => {
                if let Some(corners) = &mut corners {
                    corners.block();
                }
                Ok(())
            }
            InputMessage::CornerWait(stamp) => {
                // A drag, a hotkey mode, a recorded hotkey and suspended hotkeys come first.
                let is_busy = lock(&chord.engine).needs_all_keys();
                let is_map_open = overview.as_ref().is_some_and(|overview| overview.is_open);
                icon_action = corners.as_mut().and_then(|corners| corners.on_wait(stamp, control.pointer(), is_map_open)).filter(|_| !is_busy);
                is_corner = true;
                Ok(())
            }
            InputMessage::Mask => send_mask(),
            InputMessage::Replay(key) => tap_key(key),
            InputMessage::Pointer(x, y) if gestures.is_active() => {
                gestures.on_pointer((x, y));
                Ok(())
            }
            InputMessage::Pointer(x, y) => drags.on_pointer((x, y)),
            InputMessage::Typing(has_caps_lock) => {
                if let Some(auto_layout) = auto_layout.as_mut().filter(|_| !is_suspended) {
                    auto_layout.on_typing(space_windows.now_ms(), has_caps_lock);
                }
                Ok(())
            }
            InputMessage::CaptureEnded(cancelled) if gestures.is_active() => gestures.finish(cancelled).and_then(|action| match action {
                Some((action, trigger)) => runtime.registry.run(&action, &trigger).map(|_| ()),
                None => Ok(()),
            }),
            InputMessage::CaptureEnded(cancelled) => drags.finish(cancelled),
            InputMessage::Foreground(id) => {
                // Another window ends a hotkey mode. The menu itself never takes the focus.
                if mode_menu.is_on() && mode_menu.hwnd() != Some(id as isize) {
                    lock(&chord.engine).end_mode();
                    mode_menu.hide();
                }
                lock(&chord.engine).leave_programs();
                // Some hotkeys are off in the new window, or it is a program without hints.
                wants_hints = key_hints.is_shown();
                key_history.borrow_mut().on_foreground();
                borders.follow(Some(id).filter(has_active_border));
                if has_workspaces {
                    switcher.borrow_mut().on_foreground(id);
                }
                // The windows of Haribol keep their layout. When the focus is already in another window, that window has its own message.
                match auto_layout.as_mut().filter(|_| !is_suspended && space_windows.foreground() == Some(id) && space_windows.process_of(id) != std::process::id()) {
                    Some(auto_layout) => auto_layout.on_window(id, &WindowsReader).map(|()| {
                        let check_sender = quick_sender.clone();
                        std::thread::spawn(move || {
                            let mut waited = 0;
                            for wait in CHECK_WAITS_MS {
                                std::thread::sleep(Duration::from_millis(wait - waited));
                                waited = wait;
                                let _ = check_sender.send(InputMessage::LayoutCheck(id));
                            }
                        });
                    }),
                    None => Ok(()),
                }
            }
            InputMessage::LayoutCheck(id) => match auto_layout.as_mut().filter(|_| !is_suspended && space_windows.foreground() == Some(id) && space_windows.process_of(id) != std::process::id()) {
                Some(auto_layout) => auto_layout.on_check(id, &WindowsReader),
                None => Ok(()),
            },
            InputMessage::TitleChanged(id) => {
                switcher.borrow_mut().on_title_changed(id);
                rules.borrow_mut().note_title(id, &WindowsReader);
                let rule = if has_workspaces { rules.borrow_mut().close_rule_after_title(id, &WindowsReader) } else { None };
                if let Some(rule) = rule {
                    close_by_rule(id, &rule, notices.as_ref(), &quick_sender);
                }
                Ok(())
            }
            // A window rule of the list AutoClose: one normal close request when the window appears.
            InputMessage::Shown(id) => {
                rules.borrow_mut().note_shown(id, &WindowsReader, &local_time_text());
                let rule = if has_workspaces { rules.borrow_mut().close_rule_of(id, &WindowsReader, true) } else { None };
                if let Some(rule) = rule {
                    close_by_rule(id, &rule, notices.as_ref(), &quick_sender);
                }
                Ok(())
            }
            // The window lists, the hotkeys and their exclusions work at once. The own changes of Haribol come here too and change nothing.
            InputMessage::ConfigChanged => match read_config(config_path) {
                Ok(fresh) if !fresh.sections.is_empty() => {
                    log::configure(&fresh, log_folder.as_deref());
                    let is_same = |section: &str| current.borrow().section(section) == fresh.section(section);
                    let is_app_same = ["SuspendAppHotkey", "ReloadAppHotkey"].iter().all(|key| current.borrow().get("GENERAL", key) == fresh.get("GENERAL", key));
                    let (lists_same, hotkeys_same) = (is_same("BLOCKLISTS") && is_same("BLACKLISTS"), is_same("HOTKEYS") && is_same("HOTKEY_EXCLUSIONS") && is_app_same);
                    if !lists_same || !hotkeys_same {
                        // A condition of a hotkey keeps the windows of its lists, so new lists need new conditions.
                        let skipped = runtime.rebind_config(&fresh);
                        tell_hotkeys(runtime.bound_count(), &skipped);
                    }
                    if !is_same(haribol_core::hotkey_modes::SECTION) {
                        read_modes(&fresh, &runtime);
                    }
                    if has_key_rules && !(is_same("SwapButtonsHandler") && is_app_same) {
                        for problem in haribol_core::swap_rules::load(&chord.engine, &fresh) {
                            log::warning("SwapButtonsHandler", &problem);
                        }
                    }
                    if let Some(auto_layout) = auto_layout.as_mut().filter(|_| !is_same("TextLocaleManager")) {
                        auto_layout.settings = read_auto_layout(&fresh);
                    }
                    let icon_actions = icon_actions_of(&fresh);
                    if let Some(icon) = app_icon.as_ref().filter(|_| icon_actions != icon_actions_of(&current.borrow())) {
                        icon.set_actions(icon_actions.clone());
                        bind_icon_wheel(&mut icon_wheel, &icon_actions);
                    }
                    is_settings_new = !(is_same("Workspaces") && is_same("WinDrag") && is_same("WindowManager"));
                    let are_classes_new = *blocked_classes.borrow() != blocked_classes_of(&fresh);
                    if are_classes_new {
                        blocked_classes.replace(blocked_classes_of(&fresh));
                    }
                    haribol_windows::motion::configure(fresh.get("GENERAL", "Motion").unwrap_or_default());
                    notice_windows.set_look(card_look(&fresh));
                    if !is_same("WindowManager") {
                        manager.set(manager_options(&fresh));
                        if let Some(shown) = own_borders.take_if(|_| border_look(&fresh) != border_look(&current.borrow())) {
                            // The old thread takes its borders away before the new one draws them again.
                            drop(shown);
                            own_borders = Some(haribol_windows::border_window::OwnBorderWindows::start(border_look(&fresh)));
                        }
                        if has_borders {
                            borders.set_active_color(active_border_color(&fresh));
                        }
                    }
                    if !is_same("WinDrag") {
                        let settings = overview_settings(&fresh);
                        drag_desk.1.set(settings.quick_code());
                        drag_desk.2.set(settings.sticky_code());
                        drags.options.set(drag_options(&fresh));
                        let is_overlay_same = ["OverlayColor", "OverlayOpacity"].iter().all(|key| current.borrow().get("WinDrag", key) == fresh.get("WinDrag", key));
                        if has_drags && !is_overlay_same {
                            drags.feedback.replace(Some(drag_feedback(&fresh)));
                        }
                    }
                    if let Some(stash) = stash.as_ref().filter(|_| are_classes_new || !(is_same("WindowStash") && lists_same)) {
                        stash.set(stash_options(&fresh, config_path));
                    }
                    selection.set_list(no_copy_of(&fresh));
                    let is_rules_new = rules.borrow_mut().read_again(|name| fresh.get("BLOCKLISTS", name).map(str::to_string));
                    if let Some(clipboard) = clipboard.as_ref().filter(|_| !is_same("Clipboard")) {
                        let _ = clipboard.sender().send(ClipboardEvent::Settings(Box::new(clipboard_settings(&fresh))));
                    }
                    if let Some(metrics) = metrics.as_ref().filter(|_| !is_same("MetricsLogger")) {
                        metrics.set(metrics_settings(&fresh));
                    }
                    key_hints.set(hint_settings(&fresh));
                    key_history.borrow_mut().set(history_settings(&fresh), theme_of(&fresh));
                    if let Some(corners) = &mut corners {
                        corners.set(corner_settings(&fresh));
                    }
                    if let Some(island_windows) = island_windows.as_ref().filter(|_| !is_same(islands::SECTION)) {
                        island_windows.set(island_settings(&fresh));
                    }
                    if let Some(speaker) = speaker.as_ref().filter(|_| !speech_settings(&fresh).is_on) {
                        speaker.stop();
                    }
                    let is_surface_new = !is_same("ControlSurface");
                    let is_feedback_new = !is_same(feedback::SECTION);
                    current.replace(fresh);
                    if is_feedback_new {
                        feedback_rules = feedback_settings(&current.borrow());
                        if feedback_rules.wants_layouts() != layout_watch.is_some() {
                            layout_watch = watch_layouts(&feedback_rules);
                        }
                    }
                    if is_surface_new {
                        control_surface.post(&surface_files());
                    }
                    if is_rules_new {
                        for problem in &rules.borrow().problems {
                            log::warning("Workspaces", problem);
                        }
                        if has_workspaces {
                            switcher.borrow_mut().arrange();
                        }
                    }
                    if let Some(Err(problem)) = settings_host.as_mut().map(|host| host.on_config(runtime.registry())) {
                        log::warning("core", &problem);
                    }
                    match overview.as_mut().filter(|overview| overview.is_open && is_rules_new) {
                        Some(overview) => overview.on_event(OverviewEvent::RefreshNow, &mut switcher.borrow_mut(), &space_windows, control.as_ref()),
                        None => Ok(()),
                    }
                }
                Ok(_) => Err(format!("{config_path} is empty now, so the old settings stay")),
                Err(error) => Err(format!("cannot read {config_path} again, so the old settings stay: {error}")),
            },
            InputMessage::Brightness(brightness::Report::Changed(text, percent)) => {
                notices.note_with_bar(brightness::MODULE, &text, BRIGHTNESS_MS, Bar { percent, urgency: Urgency::Normal });
                Ok(())
            }
            InputMessage::Brightness(brightness::Report::Problem(text)) => {
                notices.note(brightness::MODULE, &text, TELL_MS, Box::new(|| {}));
                Ok(())
            }
            InputMessage::Tell(title, text) => {
                notices.note(title, &text, TELL_MS, Box::new(|| {}));
                Ok(())
            }
            InputMessage::DropCloseRule(entry) => {
                let change = rules.borrow_mut().drop_rule(CLOSE_LIST, &entry);
                if let Some(change) = change {
                    log::info("Workspaces", &format!("The user turned off the window rule {entry} of {CLOSE_LIST}"));
                    match save_lists(&change.saved) {
                        Some(problem) => notices.tip(&format!("The rule is off until Haribol stops, but {problem}"), CLOSE_NOTE_MS),
                        None => notices.tip(&format!("Rule off: {entry}"), RULE_TIP_MS),
                    }
                }
                Ok(())
            }
            InputMessage::Tick => {
                if let Some(corners) = &mut corners {
                    corners.look_at_monitors();
                }
                borders.forget_closed(|id| space_windows.exists(id));
                if has_workspaces {
                    switcher.borrow_mut().tick();
                }
                // The state file is written at most once a minute and at the end.
                haribol_windows::guard::check();
        if state_is_new.get() && saved_at.elapsed() >= Duration::from_secs(60) {
                    save(&switcher);
                    saved_at = Instant::now();
                }
                Ok(())
            }
            InputMessage::Dock(DockEvent::Shown) => Ok(()),
            // The user dragged the dock. An empty `DockMonitor` is the primary monitor, whichever it is.
            InputMessage::Dock(DockEvent::Placed(spot, corner)) => {
                let monitors = space_windows.monitors();
                let name = haribol_core::dock::monitor_at(&monitors, corner).map(|place| &monitors[place]).filter(|monitor| !monitor.primary).map(|monitor| monitor.name.clone()).unwrap_or_default();
                for (key, text, default) in [("DockMonitor", name, ""), ("DockEdge", spot.edge.name().to_string(), "left"), ("DockPlace", spot.percent(), "50")] {
                    let is_same = current.borrow().get("Workspaces", key).unwrap_or(default).trim().eq_ignore_ascii_case(&text);
                    is_settings_new |= !is_same && save_setting("Workspaces", key, &text);
                }
                Ok(())
            }
            InputMessage::Island(event) => {
                let default_edge = |kind: islands::Kind| kind.default_edge().name();
                let changes = match event {
                    // An empty monitor is the primary one, as for the dock.
                    IslandEvent::Placed(kind, spot, corner) => {
                        let monitors = space_windows.monitors();
                        let name = haribol_core::dock::monitor_at(&monitors, corner).map(|place| &monitors[place]).filter(|monitor| !monitor.primary).map(|monitor| monitor.name.clone()).unwrap_or_default();
                        let [_, edge, place, monitor] = kind.keys();
                        vec![(monitor, name, ""), (edge, spot.edge.name().to_string(), default_edge(kind)), (place, spot.percent(), "100")]
                    }
                    IslandEvent::Icons(hidden, order) => vec![("HiddenIcons", hidden, ""), ("IconOrder", order, "")],
                    IslandEvent::Joined(is_on) => vec![("JoinClock", if is_on { "1" } else { "0" }.to_string(), "0")],
                    IslandEvent::Shape(shape, lines) => vec![("TrayShape", shape.name().to_string(), "rows"), ("TrayLines", lines.to_string(), "1")],
                    IslandEvent::Off(kind) => vec![(kind.keys()[0], "0".to_string(), "1")],
                    IslandEvent::Settings => {
                        let _ = quick_sender.send(InputMessage::ShowSettings(format!("plugin-{}", islands::SECTION)));
                        Vec::new()
                    }
                };
                for (key, text, default) in changes {
                    let is_same = current.borrow().get(islands::SECTION, key).unwrap_or(default).trim().eq_ignore_ascii_case(&text);
                    is_settings_new |= !is_same && save_setting(islands::SECTION, key, &text);
                }
                if let Some(island_windows) = &island_windows {
                    island_windows.set(island_settings(&current.borrow()));
                }
                Ok(())
            }
            InputMessage::Dock(DockEvent::Menu(id, choice)) => match choice {
                // The same as a click on the request, so an open overview closes.
                MenuChoice::Open => {
                    let _ = quick_sender.send(InputMessage::Dock(DockEvent::Request(id)));
                    Ok(())
                }
                MenuChoice::Dismiss => {
                    requests.borrow_mut().forget(id);
                    Ok(())
                }
                MenuChoice::Minimize => control.minimize(id),
                MenuChoice::Restore => {
                    space_windows.note_hotkey();
                    space_windows.focus(Some(id));
                    Ok(())
                }
                MenuChoice::SetOnTop(on_top) => control.set_topmost(id, on_top),
                MenuChoice::SetEverywhere(everywhere) => {
                    switcher.borrow_mut().set_everywhere(id, everywhere);
                    Ok(())
                }
                MenuChoice::ProgramEverywhere => {
                    toggle_program(id);
                    Ok(())
                }
                MenuChoice::ProgramWorkspace => {
                    toggle_program_workspace(id);
                    Ok(())
                }
                MenuChoice::ColorAuto => haribol_windows::window_colors::set(&colors_file, id, None),
                MenuChoice::ColorOwn => {
                    // The dock gets its new scene when the dialog has an answer.
                    let color_sender = quick_sender.clone();
                    haribol_windows::window_colors::choose(&colors_file, id, move || {
                        let _ = color_sender.send(InputMessage::Dock(DockEvent::Shown));
                    });
                    Ok(())
                }
                MenuChoice::ColorPick => {
                    let color_sender = quick_sender.clone();
                    haribol_windows::color_pick_window::pick(&colors_file, id, move || {
                        let _ = color_sender.send(InputMessage::Dock(DockEvent::Shown));
                    });
                    Ok(())
                }
                MenuChoice::MakeRule => {
                    let _ = quick_sender.send(InputMessage::MakeRule(Some(id)));
                    Ok(())
                }
                MenuChoice::MoveTo(workspace) => {
                    switcher.borrow_mut().move_window(id, workspace, None);
                    Ok(())
                }
                MenuChoice::Close => control.close(id),
            },
            InputMessage::Dock(DockEvent::Overview) => match overview.as_mut() {
                Some(overview) => overview.toggle(&mut switcher.borrow_mut(), &space_windows),
                None => Ok(()),
            },
            // Above the open overview a click on a window closes the overview and opens the window on its workspace.
            InputMessage::Dock(DockEvent::Window(id) | DockEvent::Focus(id) | DockEvent::Request(id)) if overview.as_ref().is_some_and(|overview| overview.is_open) => {
                let wanted = requests.borrow().list().iter().find(|request| request.window == id).map(|request| request.workspace);
                requests.borrow_mut().forget(id);
                let mut switcher = switcher.borrow_mut();
                let workspace = switcher.workspace_of(id).filter(|workspace| *workspace > 0).or(wanted).unwrap_or(switcher.active());
                if let Some(overview) = overview.as_mut() {
                    space_windows.note_hotkey();
                    overview.close(&mut switcher, workspace, Some(id));
                }
                Ok(())
            }
            // Like a button of the taskbar: the active window minimizes, another one comes.
            InputMessage::Dock(DockEvent::Window(id)) => {
                if space_windows.foreground() == Some(id) && !read_window(id).minimized {
                    control.minimize(id)
                } else {
                    space_windows.note_hotkey();
                    space_windows.focus(Some(id));
                    Ok(())
                }
            }
            InputMessage::Dock(DockEvent::Focus(id)) => {
                space_windows.note_hotkey();
                space_windows.focus(Some(id));
                Ok(())
            }
            // The user goes to the workspace of the window. The window can be on another workspace now.
            InputMessage::Dock(DockEvent::Request(id)) => {
                let wanted = requests.borrow().list().iter().find(|request| request.window == id).map(|request| request.workspace);
                requests.borrow_mut().forget(id);
                let mut switcher = switcher.borrow_mut();
                if let Some(workspace) = switcher.workspace_of(id).filter(|workspace| *workspace > 0).or(wanted) {
                    switcher.switch(workspace, Some(id));
                }
                Ok(())
            }
            InputMessage::Dock(DockEvent::Flash(id)) => {
                let switcher = switcher.borrow();
                if let Some(workspace) = switcher.workspace_of(id).filter(|workspace| flag("FocusRequests") && *workspace > 0 && *workspace != switcher.active()) {
                    requests.borrow_mut().add(id, workspace, space_windows.now_ms());
                }
                Ok(())
            }
            InputMessage::ToggleControlSurface => {
                if control_surface.is_open() {
                    control_surface.close();
                } else if live {
                    match page_places.clone() {
                        Some(places) => control_surface.open(places, &surface_files()),
                        None => notices.tip("The control surface needs the WebView2 loader of the project folder", RULE_TIP_MS),
                    }
                }
                Ok(())
            }
            InputMessage::Sound(report) => {
                control_surface.on_sound(report);
                Ok(())
            }
            InputMessage::Recorded(recorded) => {
                if let Some(host) = &settings_host {
                    host.on_recorded(recorded);
                }
                Ok(())
            }
            InputMessage::ShowSettings(page) => {
                let answer = settings_host.as_mut().map_or_else(|| Err("The settings window needs the WebView2 loader of the project folder".to_string()), |host| host.show(&page, runtime.registry()));
                if let Err(problem) = &answer {
                    notices.note("Settings", problem, TELL_MS, Box::new(|| {}));
                }
                answer
            }
            InputMessage::Page(SETTINGS_PAGE, event) => {
                let answer = settings_host.as_mut().map_or(Ok(()), |host| host.on_event(event, runtime.registry()));
                if let Err(problem) = &answer {
                    notices.note("Settings", problem, TELL_MS, Box::new(|| {}));
                }
                answer
            }
            InputMessage::ShowDevices => {
                let answer = if live { devices.show() } else { Ok(()) };
                if let Err(problem) = &answer {
                    notices.note("Device input", problem, TELL_MS, Box::new(|| {}));
                }
                answer
            }
            InputMessage::PauseDevices => {
                devices.pause("All devices stopped.");
                Ok(())
            }
            message @ (InputMessage::Device(_) | InputMessage::DeviceActions) => {
                if let InputMessage::Device(event) = message {
                    devices.on_device(event, runtime.registry());
                }
                devices.run_actions(runtime.registry(), &|text| {
                    space_windows.note_hotkey();
                    runtime.run(text).map(|_| ())
                });
                Ok(())
            }
            InputMessage::Page(DEVICE_PAGE, event) => {
                let answer = devices.on_page(event, runtime.registry());
                if let Err(problem) = &answer {
                    notices.note("Device input", problem, TELL_MS, Box::new(|| {}));
                }
                answer
            }
            InputMessage::Page(_, event) => match event {
                PageEvent::Message(text) => {
                    if let Some(action) = control_surface.on_message(&text) {
                        space_windows.note_hotkey();
                        if let Err(problem) = runtime.run(&action) {
                            // The page shows the problem.
                            runtime.registry().mark_told();
                            control_surface.tell_problem(&action, problem);
                        }
                    }
                    Ok(())
                }
                PageEvent::Closed => {
                    control_surface.close();
                    Ok(())
                }
                PageEvent::Failed(problem) => {
                    control_surface.close();
                    notices.note("Control surface", &problem, TELL_MS, Box::new(|| {}));
                    Err(problem)
                }
                _ => Ok(()),
            },
            InputMessage::ToggleOverview => match overview.as_mut() {
                Some(overview) if live => overview.toggle(&mut switcher.borrow_mut(), &space_windows),
                _ => Ok(()),
            },
            InputMessage::MakeRule(window) => match overview.as_mut() {
                Some(overview) if live => {
                    overview.rule = Some(rule_card(&rules.borrow(), window.map(|id| space_windows.root_of(id)), &space_windows));
                    if overview.is_open {
                        overview.post_state(&switcher.borrow());
                        Ok(())
                    } else {
                        overview.toggle(&mut switcher.borrow_mut(), &space_windows)
                    }
                }
                _ => Ok(()),
            },
            InputMessage::Programs(news) => {
                if let Some(overview) = overview.as_mut() {
                    overview.on_programs(news, &space_windows);
                }
                Ok(())
            }
            // The search for programs and actions needs the actions, so it runs here.
            InputMessage::Overview(OverviewEvent::Page(text)) if Json::parse(&text).is_ok_and(|message| matches!(message.text_of("type"), "find" | "choose")) => {
                let message = Json::parse(&text).unwrap_or(Json::Null);
                let choice = overview.as_mut().and_then(|overview| {
                    if message.text_of("type") == "choose" {
                        space_windows.note_hotkey();
                        let is_new = message.get("isNew").and_then(Json::bool).unwrap_or(false);
                        return overview.choose(message.number_of("id").unwrap_or(0.0) as u64, is_new, &mut switcher.borrow_mut(), &space_windows);
                    }
                    if let Some(search) = overview.search.as_mut().filter(|search| search.needs_actions) {
                        if action_labels.is_none() {
                            action_labels = haribol_core::descriptions::Descriptions::read(&haribol_windows::layout::choices()).ok();
                        }
                        let label_of = |name: &str| action_name(action_labels.as_ref(), &[], name).0;
                        search.set_actions(actions_for_search(runtime.registry(), &runtime.hotkey_texts(), &label_of));
                    }
                    overview.find(message.text_of("query"), message.number_of("number").unwrap_or(0.0), &space_windows);
                    None
                });
                match choice {
                    Some(Choice::Start(target)) => open_with_explorer(&target).map_err(|problem| format!("search: {problem}")),
                    Some(Choice::Action(text)) => runtime.run(&text).map(|_| ()).inspect_err(|problem| problem_tip = Some(format!("{text}: {problem}"))),
                    Some(Choice::Window(_)) | None => Ok(()),
                }
            }
            InputMessage::Overview(event) => match overview.as_mut() {
                Some(overview) => {
                    // A direction key of the page waits for a second key, like the switch keys.
                    let direction = match &event {
                        OverviewEvent::Page(text) if overview.is_open => Json::parse(text).ok().filter(|message| message.text_of("type") == "direction").and_then(|message| message.number_of("bit")).map(|bit| bit as u32),
                        _ => None,
                    };
                    if let Some(bit) = direction {
                        chord.press(bit);
                        continue;
                    }
                    // The commands of the window rules change the lists and the config file. They run here, where nothing holds the switcher.
                    let command = match &event {
                        OverviewEvent::Page(text) if overview.is_open => Json::parse(text).ok().filter(|message| matches!(message.text_of("type"), "command" | "setting" | "settings")),
                        _ => None,
                    };
                    let (name, id) = command.as_ref().map_or(("", 0), |message| (if message.text_of("type") == "command" { message.text_of("name") } else { message.text_of("type") }, message.number_of("id").filter(|number| *number > 0.0).map_or(0, |number| number as WindowId)));
                    let value = command.as_ref().and_then(|message| message.get("value")).and_then(Json::text).unwrap_or_default();
                    let place = command.as_ref().and_then(|message| message.get("value")).and_then(|value| value.number().or_else(|| value.text().and_then(|text| text.split(',').next().unwrap_or_default().trim().parse().ok()))).filter(|number| *number >= 0.0).map(|number| number as usize);
                    // The commands of the quick panel run here too: they need the actions and the config file.
                    let is_quick = matches!(name, "quick" | "quick-add" | "quick-remove" | "quick-move");
                    if let (true, Some(place)) = (matches!(name, "quick" | "quick-remove" | "quick-move"), place) {
                        match name {
                            "quick" => {
                                let run = overview.quick.run_of(place, &is_setting_on, &variable);
                                if !overview.quick.stays(place) && run != Run::Nothing {
                                    // Anything but a switch opens after the overview closed, so its window comes above the desktop.
                                    let mut switcher = switcher.borrow_mut();
                                    let active = switcher.active();
                                    overview.close(&mut switcher, active, None);
                                }
                                match run {
                                    Run::Open(target) => {
                                        if let Err(problem) = open_with_explorer(&target) {
                                            log::warning("Workspaces", &format!("quick panel: {problem}"));
                                        }
                                    }
                                    Run::Action(text) => {
                                        space_windows.note_hotkey();
                                        if let Err(problem) = runtime.run(&text) {
                                            log::warning("Workspaces", &format!("quick panel: {text}: {problem}"));
                                        }
                                    }
                                    Run::Settings => {
                                        let _ = quick_sender.send(InputMessage::ShowSettings(String::new()));
                                    }
                                    Run::Toggle { plugin, key, value } => {
                                        is_settings_new = save_setting(&plugin, &key, if value { "1" } else { "0" });
                                        if is_settings_new && !haribol_core::options::is_known(&plugin, &key) {
                                            log::info(&plugin, &format!("{key} = {} is in the config file and works after the next start", i32::from(value)));
                                        }
                                        overview.post_state(&switcher.borrow());
                                    }
                                    Run::Nothing => {}
                                }
                            }
                            _ => {
                                let step = if name == "quick-move" { value.split(',').nth(1).and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(0) } else { 0 };
                                let is_changed = if name == "quick-remove" { overview.quick.remove(place) } else { overview.quick.move_by(place, step) };
                                if is_changed {
                                    save_setting("Workspaces", "QuickItems", &overview.quick.text());
                                    overview.quick_changed(&switcher.borrow());
                                }
                            }
                        }
                    }
                    if name == "quick-add" {
                        // The user picks the target in the dialog of Windows. The answer comes as its own message.
                        pick(value, quick_sender.clone());
                    }
                    if is_quick {
                        Ok(())
                    } else {
                        let is_handled = match name {
                            "setting" => {
                                let (plugin, key) = command.as_ref().map_or(("", ""), |message| (message.text_of("plugin"), message.text_of("key")));
                                let text = command.as_ref().and_then(|message| message.get("value")).and_then(|value| haribol_core::options::text_of(plugin, key, value));
                                is_settings_new = text.is_some_and(|text| save_setting(plugin, key, &text));
                                true
                            }
                            "settings" => {
                                let mut switcher = switcher.borrow_mut();
                                let active = switcher.active();
                                overview.close(&mut switcher, active, None);
                                let _ = quick_sender.send(InputMessage::ShowSettings(String::new()));
                                true
                            }
                            "everywhereProgram" if id != 0 => {
                                toggle_program(id);
                                true
                            }
                            "workspaceProgram" if id != 0 => {
                                toggle_program_workspace(id);
                                true
                            }
                            "rule" if id != 0 => {
                                overview.rule = Some(rule_card(&rules.borrow(), Some(space_windows.root_of(id)), &space_windows));
                                true
                            }
                            "rule-preview" if overview.rule.is_some() => {
                                let (matches, problem) = preview(value, &open_windows(), &WindowsReader);
                                set_field(&mut overview.rule, "matches", matches.into_iter().map(Json::from).collect::<Vec<_>>().into());
                                set_field(&mut overview.rule, "problem", problem.into());
                                true
                            }
                            "rule-save" if overview.rule.is_some() => {
                                let request = Json::parse(value).unwrap_or(Json::Null);
                                let saved = rules.borrow_mut().save_rule(request.text_of("entry"), request.text_of("action"), request.number_of("workspace").map_or(0, |number| number.clamp(0.0, 9.0) as u8));
                                match saved {
                                    Ok(change) => {
                                        log::info("Workspaces", &format!("Window rule {} in the list {}", change.entry, change.saved.last().map_or("", |(list, _)| list.as_str())));
                                        // The rule works now. When the config file did not take it, the card stays and says so.
                                        match save_lists(&change.saved) {
                                            Some(problem) => set_field(&mut overview.rule, "problem", format!("The rule works until Haribol stops, but {problem}").into()),
                                            None => {
                                                overview.rule = None;
                                                notices.tip(&format!("Rule saved: {}", change.entry), RULE_TIP_MS);
                                            }
                                        }
                                    }
                                    Err(problem) => set_field(&mut overview.rule, "problem", problem.into()),
                                }
                                true
                            }
                            "rule-close" => {
                                overview.rule = None;
                                true
                            }
                            _ => false,
                        };
                        if is_handled && matches!(name, "rule" | "rule-preview" | "rule-close" | "setting" | "settings") {
                            // Only the card or a setting changed. A refresh would take the focus from the title field while the user types.
                            overview.post_state(&switcher.borrow());
                            Ok(())
                        } else {
                            let event = if is_handled { OverviewEvent::RefreshNow } else { event };
                            overview.on_event(event, &mut switcher.borrow_mut(), &space_windows, control.as_ref())
                        }
                    }
                }
                None => Ok(()),
            },
            InputMessage::Tray(event) => {
                let mut switcher = switcher.borrow_mut();
                match (event, overview.as_mut()) {
                    (TrayEvent::Hide, _) => {
                        is_settings_new = save_setting("Workspaces", "TrayIcon", "0");
                        Ok(())
                    }
                    (TrayEvent::Overview, Some(overview)) => overview.toggle(&mut switcher, &space_windows),
                    (TrayEvent::Overview, None) => Err("the overview is off".to_string()),
                    // The map closes on the workspace that the user chose.
                    (TrayEvent::Switch(workspace), Some(overview)) if overview.is_open => {
                        overview.close(&mut switcher, workspace, None);
                        Ok(())
                    }
                    (TrayEvent::Switch(workspace), _) => {
                        switcher.switch(workspace, None);
                        Ok(())
                    }
                }
            }
            InputMessage::QuickPicked(kind, path) => match overview.as_mut() {
                Some(overview) => {
                    if overview.quick.add(&kind, &path) {
                        save_setting("Workspaces", "QuickItems", &overview.quick.text());
                        overview.quick_changed(&switcher.borrow());
                    }
                    // The dialog had the focus. A refresh gives it back to the page, so its keys work.
                    overview.on_event(OverviewEvent::RefreshNow, &mut switcher.borrow_mut(), &space_windows, control.as_ref())
                }
                None => Ok(()),
            },
            InputMessage::AppIcon(AppIconEvent::Action(action)) => {
                icon_action = Some(action);
                Ok(())
            }
            InputMessage::AppIcon(AppIconEvent::Suspend) => runtime.run("ToggleAppSuspend").map(|_| ()),
            InputMessage::Reload | InputMessage::AppIcon(AppIconEvent::Reload) => {
                notices.info(&format!("Reloading {APP_NAME} ..."));
                // The user reads the text and takes the fingers from the reload hotkey: with Ctrl held the next start would be the safe one.
                std::thread::sleep(Duration::from_millis(1000));
                is_reload = true;
                break;
            }
            InputMessage::Quit | InputMessage::AppIcon(AppIconEvent::Exit) => break,
        };
        match icon_action.as_deref() {
            // `settings`, and in the menu of the automations also the page to open.
            Some(action) if action.starts_with("settings") => {
                let _ = quick_sender.send(InputMessage::ShowSettings(action["settings".len()..].trim_start().to_string()));
            }
            Some("overview") if overview.is_none() => notices.tip("The overview is off", RULE_TIP_MS),
            Some("overview") => {
                let _ = quick_sender.send(InputMessage::ToggleOverview);
            }
            Some(action) => {
                // An action for the active window must not get the taskbar after a click on the icon. A corner changes no focus.
                if let Some(window) = app_icon.as_ref().filter(|_| !is_corner).and_then(AppIcon::window_to_return_to).filter(|window| space_windows.is_shown(*window)) {
                    space_windows.focus(Some(window));
                }
                space_windows.note_hotkey();
                if let Err(problem) = runtime.run(action) {
                    problem_tip = Some(format!("{action}: {problem}"));
                }
            }
            None => {}
        }
        // The results of all actions of this message, from every caller.
        let reports = runtime.registry().take_reports();
        let is_quiet = lock(&chord.engine).is_suspended();
        if is_quiet && !was_quiet {
            if let Some(speaker) = &speaker {
                speaker.stop();
            }
            if let Some(sounds) = &sounds {
                sounds.stop();
            }
        }
        was_quiet = is_quiet;
        // While the hotkeys are off, only the switch itself gives feedback.
        for report in reports.iter().filter(|report| has_feedback && (!is_quiet || report.leaf == "ToggleAppSuspend")) {
            let given = action_feedback.on_report(report, &feedback_rules, space_windows.now_ms(), |name| {
                if action_labels.is_none() {
                    action_labels = haribol_core::descriptions::Descriptions::read(&haribol_windows::layout::choices()).ok();
                }
                action_name(action_labels.as_ref(), &[], name).0
            });
            if given.show.is_some() && matches!(report.outcome, haribol_core::actions::Outcome::Failed(_)) {
                problem_tip = None;
            }
            give(&given, feedback_rules.volume);
        }
        if let Some(text) = problem_tip {
            notices.tip(&text, reading_ms(&text));
        }
        if let Some(host) = settings_host.as_mut() {
            host.look_at_colors();
            host.look_at_log();
        }
        send_waiting(&chord.engine);
        if is_settings_new {
            let settings = overview_settings(&current.borrow());
            if let Some((_, magnet)) = &drags.snap {
                magnet.set(settings.magnet);
            }
            if let Some(overview) = overview.as_mut() {
                overview.set_settings(settings, &switcher.borrow());
            }
            dock_settings.set(settings_of(|name| current.borrow().get("Workspaces", name).map(str::to_string)));
            if !flag("DockEnabled") {
                dock = None;
            } else if live && dock.is_none() {
                dock = DockWindow::start(quick_sender.clone()).map_err(|problem| log::error("Workspaces", &problem)).ok();
            }
            ask_in_dock(dock.is_some() && flag("FocusRequests"));
            if !flag("TrayIcon") {
                tray = None;
            } else if live && tray.is_none() {
                tray = TrayIcon::start(quick_sender.clone()).map_err(|problem| log::error("Workspaces", &problem)).ok();
            }
            let modifier = switch_modifier_of(&current.borrow());
            if has_workspaces && modifier != chord.modifier {
                chord.bind(&modifier);
            }
        }
        if wants_hints {
            let active = control.active();
            let is_busy = lock(&chord.engine).needs_all_keys() || overview.as_ref().is_some_and(|overview| overview.is_open) || opened_dialog.window().is_some_and(|dialog| active == Some(dialog));
            if is_busy || key_hints.is_closed_in(active) {
                key_hints.block();
            } else {
                if action_labels.is_none() {
                    action_labels = haribol_core::descriptions::Descriptions::read(&haribol_windows::layout::choices()).ok();
                }
                let modules = runtime.registry().names();
                let picture = key_hints::picture(&[runtime.hint_hotkeys(), chord.hints()].concat(), key_hints.held());
                let theme = current.borrow().get("GENERAL", "DarkTheme").and_then(|text| text.trim().parse::<i64>().ok()).unwrap_or(1);
                key_hints.show(&picture, &|name| action_name(action_labels.as_ref(), &modules, name), theme);
            }
        }
        if let Some(tray) = tray.as_mut() {
            tray.set_scene(tray_scene(&switcher.borrow()));
        }
        // The new value of DockInOverview counts at once.
        let dock_in_overview = dock.is_some() && flag("DockInOverview");
        if let (Some(dock), true) = (&dock, changes_dock) {
            // The dock stays away while the map is open, or stays above it with DockInOverview.
            let is_map_open = overview.as_ref().is_some_and(|overview| overview.is_open);
            refresh_dock(dock, !is_map_open || dock_in_overview, is_map_open && dock_in_overview);
        }
        if control_surface.is_open() {
            let window = space_windows.foreground().and_then(|id| haribol_core::WindowReader::read_window(&haribol_windows::WindowsReader, id));
            let facts = Facts {
                workspace: switcher.borrow().active(),
                are_key_rules_on: !lock(&chord.engine).are_mappings_paused(),
                is_overview_open: overview.as_ref().is_some_and(|overview| overview.is_open),
                is_clipboard_recording: clipboard.is_some() && !is_setting_on("Clipboard", "Paused"),
                is_window_on_top: window.as_ref().is_some_and(|window| window.topmost),
                is_window_maximized: window.as_ref().is_some_and(|window| window.maximized),
                is_automation_on: &|id| automations.is_enabled(id),
            };
            control_surface.tell_state(&|action| is_lit(action, &facts));
        }
        if let Err(problem) = result {
            log::error(source, &problem);
        }
    }
    if let Some(speaker) = &speaker {
        speaker.stop();
    }
    if let Some(sounds) = &sounds {
        sounds.stop();
    }
    drop(layout_watch);
    // No key stays down by a rule after the end.
    lock(&chord.engine).set_mappings(Vec::new());
    send_waiting(&chord.engine);
    if has_workspaces {
        // Every window comes back to the screen. The workspaces stay known for the next start.
        switcher.borrow_mut().show_all();
        save(&switcher);
    }
    borders.clear();
    // The stashed windows come back too.
    drop(stash);
    haribol_windows::guard::finish();
    Ok(is_reload)
}

/// Starts this program again with the same arguments, after everything of this run ended.
fn start_again() -> Result<(), String> {
    let program = std::env::current_exe().map_err(|error| error.to_string())?;
    std::process::Command::new(program).args(std::env::args_os().skip(1)).spawn().map(|_| ()).map_err(|error| error.to_string())
}

fn main() {
    let result = run().and_then(|is_reload| if is_reload { start_again().map_err(|problem| format!("cannot start again: {problem}")) } else { Ok(()) });
    if let Err(problem) = result {
        log::error("core", &problem);
        std::process::exit(1);
    }
}
