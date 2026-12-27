//! The HID devices of Windows: their list, names, identity and the format of their reports. It follows `includes/WindowsHidReportParser.ahk` and the reading parts of `WindowsHidInputBackend.ahk` and `WindowsRawInputBackend.ahk`.
//! Everything here only reads. A device is opened without read or write access, so this never touches its input. The functions are written by hand, so the build downloads nothing.

use haribol_core::device_input::{path_key, Identity, Parsed, ParsedValue, ReportFormat, REPORT_LIMIT};
use haribol_core::device_k20::{is_k20_usb, is_known_firmware, K20Facts};
use std::collections::{BTreeSet, HashMap};
use std::ffi::c_void;
use std::fmt::Write;

const HIDP_SUCCESS: u32 = 0x0011_0000;
/// The size of HIDP_BUTTON_CAPS and of HIDP_VALUE_CAPS.
const CAPS_BYTES: usize = 72;
const INPUT_REPORT: i32 = 0;
/// A device has at most this many parents that are still the same device.
const MOST_PARENTS: usize = 8;

/// HIDD_ATTRIBUTES
#[repr(C)]
#[derive(Default)]
struct Attributes {
    size: u32,
    vendor: u16,
    product: u16,
    version: u16,
}

/// GUID
#[repr(C)]
#[derive(Clone, Copy, Default, PartialEq, Eq)]
struct Guid(u32, u16, u16, [u8; 8]);

/// DEVPROPKEY
#[repr(C)]
struct PropertyKey(Guid, u32);

const FRIENDLY_NAME: PropertyKey = PropertyKey(Guid(0xA45C_254E, 0xDF1C, 0x4EFD, [0x80, 0x20, 0x67, 0xD1, 0x46, 0xA8, 0x50, 0xE0]), 14);
const DESCRIPTION: PropertyKey = PropertyKey(FRIENDLY_NAME.0, 2);
const BUS_NAME: PropertyKey = PropertyKey(Guid(0x540B_947E, 0x8B40, 0x45BC, [0xA8, 0xA2, 0x6A, 0x0B, 0x89, 0x4C, 0xBD, 0xA2]), 4);
const INSTANCE_ID: PropertyKey = PropertyKey(Guid(0x78C3_4FC8, 0x104A, 0x4ACA, [0x9E, 0xA4, 0x52, 0x4D, 0x52, 0x99, 0x6E, 0x57]), 256);
const CONTAINER: PropertyKey = PropertyKey(Guid(0x8C7E_D206, 0x3F8A, 0x4827, [0xB3, 0xAB, 0xAE, 0x9E, 0x1F, 0xAE, 0xFC, 0x6C]), 2);
const TYPE_TEXT: u32 = 18;
const TYPE_GUID: u32 = 13;

#[link(name = "hid")]
extern "system" {
    fn HidD_GetHidGuid(guid: *mut Guid);
    fn HidD_GetAttributes(device: isize, attributes: *mut Attributes) -> u8;
    fn HidD_GetProductString(device: isize, buffer: *mut c_void, bytes: u32) -> u8;
    fn HidD_GetIndexedString(device: isize, index: u32, buffer: *mut c_void, bytes: u32) -> u8;
    fn HidD_GetPreparsedData(device: isize, data: *mut isize) -> u8;
    fn HidD_FreePreparsedData(data: isize) -> u8;
    fn HidP_GetCaps(data: isize, caps: *mut [u16; 32]) -> u32;
    fn HidP_GetButtonCaps(kind: i32, caps: *mut u8, count: *mut u16, data: isize) -> u32;
    fn HidP_GetValueCaps(kind: i32, caps: *mut u8, count: *mut u16, data: isize) -> u32;
    fn HidP_MaxDataListLength(kind: i32, data: isize) -> u32;
    fn HidP_GetData(kind: i32, list: *mut [u32; 2], length: *mut u32, data: isize, report: *const u8, report_length: u32) -> u32;
}

