//! The backend of Device Input on Windows. It follows `includes/WindowsRawInputBackend.ahk` and the readers of `includes/WindowsHidInputBackend.ahk`.
//! One own thread has a hidden window that gets Raw Input and reads the list of the devices. An input that Raw Input does not give has a reader with its own thread.
//! It only observes: nothing is written to a device, and no driver changes. Only `hold_back` keeps some keys from the programs, in the keyboard hook (`own_keys.rs`).

use crate::api::{DispatchMessageW, Message, MsgWaitForMultipleObjects, PeekMessageW, PM_REMOVE, QS_ALLINPUT};
use crate::hid_api::{check_k20, device_name, hid_paths, ids_of_path, read_hid, read_identity, request_k20_raw, text_of, usb_device_id, windows_error, HidFacts, HidFile, HidFormat};
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::key_codes::key_from_code;
use crate::window_api::{CreateWindowExW, DestroyWindow, GetSystemMetrics};
use haribol_core::device_input::{path_key, BackendEvent, Device, DeviceBackend, DeviceKind, Identity, Input, InputEvent, Inventory, ReportFormat, Route, REPORT_LIMIT};
use haribol_core::device_k20::{K20Facts, K20Port};
use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::ffi::c_void;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex, PoisonError};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

const REFRESH_PAUSE: Duration = Duration::from_secs(1);
/// The identity of a device is read again after this time, because another device can come to the same path.
const IDENTITY_AGE: Duration = Duration::from_secs(5);
const MOST_REPORTS: usize = 32;
const SKIPPED_SHOWN: usize = 5;

const HWND_MESSAGE: isize = -3;
pub(crate) const WM_INPUT: u32 = 0x00FF;
const WM_INPUT_DEVICE_CHANGE: u32 = 0x00FE;
const WM_APP_REFRESH: u32 = 0x8001;
const RID_INPUT: u32 = 0x1000_0003;
const RIDI_DEVICENAME: u32 = 0x2000_0007;
const RIDI_DEVICEINFO: u32 = 0x2000_000B;
const RIDEV_REMOVE: u32 = 0x0001;
/// Input comes also while another program has the focus, and other programs still get it.
const RIDEV_INPUTSINK: u32 = 0x0100;
const RIDEV_DEVNOTIFY: u32 = 0x2000;
const FAILED: u32 = u32::MAX;
/// RAWINPUTHEADER on 64 bit Windows.
const HEADER: usize = 24;
const SM_REMOTESESSION: i32 = 0x1000;
const WTS_CLIENT_PROTOCOL: i32 = 16;
const GENERIC_READ: u32 = 0x8000_0000;
const FILE_FLAG_OVERLAPPED: u32 = 0x4000_0000;
const ERROR_IO_PENDING: i32 = 997;
const INFINITE: u32 = u32::MAX;

/// RAWINPUTDEVICE
#[repr(C)]
struct Registration {
    page: u16,
    usage: u16,
    flags: u32,
    window: isize,
}

/// OVERLAPPED
#[repr(C)]
#[derive(Default)]
struct Overlapped {
    internal: [usize; 2],
    offset: u64,
    event: isize,
}

#[link(name = "user32")]
extern "system" {
    fn GetRawInputDeviceList(list: *mut [usize; 2], count: *mut u32, size: u32) -> u32;
    fn GetRawInputDeviceInfoW(device: isize, command: u32, data: *mut c_void, size: *mut u32) -> u32;
    fn GetRawInputData(input: isize, command: u32, data: *mut c_void, size: *mut u32, header: u32) -> u32;
    fn RegisterRawInputDevices(devices: *const Registration, count: u32, size: u32) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn GetTickCount64() -> u64;
    fn CloseHandle(handle: isize) -> i32;
    fn CreateEventW(security: *const c_void, is_manual: i32, is_set: i32, name: *const u16) -> isize;
    fn SetEvent(event: isize) -> i32;
    fn ReadFile(file: isize, buffer: *mut u8, length: u32, read: *mut u32, overlapped: *mut Overlapped) -> i32;
    fn GetOverlappedResult(file: isize, overlapped: *mut Overlapped, bytes: *mut u32, wait: i32) -> i32;
    fn CancelIoEx(file: isize, overlapped: *mut Overlapped) -> i32;
    fn WaitForMultipleObjects(count: u32, handles: *const isize, wait_all: i32, milliseconds: u32) -> u32;
}

