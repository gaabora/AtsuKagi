//! Collects the metrics of Windows each minute and the SMART data of the drives each five minutes, on an own thread. It follows `plugins/MetricsLogger/`.
//! The rules are in `core/src/metrics.rs`. The history is `metrics-history.sqlite3` next to the config file, the same as in the AutoHotkey version.

use crate::sqlite::{Database, Value};
use haribol_core::cron::time_text;
use haribol_core::json::Json;
use haribol_core::log;
use haribol_core::metrics::{drive_arguments, drives_reply, is_smartctl_path, HistoryRequest, read_drive, DriveSampler, Process, ProcessSampler, Sample, SystemMemory};
use haribol_core::settings_page::{failure, success};
use std::ffi::c_void;
use std::io::Read;
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc};
use std::thread::JoinHandle;
use std::time::{Duration, Instant, SystemTime};

const SAMPLE_PAUSE: Duration = Duration::from_secs(60);
const SMART_PAUSE: Duration = Duration::from_secs(300);
/// smartctl gets this long for one answer, and the answer may have this many bytes.
const COMMAND_LIMIT: Duration = Duration::from_secs(15);
const OUTPUT_LIMIT: u64 = 1_048_576;
const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const PROCESS_QUERY_LIMITED: u32 = 0x1000;

/// MEMORYSTATUSEX of Windows.
#[repr(C)]
#[derive(Default)]
struct MemoryStatus {
    size: u32,
    load: u32,
    total: u64,
    available: u64,
    rest: [u64; 5],
}

/// PROCESS_MEMORY_COUNTERS_EX2 of Windows. An old Windows fills only the first part, without the last two values.
#[repr(C)]
#[derive(Default)]
struct ProcessMemory {
    size: u32,
    faults: u32,
    sizes: [usize; 8],
    private: usize,
    private_working_set: usize,
    shared_commit: u64,
}

/// ENUM_PAGE_FILE_INFORMATION of Windows. The numbers are pages.
#[repr(C)]
struct PageFile {
    size: u32,
    reserved: u32,
    total: usize,
    used: usize,
    peak: usize,
}

type PageFileCallback = unsafe extern "system" fn(*mut c_void, *const PageFile, *const u16) -> i32;

#[link(name = "kernel32")]
extern "system" {
    fn GlobalMemoryStatusEx(status: *mut MemoryStatus) -> i32;
    fn GetTickCount64() -> u64;
    fn OpenProcess(access: u32, inherit: i32, process_id: u32) -> isize;
    fn CloseHandle(handle: isize) -> i32;
    fn QueryFullProcessImageNameW(process: isize, flags: u32, name: *mut u16, size: *mut u32) -> i32;
    fn GetProcessTimes(process: isize, creation: *mut u64, exit: *mut u64, kernel: *mut u64, user: *mut u64) -> i32;
    fn GetProcessIoCounters(process: isize, counters: *mut [u64; 6]) -> i32;
    fn K32EnumProcesses(ids: *mut u32, size: u32, needed: *mut u32) -> i32;
    fn K32GetProcessMemoryInfo(process: isize, memory: *mut ProcessMemory, size: u32) -> i32;
    fn K32EnumPageFilesW(callback: PageFileCallback, context: *mut c_void) -> i32;
}

/// The size of a memory page on each PC with 64 bit Windows.
const PAGE: usize = 4096;

unsafe extern "system" fn on_page_file(context: *mut c_void, file: *const PageFile, _name: *const u16) -> i32 {
    *context.cast::<usize>() += (*file).used * PAGE;
    1
}

fn system_memory() -> SystemMemory {
    unsafe {
        let mut status = MemoryStatus { size: std::mem::size_of::<MemoryStatus>() as u32, ..MemoryStatus::default() };
        let is_read = GlobalMemoryStatusEx(&mut status) != 0;
        let mut page_file = 0usize;
        let has_files = K32EnumPageFilesW(on_page_file, (&mut page_file as *mut usize).cast()) != 0;
        SystemMemory { used: is_read.then(|| (status.total - status.available) as i64), page_file: has_files.then_some(page_file as i64) }
    }
}

