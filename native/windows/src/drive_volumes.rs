//! The disks and their volumes for the drive cards of the settings page. It follows `plugins/MetricsLogger/WindowsDriveVolumes.ahk`.
//! It only asks: each device is opened without read or write access, so it needs no administrator rights and nothing can change. Network and CD drives are left out, so a slow network share cannot stop it.

use haribol_core::metrics::{Disk, Volume};
use std::ffi::c_void;

const MAX_DISKS: u32 = 32;
/// Disk numbers can have gaps. After this number the first gap ends the search.
const SURE_DISKS: u32 = 15;
const NVME: u32 = 17;
const VOLUME_DISKS: u32 = 0x56_0000;
const STORAGE_QUERY: u32 = 0x2D_1400;
const DISK_GEOMETRY: u32 = 0x7_00A0;

#[link(name = "kernel32")]
extern "system" {
    fn FindFirstVolumeW(name: *mut u16, length: u32) -> isize;
    fn FindNextVolumeW(search: isize, name: *mut u16, length: u32) -> i32;
    fn FindVolumeClose(search: isize) -> i32;
    fn GetDriveTypeW(path: *const u16) -> u32;
    fn GetVolumePathNamesForVolumeNameW(volume: *const u16, names: *mut u16, length: u32, needed: *mut u32) -> i32;
    fn GetVolumeInformationW(path: *const u16, label: *mut u16, label_length: u32, serial: *mut u32, longest_name: *mut u32, flags: *mut u32, file_system: *mut u16, file_system_length: u32) -> i32;
    fn GetDiskFreeSpaceExW(path: *const u16, free: *mut u64, size: *mut u64, all_free: *mut u64) -> i32;
    fn QueryDosDeviceW(name: *const u16, target: *mut u16, length: u32) -> u32;
    fn CreateFileW(path: *const u16, access: u32, share: u32, security: *const c_void, creation: u32, flags: u32, template: isize) -> isize;
    fn DeviceIoControl(device: isize, code: u32, input: *const c_void, input_size: u32, output: *mut c_void, output_size: u32, returned: *mut u32, overlapped: *mut c_void) -> i32;
    fn CloseHandle(handle: isize) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

/// The text before the first zero.
fn text_of(units: &[u16]) -> String {
    String::from_utf16_lossy(units.split(|unit| *unit == 0).next().unwrap_or_default())
}

fn number_at(bytes: &[u8], place: usize) -> u32 {
    bytes.get(place..place + 4).map_or(0, |part| u32::from_le_bytes(part.try_into().unwrap_or_default()))
}

/// The text at this place of an answer of a device. Place 0 means no text.
fn text_at(bytes: &[u8], place: usize) -> String {
    let part = if place == 0 { &[] } else { bytes.get(place..).unwrap_or_default() };
    String::from_utf8_lossy(part.split(|byte| *byte == 0).next().unwrap_or_default()).trim_matches([' ', '\t', '\r', '\n', '.']).to_string()
}

struct Device(isize);

impl Device {
    fn open(path: &str) -> Option<Device> {
        // Shared for reading and writing, and only an existing device.
        let handle = unsafe { CreateFileW(wide(path).as_ptr(), 0, 3, std::ptr::null(), 3, 0, 0) };
        (handle != -1 && handle != 0).then_some(Device(handle))
    }

    /// The answer of the device to a question, None when it has none.
    fn ask(&self, code: u32, question: &[u8], size: usize) -> Option<Vec<u8>> {
        let (mut answer, mut returned) = (vec![0u8; size], 0u32);
        let is_answered = unsafe { DeviceIoControl(self.0, code, question.as_ptr().cast(), question.len() as u32, answer.as_mut_ptr().cast(), size as u32, &mut returned, std::ptr::null_mut()) } != 0;
        answer.truncate(returned as usize);
        is_answered.then_some(answer)
    }
}

impl Drop for Device {
    fn drop(&mut self) {
        unsafe { CloseHandle(self.0) };
    }
}

/// The numbers of the disks that hold a volume. A spanned volume has more than one.
fn disks_of(path: &str) -> Vec<u32> {
    let answer = Device::open(path.trim_end_matches('\\')).and_then(|device| device.ask(VOLUME_DISKS, &[], 8 + 24 * MAX_DISKS as usize)).unwrap_or_default();
    let mut disks = Vec::new();
    for place in 0..number_at(&answer, 0).min(MAX_DISKS) as usize {
        let disk = number_at(&answer, 8 + place * 24);
        if !disks.contains(&disk) {
            disks.push(disk);
        }
    }
    disks
}

/// `path` is the name that Windows gives a volume, with its last backslash.
fn read_volume(path: &str) -> Option<Volume> {
    let name = wide(path);
    unsafe {
        // Removable, fixed or in the memory. 4 is the network and 5 a CD.
        if !matches!(GetDriveTypeW(name.as_ptr()), 2 | 3 | 6) {
            return None;
        }
        let (mut names, mut length) = ([0u16; 1024], 0);
        let has_names = GetVolumePathNamesForVolumeNameW(name.as_ptr(), names.as_mut_ptr(), 1024, &mut length) != 0;
        let letters = if has_names { names.split(|unit| *unit == 0).take_while(|part| !part.is_empty()).map(String::from_utf16_lossy).collect() } else { Vec::new() };
        let (mut label, mut file_system) = ([0u16; 261], [0u16; 261]);
        let nothing = std::ptr::null_mut();
        if GetVolumeInformationW(name.as_ptr(), label.as_mut_ptr(), 261, nothing, nothing, nothing, file_system.as_mut_ptr(), 261) == 0 {
            return None;
        }
        let (mut free, mut size) = (0, 0);
        GetDiskFreeSpaceExW(name.as_ptr(), &mut free, &mut size, std::ptr::null_mut());
        // A volume of a program, for example of Google Drive, is no `HarddiskVolume`. Windows can name a disk for it anyway, so it gets none.
        let mut target = [0u16; 512];
        QueryDosDeviceW(wide(path.trim_start_matches(r"\\?\").trim_end_matches('\\')).as_ptr(), target.as_mut_ptr(), 512);
        let is_on_disk = text_of(&target).to_lowercase().strip_prefix(r"\device\harddiskvolume").is_some_and(|number| !number.is_empty() && number.chars().all(|letter| letter.is_ascii_digit()));
        Some(Volume { letters, label: text_of(&label), file_system: text_of(&file_system), size, free, disks: if is_on_disk { disks_of(path) } else { Vec::new() }, is_virtual: !is_on_disk })
    }
}

fn read_volumes() -> Vec<Volume> {
    let (mut name, mut volumes) = ([0u16; 512], Vec::new());
    unsafe {
        let search = FindFirstVolumeW(name.as_mut_ptr(), 512);
        if search == -1 || search == 0 {
            return volumes;
        }
        loop {
            volumes.extend(read_volume(&text_of(&name)));
            if FindNextVolumeW(search, name.as_mut_ptr(), 512) == 0 {
                break;
            }
        }
        FindVolumeClose(search);
    }
    volumes
}

/// The serial number and the model from the controller of an NVMe drive. Windows itself gives another number than the SMART tools show.
fn identify_nvme(device: &Device) -> Option<(String, String)> {
    const DATA: u32 = 4096;
    let mut question = vec![0u8; 48 + DATA as usize];
    // StorageAdapterProtocolSpecificProperty, the standard question, NVMe, Identify, the controller, and the place and size of the data. The property of the device gives no data without administrator rights.
    for (place, value) in [(0, 49u32), (4, 0), (8, 3), (12, 1), (16, 1), (24, 40), (28, DATA)] {
        question[place..place + 4].copy_from_slice(&value.to_le_bytes());
    }
    let answer = device.ask(STORAGE_QUERY, &question, question.len())?;
    let start = 8 + number_at(&answer, 24) as usize;
    let text = |from: usize, length: usize| answer.get(start + from..start + from + length).map(|bytes| String::from_utf8_lossy(bytes).trim_matches(['\0', ' ']).to_string());
    Some((text(4, 20)?, text(24, 40)?))
}

fn read_disk(number: u32) -> Option<Disk> {
    let device = Device::open(&format!(r"\\.\PhysicalDrive{number}"))?;
    // StorageDeviceProperty with the standard question.
    let answer = device.ask(STORAGE_QUERY, &[0; 12], 4096)?;
    let text = |place: usize| text_at(&answer, number_at(&answer, place) as usize);
    let (vendor, mut model, mut serial, bus) = (text(12), text(16), text(24), number_at(&answer, 28));
    if !vendor.is_empty() && !model.to_lowercase().contains(&vendor.to_lowercase()) {
        model = format!("{vendor} {model}").trim().to_string();
    }
    if let Some((own_serial, own_model)) = (bus == NVME).then(|| identify_nvme(&device)).flatten() {
        serial = own_serial;
        if !own_model.is_empty() {
            model = own_model;
        }
    }
    let size = device.ask(DISK_GEOMETRY, &[], 256).and_then(|geometry| Some(u64::from_le_bytes(geometry.get(24..32)?.try_into().ok()?))).unwrap_or(0);
    Some(Disk { number, model, serial, bus, size, is_removable: answer.get(10).is_some_and(|byte| *byte != 0) })
}

/// All disks and volumes as they are now. It takes a few milliseconds.
pub fn read() -> (Vec<Disk>, Vec<Volume>) {
    let volumes = read_volumes();
    let mut disks = Vec::new();
    for number in 0..MAX_DISKS {
        match read_disk(number) {
            Some(disk) => disks.push(disk),
            None if number > SURE_DISKS && !volumes.iter().any(|volume| volume.disks.contains(&number)) => break,
            None => {}
        }
    }
    (disks, volumes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_system_volume_has_a_size_and_a_letter() {
        let (disks, volumes) = read();
        let letter = std::env::var("SystemDrive").unwrap().to_uppercase() + "\\";
        let system = volumes.iter().find(|volume| volume.letters.iter().any(|name| name.to_uppercase() == letter)).unwrap();
        assert!(system.size > system.free && system.free > 0 && !system.file_system.is_empty());
        assert!(system.disks.iter().all(|number| disks.iter().any(|disk| disk.number == *number && disk.size > 0)), "{disks:?} {system:?}");
    }

    #[test]
    fn texts_of_a_device_have_no_spaces_around_them() {
        let bytes = b"\0\0 WDC. \0rest";
        assert_eq!((text_at(bytes, 2).as_str(), text_at(bytes, 0).as_str(), text_at(bytes, 99).as_str()), ("WDC", "", ""));
        assert_eq!((number_at(&[1, 0, 0, 0, 2, 1, 0, 0], 4), number_at(&[1], 0)), (258, 0));
    }
}