#[link(name = "wtsapi32")]
extern "system" {
    fn WTSQuerySessionInformationW(server: isize, session: u32, class: i32, buffer: *mut *mut u16, bytes: *mut u32) -> i32;
    fn WTSFreeMemory(memory: *mut c_void);
}

pub(crate) type Tell = Arc<dyn Fn(BackendEvent) + Send + Sync>;

pub(crate) fn tick() -> u64 {
    unsafe { GetTickCount64() }
}

fn is_remote() -> bool {
    let (mut buffer, mut bytes) = (std::ptr::null_mut(), 0);
    // u32::MAX is the session of this program.
    if unsafe { WTSQuerySessionInformationW(0, u32::MAX, WTS_CLIENT_PROTOCOL, &mut buffer, &mut bytes) } != 0 && !buffer.is_null() {
        let protocol = if bytes >= 2 { unsafe { *buffer } } else { 0 };
        unsafe { WTSFreeMemory(buffer.cast()) };
        return protocol != 0;
    }
    unsafe { GetSystemMetrics(SM_REMOTESESSION) != 0 }
}

/// The number of the device, its events, and a sentence when a part was left out.
type Packet = (isize, Vec<Input>, Option<String>);

/// A hidden window that gets Raw Input for its thread.
pub(crate) fn message_window() -> Result<isize, String> {
    let class: Vec<u16> = "STATIC\0".encode_utf16().collect();
    let window = unsafe { CreateWindowExW(0, class.as_ptr(), std::ptr::null(), 0, 0, 0, 0, 0, HWND_MESSAGE, 0, 0, std::ptr::null()) };
    if window == 0 { Err(windows_error("Windows made no window for the device input")) } else { Ok(window) }
}

/// Sends one kind of Raw Input of this program to the window, also while another program has the focus. None ends it.
pub(crate) fn listen(page: u16, usage: u16, window: Option<isize>) -> bool {
    let entry = Registration { page, usage, flags: if window.is_some() { RIDEV_INPUTSINK } else { RIDEV_REMOVE }, window: window.unwrap_or(0) };
    unsafe { RegisterRawInputDevices(&entry, 1, std::mem::size_of::<Registration>() as u32) != 0 }
}

/// Reads the packet of one message WM_INPUT.
pub(crate) fn read_message(input: isize) -> Option<Packet> {
    let mut size = 0;
    if unsafe { GetRawInputData(input, RID_INPUT, std::ptr::null_mut(), &mut size, HEADER as u32) } == FAILED {
        return None;
    }
    // Numbers of 64 bits, because the header has a pointer.
    let mut words = vec![0u64; (size as usize).div_ceil(8)];
    let read = unsafe { GetRawInputData(input, RID_INPUT, words.as_mut_ptr().cast(), &mut size, HEADER as u32) };
    if read == FAILED {
        return None;
    }
    read_packet(unsafe { std::slice::from_raw_parts(words.as_ptr().cast::<u8>(), (read as usize).min(words.len() * 8)) })
}

/// Reads one packet of Raw Input: the number of the device, its events, and a sentence when a part was left out.
fn read_packet(packet: &[u8]) -> Option<Packet> {
    let unit = |place: usize| packet.get(place..place + 2).map(|bytes| u16::from_le_bytes([bytes[0], bytes[1]]));
    let number = |place: usize| packet.get(place..place + 4).map(|bytes| u32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]));
    let device = isize::from_le_bytes(packet.get(8..16)?.try_into().ok()?);
    match number(0)? {
        1 => {
            let (scan, flags, code) = (unit(HEADER)?, unit(HEADER + 2)?, unit(HEADER + 6)?);
            Some((device, vec![Input::Key { scan, code, side: (flags >> 1 & 3) as u8, is_pressed: flags & 1 == 0, key: key_from_code(code, flags & 2 != 0) }], None))
        }
        0 => {
            let (flags, data) = (unit(HEADER + 4)?, i32::from(unit(HEADER + 6)? as i16));
            let buttons = |first: u32| (0..5).fold(0u8, |bits, place| bits | ((flags >> (place * 2 + first) & 1) as u8) << place);
            let moved = (number(HEADER + 12)? as i32, number(HEADER + 16)? as i32);
            Some((device, vec![Input::Mouse { pressed: buttons(0), released: buttons(1), wheel: if flags & 0x400 != 0 { data } else { 0 }, horizontal: if flags & 0x800 != 0 { data } else { 0 }, moved }], None))
        }
        2 => {
            let (size, count) = (number(HEADER)? as usize, number(HEADER + 4)? as usize);
            let data = packet.get(HEADER + 8..)?;
            if size == 0 || size.checked_mul(count).is_none_or(|all| all > data.len()) {
                return None;
            }
            let reports = data.chunks_exact(size).take(count.min(MOST_REPORTS)).map(|report| Input::Report { data: report[..size.min(REPORT_LIMIT)].to_vec(), length: size }).collect();
            Some((device, reports, (count > MOST_REPORTS).then(|| format!("A packet had {count} reports, only the first {MOST_REPORTS} are used"))))
        }
        _ => None,
    }
}

