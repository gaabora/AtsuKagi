//! The raw mode of a Huion Keydial K20 and the way back to its normal keys. It follows `includes/WindowsK20ModeBackend.ahk`.
//! The request changes the device until its USB cable is out and its power is off, so what to restore is saved before the request, in the same file as the AutoHotkey version uses.
//! Only `K20Mode::request` asks the device for the mode, and only a button of the user calls it. Start, the device list and the start of the program never do.

use crate::config::{decode, Ini};
use crate::device_bindings::write_with_pending;
use crate::device_input::{path_key, Device, DeviceBackend, Input, InputEvent, Inventory, Route};
use std::path::PathBuf;

const SECTION: &str = "K20";
const USB_START: &str = r"USB\VID_256C&PID_0069\";

/// What the device itself tells after all checks.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct K20Facts {
    pub usb_id: String,
    pub firmware: String,
}

/// The calls to the operating system for the K20.
pub trait K20Port {
    /// The identity of the real USB device behind this input.
    fn usb_id(&self, path: &str) -> Result<String, String>;
    /// Opens the input without read access and checks vendor, product name and format, and reads the firmware name. It changes nothing.
    fn check(&self, path: &str) -> Result<K20Facts, String>;
    /// Asks the device for its raw mode. Also after an error the mode can be changed.
    fn request_raw(&self, path: &str) -> Result<(), String>;
}

/// `HUION_T21h_` and a date of six digits.
pub fn is_known_firmware(firmware: &str) -> bool {
    firmware.strip_prefix("HUION_T21h_").is_some_and(|date| date.len() == 6 && date.bytes().all(|digit| digit.is_ascii_digit()))
}

pub fn is_k20_usb(usb_id: &str) -> bool {
    usb_id.get(..USB_START.len()).is_some_and(|start| start.eq_ignore_ascii_case(USB_START))
}

pub struct K20Mode {
    record: PathBuf,
    port: Box<dyn K20Port>,
    pub target: String,
    pub facts: K20Facts,
    /// The device got a request and its normal keys are not confirmed yet.
    pub is_pending: bool,
    pub was_disconnected: bool,
    pub is_connected: bool,
    /// False: the saved record is damaged, so no request is allowed.
    pub is_readable: bool,
    pub status: String,
}

impl K20Mode {
    pub fn new(record: PathBuf, port: Box<dyn K20Port>) -> K20Mode {
        let mut mode = K20Mode { record, port, target: String::new(), facts: K20Facts::default(), is_pending: false, was_disconnected: false, is_connected: false, is_readable: true, status: "No raw mode request is pending. The current mode of the device is not known.".to_string() };
        if let Err(problem) = mode.read_record() {
            mode.is_readable = false;
            mode.status = format!("Cannot read the recovery record. Raw mode requests are off. {problem}");
        }
        mode
    }

    fn read_record(&mut self) -> Result<(), String> {
        let bytes = match std::fs::read(&self.record) {
            Ok(bytes) => bytes,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            Err(error) => return Err(error.to_string()),
        };
        let ini = Ini::parse(&decode(&bytes));
        let value = |name: &str| ini.get(SECTION, name).unwrap_or_default().trim().to_string();
        self.is_pending = match value("RestoreRequired").as_str() {
            "" | "0" => return Ok(()),
            "1" => true,
            _ => return Err("Invalid RestoreRequired value".to_string()),
        };
        self.target = value("InterfacePath");
        self.facts = K20Facts { usb_id: value("UsbInstanceId"), firmware: value("Firmware") };
        self.was_disconnected = value("SeenDisconnect") == "1";
        if self.target.is_empty() || !is_k20_usb(&self.facts.usb_id) || !is_known_firmware(&self.facts.firmware) {
            return Err("Incomplete K20 recovery target".to_string());
        }
        self.status = "The K20 was used by Haribol. Click Start to go on, or restore its normal keys.".to_string();
        Ok(())
    }

    fn save_record(&self, is_pending: bool) -> Result<(), String> {
        let bit = |is_on: bool| u8::from(is_on);
        write_with_pending(&self.record, &format!("[{SECTION}]\r\nInterfacePath={}\r\nUsbInstanceId={}\r\nFirmware={}\r\nSeenDisconnect={}\r\nRestoreRequired={}\r\n", self.target, self.facts.usb_id, self.facts.firmware, bit(self.was_disconnected), bit(is_pending)))
    }

    fn checked(&self, device: &Device) -> Result<K20Facts, String> {
        if !device.is_k20() {
            return Err("This is not the button input of a K20.".to_string());
        }
        let facts = self.port.check(&device.path)?;
        if !is_k20_usb(&facts.usb_id) {
            return Err(format!("The USB device does not match the K20: {}", facts.usb_id));
        }
        if !is_known_firmware(&facts.firmware) {
            return Err(format!("Unsupported firmware: {}. Expected HUION_T21h_ and a date of six digits.", facts.firmware));
        }
        Ok(facts)
    }

