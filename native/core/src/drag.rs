//! Moves or resizes a window with the pointer, from any place on the window. The drag runs while the key of its hotkey is down.
//! The Escape key puts the window back. This module has the WinDrag actions; it has no snapping and no preview yet.

use crate::action_text::Param;
use crate::actions::{Action, ActionResult, Module, Trigger};
use crate::keys::Key;
use crate::runtime::{lock, SharedEngine};
use crate::window_actions::{may_change, WindowControl};
use crate::{Rect, WindowId};
use std::cell::RefCell;
use std::rc::Rc;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DragKind {
    Move,
    Resize,
}

/// Turns the pointer reports of a backend on and off. A backend sends pointer moves only during a drag.
pub trait PointerWatch {
    fn set(&self, wanted: bool);
}

/// One drag from its start. All frames are computed from the start, so no error adds up.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Drag {
    pub kind: DragKind,
    pub window: WindowId,
    pub start_pointer: (i32, i32),
    pub start_frame: Rect,
    /// A resize moves the left edge when the drag started on the left half of the window; otherwise the right edge.
    pub left_edge: bool,
    /// The same for the top half and the top edge.
    pub top_edge: bool,
    pub min_size: (i32, i32),
    /// The frame and the maximized state to put back at a cancel.
    pub original_frame: Rect,
    pub was_maximized: bool,
}

/// One axis of a resize: the start and size after the pointer moved by `moved`. The edge that does not move stays in its place at the smallest size.
fn resize_axis(start: i32, size: i32, moved: i32, first_edge: bool, min: i32) -> (i32, i32) {
    let min = min.max(1).min(size.max(1));
    if first_edge {
        let new_size = (size - moved).max(min);
        (start + size - new_size, new_size)
    } else {
        (start, (size + moved).max(min))
    }
}

impl Drag {
    pub fn frame_at(&self, pointer: (i32, i32)) -> Rect {
        let (moved_x, moved_y) = (pointer.0 - self.start_pointer.0, pointer.1 - self.start_pointer.1);
        let frame = self.start_frame;
        match self.kind {
            DragKind::Move => Rect { left: frame.left + moved_x, top: frame.top + moved_y, ..frame },
            DragKind::Resize => {
                let (left, width) = resize_axis(frame.left, frame.width, moved_x, self.left_edge, self.min_size.0);
                let (top, height) = resize_axis(frame.top, frame.height, moved_y, self.top_edge, self.min_size.1);
                Rect { left, top, width, height }
            }
        }
    }
}

/// Runs one drag at a time. The actions start it; the program gives it the pointer moves and the end from the input backend.
pub struct DragController {
    pub control: Rc<dyn WindowControl>,
    pub engine: SharedEngine,
    pub pointer_watch: Rc<dyn PointerWatch>,
    pub blocked_classes: Vec<String>,
    active: RefCell<Option<Drag>>,
}

impl DragController {
    pub fn new(control: Rc<dyn WindowControl>, engine: SharedEngine, pointer_watch: Rc<dyn PointerWatch>, blocked_classes: Vec<String>) -> DragController {
        DragController { control, engine, pointer_watch, blocked_classes, active: RefCell::new(None) }
    }

    pub fn is_active(&self) -> bool {
        self.active.borrow().is_some()
    }

    /// Starts a drag of the window under the pointer. Answers false when there is nothing to drag or the key of the hotkey is not down any more.
    pub fn start(&self, kind: DragKind, trigger: &Trigger) -> ActionResult {
        let end_key = trigger.key.ok_or("a window drag must start from a hotkey: it runs until the release of the hotkey key")?;
        let cancel_key = Key::from_name("Escape").ok_or("the core has no Escape key")?;
        if self.is_active() {
            return Ok(false);
        }
        let control = self.control.as_ref();
        let Some(window) = control.under_cursor().filter(|id| may_change(control, &self.blocked_classes, *id)) else {
            return Ok(false);
        };
        let (Some(pointer), Some(frame)) = (control.pointer(), control.frame(window)) else {
            return Ok(false);
        };
        let was_maximized = control.is_maximized(window);
        let mut start_frame = frame;
        if was_maximized && kind == DragKind::Move {
            // The window leaves the maximized state and comes under the pointer, at the same part of its width.
            let normal = control.normal_frame(window).unwrap_or(frame);
            let part = f64::from(pointer.0 - frame.left) / f64::from(frame.width.max(1));
            start_frame = Rect { left: pointer.0 - (f64::from(normal.width) * part).round() as i32, top: frame.top, width: normal.width, height: normal.height };
        }
        if !lock(&self.engine).begin_capture(end_key, cancel_key) {
            return Ok(false);
        }
        if was_maximized {
            // A resize continues from the frame of the maximized window.
            let prepared = control.restore(window).and_then(|()| control.set_frame(window, start_frame));
            if let Err(problem) = prepared {
                lock(&self.engine).end_capture();
                return Err(problem);
            }
        }
        let drag = Drag {
            kind,
            window,
            start_pointer: pointer,
            start_frame,
            left_edge: pointer.0 < start_frame.left + start_frame.width / 2,
            top_edge: pointer.1 < start_frame.top + start_frame.height / 2,
            min_size: if kind == DragKind::Resize { control.min_size(window) } else { (0, 0) },
            original_frame: frame,
            was_maximized,
        };
        *self.active.borrow_mut() = Some(drag);
        self.pointer_watch.set(true);
        Ok(true)
    }