/// One device of Raw Input.
#[derive(Clone)]
struct RawDevice {
    path: String,
    kind: DeviceKind,
    ids: String,
    usage_page: u16,
    usage: u16,
    name: String,
}

pub(crate) fn raw_path(handle: isize) -> Result<String, String> {
    let mut length = 0;
    if unsafe { GetRawInputDeviceInfoW(handle, RIDI_DEVICENAME, std::ptr::null_mut(), &mut length) } == FAILED {
        return Err(windows_error("no name"));
    }
    let mut units = vec![0u16; length as usize + 1];
    if unsafe { GetRawInputDeviceInfoW(handle, RIDI_DEVICENAME, units.as_mut_ptr().cast(), &mut length) } == FAILED {
        return Err(windows_error("no name"));
    }
    Ok(text_of(&units))
}

fn read_raw(handle: isize, kind: usize, path: String) -> Result<RawDevice, String> {
    let (mut info, mut size) = ([32u32, 0, 0, 0, 0, 0, 0, 0], 32);
    if unsafe { GetRawInputDeviceInfoW(handle, RIDI_DEVICEINFO, info.as_mut_ptr().cast(), &mut size) } == FAILED {
        return Err(windows_error("no information"));
    }
    let (kind, ids, usage_page, usage, name) = match kind {
        0 => (DeviceKind::Mouse, ids_of_path(&path), 1, 2, "Mouse device"),
        1 => (DeviceKind::Keyboard, ids_of_path(&path), 1, 6, "Keyboard device"),
        _ => (DeviceKind::Hid, format!("{:04X}:{:04X}", info[2], info[3]), (info[5] & 0xFFFF) as u16, (info[5] >> 16) as u16, "HID device"),
    };
    Ok(RawDevice { name: device_name(&path).unwrap_or_else(|| name.to_string()), path, kind, ids, usage_page, usage })
}

/// Keyboards and media keys. The hook reads them itself while it keeps the keys of a device.
const HOOK_USAGES: [(u16, u16); 2] = [(1, 6), (0x0C, 1)];

/// Windows gives each kind of Raw Input to one window of a program. This says which one has the kinds of `HOOK_USAGES`.
#[derive(Default)]
struct Owner {
    /// The window of the watcher.
    window: isize,
    is_hook: bool,
}

fn register_for(page: u16, usage: u16, window: isize) -> bool {
    let entry = Registration { page, usage, flags: RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, window };
    unsafe { RegisterRawInputDevices(&entry, 1, std::mem::size_of::<Registration>() as u32) != 0 }
}

/// The thread with the hidden window.
struct Watcher {
    window: isize,
    tell: Tell,
    raw: HashMap<isize, RawDevice>,
    hid: BTreeMap<String, HidFacts>,
    identities: HashMap<String, (Instant, Identity)>,
    registered: BTreeSet<(u16, u16)>,
    shown: Option<Inventory>,
    wants_movement: Arc<AtomicBool>,
    owner: Arc<Mutex<Owner>>,
}

impl Watcher {
    fn problem(&self, text: String) {
        (self.tell)(BackendEvent::Problem { path: None, text });
    }

    fn register(&mut self, page: u16, usage: u16) {
        if !self.registered.insert((page, usage)) {
            return;
        }
        let owner = self.owner.lock().unwrap_or_else(PoisonError::into_inner);
        // The hook has these now. `hold_back` gives them to this window later.
        if owner.is_hook && HOOK_USAGES.contains(&(page, usage)) {
            return;
        }
        if !register_for(page, usage, self.window) {
            self.problem(windows_error(&format!("Windows gives no input of the kind {page:04X}:{usage:04X}")));
        }
    }