#[link(name = "cfgmgr32")]
extern "system" {
    fn CM_Get_Device_Interface_List_SizeW(length: *mut u32, class: *const Guid, device: *const u16, flags: u32) -> u32;
    fn CM_Get_Device_Interface_ListW(class: *const Guid, device: *const u16, buffer: *mut u16, length: u32, flags: u32) -> u32;
    fn CM_Get_Device_Interface_PropertyW(path: *const u16, key: *const PropertyKey, kind: *mut u32, buffer: *mut c_void, size: *mut u32, flags: u32) -> u32;
    fn CM_Get_DevNode_PropertyW(node: u32, key: *const PropertyKey, kind: *mut u32, buffer: *mut c_void, size: *mut u32, flags: u32) -> u32;
    fn CM_Locate_DevNodeW(node: *mut u32, id: *const u16, flags: u32) -> u32;
    fn CM_Get_Parent(parent: *mut u32, node: u32, flags: u32) -> u32;
}

#[link(name = "kernel32")]
extern "system" {
    fn CreateFileW(path: *const u16, access: u32, share: u32, security: *const c_void, creation: u32, flags: u32, template: isize) -> isize;
    fn CloseHandle(handle: isize) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

/// The text before the first zero.
pub(crate) fn text_of(units: &[u16]) -> String {
    String::from_utf16_lossy(units.split(|unit| *unit == 0).next().unwrap_or_default())
}

pub(crate) fn windows_error(what: &str) -> String {
    format!("{what}: {}", std::io::Error::last_os_error())
}

/// An open device. Dropping it closes it.
pub(crate) struct HidFile(pub isize);

impl HidFile {
    /// `access` 0 is enough for the names and the format, also when another program uses the device.
    pub fn open(path: &str, access: u32, flags: u32) -> Result<HidFile, String> {
        let handle = unsafe { CreateFileW(wide(path).as_ptr(), access, 3, std::ptr::null(), 3, flags, 0) };
        if handle == -1 { Err(windows_error("The device cannot be opened")) } else { Ok(HidFile(handle)) }
    }

    fn attributes(&self) -> Option<Attributes> {
        let mut attributes = Attributes { size: 12, ..Attributes::default() };
        (unsafe { HidD_GetAttributes(self.0, &mut attributes) } != 0).then_some(attributes)
    }

    fn product(&self) -> Option<String> {
        let mut units = [0u16; 126];
        (unsafe { HidD_GetProductString(self.0, units.as_mut_ptr().cast(), 252) } != 0).then(|| text_of(&units)).filter(|name| !name.is_empty())
    }

    fn preparsed(&self) -> Result<Preparsed, String> {
        let mut data = 0;
        if unsafe { HidD_GetPreparsedData(self.0, &mut data) } == 0 { Err(windows_error("Windows gives no description of the reports")) } else { Ok(Preparsed(data)) }
    }

    pub fn caps(&self) -> Result<Caps, String> {
        self.preparsed()?.caps()
    }
}

impl Drop for HidFile {
    fn drop(&mut self) {
        unsafe { CloseHandle(self.0) };
    }
}

/// The parts of HIDP_CAPS that are used here.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct Caps {
    pub usage: u16,
    pub page: u16,
    pub report_bytes: usize,
    buttons: u16,
    values: u16,
}

/// The description of the reports that Windows keeps for a device.
struct Preparsed(isize);

impl Drop for Preparsed {
    fn drop(&mut self) {
        unsafe { HidD_FreePreparsedData(self.0) };
    }
}

impl Preparsed {
    fn caps(&self) -> Result<Caps, String> {
        let mut units = [0u16; 32];
        check(unsafe { HidP_GetCaps(self.0, &mut units) }, "HidP_GetCaps")?;
        Ok(Caps { usage: units[0], page: units[1], report_bytes: units[2].into(), buttons: units[23], values: units[24] })
    }
}

fn check(status: u32, what: &str) -> Result<(), String> {
    if status == HIDP_SUCCESS { Ok(()) } else { Err(format!("{what} failed: 0x{status:08X}")) }
}

/// What Windows tells about one HID input.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct HidFacts {
    pub path: String,
    pub name: String,
    pub ids: String,
    pub usage_page: u16,
    pub usage: u16,
    pub report_bytes: usize,
}

