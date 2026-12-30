//! The dialog that changes the size and the place of one window with numbers and with keys. It follows `plugins/WindowResizeDialog.ahk`; each operating system draws the dialog itself.

use crate::action_text::Param;
use crate::actions::{Action, Module};
use crate::window_actions::{target, window_param, BlockedClasses, WindowControl};
use crate::WindowId;
use std::rc::Rc;

pub const LEAST_SIZE: i32 = 24;
pub const LARGEST_SIZE: i32 = 9999;

/// The settings of `[WindowResizeDialog]`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ResizeSettings {
    layout: String,
    move_modifier: String,
    step_modifier: String,
    is_precise_by_default: bool,
    precise_step: i32,
    normal_step: i32,
    repeat_delay_ms: u64,
    repeat_ms: u64,
}

/// One step of the window: how much its place or its size changes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Change {
    Move(i32, i32),
    Resize(i32, i32),
}

impl ResizeSettings {
    /// `get` reads one key of the section.
    pub fn read(get: impl Fn(&str) -> Option<String>) -> ResizeSettings {
        let text = |key: &str, default: &str| get(key).map(|value| value.trim().to_string()).filter(|value| !value.is_empty()).unwrap_or_else(|| default.to_string());
        let number = |key: &str, default: i32, least: i32| get(key).and_then(|value| value.trim().parse::<i32>().ok()).unwrap_or(default).max(least);
        ResizeSettings {
            layout: text("KeyLayout", "WASD"),
            move_modifier: text("MoveModifier", "Alt"),
            step_modifier: text("StepModifier", "Shift"),
            is_precise_by_default: get("UsePreciseModeByDefault").is_some_and(|value| crate::options::is_on_text(&value)),
            precise_step: number("PreciseStepSize", 1, 1),
            normal_step: number("NormalStepSize", 10, 1),
            repeat_delay_ms: number("RepeatDelayMs", 250, 0) as u64,
            repeat_ms: number("PollingIntervalMs", 30, 10) as u64,
        }
    }

    /// The names of the keys for up, left, down and right.
    pub fn keys(&self) -> [&'static str; 4] {
        match self.layout.to_ascii_lowercase().as_str() {
            "arrows" => ["Up", "Left", "Down", "Right"],
            "hjkl" => ["K", "H", "J", "L"],
            _ => ["W", "A", "S", "D"],
        }
    }

    /// The line of help below the fields.
    pub fn help(&self) -> String {
        format!("{}: resize {} px | {}: {} px | {}: move | combine keys for diagonals", self.layout, self.step(false), self.step_modifier, self.step(true), self.move_modifier)
    }

    fn step(&self, is_other: bool) -> i32 {
        if self.is_precise_by_default != is_other { self.precise_step } else { self.normal_step }
    }

    /// What the pressed keys do now, in the order of `keys`. `is_held` answers for Alt, Ctrl, Shift and Win. None: opposite keys or no key.
    pub fn change(&self, pressed: [bool; 4], is_held: impl Fn(&str) -> bool) -> Option<Change> {
        let [up, left, down, right] = pressed.map(i32::from);
        let step = self.step(is_held(&self.step_modifier));
        let (across, along) = ((right - left) * step, (down - up) * step);
        if (across, along) == (0, 0) {
            return None;
        }
        Some(if is_held(&self.move_modifier) { Change::Move(across, along) } else { Change::Resize(across, along) })
    }
}

/// The keys that are down, and the time of the next step while they stay down.
#[derive(Debug, Default)]
pub struct HeldKeys {
    pub pressed: [bool; 4],
    next: Option<u64>,
}

impl HeldKeys {
    /// A key went down or up. True: make one step now. The repeats of the keyboard do nothing, because the dialog has its own.
    pub fn on_key(&mut self, place: usize, is_down: bool, now: u64, settings: &ResizeSettings) -> bool {
        let is_new = is_down && !self.pressed[place];
        self.pressed[place] = is_down;
        if is_new && self.next.is_none() {
            self.next = Some(now + if settings.repeat_delay_ms == 0 { settings.repeat_ms } else { settings.repeat_delay_ms });
        } else if self.pressed == [false; 4] {
            self.next = None;
        }
        is_new
    }

