//! The clipboard history on Windows. One thread hears each change of the clipboard, a second one runs the `ClipboardHost` of the core, and the panel, the screenshot editor and the small preview after a screenshot are page windows with their own threads. It follows `plugins/Clipboard/Windows/ClipboardSystem.ahk`, `plugins/Clipboard/ClipboardPanel.ahk`, `ClipboardEditor.ahk` and `ScreenshotThumb.ahk`.

use crate::api::*;
use crate::clipboard_image;
use crate::data_protection::WindowsProtection;
use crate::input::{send_chord, InputMessage};
use crate::input_api::{GetCurrentThreadId, PostThreadMessageW, WM_QUIT};
use crate::launch::{open_document, WindowsLauncher};
use crate::page_window::{PageEvent, PageKind, PageLook, PagePlaces, PageWindow};
use crate::text_selection::{format_of, open, put, read_bytes, read_text, CloseClipboard, EmptyClipboard, GetClipboardData, IsClipboardFormatAvailable, CF_UNICODETEXT};
use crate::window_api::{CreateWindowExW, DestroyWindow, GetCursorPos, GetForegroundWindow, Point, ShowWindowAsync};
use crate::workspace_windows::{file_time_text, write_config_value, WindowsReader, WindowsWorkspaceWindows};
use haribol_core::clipboard::{ClipboardSettings, Source};
use haribol_core::clipboard_files::Protection;
use crate::region_select::{screen_parts, ScreenFrame};
use haribol_core::clipboard_host::{ClipboardEvent, ClipboardHost, ClipboardSystem, Content, Picture};
use haribol_core::clipboard_views::Frame;
use std::sync::Arc;
use haribol_core::general::Launcher;
use haribol_core::json::Json;
use haribol_core::keys::Key;
use haribol_core::window_patterns::WindowReader;
use haribol_core::{Rect, WindowId};
use std::cell::{Cell, RefCell};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::mpsc;
use std::thread::JoinHandle;
use std::time::{Duration, Instant, SystemTime};

const CF_HDROP: u32 = 15;
const WM_CLIPBOARDUPDATE: u32 = 0x031D;
/// The parent of a window that never shows and gets only messages.
const HWND_MESSAGE: Hwnd = -3;
const SW_RESTORE: i32 = 9;
const ICON_SIZE: i32 = 32;
/// The window of the user has this long to become active before the paste key.
const ACTIVATE_WAIT: Duration = Duration::from_millis(500);
/// Windows needs this long to draw the screen without the small preview.
const REDRAW_WAIT: Duration = Duration::from_millis(60);

#[link(name = "user32")]
extern "system" {
    fn AddClipboardFormatListener(hwnd: Hwnd) -> i32;
    fn RemoveClipboardFormatListener(hwnd: Hwnd) -> i32;
    fn GetClipboardOwner() -> Hwnd;
    fn CountClipboardFormats() -> i32;
    fn SetForegroundWindow(hwnd: Hwnd) -> i32;
    fn GetDpiForSystem() -> u32;
}

