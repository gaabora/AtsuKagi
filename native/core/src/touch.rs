//! Touch gestures with the mouse: while the key of a hotkey is down, the pointer moves some fingers on the screen. It follows `plugins/TouchGesturesSimulator.ahk`.

use crate::action_text::Param;
use crate::actions::{Action, ActionResult, Invocation, Module, Trigger};
use crate::drag::PointerWatch;
use crate::general::KeySender;
use crate::keys::Key;
use crate::runtime::{lock, SharedEngine};
use std::cell::RefCell;
use std::rc::Rc;

/// Most fingers that a system gets.
pub const FINGER_LIMIT: i32 = 10;
/// The settings of the precision touchpad, and how many values each one has. Slide: 0 nothing, 1 switch apps, 2 switch desktops, 3 audio and volume. Tap: 0 nothing, 1 search, 2 notifications, 3 play or pause, 4 middle button.
const TOUCHPAD_SETTINGS: [(&str, u32); 4] = [("ThreeFingerSlideEnabled", 4), ("ThreeFingerTapEnabled", 5), ("FourFingerSlideEnabled", 4), ("FourFingerTapEnabled", 5)];

/// Puts fingers on the screen. Each operating system has its own way.
pub trait TouchScreen {
    /// All fingers go down at one point.
    fn down(&self, fingers: i32, radius: i32, point: (i32, i32));
    fn move_to(&self, point: (i32, i32));
    fn up(&self);
}

struct Gesture {
    fingers: i32,
    start: (i32, i32),
    last: (i32, i32),
    /// The way of the pointer so far, in pixels.
    way: f64,
    threshold: f64,
    /// The action for a click without a move.
    without_move: String,
    trigger: Trigger,
    is_touching: bool,
}

/// Runs one gesture at a time. The action starts it; the program gives it the pointer moves and the end.
pub struct GestureController {
    pub engine: SharedEngine,
    pub pointer_watch: Rc<dyn PointerWatch>,
    pub pointer: Rc<dyn Fn() -> Option<(i32, i32)>>,
    pub screen: Rc<dyn TouchScreen>,
    pub sender: Rc<dyn KeySender>,
    /// `MaxTouchPoints` and `TouchRadiusInPixels` of the settings as they are now.
    pub settings: Rc<dyn Fn() -> (i32, i32)>,
    active: RefCell<Option<Gesture>>,
}

impl GestureController {
    pub fn new(engine: SharedEngine, pointer_watch: Rc<dyn PointerWatch>, pointer: Rc<dyn Fn() -> Option<(i32, i32)>>, screen: Rc<dyn TouchScreen>, sender: Rc<dyn KeySender>, settings: Rc<dyn Fn() -> (i32, i32)>) -> GestureController {
        GestureController { engine, pointer_watch, pointer, screen, sender, settings, active: RefCell::default() }
    }

    pub fn is_active(&self) -> bool {
        self.active.borrow().is_some()
    }

    fn start(&self, invocation: &Invocation) -> ActionResult {
        let key = invocation.trigger.key.ok_or("a gesture must start from a hotkey: it runs until the release of the hotkey key")?;
        let cancel_key = Key::from_name("Escape").ok_or("the core has no Escape key")?;
        let number = |name: &str| invocation.text(name).trim().parse::<i32>().map_err(|_| format!("EnterGestureMode: {name} must be a whole number"));
        let (fingers, threshold) = (number("fingers")?, number("movingThreshold")?);
        let Some(point) = (self.pointer)() else { return Ok(false) };
        // One capture at a time: a drag of a window can run now.
        if self.is_active() || lock(&self.engine).is_capturing() || !lock(&self.engine).begin_capture(key, cancel_key) {
            return Ok(false);
        }
        let mut gesture = Gesture { fingers, start: point, last: point, way: 0.0, threshold: f64::from(threshold), without_move: invocation.text("runIfNoMove"), trigger: invocation.trigger.clone(), is_touching: false };
        if threshold <= 0 {
            self.touch(&mut gesture);
        }
        *self.active.borrow_mut() = Some(gesture);
        self.pointer_watch.set(true);
        Ok(true)
    }

