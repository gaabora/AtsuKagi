//! Gestures of device buttons: a button held down, a double press, and a combination (hold one button and press another, or turn a wheel). It turns the changes of the controls into names of assignments. Only this version has gestures, not the AutoHotkey version.
//! A button without a gesture acts at once. A button with one waits until it is clear what the user means, so its normal press comes later: with a hold or a combination at the release, with a double press `DOUBLE_MS` after the release.

use crate::device_bindings::is_trigger;
use crate::device_input::{Control, State};
use crate::json::Json;
use std::collections::BTreeMap;

pub const HOLD_MS: u64 = 500;
/// The longest time between the release of the first press and the second press.
pub const DOUBLE_MS: u64 = 300;

type Assignments = BTreeMap<String, Json>;

/// The control and the change of a name, for example `K20.Button01` and `hold`. A combination has none.
fn parts(key: &str) -> Option<(&str, &str)> {
    key.rsplit_once('.').filter(|_| !key.contains('+'))
}

/// The held button and the trigger of a combination, for example `K20.Button01` and `K20.WheelPositive.step`.
pub fn combination(key: &str) -> Option<(&str, &str)> {
    key.split_once('+')
}

/// True for `<button>.hold`, `<button>.double` and `<button>+<other control>.press` or `.step`.
pub fn is_gesture(key: &str) -> bool {
    let is_button = |control: &str| is_trigger(&format!("{control}.press"));
    match combination(key) {
        Some((held, other)) => is_button(held) && is_trigger(other) && !other.ends_with(".release") && parts(other).is_some_and(|(control, _)| control != held),
        None => parts(key).is_some_and(|(control, change)| matches!(change, "hold" | "double") && is_button(control)),
    }
}

/// The same button with another gesture: `press`, `hold` or `double`. None: the control is no single button.
pub fn with_gesture(key: &str, gesture: &str) -> Option<String> {
    let (control, change) = parts(key)?;
    let is_known = |name: &str| matches!(name, "press" | "hold" | "double");
    (is_known(change) && is_known(gesture)).then(|| format!("{control}.{gesture}"))
}

/// The name of a gesture for the user. `label` gives the name of a normal trigger.
pub fn gesture_label(key: &str, label: &dyn Fn(&str) -> String) -> String {
    if let Some((held, other)) = combination(key) {
        return format!("{} + {}", label(&format!("{held}.press")), label(other));
    }
    match parts(key) {
        Some((control, "hold")) => format!("{}, held", label(&format!("{control}.press"))),
        Some((control, "double")) => format!("{}, double press", label(&format!("{control}.press"))),
        _ => label(key),
    }
}

#[derive(Clone, Copy, Debug)]
enum Stage {
    /// The button is down, and it is not clear yet what the user means.
    Down { since: u64, hold_at: Option<u64> },
    /// The button is up after a short press. A second press until this time is a double press.
    Waiting { until: u64 },
    /// The button is down, but it did its work, so its release does nothing.
    Used,
}

/// The buttons in the middle of a gesture, for each input. The path is the key of the input.
#[derive(Debug, Default)]
pub struct Gestures {
    inputs: BTreeMap<String, BTreeMap<String, Stage>>,
}

/// A normal short press. Its release comes right after it.
fn tap(id: &str) -> [String; 2] {
    [format!("{id}.press"), format!("{id}.release")]
}

impl Gestures {
    pub fn clear(&mut self) {
        self.inputs.clear();
    }

    pub fn forget(&mut self, path: &str) {
        self.inputs.remove(path);
    }

    /// The names of the assignments that a change of a control asks for, in their order. A name can have no assignment.
    pub fn on_control(&mut self, path: &str, control: &Control, assignments: &Assignments) -> Vec<String> {
        let stages = self.inputs.entry(path.to_string()).or_default();
        // The program can be late with `due`.
        let mut found = due(stages, control.tick);
        let id = control.id.as_str();
        match control.state {
            State::Value => {}
            State::Release => match stages.remove(id) {
                Some(Stage::Down { since, .. }) if assignments.contains_key(&format!("{id}.double")) && control.tick < since + HOLD_MS => {
                    stages.insert(id.to_string(), Stage::Waiting { until: control.tick + DOUBLE_MS });
                }
                Some(Stage::Down { .. }) => found.extend(tap(id)),
                Some(_) => {}
                None => found.push(control.trigger()),
            },
            State::Press | State::Step => {
                let trigger = control.trigger();
                let combined = stages.iter().filter(|(held, stage)| *held != id && !matches!(stage, Stage::Waiting { .. })).map(|(held, _)| (held.clone(), format!("{held}+{trigger}"))).find(|(_, key)| assignments.contains_key(key));
                let is_second = combined.is_none() && matches!(stages.get(id), Some(Stage::Waiting { .. }));
                // The user went on with another control, so the short press before it was all. It runs first.
                stages.retain(|name, stage| {
                    let is_over = matches!(stage, Stage::Waiting { .. }) && !(is_second && name == id);
                    if is_over {
                        found.extend(tap(name));
                    }
                    !is_over
                });
                let is_press = control.state == State::Press;
                if let Some((held, key)) = combined {
                    stages.insert(held, Stage::Used);
                    if is_press {
                        stages.insert(id.to_string(), Stage::Used);
                    }
                    found.push(key);
                } else if is_second {
                    stages.insert(id.to_string(), Stage::Used);
                    found.push(format!("{id}.double"));
                } else {
                    let (has_hold, leader) = (assignments.contains_key(&format!("{id}.hold")), format!("{id}+"));
                    if is_press && (has_hold || assignments.contains_key(&format!("{id}.double")) || assignments.keys().any(|key| key.starts_with(&leader))) {
                        stages.insert(id.to_string(), Stage::Down { since: control.tick, hold_at: has_hold.then(|| control.tick + HOLD_MS) });
                    } else {
                        found.push(trigger);
                    }
                }
            }
        }
        found
    }

