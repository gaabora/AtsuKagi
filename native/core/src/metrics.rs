//! The history of the memory, the programs and the drives, one row for each hour, name and metric. It follows `plugins/MetricsLogger.ahk` and writes the same rows.
//! This part turns two readings of the system into rows. The readings and the database are in the backend.

use crate::json::{object, Json};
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

/// The queries of the settings page. They are the same as `HISTORY_SQL` in `plugins/MetricsLogger.ahk` (a test compares them) and `METRICS_SQL` in `ui/src/metrics/history.ts`.
const HISTORY_SQL: [(&str, &str); 5] = [
    ("system", "SELECT hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'System' AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000"),
    ("apps", "SELECT name, metric, sum(samples), sum(total), max(peak), count(*) FROM metrics_hourly WHERE source = 'App' AND hour >= ?1 AND hour < ?2 GROUP BY name, metric LIMIT 20000"),
    ("app", "SELECT hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'App' AND name = ?3 AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000"),
    ("drives", "SELECT name, hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'Drive' AND metric IN ('Temperature', 'Host writes') AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000"),
    ("driveState", "SELECT name, metric, latest, hour FROM (SELECT name, metric, latest, hour, row_number() OVER (PARTITION BY name, metric ORDER BY hour DESC) AS recent FROM metrics_hourly WHERE source = 'Drive' AND hour < ?2) WHERE recent = 1 LIMIT 20000"),
];
const LONGEST_PERIOD: i64 = 32 * 24;

/// What the page wants from the history: a query, its first and last hour (?1 and ?2), and the program (?3) when the query has one.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HistoryRequest {
    pub sql: &'static str,
    pub start: i64,
    pub end: i64,
    pub name: Option<String>,
}

impl HistoryRequest {
    /// Reads `{kind, startHour, endHour, name}`.
    pub fn read(text: &str) -> Result<HistoryRequest, String> {
        let request = Json::parse(text).ok().filter(|request| matches!(request, Json::Object(_))).ok_or("The request is not valid JSON.")?;
        let kind = request.text_of("kind");
        let sql = HISTORY_SQL.iter().find(|(name, _)| *name == kind).map(|(_, sql)| *sql).ok_or("Unknown metrics request.")?;
        let hour = |name: &str| request.number_of(name).filter(|number| number.fract() == 0.0 && *number >= 0.0).map(|number| number as i64);
        let (start, end) = hour("startHour").zip(hour("endHour")).filter(|(start, end)| end > start).ok_or("The period is not valid.")?;
        if end - start > LONGEST_PERIOD {
            return Err("The period is longer than 32 days.".to_string());
        }
        let name = (kind == "app").then(|| request.text_of("name").to_string());
        if name.as_ref().is_some_and(|name| name.trim().is_empty()) {
            return Err("No app is chosen.".to_string());
        }
        Ok(HistoryRequest { sql, start, end, name })
    }
}

/// A disk for the drive cards. `bus` is the number of Windows (STORAGE_BUS_TYPE), and sizes are bytes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Disk {
    pub number: u32,
    pub model: String,
    pub serial: String,
    pub bus: u32,
    pub size: u64,
    pub is_removable: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Volume {
    pub letters: Vec<String>,
    pub label: String,
    pub file_system: String,
    pub size: u64,
    pub free: u64,
    /// The numbers of its disks.
    pub disks: Vec<u32>,
    /// A volume of a program, without a disk.
    pub is_virtual: bool,
}

const BUS_NAMES: [&str; 18] = ["", "SCSI", "ATAPI", "ATA", "FireWire", "SSA", "Fibre", "USB", "RAID", "iSCSI", "SAS", "SATA", "SD", "MMC", "Virtual", "File-backed virtual", "Storage Spaces", "NVMe"];

/// The answer for the drive cards. `read_at` is a time as `2026-12-31T23:59:59Z`.
pub fn drives_reply(read_at: &str, disks: &[Disk], volumes: &[Volume]) -> Json {
    let disks = disks.iter().map(|disk| object([("number", u64::from(disk.number).into()), ("model", disk.model.as_str().into()), ("serial", disk.serial.as_str().into()), ("bus", BUS_NAMES.get(disk.bus as usize).copied().unwrap_or_default().into()), ("size", disk.size.into()), ("removable", disk.is_removable.into())])).collect::<Vec<_>>();
    let volumes = volumes.iter().map(|volume| object([("letters", Json::List(volume.letters.iter().map(|letter| letter.as_str().into()).collect())), ("label", volume.label.as_str().into()), ("fileSystem", volume.file_system.as_str().into()), ("size", volume.size.into()), ("free", volume.free.into()), ("disks", Json::List(volume.disks.iter().map(|number| u64::from(*number).into()).collect())), ("virtual", volume.is_virtual.into())])).collect::<Vec<_>>();
    object([("ok", true.into()), ("readAt", read_at.into()), ("disks", disks.into()), ("volumes", volumes.into())])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_queries_are_the_ones_of_the_other_version() {
        let (other, page) = (include_str!("../../../plugins/MetricsLogger.ahk"), include_str!("../../../ui/src/metrics/history.ts"));
        for (kind, sql) in HISTORY_SQL {
            assert!(other.contains(&format!("\"{kind}\", \"{sql}\"")) && page.contains(sql), "{kind}");
        }
    }

    #[test]
    fn a_wrong_request_of_the_page_says_why() {
        let read = |text: &str| HistoryRequest::read(text);
        let good = read("{\"kind\":\"app\",\"startHour\":10,\"endHour\":778,\"name\":\"c:\\\\a.exe\"}").unwrap();
        assert_eq!((good.start, good.end, good.name.as_deref()), (10, 778, Some("c:\\a.exe")));
        for (text, problem) in [("[]", "The request is not valid JSON."), ("{\"kind\":\"x\"}", "Unknown metrics request."), ("{\"kind\":\"apps\",\"startHour\":2,\"endHour\":2}", "The period is not valid."), ("{\"kind\":\"apps\",\"startHour\":1.5,\"endHour\":2}", "The period is not valid."), ("{\"kind\":\"apps\",\"startHour\":0,\"endHour\":769}", "The period is longer than 32 days."), ("{\"kind\":\"app\",\"startHour\":0,\"endHour\":1,\"name\":\" \"}", "No app is chosen.")] {
            assert_eq!(read(text), Err(problem.to_string()));
        }
    }

    #[test]
    fn the_drive_cards_get_disks_and_volumes() {
        let disk = Disk { number: 1, model: "WDC".to_string(), serial: "7".to_string(), bus: 17, size: 5_000_000_000_000, is_removable: false };
        let volume = Volume { letters: vec!["C:\\".to_string()], label: String::new(), file_system: "NTFS".to_string(), size: 10, free: 4, disks: vec![1], is_virtual: false };
        assert_eq!(drives_reply("now", &[disk], &[volume]).write(), "{\"ok\":true,\"readAt\":\"now\",\"disks\":[{\"number\":1,\"model\":\"WDC\",\"serial\":\"7\",\"bus\":\"NVMe\",\"size\":5000000000000,\"removable\":false}],\"volumes\":[{\"letters\":[\"C:\\\\\"],\"label\":\"\",\"fileSystem\":\"NTFS\",\"size\":10,\"free\":4,\"disks\":[1],\"virtual\":false}]}");
    }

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
