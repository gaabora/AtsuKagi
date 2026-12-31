//! The actions that hotkeys and other parts run, by their text. Each module (a plugin of the AHK version) adds its actions here.

use crate::action_text::{bind, parse_call, Param};
use crate::keys::Key;
use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, VecDeque};

/// Reports that nobody takes. The oldest ones go away.
const MAX_REPORTS: usize = 32;

/// Ok(true) and Ok(false) are the answer of the action for `IfThenElse`. Err is a sentence for the user.
pub type ActionResult = Result<bool, String>;

/// What started an action.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Trigger {
    /// The key of the hotkey, for actions that wait for its release.
    pub key: Option<Key>,
    pub hotkey_text: String,
}

/// One run of an action, with its values.
pub struct Invocation<'a> {
    pub registry: &'a ActionRegistry,
    pub trigger: &'a Trigger,
    params: &'a [Param],
    values: Vec<Option<String>>,
}

impl Invocation<'_> {
    /// The value of a parameter, or its default. An unknown name gives an empty text.
    pub fn text(&self, name: &str) -> String {
        let Some(place) = self.params.iter().position(|param| param.name.eq_ignore_ascii_case(name)) else {
            return String::new();
        };
        self.values[place].clone().or_else(|| self.params[place].default.map(str::to_string)).unwrap_or_default()
    }

    pub fn flag(&self, name: &str) -> bool {
        !matches!(self.text(name).to_ascii_lowercase().as_str(), "" | "0" | "false" | "no" | "off")
    }
}

pub type Handler = Box<dyn Fn(&Invocation) -> ActionResult>;

pub struct Action {
    pub name: &'static str,
    pub description: &'static str,
    pub params: Vec<Param>,
    pub handler: Handler,
}

/// A part of the app with its own actions. The AHK version calls it a plugin.
pub trait Module {
    fn id(&self) -> &'static str;
    fn actions(&self) -> Vec<Action>;
}

struct Registered {
    module: &'static str,
    action: Action,
}

/// Who started an action. An automation has a switch of its own for the notes about its failures.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Source {
    User,
    Automation,
}

/// What an action did. On and Off come from actions that change a state (`ActionRegistry::note_state`).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outcome {
    Done,
    Failed(String),
    On,
    Off,
}

/// The result of one action, for the feedback (`feedback.rs`). Only the outer action makes a report, also when it ran other actions.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Report {
    pub action: String,
    /// The last action that ran inside, or the action itself: for `IfThenElse(IsX, A, B)` it is A or B.
    pub leaf: String,
    pub outcome: Outcome,
    pub source: Source,
    /// The user has a message about this failure already.
    pub is_told: bool,
}

/// The run that works now, and the reports of the runs that ended.
#[derive(Default)]
struct RunLog {
    depth: Cell<u32>,
    leaf: RefCell<String>,
    state: Cell<Option<bool>>,
    is_told: Cell<bool>,
    /// The last outer run made a report, so `mark_told` after the run is about it.
    has_last: Cell<bool>,
    reports: RefCell<VecDeque<Report>>,
}

#[derive(Default)]
pub struct ActionRegistry {
    actions: BTreeMap<String, Registered>,
    log: RunLog,
}

impl ActionRegistry {
    /// Adds all actions of a module. Two actions cannot have the same name; upper and lower case are the same.
    pub fn add_module(&mut self, module: &dyn Module) -> Result<(), String> {
        for action in module.actions() {
            let key = action.name.to_ascii_lowercase();
            if let Some(known) = self.actions.get(&key) {
                return Err(format!("the action {} of {} is already an action of {}", action.name, module.id(), known.module));
            }
            self.actions.insert(key, Registered { module: module.id(), action });
        }
        Ok(())
    }

    /// Module and action names, sorted by action name.
    pub fn names(&self) -> Vec<(&'static str, &'static str)> {
        self.actions.values().map(|registered| (registered.module, registered.action.name)).collect()
    }

