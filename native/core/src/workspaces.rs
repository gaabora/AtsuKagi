//! Workspaces: which window belongs to which of the eight workspaces, and the switch between them.
//! It follows `plugins/Workspaces/WorkspaceSwitcher.ahk`. A backend lists, hides, shows and focuses the windows through `WorkspaceWindows`.
//! The window rules of the user are in `window_patterns.rs`; the program gives them to the switcher as `is_everywhere`, `is_ignored` and `rule_of`.

use crate::action_text::Param;
use crate::actions::{Action, ActionResult, Invocation, Module};
use crate::window_actions::{target, window_param, BlockedClasses, WindowControl};
use crate::window_patterns::FocusRule;
use crate::{Rect, WindowId};
use std::cell::RefCell;
use std::collections::HashMap;
use std::collections::HashSet;
use std::rc::Rc;

pub const WORKSPACE_COUNT: u8 = 8;
/// How many closed windows keep their workspace for a new start of their program. After a reboot all windows are closed ones.
const GONE_COUNT: usize = 100;
/// The score of a title that is the same as the old one. Shared words count less.
const SAME_TITLE: u32 = 1000;
/// How long a guessed old window can still change by a new title of its window.
const GUESS_MS: u64 = 30_000;

/// One window of a program, as a backend reads it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SpaceWindow {
    pub id: WindowId,
    /// The window that owns it, or itself. A dialog follows its owner.
    pub root: WindowId,
    /// The frame that the user knows, also when the backend moved the window away.
    pub frame: Rect,
    pub minimized: bool,
    pub maximized: bool,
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

/// One monitor with its work area: the part without the taskbar.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Monitor {
    pub name: String,
    /// The whole rectangle as text. It is a part of the name of a set of monitors.
    pub bounds: String,
    pub work_area: Rect,
    pub primary: bool,
}

/// The place of a window in shares of the work area of its monitor.
#[derive(Clone, Debug, PartialEq)]
pub struct Share {
    pub monitor: String,
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

/// The name and the color (RRGGBB) that the user gave a workspace. Both can be empty.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Look {
    pub name: String,
    pub color: String,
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
    /// Brings the window back to `window.frame`. With `wait` the call returns after the move.
    fn show(&self, window: &SpaceWindow, wait: bool);
    /// None gives the focus to the desktop: keys must not go to a window that the user cannot see.
    fn focus(&self, id: Option<WindowId>);
    /// Above the other windows, without a focus change.
    fn raise(&self, id: WindowId);
    /// A new place and size for a window on the screen.
    fn place(&self, id: WindowId, frame: Rect);
    /// The taskbar, the tray, the start menu and the window switcher of the system. They are on all workspaces.
    fn is_shell(&self, id: WindowId) -> bool;
    /// A window that its program shows and hides itself, such as the box of a launcher. It belongs to no workspace.
    fn is_launcher(&self, root: WindowId) -> bool;
    /// Visible, not minimized and not cloaked.
    fn is_shown(&self, id: WindowId) -> bool;
    /// The name of the program file and the window class, divided by `|`. They stay the same when the program starts again. Empty for a closed window.
    fn app_of(&self, id: WindowId) -> String;
    /// One line. Empty for a closed window.
    fn title_of(&self, id: WindowId) -> String;
    /// 0 for a closed window.
    fn process_of(&self, id: WindowId) -> u32;
    /// The processes that started this one, the nearest first, without the shell of the system and without Haribol: a program from the start menu, the taskbar or the dock was started by no workspace. See `ancestors`.
    fn parents_of(&self, _process_id: u32) -> Vec<u32> {
        Vec::new()
    }
    fn monitors(&self) -> Vec<Monitor>;
    /// A hotkey of Haribol ran less than a second ago: a window that gets the focus now is a choice of the user.
    fn recent_hotkey(&self) -> bool;
    /// The pointer is on a taskbar: a window that gets the focus now was clicked there.
    fn pointer_on_taskbar(&self) -> bool;
    /// The user just clicked in this window, or holds Alt or Win for a shortcut of the system: the window did not take the focus by itself.
    fn is_wanted(&self, _id: WindowId) -> bool {
        false
    }
    /// Milliseconds from any fixed start.
    fn now_ms(&self) -> u64;
}

struct AppInfo {
    app: String,
    process_id: u32,
    /// The title at the last save. A closed window has no title any more.
    title: String,
}

/// A closed window that can give its workspace and place to a new window of its program.
#[derive(Clone, Debug, PartialEq)]
struct Gone {
    app: String,
    process_id: u32,
    workspace: u8,
    share: Option<Share>,
    title: String,
    /// It came from the state file: Haribol started again, or the computer did.
    restored: bool,
}

/// A new window that got a closed window without the same title.
struct Guess {
    gone: Gone,
    at: u64,
    title: String,
}

/// Gets one line of text for the log.
pub type LogSink = Box<dyn Fn(&str)>;

pub struct Switcher {
    windows: Rc<dyn WorkspaceWindows>,
    active: u8,
    /// Root window to workspace. 0 means all workspaces.
    homes: HashMap<WindowId, u8>,
    apps: HashMap<WindowId, AppInfo>,
    /// The oldest first.
    gone: Vec<Gone>,
    guesses: HashMap<WindowId, Guess>,
    /// The processes that already got a closed window back.
    restarted: HashSet<u32>,
    /// A window that the switcher moved away, with the frame to return to.
    hidden: HashMap<WindowId, Rect>,
    last_focus: HashMap<u8, WindowId>,
    looks: HashMap<u8, Look>,
    /// Set of monitors to the place of each window there.
    layouts: HashMap<String, HashMap<WindowId, Share>>,
    /// The set of monitors of the last snapshot.
    monitors_key: String,
    foreground: Option<WindowId>,
    /// The window that had the focus before the taskbar or the window switcher got it.
    before_shell: Option<WindowId>,
    /// Called after each change that the state file or a view must know.
    pub on_changed: Option<Box<dyn Fn()>>,
    /// Called with a window and its workspace when that window took the focus by itself. Without it the user goes to that workspace.
    pub on_request: Option<Box<dyn Fn(WindowId, u8)>>,
    /// Called with one line of text about a window that got the workspace of a closed window.
    pub on_log: Option<LogSink>,
    /// True for a root window of a program that the user wants on all workspaces.
    pub is_everywhere: Option<Box<dyn Fn(WindowId) -> bool>>,
    /// True for a root window that no workspace manages (the window list `NotManaged`): it is never hidden or moved.
    pub is_ignored: Option<Box<dyn Fn(WindowId) -> bool>>,
    /// The workspace of a window rule of the user (the lists `OnWorkspace1` to `OnWorkspace8`), or 0. True reads the window again after its title changed.
    pub rule_of: Option<Box<dyn Fn(WindowId, bool) -> u8>>,
    /// The focus rule of the user (the lists `NeverTakesFocus` and `MayTakeFocus`) for a window. True: the user already works in the program of the window.
    pub focus_rule: Option<Box<dyn Fn(WindowId, bool) -> FocusRule>>,
    /// Called with a window that did not get the focus, at its first try in `DENIAL_MS`.
    pub on_denied: Option<Box<dyn Fn(WindowId)>>,
    /// The windows that did not get the focus lately, and when.
    denials: Vec<(WindowId, u64)>,
    /// A new root window without a rule, and when it came: its title can bring a rule, once.
    rule_wait: HashMap<WindowId, u64>,
}

/// A program can take the focus again and again. After so many tries in this time it keeps the focus, so the two programs do not fight.
const DENIAL_MS: u64 = 10_000;
const MOST_DENIALS: usize = 5;

fn clamp(workspace: u8) -> u8 {
    workspace.clamp(1, WORKSPACE_COUNT)
}

/// The words of a title: two or more letters, digits, `_`, `.` or `!`, in lower case.
fn words_of(title: &str) -> Vec<String> {
    title.split(|sign: char| !(sign.is_alphanumeric() || matches!(sign, '_' | '.' | '!'))).filter(|word| word.chars().count() >= 2).map(str::to_lowercase).collect()
}

