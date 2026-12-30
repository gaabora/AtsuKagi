//! Reads the buttons, the D-pad and the sticks of gamepads for the hotkey engine, with `joyGetPosEx` as AutoHotkey does, so a button has the same number in both versions.
//!
//! The thread sleeps until a hotkey of a gamepad exists or the settings window records one (`InputEngine::wants_gamepad`). Then it looks for pads. Without a pad it sleeps until Windows tells that a device came. Only with a pad it asks for the buttons again and again.
//! It only reads: nothing is sent to a pad, and a press cannot be held back from the programs.

use haribol_core::gamepad::{PadState, Pads};
use haribol_core::input::KeyEvent;
use haribol_core::runtime::{lock, SharedEngine};
use std::ffi::c_void;
use std::sync::{mpsc, Arc};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

/// The time between two looks at the buttons.
const ROUND: Duration = Duration::from_millis(10);
/// A new device needs a moment before it answers, a wireless one longer.
const LOOKS_AFTER_ARRIVAL: [Duration; 2] = [Duration::from_millis(500), Duration::from_millis(2500)];
/// Windows knows at most this many pads here.
const MOST_PADS: u8 = 16;

/// JOYINFOEX
#[repr(C)]
#[derive(Default)]
struct JoyInfo {
    size: u32,
    flags: u32,
    axes: [u32; 6],
    buttons: u32,
    button_number: u32,
    hat: u32,
    reserved: [u32; 2],
}

/// JOY_RETURNALL: the six axes, the D-pad and the buttons.
const JOY_RETURNALL: u32 = 0xFF;

/// CM_NOTIFY_FILTER for the devices of one interface class. The class stands at the start of the largest member, 400 bytes.
#[repr(C, align(8))]
struct NotifyFilter {
    size: u32,
    flags: u32,
    kind: u32,
    reserved: u32,
    class: [u32; 100],
}

/// GUID_DEVINTERFACE_HID, {4D1E55B2-F16F-11CF-88CB-001111000030}.
const HID_CLASS: [u32; 4] = [0x4D1E_55B2, 0x11CF_F16F, 0x1100_CB88, 0x3000_0011];
const DEVICE_CAME: u32 = 0;

type NotifyCall = unsafe extern "system" fn(isize, *const c_void, u32, *const c_void, u32) -> u32;

#[link(name = "winmm")]
extern "system" {
    fn joyGetPosEx(pad: u32, info: *mut JoyInfo) -> u32;
    fn joyConfigChanged(flags: u32) -> u32;
}

#[link(name = "cfgmgr32")]
extern "system" {
    fn CM_Register_Notification(filter: *const NotifyFilter, context: *const c_void, call: NotifyCall, notice: *mut isize) -> u32;
    fn CM_Unregister_Notification(notice: isize) -> u32;
}

enum Wake {
    /// The engine has a new wish.
    Check,
    DeviceCame,
    Stop,
}

/// The state of a pad, counted from 1. None: no such pad.
fn read_pad(pad: u8) -> Option<PadState> {
    let mut info = JoyInfo { size: std::mem::size_of::<JoyInfo>() as u32, flags: JOY_RETURNALL, ..JoyInfo::default() };
    (unsafe { joyGetPosEx(u32::from(pad) - 1, &mut info) } == 0).then_some(PadState { buttons: info.buttons, hat: info.hat, axes: info.axes })
}

unsafe extern "system" fn on_device(_notice: isize, context: *const c_void, action: u32, _data: *const c_void, _size: u32) -> u32 {
    if action == DEVICE_CAME {
        let _ = (*context.cast::<mpsc::Sender<Wake>>()).send(Wake::DeviceCame);
    }
    0
}

/// Windows tells about new devices while this value lives.
struct ArrivalNotice {
    handle: isize,
    /// The callback reads it, so it must live longer than the notice.
    _sender: Box<mpsc::Sender<Wake>>,
}

