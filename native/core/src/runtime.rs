//! Joins the parts: it subscribes hotkeys to the input engine and runs their actions.

use crate::action_text::Param;
use crate::actions::{Action, ActionRegistry, ActionResult, Module, Trigger};
use crate::config::Ini;
use crate::hotkey::Hotkey;
use crate::hotkey_exclusions::ExclusionSource;
use crate::input::{BindingId, Condition, InputEngine};
use crate::key_hints::{Hint, HintHotkey};
use std::collections::BTreeMap;
use std::rc::Rc;
use std::sync::{Arc, Mutex, MutexGuard};

pub type SharedEngine = Arc<Mutex<InputEngine>>;

/// Locks the engine. A panic in another thread must not stop the keyboard, so a poisoned lock is used as it is.
pub fn lock(engine: &SharedEngine) -> MutexGuard<'_, InputEngine> {
    engine.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// The actions of the app itself.
pub struct AppModule {
    pub engine: SharedEngine,
    /// Ends the program and starts it again. It only asks for it: an action still runs.
    pub reload: Rc<dyn Fn()>,
}

impl Module for AppModule {
    fn id(&self) -> &'static str {
        "App"
    }

    fn actions(&self) -> Vec<Action> {
        let engine = self.engine.clone();
        let reload = self.reload.clone();
        let reload = Action {
            name: "ReloadApp",
            description: "Start Haribol again",
            params: Vec::<Param>::new(),
            handler: Box::new(move |_| {
                reload();
                Ok(true)
            }),
        };
        let suspend = Action {
            name: "ToggleAppSuspend",
            description: "Turn all hotkeys off or on again",
            params: Vec::<Param>::new(),
            handler: Box::new(move |invocation| {
                let mut engine = lock(&engine);
                let suspended = !engine.is_suspended();
                engine.set_suspended(suspended);
                // On means that the hotkeys work.
                invocation.registry.note_state(!suspended);
                Ok(suspended)
            }),
        };
        vec![reload, suspend]
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Bound {
    pub hotkey_text: String,
    pub action_text: String,
    pub trigger: Trigger,
}

pub struct Runtime {
    pub registry: ActionRegistry,
    engine: SharedEngine,
    bound: BTreeMap<BindingId, Bound>,
    /// The windows where a hotkey is off. The engine has the same checks; the key hints ask them too.
    conditions: BTreeMap<BindingId, Condition>,
    /// The hotkeys that came from the config.
    from_config: Vec<BindingId>,
    /// Reads the windows for the hotkeys that are off in some windows (`HOTKEY_EXCLUSIONS`). None: every hotkey works in every window.
    pub exclusions: Option<ExclusionSource>,
}

impl Runtime {
    pub fn new(registry: ActionRegistry, engine: SharedEngine) -> Runtime {
        Runtime { registry, engine, bound: BTreeMap::new(), conditions: BTreeMap::new(), from_config: Vec::new(), exclusions: None }
    }

    pub fn registry(&self) -> &ActionRegistry {
        &self.registry
    }

    /// Subscribes one hotkey to one action. Nothing is subscribed when the hotkey or the action has a problem.
    pub fn bind(&mut self, hotkey_text: &str, action_text: &str, condition: Option<Condition>, always: bool) -> Result<BindingId, Vec<String>> {
        let hotkey = Hotkey::parse(hotkey_text).map_err(|problem| vec![problem])?;
        let problems = self.registry.problems(action_text);
        if !problems.is_empty() {
            return Err(problems);
        }
        let trigger = Trigger { key: Some(hotkey.key), hotkey_text: hotkey_text.to_string() };
        let id = lock(&self.engine).subscribe(hotkey, condition.clone(), always);
        self.conditions.extend(condition.map(|condition| (id, condition)));
        self.bound.insert(id, Bound { hotkey_text: hotkey_text.to_string(), action_text: action_text.to_string(), trigger });
        Ok(id)
    }

    pub fn unbind(&mut self, id: BindingId) -> bool {
        lock(&self.engine).unsubscribe(id);
        self.conditions.remove(&id);
        self.bound.remove(&id).is_some()
    }

    /// Subscribes the hotkeys of `[HOTKEYS]` and the two hotkeys of the app in `[GENERAL]`. Returns one sentence for each line that was skipped and for each problem of the window exclusions of a hotkey.
    pub fn bind_config(&mut self, ini: &Ini) -> Vec<String> {
        let mut skipped = Vec::new();
        let app_hotkeys = [("ReloadAppHotkey", "ReloadApp"), ("SuspendAppHotkey", "ToggleAppSuspend")].into_iter().filter_map(|(key, action)| ini.get("GENERAL", key).filter(|text| !text.is_empty()).map(|text| (text.to_string(), action.to_string(), true)));
        let hotkeys = ini.section("HOTKEYS").iter().map(|(hotkey, action)| (hotkey.clone(), action.clone(), false));
        for (hotkey_text, action_text, always) in app_hotkeys.chain(hotkeys) {
            // The hotkeys of the app work in every window.
            let (condition, problems) = match (&self.exclusions, always) {
                (Some(source), false) => {
                    let (action_name, window_value) = self.registry.value_of(&action_text, "window").unwrap_or_default();
                    source.condition(ini, &hotkey_text, action_name, window_value.as_deref())
                }
                _ => (None, Vec::new()),
            };
            skipped.extend(problems);
            match self.bind(&hotkey_text, &action_text, condition, always) {
                Ok(id) => self.from_config.push(id),
                Err(problems) => skipped.push(format!("{hotkey_text} = {action_text}: {}", problems.join("; "))),
            }
        }
        skipped
    }

    /// The config changed: its hotkeys are subscribed again. The new ones come before the old ones go, so no key gets through in between.
    pub fn rebind_config(&mut self, ini: &Ini) -> Vec<String> {
        let old = std::mem::take(&mut self.from_config);
        let skipped = self.bind_config(ini);
        for id in old {
            self.unbind(id);
        }
        skipped
    }

    pub fn bound(&self, id: BindingId) -> Option<&Bound> {
        self.bound.get(&id)
    }

    /// The subscribed hotkeys for the key hints, the oldest first.
    pub fn hint_hotkeys(&self) -> Vec<HintHotkey> {
        let entries = self.bound.iter().filter_map(|(id, bound)| {
            let remap_target = self.registry.value_of(&bound.action_text, "Hotkey").filter(|(name, _)| *name == "RemapKeyTo").and_then(|(_, target)| target);
            Some(HintHotkey { hotkey: Hotkey::parse(&bound.hotkey_text).ok()?, condition: self.conditions.get(id).cloned(), hint: Hint::of_action(&bound.action_text, remap_target.as_deref()) })
        });
        entries.collect()
    }

    /// The text and the action of each subscribed hotkey, the oldest first.
    pub fn hotkey_texts(&self) -> Vec<(&str, &str)> {
        self.bound.values().map(|bound| (bound.hotkey_text.as_str(), bound.action_text.as_str())).collect()
    }

    pub fn bound_count(&self) -> usize {
        self.bound.len()
    }

    /// Runs an action text that comes from no hotkey, for example from the quick panel of the overview.
    pub fn run(&self, action_text: &str) -> ActionResult {
        self.registry.run(action_text, &Trigger { key: None, hotkey_text: String::new() })
    }

    /// Runs the action of a hotkey that fired. None when the hotkey is not subscribed any more.
    pub fn fire(&self, id: BindingId) -> Option<ActionResult> {
        let bound = self.bound.get(&id)?;
        Some(self.registry.run(&bound.action_text, &bound.trigger))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::general::tests::RecordingSender;
    use crate::general::GeneralModule;
    use crate::input::KeyEvent;
    use crate::keys::Key;

    fn runtime() -> (Runtime, SharedEngine, Rc<RecordingSender>) {
        let engine = SharedEngine::default();
        let sender = Rc::new(RecordingSender::default());
        let mut registry = ActionRegistry::default();
        registry.add_module(&AppModule { engine: engine.clone(), reload: Rc::new(|| {}) }).unwrap();
        registry.add_module(&GeneralModule { sender: sender.clone(), launcher: Rc::new(crate::general::tests::RecordingLauncher::default()), notices: Rc::new(crate::notice::NoNotices), is_in_list: Rc::new(|_| false) }).unwrap();
        (Runtime::new(registry, engine.clone()), engine, sender)
    }

    fn press(engine: &SharedEngine, name: &str) -> Vec<BindingId> {
        lock(engine).on_event(KeyEvent::press(Key::from_name(name).unwrap())).fired
    }

    fn release(engine: &SharedEngine, name: &str) {
        lock(engine).on_event(KeyEvent::release(Key::from_name(name).unwrap()));
    }

    #[test]
    fn the_config_subscribes_what_the_core_knows_and_names_the_rest() {
        let (mut runtime, engine, sender) = runtime();
        let ini = Ini::parse("[GENERAL]\nSuspendAppHotkey=^#!Esc\n[HOTKEYS]\n>!J=RemapKeyTo(1)\n#Enter=ToggleWindowMaximized\n+!^LWin=RemapKeyTo({Blind} {vkE8})\nNoSuchKey=DoNothing\nXButton1=RemapKeyTo(Backspace)\n");
        let skipped = runtime.bind_config(&ini);
        assert_eq!(runtime.bound_count(), 3);
        assert_eq!(skipped.len(), 3, "{skipped:?}");
        assert!(skipped[0].contains("unknown action \"ToggleWindowMaximized\""));
        assert!(skipped[1].contains("RemapKeyTo: Hotkey: unknown key \"{Blind} {vkE8}\""));
        assert!(skipped[2].contains("unknown key \"NoSuchKey\""));

        press(&engine, "RAlt");
        let fired = press(&engine, "J");
        assert_eq!(fired.len(), 1);
        assert_eq!(runtime.fire(fired[0]), Some(Ok(true)));
        assert_eq!(sender.sent.borrow()[0], ("1".to_string(), false));
        assert_eq!(runtime.bound(fired[0]).unwrap().trigger.key, Key::from_name("J"));
    }

    #[test]
    fn hotkeys_are_added_and_removed_at_run_time() {
        let (mut runtime, engine, sender) = runtime();
        assert!(press(&engine, "F5").is_empty());
        release(&engine, "F5");
        let id = runtime.bind("F5", "RemapKeyTo(F6)", None, false).unwrap();
        assert_eq!(press(&engine, "F5"), [id]);
        release(&engine, "F5");
        assert!(runtime.unbind(id) && !runtime.unbind(id));
        assert!(press(&engine, "F5").is_empty());
        assert_eq!(runtime.fire(id), None);
        assert!(sender.sent.borrow().is_empty());
        assert!(runtime.bind("F5", "Missing", None, false).is_err());
        assert!(lock(&engine).is_empty());
    }

    #[test]
    fn a_changed_config_gives_the_hotkeys_of_the_new_text() {
        let (mut runtime, engine, _) = runtime();
        runtime.bind("F5", "DoNothing", None, false).unwrap();
        runtime.bind_config(&Ini::parse("[HOTKEYS]\nF1=DoNothing\nF2=RemapKeyTo(A)\n"));
        assert_eq!(press(&engine, "F1").len(), 1);
        assert_eq!(runtime.rebind_config(&Ini::parse("[HOTKEYS]\nF2=RemapKeyTo(B)\nF3=Missing\n")).len(), 1);
        assert_eq!(runtime.bound_count(), 2, "a hotkey that is not from the config stays");
        let (first, second, fixed) = (press(&engine, "F1"), press(&engine, "F2"), press(&engine, "F5"));
        assert!(first.is_empty() && fixed.len() == 1);
        assert_eq!(second.iter().map(|id| runtime.bound(*id).unwrap().action_text.as_str()).collect::<Vec<_>>(), ["RemapKeyTo(B)"]);
    }

    #[test]
    fn the_key_hints_get_the_hotkeys_with_their_conditions() {
        let (mut runtime, _, _) = runtime();
        runtime.bind_config(&Ini::parse("[HOTKEYS]\n>!J=RemapKeyTo(Hotkey=1)\n#E=DoNothing\nF9=Missing\n"));
        let off = runtime.bind("#F", "DoNothing", Some(Arc::new(|| false)), false).unwrap();
        let hotkeys = runtime.hint_hotkeys();
        assert_eq!(hotkeys.iter().map(|entry| entry.hint.clone()).collect::<Vec<_>>(), [Hint::Gives(Key::from_name("1").unwrap()), Hint::Action("DoNothing".into()), Hint::Action("DoNothing".into())]);
        assert_eq!(hotkeys.iter().map(|entry| entry.condition.as_ref().map(|condition| condition())).collect::<Vec<_>>(), [None, None, Some(false)]);
        runtime.unbind(off);
        assert_eq!((runtime.hint_hotkeys().len(), runtime.conditions.len()), (2, 0));
    }

    #[test]
    fn the_suspend_hotkey_works_while_suspended() {
        let (mut runtime, engine, _) = runtime();
        runtime.bind_config(&Ini::parse("[GENERAL]\nSuspendAppHotkey=F12\nReloadAppHotkey=F11\n[HOTKEYS]\nF1=DoNothing\n"));
        let suspend = press(&engine, "F12");
        assert_eq!(runtime.fire(suspend[0]), Some(Ok(true)));
        release(&engine, "F12");
        assert!(press(&engine, "F1").is_empty());
        release(&engine, "F1");
        let resume = press(&engine, "F12");
        assert_eq!(runtime.fire(resume[0]), Some(Ok(false)));
        assert_eq!(press(&engine, "F1").len(), 1);
        assert_eq!(runtime.bound(press(&engine, "F11")[0]).unwrap().action_text, "ReloadApp");
    }
}
