//! The proof that the user has a second, real keyboard before the keys of a device could be blocked. It follows `includes/DeviceInputProtection.ahk`.
//! It blocks nothing. The proof is only in memory and lasts 30 seconds.

use crate::device_input::{Device, DeviceKind, Input, InputEvent, Inventory};
use crate::keys::Key;
use std::collections::BTreeMap;

const PROOF_KEYS: [&str; 3] = ["F6", "F7", "F8"];
const PROOF_MS: u64 = 30_000;

#[derive(Debug)]
pub struct Protection {
    /// The paths of the main keyboard and of the device, with their identity.
    primary: BTreeMap<String, String>,
    target: BTreeMap<String, String>,
    primary_group: String,
    target_group: String,
    position: usize,
    pressed: Option<Key>,
    started: Option<u64>,
    confirmed: Option<u64>,
    pub status: String,
}

impl Default for Protection {
    fn default() -> Protection {
        Protection { primary: BTreeMap::new(), target: BTreeMap::new(), primary_group: String::new(), target_group: String::new(), position: 0, pressed: None, started: None, confirmed: None, status: "Choose and check a separate main keyboard.".to_string() }
    }
}

fn is_real(device: &Device, group: &str) -> bool {
    device.identity.group == group && device.identity.is_known && device.identity.is_physical
}

fn is_same(device: Option<&Device>, id: &str, group: &str) -> bool {
    device.is_some_and(|device| is_real(device, group) && device.identity.id == id)
}

impl Protection {
    pub fn is_started(&self) -> bool {
        self.started.is_some()
    }

    pub fn is_confirmed(&self) -> bool {
        self.confirmed.is_some()
    }

    pub fn is_primary(&self, path_key: &str) -> bool {
        self.primary.contains_key(path_key)
    }

    pub fn clear(&mut self, reason: &str) {
        *self = Protection { status: reason.to_string(), ..Protection::default() };
    }

    pub fn begin(&mut self, primary_group: &str, target_group: &str, inventory: &Inventory, tick: u64) -> Result<(), String> {
        self.clear("Main keyboard is not checked.");
        if inventory.is_remote {
            return Err("Check the main keyboard in the local session of this computer.".to_string());
        }
        if primary_group.is_empty() || primary_group == target_group {
            return Err("The main keyboard must be a different physical device.".to_string());
        }
        let paths = |group: &str, is_keyboard: bool| -> BTreeMap<String, String> { inventory.devices.iter().filter(|(_, device)| is_real(device, group) && (!is_keyboard || device.kind == DeviceKind::Keyboard)).map(|(key, device)| (key.clone(), device.identity.id.clone())).collect() };
        let (primary, target) = (paths(primary_group, true), paths(target_group, false));
        if primary.is_empty() || target.is_empty() {
            return Err("A checked local keyboard and a known physical target are required.".to_string());
        }
        *self = Protection { primary, target, primary_group: primary_group.to_string(), target_group: target_group.to_string(), started: Some(tick), status: "On the main keyboard, press and release F6, then F7, then F8.".to_string(), ..Protection::default() };
        Ok(())
    }

    pub fn observe(&mut self, device: &Device, event: &InputEvent) {
        let (Some(started), Some(id)) = (self.started, self.primary.get(&device.key())) else { return };
        if device.kind != DeviceKind::Keyboard || !is_same(Some(device), id, &self.primary_group) {
            self.clear("Main keyboard lost or changed. Check it again.");
            return;
        }
        let Input::Key { is_pressed, key, .. } = event.input else { return };
        if self.is_confirmed() {
            return;
        }
        if event.tick < started || event.tick - started > PROOF_MS {
            self.clear("Main keyboard check expired. Start it again.");
        } else if !is_pressed {
            if self.pressed.is_some() && self.pressed == key {
                self.pressed = None;
                self.position += 1;
                if self.position == PROOF_KEYS.len() {
                    self.confirmed = Some(event.tick);
                    self.status = "Main keyboard checked. Blocking the keys of one device also needs a filter driver, and this version has none.".to_string();
                }
            }
        } else if self.pressed.is_none() {
            if key.is_some() && key == Key::from_name(PROOF_KEYS[self.position]) {
                self.pressed = key;
            } else {
                self.position = 0;
                self.status = "Start again: press and release F6, F7, then F8 on the main keyboard.".to_string();
            }
        }
    }

