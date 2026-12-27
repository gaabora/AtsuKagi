//! The history of the memory, the programs and the drives, one row for each hour, name and metric. It follows `plugins/MetricsLogger.ahk` and writes the same rows.
//! This part turns two readings of the system into rows. The readings and the database are in the backend.

use crate::json::Json;
use std::collections::{BTreeMap, HashMap};

/// Written bytes count only between two readings that are not further apart than this, in milliseconds.
const PROCESS_GAP_MS: u64 = 120_000;
const DRIVE_GAP_MS: u64 = 600_000;

/// One value of a metric. A row of the database has the sum, the peak and the newest one of an hour.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Sample {
    /// `System`, `App` or `Drive`.
    pub source: &'static str,
    pub name: String,
    pub metric: &'static str,
    pub value: i64,
}

/// What Windows tells about one running program. A value that Windows does not give is None.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Process {
    /// The number and the start time. Windows uses a number again after the end of a process.
    pub identity: (u32, u64),
    /// The full path in small letters.
    pub app: String,
    pub private_bytes: Option<i64>,
    pub committed_bytes: Option<i64>,
    pub written_bytes: Option<i64>,
}

/// The memory of the whole system in bytes.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct SystemMemory {
    pub used: Option<i64>,
    pub page_file: Option<i64>,
}

/// Remembers the last reading of the programs.
#[derive(Default)]
pub struct ProcessSampler {
    written: HashMap<(u32, u64), i64>,
    read_at: Option<u64>,
}

impl ProcessSampler {
    /// The samples of one reading. All processes of a program count together. `now` is in milliseconds that only grow.
    pub fn samples(&mut self, memory: SystemMemory, processes: &[Process], now: u64) -> Vec<Sample> {
        let is_near = self.read_at.is_some_and(|before| now >= before && now - before <= PROCESS_GAP_MS);
        let mut apps: BTreeMap<(&str, &'static str), i64> = BTreeMap::new();
        for process in processes {
            let written = process.written_bytes.filter(|_| is_near).and_then(|bytes| self.written.get(&process.identity).filter(|before| bytes >= **before).map(|before| bytes - before));
            for (metric, value) in [("Private RAM", process.private_bytes), ("Commit", process.committed_bytes), ("Write I/O", written)] {
                if let Some(value) = value {
                    *apps.entry((&process.app, metric)).or_default() += value;
                }
            }
        }
        self.written = processes.iter().filter_map(|process| Some((process.identity, process.written_bytes?))).collect();
        self.read_at = Some(now);
        let system = [("RAM", memory.used), ("Page file", memory.page_file)].into_iter().filter_map(|(metric, value)| Some(Sample { source: "System", name: "Windows".to_string(), metric, value: value? }));
        system.chain(apps.into_iter().map(|((app, metric), value)| Sample { source: "App", name: app.to_string(), metric, value })).collect()
    }
}

/// One drive as smartctl tells it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Drive {
    pub name: String,
    pub metrics: BTreeMap<&'static str, i64>,
    /// All bytes that were ever written.
    pub written: Option<i64>,
}

/// A whole number of a JSON object.
fn whole(data: Option<&Json>, name: &str) -> Option<i64> {
    data?.number_of(name).filter(|number| number.fract() == 0.0 && number.abs() < 9e18).map(|number| number as i64)
}

/// Reads the answer of `smartctl -j -i -H -A`. None for a drive without a serial number: its history could not be told from another one.
pub fn read_drive(data: &Json) -> Option<Drive> {
    let serial = data.text_of("serial_number").trim();
    if serial.is_empty() {
        return None;
    }
    let model = data.get("model_name").or_else(|| data.get("product")).and_then(Json::text).unwrap_or("Drive").trim();
    let mut metrics = BTreeMap::new();
    let mut copy = |metric: &'static str, value: Option<i64>| {
        if let Some(value) = value {
            metrics.insert(metric, value);
        }
    };
    copy("Temperature", whole(data.get("temperature"), "current"));
    copy("Endurance used", whole(data.get("endurance_used"), "current_percent"));
    copy("Spare available", whole(data.get("spare_available"), "current_percent"));
    copy("SMART failed", data.get("smart_status").and_then(|health| health.get("passed")).and_then(Json::bool).map(|is_passed| i64::from(!is_passed)));
    let mut written = None;
    if let nvme @ Some(_) = data.get("nvme_smart_health_information_log") {
        copy("Endurance used", whole(nvme, "percentage_used"));
        copy("Spare available", whole(nvme, "available_spare"));
        copy("Media errors", whole(nvme, "media_errors"));
        let warning = whole(nvme, "critical_warning");
        copy("Critical warning code", warning);
        copy("Critical warning", warning.map(|code| i64::from(code != 0)));
        // One unit is 1000 sectors of 512 bytes.
        written = whole(nvme, "data_units_written").filter(|units| *units > 0).and_then(|units| units.checked_mul(512_000));
    } else {
        let sector = whole(Some(data), "logical_block_size").filter(|bytes| *bytes > 0);
        let pages = data.get("ata_device_statistics").and_then(|statistics| statistics.get("pages")).and_then(Json::list).unwrap_or_default();
        for item in pages.iter().filter_map(|page| page.get("table").and_then(Json::list)).flatten() {
            let Some(value) = whole(Some(item), "value") else { continue };
            match item.text_of("name") {
                "Logical Sectors Written" => written = sector.filter(|_| value >= 0).and_then(|bytes| value.checked_mul(bytes)).or(written),
                "Number of Reported Uncorrectable Errors" => copy("Uncorrectable errors", Some(value)),
                "Pending Error Count" => copy("Pending errors", Some(value)),
                "Percentage Used Endurance Indicator" => copy("Endurance used", Some(value)),
                _ => {}
            }
        }
    }
    copy("Lifetime host writes", written);
    Some(Drive { name: format!("{model} [{serial}]"), metrics, written })
}

