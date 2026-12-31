//! The volume of Windows for the fader and the wheel of the on-screen control surface: the loudness and the mute of the device that plays sound by default.
//! One thread per open window sets the values and looks for changes that another program made. It ends when its `SoundLink` is dropped. The COM calls are written by hand, as in `programs.rs`.

use haribol_core::control_surface::{Sound, SoundChange, SoundReport};
use std::ffi::c_void;
use std::sync::mpsc::{self, RecvTimeoutError};
use std::time::Duration;

/// How often the thread looks for a change of another program.
const LOOK_EVERY: Duration = Duration::from_millis(250);
const MULTI_THREADED: u32 = 0;
/// CLSCTX_ALL.
const ANY_CONTEXT: u32 = 23;
/// eRender and eMultimedia.
const PLAYS: i32 = 0;
const FOR_MEDIA: i32 = 1;

#[repr(C)]
struct Guid(u32, u16, u16, [u8; 8]);

const DEVICE_LIST_CLASS: Guid = Guid(0xbcde0395, 0xe52f, 0x467c, [0x8e, 0x3d, 0xc4, 0x57, 0x92, 0x91, 0x69, 0x2e]);
/// IMMDeviceEnumerator.
const DEVICE_LIST: Guid = Guid(0xa95664d2, 0x9614, 0x4f35, [0xa7, 0x46, 0xde, 0x8d, 0xb6, 0x36, 0x17, 0xe6]);
/// IAudioEndpointVolume.
const ENDPOINT_VOLUME: Guid = Guid(0x5cdf2c82, 0x841e, 0x4546, [0x97, 0x22, 0x0c, 0xf7, 0x40, 0x78, 0x22, 0x9a]);

type Object = *mut c_void;
type DefaultDevice = unsafe extern "system" fn(Object, i32, i32, *mut Object) -> i32;
type Activate = unsafe extern "system" fn(Object, *const Guid, u32, *mut c_void, *mut Object) -> i32;
type SetLevel = unsafe extern "system" fn(Object, f32, *const Guid) -> i32;
type GetLevel = unsafe extern "system" fn(Object, *mut f32) -> i32;
type SetMute = unsafe extern "system" fn(Object, i32, *const Guid) -> i32;
type GetMute = unsafe extern "system" fn(Object, *mut i32) -> i32;

#[link(name = "ole32")]
extern "system" {
    fn CoInitializeEx(reserved: *const c_void, model: u32) -> i32;
    fn CoUninitialize();
    fn CoCreateInstance(class: *const Guid, outer: Object, context: u32, interface: *const Guid, object: *mut Object) -> i32;
}

/// A COM object that goes back to Windows at its end.
struct Held(Object);

impl Held {
    unsafe fn from_call(call: impl FnOnce(*mut Object) -> i32) -> Option<Held> {
        let mut object: Object = std::ptr::null_mut();
        (call(&mut object) >= 0 && !object.is_null()).then_some(Held(object))
    }

    /// The method at this place of the interface.
    unsafe fn method<Function: Copy>(&self, place: usize) -> Function {
        let table = *(self.0 as *const *const *const c_void);
        std::mem::transmute_copy(&*table.add(place))
    }
}

impl Drop for Held {
    fn drop(&mut self) {
        unsafe { self.method::<unsafe extern "system" fn(Object) -> u32>(2)(self.0) };
    }
}

/// The volume of the default device. It is asked for each time, because the user can plug in other headphones.
unsafe fn endpoint(devices: &Held) -> Option<Held> {
    let device = Held::from_call(|object| devices.method::<DefaultDevice>(4)(devices.0, PLAYS, FOR_MEDIA, object))?;
    Held::from_call(|object| device.method::<Activate>(3)(device.0, &ENDPOINT_VOLUME, ANY_CONTEXT, std::ptr::null_mut(), object))
}

unsafe fn read(volume: &Held) -> Option<Sound> {
    let (mut level, mut is_muted) = (0f32, 0);
    let is_read = volume.method::<GetLevel>(9)(volume.0, &mut level) >= 0 && volume.method::<GetMute>(15)(volume.0, &mut is_muted) >= 0;
    is_read.then(|| Sound { level: (level.clamp(0.0, 1.0) * 1000.0).round() as u16, is_muted: is_muted != 0 })
}

unsafe fn write(volume: &Held, change: SoundChange) {
    if let Some(level) = change.level {
        volume.method::<SetLevel>(7)(volume.0, f32::from(level.min(1000)) / 1000.0, std::ptr::null());
    }
    if let Some(is_muted) = change.is_muted {
        volume.method::<SetMute>(14)(volume.0, is_muted.into(), std::ptr::null());
    }
}

pub struct SoundLink(mpsc::Sender<SoundChange>);

impl SoundLink {
    /// `report` gets the sound at the start and after each change, on the thread of the link.
    pub fn start(report: impl Fn(SoundReport) + Send + 'static) -> SoundLink {
        let (sender, changes) = mpsc::channel();
        std::thread::spawn(move || unsafe {
            let is_started = CoInitializeEx(std::ptr::null(), MULTI_THREADED) >= 0;
            work(&changes, &report);
            if is_started {
                CoUninitialize();
            }
        });
        SoundLink(sender)
    }

    pub fn send(&self, change: SoundChange) {
        let _ = self.0.send(change);
    }
}

unsafe fn work(changes: &mpsc::Receiver<SoundChange>, report: &dyn Fn(SoundReport)) {
    let devices = Held::from_call(|object| CoCreateInstance(&DEVICE_LIST_CLASS, std::ptr::null_mut(), ANY_CONTEXT, &DEVICE_LIST, object));
    let (mut told, mut id) = (None, 0);
    loop {
        let volume = devices.as_ref().and_then(|devices| endpoint(devices));
        let now = SoundReport { id, sound: volume.as_ref().and_then(|volume| read(volume)) };
        if told != Some(now) {
            told = Some(now);
            report(now);
        }
        match changes.recv_timeout(LOOK_EVERY) {
            Ok(first) => {
                let change = changes.try_iter().fold(first, SoundChange::join);
                id = change.id;
                if let Some(volume) = &volume {
                    write(volume, change);
                }
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// It only reads: the sound of the user stays as it is. A computer without a sound device tells None.
    #[test]
    fn the_volume_of_windows_is_read_and_the_thread_ends_with_its_link() {
        let (sender, sounds) = mpsc::channel();
        let link = SoundLink::start(move |sound| {
            let _ = sender.send(sound);
        });
        let first = sounds.recv_timeout(Duration::from_secs(10)).unwrap();
        assert!(first.id == 0 && first.sound.is_none_or(|sound| sound.level <= 1000), "{first:?}");
        drop(link);
        while sounds.recv_timeout(Duration::from_secs(10)).is_ok() {}
        assert_eq!(sounds.try_recv(), Err(mpsc::TryRecvError::Disconnected));
    }
}