impl ArrivalNotice {
    fn start(sender: mpsc::Sender<Wake>) -> Option<ArrivalNotice> {
        let sender = Box::new(sender);
        let mut filter = NotifyFilter { size: std::mem::size_of::<NotifyFilter>() as u32, flags: 0, kind: 0, reserved: 0, class: [0; 100] };
        filter.class[..4].copy_from_slice(&HID_CLASS);
        let mut handle = 0;
        let answer = unsafe { CM_Register_Notification(&filter, std::ptr::from_ref(sender.as_ref()).cast(), on_device, &mut handle) };
        if answer != 0 {
            haribol_core::log::warning("Gamepad", &format!("Windows does not tell about new gamepads (code {answer}). A gamepad must be there before Haribol starts."));
            return None;
        }
        Some(ArrivalNotice { handle, _sender: sender })
    }
}

impl Drop for ArrivalNotice {
    fn drop(&mut self) {
        // It returns only after a running callback ended.
        unsafe { CM_Unregister_Notification(self.handle) };
    }
}

/// The thread that reads the pads. It stops when this value is dropped.
pub(crate) struct GamepadWatch {
    sender: mpsc::Sender<Wake>,
    thread: Option<JoinHandle<()>>,
}

impl GamepadWatch {
    /// `prepare` runs first in the new thread, and `on_event` gets each press and release there.
    pub fn start(engine: SharedEngine, prepare: impl FnOnce() + Send + 'static, on_event: impl Fn(KeyEvent) + Send + 'static) -> Result<GamepadWatch, String> {
        GamepadWatch::with_reader(engine, read_pad, prepare, on_event)
    }

    fn with_reader(engine: SharedEngine, read: impl Fn(u8) -> Option<PadState> + Send + 'static, prepare: impl FnOnce() + Send + 'static, on_event: impl Fn(KeyEvent) + Send + 'static) -> Result<GamepadWatch, String> {
        let (sender, receiver) = mpsc::channel();
        let wake = sender.clone();
        lock(&engine).on_gamepad_wish = Some(Arc::new(move || {
            let _ = wake.send(Wake::Check);
        }));
        // A hotkey can be older than this thread.
        let _ = sender.send(Wake::Check);
        let own_sender = sender.clone();
        let thread = std::thread::Builder::new().name("haribol-gamepad".to_string()).spawn(move || {
            prepare();
            watch(&engine, &receiver, own_sender, read, on_event);
        });
        Ok(GamepadWatch { sender, thread: Some(thread.map_err(|error| format!("the gamepad thread did not start: {error}"))?) })
    }
}