/// The arguments of smartctl for one line of its scan. None for a name or a type that is not plain: they go into a command line.
pub fn drive_arguments(device: &Json) -> Option<Vec<String>> {
    let (name, kind) = (device.text_of("name"), device.text_of("type"));
    let is_name = !name.is_empty() && !name.starts_with('-') && !name.contains(|letter: char| letter.is_whitespace() || letter == '"');
    let is_kind = !kind.is_empty() && kind.chars().all(|letter| letter.is_ascii_alphanumeric() || "_,+.-".contains(letter));
    if !is_name || !is_kind {
        return None;
    }
    // A sleeping ATA disk stays asleep.
    let more: &[&str] = if device.text_of("protocol") == "ATA" { &["-n", "standby", "-l", "devstat"] } else { &[] };
    Some(["-j", "-i", "-H", "-A"].iter().chain(more).chain(&["-d", kind, name]).map(|text| text.to_string()).collect())
}

/// Remembers the written bytes of the drives.
#[derive(Default)]
pub struct DriveSampler {
    written: HashMap<String, i64>,
    read_at: Option<u64>,
}

impl DriveSampler {
    pub fn samples(&mut self, mut drives: Vec<Drive>, now: u64) -> Vec<Sample> {
        let is_near = self.read_at.is_some_and(|before| now >= before && now - before <= DRIVE_GAP_MS);
        for drive in &mut drives {
            if let (Some(written), Some(before), true) = (drive.written, self.written.get(&drive.name), is_near) {
                if written >= *before {
                    drive.metrics.insert("Host writes", written - before);
                }
            }
        }
        self.written = drives.iter().filter_map(|drive| Some((drive.name.clone(), drive.written?))).collect();
        self.read_at = Some(now);
        drives.into_iter().flat_map(|drive| {
            let name = drive.name;
            drive.metrics.into_iter().map(move |(metric, value)| Sample { source: "Drive", name: name.clone(), metric, value })
        }).collect()
    }
}