    /// Changes the mode of the device. Only a button of the user may call this.
    pub fn request(&mut self, device: &Device, backend: &dyn DeviceBackend) -> Result<(), String> {
        if !self.is_readable || self.is_pending {
            return Err("Restore the K20 keys before another raw mode request.".to_string());
        }
        let not_sent = |problem: String| format!("{problem} No raw mode request was sent.");
        let facts = self.checked(device).map_err(not_sent)?;
        backend.start_reading(&device.path).map_err(not_sent)?;
        (self.target, self.facts, self.was_disconnected, self.is_connected) = (device.path.clone(), facts, false, true);
        // The way back is saved first: Haribol can end at any moment after the request.
        if let Err(problem) = self.save_record(true) {
            backend.stop_reading(&device.path);
            return Err(not_sent(problem));
        }
        self.is_pending = true;
        match self.port.request_raw(&device.path) {
            Ok(()) => {
                self.status = "The K20 accepted the raw mode request. Press one of its buttons to check it.".to_string();
                Ok(())
            }
            Err(problem) => {
                self.status = format!("The raw mode request failed: {problem} The mode of the device is not known. Restore the K20 keys.");
                Err(self.status.clone())
            }
        }
    }

    /// Reads a K20 that is in raw mode since an earlier request. It sends no request.
    pub fn resume(&mut self, device: &Device, backend: &dyn DeviceBackend) -> Result<K20Facts, String> {
        if !self.is_pending {
            return Err("Switch the K20 to its raw mode first.".to_string());
        }
        if !self.is_readable || self.was_disconnected || device.key() != path_key(&self.target) {
            return Err("Restore the K20 keys first: finish the USB steps.".to_string());
        }
        if self.checked(device)? != self.facts {
            return Err("The K20 is not the same device. Finish the USB steps first.".to_string());
        }
        backend.start_reading(&device.path)?;
        self.status = "Reading the K20. No mode request was sent.".to_string();
        Ok(self.facts.clone())
    }

    pub fn observe_devices(&mut self, inventory: &Inventory) {
        if !self.is_pending {
            return;
        }
        let is_connected = inventory.devices.contains_key(&path_key(&self.target));
        if !is_connected && !self.was_disconnected {
            self.was_disconnected = true;
            self.status = "The K20 is disconnected. Turn it off and connect it to the same USB port.".to_string();
            if let Err(problem) = self.save_record(true) {
                crate::log::warning("DeviceInput", &problem);
            }
        } else if is_connected && !self.is_connected && self.was_disconnected {
            self.status = "The K20 is connected again. Check its normal keys, then click Keys work now.".to_string();
        }
        self.is_connected = is_connected;
    }

    pub fn observe_input(&mut self, event: &InputEvent) {
        if let (true, Route::Direct, Input::Report { data, length: 12 }) = (self.is_pending, event.route, &event.input) {
            if data[0] == 8 && path_key(&event.path) == path_key(&self.target) {
                self.status = "The K20 sends its raw reports.".to_string();
            }
        }
    }

    pub fn can_confirm(&self) -> bool {
        self.is_pending && self.was_disconnected && self.is_connected
    }

    /// The user saw that the normal keys work again.
    pub fn confirm(&mut self) -> Result<(), String> {
        if !self.can_confirm() {
            return Err("First unplug the K20, turn it off and connect it to the same USB port. Then check its normal keys.".to_string());
        }
        if !self.port.usb_id(&self.target)?.eq_ignore_ascii_case(&self.facts.usb_id) {
            return Err("Another USB device is at the place of the saved K20.".to_string());
        }
        self.save_record(false)?;
        self.is_pending = false;
        self.status = "The normal keys work. No raw mode request is pending.".to_string();
        Ok(())
    }

    /// Lines for the report of the diagnostics.
    pub fn report(&self) -> String {
        format!("K20 MODE\n{}\nFirmware={}; restore required={}; disconnect seen={}\nTarget={}\nUSB instance={}\nRecovery record={}\n", self.status, self.facts.firmware, self.is_pending, self.was_disconnected, self.target, self.facts.usb_id, self.record.display())
    }
}

/// Shared by the tests of the device modules. No test reaches a real device.
#[cfg(test)]
pub mod testing {
    use super::*;
    use crate::device_input::testing::device;
    use crate::device_input::DeviceKind;
    use std::cell::RefCell;
    use std::rc::Rc;

    /// Notes the calls and answers as a K20.
    #[derive(Clone)]
    pub struct FakeK20 {
        pub facts: Rc<RefCell<K20Facts>>,
        pub calls: Rc<RefCell<Vec<&'static str>>>,
    }

    impl Default for FakeK20 {
        fn default() -> FakeK20 {
            FakeK20 { facts: Rc::new(RefCell::new(K20Facts { usb_id: format!("{USB_START}1"), firmware: "HUION_T21h_230511".to_string() })), calls: Rc::default() }
        }
    }

    impl K20Port for FakeK20 {
        fn usb_id(&self, _path: &str) -> Result<String, String> {
            Ok(self.facts.borrow().usb_id.clone())
        }

