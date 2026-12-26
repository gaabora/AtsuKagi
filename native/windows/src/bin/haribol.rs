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
use haribol_core::drag::{DragController, WinDragModule};
use haribol_core::general::GeneralModule;
use haribol_core::runtime::{AppModule, Runtime, SharedEngine};
use haribol_core::window_actions::{parse_classes, WindowControl, WindowManagerModule};
use haribol_windows::input::{next_message, send_mask, tap_key, InputHooks, InputMessage, WindowsKeySender, WindowsPointerWatch};
use haribol_core::text_locale::TextLocaleModule;
use haribol_windows::launch::WindowsLauncher;
use haribol_windows::layout::WindowsLayouts;
use haribol_windows::window_control::WindowsControl;
use haribol_core::workspaces::{programs_of_list, Switcher, WorkspaceWindows, WorkspacesModule};
use haribol_core::WindowId;
use haribol_windows::workspace_events::{quit_on_console_end, WorkspaceEvents};
use haribol_windows::workspace_windows::WindowsWorkspaceWindows;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::path::Path;
use std::rc::Rc;
use std::time::{Duration, Instant};
use std::sync::mpsc;

fn run() -> Result<(), String> {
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
    let drags = Rc::new(DragController::new(control.clone(), engine.clone(), Rc::new(WindowsPointerWatch), blocked_classes.clone()));
    registry.add_module(&WinDragModule { controller: drags.clone() })?;
    let space_windows = Rc::new(WindowsWorkspaceWindows::default());
    let switcher = Rc::new(RefCell::new(Switcher::new(space_windows.clone())));
    let state_is_new = Rc::new(Cell::new(false));
    {
        let mut switcher = switcher.borrow_mut();
        let state_is_new = state_is_new.clone();
        switcher.on_changed = Some(Box::new(move || state_is_new.set(true)));
        switcher.on_log = Some(Box::new(|line| println!("workspaces: {line}")));
        // The programs of the window list AllWorkspaces are on all workspaces. The answer for each window is kept, so a switch reads no program names.
        let programs = programs_of_list(ini.get("BLOCKLISTS", "AllWorkspaces").unwrap_or_default());
        if !programs.is_empty() {
            let (windows, known) = (space_windows.clone(), RefCell::new(HashMap::<WindowId, bool>::new()));
            switcher.is_everywhere = Some(Box::new(move |root| {
                let mut known = known.borrow_mut();
                if known.len() > 1000 {
                    known.clear();
                }
                *known.entry(root).or_insert_with(|| programs.contains(&windows.app_of(root).split('|').next().unwrap_or_default().to_lowercase()))
            }));
        }
    }
    registry.add_module(&WorkspacesModule { switcher: switcher.clone(), control: control.clone(), blocked_classes: blocked_classes.clone() })?;
    registry.add_module(&TextLocaleModule { layouts: Rc::new(WindowsLayouts) })?;
    let mut runtime = Runtime::new(registry, engine.clone());
    let skipped = runtime.bind_config(&ini);
    println!("hotkeys: {} subscribed, {} skipped", runtime.bound_count(), skipped.len());
    for line in &skipped {
        println!("  skipped: {line}");
    }
    println!("{}", if live { "LIVE: hotkeys hold their keys back and run actions. Ctrl+C stops." } else { "OBSERVE: all keys reach the programs and no action runs. Ctrl+C stops." });

    let (sender, receiver) = mpsc::channel();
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
            InputMessage::Quit => break,
        };
        if let Err(problem) = result {
            eprintln!("{problem}");
        }
    }
    if live {
        // Every window comes back to the screen. The workspaces stay known for the next start.
        switcher.borrow_mut().show_all();
        save(&switcher);
    }
    Ok(())
}

fn main() {
    if let Err(problem) = run() {
        eprintln!("{problem}");
        std::process::exit(1);
    }
}