#[link(name = "shell32")]
extern "system" {
    fn DragQueryFileW(drop: isize, number: u32, path: *mut u16, size: u32) -> u32;
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn has_format(format: u32) -> bool {
    unsafe { IsClipboardFormatAvailable(format) != 0 }
}

/// Password managers mark their copies: the format `ExcludeClipboardContentFromMonitorProcessing`, or `CanIncludeInClipboardHistory` with the value 0.
fn is_private(owner: Hwnd) -> bool {
    if has_format(format_of("ExcludeClipboardContentFromMonitorProcessing")) {
        return true;
    }
    let history = format_of("CanIncludeInClipboardHistory");
    // A mark that cannot be read counts as private: a password must not get into the history.
    has_format(history) && (open(owner).is_err() || {
        let value = read_bytes(history);
        unsafe { CloseClipboard() };
        value.is_none_or(|bytes| bytes.len() >= 4 && bytes[..4] == [0; 4])
    })
}

/// The paths on the clipboard, one in each line. The clipboard must be open.
fn read_files() -> String {
    unsafe {
        let drop = GetClipboardData(CF_HDROP);
        let count = if drop == 0 { 0 } else { DragQueryFileW(drop, u32::MAX, std::ptr::null_mut(), 0) };
        let paths: Vec<String> = (0..count).map(|number| {
            let mut path = vec![0u16; DragQueryFileW(drop, number, std::ptr::null_mut(), 0) as usize + 1];
            let length = DragQueryFileW(drop, number, path.as_mut_ptr(), path.len() as u32) as usize;
            String::from_utf16_lossy(&path[..length])
        }).collect();
        paths.join("\n")
    }
}

/// DROPFILES of Windows: the offset of the list, a point, two flags (the second: wide characters), then the paths with a zero after each one and one more zero.
fn drop_files(paths: &[&str]) -> Vec<u8> {
    let head = [20u32, 0, 0, 0, 1].into_iter().flat_map(u32::to_le_bytes);
    let list = paths.iter().flat_map(|path| wide(path)).chain([0]).flat_map(u16::to_le_bytes);
    head.chain(list).collect()
}

fn program_of(hwnd: Hwnd) -> Source {
    let path = if hwnd == 0 { String::new() } else { WindowsReader.path(hwnd as WindowId) };
    let file = path.rsplit('\\').next().unwrap_or_default();
    let name = file.rsplit_once('.').map_or(file, |(name, _)| name).to_string();
    Source { name, path }
}

struct WindowsClipboard {
    /// A hidden window that owns the clipboard after a write of Haribol.
    owner: Hwnd,
    started: Instant,
    events: mpsc::Sender<ClipboardEvent>,
    messages: mpsc::Sender<InputMessage>,
    config_path: String,
    places: Option<PagePlaces>,
    panel: RefCell<Option<PageWindow>>,
    editor: RefCell<Option<PageWindow>>,
    thumb: RefCell<Option<PageWindow>>,
    /// The page of the small preview runs, so the window can show.
    is_thumb_ready: Cell<bool>,
    /// The picture of all monitors of the last screenshot, in memory only.
    frame: RefCell<Option<Arc<ScreenFrame>>>,
    windows: WindowsWorkspaceWindows,
}

impl WindowsClipboard {
    /// Empties the clipboard and puts this data there.
    fn write(&self, format: u32, bytes: &[u8]) -> Result<(), String> {
        open(self.owner)?;
        unsafe {
            EmptyClipboard();
            let result = put(format, bytes);
            CloseClipboard();
            result
        }
    }

    fn panel_window(&self) -> Hwnd {
        self.panel.borrow().as_ref().map_or(0, PageWindow::hwnd)
    }

    fn with_panel(&self, work: impl FnOnce(&PageWindow)) {
        if let Some(panel) = self.panel.borrow().as_ref() {
            work(panel);
        }
    }
}

impl ClipboardSystem for WindowsClipboard {
    fn now(&self) -> i64 {
        SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64)
    }

    fn ticks(&self) -> u64 {
        self.started.elapsed().as_millis() as u64
    }

    fn time_name(&self) -> String {
        file_time_text()
    }

    fn content(&self) -> Content {
        if unsafe { CountClipboardFormats() } == 0 || is_private(self.owner) {
            return Content::Nothing;
        }
        if has_format(CF_HDROP) {
            if open(self.owner).is_err() {
                return Content::Nothing;
            }
            let files = read_files();
            unsafe { CloseClipboard() };
            return Content::Files(files);
        }
        if has_format(CF_UNICODETEXT) {
            return read_text().ok().flatten().map_or(Content::Nothing, Content::Text);
        }
        Content::Other
    }

    fn source(&self) -> Source {
        let owner = program_of(unsafe { GetClipboardOwner() });
        if owner.name.is_empty() { self.active_source() } else { owner }
    }

    fn active_source(&self) -> Source {
        program_of(unsafe { GetForegroundWindow() })
    }

    fn picture(&self) -> Option<Picture> {
        clipboard_image::from_clipboard(self.owner)
    }

    fn picture_of(&self, bytes: Vec<u8>) -> Option<Picture> {
        clipboard_image::from_bytes(bytes)
    }

    fn capture(&self) -> Option<Frame> {
        // The picture first: the list of the windows needs more time, and the moment of the hotkey counts.
        let frame = ScreenFrame::capture();
        let bounds = frame.as_ref().map(|frame| frame.bounds);
        *self.frame.borrow_mut() = frame.map(Arc::new);
        let (parts, active) = screen_parts(bounds?);
        Some(Frame { bounds: bounds?, parts, active, pointer: self.pointer() })
    }

    fn frame_part(&self, part: Rect) -> Option<Picture> {
        self.frame.borrow().as_ref()?.part(part)
    }

    fn drop_frame(&self) {
        // A selection that still runs has its own hold on the picture.
        *self.frame.borrow_mut() = None;
    }

    fn select_region(&self, frame: &Frame) -> Result<(), String> {
        let (events, parts) = (self.events.clone(), frame.parts.clone());
        let picture = self.frame.borrow().clone().ok_or("no picture of the screen")?;
        let select = move || {
            let _ = events.send(ClipboardEvent::RegionChosen(crate::region_select::select(&picture, &parts, None, true)));
        };
        std::thread::Builder::new().name("region select".to_string()).spawn(select).map(|_| ()).map_err(|problem| problem.to_string())
    }

    fn write_text(&self, text: &str) -> Result<(), String> {
        self.write(CF_UNICODETEXT, &wide(text).into_iter().flat_map(u16::to_le_bytes).collect::<Vec<u8>>())
    }

    fn write_files(&self, paths: &[&str]) -> Result<(), String> {
        self.write(CF_HDROP, &drop_files(paths))
    }

    fn write_picture(&self, bytes: &[u8]) -> Result<(), String> {
        clipboard_image::to_clipboard(self.owner, bytes)
    }

    fn preview(&self, bytes: &[u8]) -> String {
        clipboard_image::preview(bytes)
    }

    fn paste_into(&self, window: WindowId) -> bool {
        let hwnd = window as Hwnd;
        unsafe {
            if IsWindow(hwnd) == 0 {
                return false;
            }
            if IsIconic(hwnd) != 0 {
                ShowWindowAsync(hwnd, SW_RESTORE);
            }
            SetForegroundWindow(hwnd);
            let started = Instant::now();
            while GetForegroundWindow() != hwnd {
                if started.elapsed() > ACTIVATE_WAIT {
                    return false;
                }
                std::thread::sleep(Duration::from_millis(10));
            }
        }
        let (Some(modifier), Some(key)) = (Key::from_name("LCtrl"), Key::from_name("v")) else { return false };
        send_chord(modifier, key).is_ok()
    }

    fn open(&self, program: Option<&str>, path: &Path) -> Result<(), String> {
        match program {
            Some(program) => WindowsLauncher.launch(&format!("\"{program}\" \"{}\"", path.display())),
            None => open_document(&path.to_string_lossy()),
        }
    }

    fn ask_path(&self, name: &str, id: &str) {
        let (events, name, id) = (self.events.clone(), name.to_string(), id.to_string());
        // `Save as` of the editor belongs to its window, so the dialog cannot get lost behind it. The panel and the small preview hide, so their dialog has no owner.
        let editor = self.editor.borrow().as_ref().map_or(0, PageWindow::hwnd);
        let owner = if unsafe { GetForegroundWindow() } == editor { editor } else { 0 };
        std::thread::spawn(move || {
            if let Some(path) = crate::quick_panel::ask_picture_path(owner, &name) {
                let _ = events.send(ClipboardEvent::SavePath(id, PathBuf::from(path)));
            }
        });
    }

    fn show_menu(&self, lines: Vec<String>, id: &str) {
        let (events, id) = (self.events.clone(), id.to_string());
        std::thread::spawn(move || {
            let lines: Vec<&str> = lines.iter().map(String::as_str).collect();
            if let Some(line) = crate::notice_window::choose_at_pointer(&lines) {
                let _ = events.send(ClipboardEvent::MenuChoice(id, line));
            }
        });
    }

    fn icon(&self, program: &str) -> Option<String> {
        crate::quick_panel::icon_address(program, ICON_SIZE)
    }

    fn tell(&self, text: &str) {
        let _ = self.messages.send(InputMessage::Tell("Clipboard", text.to_string()));
    }

    fn show_settings(&self) {
        let _ = self.messages.send(InputMessage::ShowSettings("plugin-Clipboard".to_string()));
    }

    fn log(&self, text: &str) {
        haribol_core::log::warning("Clipboard", text);
    }

    fn save_setting(&self, name: &str, value: &str) -> Result<(), String> {
        write_config_value(&self.config_path, "Clipboard", name, value)
    }

    fn window_behind(&self) -> Option<WindowId> {
        let active = unsafe { GetForegroundWindow() };
        (active != 0 && active != self.panel_window()).then_some(active as WindowId)
    }

    fn pointer(&self) -> (i32, i32) {
        let mut point = Point::default();
        unsafe { GetCursorPos(&mut point) };
        (point.x, point.y)
    }

    fn work_area(&self, point: (i32, i32)) -> (Rect, f64) {
        let area = self.windows.work_area_at(point.0, point.1).unwrap_or(Rect { left: 0, top: 0, width: 1024, height: 768 });
        (area, f64::from(unsafe { GetDpiForSystem() }.max(96)) / 96.0)
    }

    /// The start of a web view takes about half a second and its processes use memory, so the window is made at the first open and stays hidden after that.
    fn show_panel(&self, place: Rect) {
        let mut panel = self.panel.borrow_mut();
        if panel.is_none() {
            let Some(places) = self.places.clone() else {
                let _ = self.events.send(ClipboardEvent::PanelFailed("no WebView2 loader in the project folder".to_string()));
                return;
            };
            let events = self.events.clone();
            *panel = Some(PageWindow::open(PANEL_LOOK, places, move |event| {
                let _ = events.send(match event {
                    PageEvent::Ready => return,
                    PageEvent::Message(text) => ClipboardEvent::Message(text),
                    PageEvent::Left => ClipboardEvent::Left,
                    PageEvent::Closed => ClipboardEvent::PanelFailed("the window is closed".to_string()),
                    PageEvent::Failed(problem) => ClipboardEvent::PanelFailed(problem),
                });
            }));
        }
        if let Some(panel) = panel.as_ref() {
            panel.show(place);
        }
    }

    fn hide_panel(&self, focus: Option<WindowId>) {
        // First the focus, then the hide: after it Windows would choose the next window itself.
        if let Some(window) = focus.filter(|_| unsafe { GetForegroundWindow() } == self.panel_window()) {
            unsafe { SetForegroundWindow(window as Hwnd) };
        }
        self.with_panel(PageWindow::hide);
    }

    fn focus_panel(&self) {
        self.with_panel(PageWindow::focus);
    }

    fn post(&self, message: &Json) {
        self.with_panel(|panel| panel.post(message));
    }

    /// The window is made new for each use: a closed editor holds no picture and no memory.
    fn show_editor(&self, place: Rect) {
        let mut editor = self.editor.borrow_mut();
        if let Some(editor) = editor.as_ref() {
            return editor.focus();
        }
        let Some(places) = self.places.clone() else {
            let _ = self.events.send(ClipboardEvent::EditorFailed("no WebView2 loader in the project folder".to_string()));
            return;
        };
        let events = self.events.clone();
        let window = PageWindow::open(EDITOR_LOOK, places, move |event| {
            let _ = events.send(match event {
                PageEvent::Ready | PageEvent::Left => return,
                PageEvent::Message(text) => ClipboardEvent::EditorMessage(text),
                PageEvent::Closed => ClipboardEvent::EditorClosed,
                PageEvent::Failed(problem) => ClipboardEvent::EditorFailed(problem),
            });
        });
        window.show(place);
        *editor = Some(window);
    }

    fn close_editor(&self) {
        self.editor.take();
    }

    fn post_editor(&self, message: &Json) {
        if let Some(editor) = self.editor.borrow().as_ref() {
            editor.post(message);
        }
    }

    /// The window is made at the first screenshot and then only hides. It shows when its page runs, so the user never sees an empty window.
    fn show_thumb(&self, place: Rect) {
        let mut thumb = self.thumb.borrow_mut();
        if thumb.is_none() {
            let Some(places) = self.places.clone() else {
                let _ = self.events.send(ClipboardEvent::ThumbFailed("no WebView2 loader in the project folder".to_string()));
                return;
            };
            let events = self.events.clone();
            self.is_thumb_ready.set(false);
            *thumb = Some(PageWindow::open(THUMB_LOOK, places, move |event| {
                let _ = events.send(match event {
                    PageEvent::Ready => ClipboardEvent::ThumbReady,
                    PageEvent::Message(text) => ClipboardEvent::ThumbMessage(text),
                    PageEvent::Left => return,
                    PageEvent::Closed => ClipboardEvent::ThumbFailed("the window is closed".to_string()),
                    PageEvent::Failed(problem) => ClipboardEvent::ThumbFailed(problem),
                });
            }));
        }
        if let Some(thumb) = thumb.as_ref().filter(|_| self.is_thumb_ready.get()) {
            thumb.show(place);
        }
    }

    fn hide_thumb(&self) {
        if self.thumb.borrow().as_ref().is_some_and(PageWindow::hide_now) {
            std::thread::sleep(REDRAW_WAIT);
        }
    }

    fn post_thumb(&self, message: &Json) {
        if let Some(thumb) = self.thumb.borrow().as_ref() {
            thumb.post(message);
        }
    }

    fn protection(&self) -> &dyn Protection {
        &WindowsProtection
    }
}