    /// Reads the devices of Raw Input. The answer has the lines for the report.
    fn read_raw_list(&mut self) -> Result<Vec<String>, String> {
        let size = std::mem::size_of::<[usize; 2]>() as u32;
        let mut list = Vec::new();
        for attempt in 0..3 {
            let mut count = 0;
            if unsafe { GetRawInputDeviceList(std::ptr::null_mut(), &mut count, size) } == FAILED {
                return Err(windows_error("The list of Raw Input failed"));
            }
            list = vec![[0usize; 2]; count as usize];
            let found = if count == 0 { 0 } else { unsafe { GetRawInputDeviceList(list.as_mut_ptr(), &mut count, size) } };
            if found != FAILED {
                list.truncate(found as usize);
                break;
            }
            // The list can grow between the two calls.
            if attempt == 2 {
                return Err(windows_error("The list of Raw Input failed"));
            }
        }
        let (mut devices, mut skipped) = (HashMap::new(), Vec::new());
        for [handle, kind] in &list {
            let (handle, kind) = (*handle as isize, *kind & 0xFFFF_FFFF);
            let device = raw_path(handle).and_then(|path| match self.raw.get(&handle).filter(|known| known.path == path) {
                Some(known) => Ok(known.clone()),
                None => read_raw(handle, kind, path),
            });
            match device {
                Ok(device) => drop(devices.insert(handle, device)),
                // A device can leave while the list is read.
                Err(problem) => skipped.push(format!("skipped: kind {kind}, {problem}")),
            }
        }
        let mut facts = vec![format!("Raw Input: {} listed, {} used, {} skipped", list.len(), devices.len(), skipped.len())];
        facts.extend(skipped.into_iter().take(SKIPPED_SHOWN));
        self.raw = devices;
        Ok(facts)
    }

    fn read_hid_list(&mut self) -> Result<(), String> {
        let mut devices = BTreeMap::new();
        for path in hid_paths()? {
            let key = path_key(&path);
            let facts = self.hid.remove(&key).unwrap_or_else(|| {
                let (facts, problem) = read_hid(&path);
                if let Some(problem) = problem {
                    self.problem(format!("{}: {problem} | {path}", facts.name));
                }
                facts
            });
            devices.insert(key, facts);
        }
        self.hid = devices;
        Ok(())
    }

    fn identity(&mut self, path: &str) -> Identity {
        let key = path_key(path);
        if let Some((_, identity)) = self.identities.get(&key).filter(|(read, _)| read.elapsed() < IDENTITY_AGE) {
            return identity.clone();
        }
        let identity = read_identity(path).unwrap_or_else(|_| Identity { group: format!("path:{key}"), ..Identity::default() });
        self.identities.insert(key, (Instant::now(), identity.clone()));
        identity
    }

    /// Reads all lists and tells the new one when something changed. A list that cannot be read stays as it was.
    fn refresh(&mut self) {
        let mut facts = self.read_raw_list().unwrap_or_else(|problem| vec![problem]);
        if let Err(problem) = self.read_hid_list() {
            facts.push(problem);
        }
        facts.push(format!("HID: {} inputs", self.hid.len()));
        let usages: BTreeSet<(u16, u16)> = self.raw.values().map(|device| (device.usage_page, device.usage)).filter(|(page, usage)| *page != 0 && *usage != 0).chain([(1, 6), (1, 2)]).collect();
        for (page, usage) in usages {
            self.register(page, usage);
        }
        let mut devices: BTreeMap<String, Device> = self.raw.values().map(|raw| (path_key(&raw.path), Device { path: raw.path.clone(), name: raw.name.clone(), kind: raw.kind, ids: raw.ids.clone(), usage_page: raw.usage_page, usage: raw.usage, report_bytes: 0, is_observed: true, identity: Identity::default() })).collect();
        for (key, hid) in &self.hid {
            let device = devices.entry(key.clone()).or_insert_with(|| Device {
                path: hid.path.clone(),
                name: String::new(),
                kind: match (hid.usage_page, hid.usage) {
                    (1, 6) => DeviceKind::Keyboard,
                    (1, 2) => DeviceKind::Mouse,
                    _ => DeviceKind::Hid,
                },
                ids: hid.ids.clone(),
                usage_page: hid.usage_page,
                usage: hid.usage,
                report_bytes: 0,
                is_observed: false,
                identity: Identity::default(),
            });
            (device.name, device.report_bytes) = (hid.name.clone(), hid.report_bytes);
        }
        for device in devices.values_mut() {
            device.identity = self.identity(&device.path);
        }
        self.identities.retain(|key, _| devices.contains_key(key));
        let inventory = Inventory { devices, is_remote: is_remote(), facts };
        if self.shown.as_ref() != Some(&inventory) {
            self.shown = Some(inventory.clone());
            (self.tell)(BackendEvent::Devices(inventory));
        }
    }