    /// The gestures whose time is over: the path of the input and the name of the assignment.
    pub fn due(&mut self, tick: u64) -> Vec<(String, String)> {
        self.inputs.iter_mut().flat_map(|(path, stages)| due(stages, tick).into_iter().map(|key| (path.clone(), key))).collect()
    }

    /// The time when `due` has work next.
    pub fn next(&self) -> Option<u64> {
        self.inputs.values().flat_map(BTreeMap::values).filter_map(deadline).min()
    }
}

fn deadline(stage: &Stage) -> Option<u64> {
    match stage {
        Stage::Down { hold_at, .. } => *hold_at,
        Stage::Waiting { until } => Some(*until),
        Stage::Used => None,
    }
}

fn due(stages: &mut BTreeMap<String, Stage>, tick: u64) -> Vec<String> {
    let mut over: Vec<(u64, String)> = stages.iter().filter_map(|(id, stage)| deadline(stage).filter(|time| *time <= tick).map(|time| (time, id.clone()))).collect();
    over.sort();
    over.into_iter().flat_map(|(_, id)| match stages.remove(&id) {
        Some(Stage::Down { .. }) => {
            let key = format!("{id}.hold");
            stages.insert(id, Stage::Used);
            vec![key]
        }
        _ => tap(&id).to_vec(),
    }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIRST: &str = "K20.Button01";
    const SECOND: &str = "K20.Button02";

    struct Scene {
        gestures: Gestures,
        assignments: Assignments,
    }

    impl Scene {
        fn new(keys: &[&str]) -> Scene {
            Scene { gestures: Gestures::default(), assignments: keys.iter().map(|key| (key.to_string(), Json::Null)).collect() }
        }

        fn kept(&self, keys: Vec<String>) -> Vec<String> {
            keys.into_iter().filter(|key| self.assignments.contains_key(key)).collect()
        }

        /// The assignments that run.
        fn change(&mut self, id: &str, state: State, tick: u64) -> Vec<String> {
            let found = self.gestures.on_control("INPUT", &Control::new("input", tick, id, state, 1), &self.assignments);
            self.kept(found)
        }

        fn press(&mut self, id: &str, tick: u64) -> Vec<String> {
            self.change(id, State::Press, tick)
        }

        fn release(&mut self, id: &str, tick: u64) -> Vec<String> {
            self.change(id, State::Release, tick)
        }

        fn due(&mut self, tick: u64) -> Vec<String> {
            let found = self.gestures.due(tick).into_iter().map(|(_, key)| key).collect();
            self.kept(found)
        }
    }

    const NOTHING: [&str; 0] = [];

    #[test]
    fn a_button_without_a_gesture_acts_at_once() {
        let mut scene = Scene::new(&["K20.Button01.press", "K20.Button01.release", "K20.Button02.hold"]);
        assert_eq!(scene.press(FIRST, 0), ["K20.Button01.press"]);
        assert_eq!((scene.gestures.next(), scene.release(FIRST, 5000)), (None, vec!["K20.Button01.release".to_string()]));
    }

    #[test]
    fn a_hold_runs_while_the_button_is_down_and_a_short_press_at_the_release() {
        let mut scene = Scene::new(&["K20.Button01.press", "K20.Button01.release", "K20.Button01.hold"]);
        assert_eq!(scene.press(FIRST, 100), NOTHING);
        assert_eq!(scene.gestures.next(), Some(100 + HOLD_MS));
        assert_eq!(scene.due(99 + HOLD_MS), NOTHING);
        assert_eq!(scene.due(100 + HOLD_MS), ["K20.Button01.hold"]);
        assert_eq!((scene.gestures.next(), scene.release(FIRST, 2000)), (None, Vec::new()));
        scene.press(FIRST, 3000);
        assert_eq!(scene.release(FIRST, 3100), ["K20.Button01.press", "K20.Button01.release"]);
        // The program was late: the release tells of the hold too.
        scene.press(FIRST, 4000);
        assert_eq!(scene.release(FIRST, 4000 + HOLD_MS), ["K20.Button01.hold"]);
    }

    #[test]
    fn a_double_press_runs_at_the_second_press_and_one_press_after_the_wait() {
        let mut scene = Scene::new(&["K20.Button01.press", "K20.Button01.double"]);
        assert_eq!([scene.press(FIRST, 0), scene.release(FIRST, 80)], [NOTHING, NOTHING]);
        assert_eq!(scene.press(FIRST, 200), ["K20.Button01.double"]);
        assert_eq!((scene.release(FIRST, 260), scene.gestures.next()), (Vec::new(), None));
        scene.press(FIRST, 1000);
        scene.release(FIRST, 1080);
        assert_eq!(scene.gestures.next(), Some(1080 + DOUBLE_MS));
        assert_eq!(scene.due(1080 + DOUBLE_MS), ["K20.Button01.press"]);
        // The second press comes too late, and the program was late too.
        scene.press(FIRST, 2000);
        scene.release(FIRST, 2080);
        assert_eq!(scene.press(FIRST, 2081 + DOUBLE_MS), ["K20.Button01.press"]);
        // A long press is no part of a double press.
        assert_eq!(scene.release(FIRST, 9000), ["K20.Button01.press"]);
    }

    #[test]
    fn another_button_ends_the_wait_and_the_order_stays() {
        let mut scene = Scene::new(&["K20.Button01.press", "K20.Button01.double", "K20.Button02.press"]);
        scene.press(FIRST, 0);
        scene.release(FIRST, 50);
        assert_eq!(scene.press(SECOND, 100), ["K20.Button01.press", "K20.Button02.press"]);
        assert_eq!(scene.gestures.next(), None);
    }

    #[test]
    fn a_combination_runs_instead_of_both_buttons() {
        let mut scene = Scene::new(&["K20.Button01.press", "K20.Button01.hold", "K20.Button02.press", "K20.Button02.release", "K20.Button01+K20.Button02.press", "K20.Button01+K20.WheelPositive.step"]);
        scene.press(FIRST, 0);
        assert_eq!(scene.press(SECOND, 100), ["K20.Button01+K20.Button02.press"]);
        assert_eq!([scene.release(SECOND, 150), scene.due(5000)], [NOTHING, NOTHING]);
        assert_eq!(scene.change("K20.WheelPositive", State::Step, 5001), ["K20.Button01+K20.WheelPositive.step"], "the button is still down");
        assert_eq!(scene.release(FIRST, 5100), NOTHING);
        // The order of the buttons counts, and without the first button the second one is normal.
        assert_eq!(scene.press(SECOND, 6000), ["K20.Button02.press"]);
        scene.press(FIRST, 6010);
        assert_eq!(scene.release(SECOND, 6020), ["K20.Button02.release"]);
        assert_eq!(scene.release(FIRST, 6030), ["K20.Button01.press"]);
    }

    #[test]
    fn a_stopped_input_forgets_its_gestures() {
        let mut scene = Scene::new(&["K20.Button01.hold"]);
        scene.press(FIRST, 0);
        scene.gestures.forget("OTHER");
        assert!(scene.gestures.next().is_some());
        scene.gestures.forget("INPUT");
        assert_eq!((scene.gestures.next(), scene.due(9000)), (None, Vec::new()));
    }

    #[test]
    fn names_of_gestures() {
        for key in ["K20.Button01.hold", "Custom.Chord_Win_D.double", "HID.R01.P000C.L0000.U00E9.hold", "Key.SC001E.VK41.E0+Key.SC001F.VK53.E0.press", "Mouse.Button4+Mouse.WheelPositive.step"] {
            assert!(is_gesture(key) && !is_trigger(key), "{key}");
        }
        for key in ["K20.Button01.press", "K20.WheelPositive.hold", "K20.Button20.hold", "K20.Button01+K20.Button02.release", "K20.Button01+K20.Button02.hold", "K20.Button01+K20.Button01.press", "K20.WheelPositive+K20.Button01.press", "K20.Button01+K20.Button02+K20.Button03.press", "+", "hold", ""] {
            assert!(!is_gesture(key), "{key}");
        }
        assert_eq!(with_gesture("K20.Button01.press", "hold").as_deref(), Some("K20.Button01.hold"));
        assert_eq!(with_gesture("K20.Button01.hold", "press").as_deref(), Some("K20.Button01.press"));
        for (key, gesture) in [("K20.WheelPositive.step", "hold"), ("K20.Button01+K20.Button02.press", "hold"), ("K20.Button01.press", "step"), ("", "hold")] {
            assert_eq!(with_gesture(key, gesture), None);
        }
        let label = |key: &str| gesture_label(key, &|key| format!("<{key}>"));
        assert_eq!([label("A.hold"), label("A.double"), label("A+B.step"), label("A.press")], ["<A.press>, held", "<A.press>, double press", "<A.press> + <B.step>", "<A.press>"]);
    }
}
