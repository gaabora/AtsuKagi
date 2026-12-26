//! Workspaces: which window belongs to which of the eight workspaces, and the switch between them.
//! It follows `plugins/Workspaces/WorkspaceSwitcher.ahk`. A backend lists, hides, shows and focuses the windows through `WorkspaceWindows`.
//! Not here yet: closed windows that get their workspace back, layouts of monitor sets, focus events, requests, the state file, the overview and the dock.

use crate::action_text::Param;
use crate::actions::{Action, ActionResult, Invocation, Module};
use crate::window_actions::{target, window_param, WindowControl};
use crate::{Rect, WindowId};
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

pub const WORKSPACE_COUNT: u8 = 8;

/// One window of a program, as a backend reads it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SpaceWindow {
    pub id: WindowId,
    /// The window that owns it, or itself. A dialog follows its owner.
    pub root: WindowId,
    /// The frame that the user knows, also when the backend moved the window away.
    pub frame: Rect,
    pub minimized: bool,
    /// The backend found the window at the place of hidden windows.
    pub away: bool,
}

/// A window with its workspace.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Placed {
    pub window: SpaceWindow,
    pub workspace: u8,
    /// The window is on all workspaces.
    pub everywhere: bool,
}

/// The windows of the desktop. Each operating system has its own.
pub trait WorkspaceWindows {
    /// The windows of programs, the top one first.
    fn list(&self) -> Vec<SpaceWindow>;
    fn exists(&self, id: WindowId) -> bool;
    fn root_of(&self, id: WindowId) -> WindowId;
    fn foreground(&self) -> Option<WindowId>;
    /// Moves the window out of every monitor. It keeps its size and its place in the stacking order.
    fn hide(&self, window: &SpaceWindow);
    /// Brings the window back to `window.frame`.
    fn show(&self, window: &SpaceWindow);
    /// None gives the focus to the desktop: keys must not go to a window that the user cannot see.
    fn focus(&self, id: Option<WindowId>);
}

pub struct Switcher {
    windows: Rc<dyn WorkspaceWindows>,
    active: u8,
    /// Root window to workspace. 0 means all workspaces.
    homes: HashMap<WindowId, u8>,
    /// A window that the switcher moved away, with the frame to return to.
    hidden: HashMap<WindowId, Rect>,
    last_focus: HashMap<u8, WindowId>,
}

fn clamp(workspace: u8) -> u8 {
    workspace.clamp(1, WORKSPACE_COUNT)
}

impl Switcher {
    pub fn new(windows: Rc<dyn WorkspaceWindows>) -> Switcher {
        Switcher { windows, active: 1, homes: HashMap::new(), hidden: HashMap::new(), last_focus: HashMap::new() }
    }

    pub fn active(&self) -> u8 {
        self.active
    }

    /// The workspace of a window, 0 for all workspaces, None when it is not known.
    pub fn workspace_of(&self, id: WindowId) -> Option<u8> {
        self.homes.get(&self.windows.root_of(id)).copied()
    }

    /// All windows, the top one first, each with its workspace. A window that is not known yet belongs to the active workspace.
    pub fn read(&mut self) -> Vec<Placed> {
        let windows = self.windows.clone();
        // The system can use the handle of a closed window again for a new one.
        self.homes.retain(|root, _| windows.exists(*root));
        self.hidden.retain(|id, _| windows.exists(*id));
        let mut list = Vec::new();
        for mut window in windows.list() {
            let home = *self.homes.entry(window.root).or_insert(self.active);
            if let Some(frame) = self.hidden.get(&window.id) {
                window.frame = *frame;
            }
            list.push(Placed { window, workspace: if home == 0 { self.active } else { home }, everywhere: home == 0 });
        }
        list
    }

    pub fn switch(&mut self, workspace: u8, focus: Option<WindowId>) {
        let workspace = clamp(workspace);
        self.remember_focus();
        // Read before the change: a window that just opened belongs to the workspace that the user leaves.
        let mut list = self.read();
        self.active = workspace;
        self.arrange(&mut list);
        let wanted = focus.or_else(|| self.last_focus.get(&workspace).copied());
        self.focus(&list, wanted);
    }

