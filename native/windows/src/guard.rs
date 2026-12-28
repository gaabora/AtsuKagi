//! Both sides of the guard (`haribol_core::guard`): Haribol starts it and tells it the state of the windows, and `bin/guard.rs` brings the windows back after a forced end.

#![allow(non_snake_case)]

use crate::api::*;
use crate::window_api::{GetWindowPlacement, Placement, SetWindowPos, ShowWindowAsync, SWP_NOACTIVATE, SW_SHOWNOACTIVATE};
use crate::window_control::WindowsControl;
use crate::workspace_windows::{process_of, read_window, start_time_of, WindowsWorkspaceWindows};
use haribol_core::guard::{reachable, Before, Line, Record};
use haribol_core::log;
use haribol_core::window_actions::WindowControl;
use haribol_core::workspaces::{SpaceWindow, WorkspaceWindows};
use haribol_core::{Rect, WindowId};
use std::ffi::c_void;
use std::io::Write;
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{ChildStdin, Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant};

const PROGRAM: &str = "haribol-guard.exe";
/// The guard starts itself again with this word and ends. So it is no child of Haribol, and an end of the whole process tree does not reach it.
const DETACH: &str = "--detach";
const CREATE_BREAKAWAY_FROM_JOB: u32 = 0x0100_0000;
const MOST_STARTS: u32 = 4;
const PING_EVERY: Duration = Duration::from_secs(5);
/// The guard holds this mutex while it works. A new Haribol waits for it.
const WORKING_MUTEX: &str = "Local\\HaribolGuardWorking";
const RUNNING_MUTEX: &str = "Local\\HaribolCoreRunning";
const SYNCHRONIZE: u32 = 0x0010_0000;
const SW_MAXIMIZE: i32 = 3;
const DWMWA_TRANSITIONS_FORCEDISABLED: u32 = 3;

#[link(name = "kernel32")]
extern "system" {
    fn CreateMutexW(security: *const c_void, is_owned: i32, name: *const u16) -> isize;
    fn OpenMutexW(access: u32, inherit: i32, name: *const u16) -> isize;
    fn CloseHandle(handle: isize) -> i32;
}

