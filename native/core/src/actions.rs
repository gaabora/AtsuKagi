//! The actions that hotkeys and other parts run, by their text. Each module (a plugin of the AHK version) adds its actions here.

use crate::action_text::{bind, parse_call, Param};
use crate::keys::Key;
use std::collections::BTreeMap;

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

#[derive(Default)]
pub struct ActionRegistry {
    actions: BTreeMap<String, Registered>,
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
        let call = parse_call(text);
        let Some(registered) = self.actions.get(&call.name.to_ascii_lowercase()) else {
            return Err(format!("unknown action \"{}\"", call.name));
        };
        let action = &registered.action;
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

    #[test]
    fn two_modules_cannot_have_the_same_action() {
        let (mut registry, written) = registry();
        assert!(registry.add_module(&Notes { written }).unwrap_err().contains("already"));
        assert_eq!(registry.names(), [("Notes", "Note")]);
    }
}
