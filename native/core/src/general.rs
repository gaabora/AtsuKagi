//! The actions that every module can use: conditions, key sending, and an action that does nothing.

use crate::action_text::Param;
use crate::actions::{Action, Module};
use crate::keys::Key;
use std::rc::Rc;

/// Sends keys to the programs. Each operating system has its own sender.
pub trait KeySender {
    /// One press and release of a key. Without `keep_modifiers` the modifier keys that the user holds are released for this key and pressed again after it.
    fn tap(&self, key: Key, keep_modifiers: bool) -> Result<(), String>;
}

/// Starts programs. Each operating system has its own launcher.
pub trait Launcher {
    /// Starts a command line: a program with its arguments, or a document or address that the system can open.
    fn launch(&self, command_line: &str) -> Result<(), String>;
}

pub struct GeneralModule {
    pub sender: Rc<dyn KeySender>,
    pub launcher: Rc<dyn Launcher>,
}

impl Module for GeneralModule {
    fn id(&self) -> &'static str {
        "GeneralHandlers"
    }

    fn actions(&self) -> Vec<Action> {
        let sender = self.sender.clone();
        let launcher = self.launcher.clone();
        vec![
            Action {
                name: "IfThenElse",
                description: "Run the second action when the first one answers yes; otherwise run the third one",
                params: vec![Param::required("IfActionString").action(), Param::required("ThenActionString").action(), Param::optional("ElseActionString", "").action()],
                handler: Box::new(|invocation| {
                    let answer = invocation.registry.run(&invocation.text("IfActionString"), invocation.trigger)?;
                    let next = invocation.text(if answer { "ThenActionString" } else { "ElseActionString" });
                    if next.is_empty() {
                        return Ok(false);
                    }
                    invocation.registry.run(&next, invocation.trigger)
                }),
            },
            Action {
                name: "RemapKeyTo",
                description: "Send one key in place of the hotkey",
                params: vec![Param::required("Hotkey").key(), Param::optional("keepModifiers", "0")],
                handler: Box::new(move |invocation| {
                    let name = invocation.text("Hotkey");
                    let key = Key::from_name(&name).ok_or_else(|| format!("RemapKeyTo: unknown key \"{name}\""))?;
                    sender.tap(key, invocation.flag("keepModifiers"))?;
                    Ok(true)
                }),
            },
            Action {
                name: "Run",
                description: "Start a program, or open a document or an address",
                params: vec![Param::required("cmdLine")],
                handler: Box::new(move |invocation| launcher.launch(&invocation.text("cmdLine")).map(|()| true)),
            },
            Action { name: "DoNothing", description: "Do nothing", params: vec![], handler: Box::new(|_| Ok(false)) },
        ]
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::actions::{ActionRegistry, Trigger};
    use std::cell::RefCell;

    #[derive(Default)]
    pub(crate) struct RecordingSender {
        pub sent: RefCell<Vec<(String, bool)>>,
    }

    impl KeySender for RecordingSender {
        fn tap(&self, key: Key, keep_modifiers: bool) -> Result<(), String> {
            self.sent.borrow_mut().push((key.name(), keep_modifiers));
            Ok(())
        }
    }

    #[derive(Default)]
    pub(crate) struct RecordingLauncher {
        pub started: RefCell<Vec<String>>,
    }

    impl Launcher for RecordingLauncher {
        fn launch(&self, command_line: &str) -> Result<(), String> {
            self.started.borrow_mut().push(command_line.to_string());
            Ok(())
        }
    }

    #[test]
    fn run_gives_the_whole_command_line_to_the_launcher() {
        let launcher = Rc::new(RecordingLauncher::default());
        let mut registry = ActionRegistry::default();
        registry.add_module(&GeneralModule { sender: Rc::new(RecordingSender::default()), launcher: launcher.clone() }).unwrap();
        assert_eq!(registry.run("Run(\"scrnsave.scr /s\")", &Trigger::default()), Ok(true));
        assert_eq!(*launcher.started.borrow(), ["scrnsave.scr /s"]);
    }

    fn registry() -> (ActionRegistry, Rc<RecordingSender>) {
        let sender = Rc::new(RecordingSender::default());
        let mut registry = ActionRegistry::default();
        registry.add_module(&GeneralModule { sender: sender.clone(), launcher: Rc::new(RecordingLauncher::default()) }).unwrap();
        (registry, sender)
    }

    #[test]
    fn remap_sends_one_named_key() {
        let (registry, sender) = registry();
        assert_eq!(registry.run("RemapKeyTo(NumpadDot)", &Trigger::default()), Ok(true));
        assert_eq!(registry.run("RemapKeyTo(.)", &Trigger::default()), Ok(true));
        assert_eq!(registry.run("RemapKeyTo(Media_Play_Pause, keepModifiers=1)", &Trigger::default()), Ok(true));
        assert_eq!(*sender.sent.borrow(), [("NumpadDot".to_string(), false), (".".to_string(), false), ("Media_Play_Pause".to_string(), true)]);
    }

    #[test]
    fn remap_refuses_the_send_syntax_of_autohotkey() {
        let (registry, sender) = registry();
        assert!(registry.run("RemapKeyTo({Blind} {vkE8})", &Trigger::default()).unwrap_err().contains("unknown key"));
        assert!(sender.sent.borrow().is_empty());
    }

    #[test]
    fn if_then_else_runs_one_branch() {
        let (registry, sender) = registry();
        assert_eq!(registry.run("IfThenElse(RemapKeyTo(A), RemapKeyTo(B), RemapKeyTo(C))", &Trigger::default()), Ok(true));
        assert_eq!(registry.run("IfThenElse(DoNothing, RemapKeyTo(B), RemapKeyTo(C))", &Trigger::default()), Ok(true));
        assert_eq!(registry.run("IfThenElse(DoNothing, RemapKeyTo(B))", &Trigger::default()), Ok(false));
        let names: Vec<String> = sender.sent.borrow().iter().map(|(name, _)| name.clone()).collect();
        assert_eq!(names, ["A", "B", "C"]);
    }

    #[test]
    fn a_nested_problem_names_the_whole_path() {
        let (registry, _) = registry();
        assert_eq!(registry.problems("IfThenElse(DoNothing, Missing(1), DoNothing)"), ["IfThenElse: ThenActionString: unknown action \"Missing\""]);
    }
}