/// `VID_256C&PID_0069` in a path as `256C:0069`.
pub(crate) fn ids_of_path(path: &str) -> String {
    let path = path_key(path);
    let after = |mark: &str, text: &str| text.find(mark).and_then(|place| text.get(place + 4..place + 8)).filter(|digits| digits.bytes().all(|digit| digit.is_ascii_hexdigit())).map(str::to_string);
    after("VID_", &path).zip(after("PID_", &path)).map_or_else(|| "unknown".to_string(), |(vendor, product)| format!("{vendor}:{product}"))
}

/// The paths of all HID inputs that are connected now.
pub(crate) fn hid_paths() -> Result<Vec<String>, String> {
    let mut class = Guid::default();
    unsafe { HidD_GetHidGuid(&mut class) };
    // The list can grow between the two calls.
    for _ in 0..3 {
        let mut length = 0;
        let result = unsafe { CM_Get_Device_Interface_List_SizeW(&mut length, &class, std::ptr::null(), 0) };
        if result != 0 {
            return Err(format!("The list of HID devices failed: error {result} of the configuration manager"));
        }
        let mut units = vec![0u16; length as usize + 1];
        if unsafe { CM_Get_Device_Interface_ListW(&class, std::ptr::null(), units.as_mut_ptr(), length, 0) } == 0 {
            return Ok(units.split(|unit| *unit == 0).filter(|path| !path.is_empty()).map(String::from_utf16_lossy).collect());
        }
    }
    Err("The list of HID devices changes too fast".to_string())
}

/// Reads one input. A device that cannot be opened still has its name and its numbers from the path.
pub(crate) fn read_hid(path: &str) -> (HidFacts, Option<String>) {
    let mut facts = HidFacts { path: path.to_string(), name: device_name(path).unwrap_or_else(|| "HID device".to_string()), ids: ids_of_path(path), usage_page: 0, usage: 0, report_bytes: 0 };
    let problem = HidFile::open(path, 0, 0).and_then(|file| {
        if let Some(attributes) = file.attributes() {
            facts.ids = format!("{:04X}:{:04X}", attributes.vendor, attributes.product);
        }
        if let Some(name) = file.product() {
            facts.name = name;
        }
        let caps = file.caps()?;
        (facts.usage_page, facts.usage, facts.report_bytes) = (caps.page, caps.usage, caps.report_bytes);
        Ok(())
    }).err();
    (facts, problem)
}

type Property<'a> = &'a dyn Fn(*mut u32, *mut c_void, *mut u32) -> u32;

fn property_text(read: Property) -> Option<String> {
    let (mut kind, mut size) = (0, 0);
    read(&mut kind, std::ptr::null_mut(), &mut size);
    let mut units = vec![0u16; size as usize / 2 + 1];
    (size >= 2 && read(&mut kind, units.as_mut_ptr().cast(), &mut size) == 0 && kind == TYPE_TEXT).then(|| text_of(&units)).filter(|text| !text.is_empty())
}

fn node_text(node: u32, key: &PropertyKey) -> Option<String> {
    property_text(&|kind, buffer, size| unsafe { CM_Get_DevNode_PropertyW(node, key, kind, buffer, size, 0) })
}

/// The device of an interface path: its number for the next calls and its instance id.
fn node_of(path: &str) -> Result<(u32, String), String> {
    let units = wide(path);
    let id = property_text(&|kind, buffer, size| unsafe { CM_Get_Device_Interface_PropertyW(units.as_ptr(), &INSTANCE_ID, kind, buffer, size, 0) }).ok_or("The device is not connected any more")?;
    let mut node = 0;
    match unsafe { CM_Locate_DevNodeW(&mut node, wide(&id).as_ptr(), 0) } {
        0 => Ok((node, id)),
        result => Err(format!("The device {id} cannot be found: error {result} of the configuration manager")),
    }
}