    pub fn has(&self, name: &str) -> bool {
        self.actions.contains_key(&name.to_ascii_lowercase())
    }

    /// The name of an action as it is registered, and its parameters.
    pub fn params_of(&self, name: &str) -> Option<(&'static str, &[Param])> {
        self.actions.get(&name.to_ascii_lowercase()).map(|registered| (registered.action.name, registered.action.params.as_slice()))
    }

    /// Checks an action text without running it. Each problem is a full sentence.
    pub fn problems(&self, text: &str) -> Vec<String> {
        if text.trim().is_empty() {
            return vec!["the action is empty".to_string()];
        }
        let call = parse_call(text);
        let Some(registered) = self.actions.get(&call.name.to_ascii_lowercase()) else {
            return vec![format!("unknown action \"{}\"", call.name)];
        };
        let action = &registered.action;
        let (values, mut problems) = bind(action.name, &call.arguments, &action.params);
        for (param, value) in action.params.iter().zip(&values) {
            if let (true, Some(nested)) = (param.is_action, value) {
                problems.extend(self.problems(nested).into_iter().map(|problem| format!("{}: {}: {problem}", action.name, param.name)));
            }
            if let (true, Some(name)) = (param.is_key, value) {
                if Key::from_name(name).is_none() {
                    problems.push(format!("{}: {}: unknown key \"{name}\"", action.name, param.name));
                }
            }
        }
        problems
    }

    /// The name of the action of a text as it is registered, and the value of one of its parameters when the action has this parameter. None: the action is unknown.
    pub fn value_of(&self, text: &str, param_name: &str) -> Option<(&'static str, Option<String>)> {
        let call = parse_call(text);
        let action = &self.actions.get(&call.name.to_ascii_lowercase())?.action;
        let (values, _) = bind(action.name, &call.arguments, &action.params);
        let value = action.params.iter().position(|param| param.name.eq_ignore_ascii_case(param_name)).and_then(|place| values.get(place).cloned().flatten().or_else(|| action.params[place].default.map(str::to_string)));
        Some((action.name, value))
    }