/// The panel. The self test opens the same page and never shows it.
pub const PANEL_LOOK: PageLook = PageLook { title: "Haribol clipboard", page: "plugins/Clipboard/ui/dist/index.html", size: (380, 620), kind: PageKind::Panel, is_shown: false, app: None };

/// The screenshot editor: a normal window that the user can resize, not above the others. The host gives its place.
pub const EDITOR_LOOK: PageLook = PageLook { title: "Haribol screenshot editor", page: "plugins/Clipboard/ui/dist/editor.html", size: (1200, 800), kind: PageKind::Window, is_shown: false, app: None };

/// The small preview after a screenshot: above the others, without a title, and it never takes the focus.
pub const THUMB_LOOK: PageLook = PageLook { title: "Haribol screenshot preview", page: "plugins/Clipboard/ui/dist/thumb.html", size: (264, 170), kind: PageKind::Overlay, is_shown: false, app: None };

/// Hears each change of the clipboard until the thread gets WM_QUIT.
fn listen(events: &mpsc::Sender<ClipboardEvent>, ready: &mpsc::Sender<(u32, Hwnd)>) {
    unsafe {
        let hwnd = CreateWindowExW(0, wide("STATIC").as_ptr(), std::ptr::null(), 0, 0, 0, 0, 0, HWND_MESSAGE, 0, 0, std::ptr::null());
        AddClipboardFormatListener(hwnd);
        let mut message = Message::default();
        // The first read makes the message queue, so an early WM_QUIT is not lost.
        PeekMessageW(&mut message, 0, 0, 0, 0);
        let _ = ready.send((GetCurrentThreadId(), hwnd));
        while crate::input_api::GetMessageW(&mut message, 0, 0, 0) > 0 {
            if message.message == WM_CLIPBOARDUPDATE {
                let _ = events.send(ClipboardEvent::Changed);
            }
            DispatchMessageW(&message);
        }
        RemoveClipboardFormatListener(hwnd);
        DestroyWindow(hwnd);
    }
}