/// The device and its parents, each with its instance id, up to the first that is no HID or USB part.
fn parents(path: &str) -> Result<Vec<(u32, String)>, String> {
    let mut chain = vec![node_of(path)?];
    while chain.len() < MOST_PARENTS && starts_with_any(&chain[chain.len() - 1].1, &[r"HID\", r"USB\VID_", r"BTHENUM\", r"BTHLEDEVICE\", r"BTHLE\"]) {
        let mut parent = 0;
        if unsafe { CM_Get_Parent(&mut parent, chain[chain.len() - 1].0, 0) } != 0 {
            break;
        }
        let Some(id) = node_text(parent, &INSTANCE_ID) else { break };
        chain.push((parent, id));
    }
    Ok(chain)
}

fn starts_with_any(id: &str, starts: &[&str]) -> bool {
    starts.iter().any(|start| id.get(..start.len()).is_some_and(|own| own.eq_ignore_ascii_case(start)))
}

/// A USB device itself, not one of its functions (`...&MI_00\`).
fn is_usb_device(id: &str) -> bool {
    starts_with_any(id, &[r"USB\VID_"]) && id.get(12..17).is_some_and(|text| text.eq_ignore_ascii_case("&PID_")) && id.get(21..22) == Some(r"\")
}

pub(crate) fn usb_device_id(path: &str) -> Result<String, String> {
    let chain = parents(path)?;
    // A Bluetooth part in the way means that this is no USB device.
    let is_usb_way = |id: &str| starts_with_any(id, &[r"HID\", r"USB\VID_"]);
    chain.iter().take_while(|(_, id)| is_usb_way(id)).map(|(_, id)| id).find(|id| is_usb_device(id)).cloned().ok_or_else(|| format!("No USB device behind this input: {}", chain.iter().map(|(_, id)| id.as_str()).collect::<Vec<_>>().join(" -> ")))
}

fn group_text(id: Guid) -> String {
    let last: String = id.3.iter().enumerate().map(|(place, byte)| format!("{}{byte:02X}", if place == 2 { "-" } else { "" })).collect();
    format!("container:{{{:08X}-{:04X}-{:04X}-{last}}}", id.0, id.1, id.2)
}

pub(crate) fn read_identity(path: &str) -> Result<Identity, String> {
    let chain = parents(path)?;
    let (node, id) = &chain[0];
    let (mut kind, mut container, mut size) = (0, Guid::default(), 16);
    let result = unsafe { CM_Get_DevNode_PropertyW(*node, &CONTAINER, &mut kind, (&mut container as *mut Guid).cast(), &mut size, 0) };
    let is_known = result == 0 && kind == TYPE_GUID && size == 16 && container != Guid::default();
    let is_physical = chain.iter().map(|(_, id)| id).take_while(|id| starts_with_any(id, &[r"HID\", r"USB\VID_", r"ACPI\"])).any(|id| starts_with_any(id, &[r"ACPI\"]) || is_usb_device(id));
    Ok(Identity { id: id.clone(), group: if is_known { group_text(container) } else { format!("path:{}", path_key(path)) }, is_known, is_physical })
}

/// The name that the device gives itself, or the one of its driver. A hub or a Bluetooth radio gives no name to a device.
pub(crate) fn device_name(path: &str) -> Option<String> {
    let chain = parents(path).ok()?;
    let mut name = node_text(chain[0].0, &FRIENDLY_NAME).or_else(|| node_text(chain[0].0, &DESCRIPTION));
    for (node, id) in &chain {
        if !starts_with_any(id, &[r"HID\", r"USB\VID_", r"BTHENUM\", r"BTHLEDEVICE\", r"BTHLE\"]) && *node != chain[0].0 {
            break;
        }
        if let Some(own) = node_text(*node, &BUS_NAME) {
            return Some(own);
        }
        name = node_text(*node, &FRIENDLY_NAME).or(name);
        if !starts_with_any(id, &[r"HID\"]) {
            break;
        }
    }
    name
}

/// Opens a K20 and checks that it is one, before its raw mode is used. It reads the names of the device and changes nothing.
fn open_k20(path: &str) -> Result<(HidFile, K20Facts), String> {
    const FIRMWARE_NAME: u32 = 201;
    let usb_id = usb_device_id(path)?;
    if !is_k20_usb(&usb_id) {
        return Err(format!("The USB device does not match the K20: {usb_id}"));
    }
    let file = HidFile::open(path, 0, 0)?;
    let caps = file.caps()?;
    if file.attributes().is_none_or(|attributes| (attributes.vendor, attributes.product) != (0x256C, 0x0069)) || file.product().as_deref() != Some("Huion Keydial_K20") || (caps.page, caps.usage, caps.report_bytes) != (0xFF00, 1, 12) {
        return Err("This device is not a Huion Keydial K20.".to_string());
    }
    let mut units = [0u16; 126];
    if unsafe { HidD_GetIndexedString(file.0, FIRMWARE_NAME, units.as_mut_ptr().cast(), 252) } == 0 {
        return Err(windows_error("The K20 does not tell its firmware"));
    }
    let firmware = text_of(&units).trim().to_string();
    Ok((file, K20Facts { usb_id, firmware }))
}

pub(crate) fn check_k20(path: &str) -> Result<K20Facts, String> {
    open_k20(path).map(|(_, facts)| facts)
}

/// Changes the mode of a real device. Windows calls this a read, but the K20 goes to its raw mode when it is asked for this text. Only `K20Mode::request` may call it; no test does.
pub(crate) fn request_k20_raw(path: &str) -> Result<(), String> {
    const RAW_MODE: u32 = 200;
    let (file, facts) = open_k20(path)?;
    if !is_known_firmware(&facts.firmware) {
        return Err(format!("Unsupported firmware: {}", facts.firmware));
    }
    let mut units = [0u16; 126];
    if unsafe { HidD_GetIndexedString(file.0, RAW_MODE, units.as_mut_ptr().cast(), 252) } == 0 {
        return Err(windows_error("Windows reports a failure"));
    }
    Ok(())
}

struct ValueField {
    id: String,
    bits: u16,
    is_absolute: bool,
    minimum: i64,
    maximum: i64,
}

/// The buttons and values that a device describes itself, and the reader of its reports.
pub(crate) struct HidFormat {
    data: Preparsed,
    report_bytes: usize,
    data_capacity: u32,
    signature: String,
    description: String,
    is_bindable: bool,
    /// The report numbers that have buttons.
    button_reports: BTreeSet<u8>,
    /// By the number of the report and the number of the data in it.
    buttons: HashMap<(u8, u16), String>,
    values: HashMap<(u8, u16), ValueField>,
}

fn control_id(report: u8, page: u16, link: u16, usage: u16) -> String {
    format!("HID.R{report:02X}.P{page:04X}.L{link:04X}.U{usage:04X}")
}

fn unit(caps: &[u8], place: usize) -> u16 {
    u16::from_le_bytes([caps[place], caps[place + 1]])
}

fn number(caps: &[u8], place: usize) -> i64 {
    i32::from_le_bytes([caps[place], caps[place + 1], caps[place + 2], caps[place + 3]]).into()
}

fn describe(description: &mut String, mark: &str, caps: &[u8], parts: &[std::ops::Range<usize>]) {
    description.push_str(mark);
    for byte in parts.iter().cloned().flatten() {
        let _ = write!(description, "{:02X}", caps[byte]);
    }
}

impl HidFormat {
    pub fn read(path: &str) -> Result<HidFormat, String> {
        let file = HidFile::open(path, 0, 0)?;
        let data = file.preparsed()?;
        let caps = data.caps()?;
        if caps.report_bytes == 0 || caps.report_bytes > REPORT_LIMIT {
            return Err("Haribol cannot read reports of this size. Open Diagnostics to see them.".to_string());
        }
        let data_capacity = unsafe { HidP_MaxDataListLength(INPUT_REPORT, data.0) };
        if data_capacity > 4096 {
            return Err("This input has too many controls for Haribol.".to_string());
        }
        let mut format = HidFormat { data, report_bytes: caps.report_bytes, data_capacity, signature: format!("hid-v1:{}", caps.report_bytes), description: format!("hid-fields-v1:{}", caps.report_bytes), is_bindable: false, button_reports: BTreeSet::new(), buttons: HashMap::new(), values: HashMap::new() };
        if let Some(attributes) = file.attributes() {
            let _ = write!(format.description, "|Device:{:04X}:{:04X}:{:04X}", attributes.vendor, attributes.product, attributes.version);
        }
        let (buttons, values) = (format.caps_of(caps.buttons, "HidP_GetButtonCaps", HidP_GetButtonCaps)?, format.caps_of(caps.values, "HidP_GetValueCaps", HidP_GetValueCaps)?);
        buttons.as_chunks::<CAPS_BYTES>().0.iter().try_for_each(|caps| format.add_buttons(caps))?;
        // The place of the pointer is no control.
        let is_pointer = caps.page == 1 && matches!(caps.usage, 1 | 2);
        values.as_chunks::<CAPS_BYTES>().0.iter().try_for_each(|caps| format.add_values(caps, is_pointer))?;
        Ok(format)
    }

    fn caps_of(&self, mut count: u16, what: &str, read: unsafe extern "system" fn(i32, *mut u8, *mut u16, isize) -> u32) -> Result<Vec<u8>, String> {
        if count == 0 {
            return Ok(Vec::new());
        }
        // Numbers of 32 bits, so the parts of the structure have the places that Windows expects.
        let mut words = vec![0u32; usize::from(count) * CAPS_BYTES / 4];
        check(unsafe { read(INPUT_REPORT, words.as_mut_ptr().cast(), &mut count, self.data.0) }, what)?;
        let mut bytes: Vec<u8> = words.iter().flat_map(|word| word.to_le_bytes()).collect();
        bytes.truncate(usize::from(count) * CAPS_BYTES);
        Ok(bytes)
    }

    fn add_buttons(&mut self, caps: &[u8]) -> Result<(), String> {
        describe(&mut self.description, "|BC:", caps, &[0..3, 4..8, 12..13, 56..60, 68..72]);
        let (page, report, link, is_alias) = (unit(caps, 0), caps[2], unit(caps, 6), caps[3] != 0);
        if page >= 0xFF00 || is_alias {
            return Ok(());
        }
        let least = unit(caps, 56);
        let most = if caps[12] != 0 { unit(caps, 58) } else { least };
        if most < least || most - least > 4096 {
            return Err("The device describes its buttons in a wrong way.".to_string());
        }
        let first = unit(caps, 68);
        self.button_reports.insert(report);
        for place in 0..=most - least {
            self.buttons.insert((report, first.wrapping_add(place)), control_id(report, page, link, least + place));
        }
        let _ = write!(self.signature, "|B:{report}:{page}:{link}:{least}:{most}:{first}");
        self.is_bindable = true;
        Ok(())
    }

    fn add_values(&mut self, caps: &[u8], is_pointer: bool) -> Result<(), String> {
        describe(&mut self.description, "|VC:", caps, &[0..3, 4..8, 12..13, 15..17, 18..22, 40..48, 56..60, 68..72]);
        let (page, report, link, bits, is_range) = (unit(caps, 0), caps[2], unit(caps, 6), unit(caps, 18), caps[12] != 0);
        if page >= 0xFF00 || caps[3] != 0 || !(1..=32).contains(&bits) || !is_range && unit(caps, 20) != 1 {
            return Ok(());
        }
        let least = unit(caps, 56);
        let most = if is_range { unit(caps, 58) } else { least };
        if most < least || most - least > 1024 {
            return Err("The device describes its values in a wrong way.".to_string());
        }
        let (is_absolute, minimum, mut maximum) = (caps[15] != 0, number(caps, 40), number(caps, 44));
        if minimum >= 0 && maximum < 0 {
            maximum += 1 << 32;
        }
        for place in 0..=most - least {
            let usage = least + place;
            if is_pointer && page == 1 && matches!(usage, 0x30 | 0x31) {
                continue;
            }
            let id = control_id(report, page, link, usage);
            let _ = write!(self.signature, "|V:{id}:{bits}:{}:{minimum}:{maximum}", u8::from(is_absolute));
            self.is_bindable |= !is_absolute;
            self.values.insert((report, unit(caps, 68).wrapping_add(place)), ValueField { id, bits, is_absolute, minimum, maximum });
        }
        Ok(())
    }
}

impl ValueField {
    /// The number with its sign. None: outside of the limits, so the device says "no value".
    fn value(&self, raw: u32) -> Option<i64> {
        let value = i64::from(raw) & ((1 << self.bits) - 1);
        let value = if self.minimum < 0 && value & (1 << (self.bits - 1)) != 0 { value - (1 << self.bits) } else { value };
        (self.minimum..=self.maximum).contains(&value).then_some(value)
    }
}

impl ReportFormat for HidFormat {
    fn signature(&self) -> &str {
        &self.signature
    }

    fn description(&self) -> &str {
        &self.description
    }

    fn report_bytes(&self) -> usize {
        self.report_bytes
    }

    fn is_bindable(&self) -> bool {
        self.is_bindable
    }

    fn has_controls(&self) -> bool {
        !self.buttons.is_empty() || !self.values.is_empty()
    }

    fn decode(&self, report: &[u8], length: usize) -> Result<Parsed, String> {
        if length != self.report_bytes || report.len() != length {
            return Err("The size of the reports changed. Stop the device and start it again.".to_string());
        }
        let mut parsed = Parsed::default();
        if !self.has_controls() {
            return Ok(parsed);
        }
        let (mut count, mut list) = (self.data_capacity, vec![[0u32; 2]; self.data_capacity as usize]);
        check(unsafe { HidP_GetData(INPUT_REPORT, list.as_mut_ptr(), &mut count, self.data.0, report.as_ptr(), length as u32) }, "HidP_GetData")?;
        let mut buttons = BTreeSet::new();
        for [place, value] in list.into_iter().take(count as usize) {
            let key = (report[0], place as u16);
            if let Some(id) = self.buttons.get(&key) {
                if value & 0xFF != 0 {
                    buttons.insert(id.clone());
                }
            } else if let Some((field, value)) = self.values.get(&key).and_then(|field| Some((field, field.value(value)?))) {
                parsed.values.push(ParsedValue { id: field.id.clone(), value, is_absolute: field.is_absolute });
            }
        }
        if self.button_reports.contains(&report[0]) {
            parsed.groups.push((report[0].to_string(), buttons));
        }
        Ok(parsed)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_numbers_of_a_device_come_from_its_path() {
        assert_eq!(ids_of_path(r"\\?\hid#vid_256c&pid_0069&mi_00#7&1"), "256C:0069");
        assert_eq!(ids_of_path(r"\\?\ACPI#PNP0303#4&1"), "unknown");
        assert_eq!(ids_of_path(r"\\?\hid#vid_25"), "unknown");
    }

    #[test]
    fn only_the_whole_usb_device_is_the_device() {
        assert!(is_usb_device(r"USB\VID_256C&PID_0069\5&1") && is_usb_device(r"usb\vid_256c&pid_0069\5&1"));
        assert!(!is_usb_device(r"USB\VID_256C&PID_0069&MI_01\6&1") && !is_usb_device(r"USB\ROOT_HUB30\4&1") && !is_usb_device(r"HID\VID_256C&PID_0069\5&1"));
    }

    #[test]
    fn a_group_is_written_as_windows_writes_it() {
        assert_eq!(group_text(CONTAINER.0), "container:{8C7ED206-3F8A-4827-B3AB-AE9E1FAEFC6C}");
    }

    #[test]
    fn values_have_a_sign_and_limits() {
        let field = |bits, minimum, maximum| ValueField { id: String::new(), bits, is_absolute: false, minimum, maximum };
        assert_eq!(field(8, -127, 127).value(0xFF), Some(-1));
        assert_eq!(field(8, -127, 127).value(0x80), None, "-128 is outside");
        assert_eq!(field(8, 0, 255).value(0x1FF), Some(255));
        assert_eq!(field(32, 0, 0xFFFF_FFFF).value(u32::MAX), Some(0xFFFF_FFFF));
        assert_eq!(field(4, 0, 7).value(8), None, "a hat switch in the middle");
    }

    #[test]
    fn the_structures_have_the_sizes_of_windows() {
        assert_eq!((std::mem::size_of::<Attributes>(), std::mem::size_of::<Guid>(), std::mem::size_of::<PropertyKey>()), (12, 16, 20));
    }
}