fn process_ids() -> Vec<u32> {
    let mut ids = vec![0u32; 1024];
    loop {
        let mut needed = 0;
        let size = ids.len() as u32 * 4;
        if unsafe { K32EnumProcesses(ids.as_mut_ptr(), size, &mut needed) } == 0 {
            return Vec::new();
        }
        if needed < size {
            ids.truncate(needed as usize / 4);
            return ids;
        }
        ids.resize(ids.len() * 2, 0);
    }
}

/// None for a process that Windows does not open for this user.
fn read_process(id: u32) -> Option<Process> {
    unsafe {
        let handle = OpenProcess(PROCESS_QUERY_LIMITED, 0, id);
        if handle == 0 {
            return None;
        }
        let (mut path, mut length) = (vec![0u16; 32_768], 32_768u32);
        let (mut created, mut other) = (0u64, [0u64; 3]);
        let is_known = QueryFullProcessImageNameW(handle, 0, path.as_mut_ptr(), &mut length) != 0 && GetProcessTimes(handle, &mut created, &mut other[0], &mut other[1], &mut other[2]) != 0;
        let mut memory = ProcessMemory::default();
        let whole_size = std::mem::size_of::<ProcessMemory>() as u32;
        let basic_size = whole_size - 16;
        memory.size = whole_size;
        let has_private = K32GetProcessMemoryInfo(handle, &mut memory, whole_size) != 0;
        let has_commit = has_private || {
            memory.size = basic_size;
            K32GetProcessMemoryInfo(handle, &mut memory, basic_size) != 0
        };
        let mut counters = [0u64; 6];
        let has_counters = GetProcessIoCounters(handle, &mut counters) != 0;
        CloseHandle(handle);
        is_known.then(|| Process {
            identity: (id, created),
            app: String::from_utf16_lossy(&path[..length as usize]).to_lowercase(),
            private_bytes: has_private.then_some(memory.private_working_set as i64),
            committed_bytes: has_commit.then_some(memory.private as i64),
            // The fifth counter has the written bytes: three numbers of operations come first, then the read bytes.
            written_bytes: has_counters.then_some(counters[4] as i64),
        })
    }
}

fn hour_now() -> i64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |time| (time.as_secs() / 3600) as i64)
}

/// The rows of the history for the settings page. A missing file has no rows: the collection was never on.
pub fn history_reply(path: &Path, request: &str) -> Json {
    let rows = HistoryRequest::read(request).and_then(|request| {
        if !path.exists() {
            return Ok(Vec::new());
        }
        let values: Vec<Value> = [Value::Integer(request.start), Value::Integer(request.end)].into_iter().chain(request.name.map(Value::Text)).collect();
        Database::open_to_read(path)?.rows(request.sql, &values)
    });
    let cell = |value: Value| match value {
        Value::Null => "".into(),
        Value::Integer(number) => (number as f64).into(),
        Value::Real(number) => number.into(),
        Value::Text(text) => text.into(),
    };
    rows.map_or_else(|problem| failure(&problem), |rows| success(vec![("rows", Json::List(rows.into_iter().map(|row| Json::List(row.into_iter().map(cell).collect())).collect()))]))
}

/// The disks and volumes of this computer for the settings page.
pub fn drives_now() -> Json {
    let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64);
    let (disks, volumes) = crate::drive_volumes::read();
    drives_reply(&format!("{}Z", time_text(now).replace(' ', "T")), &disks, &volumes)
}