    /// Gives the window the frame for a new place of the pointer.
    pub fn on_pointer(&self, pointer: (i32, i32)) -> Result<(), String> {
        let Some(drag) = *self.active.borrow() else {
            return Ok(());
        };
        self.control.set_frame(drag.window, drag.frame_at(pointer))
    }

    /// Ends the drag. A cancel puts the window back.
    pub fn finish(&self, cancelled: bool) -> Result<(), String> {
        let Some(drag) = self.active.borrow_mut().take() else {
            return Ok(());
        };
        self.pointer_watch.set(false);
        if !cancelled {
            return Ok(());
        }
        if drag.was_maximized {
            return self.control.maximize(drag.window);
        }
        self.control.set_frame(drag.window, drag.original_frame)
    }
}

pub struct WinDragModule {
    pub controller: Rc<DragController>,
}

impl Module for WinDragModule {
    fn id(&self) -> &'static str {
        "WinDrag"
    }

    fn actions(&self) -> Vec<Action> {
        let action = |name: &'static str, description: &'static str, kind: DragKind| {
            let controller = self.controller.clone();
            Action { name, description, params: Vec::<Param>::new(), handler: Box::new(move |invocation| controller.start(kind, invocation.trigger).map_err(|problem| format!("{name}: {problem}"))) }
        };
        vec![
            action("EnterWindowMovingMode", "Move the window under the pointer while the hotkey key is down. Escape puts it back", DragKind::Move),
            action("EnterWindowResizingMode", "Resize the window under the pointer by its nearest corner while the hotkey key is down. Escape puts it back", DragKind::Resize),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::actions::ActionRegistry;
    use crate::hotkey::Hotkey;
    use crate::input::{CaptureEnd, KeyEvent};
    use std::cell::Cell;

    struct FakeDesktop {
        pointer: Cell<(i32, i32)>,
        frame: Cell<Rect>,
        normal: Rect,
        maximized: Cell<bool>,
        class: &'static str,
        done: RefCell<Vec<String>>,
    }

    impl WindowControl for FakeDesktop {
        fn active(&self) -> Option<WindowId> {
            Some(1)
        }
        fn under_cursor(&self) -> Option<WindowId> {
            Some(1)
        }
        fn class_name(&self, _id: WindowId) -> String {
            self.class.to_string()
        }
        fn is_maximized(&self, _id: WindowId) -> bool {
            self.maximized.get()
        }
        fn is_topmost(&self, _id: WindowId) -> bool {
            false
        }
        fn minimize(&self, _id: WindowId) -> Result<(), String> {
            Ok(())
        }
        fn maximize(&self, _id: WindowId) -> Result<(), String> {
            self.maximized.set(true);
            self.done.borrow_mut().push("maximize".to_string());
            Ok(())
        }
        fn restore(&self, _id: WindowId) -> Result<(), String> {
            self.maximized.set(false);
            self.done.borrow_mut().push("restore".to_string());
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
            Some(self.pointer.get())
        }
        fn frame(&self, _id: WindowId) -> Option<Rect> {
            Some(self.frame.get())
        }
        fn normal_frame(&self, _id: WindowId) -> Option<Rect> {
            Some(self.normal)
        }
        fn set_frame(&self, _id: WindowId, frame: Rect) -> Result<(), String> {
            self.frame.set(frame);
            Ok(())
        }
        fn min_size(&self, _id: WindowId) -> (i32, i32) {
            (200, 100)
        }
    }

    #[derive(Default)]
    struct FakeWatch {
        wanted: Cell<bool>,
    }

    impl PointerWatch for FakeWatch {
        fn set(&self, wanted: bool) {
            self.wanted.set(wanted);
        }
    }

    fn rect(left: i32, top: i32, width: i32, height: i32) -> Rect {
        Rect { left, top, width, height }
    }

    struct Scene {
        desktop: Rc<FakeDesktop>,
        watch: Rc<FakeWatch>,
        controller: Rc<DragController>,
        registry: ActionRegistry,
        engine: SharedEngine,
    }

    fn scene(pointer: (i32, i32), frame: Rect, maximized: bool, class: &'static str) -> Scene {
        let desktop = Rc::new(FakeDesktop { pointer: Cell::new(pointer), frame: Cell::new(frame), normal: rect(300, 200, 800, 600), maximized: Cell::new(maximized), class, done: RefCell::new(Vec::new()) });
        let watch = Rc::new(FakeWatch::default());
        let engine = SharedEngine::default();
        lock(&engine).subscribe(Hotkey::parse("LButton").unwrap(), None, false);
        let controller = Rc::new(DragController::new(desktop.clone(), engine.clone(), watch.clone(), vec!["Shell_TrayWnd".to_string()]));
        let mut registry = ActionRegistry::default();
        registry.add_module(&WinDragModule { controller: controller.clone() }).unwrap();
        Scene { desktop, watch, controller, registry, engine }
    }

    fn button() -> Key {
        Key::from_name("LButton").unwrap()
    }

    fn start(scene: &Scene, action: &str) -> ActionResult {
        lock(&scene.engine).on_event(KeyEvent::press(button()));
        scene.registry.run(action, &Trigger { key: Some(button()), hotkey_text: "LButton".to_string() })
    }

    #[test]
    fn a_move_follows_the_pointer_until_the_release() {
        let scene = scene((500, 400), rect(100, 100, 800, 600), false, "Editor");
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        assert!(scene.watch.wanted.get());
        scene.controller.on_pointer((530, 360)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(130, 60, 800, 600));
        assert_eq!(lock(&scene.engine).on_event(KeyEvent::release(button())).capture, Some(CaptureEnd::Done));
        scene.controller.finish(false).unwrap();
        assert!(!scene.watch.wanted.get() && !scene.controller.is_active());
        scene.controller.on_pointer((0, 0)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(130, 60, 800, 600), "the window stays after the drag");
    }

    #[test]
    fn a_resize_moves_the_nearest_corner_and_stops_at_the_smallest_size() {
        let scene = scene((200, 600), rect(100, 100, 800, 600), false, "Editor");
        assert_eq!(start(&scene, "EnterWindowResizingMode"), Ok(true));
        scene.controller.on_pointer((250, 650)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(150, 100, 750, 650), "the left and bottom edges move");
        scene.controller.on_pointer((2000, -2000)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(700, 100, 200, 100), "the right and top edges stay");
        scene.controller.finish(true).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(100, 100, 800, 600), "a cancel puts the window back");
    }

    #[test]
    fn a_maximized_window_comes_under_the_pointer_and_a_cancel_maximizes_it_again() {
        let scene = scene((1440, 10), rect(0, 0, 1920, 1080), true, "Editor");
        assert_eq!(start(&scene, "EnterWindowMovingMode"), Ok(true));
        assert_eq!(scene.desktop.frame.get(), rect(840, 0, 800, 600), "the pointer keeps three quarters of the width on its left");
        scene.controller.on_pointer((1450, 30)).unwrap();
        assert_eq!(scene.desktop.frame.get(), rect(850, 20, 800, 600));
        scene.controller.finish(true).unwrap();
        assert_eq!(*scene.desktop.done.borrow(), ["restore", "maximize"]);
    }

    #[test]
    fn nothing_starts_on_a_blocked_window_or_after_the_release_or_without_a_hotkey() {
        let taskbar = scene((5, 5), rect(0, 0, 100, 40), false, "Shell_TrayWnd");
        assert_eq!(start(&taskbar, "EnterWindowMovingMode"), Ok(false));
        assert!(!lock(&taskbar.engine).is_capturing());

        let late = scene((500, 400), rect(100, 100, 800, 600), false, "Editor");
        assert_eq!(late.registry.run("EnterWindowMovingMode", &Trigger { key: Some(button()), hotkey_text: String::new() }), Ok(false), "the key is up already");
        assert!(late.registry.run("EnterWindowMovingMode", &Trigger::default()).unwrap_err().contains("must start from a hotkey"));
        assert!(!late.watch.wanted.get());

        let twice = scene((500, 400), rect(100, 100, 800, 600), false, "Editor");
        assert_eq!(start(&twice, "EnterWindowMovingMode"), Ok(true));
        assert_eq!(start(&twice, "EnterWindowResizingMode"), Ok(false), "one drag at a time");
    }
}
