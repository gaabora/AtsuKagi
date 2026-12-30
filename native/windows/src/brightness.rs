//! The brightness of the monitors on Windows (`core/src/brightness.rs`): DDC/CI for a monitor with a cable, and the driver of the display for the panel of a laptop, which has no DDC/CI.
//! Everything runs on one own thread, because a monitor needs up to some hundred milliseconds for an answer. The thread starts with the first order.
//! The handles of the monitors are opened for each group of orders and closed after it. So a change of the monitors or the sleep of the computer leaves no old handle.

use crate::api::NativeRect;
use crate::hid_api::text_of;
use haribol_core::brightness::{Dimmer, Level, Order, Report, Screen, Screens};
use haribol_core::Rect;
use std::cell::{Cell, OnceCell};
use std::ffi::c_void;
use std::sync::mpsc;
use std::time::{Duration, Instant};

/// The luminance in the list of controls that all monitors with DDC/CI share.
const VCP_LUMINANCE: u8 = 0x10;
/// A monitor can miss a question while it is busy with the last one.
const TRIES: usize = 3;
const TRY_PAUSE: Duration = Duration::from_millis(50);
const SM_REMOTESESSION: i32 = 0x1000;
const QDC_ONLY_ACTIVE_PATHS: u32 = 2;
/// `DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME`.
const GET_SOURCE_NAME: u32 = 1;
/// The outputs for the panel of a laptop: LVDS, embedded DisplayPort, embedded UDI, and "internal".
const PANEL_OUTPUTS: [u32; 4] = [6, 11, 13, 0x8000_0000];
/// `IOCTL_VIDEO_QUERY_SUPPORTED_BRIGHTNESS`, `..._QUERY_DISPLAY_BRIGHTNESS` and `..._SET_DISPLAY_BRIGHTNESS`.
const PANEL_LEVELS: u32 = 0x23_0494;
const PANEL_READ: u32 = 0x23_0498;
const PANEL_WRITE: u32 = 0x23_049C;
/// The policy byte: the value for a computer without its charger, and the one for both.
const ON_BATTERY: u8 = 2;
const ON_BOTH: u8 = 3;

const NO_ANSWER: &str = "it does not answer over DDC/CI. Some monitors have a switch for DDC/CI in their own menu";
const IS_REMOTE: &str = "the brightness cannot change over Remote Desktop";

/// PHYSICAL_MONITOR of Windows.
#[repr(C)]
#[derive(Clone, Copy)]
struct PhysicalMonitor {
    handle: isize,
    description: [u16; 128],
}

/// MONITORINFOEXW of Windows.
#[repr(C)]
struct MonitorInfo {
    size: u32,
    monitor: NativeRect,
    work: NativeRect,
    flags: u32,
    device: [u16; 32],
}

/// DISPLAYCONFIG_PATH_INFO of Windows: only the parts that are used here have a name.
#[repr(C)]
#[derive(Clone, Copy, Default)]
struct DisplayPath {
    adapter: [u32; 2],
    source: u32,
    source_state: [u32; 2],
    target: [u32; 4],
    output: u32,
    rest: [u32; 8],
}

/// DISPLAYCONFIG_SOURCE_DEVICE_NAME of Windows.
#[repr(C)]
struct SourceName {
    kind: u32,
    size: u32,
    adapter: [u32; 2],
    source: u32,
    device: [u16; 32],
}

type MonitorCallback = unsafe extern "system" fn(isize, isize, *mut NativeRect, isize) -> i32;

#[link(name = "user32")]
extern "system" {
    fn EnumDisplayMonitors(context: isize, clip: *const NativeRect, callback: MonitorCallback, parameter: isize) -> i32;
    fn GetMonitorInfoW(monitor: isize, info: *mut MonitorInfo) -> i32;
    fn GetSystemMetrics(index: i32) -> i32;
    fn GetDisplayConfigBufferSizes(flags: u32, paths: *mut u32, modes: *mut u32) -> i32;
    fn QueryDisplayConfig(flags: u32, path_count: *mut u32, paths: *mut DisplayPath, mode_count: *mut u32, modes: *mut [u64; 8], topology: *mut u32) -> i32;
    fn DisplayConfigGetDeviceInfo(request: *mut SourceName) -> i32;
}

#[link(name = "dxva2")]
extern "system" {
    fn GetNumberOfPhysicalMonitorsFromHMONITOR(monitor: isize, count: *mut u32) -> i32;
    fn GetPhysicalMonitorsFromHMONITOR(monitor: isize, count: u32, list: *mut PhysicalMonitor) -> i32;
    fn DestroyPhysicalMonitor(handle: isize) -> i32;
    fn GetVCPFeatureAndVCPFeatureReply(handle: isize, code: u8, kind: *mut u32, now: *mut u32, most: *mut u32) -> i32;
    fn SetVCPFeature(handle: isize, code: u8, value: u32) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn CreateFileW(name: *const u16, access: u32, share: u32, security: *const c_void, creation: u32, flags: u32, template: isize) -> isize;
    fn DeviceIoControl(device: isize, code: u32, input: *const c_void, input_size: u32, output: *mut c_void, output_size: u32, returned: *mut u32, overlapped: *mut c_void) -> i32;
    fn CloseHandle(handle: isize) -> i32;
}