/// What the clipboard history needs to start.
pub struct ClipboardStart {
    pub settings: ClipboardSettings,
    pub config_path: String,
    /// The folder of the config file: the history is there.
    pub folder: PathBuf,
    /// None when there is no WebView2 loader. Then only the panel does not work.
    pub places: Option<PagePlaces>,
}

/// The running clipboard history. A drop saves its files and ends it.
pub struct WindowsClipboardHistory {
    events: mpsc::Sender<ClipboardEvent>,
    listener: (u32, Option<JoinHandle<()>>),
    host: Option<JoinHandle<()>>,
}

impl WindowsClipboardHistory {
    pub fn start(start: ClipboardStart, messages: mpsc::Sender<InputMessage>) -> WindowsClipboardHistory {
        let (events, receiver) = mpsc::channel();
        let (ready_sender, ready) = mpsc::channel();
        let heard = events.clone();
        let listener = std::thread::spawn(move || listen(&heard, &ready_sender));
        let (thread_id, owner) = ready.recv().unwrap_or((0, 0));
        let host_events = events.clone();
        let host = std::thread::spawn(move || {
            let system = Rc::new(WindowsClipboard { owner, started: Instant::now(), events: host_events, messages, config_path: start.config_path, places: start.places, panel: RefCell::new(None), editor: RefCell::new(None), thumb: RefCell::new(None), is_thumb_ready: Cell::new(false), frame: RefCell::new(None), windows: WindowsWorkspaceWindows::default() });
            let mut host = ClipboardHost::new(system.clone(), start.settings, &start.folder, std::env::temp_dir().join("Haribol").join("clipboard"));
            loop {
                match receiver.recv_timeout(Duration::from_millis(host.next_tick())) {
                    Ok(ClipboardEvent::Stop) | Err(mpsc::RecvTimeoutError::Disconnected) => break,
                    Ok(event) => {
                        // A window that is gone or broken is dropped here, so the next use makes a new one.
                        match &event {
                            ClipboardEvent::PanelFailed(_) => drop(system.panel.take()),
                            ClipboardEvent::EditorClosed | ClipboardEvent::EditorFailed(_) => drop(system.editor.take()),
                            ClipboardEvent::ThumbFailed(_) => drop(system.thumb.take()),
                            ClipboardEvent::ThumbReady => system.is_thumb_ready.set(true),
                            _ => {}
                        }
                        host.on_event(event);
                    }
                    Err(mpsc::RecvTimeoutError::Timeout) => {}
                }
                host.tick();
            }
            host.on_event(ClipboardEvent::Stop);
        });
        WindowsClipboardHistory { events, listener: (thread_id, Some(listener)), host: Some(host) }
    }

    /// Gives the host events from another thread.
    pub fn sender(&self) -> mpsc::Sender<ClipboardEvent> {
        self.events.clone()
    }
}

impl Drop for WindowsClipboardHistory {
    fn drop(&mut self) {
        let _ = self.events.send(ClipboardEvent::Stop);
        if let Some(host) = self.host.take() {
            let _ = host.join();
        }
        unsafe { PostThreadMessageW(self.listener.0, WM_QUIT, 0, 0) };
        if let Some(listener) = self.listener.1.take() {
            let _ = listener.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_list_of_files_has_the_form_of_windows() {
        let bytes = drop_files(&["C:\\a", "Ж"]);
        assert_eq!(bytes.len(), 20 + (5 + 2 + 1) * 2);
        assert_eq!((bytes[0], bytes[16], &bytes[20..22], &bytes[bytes.len() - 6..]), (20, 1, &[b'C', 0][..], &[0x16, 0x04, 0, 0, 0, 0][..]));
    }

    #[test]
    fn the_program_of_no_window_is_empty() {
        assert_eq!(program_of(0), Source::default());
    }
}
