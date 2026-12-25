//! The window actions of the Window Manager module: minimize, maximize, close and always on top.
//! The module chooses and checks the window. A backend does the change through `WindowControl`.

use crate::action_text::Param;
use crate::actions::{Action, ActionResult, Invocation, Module};
use crate::WindowId;
use std::rc::Rc;

/// Reads and changes one window. Each operating system has its own control.
pub trait WindowControl {
    fn active(&self) -> Option<WindowId>;
    /// The top-level window under the pointer.
    fn under_cursor(&self) -> Option<WindowId>;
    /// The class name of the window. Lists of windows that must not change use it.
    fn class_name(&self, id: WindowId) -> String;
    fn is_maximized(&self, id: WindowId) -> bool;
    fn is_topmost(&self, id: WindowId) -> bool;
    fn minimize(&self, id: WindowId) -> Result<(), String>;
    fn maximize(&self, id: WindowId) -> Result<(), String>;
    fn restore(&self, id: WindowId) -> Result<(), String>;
    fn close(&self, id: WindowId) -> Result<(), String>;
    fn set_topmost(&self, id: WindowId, topmost: bool) -> Result<(), String>;
}

/// The parameter of actions that change one window: `active` (the default) or `cursor`.
pub fn window_param() -> Param {
    Param::optional("window", "active")
}

/// The class names of `[GENERAL] BlocklistGlobalWindowClasses`, divided by spaces or commas.
pub fn parse_classes(text: &str) -> Vec<String> {
    text.split([' ', ',', '\t']).filter(|name| !name.is_empty()).map(str::to_string).collect()
}

pub struct WindowManagerModule {
    pub control: Rc<dyn WindowControl>,
    /// Windows of these classes never change, for example the desktop and the taskbar.
    pub blocked_classes: Vec<String>,
}

/// Finds the window of an action. Ok(None) means that there is nothing to do: no window, or a window that must not change.
fn target(control: &dyn WindowControl, blocked_classes: &[String], invocation: &Invocation) -> Result<Option<WindowId>, String> {
    let choice = invocation.text("window");
    let window = match choice.to_ascii_lowercase().as_str() {
        "active" => control.active(),
        "cursor" => control.under_cursor(),
        _ => return Err(format!("window must be active or cursor, not \"{choice}\"")),
    };
    Ok(window.filter(|id| {
        let class = control.class_name(*id);
        !blocked_classes.iter().any(|blocked| blocked.eq_ignore_ascii_case(&class))
    }))
}

impl WindowManagerModule {
    /// Makes an action that runs `change` on the chosen window and answers true when it ran.
    fn action(&self, name: &'static str, description: &'static str, mut params: Vec<Param>, change: impl Fn(&dyn WindowControl, WindowId) -> ActionResult + 'static) -> Action {
        let control = self.control.clone();
        let blocked_classes = self.blocked_classes.clone();
        params.push(window_param());
        Action {
            name,
            description,
            params,
            handler: Box::new(move |invocation| match target(control.as_ref(), &blocked_classes, invocation).map_err(|problem| format!("{name}: {problem}"))? {
                Some(window) => change(control.as_ref(), window),
                None => Ok(false),
            }),
        }
    }
}