/// The driver of the panel of a laptop. All values are percent.
struct Panel(isize);

impl Panel {
    fn open() -> Option<Panel> {
        let name: Vec<u16> = "\\\\.\\LCD\0".encode_utf16().collect();
        // Reading rights, shared with everyone, only when it exists.
        let device = unsafe { CreateFileW(name.as_ptr(), 0x8000_0000, 3, std::ptr::null(), 3, 0, 0) };
        (device != -1).then_some(Panel(device))
    }

    fn ask(&self, code: u32, input: &[u8], output: &mut [u8]) -> Option<usize> {
        let mut returned = 0;
        let is_done = unsafe { DeviceIoControl(self.0, code, input.as_ptr().cast(), input.len() as u32, output.as_mut_ptr().cast(), output.len() as u32, &mut returned, std::ptr::null_mut()) } != 0;
        is_done.then_some(returned as usize)
    }

    fn read(&self) -> Option<Level> {
        let mut state = [0u8; 3];
        self.ask(PANEL_READ, &[], &mut state).filter(|size| *size == 3)?;
        Some(Level { now: u32::from(if state[0] == ON_BATTERY { state[2] } else { state[1] }), most: 100 })
    }

    fn write(&self, value: u32) -> Option<()> {
        let mut levels = [0u8; 256];
        let count = self.ask(PANEL_LEVELS, &[], &mut levels)?;
        let level = nearest(&levels[..count], value)?;
        self.ask(PANEL_WRITE, &[ON_BOTH, level, level], &mut []).map(|_| ())
    }
}

impl Drop for Panel {
    fn drop(&mut self) {
        unsafe { CloseHandle(self.0) };
    }
}

/// A panel can have fewer levels than percents.
fn nearest(levels: &[u8], value: u32) -> Option<u8> {
    levels.iter().copied().min_by_key(|level| u32::from(*level).abs_diff(value))
}

/// The display names of the panels that are a part of the computer.
fn panel_names() -> Vec<String> {
    let (mut path_count, mut mode_count) = (0, 0);
    unsafe {
        if GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &mut path_count, &mut mode_count) != 0 {
            return Vec::new();
        }
        let (mut paths, mut modes) = (vec![DisplayPath::default(); path_count as usize], vec![[0u64; 8]; mode_count as usize]);
        if QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &mut path_count, paths.as_mut_ptr(), &mut mode_count, modes.as_mut_ptr(), std::ptr::null_mut()) != 0 {
            return Vec::new();
        }
        paths.truncate(path_count as usize);
        paths.iter().filter(|path| PANEL_OUTPUTS.contains(&path.output)).filter_map(|path| {
            let mut name = SourceName { kind: GET_SOURCE_NAME, size: std::mem::size_of::<SourceName>() as u32, adapter: path.adapter, source: path.source, device: [0; 32] };
            (DisplayConfigGetDeviceInfo(&mut name) == 0).then(|| text_of(&name.device))
        }).collect()
    }
}

/// The monitors of one group of orders.
#[derive(Default)]
struct WindowsScreens {
    /// The name and the handle of Windows for each monitor of the desktop.
    monitors: Vec<(String, isize)>,
    /// The real monitors behind a name, more than one when they show the same picture.
    opened: Vec<(String, Vec<isize>)>,
}

impl WindowsScreens {
    fn handles(&mut self, name: &str) -> Vec<isize> {
        if let Some((_, handles)) = self.opened.iter().find(|(known, _)| known == name) {
            return handles.clone();
        }
        let Some(monitor) = self.monitors.iter().find(|(known, _)| known == name).map(|(_, monitor)| *monitor) else {
            return Vec::new();
        };
        let mut count = 0;
        let handles: Vec<isize> = unsafe {
            if GetNumberOfPhysicalMonitorsFromHMONITOR(monitor, &mut count) == 0 {
                count = 0;
            }
            let mut list = vec![PhysicalMonitor { handle: 0, description: [0; 128] }; count as usize];
            if count > 0 && GetPhysicalMonitorsFromHMONITOR(monitor, count, list.as_mut_ptr()) != 0 { list.iter().map(|physical| physical.handle).collect() } else { Vec::new() }
        };
        self.opened.push((name.to_string(), handles.clone()));
        handles
    }

    fn problem() -> String {
        if unsafe { GetSystemMetrics(SM_REMOTESESSION) } != 0 { IS_REMOTE } else { NO_ANSWER }.to_string()
    }
}

/// Asks until there is an answer, a few times.
fn patient<Value>(mut ask: impl FnMut() -> Option<Value>) -> Option<Value> {
    (0..TRIES).find_map(|number| {
        if number > 0 {
            std::thread::sleep(TRY_PAUSE);
        }
        ask()
    })
}