    fn touch(&self, gesture: &mut Gesture) {
        let (most, radius) = (self.settings)();
        self.screen.down(gesture.fingers.min(most).clamp(1, FINGER_LIMIT), radius.clamp(1, 100), gesture.start);
        gesture.is_touching = true;
    }

    pub fn on_pointer(&self, point: (i32, i32)) {
        let mut active = self.active.borrow_mut();
        let Some(gesture) = active.as_mut() else { return };
        gesture.way += f64::from(point.0 - gesture.last.0).hypot(f64::from(point.1 - gesture.last.1));
        gesture.last = point;
        if !gesture.is_touching && gesture.way > gesture.threshold {
            self.touch(gesture);
        }
        if gesture.is_touching {
            self.screen.move_to(point);
        }
    }

    /// Ends the gesture. The answer is the action for a click without a move, which the program runs now.
    pub fn finish(&self, cancelled: bool) -> Result<Option<(String, Trigger)>, String> {
        let Some(gesture) = self.active.borrow_mut().take() else { return Ok(None) };
        self.pointer_watch.set(false);
        lock(&self.engine).end_capture();
        if gesture.is_touching {
            self.screen.up();
            return Ok(None);
        }
        if cancelled {
            return Ok(None);
        }
        if !gesture.without_move.trim().is_empty() {
            return Ok(Some((gesture.without_move, gesture.trigger)));
        }
        // The press was held back. With ~ the program got the real click already.
        match gesture.trigger.key.filter(|_| !gesture.trigger.hotkey_text.contains('~')) {
            Some(key) => self.sender.tap(key, true).map(|()| None),
            None => Ok(None),
        }
    }
}

/// Writes one setting of the precision touchpad: its name and its value.
pub type WriteTouchpadSetting = Rc<dyn Fn(&str, u32) -> Result<(), String>>;

pub struct TouchModule {
    pub controller: Rc<GestureController>,
    pub write_setting: WriteTouchpadSetting,
}