    /// Gives a window and its dialogs to a workspace.
    pub fn move_window(&mut self, id: WindowId, workspace: u8) {
        self.homes.insert(self.windows.root_of(id), clamp(workspace));
        let mut list = self.read();
        self.arrange(&mut list);
    }

    /// Gives a window and its dialogs a workspace without moving any window. The next switch or arrange puts them in place.
    pub fn set_home(&mut self, id: WindowId, workspace: u8) {
        self.homes.insert(self.windows.root_of(id), clamp(workspace));
    }

    /// On all workspaces, or only on the active one again.
    pub fn set_everywhere(&mut self, id: WindowId, everywhere: bool) {
        self.homes.insert(self.windows.root_of(id), if everywhere { 0 } else { self.active });
    }

    /// Brings every window back to the screen, for an exit.
    pub fn show_all(&mut self) {
        self.remember_focus();
        let list = self.read();
        for placed in &list {
            if self.hidden.contains_key(&placed.window.id) || placed.window.away {
                self.windows.show(&placed.window);
            }
        }
        self.hidden.clear();
        let wanted = self.last_focus.get(&self.active).copied();
        self.focus(&list, wanted);
    }

    fn remember_focus(&mut self) {
        if let Some(id) = self.windows.foreground() {
            if self.workspace_of(id) == Some(self.active) {
                self.last_focus.insert(self.active, id);
            }
        }
    }

    /// First show, then hide: the user never sees an empty desktop between them.
    fn arrange(&mut self, list: &mut [Placed]) {
        for placed in list.iter_mut() {
            // The list can be from before the switch.
            if placed.everywhere {
                placed.workspace = self.active;
            }
            let id = placed.window.id;
            if placed.workspace == self.active && (placed.window.away || self.hidden.contains_key(&id)) {
                self.windows.show(&placed.window);
                self.hidden.remove(&id);
            }
        }
        for placed in list.iter() {
            let id = placed.window.id;
            if placed.workspace != self.active && !placed.window.minimized && !(placed.window.away && self.hidden.contains_key(&id)) {
                self.hidden.insert(id, placed.window.frame);
                self.windows.hide(&placed.window);
            }
        }
    }

    /// The wanted window when it is on the active workspace, else the top one, else the desktop.
    fn focus(&self, list: &[Placed], wanted: Option<WindowId>) {
        let on_active = || list.iter().filter(|placed| placed.workspace == self.active);
        let target = on_active().find(|placed| Some(placed.window.id) == wanted).or_else(|| on_active().find(|placed| !placed.window.minimized));
        self.windows.focus(target.map(|placed| placed.window.id));
    }
}

pub struct WorkspacesModule {
    pub switcher: Rc<RefCell<Switcher>>,
    /// Finds the active window or the window under the pointer for the actions that move a window.
    pub control: Rc<dyn WindowControl>,
    pub blocked_classes: Vec<String>,
}

/// The workspace after or before this one. After 8 comes 1.
fn neighbor(workspace: u8, forward: bool) -> u8 {
    if forward {
        workspace % WORKSPACE_COUNT + 1
    } else {
        (workspace + WORKSPACE_COUNT - 2) % WORKSPACE_COUNT + 1
    }
}

fn number(invocation: &Invocation, name: &str, action: &str) -> Result<u8, String> {
    let text = invocation.text(name);
    text.trim().parse::<u8>().ok().filter(|number| (1..=WORKSPACE_COUNT).contains(number)).ok_or_else(|| format!("{action}: {name} must be from 1 to {WORKSPACE_COUNT}, not \"{text}\""))
}

impl WorkspacesModule {
    fn go(&self, name: &'static str, description: &'static str, params: Vec<Param>, choose: impl Fn(&Invocation, u8) -> Result<u8, String> + 'static) -> Action {
        let switcher = self.switcher.clone();
        Action {
            name,
            description,
            params,
            handler: Box::new(move |invocation| {
                let mut switcher = switcher.borrow_mut();
                let workspace = choose(invocation, switcher.active())?;
                if workspace == switcher.active() {
                    return Ok(false);
                }
                switcher.switch(workspace, None);
                Ok(true)
            }),
        }
    }