    fn on_input(&self, input: isize) {
        let Some((handle, inputs, problem)) = read_message(input) else { return };
        // Input that a program sends has no device.
        let Some(device) = self.raw.get(&handle) else { return };
        let (tick, wants_movement) = (tick(), self.wants_movement.load(Ordering::Relaxed));
        for input in inputs {
            let event = InputEvent { path: device.path.clone(), tick, route: Route::Observed, input };
            if wants_movement || !event.is_movement() {
                (self.tell)(BackendEvent::Input(event));
            }
        }
        if let Some(problem) = problem {
            self.problem(problem);
        }
    }

    fn run(mut self) {
        let mut next = Instant::now();
        loop {
            if next <= Instant::now() {
                self.refresh();
                next = Instant::now() + REFRESH_PAUSE;
            }
            let pause = next.saturating_duration_since(Instant::now()).as_millis() as u32 + 1;
            unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, pause, QS_ALLINPUT) };
            let mut message = Message::default();
            while unsafe { PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) } != 0 {
                match message.message {
                    WM_QUIT => return self.close(),
                    WM_INPUT => self.on_input(message.lparam),
                    WM_INPUT_DEVICE_CHANGE => {
                        // 2: the device is gone.
                        if let Some(device) = self.raw.get(&message.lparam).filter(|_| message.wparam == 2) {
                            (self.tell)(BackendEvent::Problem { path: Some(device.path.clone()), text: "Input disconnected".to_string() });
                        }
                        next = Instant::now() + Duration::from_millis(100);
                    }
                    WM_APP_REFRESH => next = Instant::now(),
                    _ => {}
                }
                unsafe { DispatchMessageW(&message) };
            }
        }
    }

    fn close(self) {
        for (page, usage) in &self.registered {
            let entry = Registration { page: *page, usage: *usage, flags: RIDEV_REMOVE, window: 0 };
            unsafe { RegisterRawInputDevices(&entry, 1, std::mem::size_of::<Registration>() as u32) };
        }
        unsafe { DestroyWindow(self.window) };
    }
}

/// An event of Windows that a thread waits for.
struct Event(isize);

impl Event {
    fn new() -> Result<Event, String> {
        let handle = unsafe { CreateEventW(std::ptr::null(), 1, 0, std::ptr::null()) };
        if handle == 0 { Err(windows_error("CreateEventW")) } else { Ok(Event(handle)) }
    }
}

impl Drop for Event {
    fn drop(&mut self) {
        unsafe { CloseHandle(self.0) };
    }
}

/// Reads the reports of one input until `stop` is set. The buffer and the request live here until Windows is done with them.
fn read_reports(file: &HidFile, stop: &Event, length: usize, on_report: &dyn Fn(&[u8])) -> Result<(), String> {
    let (done, mut buffer) = (Event::new()?, vec![0u8; length]);
    loop {
        let (mut request, mut bytes) = (Overlapped { event: done.0, ..Overlapped::default() }, 0);
        // ReadFile itself resets the event.
        let is_done = unsafe { ReadFile(file.0, buffer.as_mut_ptr(), length as u32, std::ptr::null_mut(), &mut request) } != 0;
        if !is_done && std::io::Error::last_os_error().raw_os_error() != Some(ERROR_IO_PENDING) {
            return Err(windows_error("The device cannot be read"));
        }
        // The stop event is first, so it wins when both are set.
        if unsafe { WaitForMultipleObjects(2, [stop.0, done.0].as_ptr(), 0, INFINITE) } != 1 {
            unsafe {
                CancelIoEx(file.0, &mut request);
                GetOverlappedResult(file.0, &mut request, &mut bytes, 1);
            }
            return Ok(());
        }
        if unsafe { GetOverlappedResult(file.0, &mut request, &mut bytes, 0) } == 0 {
            return Err(windows_error("The device cannot be read"));
        }
        if bytes == 0 {
            return Err("The device sent an empty report".to_string());
        }
        on_report(&buffer[..bytes as usize]);
    }
}

