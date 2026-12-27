//! Tells the main thread what Workspaces must know: a window got the focus, a window got a new title, five seconds passed, and the user closes the console.
//! Windows delivers window events only to a thread that reads messages, so they have their own thread.

use crate::api::{Hwnd, Message, SetWinEventHook, UnhookWinEvent};
use crate::input::InputMessage;
use crate::input_api::{GetCurrentThreadId, GetMessageW, PostThreadMessageW, WM_QUIT};
use haribol_core::WindowId;
use std::cell::RefCell;
use std::sync::{mpsc, Mutex};
use std::thread::JoinHandle;
use std::time::Duration;

const EVENT_SYSTEM_FOREGROUND: u32 = 0x0003;
const EVENT_OBJECT_NAMECHANGE: u32 = 0x800C;
const EVENT_OBJECT_SHOW: u32 = 0x8002;
/// How often Workspaces looks at the places of the windows and at the monitors.
const TICK: Duration = Duration::from_secs(5);

thread_local! {
    static SENDER: RefCell<Option<mpsc::Sender<InputMessage>>> = const { RefCell::new(None) };
}

static QUIT_SENDER: Mutex<Option<mpsc::Sender<InputMessage>>> = Mutex::new(None);

unsafe extern "system" fn on_event(_hook: isize, event: u32, hwnd: Hwnd, object: i32, child: i32, _thread: u32, _time: u32) {
    // Only the window itself, not its scroll bars, text cursor or list items. A title is only of interest for a top-level window.
    if hwnd == 0 || object != 0 || child != 0 || (event != EVENT_SYSTEM_FOREGROUND && !crate::is_top_level(hwnd as WindowId)) {
        return;
    }
    // No window rule is for a window of Haribol itself, as WINEVENT_SKIPOWNPROCESS in the AutoHotkey version.
    if event == EVENT_OBJECT_SHOW && crate::workspace_windows::process_of(hwnd) == std::process::id() {
        return;
    }
    let message = match event {
        EVENT_SYSTEM_FOREGROUND => InputMessage::Foreground(hwnd as WindowId),
        EVENT_OBJECT_SHOW => InputMessage::Shown(hwnd as WindowId),
        _ => InputMessage::TitleChanged(hwnd as WindowId),
    };
    SENDER.with(|sender| {
        if let Some(sender) = sender.borrow().as_ref() {
            let _ = sender.send(message);
        }
    });
}

#[link(name = "kernel32")]
extern "system" {
    fn SetConsoleCtrlHandler(handler: unsafe extern "system" fn(u32) -> i32, add: i32) -> i32;
}

unsafe extern "system" fn on_console_end(_kind: u32) -> i32 {
    if let Ok(sender) = QUIT_SENDER.lock() {
        if let Some(sender) = sender.as_ref() {
            let _ = sender.send(InputMessage::Quit);
        }
    }
    // Windows ends the program when this function returns after a close of the console. Give the main thread time to bring the windows back.
    std::thread::sleep(Duration::from_secs(3));
    1
}

/// Makes Ctrl+C and a close of the console send `Quit`, so the program can bring hidden windows back before it ends.
pub fn quit_on_console_end(sender: mpsc::Sender<InputMessage>) {
    if let Ok(mut quit_sender) = QUIT_SENDER.lock() {
        *quit_sender = Some(sender);
    }
    unsafe { SetConsoleCtrlHandler(on_console_end, 1) };
}

/// The focus and title events and the tick. They stop when this value is dropped.
pub struct WorkspaceEvents {
    thread_id: u32,
    thread: Option<JoinHandle<()>>,
}

impl WorkspaceEvents {
    pub fn start(sender: mpsc::Sender<InputMessage>) -> Result<WorkspaceEvents, String> {
        let tick_sender = sender.clone();
        // The tick thread ends when the main thread no longer reads.
        std::thread::spawn(move || loop {
            std::thread::sleep(TICK);
            if tick_sender.send(InputMessage::Tick).is_err() {
                break;
            }
        });
        let (ready_sender, ready) = mpsc::channel::<Option<u32>>();
        let thread = std::thread::spawn(move || unsafe {
            SENDER.with(|slot| *slot.borrow_mut() = Some(sender));
            // 0 = out of context: Windows sends the events to this thread and loads nothing into other programs.
            let hooks = [EVENT_SYSTEM_FOREGROUND, EVENT_OBJECT_NAMECHANGE, EVENT_OBJECT_SHOW].map(|event| SetWinEventHook(event, event, 0, on_event, 0, 0, 0));
            let _ = ready_sender.send(hooks.iter().all(|hook| *hook != 0).then(|| GetCurrentThreadId()));
            let mut message = Message::default();
            while hooks.iter().all(|hook| *hook != 0) && GetMessageW(&mut message, 0, 0, 0) > 0 {}
            for hook in hooks {
                if hook != 0 {
                    UnhookWinEvent(hook);
                }
            }
        });
        match ready.recv() {
            Ok(Some(thread_id)) => Ok(WorkspaceEvents { thread_id, thread: Some(thread) }),
            _ => Err("Windows refused the window event hooks".to_string()),
        }
    }
}

impl Drop for WorkspaceEvents {
    fn drop(&mut self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}
