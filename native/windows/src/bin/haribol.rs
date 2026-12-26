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
use std::rc::Rc;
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
    registry.add_module(&TextLocaleModule { layouts: Rc::new(WindowsLayouts) })?;
    let mut runtime = Runtime::new(registry, engine.clone());
    let skipped = runtime.bind_config(&ini);
    println!("hotkeys: {} subscribed, {} skipped", runtime.bound_count(), skipped.len());
    for line in &skipped {
        println!("  skipped: {line}");
    }
    println!("{}", if live { "LIVE: hotkeys hold their keys back and run actions. Ctrl+C stops." } else { "OBSERVE: all keys reach the programs and no action runs. Ctrl+C stops." });

    let (sender, receiver) = mpsc::channel();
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
                runtime.fire(id).unwrap_or(Ok(false)).map(|_| ()).map_err(|problem| format!("{} = {}: {problem}", bound.hotkey_text, bound.action_text))
            }
            InputMessage::Mask => send_mask(),
            InputMessage::Replay(key) => tap_key(key),
            InputMessage::Pointer(x, y) => drags.on_pointer((x, y)),
            InputMessage::CaptureEnded(cancelled) => drags.finish(cancelled),
        };
        if let Err(problem) = result {
            eprintln!("{problem}");
        }
    }
    Ok(())
}

fn main() {
    if let Err(problem) = run() {
        eprintln!("{problem}");
        std::process::exit(1);
    }
}