struct Reader {
    stop: Arc<Event>,
    is_open: Arc<AtomicBool>,
}

impl Reader {
    fn start(path: &str, tell: Tell) -> Result<Reader, String> {
        let file = HidFile::open(path, GENERIC_READ, FILE_FLAG_OVERLAPPED)?;
        let length = file.caps()?.report_bytes;
        if length == 0 {
            return Err("This input has no reports".to_string());
        }
        let reader = Reader { stop: Arc::new(Event::new()?), is_open: Arc::new(AtomicBool::new(true)) };
        let (path, stop, is_open) = (path.to_string(), reader.stop.clone(), reader.is_open.clone());
        std::thread::spawn(move || {
            let on_report = |report: &[u8]| tell(BackendEvent::Input(InputEvent { path: path.clone(), tick: tick(), route: Route::Direct, input: Input::Report { data: report[..report.len().min(REPORT_LIMIT)].to_vec(), length: report.len() } }));
            let result = read_reports(&file, &stop, length, &on_report);
            is_open.store(false, Ordering::Relaxed);
            if let Err(text) = result {
                tell(BackendEvent::Problem { path: Some(path), text });
            }
        });
        Ok(reader)
    }
}

impl Drop for Reader {
    fn drop(&mut self) {
        unsafe { SetEvent(self.stop.0) };
    }
}

/// Raw Input and the HID readers. Dropping it ends them.
pub struct WindowsDevices {
    thread_id: u32,
    thread: Option<JoinHandle<()>>,
    tell: Tell,
    readers: RefCell<HashMap<String, Reader>>,
    wants_movement: Arc<AtomicBool>,
    owner: Arc<Mutex<Owner>>,
}

impl WindowsDevices {
    pub fn start(tell: impl Fn(BackendEvent) + Send + Sync + 'static) -> Result<WindowsDevices, String> {
        let (tell, wants_movement): (Tell, _) = (Arc::new(tell), Arc::new(AtomicBool::new(false)));
        let (ready_sender, ready) = mpsc::channel::<Result<u32, String>>();
        let owner = Arc::new(Mutex::new(Owner::default()));
        let (thread_tell, movement, thread_owner) = (tell.clone(), wants_movement.clone(), owner.clone());
        let thread = std::thread::spawn(move || {
            let window = match message_window() {
                Ok(window) => window,
                Err(problem) => return drop(ready_sender.send(Err(problem))),
            };
            thread_owner.lock().unwrap_or_else(PoisonError::into_inner).window = window;
            let _ = ready_sender.send(Ok(unsafe { GetCurrentThreadId() }));
            Watcher { window, tell: thread_tell, raw: HashMap::new(), hid: BTreeMap::new(), identities: HashMap::new(), registered: BTreeSet::new(), shown: None, wants_movement: movement, owner: thread_owner }.run();
        });
        let thread_id = ready.recv().map_err(|_| "The thread of the device input ended")??;
        Ok(WindowsDevices { thread_id, thread: Some(thread), tell, readers: RefCell::default(), wants_movement, owner })
    }
}