    /// Ends the proof when a device is not the same any more, or when it is too old.
    pub fn refresh(&mut self, inventory: &Inventory, tick: u64) {
        let Some(since) = self.confirmed.or(self.started) else { return };
        let is_kept = |paths: &BTreeMap<String, String>, group: &str| paths.iter().all(|(key, id)| is_same(inventory.devices.get(key), id, group));
        if inventory.is_remote || !is_kept(&self.primary, &self.primary_group) {
            self.clear("Main keyboard lost or changed. Check it again.");
        } else if !is_kept(&self.target, &self.target_group) {
            self.clear("Target input lost or changed. Check the main keyboard again.");
        } else if tick < since || tick - since > PROOF_MS {
            self.clear("Main keyboard check expired. Check it again.");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device_input::testing::device;
    use crate::device_input::Route;

    fn inventory() -> Inventory {
        let devices = [device("PRIMARY", "primary-group", DeviceKind::Keyboard), device("TARGET", "target-group", DeviceKind::Hid)];
        Inventory { devices: devices.into_iter().map(|device| (device.key(), device)).collect(), ..Inventory::default() }
    }

    fn key(protection: &mut Protection, inventory: &Inventory, name: &str, is_pressed: bool, tick: u64) {
        let event = InputEvent { path: "PRIMARY".to_string(), tick, route: Route::Observed, input: Input::Key { scan: 1, code: 1, side: 0, is_pressed, key: Key::from_name(name) } };
        protection.observe(&inventory.devices["PRIMARY"], &event);
    }

    fn started(inventory: &Inventory) -> Protection {
        let mut protection = Protection::default();
        protection.begin("primary-group", "target-group", inventory, 100).unwrap();
        protection
    }

    fn confirmed(inventory: &Inventory) -> Protection {
        let mut protection = started(inventory);
        for (place, name) in PROOF_KEYS.iter().enumerate() {
            key(&mut protection, inventory, name, true, 110 + place as u64 * 10);
            key(&mut protection, inventory, name, false, 111 + place as u64 * 10);
        }
        assert!(protection.is_confirmed());
        protection
    }

    #[test]
    fn the_proof_needs_each_key_down_and_up_in_order() {
        let inventory = inventory();
        let mut protection = started(&inventory);
        key(&mut protection, &inventory, "F6", true, 110);
        key(&mut protection, &inventory, "F6", true, 111);
        assert_eq!(protection.position, 0, "a held key is not enough");
        key(&mut protection, &inventory, "F6", false, 112);
        key(&mut protection, &inventory, "F8", true, 113);
        assert_eq!(protection.position, 0, "a wrong key starts again");
        confirmed(&inventory);
    }

    #[test]
    fn another_keyboard_at_the_same_path_ends_the_proof() {
        for is_confirmed in [false, true] {
            let mut inventory = inventory();
            let mut protection = if is_confirmed { confirmed(&inventory) } else { started(&inventory) };
            inventory.devices.get_mut("PRIMARY").unwrap().identity.id = "replacement".to_string();
            key(&mut protection, &inventory, "F6", true, 200);
            assert!(!protection.is_started() && !protection.is_confirmed());
        }
    }

    #[test]
    fn a_lost_or_changed_target_ends_the_proof() {
        for change in 0..5 {
            let mut inventory = inventory();
            let mut protection = confirmed(&inventory);
            let identity = &mut inventory.devices.get_mut("TARGET").unwrap().identity;
            match change {
                0 => identity.id = "changed".to_string(),
                1 => identity.group = "changed".to_string(),
                2 => identity.is_known = false,
                3 => identity.is_physical = false,
                _ => drop(inventory.devices.remove("TARGET")),
            }
            protection.refresh(&inventory, 200);
            assert!(!protection.is_started() && !protection.is_confirmed() && protection.target.is_empty());
        }
    }

    #[test]
    fn the_proof_gets_old_and_a_remote_desktop_has_none() {
        let mut inventory = inventory();
        let mut protection = started(&inventory);
        key(&mut protection, &inventory, "F6", true, 30_101);
        assert!(!protection.is_started());
        protection = confirmed(&inventory);
        protection.refresh(&inventory, 131 + PROOF_MS);
        assert!(protection.is_confirmed());
        protection.refresh(&inventory, 132 + PROOF_MS);
        assert!(!protection.is_confirmed());
        protection = confirmed(&inventory);
        inventory.is_remote = true;
        protection.refresh(&inventory, 200);
        assert!(!protection.is_started());
        assert!(protection.begin("primary-group", "target-group", &inventory, 100).is_err());
    }

    #[test]
    fn only_another_real_keyboard_can_be_the_main_one() {
        let mut inventory = inventory();
        let mut protection = Protection::default();
        for group in ["target-group", "unknown-group", ""] {
            assert!(protection.begin(group, "target-group", &inventory, 100).is_err());
        }
        inventory.devices.get_mut("PRIMARY").unwrap().identity.is_physical = false;
        assert!(protection.begin("primary-group", "target-group", &inventory, 100).is_err());
        assert!(!protection.is_started());
    }
}