    /// An action that gives a window to a workspace. With `follow` the user goes there with the window.
    fn carry(&self, name: &'static str, description: &'static str, mut params: Vec<Param>, follow: bool, choose: impl Fn(&Invocation, u8) -> Result<u8, String> + 'static) -> Action {
        let (switcher, control, blocked_classes) = (self.switcher.clone(), self.control.clone(), self.blocked_classes.clone());
        params.push(window_param());
        Action {
            name,
            description,
            params,
            handler: Box::new(move |invocation| -> ActionResult {
                let Some(window) = target(control.as_ref(), &blocked_classes, invocation).map_err(|problem| format!("{name}: {problem}"))? else {
                    return Ok(false);
                };
                let mut switcher = switcher.borrow_mut();
                let workspace = choose(invocation, switcher.active())?;
                // Read first, so the window has its workspace before the move.
                switcher.read();
                if follow {
                    switcher.set_home(window, workspace);
                    switcher.switch(workspace, Some(window));
                } else {
                    switcher.move_window(window, workspace);
                }
                Ok(true)
            }),
        }
    }
}

impl Module for WorkspacesModule {
    fn id(&self) -> &'static str {
        "Workspaces"
    }

    fn actions(&self) -> Vec<Action> {
        // The Desktop names are the action names of the config from the time of the Windows virtual desktops. They work on the workspaces.
        vec![
            self.go("SwitchWorkspace", "Switch to a workspace. 1 is the top one, then clockwise to 8", vec![Param::optional("workspace", "1")], |invocation, _| number(invocation, "workspace", "SwitchWorkspace")),
            self.go("GoToDesktop", "Switch to a workspace by its number", vec![Param::required("desktopNumber")], |invocation, _| number(invocation, "desktopNumber", "GoToDesktop")),
            self.go("GoToNextDesktop", "Switch to the next workspace", vec![], |_, active| Ok(neighbor(active, true))),
            self.go("GoToPrevDesktop", "Switch to the workspace before this one", vec![], |_, active| Ok(neighbor(active, false))),
            self.carry("MoveWindowToDesktop", "Give the window to a workspace", vec![Param::required("desktopNumber")], false, |invocation, _| number(invocation, "desktopNumber", "MoveWindowToDesktop")),
            self.carry("GoWithWindowToDesktop", "Go to a workspace and take the window there", vec![Param::required("desktopNumber")], true, |invocation, _| number(invocation, "desktopNumber", "GoWithWindowToDesktop")),
            self.carry("GoWithWindowToNextDesktop", "Go to the next workspace and take the window there", vec![], true, |_, active| Ok(neighbor(active, true))),
            self.carry("GoWithWindowToPrevDesktop", "Go to the workspace before this one and take the window there", vec![], true, |_, active| Ok(neighbor(active, false))),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::actions::{ActionRegistry, Trigger};

    #[derive(Default)]
    struct FakeDesktop {
        /// The top window first.
        windows: RefCell<Vec<SpaceWindow>>,
        foreground: RefCell<Option<WindowId>>,
        done: RefCell<Vec<String>>,
    }

    impl FakeDesktop {
        fn open(&self, id: WindowId, root: WindowId) {
            self.windows.borrow_mut().insert(0, SpaceWindow { id, root, frame: Rect { left: id as i32 * 10, top: 0, width: 100, height: 100 }, minimized: false, away: false });
            *self.foreground.borrow_mut() = Some(id);
        }
        fn set_away(&self, id: WindowId, away: bool) {
            self.windows.borrow_mut().iter_mut().filter(|window| window.id == id).for_each(|window| window.away = away);
        }
        fn take_done(&self) -> Vec<String> {
            std::mem::take(&mut *self.done.borrow_mut())
        }
    }

    impl WorkspaceWindows for FakeDesktop {
        fn list(&self) -> Vec<SpaceWindow> {
            self.windows.borrow().clone()
        }
        fn exists(&self, id: WindowId) -> bool {
            self.windows.borrow().iter().any(|window| window.id == id)
        }
        fn root_of(&self, id: WindowId) -> WindowId {
            self.windows.borrow().iter().find(|window| window.id == id).map_or(id, |window| window.root)
        }
        fn foreground(&self) -> Option<WindowId> {
            *self.foreground.borrow()
        }
        fn hide(&self, window: &SpaceWindow) {
            self.set_away(window.id, true);
            self.done.borrow_mut().push(format!("hide {}", window.id));
        }
        fn show(&self, window: &SpaceWindow) {
            self.set_away(window.id, false);
            self.done.borrow_mut().push(format!("show {} at {}", window.id, window.frame.left));
        }
        fn focus(&self, id: Option<WindowId>) {
            *self.foreground.borrow_mut() = id;
            self.done.borrow_mut().push(format!("focus {id:?}"));
        }
    }

    /// The window control of the tests: the active window is the foreground one, and the pointer is on window 1.
    struct Pointer {
        desktop: Rc<FakeDesktop>,
    }

    impl WindowControl for Pointer {
        fn active(&self) -> Option<WindowId> {
            *self.desktop.foreground.borrow()
        }
        fn under_cursor(&self) -> Option<WindowId> {
            Some(1)
        }
        fn class_name(&self, _id: WindowId) -> String {
            "Editor".to_string()
        }
        fn is_maximized(&self, _id: WindowId) -> bool {
            false
        }
        fn is_topmost(&self, _id: WindowId) -> bool {
            false
        }
        fn minimize(&self, _id: WindowId) -> Result<(), String> {
            Ok(())
        }
        fn maximize(&self, _id: WindowId) -> Result<(), String> {
            Ok(())
        }
        fn restore(&self, _id: WindowId) -> Result<(), String> {
            Ok(())
        }
        fn close(&self, _id: WindowId) -> Result<(), String> {
            Ok(())
        }
        fn set_topmost(&self, _id: WindowId, _topmost: bool) -> Result<(), String> {
            Ok(())
        }
        fn opacity(&self, _id: WindowId) -> Option<u8> {
            None
        }
        fn set_opacity(&self, _id: WindowId, _opacity: Option<u8>) -> Result<(), String> {
            Ok(())
        }
        fn has_caption(&self, _id: WindowId) -> bool {
            true
        }
        fn set_caption(&self, _id: WindowId, _caption: bool) -> Result<(), String> {
            Ok(())
        }
        fn has_size_border(&self, _id: WindowId) -> bool {
            true
        }
        fn set_size_border(&self, _id: WindowId, _size_border: bool) -> Result<(), String> {
            Ok(())
        }
        fn pointer_below_top(&self, _id: WindowId) -> Option<i32> {
            None
        }
        fn pointer(&self) -> Option<(i32, i32)> {
            None
        }
        fn frame(&self, _id: WindowId) -> Option<Rect> {
            None
        }
        fn normal_frame(&self, _id: WindowId) -> Option<Rect> {
            None
        }
        fn set_frame(&self, _id: WindowId, _frame: Rect) -> Result<(), String> {
            Ok(())
        }
        fn min_size(&self, _id: WindowId) -> (i32, i32) {
            (0, 0)
        }
    }

    fn scene() -> (Rc<FakeDesktop>, Switcher) {
        let desktop = Rc::new(FakeDesktop::default());
        let switcher = Switcher::new(desktop.clone());
        (desktop, switcher)
    }

    #[test]
    fn a_switch_hides_the_old_windows_and_shows_and_focuses_the_new_ones() {
        let (desktop, mut switcher) = scene();
        desktop.open(1, 1);
        desktop.open(2, 2);
        switcher.switch(2, None);
        assert_eq!(desktop.take_done(), ["hide 2", "hide 1", "focus None"], "an empty workspace gives the focus to the desktop");
        desktop.open(3, 3);
        switcher.switch(1, None);
        assert_eq!(desktop.take_done(), ["show 2 at 20", "show 1 at 10", "hide 3", "focus Some(2)"], "first show, then hide; the last active window gets the focus");
        switcher.switch(2, None);
        assert_eq!(desktop.take_done(), ["show 3 at 30", "hide 2", "hide 1", "focus Some(3)"]);
        assert_eq!((switcher.workspace_of(1), switcher.workspace_of(3), switcher.workspace_of(9)), (Some(1), Some(2), None));
    }

    #[test]
    fn a_dialog_follows_its_owner_and_a_window_on_all_workspaces_stays() {
        let (desktop, mut switcher) = scene();
        desktop.open(1, 1);
        desktop.open(11, 1);
        desktop.open(5, 5);
        switcher.read();
        switcher.set_everywhere(5, true);
        switcher.move_window(11, 3);
        assert_eq!(desktop.take_done(), ["hide 11", "hide 1"], "the dialog takes its owner with it");
        switcher.switch(3, None);
        assert_eq!(desktop.take_done(), ["show 11 at 110", "show 1 at 10", "focus Some(5)"], "the window on all workspaces was never hidden and is the top one");
        switcher.set_everywhere(5, false);
        switcher.switch(1, None);
        assert_eq!(desktop.take_done(), ["hide 5", "hide 11", "hide 1", "focus None"]);
    }

    #[test]
    fn closed_windows_are_forgotten_and_the_exit_brings_all_windows_back() {
        let (desktop, mut switcher) = scene();
        desktop.open(1, 1);
        desktop.open(2, 2);
        switcher.switch(4, None);
        desktop.windows.borrow_mut().retain(|window| window.id != 2);
        desktop.take_done();
        switcher.show_all();
        assert_eq!(desktop.take_done(), ["show 1 at 10", "focus None"]);
        assert_eq!(switcher.workspace_of(2), None);
        assert_eq!(switcher.workspace_of(1), Some(1), "the workspaces stay known");
    }

    #[test]
    fn the_action_switches_and_checks_its_number() {
        let (desktop, switcher) = scene();
        desktop.open(1, 1);
        let switcher = Rc::new(RefCell::new(switcher));
        let mut registry = ActionRegistry::default();
        registry.add_module(&WorkspacesModule { switcher: switcher.clone(), control: Rc::new(Pointer { desktop: desktop.clone() }), blocked_classes: Vec::new() }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!(run("SwitchWorkspace(1)"), Ok(false), "the active workspace needs no switch");
        assert_eq!(run("SwitchWorkspace(workspace=7)"), Ok(true));
        assert_eq!(switcher.borrow().active(), 7);
        assert!(run("SwitchWorkspace(9)").unwrap_err().contains("from 1 to 8"));
    }

    #[test]
    fn the_old_desktop_names_work_on_the_workspaces() {
        let (desktop, switcher) = scene();
        desktop.open(1, 1);
        desktop.open(2, 2);
        let switcher = Rc::new(RefCell::new(switcher));
        let mut registry = ActionRegistry::default();
        registry.add_module(&WorkspacesModule { switcher: switcher.clone(), control: Rc::new(Pointer { desktop: desktop.clone() }), blocked_classes: Vec::new() }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!(run("GoToPrevDesktop"), Ok(true));
        assert_eq!(switcher.borrow().active(), 8, "before 1 comes 8");
        assert_eq!(run("GoToNextDesktop"), Ok(true));
        assert_eq!(run("GoToDesktop(1)"), Ok(false));
        desktop.take_done();

        assert_eq!(run("MoveWindowToDesktop(3)"), Ok(true));
        assert_eq!(desktop.take_done(), ["hide 2"], "the active window goes and the user stays");
        assert_eq!(run("GoWithWindowToNextDesktop(window=cursor)"), Ok(true));
        assert_eq!(switcher.borrow().active(), 2);
        assert_eq!(desktop.take_done(), ["focus Some(1)"], "the window stays on the screen and keeps the focus");
        assert_eq!(switcher.borrow().workspace_of(1), Some(2));
        assert!(run("MoveWindowToDesktop(0)").unwrap_err().contains("from 1 to 8"));
    }
}