        fn check(&self, _path: &str) -> Result<K20Facts, String> {
            self.calls.borrow_mut().push("check");
            Ok(self.facts.borrow().clone())
        }

        fn request_raw(&self, _path: &str) -> Result<(), String> {
            self.calls.borrow_mut().push("request");
            Ok(())
        }
    }

    pub fn k20() -> Device {
        Device { ids: "256C:0069".to_string(), usage_page: 0xFF00, usage: 1, report_bytes: 12, is_observed: false, ..device("K20-PATH", "k20-group", DeviceKind::Hid) }
    }

    /// An own folder in the temporary folder. It goes away with the value.
    pub struct Folder(pub PathBuf);

    impl Folder {
        pub fn new(name: &str) -> Folder {
            let folder = std::env::temp_dir().join(format!("haribol-{name}-{}", std::process::id()));
            std::fs::create_dir_all(&folder).unwrap();
            Folder(folder)
        }
    }

    impl Drop for Folder {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::testing::*;
    use super::*;
    use crate::device_sessions::testing::FakeBackend;

    fn inventory(is_there: bool) -> Inventory {
        Inventory { devices: is_there.then(|| (k20().key(), k20())).into_iter().collect(), ..Inventory::default() }
    }

    #[test]
    fn the_way_back_is_saved_before_the_request_and_survives_a_restart() {
        let (folder, port, backend) = (Folder::new("k20-request"), FakeK20::default(), FakeBackend::default());
        let record = folder.0.join("recovery.ini");
        let mut mode = K20Mode::new(record.clone(), Box::new(port.clone()));
        mode.request(&k20(), &backend).unwrap();
        assert_eq!(*port.calls.borrow(), ["check", "request"]);
        assert!(mode.request(&k20(), &backend).is_err(), "one request at a time");
        let mut again = K20Mode::new(record, Box::new(port.clone()));
        assert!(again.is_pending && again.is_readable && again.facts == mode.facts);
        again.resume(&k20(), &backend).unwrap();
        assert_eq!(*port.calls.borrow(), ["check", "request", "check"], "a resume sends no request");
    }

    #[test]
    fn a_wrong_device_or_a_record_that_cannot_be_saved_gets_no_request() {
        let (folder, port, backend) = (Folder::new("k20-wrong"), FakeK20::default(), FakeBackend::default());
        let mut mode = K20Mode::new(folder.0.join("missing").join("recovery.ini"), Box::new(port.clone()));
        assert!(mode.request(&k20(), &backend).unwrap_err().contains("No raw mode request was sent"));
        assert!(!mode.is_pending && !backend.is_reading("K20-PATH"));
        let mut mode = K20Mode::new(folder.0.join("recovery.ini"), Box::new(port.clone()));
        assert!(mode.request(&Device { report_bytes: 11, ..k20() }, &backend).is_err());
        port.facts.borrow_mut().firmware = "HUION_T21h_2305".to_string();
        assert!(mode.request(&k20(), &backend).unwrap_err().contains("Unsupported firmware"));
        port.facts.borrow_mut().usb_id = r"USB\VID_1234&PID_0069\1".to_string();
        assert!(mode.request(&k20(), &backend).is_err());
        assert!(!port.calls.borrow().contains(&"request"));
    }

    #[test]
    fn normal_keys_need_the_cable_out_and_in_and_the_same_device() {
        let (folder, port, backend) = (Folder::new("k20-back"), FakeK20::default(), FakeBackend::default());
        let record = folder.0.join("recovery.ini");
        let mut mode = K20Mode::new(record.clone(), Box::new(port.clone()));
        mode.request(&k20(), &backend).unwrap();
        mode.observe_devices(&inventory(true));
        assert!(mode.confirm().is_err());
        mode.observe_devices(&inventory(false));
        assert!(mode.resume(&k20(), &backend).is_err(), "after a disconnect only the way back is left");
        assert!(K20Mode::new(record.clone(), Box::new(port.clone())).was_disconnected);
        assert!(mode.confirm().is_err());
        mode.observe_devices(&inventory(true));
        let own = std::mem::take(&mut port.facts.borrow_mut().usb_id);
        assert!(mode.confirm().is_err());
        port.facts.borrow_mut().usb_id = own;
        mode.confirm().unwrap();
        assert!(!mode.is_pending && !K20Mode::new(record, Box::new(port)).is_pending);
    }

    #[test]
    fn a_damaged_record_blocks_every_request() {
        let (folder, port, backend) = (Folder::new("k20-damaged"), FakeK20::default(), FakeBackend::default());
        for text in ["[K20]\r\nRestoreRequired=maybe\r\n", "[K20]\r\nRestoreRequired=1\r\nInterfacePath=x\r\n"] {
            let record = folder.0.join("recovery.ini");
            std::fs::write(&record, text).unwrap();
            let mut mode = K20Mode::new(record, Box::new(port.clone()));
            assert!(!mode.is_readable && mode.request(&k20(), &backend).is_err());
        }
        assert!(port.calls.borrow().is_empty());
    }
}