impl Drop for GamepadWatch {
    fn drop(&mut self) {
        let _ = self.sender.send(Wake::Stop);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

fn watch(engine: &SharedEngine, receiver: &mpsc::Receiver<Wake>, sender: mpsc::Sender<Wake>, read: impl Fn(u8) -> Option<PadState>, on_event: impl Fn(KeyEvent)) {
    let mut pads = Pads::default();
    let mut notice = None;
    let mut looks: Vec<Instant> = Vec::new();
    loop {
        let wake = if !pads.is_empty() {
            receiver.recv_timeout(ROUND)
        } else if let Some(next) = looks.first() {
            receiver.recv_timeout(next.saturating_duration_since(Instant::now()))
        } else {
            receiver.recv().map_err(mpsc::RecvTimeoutError::from)
        };
        if !matches!(wake, Ok(Wake::Check | Wake::DeviceCame) | Err(mpsc::RecvTimeoutError::Timeout)) {
            return;
        }
        if !lock(engine).wants_gamepad() {
            pads.forget().into_iter().for_each(&on_event);
            looks.clear();
            notice = None;
            continue;
        }
        if notice.is_none() {
            notice = ArrivalNotice::start(sender.clone());
        }
        let now = Instant::now();
        if matches!(wake, Ok(Wake::DeviceCame)) {
            looks = LOOKS_AFTER_ARRIVAL.map(|wait| now + wait).to_vec();
        }
        let is_late_look = looks.first().is_some_and(|next| *next <= now);
        if is_late_look {
            looks.remove(0);
            // Windows keeps an old list of pads until it is told to read it again.
            unsafe { joyConfigChanged(0) };
        }
        let numbers = if is_late_look || matches!(wake, Ok(Wake::Check)) { (1..=MOST_PADS).collect() } else { pads.numbers() };
        for pad in numbers {
            pads.update(pad, read(pad)).into_iter().for_each(&on_event);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use haribol_core::hotkey::Hotkey;
    use std::sync::atomic::{AtomicU32, Ordering};

    /// Waits for a condition of another thread.
    fn comes_true(check: impl Fn() -> bool) -> bool {
        let end = Instant::now() + Duration::from_secs(5);
        while !check() {
            if Instant::now() > end {
                return false;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        true
    }

    #[test]
    fn the_layouts_are_the_ones_of_windows() {
        assert_eq!(std::mem::size_of::<JoyInfo>(), 52);
        assert_eq!((std::mem::size_of::<NotifyFilter>(), std::mem::offset_of!(NotifyFilter, class)), (416, 16));
        assert_eq!((std::mem::offset_of!(JoyInfo, axes), std::mem::offset_of!(JoyInfo, buttons), std::mem::offset_of!(JoyInfo, hat)), (8, 32, 40));
    }

    #[test]
    fn pads_are_read_only_while_a_hotkey_wants_them() {
        let engine = SharedEngine::default();
        let (reads, buttons) = (Arc::new(AtomicU32::new(0)), Arc::new(AtomicU32::new(0)));
        let (events, received) = mpsc::channel();
        let (count, state) = (reads.clone(), buttons.clone());
        let read = move |pad| {
            count.fetch_add(1, Ordering::Relaxed);
            (pad == 1).then(|| PadState::of_buttons(state.load(Ordering::Relaxed)))
        };
        let watch = GamepadWatch::with_reader(engine.clone(), read, || {}, move |event: KeyEvent| events.send(event).unwrap()).unwrap();
        std::thread::sleep(Duration::from_millis(60));
        assert_eq!(reads.load(Ordering::Relaxed), 0, "no hotkey of a gamepad, no look at a pad");
        let id = lock(&engine).subscribe(Hotkey::parse("1Joy2").unwrap(), None, false);
        assert!(comes_true(|| reads.load(Ordering::Relaxed) > u32::from(MOST_PADS)));
        buttons.store(0b10, Ordering::Relaxed);
        let press = received.recv_timeout(Duration::from_secs(5)).unwrap();
        assert_eq!((press.key.name().as_str(), press.pressed), ("1Joy2", true));
        lock(&engine).unsubscribe(id);
        let release = received.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(release.key == press.key && !release.pressed, "a button that is down goes up when nobody wants it");
        let last = reads.load(Ordering::Relaxed);
        std::thread::sleep(Duration::from_millis(60));
        assert_eq!(reads.load(Ordering::Relaxed), last, "the looks stop with the last hotkey");
        drop(watch);
    }

    #[test]
    fn without_a_pad_one_look_is_enough() {
        let engine = SharedEngine::default();
        lock(&engine).subscribe(Hotkey::parse("Joy1").unwrap(), None, false);
        let reads = Arc::new(AtomicU32::new(0));
        let count = reads.clone();
        let _watch = GamepadWatch::with_reader(engine, move |_| { count.fetch_add(1, Ordering::Relaxed); None }, || {}, |_| {}).unwrap();
        assert!(comes_true(|| reads.load(Ordering::Relaxed) >= u32::from(MOST_PADS)));
        std::thread::sleep(Duration::from_millis(60));
        assert_eq!(reads.load(Ordering::Relaxed), u32::from(MOST_PADS));
    }
}