fn save(path: &Path, hour: i64, samples: &[Sample]) -> Result<(), String> {
    if samples.is_empty() {
        return Ok(());
    }
    let database = Database::open(path)?;
    database.run("CREATE TABLE IF NOT EXISTS metrics_hourly (hour INTEGER, source TEXT, name TEXT, metric TEXT, samples INTEGER, total INTEGER, peak INTEGER, latest INTEGER, PRIMARY KEY(hour,source,name,metric)) WITHOUT ROWID; BEGIN IMMEDIATE")?;
    let write = samples.iter().try_for_each(|sample| {
        let values = [Value::Integer(hour), Value::Text(sample.source.to_string()), Value::Text(sample.name.clone()), Value::Text(sample.metric.to_string()), Value::Integer(sample.value)];
        database.rows("INSERT INTO metrics_hourly VALUES (?1, ?2, ?3, ?4, 1, ?5, ?5, ?5) ON CONFLICT(hour,source,name,metric) DO UPDATE SET samples=samples+1, total=total+excluded.total, peak=max(peak,excluded.peak), latest=excluded.latest", &values).map(|_| ())
    });
    // A sample is saved as a whole or not at all.
    write.and_then(|()| database.run("COMMIT")).inspect_err(|_| {
        let _ = database.run("ROLLBACK");
    })
}

/// Runs a program without a window and gives its exit code and its text. `is_ended` stops the wait.
fn run_command(program: &Path, arguments: &[String], is_ended: &AtomicBool) -> Result<(i32, String), String> {
    let name = program.file_stem().unwrap_or_default().to_string_lossy().into_owned();
    let mut child = Command::new(program).args(arguments).creation_flags(CREATE_NO_WINDOW).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().map_err(|error| format!("cannot start {name}: {error}"))?;
    let output = child.stdout.take();
    // An own thread reads, so a full pipe never stops the program.
    let reader = std::thread::spawn(move || {
        let mut bytes = Vec::new();
        let is_read = output.is_some_and(|output| output.take(OUTPUT_LIMIT + 1).read_to_end(&mut bytes).is_ok());
        is_read.then_some(bytes)
    });
    let started = Instant::now();
    let result = loop {
        match child.try_wait() {
            Ok(Some(status)) => break Ok(status.code().unwrap_or(-1)),
            Ok(None) if is_ended.load(Ordering::Relaxed) => break Err("stopped".to_string()),
            Ok(None) if started.elapsed() > COMMAND_LIMIT => break Err(format!("{name} timed out")),
            Ok(None) => std::thread::sleep(Duration::from_millis(50)),
            Err(error) => break Err(error.to_string()),
        }
    };
    if result.is_err() {
        let _ = child.kill();
        let _ = child.wait();
    }
    let bytes = reader.join().ok().flatten().ok_or_else(|| format!("the answer of {name} cannot be read"));
    let (code, bytes) = (result?, bytes?);
    if bytes.len() as u64 > OUTPUT_LIMIT {
        return Err(format!("the answer of {name} is too large"));
    }
    Ok((code, String::from_utf8_lossy(&bytes).into_owned()))
}

/// Asks smartctl for its drives and then for each of them. A drive that gives no answer is left out.
fn read_drives(smartctl: &str, is_ended: &AtomicBool) -> Result<Vec<haribol_core::metrics::Drive>, String> {
    if !is_smartctl_path(smartctl) || !Path::new(smartctl).is_file() {
        return Err("set a full path to smartctl.exe in SmartctlPath".to_string());
    }
    let ask = |arguments: &[String]| {
        let (code, text) = run_command(Path::new(smartctl), arguments, is_ended)?;
        // The two lowest bits: a wrong command line, or a drive that did not open. The others tell the state of a drive.
        if code & 3 != 0 {
            return Err(format!("smartctl could not open a drive (exit {code})"));
        }
        Json::parse(&text)
    };
    let scan = ask(&["-j".to_string(), "--scan-open".to_string()])?;
    let devices = scan.get("devices").and_then(Json::list).unwrap_or_default();
    Ok(devices.iter().filter_map(drive_arguments).filter_map(|arguments| ask(&arguments).ok()).filter_map(|answer| read_drive(&answer)).filter(|drive| !drive.metrics.is_empty()).collect())
}

/// The settings of the section `[MetricsLogger]`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MetricsSettings {
    pub is_on: bool,
    /// Empty: no SMART data.
    pub smartctl: String,
}