    /// True when the next step of the keys that stay down is due.
    pub fn is_due(&mut self, now: u64, settings: &ResizeSettings) -> bool {
        let is_due = self.next.is_some_and(|time| time <= now);
        if is_due {
            self.next = Some(now + settings.repeat_ms);
        }
        is_due
    }

    /// How long until the next step. None: no key is down.
    pub fn wait(&self, now: u64) -> Option<u64> {
        self.next.map(|time| time.saturating_sub(now))
    }
}

pub struct ResizeDialogModule {
    pub control: Rc<dyn WindowControl>,
    pub blocked_classes: BlockedClasses,
    /// Opens the dialog for a window, or closes the open one. None: the action found no window that may change.
    pub toggle: Rc<dyn Fn(Option<WindowId>) -> bool>,
}

impl Module for ResizeDialogModule {
    fn id(&self) -> &'static str {
        "WindowResizeDialog"
    }

    fn actions(&self) -> Vec<Action> {
        let (control, blocked_classes, toggle) = (self.control.clone(), self.blocked_classes.clone(), self.toggle.clone());
        let params: Vec<Param> = vec![window_param()];
        vec![Action {
            name: "ShowResizeWindowDialog",
            description: "Change the size and the place of a window with numbers and keys. Again: close the dialog",
            params,
            handler: Box::new(move |invocation| {
                let window = target(control.as_ref(), &blocked_classes.borrow(), invocation).map_err(|problem| format!("ShowResizeWindowDialog: {problem}"))?;
                Ok(toggle(window))
            }),
        }]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settings(lines: &[(&str, &str)]) -> ResizeSettings {
        ResizeSettings::read(|key| lines.iter().find(|(name, _)| *name == key).map(|(_, value)| value.to_string()))
    }

    #[test]
    fn the_keys_resize_and_with_a_modifier_they_move_or_change_the_step() {
        let normal = settings(&[]);
        assert_eq!(normal.help(), "WASD: resize 10 px | Shift: 1 px | Alt: move | combine keys for diagonals");
        assert_eq!(normal.change([true, false, false, true], |_| false), Some(Change::Resize(10, -10)));
        assert_eq!(normal.change([false, true, true, false], |name| name == "Alt"), Some(Change::Move(-10, 10)));
        assert_eq!(normal.change([false, true, false, false], |_| true), Some(Change::Move(-1, 0)));
        assert_eq!((normal.change([true, false, true, false], |_| false), normal.change([false; 4], |_| false)), (None, None));
        let precise = settings(&[("KeyLayout", "Arrows"), ("UsePreciseModeByDefault", "1"), ("PreciseStepSize", "2"), ("NormalStepSize", "0"), ("StepModifier", "Ctrl")]);
        assert_eq!((precise.keys(), precise.help().as_str()), (["Up", "Left", "Down", "Right"], "Arrows: resize 2 px | Ctrl: 1 px | Alt: move | combine keys for diagonals"));
        assert_eq!(settings(&[("KeyLayout", "hjkl")]).keys(), ["K", "H", "J", "L"]);
    }

    #[test]
    fn a_held_key_repeats_after_the_delay() {
        let (settings, mut keys) = (settings(&[]), HeldKeys::default());
        assert!(keys.on_key(0, true, 1000, &settings) && !keys.on_key(0, true, 1100, &settings));
        assert_eq!((keys.wait(1100), keys.is_due(1249, &settings), keys.is_due(1250, &settings), keys.is_due(1260, &settings), keys.is_due(1280, &settings)), (Some(150), false, true, false, true));
        assert!(keys.on_key(3, true, 1290, &settings), "a second key makes its step at once");
        keys.on_key(0, false, 1300, &settings);
        assert_eq!((keys.pressed, keys.wait(1300)), ([false, false, false, true], Some(10)));
        keys.on_key(3, false, 1305, &settings);
        assert_eq!((keys.wait(1305), keys.is_due(9000, &settings)), (None, false));
    }
}