impl Screens for WindowsScreens {
    fn list(&mut self) -> Vec<Screen> {
        unsafe extern "system" fn add(monitor: isize, _context: isize, _rect: *mut NativeRect, list: isize) -> i32 {
            let mut info: MonitorInfo = std::mem::zeroed();
            info.size = std::mem::size_of::<MonitorInfo>() as u32;
            if GetMonitorInfoW(monitor, &mut info) != 0 {
                let area = &info.monitor;
                let bounds = Rect { left: area.left, top: area.top, width: area.right - area.left, height: area.bottom - area.top };
                (*(list as *mut Vec<(Screen, isize)>)).push((Screen { name: text_of(&info.device), bounds }, monitor));
            }
            1
        }
        let mut found: Vec<(Screen, isize)> = Vec::new();
        unsafe { EnumDisplayMonitors(0, std::ptr::null(), add, &mut found as *mut Vec<(Screen, isize)> as isize) };
        self.monitors = found.iter().map(|(screen, monitor)| (screen.name.clone(), *monitor)).collect();
        found.into_iter().map(|(screen, _)| screen).collect()
    }

    fn read(&mut self, name: &str) -> Result<Level, String> {
        let handles = self.handles(name);
        let ask = |handle: isize| {
            let (mut kind, mut now, mut most) = (0, 0, 0);
            let is_done = unsafe { GetVCPFeatureAndVCPFeatureReply(handle, VCP_LUMINANCE, &mut kind, &mut now, &mut most) } != 0;
            (is_done && most > 0).then_some(Level { now: now.min(most), most })
        };
        let level = if handles.is_empty() { None } else { patient(|| handles.iter().find_map(|handle| ask(*handle))) };
        level.or_else(|| panel_names().iter().any(|panel| panel == name).then(Panel::open).flatten()?.read()).ok_or_else(Self::problem)
    }

    fn write(&mut self, name: &str, value: u32) -> Result<(), String> {
        let handles = self.handles(name);
        let mut is_done = false;
        for handle in handles {
            is_done |= patient(|| (unsafe { SetVCPFeature(handle, VCP_LUMINANCE, value) } != 0).then_some(())).is_some();
        }
        if is_done {
            return Ok(());
        }
        panel_names().iter().any(|panel| panel == name).then(Panel::open).flatten().and_then(|panel| panel.write(value)).ok_or_else(Self::problem)
    }
}

impl Drop for WindowsScreens {
    fn drop(&mut self) {
        for handle in self.opened.iter().flat_map(|(_, handles)| handles) {
            unsafe { DestroyPhysicalMonitor(*handle) };
        }
    }
}

/// Gives an order to the thread of the monitors, which starts with the first one and ends when this function is dropped. `report` runs on that thread.
pub fn sender(report: impl Fn(Report) + Send + 'static) -> impl Fn(Order) {
    let (orders, thread) = (OnceCell::new(), Cell::new(Some(report)));
    move |order| {
        let orders: &mpsc::Sender<Order> = orders.get_or_init(|| {
            let (sender, receiver) = mpsc::channel();
            if let Some(report) = thread.take() {
                std::thread::spawn(move || run(&receiver, &report));
            }
            sender
        });
        let _ = orders.send(order);
    }
}

fn run(receiver: &mpsc::Receiver<Order>, report: &dyn Fn(Report)) {
    let (mut dimmer, started) = (Dimmer::default(), Instant::now());
    while let Ok(first) = receiver.recv() {
        // Everything that came during the last answer of a monitor.
        let orders: Vec<Order> = std::iter::once(first).chain(receiver.try_iter()).collect();
        for news in dimmer.run(&mut WindowsScreens::default(), &orders, started.elapsed().as_millis() as u64) {
            report(news);
        }
    }
}
/// What the monitors tell now, for the self test and for a check by hand. It changes nothing.
pub fn read_all() -> Vec<(String, Result<Level, String>)> {
    let mut screens = WindowsScreens::default();
    screens.list().into_iter().map(|screen| {
        let level = screens.read(&screen.name);
        (screen.name, level)
    }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_shapes_are_the_ones_of_windows() {
        assert_eq!((std::mem::size_of::<PhysicalMonitor>(), std::mem::size_of::<DisplayPath>(), std::mem::size_of::<SourceName>()), (264, 72, 84));
        assert_eq!(std::mem::offset_of!(DisplayPath, output), 36);
    }

    #[test]
    fn a_panel_with_few_levels_takes_the_nearest() {
        assert_eq!((nearest(&[0, 25, 50, 100], 40), nearest(&[], 40)), (Some(50), None));
    }

    /// It only reads. A computer without a monitor has an empty list.
    #[test]
    fn the_monitors_have_names_and_places() {
        let screens = WindowsScreens::default().list();
        assert!(screens.iter().all(|screen| !screen.name.is_empty() && screen.bounds.width > 0));
    }
}