    /// The actions that run without a value, sorted by name.
    pub fn names_without_values(&self) -> Vec<&'static str> {
        self.actions.values().map(|registered| &registered.action).filter(|action| action.params.iter().all(|param| param.default.is_some())).map(|action| action.name).collect()
    }

    /// True when the text runs this action with only its defaults.
    pub fn is_default_call(&self, text: &str, name: &str) -> bool {
        let call = parse_call(text);
        let Some(registered) = self.actions.get(&call.name.to_ascii_lowercase()).filter(|_| call.name.eq_ignore_ascii_case(name)) else {
            return false;
        };
        let (values, problems) = bind(registered.action.name, &call.arguments, &registered.action.params);
        problems.is_empty() && registered.action.params.iter().zip(&values).all(|(param, value)| value.is_none() || value.as_deref() == param.default)
    }

    pub fn run(&self, text: &str, trigger: &Trigger) -> ActionResult {
        self.run_from(Source::User, text, trigger)
    }

    /// Every caller comes through here, so this is the one place that knows the result of each action. The source of an action inside another one does not count.
    pub fn run_from(&self, source: Source, text: &str, trigger: &Trigger) -> ActionResult {
        let log = &self.log;
        let is_outer = log.depth.get() == 0;
        if is_outer {
            log.is_told.set(false);
        }
        log.depth.set(log.depth.get() + 1);
        let result = self.run_one(text, trigger);
        log.depth.set(log.depth.get() - 1);
        if is_outer {
            self.report(source, text, &result);
        }
        result
    }

    /// An action that turned something on or off tells it. The feedback says on or off then, and not only done.
    pub fn note_state(&self, is_on: bool) {
        self.log.state.set(Some(is_on));
    }

    /// The user got a message about the failure of the run that works now, or of the last one. The feedback shows no second text.
    pub fn mark_told(&self) {
        if self.log.depth.get() > 0 {
            self.log.is_told.set(true);
        } else if let (true, Some(report)) = (self.log.has_last.get(), self.log.reports.borrow_mut().back_mut()) {
            report.is_told = true;
        }
    }

    /// The results since the last call, the oldest first.
    pub fn take_reports(&self) -> Vec<Report> {
        self.log.has_last.set(false);
        self.log.reports.take().into()
    }

    fn report(&self, source: Source, text: &str, result: &ActionResult) {
        let log = &self.log;
        let leaf = log.leaf.borrow().clone();
        let outcome = match (result, log.state.get()) {
            (Err(problem), _) => Some(Outcome::Failed(problem.clone())),
            (Ok(_), Some(is_on)) => Some(if is_on { Outcome::On } else { Outcome::Off }),
            (Ok(true), None) => Some(Outcome::Done),
            // The answer no: there was nothing to do.
            (Ok(false), None) => None,
        };
        // A changed key is typing, not an action of the user.
        let outcome = outcome.filter(|_| leaf != "RemapKeyTo");
        log.has_last.set(outcome.is_some());
        if let Some(outcome) = outcome {
            let name = parse_call(text).name;
            let action = self.params_of(&name).map_or(name, |(known, _)| known.to_string());
            let mut reports = log.reports.borrow_mut();
            if reports.len() >= MAX_REPORTS {
                reports.pop_front();
            }
            reports.push_back(Report { action, leaf, outcome, source, is_told: log.is_told.get() });
        }
    }

    fn run_one(&self, text: &str, trigger: &Trigger) -> ActionResult {
        let call = parse_call(text);
        self.log.state.set(None);
        let Some(registered) = self.actions.get(&call.name.to_ascii_lowercase()) else {
            self.log.leaf.replace(call.name.clone());
            return Err(format!("unknown action \"{}\"", call.name));
        };
        let action = &registered.action;
        self.log.leaf.replace(action.name.to_string());
        let (values, problems) = bind(action.name, &call.arguments, &action.params);
        if let Some(problem) = problems.into_iter().next() {
            return Err(problem);
        }
        (action.handler)(&Invocation { registry: self, trigger, params: &action.params, values })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use std::rc::Rc;

    struct Notes {
        written: Rc<RefCell<Vec<String>>>,
    }

    impl Module for Notes {
        fn id(&self) -> &'static str {
            "Notes"
        }

        fn actions(&self) -> Vec<Action> {
            let written = self.written.clone();
            vec![Action {
                name: "Note",
                description: "Keeps a text",
                params: vec![Param::required("text"), Param::optional("times", "1")],
                handler: Box::new(move |invocation| {
                    let times: usize = invocation.text("times").parse().map_err(|_| "Note: times must be a number".to_string())?;
                    for _ in 0..times {
                        written.borrow_mut().push(invocation.text("text"));
                    }
                    Ok(times > 0)
                }),
            }]
        }
    }

    fn registry() -> (ActionRegistry, Rc<RefCell<Vec<String>>>) {
        let written = Rc::new(RefCell::new(Vec::new()));
        let mut registry = ActionRegistry::default();
        registry.add_module(&Notes { written: written.clone() }).unwrap();
        (registry, written)
    }

    #[test]
    fn an_action_runs_with_values_and_defaults() {
        let (registry, written) = registry();
        assert_eq!(registry.run("Note(hello)", &Trigger::default()), Ok(true));
        assert_eq!(registry.run("note(times=2, text=\"a, b\")", &Trigger::default()), Ok(true));
        assert_eq!(registry.run("Note(quiet, 0)", &Trigger::default()), Ok(false));
        assert_eq!(*written.borrow(), ["hello", "a, b", "a, b"]);
    }

    #[test]
    fn problems_are_found_without_a_run() {
        let (registry, written) = registry();
        assert_eq!(registry.problems("Missing(1)"), ["unknown action \"Missing\""]);
        assert_eq!(registry.problems("Note"), ["Note: text needs a value"]);
        assert_eq!(registry.problems(" "), ["the action is empty"]);
        assert!(registry.problems("Note(ok)").is_empty());
        assert_eq!(registry.run("Note", &Trigger::default()), Err("Note: text needs a value".to_string()));
        assert!(written.borrow().is_empty());
    }

    /// `Turn(on)` tells a state, `Both(first, second)` runs two actions.
    struct Switches;

    impl Module for Switches {
        fn id(&self) -> &'static str {
            "Switches"
        }

        fn actions(&self) -> Vec<Action> {
            vec![Action {
                name: "Turn",
                description: "",
                params: vec![Param::required("state")],
                handler: Box::new(|invocation| {
                    invocation.registry.note_state(invocation.flag("state"));
                    Ok(false)
                }),
            }, Action {
                name: "Both",
                description: "",
                params: vec![Param::required("first").action(), Param::required("second").action()],
                handler: Box::new(|invocation| {
                    let _ = invocation.registry.run(&invocation.text("first"), invocation.trigger);
                    invocation.registry.run_from(Source::Automation, &invocation.text("second"), invocation.trigger)
                }),
            }, Action { name: "RemapKeyTo", description: "", params: vec![], handler: Box::new(|_| Ok(true)) }]
        }
    }

    #[test]
    fn only_the_outer_action_makes_one_report() {
        let (mut registry, _) = registry();
        registry.add_module(&Switches).unwrap();
        let outcome = |text: &str| {
            let _ = registry.run(text, &Trigger::default());
            let reports = registry.take_reports();
            assert!(reports.len() <= 1, "{reports:?}");
            reports.into_iter().next().map(|report| (report.action, report.leaf, report.outcome, report.source))
        };
        let told = |action: &str, leaf: &str, outcome: Outcome| Some((action.to_string(), leaf.to_string(), outcome, Source::User));
        assert_eq!(outcome("note(a)"), told("Note", "Note", Outcome::Done));
        assert_eq!(outcome("Note(a, 0)"), None);
        assert_eq!((outcome("Turn(1)"), outcome("Turn(0)")), (told("Turn", "Turn", Outcome::On), told("Turn", "Turn", Outcome::Off)));
        assert_eq!(outcome("Both(Note(a), Turn(1))"), told("Both", "Turn", Outcome::On));
        // The state of the first action does not count for the second one.
        assert_eq!(outcome("Both(Turn(1), Note(a))"), told("Both", "Note", Outcome::Done));
        assert_eq!(outcome("Both(Note(a), Missing)"), told("Both", "Missing", Outcome::Failed("unknown action \"Missing\"".to_string())));
        assert_eq!(outcome("Note"), told("Note", "Note", Outcome::Failed("Note: text needs a value".to_string())));
        assert_eq!((outcome("RemapKeyTo"), outcome("Both(Note(a), RemapKeyTo)")), (None, None));
    }

    #[test]
    fn a_told_failure_is_marked_and_old_reports_go() {
        let (registry, _) = registry();
        let run = |text: &str| registry.run_from(Source::Automation, text, &Trigger::default());
        let _ = (run("Note(a)"), run("Note"));
        registry.mark_told();
        let told: Vec<bool> = registry.take_reports().iter().map(|report| report.is_told).collect();
        assert_eq!(told, [false, true]);
        // The last run has no report, so the mark is for nobody.
        let _ = (run("Note(a)"), run("Note(a, 0)"));
        registry.mark_told();
        assert!(!registry.take_reports()[0].is_told);
        for _ in 0..MAX_REPORTS + 5 {
            let _ = run("Note(a)");
        }
        assert_eq!((registry.take_reports().len(), registry.take_reports().len()), (MAX_REPORTS, 0));
    }

    #[test]
    fn two_modules_cannot_have_the_same_action() {
        let (mut registry, written) = registry();
        assert!(registry.add_module(&Notes { written }).unwrap_err().contains("already"));
        assert_eq!(registry.names(), [("Notes", "Note")]);
    }
}