impl MetricsSettings {
    pub fn read(get: impl Fn(&str) -> Option<String>) -> MetricsSettings {
        MetricsSettings {
            is_on: get("CollectMetrics").is_some_and(|text| matches!(text.trim().to_ascii_lowercase().as_str(), "1" | "true")),
            smartctl: get("SmartctlPath").unwrap_or_default().trim_matches([' ', '\t', '"']).to_string(),
        }
    }
}

fn collect(path: &Path, mut settings: MetricsSettings, changes: &mpsc::Receiver<MetricsSettings>, is_ended: &AtomicBool) {
    // The same problem is told once, not each minute.
    let mut told = String::new();
    let mut tell = |result: Result<(), String>| {
        if let Err(problem) = result {
            if problem != told && !is_ended.load(Ordering::Relaxed) {
                log::warning("MetricsLogger", &problem);
                told = problem;
            }
        }
    };
    loop {
        let (mut processes, mut drives) = (ProcessSampler::default(), DriveSampler::default());
        let (mut sample_at, mut smart_at) = (Instant::now(), Instant::now());
        // Until the settings change. New settings start with new samplers.
        settings = loop {
            let has_smart = settings.is_on && !settings.smartctl.is_empty();
            let next = if has_smart { sample_at.min(smart_at) } else { sample_at };
            let wait = if settings.is_on { next.saturating_duration_since(Instant::now()) } else { Duration::from_secs(3600) };
            match changes.recv_timeout(wait) {
                Ok(fresh) => break fresh,
                Err(mpsc::RecvTimeoutError::Disconnected) => return,
                Err(mpsc::RecvTimeoutError::Timeout) => {}
            }
            if !settings.is_on {
                continue;
            }
            if Instant::now() >= sample_at {
                sample_at = Instant::now() + SAMPLE_PAUSE;
                let read: Vec<Process> = process_ids().into_iter().filter_map(read_process).collect();
                let samples = processes.samples(system_memory(), &read, unsafe { GetTickCount64() });
                tell(save(path, hour_now(), &samples));
            }
            if has_smart && Instant::now() >= smart_at {
                smart_at = Instant::now() + SMART_PAUSE;
                let (hour, ticks) = (hour_now(), unsafe { GetTickCount64() });
                tell(read_drives(&settings.smartctl, is_ended).and_then(|read| save(path, hour, &drives.samples(read, ticks))));
            }
        };
    }
}

/// The running collection. A drop ends it.
pub struct MetricsCollector {
    changes: Option<mpsc::Sender<MetricsSettings>>,
    is_ended: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}

impl MetricsCollector {
    pub fn start(history: PathBuf, settings: MetricsSettings) -> MetricsCollector {
        let (changes, receiver) = mpsc::channel();
        let is_ended = Arc::new(AtomicBool::new(false));
        let ended_inside = is_ended.clone();
        let thread = std::thread::spawn(move || collect(&history, settings, &receiver, &ended_inside));
        MetricsCollector { changes: Some(changes), is_ended, thread: Some(thread) }
    }

    pub fn set(&self, settings: MetricsSettings) {
        if let Some(changes) = &self.changes {
            let _ = changes.send(settings);
        }
    }
}

