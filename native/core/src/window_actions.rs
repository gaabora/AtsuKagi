//! The window actions of the Window Manager module: minimize, maximize, close and always on top.
//! The module chooses and checks the window. A backend does the change through `WindowControl`.

use crate::action_text::Param;
use crate::actions::{Action, ActionResult, Invocation, Module};
use crate::{Rect, WindowId};
use std::cell::RefCell;
use std::collections::HashMap;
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
    /// The opacity from 0 to 255 of a window that is transparent as a whole. None for a normal window.
    fn opacity(&self, id: WindowId) -> Option<u8>;
    /// None makes the window normal again.
    fn set_opacity(&self, id: WindowId, opacity: Option<u8>) -> Result<(), String>;
    /// True when the window has its title bar.
    fn has_caption(&self, id: WindowId) -> bool;
    fn set_caption(&self, id: WindowId, caption: bool) -> Result<(), String>;
    /// True when the window has the border that changes its size.
    fn has_size_border(&self, id: WindowId) -> bool;
    fn set_size_border(&self, id: WindowId, size_border: bool) -> Result<(), String>;
    /// How far the pointer is below the top of the content of the window, in pixels. Negative above it. None when the system cannot tell.
    fn pointer_below_top(&self, id: WindowId) -> Option<i32>;
    /// True for the taskbar of the system and the window with the icons that do not fit in it.
    fn is_taskbar(&self, _id: WindowId) -> bool {
        false
    }
    /// The border of the window under the pointer. True: a drag there changes the size. None: the pointer is not on a border.
    fn border_under_pointer(&self) -> Option<bool> {
        None
    }
    /// The place of the pointer on the screen: x and y.
    fn pointer(&self) -> Option<(i32, i32)>;
    /// The frame of the window on the screen.
    fn frame(&self, id: WindowId) -> Option<Rect>;
    /// The frame that a maximized or minimized window gets back when it is restored.
    fn normal_frame(&self, id: WindowId) -> Option<Rect>;
    fn set_frame(&self, id: WindowId, frame: Rect) -> Result<(), String>;
    /// The smallest width and height that the window accepts.
    fn min_size(&self, id: WindowId) -> (i32, i32);
    /// Square corners for a window that fills a zone of the screen, or the corners of the system again. Nothing on a system without round corners.
    fn set_square_corners(&self, _id: WindowId, _square: bool) {}
    /// The color of the thin border that the system draws around the window, 0xRRGGBB. None: the color of the system again. Nothing on a system without such a border.
    fn set_border_color(&self, _id: WindowId, _color: Option<u32>) {}
    /// Gives the window the focus, for `BringToFront` of WinDrag.
    fn bring_to_front(&self, _id: WindowId) {}
}

/// True when actions may change this window: its class is not in the list of blocked classes.
pub fn may_change(control: &dyn WindowControl, blocked_classes: &[String], id: WindowId) -> bool {
    let class = control.class_name(id);
    !blocked_classes.iter().any(|blocked| blocked.eq_ignore_ascii_case(&class))
}

/// The parameter of actions that change one window: `active` (the default) or `cursor`.
pub fn window_param() -> Param {
    Param::optional("window", "active")
}

/// The classes of `[GENERAL] BlocklistGlobalWindowClasses` that all window actions share. The program puts the new list here when the config file changes.
pub type BlockedClasses = Rc<RefCell<Vec<String>>>;

/// The class names of `[GENERAL] BlocklistGlobalWindowClasses`, divided by spaces or commas.
pub fn parse_classes(text: &str) -> Vec<String> {
    text.split([' ', ',', '\t']).filter(|name| !name.is_empty()).map(str::to_string).collect()
}

/// The border colors of windows: the color that an action gave to a window, and the color of the active window.
/// The active window shows the active color. When it loses the focus, it gets its own color again, or the color of the system.
pub struct Borders {
    pub control: Rc<dyn WindowControl>,
    /// `ActiveWindowBorderEnabled` with its color. None: the active window has no color of its own.
    active_color: std::cell::Cell<Option<u32>>,
    own: RefCell<HashMap<WindowId, u32>>,
    active: std::cell::Cell<Option<WindowId>>,
    is_paused: std::cell::Cell<bool>,
}

