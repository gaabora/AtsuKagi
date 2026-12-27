//! The Haribol core as a console program: it reads the hotkeys of a config file and runs the actions that the Rust core has.
//!
//! Usage: haribol --config <file> [--live]
//!
//! Without `--live` it only observes: every key reaches the programs, no action runs, and each matched hotkey is printed.
//! This is safe while the AutoHotkey version runs. With `--live` the hotkeys hold their keys back and run their actions.
//! Hotkeys with an action that the core does not have yet are skipped and stay with the AutoHotkey version.
//! Stop it with Ctrl+C in its console.

use haribol_core::actions::ActionRegistry;
use haribol_core::config::{decode, Ini};
use haribol_core::dock::{Order, Requests};
use haribol_core::drag::{DragController, WinDragModule, Zones};
use haribol_core::general::GeneralModule;
use haribol_core::overview::OverviewModule;
use haribol_windows::workspace_windows::WindowsDragDesk;
use haribol_windows::tray_icon::{TrayEvent, TrayIcon, TrayScene};
use haribol_windows::overview_window::{OverviewEvent, OverviewHost, OverviewSettings, OverviewWindow};
use haribol_windows::web_view::find_loader;
use haribol_core::runtime::{AppModule, Runtime, SharedEngine};
use haribol_core::window_actions::{parse_classes, WindowControl, WindowManagerModule};
use haribol_windows::drag_feedback::{DragFeedbackWindows, FeedbackLook};
use haribol_windows::dock_window::{settings_of, DockEvent, DockScene, DockWindow};
use haribol_windows::input::{next_message, send_mask, tap_key, InputHooks, InputMessage, WindowsKeySender, WindowsPointerWatch};
use haribol_core::dock::MenuChoice;
use haribol_core::stash::{StashCommand, StashModule};
use haribol_core::text_locale::TextLocaleModule;
use haribol_windows::stash_window::{StashOptions, StashWindows};
use haribol_windows::launch::WindowsLauncher;
use haribol_windows::layout::WindowsLayouts;
use haribol_windows::window_control::WindowsControl;
use haribol_core::window_patterns::{Rules, WindowReader};
use haribol_core::workspaces::{Switcher, WorkspaceWindows, WorkspacesModule};
use haribol_core::WindowId;
use haribol_windows::workspace_events::{quit_on_console_end, WorkspaceEvents};
use haribol_windows::workspace_windows::{ask_to_close, read_window, write_window_list, WindowsReader, WindowsWorkspaceWindows};
use std::cell::{Cell, RefCell};
use std::path::Path;
use std::rc::Rc;
use std::time::{Duration, Instant};
use std::sync::mpsc;

/// A window rule closed a window: the request and one line for the log.
fn close_by_rule(id: WindowId, rule: &str) {
    println!("workspaces: Window rule {rule} closed the window '{}' of {}", WindowsReader.title(id), WindowsReader.program(id));
    ask_to_close(id);
}