impl Module for WindowManagerModule {
    fn id(&self) -> &'static str {
        "WindowManager"
    }

    fn actions(&self) -> Vec<Action> {
        vec![
            self.action("MinimizeWindow", "Minimize the window", vec![], |control, window| control.minimize(window).map(|()| true)),
            self.action("CloseWindow", "Ask the window to close", vec![], |control, window| control.close(window).map(|()| true)),
            self.action("ToggleWindowMaximized", "Maximize the window, or restore a maximized window", vec![], |control, window| {
                if control.is_maximized(window) {
                    control.restore(window).map(|()| true)
                } else {
                    control.maximize(window).map(|()| true)
                }
            }),
            // BorderColor keeps its place before window, as in the config of the AutoHotkey version. The core draws no border yet.
            self.action("ToggleWindowOnTop", "Keep the window above the other windows, or stop that. A maximized window is refused", vec![Param::optional("BorderColor", "-1")], |control, window| {
                if control.is_topmost(window) {
                    return control.set_topmost(window, false).map(|()| true);
                }
                if control.is_maximized(window) {
                    return Ok(false);
                }
                control.set_topmost(window, true).map(|()| true)
            }),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::actions::{ActionRegistry, Trigger};
    use std::cell::RefCell;

    #[derive(Default)]
    struct FakeDesktop {
        active: Option<WindowId>,
        under_cursor: Option<WindowId>,
        maximized: RefCell<Vec<WindowId>>,
        topmost: RefCell<Vec<WindowId>>,
        taskbar: Option<WindowId>,
        done: RefCell<Vec<String>>,
    }

    impl FakeDesktop {
        fn note(&self, text: String) -> Result<(), String> {
            self.done.borrow_mut().push(text);
            Ok(())
        }
    }

    impl WindowControl for FakeDesktop {
        fn active(&self) -> Option<WindowId> {
            self.active
        }
        fn under_cursor(&self) -> Option<WindowId> {
            self.under_cursor
        }
        fn class_name(&self, id: WindowId) -> String {
            if Some(id) == self.taskbar { "Shell_TrayWnd" } else { "Editor" }.to_string()
        }
        fn is_maximized(&self, id: WindowId) -> bool {
            self.maximized.borrow().contains(&id)
        }
        fn is_topmost(&self, id: WindowId) -> bool {
            self.topmost.borrow().contains(&id)
        }
        fn minimize(&self, id: WindowId) -> Result<(), String> {
            self.note(format!("minimize {id}"))
        }
        fn maximize(&self, id: WindowId) -> Result<(), String> {
            self.maximized.borrow_mut().push(id);
            self.note(format!("maximize {id}"))
        }
        fn restore(&self, id: WindowId) -> Result<(), String> {
            self.maximized.borrow_mut().retain(|known| *known != id);
            self.note(format!("restore {id}"))
        }
        fn close(&self, id: WindowId) -> Result<(), String> {
            self.note(format!("close {id}"))
        }
        fn set_topmost(&self, id: WindowId, topmost: bool) -> Result<(), String> {
            self.topmost.borrow_mut().retain(|known| *known != id);
            if topmost {
                self.topmost.borrow_mut().push(id);
            }
            self.note(format!("topmost {id} {topmost}"))
        }
    }

    fn registry(desktop: FakeDesktop) -> (ActionRegistry, Rc<FakeDesktop>) {
        let desktop = Rc::new(desktop);
        let mut registry = ActionRegistry::default();
        registry.add_module(&WindowManagerModule { control: desktop.clone(), blocked_classes: parse_classes("WorkerW Progman, Shell_TrayWnd") }).unwrap();
        (registry, desktop)
    }

    fn run(registry: &ActionRegistry, text: &str) -> ActionResult {
        registry.run(text, &Trigger::default())
    }

    #[test]
    fn an_action_takes_the_active_window_or_the_window_under_the_cursor() {
        let (registry, desktop) = registry(FakeDesktop { active: Some(1), under_cursor: Some(2), ..FakeDesktop::default() });
        assert_eq!(run(&registry, "MinimizeWindow"), Ok(true));
        assert_eq!(run(&registry, "MinimizeWindow(window=cursor)"), Ok(true));
        assert_eq!(run(&registry, "CloseWindow(cursor)"), Ok(true));
        assert_eq!(*desktop.done.borrow(), ["minimize 1", "minimize 2", "close 2"]);
        assert!(run(&registry, "CloseWindow(window=all)").unwrap_err().starts_with("CloseWindow: window must be"));
    }

    #[test]
    fn nothing_happens_without_a_window_or_on_a_blocked_class() {
        let (registry, desktop) = registry(FakeDesktop { active: Some(7), taskbar: Some(7), ..FakeDesktop::default() });
        assert_eq!(run(&registry, "CloseWindow"), Ok(false), "the taskbar must not close");
        assert_eq!(run(&registry, "MinimizeWindow(window=cursor)"), Ok(false), "no window is under the cursor");
        assert!(desktop.done.borrow().is_empty());
    }

    #[test]
    fn maximize_toggles() {
        let (registry, desktop) = registry(FakeDesktop { active: Some(1), ..FakeDesktop::default() });
        assert_eq!(run(&registry, "ToggleWindowMaximized"), Ok(true));
        assert_eq!(run(&registry, "ToggleWindowMaximized"), Ok(true));
        assert_eq!(*desktop.done.borrow(), ["maximize 1", "restore 1"]);
    }

    #[test]
    fn on_top_is_refused_for_a_maximized_window_but_can_always_end() {
        let (registry, desktop) = registry(FakeDesktop { active: Some(1), ..FakeDesktop::default() });
        assert_eq!(run(&registry, "ToggleWindowOnTop"), Ok(true));
        desktop.maximized.borrow_mut().push(1);
        assert_eq!(run(&registry, "ToggleWindowOnTop(0xFF7B52, active)"), Ok(true), "an on-top window can leave this state");
        assert_eq!(run(&registry, "ToggleWindowOnTop"), Ok(false), "a maximized window does not go on top");
        assert_eq!(*desktop.done.borrow(), ["topmost 1 true", "topmost 1 false"]);
    }
}