impl Borders {
    pub fn new(control: Rc<dyn WindowControl>, active_color: Option<u32>) -> Borders {
        Borders { control, active_color: std::cell::Cell::new(active_color), own: RefCell::default(), active: std::cell::Cell::new(None), is_paused: std::cell::Cell::new(false) }
    }

    /// Gives a window its own border color, or takes it away.
    pub fn set(&self, id: WindowId, color: Option<u32>) {
        match color {
            Some(color) => self.own.borrow_mut().insert(id, color),
            None => self.own.borrow_mut().remove(&id),
        };
        let shown = if self.active.get() == Some(id) { self.active_color.get().or(color) } else { color };
        self.control.set_border_color(id, shown);
    }

    /// A change of the settings: the color of the active window. Every border shows again, because the look of the borders can be new too.
    pub fn set_active_color(&self, color: Option<u32>) {
        self.active_color.set(color);
        let active = self.active.get();
        for (id, own) in self.own.borrow().iter().filter(|(id, _)| Some(**id) != active) {
            self.control.set_border_color(*id, Some(*own));
        }
        if let Some(id) = active {
            self.control.set_border_color(id, color.or(self.own.borrow().get(&id).copied()));
        }
    }

    /// Every window gets the border of the system again, for the end of the program.
    pub fn clear(&self) {
        let mut colored: Vec<WindowId> = self.own.borrow_mut().drain().map(|(id, _)| id).collect();
        colored.extend(self.active.take().filter(|_| self.active_color.get().is_some()));
        for id in colored {
            self.control.set_border_color(id, None);
        }
    }

    /// Forgets the colors of closed windows. Windows can give the number of a closed window to a new one.
    pub fn forget_closed(&self, exists: impl Fn(WindowId) -> bool) {
        self.own.borrow_mut().retain(|id, _| exists(*id));
    }

    /// Haribol is suspended: the active window has no border until the end of the pause. Then `follow` gets the active window again.
    pub fn pause(&self, is_paused: bool) {
        self.follow(None);
        self.is_paused.set(is_paused);
    }

    /// Another window is active now. None: no window that can have a border.
    pub fn follow(&self, id: Option<WindowId>) {
        let id = id.filter(|_| !self.is_paused.get());        let before = self.active.replace(id);
        if before == id || self.active_color.get().is_none() {
            return;
        }
        if let Some(before) = before {
            self.control.set_border_color(before, self.own.borrow().get(&before).copied());
        }
        if let Some(id) = id {
            self.control.set_border_color(id, self.active_color.get());
        }
    }
}

/// A color text of the config file or of an action: `0xRRGGBB`, `#RRGGBB` or `RRGGBB`.
pub fn parse_border_color(text: &str) -> Option<u32> {
    let text = text.trim();
    let digits = text.strip_prefix("0x").or_else(|| text.strip_prefix("0X")).or_else(|| text.strip_prefix('#')).unwrap_or(text);
    (digits.len() == 6).then(|| u32::from_str_radix(digits, 16).ok()).flatten()
}

/// The settings of the section `WindowManager` that can change while the program runs.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ManagerOptions {
    /// `WindowTransparencyValue`: the opacity from 0 to 255 that `ToggleWindowTransparency` sets.
    pub transparency: u8,
    /// `WindowTitlebarAreaHeight`: the top part of a window that counts as its title bar, in pixels.
    pub titlebar_height: i32,
    /// `WindowOnTopBorderColor` for a window that `ToggleWindowOnTop` puts on top.
    pub on_top_color: u32,
}

impl ManagerOptions {
    pub fn read(get: impl Fn(&str) -> Option<String>) -> ManagerOptions {
        let number = |name: &str, default: i32| get(name).and_then(|text| text.trim().parse::<i32>().ok()).unwrap_or(default);
        ManagerOptions { transparency: number("WindowTransparencyValue", 120).clamp(0, 255) as u8, titlebar_height: number("WindowTitlebarAreaHeight", 32), on_top_color: get("WindowOnTopBorderColor").and_then(|text| parse_border_color(&text)).unwrap_or(0x00AA_CCFF) }
    }
}

pub struct WindowManagerModule {
    pub control: Rc<dyn WindowControl>,
    /// Windows of these classes never change, for example the desktop and the taskbar.
    pub blocked_classes: BlockedClasses,
    pub options: Rc<std::cell::Cell<ManagerOptions>>,
    /// The windows that `ToggleWindowFullScreen` made full screen, with what to put back.
    pub full_screen: Rc<RefCell<HashMap<WindowId, BeforeFullScreen>>>,
    /// The border colors. None: no borders.
    pub borders: Option<Rc<Borders>>,
}

