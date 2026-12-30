//! The hidden window of an icon in the tray.
//! Explorer sends the clicks to the window itself (`SendNotifyMessage`) and does not post them. Such a message never comes out of `PeekMessage` and goes straight to the window procedure, so a loop that only looks at the posted messages sees no click. The procedure here puts both kinds in one list, and the loop of the icon asks for them with `next`.

use crate::api::Hwnd;
use crate::paint_api::{RegisterWindowMessageW, WS_POPUP};
use crate::tray_icon::{wide, ICON_MESSAGE};
use crate::window_api::{CreateWindowExW, SetWindowLongPtrW, WS_EX_TOOLWINDOW};
use std::cell::{Cell, RefCell};
use std::collections::VecDeque;

const GWLP_WNDPROC: i32 = -4;

#[link(name = "user32")]
extern "system" {
    fn DefWindowProcW(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum IconMessage {
    /// A mouse message over the icon, for example WM_LBUTTONUP.
    Mouse(isize),
    /// Explorer started again: its tray has no icons of other programs any more.
    TaskbarCreated,
}

thread_local! {
    /// Each icon has its own thread, so one list is enough.
    static ARRIVED: RefCell<VecDeque<IconMessage>> = const { RefCell::new(VecDeque::new()) };
    static MOUSE_MESSAGE: Cell<u32> = const { Cell::new(ICON_MESSAGE) };
    static TASKBAR_CREATED: Cell<u32> = const { Cell::new(0) };
}

unsafe extern "system" fn on_message(hwnd: Hwnd, message: u32, wparam: usize, lparam: isize) -> isize {
    let arrived = match message {
        _ if message == MOUSE_MESSAGE.get() => IconMessage::Mouse(lparam),
        _ if message != 0 && message == TASKBAR_CREATED.get() => IconMessage::TaskbarCreated,
        _ => return DefWindowProcW(hwnd, message, wparam, lparam),
    };
    // Nothing runs here: Windows can call this in the middle of another call, also while a menu is open.
    ARRIVED.with(|list| list.borrow_mut().push_back(arrived));
    0
}

/// Makes the window on this thread, or 0. The loop of the thread must dispatch all its messages.
pub(crate) fn open(title: &str) -> Hwnd {
    open_for(title, ICON_MESSAGE)
}

/// The same with another number for the messages of the mouse.
pub(crate) fn open_for(title: &str, mouse_message: u32) -> Hwnd {
    MOUSE_MESSAGE.set(mouse_message);
    unsafe {
        TASKBAR_CREATED.set(RegisterWindowMessageW(wide("TaskbarCreated").as_ptr()));
        let hwnd = CreateWindowExW(WS_EX_TOOLWINDOW, wide("STATIC").as_ptr(), wide(title).as_ptr(), WS_POPUP, 0, 0, 1, 1, 0, 0, 0, std::ptr::null());
        if hwnd != 0 {
            SetWindowLongPtrW(hwnd, GWLP_WNDPROC, on_message as *const () as isize);
        }
        hwnd
    }
}

/// The oldest message that nobody took yet.
pub(crate) fn next() -> Option<IconMessage> {
    ARRIVED.with(|list| list.borrow_mut().pop_front())
}

/// A message came while the loop did something else, so it must not wait now.
pub(crate) fn has_next() -> bool {
    ARRIVED.with(|list| !list.borrow().is_empty())
}