/// How similar two titles are: SAME_TITLE for the same title, else the number of words they share. An editor shows the folder and the file, and the file can change.
pub fn title_score(title: &str, old_title: &str) -> u32 {
    if title.is_empty() || old_title.is_empty() {
        return 0;
    }
    if title == old_title {
        return SAME_TITLE;
    }
    let mut old_words: HashSet<String> = words_of(old_title).into_iter().collect();
    words_of(title).iter().filter(|word| old_words.remove(*word)).count() as u32
}

/// The program files of a window list text such as `exe:Flow.Launcher.exe, exe:Notes.exe`, in lower case. Other kinds of entries are not supported yet and are left out.
pub fn programs_of_list(text: &str) -> Vec<String> {
    text.split(',').filter_map(|entry| entry.trim().strip_prefix("exe:")).map(|name| name.trim().to_lowercase()).filter(|name| !name.is_empty()).collect()
}

/// The name of a set of monitors.
pub fn monitors_key(monitors: &[Monitor]) -> String {
    let mut parts: Vec<String> = monitors.iter().map(|monitor| format!("{}={}", monitor.name, monitor.bounds)).collect();
    parts.sort();
    parts.join(";")
}

fn has_center(monitor: &Monitor, frame: &Rect) -> bool {
    let (center_x, center_y, area) = (frame.left + frame.width / 2, frame.top + frame.height / 2, monitor.work_area);
    center_x >= area.left && center_x < area.left + area.width && center_y >= area.top && center_y < area.top + area.height
}

pub fn is_on_monitor(frame: &Rect, monitors: &[Monitor]) -> bool {
    monitors.iter().any(|monitor| has_center(monitor, frame))
}

/// The monitor with this name, or without a name the monitor with the middle of the frame. Else the primary one.
fn monitor_of<'a>(frame: &Rect, monitors: &'a [Monitor], name: &str) -> Option<&'a Monitor> {
    let found = monitors.iter().find(|monitor| if name.is_empty() { has_center(monitor, frame) } else { monitor.name == name });
    found.or_else(|| monitors.iter().find(|monitor| monitor.primary)).or(monitors.first())
}

fn round5(value: f64) -> f64 {
    (value * 100_000.0).round() / 100_000.0
}

pub fn share_of(frame: &Rect, monitors: &[Monitor]) -> Option<Share> {
    let monitor = monitor_of(frame, monitors, "")?;
    let (area, width, height) = (monitor.work_area, f64::from(monitor.work_area.width.max(1)), f64::from(monitor.work_area.height.max(1)));
    Some(Share { monitor: monitor.name.clone(), left: round5(f64::from(frame.left - area.left) / width), top: round5(f64::from(frame.top - area.top) / height), width: round5(f64::from(frame.width) / width), height: round5(f64::from(frame.height) / height) })
}

/// The frame stays inside the work area, except the invisible resize border of Windows (up to 8 px on each side).
pub fn frame_of(share: &Share, monitors: &[Monitor]) -> Option<Rect> {
    let area = monitor_of(&Rect { left: 0, top: 0, width: 0, height: 0 }, monitors, &share.monitor)?.work_area;
    let width = ((share.width * f64::from(area.width)).round() as i32).min(area.width + 16);
    let height = ((share.height * f64::from(area.height)).round() as i32).min(area.height + 16);
    let left = (area.left + (share.left * f64::from(area.width)).round() as i32).min(area.left + area.width - width + 8).max(area.left - 8);
    let top = (area.top + (share.top * f64::from(area.height)).round() as i32).min(area.top + area.height - height + 8).max(area.top - 8);
    Some(Rect { left, top, width, height })
}

fn share_text(share: Option<&Share>) -> String {
    share.map_or("||||".to_string(), |share| format!("{}|{:.5}|{:.5}|{:.5}|{:.5}", share.monitor, share.left, share.top, share.width, share.height))
}

/// Five parts of a state line: the monitor and four numbers. An empty monitor means no place.
fn share_from(parts: &[&str]) -> Option<Share> {
    let number = |place: usize| parts.get(place)?.parse::<f64>().ok();
    let monitor = parts.first().filter(|name| !name.is_empty())?;
    Some(Share { monitor: monitor.to_string(), left: number(1)?, top: number(2)?, width: number(3)?, height: number(4)? })
}

/// A closed window from a state line: at `first` the program and the class, then five parts of the place, then the title, which can have `|`.
fn gone_from(workspace: &str, process_id: &str, parts: &[&str], first: usize) -> Option<Gone> {
    let app = format!("{}|{}", parts.get(first)?, parts.get(first + 1)?);
    let share = parts.get(first + 2..first + 7).and_then(share_from);
    let title = parts.get(first + 7..).map(|rest| rest.join("|")).unwrap_or_default();
    Some(Gone { app, process_id: process_id.parse().ok()?, workspace: workspace.parse::<u8>().ok()?.min(WORKSPACE_COUNT), share, title, restored: true })
}

impl Switcher {
    pub fn new(windows: Rc<dyn WorkspaceWindows>) -> Switcher {
        Switcher {
            windows,
            active: 1,
            homes: HashMap::new(),
            apps: HashMap::new(),
            gone: Vec::new(),
            guesses: HashMap::new(),
            restarted: HashSet::new(),
            hidden: HashMap::new(),
            last_focus: HashMap::new(),
            looks: HashMap::new(),
            layouts: HashMap::new(),
            monitors_key: String::new(),
            foreground: None,
            before_shell: None,
            on_changed: None,
            on_request: None,
            on_log: None,
            is_everywhere: None,
            is_ignored: None,
            rule_of: None,
            focus_rule: None,
            on_denied: None,
            denials: Vec::new(),
            rule_wait: HashMap::new(),
        }
    }

    pub fn active(&self) -> u8 {
        self.active
    }

    /// The workspace of a window, 0 for all workspaces, None when it is not known.
    pub fn workspace_of(&self, id: WindowId) -> Option<u8> {
        self.homes.get(&self.windows.root_of(id)).copied()
    }

    /// The window that was active when the user left the workspace.
    pub fn last_focus_of(&self, workspace: u8) -> Option<WindowId> {
        self.last_focus.get(&workspace).copied()
    }

    pub fn look_of(&self, workspace: u8) -> Look {
        self.looks.get(&workspace).cloned().unwrap_or_default()
    }

    pub fn set_look(&mut self, workspace: u8, name: &str, color: &str) {
        let name = name.replace(['|', '\r', '\n'], " ").trim().to_string();
        self.looks.insert(workspace, Look { name, color: color.to_string() });
        self.changed();
    }

    fn changed(&self) {
        if let Some(on_changed) = &self.on_changed {
            on_changed();
        }
    }

    fn log(&self, text: &str) {
        if let Some(on_log) = &self.on_log {
            on_log(text);
        }
    }