/// The state of a window before it became full screen.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BeforeFullScreen {
    pub caption: bool,
    pub size_border: bool,
    pub maximized: bool,
    pub frame: Option<Rect>,
}

/// A window without title bar and size border covers the whole screen when it is maximized, the taskbar too.
fn toggle_full_screen(control: &dyn WindowControl, saved: &RefCell<HashMap<WindowId, BeforeFullScreen>>, window: WindowId) -> ActionResult {
    let before = saved.borrow_mut().remove(&window);
    if let Some(before) = before {
        control.restore(window)?;
        control.set_caption(window, before.caption)?;
        control.set_size_border(window, before.size_border)?;
        if let Some(frame) = before.frame {
            control.set_frame(window, frame)?;
        }
        if before.maximized {
            control.maximize(window)?;
        }
        return Ok(true);
    }
    let maximized = control.is_maximized(window);
    // The frame of a maximized window is not its own frame. Windows keeps the frame to put back.
    let frame = if maximized { None } else { control.frame(window) };
    let before = BeforeFullScreen { caption: control.has_caption(window), size_border: control.has_size_border(window), maximized, frame };
    if maximized {
        control.restore(window)?;
    }
    control.set_caption(window, false)?;
    control.set_size_border(window, false)?;
    control.maximize(window)?;
    saved.borrow_mut().insert(window, before);
    Ok(true)
}

/// Finds the window of an action. Ok(None) means that there is nothing to do: no window, or a window that must not change.
pub(crate) fn target(control: &dyn WindowControl, blocked_classes: &[String], invocation: &Invocation) -> Result<Option<WindowId>, String> {
    let choice = invocation.text("window");
    let window = match choice.to_ascii_lowercase().as_str() {
        "active" => control.active(),
        "cursor" => control.under_cursor(),
        _ => return Err(format!("window must be active or cursor, not \"{choice}\"")),
    };
    Ok(window.filter(|id| may_change(control, blocked_classes, *id)))
}

impl WindowManagerModule {
    /// Makes an action that runs `change` on the chosen window and answers true when it ran.
    fn action(&self, name: &'static str, description: &'static str, mut params: Vec<Param>, change: impl Fn(&dyn WindowControl, WindowId, &Invocation) -> ActionResult + 'static) -> Action {
        let control = self.control.clone();
        let blocked_classes = self.blocked_classes.clone();
        params.push(window_param());
        Action {
            name,
            description,
            params,
            handler: Box::new(move |invocation| {
                let window = target(control.as_ref(), &blocked_classes.borrow(), invocation).map_err(|problem| format!("{name}: {problem}"))?;
                window.map_or(Ok(false), |window| change(control.as_ref(), window, invocation))
            }),
        }
    }
}

fn is_on_taskbar(control: &dyn WindowControl) -> bool {
    control.under_cursor().is_some_and(|id| control.is_taskbar(id))
}

/// `ByValue`: how much one step changes the opacity.
fn step_of(invocation: &Invocation) -> Result<u8, String> {
    let text = invocation.text("ByValue");
    text.trim().parse().ok().filter(|step| *step > 0).ok_or_else(|| format!("ByValue must be from 1 to 255, not \"{text}\""))
}