/// True for a full path to a file with the name `smartctl.exe`.
pub fn is_smartctl_path(path: &str) -> bool {
    let bytes = path.as_bytes();
    let is_full = path.starts_with("\\\\") || (bytes.len() > 3 && bytes[0].is_ascii_alphabetic() && &bytes[1..3] == b":\\");
    is_full && path.rsplit('\\').next().is_some_and(|name| name.eq_ignore_ascii_case("smartctl.exe"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn process(number: u32, app: &str, private: i64, written: i64) -> Process {
        Process { identity: (number, 7), app: app.to_string(), private_bytes: Some(private), committed_bytes: Some(private * 2), written_bytes: Some(written) }
    }

    fn value_of(samples: &[Sample], name: &str, metric: &str) -> Option<i64> {
        samples.iter().find(|sample| sample.name == name && sample.metric == metric).map(|sample| sample.value)
    }

    #[test]
    fn the_processes_of_a_program_count_together() {
        let mut sampler = ProcessSampler::default();
        let memory = SystemMemory { used: Some(900), page_file: None };
        let first = sampler.samples(memory, &[process(1, "a.exe", 10, 100), process(2, "a.exe", 5, 50), process(3, "b.exe", 1, 9)], 1000);
        assert_eq!((value_of(&first, "Windows", "RAM"), value_of(&first, "Windows", "Page file")), (Some(900), None));
        assert_eq!((value_of(&first, "a.exe", "Private RAM"), value_of(&first, "a.exe", "Commit"), value_of(&first, "a.exe", "Write I/O")), (Some(15), Some(30), None));
        // Process 3 is a new one with an old number, and process 4 was not there before.
        let new_three = Process { identity: (3, 8), ..process(3, "b.exe", 1, 500) };
        let second = sampler.samples(memory, &[process(1, "a.exe", 10, 130), process(2, "a.exe", 5, 50), new_three, process(4, "c.exe", 1, 70)], 61_000);
        assert_eq!((value_of(&second, "a.exe", "Write I/O"), value_of(&second, "b.exe", "Write I/O"), value_of(&second, "c.exe", "Write I/O")), (Some(30), None, None));
        // After a sleep the written bytes belong to no known minute.
        assert_eq!(value_of(&sampler.samples(memory, &[process(1, "a.exe", 10, 900)], 400_000), "a.exe", "Write I/O"), None);
    }

    #[test]
    fn an_nvme_drive_and_an_ata_drive_are_read() {
        let nvme = Json::parse("{\"serial_number\":\"S1\",\"model_name\":\"Fast\",\"temperature\":{\"current\":41},\"smart_status\":{\"passed\":true},\"nvme_smart_health_information_log\":{\"percentage_used\":3,\"available_spare\":100,\"critical_warning\":4,\"media_errors\":0,\"data_units_written\":2000}}").unwrap();
        let drive = read_drive(&nvme).unwrap();
        assert_eq!((drive.name.as_str(), drive.written), ("Fast [S1]", Some(1_024_000_000)));
        assert_eq!(drive.metrics.into_iter().collect::<Vec<_>>(), [("Critical warning", 1), ("Critical warning code", 4), ("Endurance used", 3), ("Lifetime host writes", 1_024_000_000), ("Media errors", 0), ("SMART failed", 0), ("Spare available", 100), ("Temperature", 41)]);
        let ata = Json::parse("{\"serial_number\":\"S2\",\"product\":\"Old\",\"logical_block_size\":512,\"smart_status\":{\"passed\":false},\"ata_device_statistics\":{\"pages\":[{\"table\":[{\"name\":\"Logical Sectors Written\",\"value\":10},{\"name\":\"Pending Error Count\",\"value\":2},{\"name\":\"Other\",\"value\":\"text\"}]},{}]}}").unwrap();
        let drive = read_drive(&ata).unwrap();
        assert_eq!((drive.name.as_str(), drive.written, drive.metrics["SMART failed"], drive.metrics["Pending errors"]), ("Old [S2]", Some(5120), 1, 2));
        assert_eq!(read_drive(&Json::parse("{\"model_name\":\"No serial\"}").unwrap()), None);
    }

    #[test]
    fn host_writes_are_the_difference_of_two_readings() {
        let drive = |written: i64| Drive { name: "Fast [S1]".to_string(), metrics: BTreeMap::new(), written: Some(written) };
        let mut sampler = DriveSampler::default();
        assert_eq!(sampler.samples(vec![drive(100)], 0), []);
        assert_eq!(value_of(&sampler.samples(vec![drive(150)], 300_000), "Fast [S1]", "Host writes"), Some(50));
        assert_eq!(sampler.samples(vec![drive(10)], 600_000), [], "another drive or a reset");
        assert_eq!(sampler.samples(vec![drive(20)], 1_300_000), [], "too long ago");
    }

    #[test]
    fn only_plain_names_go_into_a_command_line() {
        let arguments = |text: &str| drive_arguments(&Json::parse(text).unwrap()).map(|arguments| arguments.join(" "));
        assert_eq!(arguments("{\"name\":\"/dev/sda\",\"type\":\"ata\",\"protocol\":\"ATA\"}").as_deref(), Some("-j -i -H -A -n standby -l devstat -d ata /dev/sda"));
        assert_eq!(arguments("{\"name\":\"/dev/sdb\",\"type\":\"nvme\"}").as_deref(), Some("-j -i -H -A -d nvme /dev/sdb"));
        assert_eq!([arguments("{\"name\":\"-x\",\"type\":\"ata\"}"), arguments("{\"name\":\"a b\",\"type\":\"ata\"}"), arguments("{\"name\":\"a\",\"type\":\"a;b\"}")], [None, None, None]);
        assert!(is_smartctl_path("C:\\Tools\\SmartCtl.exe") && is_smartctl_path("\\\\server\\tools\\smartctl.exe"));
        assert!(!is_smartctl_path("smartctl.exe") && !is_smartctl_path("C:\\Tools\\format.exe") && !is_smartctl_path(""));
    }
}