impl Module for TouchModule {
    fn id(&self) -> &'static str {
        "TouchGesturesSimulator"
    }

    fn actions(&self) -> Vec<Action> {
        let (controller, write_setting) = (self.controller.clone(), self.write_setting.clone());
        vec![
            Action {
                name: "EnterGestureMode",
                description: "Simulate touch input with the mouse while the hotkey key is down",
                params: vec![Param::optional("fingers", "1"), Param::optional("movingThreshold", "0"), Param::optional("runIfNoMove", "").action()],
                handler: Box::new(move |invocation| controller.start(invocation)),
            },
            Action {
                name: "SetPrecisionTouchpadRegistryConfig",
                description: "Change a gesture of the precision touchpad: ThreeFingerSlideEnabled, ThreeFingerTapEnabled, FourFingerSlideEnabled or FourFingerTapEnabled",
                params: vec![Param::required("key"), Param::required("value")],
                handler: Box::new(move |invocation| {
                    let (name, value) = (invocation.text("key"), invocation.text("value"));
                    let Some((known, count)) = TOUCHPAD_SETTINGS.iter().find(|(known, _)| known.eq_ignore_ascii_case(name.trim())) else {
                        return Err(format!("Invalid key: '{name}'. Possible keys are: {}", TOUCHPAD_SETTINGS.map(|(known, _)| known).join(", ")));
                    };
                    let number = value.trim().parse::<u32>().ok().filter(|number| number < count).ok_or_else(|| format!("Invalid value '{value}' for '{known}'. Possible values are: 0 to {}", count - 1))?;
                    write_setting(known, number).map(|()| true)
                }),
            },
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::actions::ActionRegistry;
    use crate::general::tests::RecordingSender;
    use crate::hotkey::Hotkey;
    use crate::input::KeyEvent;

    #[derive(Default)]
    struct FakeScreen(RefCell<Vec<String>>);

    impl TouchScreen for FakeScreen {
        fn down(&self, fingers: i32, radius: i32, point: (i32, i32)) {
            self.0.borrow_mut().push(format!("down {fingers} {radius} {point:?}"));
        }
        fn move_to(&self, point: (i32, i32)) {
            self.0.borrow_mut().push(format!("move {point:?}"));
        }
        fn up(&self) {
            self.0.borrow_mut().push("up".to_string());
        }
    }

    struct NoWatch;

    impl PointerWatch for NoWatch {
        fn set(&self, _wanted: bool) {}
    }

    struct Scene {
        registry: ActionRegistry,
        controller: Rc<GestureController>,
        screen: Rc<FakeScreen>,
        sender: Rc<RecordingSender>,
        written: Rc<RefCell<Vec<(String, u32)>>>,
    }

    fn scene() -> Scene {
        let (engine, screen, sender, written) = (SharedEngine::default(), Rc::new(FakeScreen::default()), Rc::new(RecordingSender::default()), Rc::new(RefCell::new(Vec::new())));
        let controller = Rc::new(GestureController::new(engine, Rc::new(NoWatch), Rc::new(|| Some((10, 20))), screen.clone(), sender.clone(), Rc::new(|| (4, 50))));
        let (mut registry, list) = (ActionRegistry::default(), written.clone());
        registry.add_module(&TouchModule { controller: controller.clone(), write_setting: Rc::new(move |name, value| {
            list.borrow_mut().push((name.to_string(), value));
            Ok(())
        }) }).unwrap();
        Scene { registry, controller, screen, sender, written }
    }

    impl Scene {
        fn press(&self, action: &str, hotkey_text: &str) -> ActionResult {
            let hotkey = Hotkey::parse(hotkey_text).unwrap();
            let id = lock(&self.controller.engine).subscribe(hotkey.clone(), None, false);
            lock(&self.controller.engine).on_event(KeyEvent::press(hotkey.key));
            lock(&self.controller.engine).unsubscribe(id);
            self.registry.run(action, &Trigger { key: Some(hotkey.key), hotkey_text: hotkey_text.to_string() })
        }
    }

    #[test]
    fn fingers_follow_the_pointer_after_the_threshold() {
        let scene = scene();
        assert_eq!(scene.press("EnterGestureMode(9, 5)", "RButton"), Ok(true));
        scene.controller.on_pointer((13, 24));
        assert!(scene.screen.0.borrow().is_empty(), "five pixels are not more than the threshold");
        scene.controller.on_pointer((13, 30));
        assert_eq!(scene.controller.finish(false), Ok(None));
        assert_eq!(*scene.screen.0.borrow(), ["down 4 50 (10, 20)", "move (13, 30)", "up"]);
        assert!(scene.sender.sent.borrow().is_empty() && !scene.controller.is_active());
    }

    #[test]
    fn a_click_without_a_move_is_a_click_or_an_action() {
        let scene = scene();
        scene.press("EnterGestureMode(1, 4)", "RButton").unwrap();
        assert_eq!(scene.controller.finish(false), Ok(None));
        assert_eq!(*scene.sender.sent.borrow(), [("RButton".to_string(), true)]);
        scene.press("EnterGestureMode(1, 4)", "~RButton").unwrap();
        assert_eq!((scene.controller.finish(false), scene.sender.sent.borrow().len()), (Ok(None), 1), "the program got the real click");
        scene.press("EnterGestureMode(1, 4, SetPrecisionTouchpadRegistryConfig(FourFingerTapEnabled, 4))", "MButton").unwrap();
        let (action, trigger) = scene.controller.finish(false).unwrap().unwrap();
        assert_eq!((scene.registry.run(&action, &trigger), scene.written.borrow().clone()), (Ok(true), vec![("FourFingerTapEnabled".to_string(), 4)]));
        scene.press("EnterGestureMode(1, 4)", "RButton").unwrap();
        assert_eq!((scene.controller.finish(true), scene.sender.sent.borrow().len()), (Ok(None), 1), "Escape sends no click");
    }

    #[test]
    fn a_wrong_touchpad_value_is_refused() {
        let scene = scene();
        assert!(scene.registry.run("SetPrecisionTouchpadRegistryConfig(TwoFingers, 1)", &Trigger::default()).unwrap_err().contains("ThreeFingerSlideEnabled, "));
        assert!(scene.registry.run("SetPrecisionTouchpadRegistryConfig(ThreeFingerSlideEnabled, 4)", &Trigger::default()).unwrap_err().contains("0 to 3"));
        assert!(scene.written.borrow().is_empty());
    }
}