    /// All windows, the top one first, each with its workspace and the frame the user knows. A window that is not known yet belongs to the active workspace.
    pub fn read(&mut self) -> Vec<Placed> {
        let windows = self.windows.clone();
        self.forget_closed_homes();
        // The system can use the handle of a closed window again for a new one.
        self.hidden.retain(|id, _| windows.exists(*id));
        let mut list = Vec::new();
        for mut window in windows.list() {
            if self.is_ignored.as_ref().is_some_and(|is_ignored| is_ignored(window.root)) {
                // A new rule took the window out of the workspaces while it was away: it comes back to the screen.
                if let Some(frame) = self.hidden.remove(&window.id) {
                    window.frame = frame;
                    windows.show(&window, false);
                }
                continue;
            }
            if self.homes.get(&window.root) != Some(&0) && self.is_everywhere.as_ref().is_some_and(|is_everywhere| is_everywhere(window.root)) {
                self.homes.insert(window.root, 0);
            }
            let home = self.home_of(window.root);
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
        self.arrange_list(&mut list);
        let wanted = focus.or_else(|| self.last_focus_of(workspace));
        self.focus(&list, wanted);
        self.changed();
    }

    /// Gives a window and its dialogs to a workspace. With a frame, the window also gets that place there.
    pub fn move_window(&mut self, id: WindowId, workspace: u8, frame: Option<Rect>) {
        self.set_home(id, workspace);
        if let Some(frame) = frame {
            self.hidden.insert(id, frame);
        }
        self.arrange();
        self.changed();
    }

    /// Gives a window and its dialogs a workspace without moving any window. The next switch or arrange puts them in place.
    pub fn set_home(&mut self, id: WindowId, workspace: u8) {
        let root = self.windows.root_of(id);
        self.homes.insert(root, clamp(workspace));
        self.guesses.remove(&root);
        self.rule_wait.remove(&root);
    }

    /// On all workspaces, or only on the active one again.
    pub fn set_everywhere(&mut self, id: WindowId, everywhere: bool) {
        let root = self.windows.root_of(id);
        self.homes.insert(root, if everywhere { 0 } else { self.active });
        self.guesses.remove(&root);
        self.changed();
    }

    /// A window got another frame from the system, for example when it was maximized. Forget the old one.
    pub fn refit(&mut self, id: WindowId) {
        self.hidden.remove(&id);
        self.arrange();
    }

    /// Two workspaces change places, with their windows, names and colors. The user stays with the windows of the active one, so no window moves.
    pub fn swap(&mut self, first: u8, second: u8) {
        self.read();
        let other = |workspace: u8| if workspace == first { second } else if workspace == second { first } else { workspace };
        self.homes.values_mut().for_each(|workspace| *workspace = other(*workspace));
        let (first_look, second_look) = (self.looks.remove(&first), self.looks.remove(&second));
        let (first_focus, second_focus) = (self.last_focus.remove(&first), self.last_focus.remove(&second));
        self.looks.extend(second_look.map(|look| (first, look)).into_iter().chain(first_look.map(|look| (second, look))));
        self.last_focus.extend(second_focus.map(|id| (first, id)).into_iter().chain(first_focus.map(|id| (second, id))));
        self.active = other(self.active);
        self.changed();
    }

    /// Puts every window where its workspace needs it. Also corrects windows that the system moved, for example after a display change.
    pub fn arrange(&mut self) {
        let mut list = self.read();
        self.arrange_list(&mut list);
    }

    /// Brings every window back to the screen, for an exit. The workspaces stay known for the next start.
    /// The windows of the active workspace come above the others in their order, and its last active window keeps the focus.
    pub fn show_all(&mut self) {
        self.remember_focus();
        let list = self.read();
        for placed in &list {
            if self.hidden.contains_key(&placed.window.id) || placed.window.away {
                self.windows.show(&placed.window, true);
            }
        }
        self.hidden.clear();
        for placed in list.iter().rev().filter(|placed| placed.workspace == self.active || placed.everywhere) {
            self.windows.raise(placed.window.id);
        }
        let wanted = self.last_focus_of(self.active);
        self.focus(&list, wanted);
    }

    /// A window got the focus. When the user chose it with the taskbar or the window switcher, go to its workspace.
    pub fn on_foreground(&mut self, id: WindowId) {
        let windows = self.windows.clone();
        // Keep the order of the events, also of old ones: the next event must know which window had the focus before it.
        let mut previous = self.foreground;
        let previous_is_shell = previous.is_some_and(|previous| windows.is_shell(previous));
        if windows.is_shell(id) && !previous_is_shell {
            self.before_shell = previous;
        }
        self.foreground = Some(id);
        if windows.is_shell(id) {
            return;
        }
        // An old event: something else has the focus now. To follow it would jump back to the old workspace.
        if windows.foreground() != Some(id) {
            return;
        }
        // The taskbar, the tray, the start menu, the window switcher and a key of Haribol are a choice of the user. A click on a button of the taskbar often gives the taskbar no focus at all: then the pointer on the taskbar tells it.
        let is_chosen = previous_is_shell || windows.recent_hotkey() || windows.pointer_on_taskbar();
        if previous_is_shell {
            previous = self.before_shell;
        }
        let root = windows.root_of(id);
        if windows.is_launcher(root) {
            self.homes.remove(&root);
            return;
        }
        // The user chose it: its workspace is no guess any more.
        if is_chosen {
            self.guesses.remove(&root);
            self.rule_wait.remove(&root);
        }
        // A new window: it can be an old one of a program that started again.
        let is_new = !self.homes.contains_key(&root);
        if is_new {
            self.read();
        }
        let workspace = self.homes.get(&root).copied().unwrap_or(self.active);
        let rule = if is_chosen { FocusRule::Usual } else { self.focus_rule_of(id, root, previous) };
        if workspace == self.active || workspace == 0 {
            if rule == FocusRule::Denied {
                self.give_back(id, previous);
            }
            return;
        }
        // When a window closes or minimizes, the system itself picks the next one, also from another workspace. That is not a choice of the user.
        if !is_new && previous.is_some_and(|previous| !windows.is_shown(previous)) {
            let list = self.read();
            self.focus(&list, None);
            return;
        }
        // A window took the focus by itself. With on_request the user stays, the window goes away, and a view asks. A focus rule of the user decides first.
        if rule == FocusRule::Denied || rule == FocusRule::Usual && self.on_request.is_some() && (is_new || !is_chosen) {
            let mut list = self.read();
            self.arrange_list(&mut list);
            self.focus(&list, previous);
            match (&self.on_request, &self.on_denied) {
                (Some(on_request), _) => on_request(id, workspace),
                (None, Some(on_denied)) => on_denied(id),
                _ => {}
            }
            return;
        }
        self.switch(workspace, Some(id));
    }

    /// The focus rule for a window that took the focus. A dialog of the window that the user works in needs no rule: its owner can be blocked until it closes.
    fn focus_rule_of(&self, id: WindowId, root: WindowId, previous: Option<WindowId>) -> FocusRule {
        let Some(focus_rule) = &self.focus_rule else { return FocusRule::Usual };
        if previous.is_some_and(|previous| self.windows.root_of(previous) == root) || self.windows.is_wanted(id) {
            return FocusRule::Usual;
        }
        let process = self.windows.process_of(id);
        focus_rule(id, process != 0 && previous.is_some_and(|previous| self.windows.process_of(previous) == process))
    }

    /// The window that had the focus gets it back, and the new window stays behind it. Without such a window the new one keeps the focus.
    fn give_back(&mut self, id: WindowId, previous: Option<WindowId>) {
        let Some(previous) = previous.filter(|previous| self.windows.is_shown(*previous)) else { return };
        let now = self.windows.now_ms();
        self.denials.retain(|(_, at)| now.saturating_sub(*at) < DENIAL_MS);
        let tries = self.denials.iter().filter(|(window, _)| *window == id).count();
        if tries == MOST_DENIALS {
            self.log(&format!("Window {id} ('{}') keeps the focus: it took it {} times in a short time", self.windows.title_of(id), tries + 1));
            return;
        }
        self.denials.push((id, now));
        self.foreground = Some(previous);
        self.windows.focus(Some(previous));
        if let Some(on_denied) = self.on_denied.as_ref().filter(|_| tries == 0) {
            on_denied(id);
        }
    }

    /// The title of a window changed. A window with a guessed old window gets the closed window with the most similar title, also one that another guessed window has: then the two change.
    /// Only once, at the first new title, in GUESS_MS after it appeared, and only until the user chose it: later titles are files and pages of the user.
    pub fn on_title_changed(&mut self, id: WindowId) {
        let windows = self.windows.clone();
        let root = windows.root_of(id);
        // A rule by the title: the window opened before its program gave it the title.
        if let Some(came) = self.rule_wait.remove(&root) {
            let ruled = self.rule_of.as_ref().filter(|_| windows.now_ms().saturating_sub(came) <= GUESS_MS && windows.exists(root)).map_or(0, |rule_of| rule_of(root, true));
            if ruled != 0 && self.homes.get(&root).is_some_and(|home| *home != ruled) {
                self.log(&format!("Window {root} ('{}') goes to workspace {ruled}: a window rule fits its new title", windows.title_of(root)));
                self.move_window(root, ruled, None);
                return;
            }
        }
        let Some(guess) = self.guesses.get(&root) else {
            return;
        };
        if windows.now_ms().saturating_sub(guess.at) > GUESS_MS || !windows.exists(root) {
            self.guesses.remove(&root);
            return;
        }
        let title = windows.title_of(root);
        if title == guess.title {
            return;
        }
        let (app, process_id) = self.apps.get(&root).map(|info| (info.app.clone(), info.process_id)).unwrap_or_default();
        let own = i64::from(title_score(&title, &guess.gone.title));
        let (mut best_gain, mut best_gone, mut best_other) = (0i64, None, None);
        for (place, gone) in self.gone.iter().enumerate() {
            let gain = i64::from(title_score(&title, &gone.title)) - own;
            if gone.app == app && gone.process_id != process_id && gain > best_gain {
                (best_gain, best_gone, best_other) = (gain, Some(place), None);
            }
        }
        let mut others: Vec<WindowId> = self.guesses.keys().copied().filter(|other| *other != root).collect();
        others.sort_unstable();
        for other in others {
            if self.apps.get(&other).is_none_or(|info| info.app != app) || !windows.exists(other) {
                continue;
            }
            let (other_title, other_gone) = (windows.title_of(other), &self.guesses[&other].gone);
            let gain = i64::from(title_score(&title, &other_gone.title)) + i64::from(title_score(&other_title, &guess.gone.title)) - own - i64::from(title_score(&other_title, &other_gone.title));
            if gain > best_gain {
                (best_gain, best_gone, best_other) = (gain, None, Some(other));
            }
        }
        let own_gone = guess.gone.clone();
        if let Some(other) = best_other {
            let taken = self.guesses[&other].gone.clone();
            self.give(other, own_gone);
            self.give(root, taken);
        } else if let Some(place) = best_gone {
            let taken = self.gone.remove(place);
            self.gone.push(own_gone);
            self.give(root, taken);
        }
        self.guesses.remove(&root);
        if best_gain > 0 {
            self.arrange();
            self.changed();
        }
    }

    /// Remembers where each window is, in shares of the work area of its monitor, for this set of monitors. A minimized or maximized window keeps its last entry.
    /// Not after a change of the monitors: the system has moved the windows then, and `relayout` must first put them back.
    pub fn snapshot(&mut self) {
        let monitors = self.windows.monitors();
        let key = monitors_key(&monitors);
        if self.monitors_key.is_empty() {
            self.monitors_key = key.clone();
        }
        if key != self.monitors_key {
            return;
        }
        // Read first: a window that closed takes its place into the list of closed windows.
        let list = self.read();
        let windows = self.windows.clone();
        self.layouts.values_mut().for_each(|layout| layout.retain(|id, _| windows.exists(*id)));
        let layout = self.layouts.entry(key).or_default();
        let mut is_changed = false;
        for placed in list.iter().filter(|placed| !placed.window.minimized && !placed.window.maximized) {
            let Some(share) = share_of(&placed.window.frame, &monitors) else {
                continue;
            };
            if layout.get(&placed.window.id) != Some(&share) {
                layout.insert(placed.window.id, share);
                is_changed = true;
            }
        }
        if is_changed {
            self.changed();
        }
    }

    /// The monitors changed. A set of monitors that was seen before gets its own layout back. A new set gets the layout of the old one, in the same shares of each monitor.
    /// A window without a layout that is outside every monitor comes back to the nearest edge of one.
    pub fn relayout(&mut self) {
        let monitors = self.windows.monitors();
        let key = monitors_key(&monitors);
        let is_new = !self.monitors_key.is_empty() && key != self.monitors_key;
        let layout_of = |name: &String| if is_new { self.layouts.get(name).cloned().unwrap_or_default() } else { HashMap::new() };
        let (saved, previous) = (layout_of(&key), layout_of(&self.monitors_key));
        for placed in self.read() {
            let window = placed.window;
            let mut share = saved.get(&window.id).or_else(|| previous.get(&window.id)).cloned();
            if share.is_none() && !is_on_monitor(&window.frame, &monitors) {
                share = share_of(&window.frame, &monitors);
            }
            let Some(frame) = share.filter(|_| !window.minimized && !window.maximized).and_then(|share| frame_of(&share, &monitors)) else {
                continue;
            };
            if window.away || placed.workspace != self.active {
                self.hidden.insert(window.id, frame);
            } else {
                self.windows.place(window.id, frame);
            }
            self.changed();
        }
        self.monitors_key = key;
        self.arrange();
        self.snapshot();
    }

    /// The regular look at the desktop: after a change of the monitors the windows get their places for the new set, else the places are remembered.
    pub fn tick(&mut self) {
        if !self.monitors_key.is_empty() && monitors_key(&self.windows.monitors()) != self.monitors_key {
            self.relayout();
        } else {
            self.snapshot();
        }
    }

    /// The state as text, for the state file. A window handle is valid only while the same process owns it, so each line has the process too.
    pub fn serialize(&mut self) -> String {
        let windows = self.windows.clone();
        let mut text = format!("active|{}\n", self.active);
        let mut looks: Vec<(&u8, &Look)> = self.looks.iter().collect();
        looks.sort_by_key(|(workspace, _)| **workspace);
        for (workspace, look) in looks {
            text += &format!("look|{workspace}|{}|{}\n", look.color, look.name);
        }
        // A home has the program, the place and the title too: after a reboot every handle is new, and the window gets its workspace and place back through them.
        let layout = self.layouts.get(&self.monitors_key);
        let mut homes: Vec<(WindowId, u8)> = self.homes.iter().map(|(root, workspace)| (*root, *workspace)).collect();
        homes.sort_unstable();
        for (root, workspace) in homes {
            let process_id = windows.process_of(root);
            if process_id == 0 {
                continue;
            }
            let (app, title) = (windows.app_of(root), windows.title_of(root));
            if let Some(info) = self.apps.get_mut(&root) {
                info.title = title.clone();
            }
            text += &format!("home|{root}|{process_id}|{workspace}|{}|{}|{title}\n", if app.contains('|') { app.as_str() } else { "|" }, share_text(layout.and_then(|layout| layout.get(&root))));
        }
        let mut hidden: Vec<(&WindowId, &Rect)> = self.hidden.iter().collect();
        hidden.sort_by_key(|(id, _)| **id);
        for (id, frame) in hidden {
            let process_id = windows.process_of(*id);
            if process_id != 0 {
                text += &format!("hidden|{id}|{process_id}|{}|{}|{}|{}\n", frame.left, frame.top, frame.width, frame.height);
            }
        }
        for gone in &self.gone {
            text += &format!("gone|{}|{}|{}|{}|{}\n", gone.workspace, gone.process_id, gone.app, share_text(gone.share.as_ref()), gone.title);
        }
        text += &format!("monitors|{}\n", self.monitors_key);
        let mut keys: Vec<&String> = self.layouts.keys().collect();
        keys.sort();
        for key in keys {
            let mut places: Vec<(&WindowId, &Share)> = self.layouts[key].iter().collect();
            places.sort_by_key(|(id, _)| **id);
            for (id, share) in places {
                let process_id = windows.process_of(*id);
                if process_id != 0 {
                    text += &format!("layout|{key}|{id}|{process_id}|{}\n", share_text(Some(share)));
                }
            }
        }
        text
    }

    /// Reads the text of `serialize`. A home of a window that is closed now, for example after a reboot, goes to the list of closed windows, after the older ones there.
    pub fn restore(&mut self, text: &str) {
        let windows = self.windows.clone();
        let is_alive = |id: &str, process_id: &str| -> Option<WindowId> {
            let id = id.parse::<WindowId>().ok()?;
            let process_id = process_id.parse::<u32>().ok().filter(|process_id| *process_id != 0)?;
            (windows.process_of(id) == process_id).then_some(id)
        };
        let mut closed_homes = Vec::new();
        for line in text.lines() {
            let parts: Vec<&str> = line.split('|').collect();
            match (parts[0], parts.len()) {
                ("active", 2) => self.active = clamp(parts[1].parse().unwrap_or(1)),
                ("look", 4..) => {
                    if let Ok(workspace) = parts[1].parse::<u8>() {
                        self.looks.insert(workspace, Look { name: parts[3..].join("|"), color: parts[2].to_string() });
                    }
                }
                ("gone", 5..) => self.gone.extend(gone_from(parts[1], parts[2], &parts, 3)),
                ("monitors", 2) => self.monitors_key = parts[1].to_string(),
                ("layout", 9) => {
                    if let (Some(id), Some(share)) = (is_alive(parts[2], parts[3]), share_from(&parts[4..9])) {
                        self.layouts.entry(parts[1].to_string()).or_default().insert(id, share);
                    }
                }
                ("home", 4..) => match is_alive(parts[1], parts[2]) {
                    Some(id) => {
                        self.homes.insert(id, parts[3].parse::<u8>().unwrap_or(self.active).min(WORKSPACE_COUNT));
                    }
                    None if parts.len() >= 11 => closed_homes.extend(gone_from(parts[3], parts[2], &parts, 4)),
                    None => {}
                },
                ("hidden", 7) => {
                    let number = |place: usize| parts[place].parse::<i32>().ok();
                    if let (Some(id), Some(left), Some(top), Some(width), Some(height)) = (is_alive(parts[1], parts[2]), number(3), number(4), number(5), number(6)) {
                        self.hidden.insert(id, Rect { left, top, width, height });
                    }
                }
                _ => {}
            }
        }
        self.gone.extend(closed_homes);
        let extra = self.gone.len().saturating_sub(GONE_COUNT);
        self.gone.drain(..extra);
    }

    pub fn remember_focus(&mut self) {
        if let Some(id) = self.windows.foreground() {
            if self.workspace_of(id) == Some(self.active) {
                self.last_focus.insert(self.active, id);
            }
        }
    }

    /// First show, then hide: the user never sees an empty desktop between them. The order of the windows does not change, so nothing has to restack them.
    fn arrange_list(&mut self, list: &mut [Placed]) {
        for placed in list.iter_mut() {
            // The list can be from before the switch.
            if placed.everywhere {
                placed.workspace = self.active;
            }
            let id = placed.window.id;
            if placed.workspace == self.active && (placed.window.away || self.hidden.contains_key(&id)) {
                self.windows.show(&placed.window, false);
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
    fn focus(&mut self, list: &[Placed], wanted: Option<WindowId>) {
        let on_active = || list.iter().filter(|placed| placed.workspace == self.active);
        let target = on_active().find(|placed| Some(placed.window.id) == wanted).or_else(|| on_active().find(|placed| !placed.window.minimized)).map(|placed| placed.window.id);
        self.foreground = target;
        self.windows.focus(target);
    }

    /// The workspace of a new root window, in this order:
    /// 0. A window rule of the user (`rule_of`). A title that comes later is checked once (`on_title_changed`).
    /// 1. A program started it whose windows are on workspaces (a debug run from an editor, a script from a terminal): the workspace of that program, see `parent_home`.
    /// 2. A closed window of the same program with the same title: its workspace and place. The system gives the windows of a program that started again new handles.
    /// 3. A closed window of the same program with another title (an editor first shows only its name): only when a program with several windows starts again or after a start of Haribol. `on_title_changed` can correct the guess.
    /// 4. Else the active workspace.
    fn home_of(&mut self, root: WindowId) -> u8 {
        let windows = self.windows.clone();
        let info = self.apps.entry(root).or_insert_with(|| AppInfo { app: windows.app_of(root), process_id: windows.process_of(root), title: String::new() });
        let (app, process_id) = (info.app.clone(), info.process_id);
        if let Some(home) = self.homes.get(&root) {
            return *home;
        }
        let title = windows.title_of(root);
        if let Some(rule_of) = &self.rule_of {
            let ruled = rule_of(root, false);
            if ruled != 0 {
                self.log(&format!("Window {root} ({app}, '{title}') is on workspace {ruled}: a window rule of the user"));
                self.homes.insert(root, ruled);
                return ruled;
            }
            // Most windows never change their title in time: forget them in bulk.
            if self.rule_wait.len() > 200 {
                self.rule_wait.clear();
            }
            self.rule_wait.insert(root, windows.now_ms());
        }
        if let Some(parent) = self.parent_home(process_id) {
            self.log(&format!("Window {root} ({app}, '{title}') is on workspace {parent}: the program that started it is there"));
            self.homes.insert(root, parent);
            return parent;
        }
        // A new window of the same process is a new window of the user, not an old one again. The most similar title wins, else the oldest: an editor has many windows of one class.
        let mut best: Option<(usize, u32)> = None;
        for (place, gone) in self.gone.iter().enumerate() {
            let score = title_score(&title, &gone.title);
            if !gone.app.is_empty() && gone.app == app && gone.process_id != process_id && best.is_none_or(|(_, best_score)| score > best_score) {
                best = Some((place, score));
            }
        }
        let Some((place, score)) = best.filter(|(place, score)| *score >= SAME_TITLE || self.is_restart(&self.gone[*place], process_id)) else {
            self.homes.insert(root, self.active);
            return self.active;
        };
        let gone = self.gone.remove(place);
        self.restarted.insert(process_id);
        self.homes.insert(root, gone.workspace);
        self.place_at(root, &gone);
        let is_guess = score < SAME_TITLE;
        self.log(&format!("Window {root} ({app}, '{title}') took workspace {} of the closed window '{}'{}", gone.workspace, gone.title, if is_guess { ", a guess" } else { "" }));
        let workspace = gone.workspace;
        // A program often gives its window the real title later. Until then the choice is a guess, and on_title_changed can correct it.
        if is_guess {
            self.guesses.insert(root, Guess { gone, at: windows.now_ms(), title });
        }
        self.changed();
        workspace
    }

    /// A guess by the program alone is for a restart: the closed window came from the state file, its process had more windows, or the new process already got an old window back.
    fn is_restart(&self, gone: &Gone, process_id: u32) -> bool {
        gone.restored || self.restarted.contains(&process_id) || self.gone.iter().filter(|other| other.app == gone.app && other.process_id == gone.process_id).count() > 1
    }

    /// The workspace of the nearest parent process that has windows on workspaces. The active workspace when it has a window of that process (one editor process has the windows of all workspaces), else a workspace where a window of it had the focus last, else any of its workspaces.
    /// A window on another workspace becomes a request in the dock, so the user stays where they are.
    fn parent_home(&self, process_id: u32) -> Option<u8> {
        for parent in self.windows.parents_of(process_id) {
            let mut homes: Vec<(WindowId, u8)> = self.homes.iter().filter(|(other, _)| self.windows.process_of(**other) == parent).map(|(other, home)| (*other, *home)).collect();
            homes.sort_unstable();
            if homes.iter().any(|(_, home)| *home == self.active || *home == 0) {
                return Some(self.active);
            }
            let focused = homes.iter().map(|(_, home)| *home).find(|home| self.last_focus.get(home).is_some_and(|id| self.windows.process_of(*id) == parent));
            if let Some(home) = focused.or(homes.first().map(|(_, home)| *home)) {
                return Some(home);
            }
        }
        None
    }

    /// Its old place. On another workspace the window gets it when that workspace is shown.
    fn place_at(&mut self, root: WindowId, gone: &Gone) {
        let Some(frame) = gone.share.as_ref().and_then(|share| frame_of(share, &self.windows.monitors())) else {
            return;
        };
        if (gone.workspace == self.active || gone.workspace == 0) && !self.hidden.contains_key(&root) {
            self.windows.place(root, frame);
        } else {
            self.hidden.insert(root, frame);
        }
    }

    fn give(&mut self, root: WindowId, gone: Gone) {
        self.homes.insert(root, gone.workspace);
        self.place_at(root, &gone);
        self.log(&format!("Window {root} ('{}') now has workspace {} of the closed window '{}'", self.windows.title_of(root), gone.workspace, gone.title));
        if let Some(guess) = self.guesses.get_mut(&root) {
            guess.gone = gone;
        }
    }

    /// A closed window with a known program goes to the list of closed windows, with its workspace and place.
    fn forget_closed_homes(&mut self) {
        let windows = self.windows.clone();
        let mut closed: Vec<WindowId> = self.homes.keys().copied().filter(|root| !windows.exists(*root)).collect();
        closed.sort_unstable();
        for root in &closed {
            let workspace = self.homes.remove(root).unwrap_or(self.active);
            self.guesses.remove(root);
            if let Some(info) = self.apps.remove(root) {
                let share = self.layouts.get(&self.monitors_key).and_then(|layout| layout.get(root)).cloned();
                self.gone.push(Gone { app: info.app, process_id: info.process_id, workspace, share, title: info.title, restored: false });
                if self.gone.len() > GONE_COUNT {
                    self.gone.remove(0);
                }
            }
        }
        if !closed.is_empty() {
            self.changed();
        }
    }
}

pub struct WorkspacesModule {
    pub switcher: Rc<RefCell<Switcher>>,
    /// Finds the active window or the window under the pointer for the actions that move a window.
    pub control: Rc<dyn WindowControl>,
    pub blocked_classes: BlockedClasses,
    /// Puts the program of a window into the window list `AllWorkspaces`, or takes it out. False when the window has no program. None: no action for it.
    pub toggle_program: Option<Rc<dyn Fn(WindowId) -> bool>>,
}

/// The processes that started this one, the nearest first, at most ten. `info` gives the parent and the start time of a process, zeros when they are not readable. The chain ends before a process of `stops`.
/// It ends also at a parent that ended: the system can give its number to a newer process, which then started after the child.
pub fn ancestors(process_id: u32, info: impl Fn(u32) -> (u32, u64), stops: &[u32]) -> Vec<u32> {
    let mut parents = Vec::new();
    let mut child = info(process_id);
    while parents.len() < 10 && child.0 != 0 && !stops.contains(&child.0) && !parents.contains(&child.0) {
        let parent = info(child.0);
        if parent.1 == 0 || child.1 == 0 || parent.1 > child.1 {
            break;
        }
        parents.push(child.0);
        child = parent;
    }
    parents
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
                let Some(window) = target(control.as_ref(), &blocked_classes.borrow(), invocation).map_err(|problem| format!("{name}: {problem}"))? else {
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
                    switcher.move_window(window, workspace, None);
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
        // The action names of the Windows virtual desktops (`GoToDesktop` and others) are not here: the user does not want them.
        let mut actions = vec![
            self.go("SwitchWorkspace", "Switch to a workspace. 1 is the top one, then clockwise to 8", vec![Param::optional("workspace", "1")], |invocation, _| number(invocation, "workspace", "SwitchWorkspace")),
            self.go("SwitchToNextWorkspace", "Switch to the next workspace", vec![], |_, active| Ok(neighbor(active, true))),
            self.go("SwitchToPrevWorkspace", "Switch to the workspace before this one", vec![], |_, active| Ok(neighbor(active, false))),
            self.carry("MoveWindowToWorkspace", "Give the window to a workspace", vec![Param::required("workspace")], false, |invocation, _| number(invocation, "workspace", "MoveWindowToWorkspace")),
            self.carry("GoWithWindowToWorkspace", "Go to a workspace and take the window there", vec![Param::required("workspace")], true, |invocation, _| number(invocation, "workspace", "GoWithWindowToWorkspace")),
            self.carry("GoWithWindowToNextWorkspace", "Go to the next workspace and take the window there", vec![], true, |_, active| Ok(neighbor(active, true))),
            self.carry("GoWithWindowToPrevWorkspace", "Go to the workspace before this one and take the window there", vec![], true, |_, active| Ok(neighbor(active, false))),
        ];
        if let Some(toggle_program) = self.toggle_program.clone() {
            let control = self.control.clone();
            actions.push(Action {
                name: "ToggleProgramEverywhere",
                description: "Add the program of the window to the window list AllWorkspaces, or take it out. Its windows are then on all workspaces, also after a restart",
                params: vec![window_param()],
                handler: Box::new(move |invocation| -> ActionResult { Ok(target(control.as_ref(), &[], invocation).map_err(|problem| format!("ToggleProgramEverywhere: {problem}"))?.map_or_else(|| toggle_program(0), |window| toggle_program(window))) }),
            });
        }
        actions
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
        /// Window to program, process and title.
        programs: RefCell<HashMap<WindowId, (String, u32, String)>>,
        /// Process to the processes that started it.
        parents: RefCell<HashMap<u32, Vec<u32>>>,
        shell: RefCell<Vec<WindowId>>,
        monitors: RefCell<Vec<Monitor>>,
        chosen: RefCell<bool>,
        clicked: RefCell<Option<WindowId>>,
        now: RefCell<u64>,
    }

    impl FakeDesktop {
        fn open(&self, id: WindowId, root: WindowId) {
            self.windows.borrow_mut().insert(0, SpaceWindow { id, root, frame: Rect { left: id as i32 * 10, top: 0, width: 100, height: 100 }, minimized: false, maximized: false, away: false });
            *self.foreground.borrow_mut() = Some(id);
        }
        fn open_program(&self, id: WindowId, process_id: u32, title: &str) {
            self.open(id, id);
            self.programs.borrow_mut().insert(id, ("Editor.exe|EditorWindow".to_string(), process_id, title.to_string()));
        }
        fn close(&self, id: WindowId) {
            self.windows.borrow_mut().retain(|window| window.id != id);
            self.programs.borrow_mut().remove(&id);
        }
        fn set_title(&self, id: WindowId, title: &str) {
            if let Some(program) = self.programs.borrow_mut().get_mut(&id) {
                program.2 = title.to_string();
            }
        }
        fn change(&self, id: WindowId, change: impl Fn(&mut SpaceWindow)) {
            self.windows.borrow_mut().iter_mut().filter(|window| window.id == id).for_each(change);
        }
        fn set_away(&self, id: WindowId, away: bool) {
            self.change(id, |window| window.away = away);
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
        fn show(&self, window: &SpaceWindow, _wait: bool) {
            self.set_away(window.id, false);
            self.done.borrow_mut().push(format!("show {} at {}", window.id, window.frame.left));
        }
        fn focus(&self, id: Option<WindowId>) {
            *self.foreground.borrow_mut() = id;
            self.done.borrow_mut().push(format!("focus {id:?}"));
        }
        fn raise(&self, id: WindowId) {
            self.done.borrow_mut().push(format!("raise {id}"));
        }
        fn place(&self, id: WindowId, frame: Rect) {
            self.change(id, |window| window.frame = frame);
            self.done.borrow_mut().push(format!("place {id} at {} {} {} {}", frame.left, frame.top, frame.width, frame.height));
        }
        fn is_shell(&self, id: WindowId) -> bool {
            self.shell.borrow().contains(&id)
        }
        fn is_launcher(&self, _root: WindowId) -> bool {
            false
        }
        fn is_shown(&self, id: WindowId) -> bool {
            self.windows.borrow().iter().any(|window| window.id == id && !window.minimized)
        }
        fn app_of(&self, id: WindowId) -> String {
            self.programs.borrow().get(&id).map(|program| program.0.clone()).unwrap_or_default()
        }
        fn title_of(&self, id: WindowId) -> String {
            self.programs.borrow().get(&id).map(|program| program.2.clone()).unwrap_or_default()
        }
        fn process_of(&self, id: WindowId) -> u32 {
            self.programs.borrow().get(&id).map_or(0, |program| program.1)
        }
        fn parents_of(&self, process_id: u32) -> Vec<u32> {
            self.parents.borrow().get(&process_id).cloned().unwrap_or_default()
        }
        fn monitors(&self) -> Vec<Monitor> {
            self.monitors.borrow().clone()
        }
        fn recent_hotkey(&self) -> bool {
            *self.chosen.borrow()
        }
        fn pointer_on_taskbar(&self) -> bool {
            false
        }
        fn is_wanted(&self, id: WindowId) -> bool {
            *self.clicked.borrow() == Some(id)
        }
        fn now_ms(&self) -> u64 {
            *self.now.borrow()
        }
    }

    fn monitor(name: &str, left: i32, width: i32, height: i32) -> Monitor {
        Monitor { name: name.to_string(), bounds: format!("{left},0,{},{height}", left + width), work_area: Rect { left, top: 0, width, height }, primary: left == 0 }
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
        switcher.move_window(11, 3, None);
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
        registry.add_module(&WorkspacesModule { switcher: switcher.clone(), control: Rc::new(Pointer { desktop: desktop.clone() }), blocked_classes: BlockedClasses::default(), toggle_program: None }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!(run("SwitchWorkspace(1)"), Ok(false), "the active workspace needs no switch");
        assert_eq!(run("SwitchWorkspace(workspace=7)"), Ok(true));
        assert_eq!(switcher.borrow().active(), 7);
        assert!(run("SwitchWorkspace(9)").unwrap_err().contains("from 1 to 8"));
    }

    #[test]
    fn a_window_goes_to_a_workspace_with_or_without_the_user() {
        let (desktop, switcher) = scene();
        desktop.open(1, 1);
        desktop.open(2, 2);
        let switcher = Rc::new(RefCell::new(switcher));
        let mut registry = ActionRegistry::default();
        registry.add_module(&WorkspacesModule { switcher: switcher.clone(), control: Rc::new(Pointer { desktop: desktop.clone() }), blocked_classes: BlockedClasses::default(), toggle_program: None }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!(run("SwitchToPrevWorkspace"), Ok(true));
        assert_eq!(switcher.borrow().active(), 8, "before 1 comes 8");
        assert_eq!(run("SwitchToNextWorkspace"), Ok(true));
        assert_eq!(run("SwitchWorkspace(1)"), Ok(false));
        assert!(run("GoToDesktop(1)").is_err(), "the old names are gone");
        desktop.take_done();

        assert_eq!(run("MoveWindowToWorkspace(3)"), Ok(true));
        assert_eq!(desktop.take_done(), ["hide 2"], "the active window goes and the user stays");
        assert_eq!(run("GoWithWindowToNextWorkspace(window=cursor)"), Ok(true));
        assert_eq!(switcher.borrow().active(), 2);
        assert_eq!(desktop.take_done(), ["focus Some(1)"], "the window stays on the screen and keeps the focus");
        assert_eq!(switcher.borrow().workspace_of(1), Some(2));
        assert!(run("MoveWindowToWorkspace(0)").unwrap_err().contains("from 1 to 8"));
    }

    #[test]
    fn titles_are_compared_by_their_words() {
        assert_eq!(title_score("notes.txt - Haribol - Editor", "notes.txt - Haribol - Editor"), SAME_TITLE);
        assert_eq!(title_score("main.rs - Haribol - Editor", "notes.txt - haribol - Editor"), 2, "Haribol and Editor; the case does not count");
        assert_eq!(title_score("", "Editor"), 0);
        assert_eq!(title_score("a b c", "a b c d"), 0, "a word has two signs or more");
    }

    #[test]
    fn a_program_that_starts_again_gets_its_workspaces_back_by_the_titles() {
        let (desktop, mut switcher) = scene();
        desktop.open_program(1, 100, "notes - Editor");
        desktop.open_program(2, 100, "haribol - Editor");
        switcher.read();
        switcher.move_window(2, 5, None);
        // The titles are kept at a save. Then the program closes and starts again with new handles and a new process.
        switcher.serialize();
        desktop.close(1);
        desktop.close(2);
        switcher.read();
        desktop.take_done();
        // Each new window is read when it appears.
        for (id, title) in [(7, "haribol - Editor"), (8, "notes - Editor"), (9, "new file - Editor")] {
            desktop.open_program(id, 200, title);
            switcher.arrange();
        }
        assert_eq!((switcher.workspace_of(7), switcher.workspace_of(8), switcher.workspace_of(9)), (Some(5), Some(1), Some(1)), "the third window is new and stays on the active workspace");
        assert_eq!(desktop.take_done(), ["hide 7"]);
    }

    #[test]
    fn a_new_window_goes_to_the_workspace_of_the_program_that_started_it() {
        let (desktop, mut switcher) = scene();
        desktop.open_program(1, 100, "project - Editor");
        desktop.open_program(2, 300, "Terminal");
        switcher.read();
        switcher.move_window(1, 5, None);
        // The editor on workspace 5 starts a program, through a helper process without windows.
        desktop.parents.borrow_mut().insert(200, vec![150, 100]);
        desktop.open_program(7, 200, "Debug run");
        switcher.read();
        assert_eq!(switcher.workspace_of(7), Some(5));
        // The editor has a window on the active workspace too: the new window stays there.
        desktop.open_program(3, 100, "notes - Editor");
        switcher.read();
        desktop.parents.borrow_mut().insert(201, vec![100]);
        desktop.open_program(8, 201, "Debug run");
        switcher.read();
        assert_eq!(switcher.workspace_of(8), Some(1));
        // A program without a parent with windows is on the active workspace.
        desktop.parents.borrow_mut().insert(202, vec![999]);
        desktop.open_program(9, 202, "Other");
        switcher.read();
        assert_eq!(switcher.workspace_of(9), Some(1));
    }

    #[test]
    fn a_window_rule_of_the_user_gives_the_workspace_also_by_a_later_title() {
        let (desktop, mut switcher) = scene();
        let titles = desktop.clone();
        switcher.rule_of = Some(Box::new(move |root, _| match titles.title_of(root).as_str() {
            "Mail" => 3,
            "Music" => 6,
            _ => 0,
        }));
        switcher.is_ignored = Some(Box::new(|root| root == 9));
        desktop.open_program(1, 100, "Mail");
        desktop.open_program(2, 101, "Loading");
        desktop.open_program(9, 102, "Tool");
        let list = switcher.read();
        assert_eq!((switcher.workspace_of(1), switcher.workspace_of(2), list.len()), (Some(3), Some(1), 2), "window 9 is not managed");
        // A window that is away when a rule takes it out of the workspaces comes back.
        switcher.arrange();
        desktop.take_done();
        switcher.is_ignored = Some(Box::new(|root| root == 9 || root == 1));
        switcher.read();
        assert_eq!(desktop.take_done(), ["show 1 at 10"]);
        switcher.is_ignored = Some(Box::new(|root| root == 9));
        desktop.set_title(2, "Music");
        switcher.on_title_changed(2);
        assert_eq!(switcher.workspace_of(2), Some(6));
        // Only once: the next title is a file of the user.
        desktop.set_title(2, "Mail");
        switcher.on_title_changed(2);
        assert_eq!(switcher.workspace_of(2), Some(6));
    }

    #[test]
    fn one_closed_window_with_another_title_is_no_restart() {
        let (desktop, mut switcher) = scene();
        desktop.open_program(1, 100, "notes - Editor");
        switcher.read();
        switcher.move_window(1, 5, None);
        switcher.serialize();
        desktop.close(1);
        switcher.read();
        // The user opens the program again for another file: a new window, on the active workspace.
        desktop.open_program(7, 200, "letter - Editor");
        switcher.read();
        assert_eq!(switcher.workspace_of(7), Some(1));
        // The same title is the same window again.
        desktop.open_program(8, 201, "notes - Editor");
        switcher.read();
        assert_eq!(switcher.workspace_of(8), Some(5));
        // After that the process is a restart, so its next window can take a closed window by the program alone. Here no closed window is left.
        assert_eq!(switcher.serialize().matches("gone|").count(), 0);
    }

    #[test]
    fn the_chain_of_parents_ends_at_the_shell_and_at_an_ended_parent() {
        let info = |process_id: u32| match process_id {
            50 => (40, 500),
            40 => (30, 400),
            30 => (20, 300),
            20 => (10, 900),
            _ => (0, 0),
        };
        assert_eq!(ancestors(50, info, &[]), [40, 30], "process 20 started after its child: its number was given again");
        assert_eq!(ancestors(50, info, &[30]), [40]);
        assert_eq!(ancestors(7, info, &[]), Vec::<u32>::new());
    }

    #[test]
    fn a_guess_is_corrected_at_the_first_new_title() {
        let (desktop, mut switcher) = scene();
        desktop.open_program(1, 100, "notes - Editor");
        desktop.open_program(2, 100, "haribol - Editor");
        switcher.read();
        switcher.move_window(2, 5, None);
        switcher.serialize();
        desktop.close(1);
        desktop.close(2);
        switcher.read();
        // Both new windows first have the same title, so each gets the oldest closed window: a guess.
        desktop.open_program(7, 200, "Editor");
        desktop.open_program(8, 200, "Editor");
        switcher.read();
        assert_eq!((switcher.workspace_of(8), switcher.workspace_of(7)), (Some(1), Some(5)));
        desktop.set_title(8, "haribol - Editor");
        switcher.on_title_changed(8);
        assert_eq!((switcher.workspace_of(8), switcher.workspace_of(7)), (Some(5), Some(1)), "the two windows change their closed windows");
        desktop.set_title(7, "haribol - Editor");
        *desktop.now.borrow_mut() = GUESS_MS + 1;
        switcher.on_title_changed(7);
        assert_eq!(switcher.workspace_of(7), Some(1), "too late: later titles are the files of the user");
    }

    #[test]
    fn a_chosen_window_switches_and_a_window_that_takes_the_focus_itself_asks() {
        let (desktop, mut switcher) = scene();
        desktop.open(1, 1);
        desktop.open(2, 2);
        switcher.read();
        switcher.move_window(2, 3, None);
        desktop.shell.borrow_mut().push(50);
        desktop.take_done();

        // The user clicks the taskbar and then the window of workspace 3.
        *desktop.foreground.borrow_mut() = Some(50);
        switcher.on_foreground(50);
        *desktop.foreground.borrow_mut() = Some(2);
        switcher.on_foreground(2);
        assert_eq!(switcher.active(), 3);
        assert_eq!(desktop.take_done(), ["show 2 at 20", "hide 1", "focus Some(2)"]);

        // Window 1 takes the focus by itself. With a request the user stays and the window goes away again.
        let asked = Rc::new(RefCell::new(Vec::new()));
        let asked_inside = asked.clone();
        switcher.on_request = Some(Box::new(move |id, workspace| asked_inside.borrow_mut().push((id, workspace))));
        desktop.set_away(1, false);
        *desktop.foreground.borrow_mut() = Some(1);
        switcher.on_foreground(1);
        assert_eq!(switcher.active(), 3);
        assert_eq!(*asked.borrow(), [(1, 1)]);
        assert_eq!(desktop.take_done(), ["hide 1", "focus Some(2)"]);

        // The focused window of this workspace is minimized, and the system picks a window of another workspace: not a choice.
        desktop.change(2, |window| window.minimized = true);
        *desktop.foreground.borrow_mut() = Some(1);
        switcher.on_foreground(1);
        assert_eq!(switcher.active(), 3);
        assert_eq!(desktop.take_done(), ["focus None"], "the only window of this workspace is minimized, so the desktop gets the focus");

        // An old event of a window that no longer has the focus does nothing.
        *desktop.foreground.borrow_mut() = Some(2);
        switcher.on_foreground(1);
        assert!(desktop.take_done().is_empty());
    }

    #[test]
    fn a_focus_rule_gives_the_focus_back_or_brings_the_user_to_the_window() {
        let (desktop, mut switcher) = scene();
        desktop.open_program(3, 300, "popup");
        desktop.open_program(4, 400, "call");
        desktop.open_program(1, 100, "text");
        switcher.read();
        switcher.move_window(4, 3, None);
        switcher.focus_rule = Some(Box::new(|id, is_same| match id {
            3 | 5 | 6 if !is_same => FocusRule::Denied,
            4 => FocusRule::Allowed,
            _ => FocusRule::Usual,
        }));
        let denied = Rc::new(RefCell::new(Vec::new()));
        let denied_inside = denied.clone();
        switcher.on_denied = Some(Box::new(move |id| denied_inside.borrow_mut().push(id)));
        switcher.on_request = Some(Box::new(|_, _| {}));
        let take = |switcher: &mut Switcher, id: WindowId| {
            *desktop.foreground.borrow_mut() = Some(id);
            desktop.take_done();
            switcher.on_foreground(id);
            desktop.take_done()
        };
        take(&mut switcher, 1);

        // The popup takes the focus again and again: the user hears of it once, and in the end it keeps the focus.
        for _ in 0..MOST_DENIALS {
            assert_eq!(take(&mut switcher, 3), ["focus Some(1)"]);
        }
        assert!(take(&mut switcher, 3).is_empty() && *denied.borrow() == [3]);
        take(&mut switcher, 1);
        *desktop.now.borrow_mut() += DENIAL_MS;
        assert_eq!((take(&mut switcher, 3), denied.borrow().len()), (vec!["focus Some(1)".to_string()], 2));

        // A click of the user and a hotkey win over the rule.
        *desktop.clicked.borrow_mut() = Some(3);
        assert!(take(&mut switcher, 3).is_empty());
        // A second window of the program that the user works in, and a dialog of its window.
        desktop.open_program(5, 300, "popup 2");
        assert!(take(&mut switcher, 5).is_empty());
        desktop.open(6, 5);
        assert!(take(&mut switcher, 6).is_empty());

        // The other rule: the user goes to the workspace of the window, although requests are on.
        take(&mut switcher, 4);
        assert_eq!(switcher.active(), 3);
        // Without a window that can have the focus the new one keeps it.
        desktop.change(4, |window| window.minimized = true);
        *desktop.clicked.borrow_mut() = None;
        switcher.move_window(3, 3, None);
        assert!(!take(&mut switcher, 3).contains(&"focus Some(4)".to_string()));
    }

    #[test]
    fn the_state_text_brings_back_workspaces_places_and_closed_windows() {
        let (desktop, mut switcher) = scene();
        desktop.monitors.borrow_mut().push(monitor("ONE", 0, 1000, 500));
        desktop.open_program(1, 100, "notes | Editor");
        desktop.open_program(2, 100, "haribol - Editor");
        switcher.read();
        switcher.move_window(2, 4, None);
        switcher.set_look(4, "Work | home", "FF7B52");
        switcher.snapshot();
        switcher.switch(4, None);
        let text = switcher.serialize();
        assert!(text.contains("active|4\n") && text.contains("look|4|FF7B52|Work   home\n"), "{text}");
        assert!(text.contains("home|1|100|1|Editor.exe|EditorWindow|ONE|0.01000|0.00000|0.10000|0.20000|notes | Editor\n"), "{text}");
        assert!(text.contains("hidden|1|100|10|0|100|100\n") && text.contains("monitors|ONE=0,0,1000,500\n"), "{text}");

        // After a reboot window 2 is closed, and window 1 is still the same window of the same process.
        desktop.close(2);
        let mut restored = Switcher::new(desktop.clone());
        restored.restore(&text);
        assert_eq!((restored.active(), restored.workspace_of(1), restored.look_of(4).name.as_str()), (4, Some(1), "Work   home"));
        desktop.open_program(9, 300, "haribol - Editor");
        desktop.take_done();
        restored.arrange();
        assert_eq!(restored.workspace_of(9), Some(4));
        assert_eq!(desktop.take_done(), ["place 9 at 20 0 100 100"], "the new window of the closed program gets its old place on the active workspace");
        assert_eq!(restored.serialize().matches("gone|").count(), 0, "the closed window was used");
    }

    #[test]
    fn a_new_set_of_monitors_keeps_the_shares_and_a_known_set_gets_its_layout_back() {
        let (desktop, mut switcher) = scene();
        *desktop.monitors.borrow_mut() = vec![monitor("ONE", 0, 1000, 500)];
        desktop.open(1, 1);
        desktop.change(1, |window| window.frame = Rect { left: 500, top: 100, width: 400, height: 200 });
        switcher.snapshot();
        *desktop.monitors.borrow_mut() = vec![monitor("ONE", 0, 2000, 1000)];
        desktop.take_done();
        switcher.snapshot();
        assert!(desktop.take_done().is_empty(), "no snapshot while the monitors differ");
        switcher.relayout();
        assert_eq!(desktop.take_done(), ["place 1 at 1000 200 800 400"]);
        desktop.change(1, |window| window.frame = Rect { left: 0, top: 0, width: 800, height: 400 });
        switcher.snapshot();
        *desktop.monitors.borrow_mut() = vec![monitor("ONE", 0, 1000, 500)];
        switcher.relayout();
        assert_eq!(desktop.take_done(), ["place 1 at 500 100 400 200"], "the first set of monitors has its own layout");
    }

    #[test]
    fn a_window_list_gives_its_program_files() {
        assert_eq!(programs_of_list("exe:Flow.Launcher.exe, class:Shell_TrayWnd,exe: Notes.EXE ,"), ["flow.launcher.exe", "notes.exe"]);
    }

    #[test]
    fn a_swap_changes_the_numbers_and_moves_no_window() {
        let (desktop, mut switcher) = scene();
        desktop.open(1, 1);
        desktop.open(2, 2);
        switcher.read();
        switcher.move_window(2, 6, None);
        switcher.set_look(6, "Six", "");
        desktop.take_done();
        switcher.swap(1, 6);
        assert!(desktop.take_done().is_empty());
        assert_eq!((switcher.active(), switcher.workspace_of(1), switcher.workspace_of(2), switcher.look_of(1).name.as_str()), (6, Some(6), Some(1), "Six"));
    }

    #[test]
    fn a_program_of_the_everywhere_list_is_on_all_workspaces() {
        let (desktop, mut switcher) = scene();
        desktop.open(1, 1);
        desktop.open(2, 2);
        switcher.is_everywhere = Some(Box::new(|root| root == 2));
        switcher.switch(3, None);
        assert_eq!(switcher.workspace_of(2), Some(0));
        assert_eq!(desktop.take_done(), ["hide 1", "focus Some(2)"]);
    }
}