fn run() -> Result<(), String> {
    haribol_windows::use_real_pixels();
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let live = arguments.iter().any(|argument| argument == "--live");
    let config_path = arguments.iter().position(|argument| argument == "--config").and_then(|place| arguments.get(place + 1)).ok_or("Usage: haribol --config <file> [--live]")?;
    let bytes = std::fs::read(config_path).map_err(|error| format!("cannot read {config_path}: {error}"))?;
    let ini = Ini::parse(&decode(&bytes));

    let engine = SharedEngine::default();
    let mut registry = ActionRegistry::default();
    registry.add_module(&AppModule { engine: engine.clone() })?;
    registry.add_module(&GeneralModule { sender: Rc::new(WindowsKeySender { engine: engine.clone() }), launcher: Rc::new(WindowsLauncher) })?;
    let number = |name: &str, default: i32| ini.get("WindowManager", name).and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(default);
    let blocked_classes = parse_classes(ini.get("GENERAL", "BlocklistGlobalWindowClasses").unwrap_or_default());
    registry.add_module(&WindowManagerModule {
        control: Rc::new(WindowsControl),
        blocked_classes: blocked_classes.clone(),
        transparency: number("WindowTransparencyValue", 120).clamp(0, 255) as u8,
        titlebar_height: number("WindowTitlebarAreaHeight", 32),
        full_screen: Rc::default(),
    })?;
    let control: Rc<dyn WindowControl> = Rc::new(WindowsControl);
    let space_windows = Rc::new(WindowsWorkspaceWindows::default());
    let mut drags = DragController::new(control.clone(), engine.clone(), Rc::new(WindowsPointerWatch), blocked_classes.clone());
    // A dragged window goes to the edges of the screen and of other windows, with the settings of WinDrag.
    let drag_settings = OverviewSettings::read(|section, key| ini.get(section, key).map(|text| text.to_string()));
    drags.snap = Some((Rc::new(WindowsDragDesk(space_windows.clone(), drag_settings.quick_code(), drag_settings.sticky_code())), drag_settings.magnet));
    let drag_flag = |name: &str| ini.get("WinDrag", name).is_none_or(|text| !matches!(text.trim(), "0" | "false" | ""));
    let threshold = ini.get("WinDrag", "SnapEdgeThreshold").and_then(|text| text.trim().parse().ok()).unwrap_or(50);
    drags.zones = Some(Zones { on_release: drag_flag("SnapOnRelease"), threshold, half_screen: drag_flag("SnapHalfScreen"), quarter_corners: drag_flag("SnapQuarterCorners"), maximize_on_top: drag_flag("SnapMaximizeOnTop"), minimize_on_bottom: drag_flag("SnapMinimizeOnBottom") });
    // The zone under the pointer, the guide lines and the size text show only in the live mode: without it no drag starts.
    if live {
        let color = ini.get("WinDrag", "OverlayColor").and_then(haribol_core::window_color::parse_color).unwrap_or(0x2080DD);
        let opacity = ini.get("WinDrag", "OverlayOpacity").and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(80).clamp(0, 255) as u8;
        drags.feedback = Some(Rc::new(DragFeedbackWindows::start(FeedbackLook { color, opacity })));
        drags.show_tip = drag_flag("ShowGeometryTooltip");
    }
    let drags = Rc::new(drags);
    registry.add_module(&WinDragModule { controller: drags.clone() })?;
    let switcher = Rc::new(RefCell::new(Switcher::new(space_windows.clone())));
    let rules = Rc::new(RefCell::new(Rules::new(|name| ini.get("BLOCKLISTS", name).map(str::to_string))));
    for problem in &rules.borrow().problems {
        println!("workspaces: {problem}");
    }
    let state_is_new = Rc::new(Cell::new(false));
    {
        let mut switcher = switcher.borrow_mut();
        let state_is_new = state_is_new.clone();
        switcher.on_changed = Some(Box::new(move || state_is_new.set(true)));
        switcher.on_log = Some(Box::new(|line| println!("workspaces: {line}")));
        // The window rules of the user, from the window lists: AllWorkspaces, NotManaged and OnWorkspace1 to OnWorkspace8. The answers for each window are kept, so a switch reads no program names.
        let rules_for = |use_rules: fn(&mut Rules, WindowId) -> bool| {
            let rules = rules.clone();
            Some(Box::new(move |root| use_rules(&mut rules.borrow_mut(), root)) as Box<dyn Fn(WindowId) -> bool>)
        };
        switcher.is_everywhere = rules_for(|rules, root| rules.is_everywhere(root, &WindowsReader));
        switcher.is_ignored = rules_for(|rules, root| rules.is_ignored(root, &WindowsReader));
        let desk_rules = rules.clone();
        switcher.rule_of = Some(Box::new(move |root, fresh| desk_rules.borrow_mut().workspace_of(root, &WindowsReader, fresh)));
    }
    // A change of a window list goes into the config file at once, as the settings page of the AutoHotkey version writes it.
    let save_lists = {
        let config_path = config_path.clone();
        move |saved: &[(String, String)]| {
            for (name, text) in saved {
                if let Err(problem) = write_window_list(&config_path, name, text) {
                    eprintln!("workspaces: {problem}");
                }
            }
        }
    };
    // The program of the window goes into the list AllWorkspaces, or out of it. Its windows follow at once: a window that is away comes back.
    let toggle_program: Rc<dyn Fn(WindowId) -> bool> = {
        let (rules, switcher, windows, save_lists) = (rules.clone(), switcher.clone(), space_windows.clone(), save_lists.clone());
        Rc::new(move |id| {
            let root = windows.root_of(id);
            let program = WindowsReader.program(root);
            if program.is_empty() || windows.process_of(root) == std::process::id() {
                return false;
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
            println!("workspaces: {program} {}", if is_still { "is on all workspaces" } else { "is on one workspace again" });
            true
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
            println!("workspaces: {} {}", change.entry, if change.is_removed { "opens on any workspace again".to_string() } else { format!("opens on workspace {workspace}") });
        }
    };
    registry.add_module(&WorkspacesModule { switcher: switcher.clone(), control: control.clone(), blocked_classes: blocked_classes.clone(), toggle_program: Some(toggle_program.clone()) })?;
    // The action only asks: the main loop opens the map, because the switcher is busy while an action runs.
    let (sender, receiver) = mpsc::channel();
    let toggle_sender = sender.clone();
    registry.add_module(&OverviewModule { toggle: Rc::new(move || {
        let _ = toggle_sender.send(InputMessage::ToggleOverview);
    }) })?;
    let no_copy = ini.get("BLOCKLISTS", "NoCtrlCHotkey").or_else(|| ini.get("BLACKLISTS", "NoCtrlCHotkey")).unwrap_or_default();
    registry.add_module(&TextLocaleModule { layouts: Rc::new(WindowsLayouts), selection: Rc::new(haribol_windows::text_selection::WindowsSelection::new(no_copy)) })?;
    // Windows wait at the screen edges only in the live mode. Without it the actions are known and do nothing.
    let mut stash_options = StashOptions::read(|name| ini.get("WindowStash", name).map(|text| text.to_string()), Path::new(config_path).with_file_name("window-colors.ini"));
    let no_move = ini.get("BLOCKLISTS", "NoMoveResize").or_else(|| ini.get("BLACKLISTS", "NoMoveResize")).unwrap_or_default();
    stash_options.blocked_classes = blocked_classes.iter().cloned().chain(parse_classes(no_move).into_iter().filter(|entry| !entry.contains(':'))).collect();
    let stash = live.then(|| StashWindows::start(stash_options));
    let send_to_stash: Rc<dyn Fn(StashCommand)> = match &stash {
        Some(stash) => Rc::new(stash.sender()),
        None => Rc::new(|_| {}),
    };
    registry.add_module(&StashModule { send: send_to_stash })?;
    let mut runtime = Runtime::new(registry, engine.clone());
    let skipped = runtime.bind_config(&ini);
    println!("hotkeys: {} subscribed, {} skipped", runtime.bound_count(), skipped.len());
    for line in &skipped {
        println!("  skipped: {line}");
    }
    println!("{}", if live { "LIVE: hotkeys hold their keys back and run actions. Ctrl+C stops." } else { "OBSERVE: all keys reach the programs and no action runs. Ctrl+C stops." });

    // Workspaces moves windows only in the live mode. Its state file is not the file of the AutoHotkey version.
    let state_path = Path::new(config_path).with_file_name("workspaces-native.state");
    let mut _events = None;
    if live {
        if let Ok(text) = std::fs::read_to_string(&state_path) {
            switcher.borrow_mut().restore(&text);
        }
        switcher.borrow_mut().arrange();
        quit_on_console_end(sender.clone());
        _events = Some(WorkspaceEvents::start(sender.clone())?);
    }
    // The dock shows the windows of the active workspace and the windows of other workspaces that wanted the focus. Like Workspaces, only in the live mode.
    let flag = |name: &str| ini.get("Workspaces", name).is_none_or(|text| !matches!(text.trim(), "0" | "false" | ""));
    let dock_settings = settings_of(|name| ini.get("Workspaces", name).map(|text| text.to_string()));
    let requests = Rc::new(RefCell::new(Requests::default()));
    let focus_requests = flag("FocusRequests");
    let dock = if live && flag("DockEnabled") { Some(DockWindow::start(sender.clone())?) } else { None };
    if dock.is_some() && focus_requests {
        // Requests need the dock: without it a window that takes the focus brings the user to its workspace.
        let (requests, windows) = (requests.clone(), space_windows.clone());
        switcher.borrow_mut().on_request = Some(Box::new(move |id, workspace| {
            requests.borrow_mut().add(id, workspace, windows.now_ms());
        }));
    }
    // The overview needs the page of the project and the WebView2 loader. Without them the action says why it cannot open.
    let project_folder = haribol_windows::web_view::plain_folder(Path::new(config_path));
    let mut overview = None;
    if live {
        match find_loader(&project_folder) {
            Some(loader) => {
                let data_folder = std::env::var_os("LOCALAPPDATA").map_or_else(std::env::temp_dir, std::path::PathBuf::from).join("Haribol").join("WebView2");
                let settings = OverviewSettings::read(|section, key| ini.get(section, key).map(|text| text.to_string()));
                overview = Some(OverviewHost::new(OverviewWindow::start(sender.clone(), loader, data_folder, project_folder.clone()), settings));
            }
            None => eprintln!("the overview is off: no WebView2 loader in {}", project_folder.display()),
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
    let mut refresh_dock = |dock: &DockWindow, enabled: bool| {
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
        let monitor = monitors.iter().find(|monitor| monitor.primary).or(monitors.first()).cloned();
        let newest = requests.list().first().map(|request| request.window);
        let desk_color = haribol_core::window_color::parse_color(&switcher.look_of(active).color);
        let names = (1..=8).map(|workspace| switcher.look_of(workspace).name).collect();
        let workspace_colors = (1..=8).map(|workspace| haribol_core::window_color::parse_color(&switcher.look_of(workspace).color)).collect();
        dock.set_scene(DockScene { program_rules, active, workspace_colors, names, desk_color, colors_file: colors_file.clone(), enabled, settings: dock_settings, entries, labels, newest, open_until: requests.open_until, bounce_at: requests.bounce_at, now: space_windows.now_ms(), stamp: Instant::now(), monitor });
    };
    if let Some(dock) = &dock {
        refresh_dock(dock, true);
    }
    let save = |switcher: &RefCell<Switcher>| {
        state_is_new.set(false);
        if let Err(error) = std::fs::write(&state_path, switcher.borrow_mut().serialize()) {
            eprintln!("cannot write {}: {error}", state_path.display());
        }
    };
    let mut saved_at = Instant::now();
    let _hooks = InputHooks::start(engine, sender, !live)?;
    let mut waiting = None;
    while let Some(message) = next_message(&receiver, &mut waiting) {
        // After these messages the windows, the focus or the requests can be different.
        let changes_dock = matches!(message, InputMessage::Fired(_) | InputMessage::Foreground(_) | InputMessage::TitleChanged(_) | InputMessage::Tick | InputMessage::Dock(_) | InputMessage::Tray(_) | InputMessage::Overview(_) | InputMessage::ToggleOverview) && !matches!(message, InputMessage::Overview(OverviewEvent::Hand { is_down: true, is_escape: false, .. }));
        let result = match message {
            InputMessage::Fired(id) => {
                let Some(bound) = runtime.bound(id) else {
                    continue;
                };
                if !live {
                    println!("matched {} = {}", bound.hotkey_text, bound.action_text);
                    continue;
                }
                space_windows.note_hotkey();
                runtime.fire(id).unwrap_or(Ok(false)).map(|_| ()).map_err(|problem| format!("{} = {}: {problem}", bound.hotkey_text, bound.action_text))
            }
            InputMessage::Mask => send_mask(),
            InputMessage::Replay(key) => tap_key(key),
            InputMessage::Pointer(x, y) => drags.on_pointer((x, y)),
            InputMessage::CaptureEnded(cancelled) => drags.finish(cancelled),
            InputMessage::Foreground(id) => {
                switcher.borrow_mut().on_foreground(id);
                Ok(())
            }
            InputMessage::TitleChanged(id) => {
                switcher.borrow_mut().on_title_changed(id);
                let rule = if live { rules.borrow_mut().close_rule_after_title(id, &WindowsReader) } else { None };
                if let Some(rule) = rule {
                    close_by_rule(id, &rule);
                }
                Ok(())
            }
            // A window rule of the list AutoClose: one normal close request when the window appears.
            InputMessage::Shown(id) => {
                let rule = if live { rules.borrow_mut().close_rule_of(id, &WindowsReader, true) } else { None };
                if let Some(rule) = rule {
                    close_by_rule(id, &rule);
                }
                Ok(())
            }
            InputMessage::Tick => {
                switcher.borrow_mut().tick();
                // The state file is written at most once a minute and at the end.
                if state_is_new.get() && saved_at.elapsed() >= Duration::from_secs(60) {
                    save(&switcher);
                    saved_at = Instant::now();
                }
                Ok(())
            }
            InputMessage::Dock(DockEvent::Shown) => Ok(()),
            InputMessage::Dock(DockEvent::Menu(id, choice)) => match choice {
                MenuChoice::Open => {
                    let wanted = requests.borrow().list().iter().find(|request| request.window == id).map(|request| request.workspace);
                    requests.borrow_mut().forget(id);
                    let mut switcher = switcher.borrow_mut();
                    if let Some(workspace) = switcher.workspace_of(id).filter(|workspace| *workspace > 0).or(wanted) {
                        switcher.switch(workspace, Some(id));
                    }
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
                if let Some(workspace) = switcher.workspace_of(id).filter(|workspace| focus_requests && *workspace > 0 && *workspace != switcher.active()) {
                    requests.borrow_mut().add(id, workspace, space_windows.now_ms());
                }
                Ok(())
            }
            InputMessage::ToggleOverview => match overview.as_mut() {
                Some(overview) if live => overview.toggle(&mut switcher.borrow_mut(), &space_windows),
                _ => Ok(()),
            },
            InputMessage::Overview(event) => match overview.as_mut() {
                Some(overview) => overview.on_event(event, &mut switcher.borrow_mut(), &space_windows, control.as_ref()),
                None => Ok(()),
            },
            InputMessage::Tray(event) => {
                let mut switcher = switcher.borrow_mut();
                match (event, overview.as_mut()) {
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
            InputMessage::Quit => break,
        };
        if let Some(tray) = tray.as_mut() {
            tray.set_scene(tray_scene(&switcher.borrow()));
        }
        if let (Some(dock), true) = (&dock, changes_dock) {
            // The dock stays away while the map is open.
            refresh_dock(dock, !overview.as_ref().is_some_and(|overview| overview.is_open));
        }
        if let Err(problem) = result {
            eprintln!("{problem}");
        }
    }
    if live {
        // Every window comes back to the screen. The workspaces stay known for the next start.
        switcher.borrow_mut().show_all();
        save(&switcher);
    }
    // The stashed windows come back too.
    drop(stash);
    Ok(())
}

fn main() {
    if let Err(problem) = run() {
        eprintln!("{problem}");
        std::process::exit(1);
    }
}