impl Drop for WindowsDevices {
    fn drop(&mut self) {
        let _ = self.hold_back(&BTreeSet::new());
        self.readers.borrow_mut().clear();
        unsafe { PostThreadMessageW(self.thread_id, WM_QUIT, 0, 0) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

impl DeviceBackend for WindowsDevices {
    fn now(&self) -> u64 {
        tick()
    }

    fn refresh(&self) {
        unsafe { PostThreadMessageW(self.thread_id, WM_APP_REFRESH, 0, 0) };
    }

    fn identity(&self, path: &str) -> Result<Identity, String> {
        read_identity(path)
    }

    fn report_format(&self, path: &str) -> Result<Rc<dyn ReportFormat>, String> {
        Ok(Rc::new(HidFormat::read(path)?))
    }

    fn start_reading(&self, path: &str) -> Result<(), String> {
        if !self.is_reading(path) {
            let reader = Reader::start(path, self.tell.clone())?;
            self.readers.borrow_mut().insert(path_key(path), reader);
        }
        Ok(())
    }

    fn stop_reading(&self, path: &str) {
        self.readers.borrow_mut().remove(&path_key(path));
    }

    fn is_reading(&self, path: &str) -> bool {
        self.readers.borrow().get(&path_key(path)).is_some_and(|reader| reader.is_open.load(Ordering::Relaxed))
    }

    fn watch_movement(&self, is_on: bool) {
        self.wants_movement.store(is_on, Ordering::Relaxed);
    }

    fn hold_back(&self, paths: &BTreeSet<String>) -> Result<(), String> {
        let mut owner = self.owner.lock().unwrap_or_else(PoisonError::into_inner);
        let give_back = |owner: &Owner| {
            for (page, usage) in HOOK_USAGES {
                register_for(page, usage, owner.window);
            }
        };
        if paths.is_empty() {
            crate::own_keys::choose(paths, None);
            if std::mem::take(&mut owner.is_hook) {
                give_back(&owner);
            }
            return Ok(());
        }
        if !owner.is_hook {
            let window = crate::own_keys::window().ok_or("The keyboard hook of Haribol does not run.")?;
            if !HOOK_USAGES.iter().all(|(page, usage)| register_for(*page, *usage, window)) {
                let problem = windows_error("Windows gives no keys to the hook");
                give_back(&owner);
                return Err(problem);
            }
            owner.is_hook = true;
        }
        crate::own_keys::choose(paths, Some(self.tell.clone()));
        Ok(())
    }

    fn key_label(&self, _scan: u16, code: u16, side: u8) -> Option<String> {
        key_from_code(code, side & 1 != 0).map(|key| key.name())
    }
}

/// The calls for a Huion Keydial K20.
pub struct WindowsK20;

impl K20Port for WindowsK20 {
    fn usb_id(&self, path: &str) -> Result<String, String> {
        usb_device_id(path)
    }

    fn check(&self, path: &str) -> Result<K20Facts, String> {
        check_k20(path)
    }

    fn request_raw(&self, path: &str) -> Result<(), String> {
        request_k20_raw(path)
    }
}

/// Notes when Raw Input tells of a key, for the self test. It works on this thread for the given time, and also sees keys that a program sends.
pub(crate) fn times_of_key(wanted: u16, ready: mpsc::Sender<()>, time: Duration) -> Result<Vec<Instant>, String> {
    let window = message_window()?;
    if !listen(1, 6, Some(window)) {
        let problem = windows_error("Windows gives no keys");
        unsafe { DestroyWindow(window) };
        return Err(problem);
    }
    let _ = ready.send(());
    let (end, mut times, mut message) = (Instant::now() + time, Vec::new(), Message::default());
    while Instant::now() < end {
        unsafe { MsgWaitForMultipleObjects(0, std::ptr::null(), 0, end.saturating_duration_since(Instant::now()).as_millis() as u32 + 1, QS_ALLINPUT) };
        while unsafe { PeekMessageW(&mut message, 0, 0, 0, PM_REMOVE) } != 0 {
            let now = Instant::now();
            if message.message == WM_INPUT && read_message(message.lparam).is_some_and(|(_, inputs, _)| matches!(inputs[..], [Input::Key { code, .. }] if code == wanted)) {
                times.push(now);
            }
            unsafe { DispatchMessageW(&message) };
        }
    }
    listen(1, 6, None);
    unsafe { DestroyWindow(window) };
    Ok(times)
}

/// Reads the devices one time, for the self test. It returns the number of inputs, and how many have a known physical device.
pub(crate) fn count_devices() -> Result<(usize, usize), String> {
    let (sender, events) = mpsc::channel();
    let devices = WindowsDevices::start(move |event| drop(sender.send(event)))?;
    let deadline = Instant::now() + Duration::from_secs(10);
    let found = loop {
        match events.recv_timeout(deadline.saturating_duration_since(Instant::now())) {
            Ok(BackendEvent::Devices(inventory)) => break inventory,
            Ok(_) => {}
            Err(_) => return Err("the list of devices did not come in 10 seconds".to_string()),
        }
    };
    // The format of each HID input is read too, without read access.
    for device in found.devices.values().filter(|device| device.kind == DeviceKind::Hid && (1..=REPORT_LIMIT).contains(&device.report_bytes)) {
        devices.report_format(&device.path).map_err(|problem| format!("{} ({}): {problem}", device.name, device.ids))?;
    }
    Ok((found.devices.len(), found.devices.values().filter(|device| device.identity.is_known).count()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use haribol_core::keys::Key;

    fn packet(kind: u32, body: &[u8]) -> Vec<u8> {
        let mut packet = vec![0u8; HEADER];
        packet[..4].copy_from_slice(&kind.to_le_bytes());
        packet[8..16].copy_from_slice(&101isize.to_le_bytes());
        packet.extend_from_slice(body);
        packet
    }

    fn hid_packet(size: u32, count: u32, data: &[u8]) -> Vec<u8> {
        packet(2, &[&size.to_le_bytes(), &count.to_le_bytes(), data].concat())
    }

    fn mouse_packet(flags: u16, data: i16, moved: (i32, i32)) -> Vec<u8> {
        packet(0, &[&[0; 4], &flags.to_le_bytes()[..], &data.to_le_bytes(), &[0; 4], &moved.0.to_le_bytes(), &moved.1.to_le_bytes(), &[0; 4]].concat())
    }

    #[test]
    fn a_key_keeps_its_scan_number_its_side_and_its_release() {
        for (flags, is_pressed) in [(2u8, true), (3, false)] {
            let (device, inputs, problem) = read_packet(&packet(1, &[0x1E, 0, flags, 0, 0, 0, 0x41, 0, 0, 0, 0, 0, 0, 0, 0, 0])).unwrap();
            assert_eq!((device, problem), (101, None));
            assert_eq!(inputs, [Input::Key { scan: 0x1E, code: 0x41, side: 1, is_pressed, key: Key::from_name("A") }]);
        }
    }

    #[test]
    fn a_wheel_has_a_sign_and_buttons_have_their_own_bits() {
        let read = |flags, data| read_packet(&mouse_packet(flags, data, (-20, 35))).unwrap().1.remove(0);
        assert_eq!(read(0x400, -120), Input::Mouse { pressed: 0, released: 0, wheel: -120, horizontal: 0, moved: (-20, 35) });
        assert_eq!(read(0x800, 120), Input::Mouse { pressed: 0, released: 0, wheel: 0, horizontal: 120, moved: (-20, 35) });
        assert_eq!(read(0x001 | 0x008 | 0x100, 0), Input::Mouse { pressed: 0b10001, released: 0b00010, wheel: 0, horizontal: 0, moved: (-20, 35) });
    }

    #[test]
    fn each_report_is_an_own_copy_and_a_long_one_is_cut() {
        let (_, inputs, _) = read_packet(&hid_packet(3, 2, &[8, 17, 18, 9, 33, 34])).unwrap();
        assert_eq!(inputs, [Input::Report { data: vec![8, 17, 18], length: 3 }, Input::Report { data: vec![9, 33, 34], length: 3 }]);
        let mut long = vec![0u8; 300];
        long[255] = 85;
        let (_, inputs, _) = read_packet(&hid_packet(300, 1, &long)).unwrap();
        let Input::Report { data, length } = &inputs[0] else { panic!("a report") };
        assert_eq!((data.len(), data[255], *length), (256, 85, 300));
    }

    #[test]
    fn a_damaged_packet_gives_nothing() {
        for packet in [hid_packet(4, 2, &[0; 4]), hid_packet(0, 1, &[0; 4]), hid_packet(u32::MAX, u32::MAX, &[0; 4]), packet(1, &[1, 0]), vec![0; 5], packet(9, &[0; 24])] {
            assert_eq!(read_packet(&packet), None);
        }
    }

    #[test]
    fn a_packet_gives_at_most_32_reports_and_says_so() {
        let (_, inputs, problem) = read_packet(&hid_packet(1, 33, &[1; 33])).unwrap();
        assert_eq!(inputs.len(), 32);
        assert!(problem.unwrap().contains("33 reports"));
    }

    #[test]
    fn the_structures_have_the_sizes_of_windows() {
        assert_eq!((std::mem::size_of::<Registration>(), std::mem::size_of::<Overlapped>()), (16, 32));
    }
}