impl Drop for MetricsCollector {
    fn drop(&mut self) {
        self.is_ended.store(true, Ordering::Relaxed);
        self.changes = None;
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_file(name: &str) -> PathBuf {
        std::env::temp_dir().join(format!("haribol-metrics-{name}-{}.sqlite3", std::process::id()))
    }

    #[test]
    fn windows_tells_the_memory_and_the_programs() {
        assert_eq!((std::mem::size_of::<MemoryStatus>(), std::mem::size_of::<ProcessMemory>(), std::mem::size_of::<PageFile>()), (64, 96, 32));
        assert!(system_memory().used.is_some_and(|bytes| bytes > 100_000_000));
        let own = read_process(std::process::id()).unwrap();
        assert!(own.app.ends_with(".exe") && own.app == own.app.to_lowercase() && own.identity.1 > 0);
        assert!(own.committed_bytes.is_some_and(|bytes| bytes > 100_000) && own.written_bytes.is_some());
        assert!(own.private_bytes.is_none_or(|bytes| bytes > 100_000));
        assert!(process_ids().contains(&std::process::id()));
    }

    #[test]
    fn samples_of_one_hour_become_one_row() {
        let path = test_file("rows");
        let sample = |value: i64| Sample { source: "App", name: "c:\\o'neil.exe".to_string(), metric: "Commit", value };
        for value in [5, 9, 7] {
            save(&path, 100, &[sample(value)]).unwrap();
        }
        save(&path, 101, &[sample(1)]).unwrap();
        save(&path, 102, &[]).unwrap();
        let page = |request: &str| history_reply(&path, request).write();
        assert_eq!(page("{\"kind\":\"app\",\"startHour\":100,\"endHour\":101,\"name\":\"c:\\\\o'neil.exe\"}"), "{\"ok\":true,\"rows\":[[100,\"Commit\",3,21,9,7]]}");
        assert_eq!(page("{\"kind\":\"apps\",\"startHour\":100,\"endHour\":102}"), "{\"ok\":true,\"rows\":[[\"c:\\\\o'neil.exe\",\"Commit\",4,22,9,2]]}");
        assert_eq!((page("{\"kind\":\"driveState\",\"startHour\":0,\"endHour\":102}"), page("x").contains("not valid JSON")), ("{\"ok\":true,\"rows\":[]}".to_string(), true));
        assert_eq!(history_reply(Path::new("no such file"), "{\"kind\":\"apps\",\"startHour\":100,\"endHour\":102}").write(), "{\"ok\":true,\"rows\":[]}");
        assert!(Database::open_to_read(&path).unwrap().run("DELETE FROM metrics_hourly").is_err());
        let rows = Database::open(&path).unwrap().rows("SELECT samples, total, peak, latest FROM metrics_hourly WHERE name = ? ORDER BY hour", &[Value::Text(sample(0).name)]).unwrap();
        let _ = std::fs::remove_file(&path);
        assert_eq!(rows, [[3, 21, 9, 7], [1, 1, 1, 1]].map(|row| row.map(Value::Integer).to_vec()));
    }

    #[test]
    fn a_command_gives_its_text_and_can_be_stopped() {
        let shell = PathBuf::from(std::env::var("ComSpec").unwrap());
        let arguments = |text: &str| ["/d", "/c", text].map(str::to_string);
        let (code, text) = run_command(&shell, &arguments("echo {}&exit 4"), &AtomicBool::new(false)).unwrap();
        assert_eq!((code, text.trim()), (4, "{}"));
        let started = Instant::now();
        assert_eq!(run_command(&shell, &arguments("pause"), &AtomicBool::new(true)).err().as_deref().unwrap_or("stopped"), "stopped");
        assert!(started.elapsed() < Duration::from_secs(5));
        assert!(read_drives("C:\\Tools\\format.exe", &AtomicBool::new(false)).is_err());
    }

    #[test]
    fn the_collection_writes_only_when_it_is_on() {
        let path = test_file("collection");
        let collector = MetricsCollector::start(path.clone(), MetricsSettings::default());
        collector.set(MetricsSettings { is_on: false, smartctl: "x".to_string() });
        drop(collector);
        assert!(!path.exists());
        let collector = MetricsCollector::start(path.clone(), MetricsSettings::read(|name| (name == "CollectMetrics").then(|| "1".to_string())));
        let started = Instant::now();
        let count = || Database::open(&path).and_then(|database| database.rows("SELECT count(*) FROM metrics_hourly WHERE source = 'App'", &[])).ok().and_then(|rows| rows[0][0].integer()).unwrap_or(0);
        while count() == 0 && started.elapsed() < Duration::from_secs(20) {
            std::thread::sleep(Duration::from_millis(50));
        }
        let rows = count();
        drop(collector);
        let _ = std::fs::remove_file(&path);
        assert!(rows > 3);
    }
}