#[link(name = "dwmapi")]
extern "system" {
    fn DwmSetWindowAttribute(hwnd: Hwnd, attribute: u32, value: *const c_void, size: u32) -> i32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn mutex_exists(name: &str) -> bool {
    let mutex = unsafe { OpenMutexW(SYNCHRONIZE, 0, wide(name).as_ptr()) };
    if mutex != 0 {
        unsafe { CloseHandle(mutex) };
    }
    mutex != 0
}

/// True when the mutex is gone within the time.
fn wait_for_end_of(name: &str, longest: Duration) -> bool {
    let started = Instant::now();
    while mutex_exists(name) {
        if started.elapsed() > longest {
            return false;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    true
}

/// The side of Haribol.
struct Link {
    pipe: Option<ChildStdin>,
    record: Record,
    log_file: PathBuf,
    starts: u32,
    told_at: Instant,
}

static LINK: Mutex<Option<Link>> = Mutex::new(None);

fn launch(log_file: &Path) -> Result<ChildStdin, String> {
    let program = std::env::current_exe().map_err(|error| error.to_string())?.with_file_name(PROGRAM);
    let start = |flags: u32| Command::new(&program).arg(log_file).arg(DETACH).stdin(Stdio::piped()).stdout(Stdio::null()).stderr(Stdio::null()).creation_flags(flags).spawn();
    // A job can end all its programs together, and it can forbid to leave it.
    let mut child = start(CREATE_BREAKAWAY_FROM_JOB).or_else(|_| start(0)).map_err(|error| format!("cannot start {}: {error}", program.display()))?;
    let pipe = child.stdin.take().ok_or("the guard has no pipe")?;
    match child.wait() {
        Ok(status) if status.success() => Ok(pipe),
        other => Err(format!("the guard did not start: {other:?}")),
    }
}

impl Link {
    fn write(&mut self, line: &Line) -> bool {
        self.told_at = Instant::now();
        self.pipe.as_mut().is_some_and(|pipe| pipe.write_all((line.text() + "\n").as_bytes()).is_ok())
    }

    /// Starts a guard and tells it everything. After some starts Haribol goes on without it.
    fn connect(&mut self) {
        while self.starts < MOST_STARTS {
            self.starts += 1;
            match launch(&self.log_file) {
                Ok(pipe) => {
                    self.pipe = Some(pipe);
                    if self.record.lines().iter().all(|line| self.write(line)) {
                        return;
                    }
                }
                Err(problem) => {
                    log::warning("Guard", &format!("{problem}. After a forced end of Haribol, hidden windows do not come back by themselves."));
                    self.starts = MOST_STARTS;
                }
            }
        }
        self.pipe = None;
    }

    fn tell(&mut self, line: Line) {
        self.record.add(line.clone());
        if self.pipe.is_some() && !self.write(&line) {
            log::notice("Guard", "the guard is gone, so a new one starts");
            self.connect();
        }
    }
}

fn with_link(work: impl FnOnce(&mut Link)) {
    if let Some(link) = LINK.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).as_mut() {
        work(link);
    }
}

/// Starts the guard. Call it before the first window is hidden. It first waits until a guard of an earlier run is ready. `only`: the self test names the one window that may come back from another workspace.
pub fn start(log_file: &Path, only: Option<WindowId>) {
    wait_for_end_of(WORKING_MUTEX, Duration::from_secs(5));
    let mut link = Link { pipe: None, record: Record::default(), log_file: log_file.to_path_buf(), starts: 0, told_at: Instant::now() };
    link.record.add(Line::Away(only));
    link.connect();
    *LINK.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(link);
}

/// Haribol brought all windows back itself, so the guard ends and does nothing.
pub fn finish() {
    with_link(|link| {
        link.write(&Line::Done);
        link.pipe = None;
    });
}

/// Call it often: now and then it looks whether the guard still runs.
pub fn check() {
    with_link(|link| {
        if link.told_at.elapsed() >= PING_EVERY {
            link.tell(Line::Ping);
        }
    });
}

/// Call it before each change of a stashed window. Only the first call for a window counts.
pub(crate) fn note(id: WindowId) {
    with_link(|link| {
        if !link.record.has(id) && unsafe { IsWindow(id as Hwnd) } != 0 {
            link.tell(Line::Stashed(state_of(id)));
        }
    });
}

/// Forgets the windows that are not in the stash any more.
pub(crate) fn keep_only(stashed: impl Fn(WindowId) -> bool) {
    with_link(|link| {
        let gone: Vec<WindowId> = link.record.stashed.iter().map(|before| before.window).filter(|id| !stashed(*id)).collect();
        gone.into_iter().for_each(|id| link.tell(Line::Free(id)));
    });
}

fn state_of(id: WindowId) -> Before {
    let hwnd = id as Hwnd;
    let maximized = unsafe { IsZoomed(hwnd) } != 0;
    let mut rect = NativeRect::default();
    unsafe {
        if maximized || IsIconic(hwnd) != 0 {
            let mut placement = Placement { length: std::mem::size_of::<Placement>() as u32, ..Placement::default() };
            GetWindowPlacement(hwnd, &mut placement);
            rect = placement.normal;
        } else {
            GetWindowRect(hwnd, &mut rect);
        }
    }
    let process = process_of(hwnd);
    Before { window: id, process: (process, start_time_of(process)), frame: Rect { left: rect.left, top: rect.top, width: rect.right - rect.left, height: rect.bottom - rect.top }, maximized, opacity: WindowsControl.opacity(id) }
}

fn is_same_window(before: &Before) -> bool {
    let hwnd = before.window as Hwnd;
    unsafe { IsWindow(hwnd) != 0 && process_of(hwnd) == before.process.0 && start_time_of(before.process.0) == before.process.1 }
}

/// A stashed window is minimized or beyond the edge, and for a moment fully transparent.
fn unstash(before: &Before, screens: &[Rect]) {
    let hwnd = before.window as Hwnd;
    unsafe {
        if IsIconic(hwnd) != 0 {
            ShowWindowAsync(hwnd, SW_SHOWNOACTIVATE);
            let started = Instant::now();
            while IsIconic(hwnd) != 0 && started.elapsed() < Duration::from_millis(400) {
                std::thread::sleep(Duration::from_millis(5));
            }
        }
        let frame = reachable(before.frame, screens);
        // SWP_NOZORDER and SWP_ASYNCWINDOWPOS: a program that does not answer is not waited for.
        SetWindowPos(hwnd, 0, frame.left, frame.top, frame.width, frame.height, 0x4004 | SWP_NOACTIVATE);
        if before.maximized {
            ShowWindowAsync(hwnd, SW_MAXIMIZE);
        }
        let has_animations = 0i32;
        DwmSetWindowAttribute(hwnd, DWMWA_TRANSITIONS_FORCEDISABLED, (&has_animations as *const i32).cast(), 4);
    }
    if WindowsControl.opacity(before.window) == Some(0) && before.opacity != Some(0) {
        let _ = WindowsControl.set_opacity(before.window, before.opacity);
    }
}

fn restore(record: &Record) -> String {
    let windows = WindowsWorkspaceWindows::default();
    let screens: Vec<Rect> = windows.monitors().into_iter().map(|monitor| monitor.work_area).collect();
    let stashed: Vec<&Before> = record.stashed.iter().filter(|before| is_same_window(before)).collect();
    stashed.iter().for_each(|before| unstash(before, &screens));
    let away = || -> Vec<SpaceWindow> {
        match record.away {
            None => Vec::new(),
            Some(Some(id)) => vec![read_window(id)],
            // The mutex of the dead Haribol goes at the same moment as the pipe. One that stays belongs to another Haribol, which knows its windows itself.
            Some(None) if !wait_for_end_of(RUNNING_MUTEX, Duration::from_secs(1)) => Vec::new(),
            Some(None) => windows.list(),
        }
        .into_iter()
        .filter(|window| window.away)
        .collect()
    };
    let hidden = away();
    for window in &hidden {
        windows.show(&SpaceWindow { frame: reachable(window.frame, &screens), ..*window }, false);
    }
    // The moves do not wait for the programs, so look again after a moment. A helper with administrator rights can need longer.
    std::thread::sleep(Duration::from_millis(500));
    let left: Vec<String> = if hidden.is_empty() { Vec::new() } else { away().iter().map(|window| windows.app_of(window.id)).collect() };
    let problem = if left.is_empty() { String::new() } else { format!(", still away: {}", left.join(", ")) };
    format!("Haribol ended by force: {} windows of workspaces and {} stashed windows came back{problem}", hidden.len() - left.len().min(hidden.len()), stashed.len())
}

/// The whole program of the guard. The arguments are its log file and `--detach`.
pub fn run() -> Result<(), String> {
    let words: Vec<std::ffi::OsString> = std::env::args_os().skip(1).collect();
    let log_file = words.first().ok_or("Haribol starts this program itself")?;
    if words.get(1).is_some_and(|word| word == DETACH) {
        let program = std::env::current_exe().map_err(|error| error.to_string())?;
        return Command::new(program).arg(log_file).stdin(Stdio::inherit()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().map(|_| ()).map_err(|error| error.to_string());
    }
    crate::use_real_pixels();
    // It waits here for the whole life of Haribol.
    let record = Record::read(std::io::stdin().lock());
    if record.is_done {
        return Ok(());
    }
    unsafe { CreateMutexW(std::ptr::null(), 0, wide(WORKING_MUTEX).as_ptr()) };
    let report = restore(&record);
    if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(log_file) {
        let _ = writeln!(file, "{} {report}", crate::workspace_windows::file_time_text());
    }
    Ok(())
}