impl Module for WindowManagerModule {
    fn id(&self) -> &'static str {
        "WindowManager"
    }

    fn actions(&self) -> Vec<Action> {
        let (title_options, opacity_options, top_options) = (self.options.clone(), self.options.clone(), self.options.clone());
        let full_screen = self.full_screen.clone();
        let (on_top_borders, color_borders) = (self.borders.clone(), self.borders.clone());
        let (control, blocked_classes) = (self.control.clone(), self.blocked_classes.clone());
        // An action that only answers a question about the pointer.
        let question = |name: &'static str, description: &'static str, answer: fn(&dyn WindowControl) -> bool| {
            let control = self.control.clone();
            Action { name, description, params: vec![], handler: Box::new(move |_| Ok(answer(control.as_ref()))) }
        };
        vec![
            question("IsMouseOverTaskbar", "Answer yes when the pointer is on the taskbar", is_on_taskbar),
            question("IsMouseOverWindowAnyBorder", "Answer yes when the pointer is on the border of a window", |control| control.border_under_pointer().is_some() && !is_on_taskbar(control)),
            question("IsMouseOverWindowResizableBorder", "Answer yes when the pointer is on a border that changes the size of its window", |control| control.border_under_pointer() == Some(true) && !is_on_taskbar(control)),
            self.action("IncreaseWindowTransparency", "Make a transparent window more solid by one step", vec![Param::optional("ByValue", "32")], |control, window, invocation| {
                let step = step_of(invocation).map_err(|problem| format!("IncreaseWindowTransparency: {problem}"))?;
                control.set_opacity(window, Some(control.opacity(window).unwrap_or(255).saturating_add(step))).map(|()| true)
            }),
            // The window never gets fully invisible: the lowest opacity is one step.
            self.action("DecreaseWindowTransparency", "Make the window less solid by one step", vec![Param::optional("ByValue", "32")], |control, window, invocation| {
                let step = step_of(invocation).map_err(|problem| format!("DecreaseWindowTransparency: {problem}"))?;
                control.set_opacity(window, Some(control.opacity(window).unwrap_or(255).saturating_sub(step).max(step))).map(|()| true)
            }),
            Action {
                name: "IsMouseOverWindowTitlebar",
                description: "Answer yes when the pointer is on the top part of a window. The desktop and the taskbar answer no",
                params: vec![],
                // The AutoHotkey version measured from the active window. The window under the pointer is what the hotkeys mean.
                handler: Box::new(move |_| {
                    let Some(window) = control.under_cursor().filter(|id| may_change(control.as_ref(), &blocked_classes.borrow(), *id)) else {
                        return Ok(false);
                    };
                    Ok(control.pointer_below_top(window).is_some_and(|distance| distance < title_options.get().titlebar_height))
                }),
            },
            self.action("ToggleWindowTransparency", "Make the window transparent, or normal again", vec![Param::optional("TransparencyValue", "-1")], move |control, window, invocation| {
                let is_transparent = control.opacity(window).is_some();
                invocation.registry.note_state(!is_transparent);
                if is_transparent {
                    return control.set_opacity(window, None).map(|()| true);
                }
                let text = invocation.text("TransparencyValue");
                let opacity = match text.trim().parse::<i32>() {
                    Ok(-1) => opacity_options.get().transparency,
                    Ok(value @ 0..=255) => value as u8,
                    _ => return Err(format!("ToggleWindowTransparency: TransparencyValue must be from 0 to 255, not \"{text}\"")),
                };
                control.set_opacity(window, Some(opacity)).map(|()| true)
            }),
            self.action("ToggleWindowFullScreen", "Make the window cover the whole screen without its frame, or put it back", vec![], move |control, window, invocation| {
                invocation.registry.note_state(!full_screen.borrow().contains_key(&window));
                toggle_full_screen(control, &full_screen, window)
            }),
            self.action("ToggleWindowFrame", "Hide the title bar of the window, or show it again", vec![], |control, window, invocation| {
                let shows = !control.has_caption(window);
                invocation.registry.note_state(shows);
                control.set_caption(window, shows).map(|()| true)
            }),
            self.action("MinimizeWindow", "Minimize the window", vec![], |control, window, _| control.minimize(window).map(|()| true)),
            self.action("CloseWindow", "Ask the window to close", vec![], |control, window, _| control.close(window).map(|()| true)),
            self.action("ToggleWindowMaximized", "Maximize the window, or restore a maximized window", vec![], |control, window, invocation| {
                let is_maximized = control.is_maximized(window);
                invocation.registry.note_state(!is_maximized);
                if is_maximized {
                    control.restore(window).map(|()| true)
                } else {
                    control.maximize(window).map(|()| true)
                }
            }),
            // BorderColor keeps its place before window, as in the config of the AutoHotkey version.
            self.action("ToggleWindowOnTop", "Keep the window above the other windows, or stop that. A window on top has a colored border. A maximized window is refused", vec![Param::optional("BorderColor", "-1")], move |control, window, invocation| {
                if control.is_topmost(window) {
                    control.set_topmost(window, false)?;
                    invocation.registry.note_state(false);
                    if let Some(borders) = &on_top_borders {
                        borders.set(window, None);
                    }
                    return Ok(true);
                }
                if control.is_maximized(window) {
                    return Ok(false);
                }
                control.set_topmost(window, true)?;
                invocation.registry.note_state(true);
                if let Some(borders) = &on_top_borders {
                    borders.set(window, Some(parse_border_color(&invocation.text("BorderColor")).unwrap_or(top_options.get().on_top_color)));
                }
                Ok(true)
            }),
            self.action("SetWindowBorderColor", "Give the window a colored border. Without a color the window gets the border of the system again", vec![Param::optional("color", "-1")], move |_, window, invocation| {
                let Some(borders) = &color_borders else {
                    return Ok(false);
                };
                let text = invocation.text("color");
                let color = parse_border_color(&text);
                if color.is_none() && text.trim() != "-1" && !text.trim().is_empty() {
                    return Err(format!("SetWindowBorderColor: {text} is no color. Write it as 0xRRGGBB"));
                }
                borders.set(window, color);
                Ok(true)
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
        opacity: RefCell<Option<u8>>,
        frameless: RefCell<bool>,
        fixed_size: RefCell<bool>,
        frame: RefCell<Option<Rect>>,
        pointer_below_top: Option<i32>,
        border: Option<bool>,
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
        fn opacity(&self, _id: WindowId) -> Option<u8> {
            *self.opacity.borrow()
        }
        fn set_opacity(&self, id: WindowId, opacity: Option<u8>) -> Result<(), String> {
            *self.opacity.borrow_mut() = opacity;
            self.note(format!("opacity {id} {opacity:?}"))
        }
        fn has_caption(&self, _id: WindowId) -> bool {
            !*self.frameless.borrow()
        }
        fn set_caption(&self, id: WindowId, caption: bool) -> Result<(), String> {
            *self.frameless.borrow_mut() = !caption;
            self.note(format!("caption {id} {caption}"))
        }
        fn has_size_border(&self, _id: WindowId) -> bool {
            !*self.fixed_size.borrow()
        }
        fn set_size_border(&self, id: WindowId, size_border: bool) -> Result<(), String> {
            *self.fixed_size.borrow_mut() = !size_border;
            self.note(format!("size border {id} {size_border}"))
        }
        fn pointer_below_top(&self, _id: WindowId) -> Option<i32> {
            self.pointer_below_top
        }
        fn is_taskbar(&self, id: WindowId) -> bool {
            Some(id) == self.taskbar
        }
        fn border_under_pointer(&self) -> Option<bool> {
            self.border
        }
        fn pointer(&self) -> Option<(i32, i32)> {
            None
        }
        fn frame(&self, _id: WindowId) -> Option<Rect> {
            *self.frame.borrow()
        }
        fn normal_frame(&self, _id: WindowId) -> Option<Rect> {
            None
        }
        fn set_frame(&self, id: WindowId, frame: Rect) -> Result<(), String> {
            *self.frame.borrow_mut() = Some(frame);
            self.note(format!("frame {id} {} {} {} {}", frame.left, frame.top, frame.width, frame.height))
        }
        fn min_size(&self, _id: WindowId) -> (i32, i32) {
            (0, 0)
        }
        fn set_border_color(&self, id: WindowId, color: Option<u32>) {
            self.done.borrow_mut().push(format!("border {id} {color:?}"));
        }
    }

    fn registry(desktop: FakeDesktop) -> (ActionRegistry, Rc<FakeDesktop>) {
        let desktop = Rc::new(desktop);
        let mut registry = ActionRegistry::default();
        registry.add_module(&WindowManagerModule { control: desktop.clone(), blocked_classes: Rc::new(RefCell::new(parse_classes("WorkerW Progman, Shell_TrayWnd"))), options: Rc::new(std::cell::Cell::new(ManagerOptions::read(|_| None))), full_screen: Rc::default(), borders: Some(Rc::new(Borders::new(desktop.clone(), None))) }).unwrap();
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
        registry.take_reports();
        assert_eq!(run(&registry, "ToggleWindowOnTop"), Ok(false), "a maximized window does not go on top");
        assert!(registry.take_reports().is_empty());
        assert_eq!(*desktop.done.borrow(), ["topmost 1 true", "border 1 Some(11193599)", "topmost 1 false", "border 1 None"]);
    }

    #[test]
    fn a_new_list_of_blocked_classes_counts_at_once() {
        let desktop = Rc::new(FakeDesktop { active: Some(1), ..FakeDesktop::default() });
        let blocked_classes = BlockedClasses::default();
        let mut registry = ActionRegistry::default();
        registry.add_module(&WindowManagerModule { control: desktop.clone(), blocked_classes: blocked_classes.clone(), options: Rc::new(std::cell::Cell::new(ManagerOptions::read(|_| None))), full_screen: Rc::default(), borders: None }).unwrap();
        assert_eq!(run(&registry, "MinimizeWindow"), Ok(true));
        blocked_classes.replace(vec![desktop.class_name(1)]);
        assert_eq!(run(&registry, "MinimizeWindow"), Ok(false));
        blocked_classes.borrow_mut().clear();
        assert_eq!(run(&registry, "MinimizeWindow"), Ok(true));
    }

    #[test]
    fn a_suspended_haribol_shows_no_active_border() {
        let borders = Borders::new(Rc::new(FakeDesktop::default()), Some(0x10));
        borders.follow(Some(3));
        borders.pause(true);
        borders.follow(Some(3));
        assert_eq!(borders.active.get(), None, "no border while Haribol is suspended");
        borders.pause(false);
        borders.follow(Some(3));
        assert_eq!(borders.active.get(), Some(3));
        borders.follow(None);
    }

    #[test]
    fn the_active_window_has_the_active_border_and_gets_its_own_color_back() {
        let (registry, desktop) = registry(FakeDesktop { active: Some(1), ..FakeDesktop::default() });
        let borders = Borders::new(desktop.clone(), Some(0xFFFFFF));
        borders.follow(Some(1));
        borders.set(1, Some(0xFF7B52));
        borders.follow(Some(2));
        borders.follow(Some(2));
        borders.follow(None);
        borders.set(1, None);
        assert_eq!(*desktop.done.borrow(), ["border 1 Some(16777215)", "border 1 Some(16777215)", "border 1 Some(16743250)", "border 2 Some(16777215)", "border 2 None", "border 1 None"]);
        // A closed window loses its color, so a new window with the same number does not get it.
        desktop.done.borrow_mut().clear();
        borders.set(3, Some(0x10));
        borders.forget_closed(|id| id != 3);
        borders.follow(Some(3));
        borders.follow(None);
        assert_eq!(*desktop.done.borrow(), ["border 3 Some(16)", "border 3 Some(16777215)", "border 3 None"]);
        // Without the active color only the own colors show.
        desktop.done.borrow_mut().clear();
        let plain = Borders::new(desktop.clone(), None);
        plain.follow(Some(1));
        plain.set(1, Some(0x10));
        assert_eq!(*desktop.done.borrow(), ["border 1 Some(16)"]);
        assert_eq!((parse_border_color("0xAACCFF"), parse_border_color("#aaccff"), parse_border_color("AACCFF"), parse_border_color("-1"), parse_border_color("red")), (Some(0xAACCFF), Some(0xAACCFF), Some(0xAACCFF), None, None));
        desktop.done.borrow_mut().clear();
        assert_eq!(run(&registry, "SetWindowBorderColor(0x102030)"), Ok(true));
        assert_eq!(run(&registry, "SetWindowBorderColor"), Ok(true));
        assert!(run(&registry, "SetWindowBorderColor(blue)").unwrap_err().contains("no color"));
        assert_eq!(*desktop.done.borrow(), ["border 1 Some(1056816)", "border 1 None"]);
    }

    #[test]
    fn transparency_and_frame_toggle() {
        let (registry, desktop) = registry(FakeDesktop { active: Some(1), ..FakeDesktop::default() });
        assert_eq!(run(&registry, "ToggleWindowTransparency"), Ok(true));
        assert_eq!(run(&registry, "ToggleWindowTransparency"), Ok(true));
        assert_eq!(run(&registry, "ToggleWindowTransparency(200)"), Ok(true));
        assert!(run(&registry, "ToggleWindowTransparency(300)").is_ok(), "a transparent window always becomes normal");
        assert!(run(&registry, "ToggleWindowTransparency(300)").unwrap_err().contains("from 0 to 255"));
        registry.take_reports();
        assert_eq!(run(&registry, "ToggleWindowFrame"), Ok(true));
        assert_eq!(run(&registry, "ToggleWindowFrame"), Ok(true));
        assert_eq!(registry.take_reports().into_iter().map(|report| report.outcome).collect::<Vec<_>>(), [crate::actions::Outcome::Off, crate::actions::Outcome::On]);
        assert_eq!(*desktop.done.borrow(), ["opacity 1 Some(120)", "opacity 1 None", "opacity 1 Some(200)", "opacity 1 None", "caption 1 false", "caption 1 true"]);
    }

    #[test]
    fn the_opacity_changes_by_steps_and_never_reaches_zero() {
        let (registry, desktop) = registry(FakeDesktop { active: Some(1), ..FakeDesktop::default() });
        for action in ["DecreaseWindowTransparency", "DecreaseWindowTransparency(200)", "DecreaseWindowTransparency", "IncreaseWindowTransparency(100, active)", "IncreaseWindowTransparency"] {
            assert_eq!(run(&registry, action), Ok(true));
        }
        assert_eq!(*desktop.done.borrow(), ["opacity 1 Some(223)", "opacity 1 Some(200)", "opacity 1 Some(168)", "opacity 1 Some(255)", "opacity 1 Some(255)"]);
        assert!(run(&registry, "DecreaseWindowTransparency(0)").unwrap_err().contains("from 1 to 255"));
    }

    #[test]
    fn the_questions_about_the_pointer_leave_out_the_taskbar() {
        let answers = |border: Option<bool>, taskbar: Option<WindowId>| {
            let (registry, _) = registry(FakeDesktop { under_cursor: Some(2), border, taskbar, ..FakeDesktop::default() });
            ["IsMouseOverTaskbar", "IsMouseOverWindowAnyBorder", "IsMouseOverWindowResizableBorder"].map(|action| run(&registry, action).unwrap())
        };
        assert_eq!((answers(None, None), answers(Some(false), None), answers(Some(true), None)), ([false; 3], [false, true, false], [false, true, true]));
        assert_eq!(answers(Some(true), Some(2)), [true, false, false]);
    }

    #[test]
    fn full_screen_puts_back_the_frame_and_the_state_of_the_window() {
        let frame = Rect { left: 10, top: 20, width: 300, height: 200 };
        let (registry, desktop) = registry(FakeDesktop { active: Some(1), frame: RefCell::new(Some(frame)), ..FakeDesktop::default() });
        assert_eq!(run(&registry, "ToggleWindowFullScreen"), Ok(true));
        assert_eq!(*desktop.done.borrow(), ["caption 1 false", "size border 1 false", "maximize 1"]);
        desktop.done.borrow_mut().clear();
        assert_eq!(run(&registry, "ToggleWindowFullScreen"), Ok(true));
        assert_eq!(*desktop.done.borrow(), ["restore 1", "caption 1 true", "size border 1 true", "frame 1 10 20 300 200"]);

        let (registry, desktop) = super::tests::registry(FakeDesktop { active: Some(1), maximized: RefCell::new(vec![1]), frameless: RefCell::new(true), ..FakeDesktop::default() });
        assert_eq!(run(&registry, "ToggleWindowFullScreen"), Ok(true));
        assert_eq!(run(&registry, "ToggleWindowFullScreen"), Ok(true));
        assert_eq!(*desktop.done.borrow(), ["restore 1", "caption 1 false", "size border 1 false", "maximize 1", "restore 1", "caption 1 false", "size border 1 true", "maximize 1"], "a maximized window without title bar comes back as it was");
    }

    #[test]
    fn the_title_bar_is_the_top_part_of_the_window_under_the_pointer() {
        let answer = |desktop: FakeDesktop| run(&registry(desktop).0, "IsMouseOverWindowTitlebar");
        assert_eq!(answer(FakeDesktop { under_cursor: Some(2), pointer_below_top: Some(10), ..FakeDesktop::default() }), Ok(true));
        assert_eq!(answer(FakeDesktop { under_cursor: Some(2), pointer_below_top: Some(-20), ..FakeDesktop::default() }), Ok(true), "the real title bar is above the content");
        assert_eq!(answer(FakeDesktop { under_cursor: Some(2), pointer_below_top: Some(32), ..FakeDesktop::default() }), Ok(false));
        assert_eq!(answer(FakeDesktop { under_cursor: Some(7), taskbar: Some(7), pointer_below_top: Some(5), ..FakeDesktop::default() }), Ok(false), "the taskbar has no title bar");
        assert_eq!(answer(FakeDesktop { pointer_below_top: Some(5), ..FakeDesktop::default() }), Ok(false));
    }
}
