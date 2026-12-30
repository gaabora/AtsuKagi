//! The clipboard history at work: it records copies, takes screenshots, answers the page of the panel and saves the files. It follows `plugins/Clipboard.ahk`.
//! The backend runs one `ClipboardHost` on its own thread, because a large picture needs time, and gives it each `ClipboardEvent`. All calls of the system are in the trait `ClipboardSystem`.

use crate::action_text::Param;
use crate::actions::{Action, Module};
use crate::clipboard::{is_true, kind_of, place_for, AfterScreenshot, ClipboardSettings, ClipboardStore, Password, PictureInfo, Source};
use crate::clipboard_files::{read_list, state_of, write_list, write_whole, FileState, PictureCopies, PictureFolder, Protection};
use crate::clipboard_views::{editor_number, editor_place, editor_result, frame_message, is_inside, monitor_at, thumb_commands, thumb_place, thumb_remaining, Frame, ResultUse, THUMB_TICK_MS};
use crate::json::{object, Json};
use crate::png::{base64, from_base64};
use crate::sensitive_text;
use crate::{Rect, WindowId};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::rc::Rc;

const SAVE_DELAY_MS: u64 = 1500;
const CLEANUP_MS: u64 = 60_000;
/// A copy of Haribol itself comes back as a clipboard event within this time.
const OWN_WRITE_MS: u64 = 2000;
/// After a paste the panel that stays open takes the focus again.
const REFOCUS_MS: u64 = 120;
/// After a copy the page shows a check this long, then the panel closes, unless the user keeps it open.
const COPIED_CLOSE_MS: u64 = 600;

const EDIT_CHECK_MS: u64 = 2000;
/// A longer text is not recorded. It counts UTF-16 units.
const MAX_TEXT: usize = 200_000;
/// These messages of the page read or change a secret, so they need the password when one is set.
const SECRET_MESSAGES: [&str; 7] = ["paste", "copy", "reveal", "image", "open", "saveAs", "edit"];
/// The id of `ask_path` for the result of the screenshot editor. An entry never has this id.
const EDITOR_SAVE: &str = "editor";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScreenArea {
    Region,
    Window,
    Monitor,
}

/// What the clipboard has now.
#[derive(Clone, Debug, PartialEq)]
pub enum Content {
    /// Nothing that can be recorded, or a copy that its program marked as private.
    Nothing,
    Text(String),
    /// One path in each line.
    Files(String),
    /// Other data, for example a picture.
    Other,
}

/// A PNG file with its size and its hash.
#[derive(Clone, Debug, PartialEq)]
pub struct Picture {
    pub bytes: Vec<u8>,
    pub info: PictureInfo,
}

/// The clipboard, the panel and the programs of the system.
pub trait ClipboardSystem {
    /// Seconds since 1970, UTC.
    fn now(&self) -> i64;
    /// Milliseconds that only grow.
    fn ticks(&self) -> u64;
    /// The local time for the name of a file, as `2026-12-27 14-05-09`.
    fn time_name(&self) -> String;
    fn content(&self) -> Content;
    /// The program that copied, else the program of the active window.
    fn source(&self) -> Source;
    fn active_source(&self) -> Source;
    fn picture(&self) -> Option<Picture>;
    fn picture_of(&self, bytes: Vec<u8>) -> Option<Picture>;
    /// Takes the picture of all monitors now and keeps it in memory, in the place of the one before. The answer says what is on that picture.
    fn capture(&self) -> Option<Frame>;
    /// A rectangle of the kept picture, in screen places.
    fn frame_part(&self, part: Rect) -> Option<Picture>;
    /// Forgets the kept picture.
    fn drop_frame(&self);
    /// Lets the user select a region of the kept picture with the mouse: a click takes the window or the monitor under the pointer, a drag takes a free rectangle. The answer comes as `ClipboardEvent::RegionChosen`, also when the user gives up.
    fn select_region(&self, frame: &Frame) -> Result<(), String>;
    fn write_text(&self, text: &str) -> Result<(), String>;
    fn write_files(&self, paths: &[&str]) -> Result<(), String>;
    fn write_picture(&self, bytes: &[u8]) -> Result<(), String>;
    /// A smaller picture as an address for the page. Empty for a damaged picture.
    fn preview(&self, bytes: &[u8]) -> String;
    /// Gives this window the focus and sends the paste key. False when the window does not become active.
    fn paste_into(&self, window: WindowId) -> bool;
    /// Opens a file with a program, or with the default program of the system.
    fn open(&self, program: Option<&str>, path: &Path) -> Result<(), String>;
    /// Asks for the place of a new file. The answer comes as `ClipboardEvent::SavePath` with this id.
    fn ask_path(&self, name: &str, id: &str);
    /// Shows a menu at the pointer. The answer comes as `ClipboardEvent::MenuChoice` with this id.
    fn show_menu(&self, lines: Vec<String>, id: &str);
    /// The icon of a program as an address for the page.
    fn icon(&self, program: &str) -> Option<String>;
    fn tell(&self, text: &str);
    /// Opens the page of the clipboard in the settings window.
    fn show_settings(&self);
    /// A line for the log, without the content of the clipboard.
    fn log(&self, text: &str);
    fn save_setting(&self, name: &str, value: &str) -> Result<(), String>;
    /// The active window, when it is not the panel.
    fn window_behind(&self) -> Option<WindowId>;
    fn pointer(&self) -> (i32, i32);
    /// The work area of the monitor at this point, and the scale of the screen.
    fn work_area(&self, point: (i32, i32)) -> (Rect, f64);
    /// Shows the panel here with the focus in its page. The first call makes the window.
    fn show_panel(&self, place: Rect);
    /// Hides the panel. A panel that has the focus gives it to this window.
    fn hide_panel(&self, focus: Option<WindowId>);
    fn focus_panel(&self);
    fn post(&self, message: &Json);
    /// Shows the window of the screenshot editor with the focus. The first call makes the window at this place; after that the window keeps the place of the user.
    fn show_editor(&self, place: Rect);
    /// Closes the window of the screenshot editor, and its page forgets the picture.
    fn close_editor(&self);
    fn post_editor(&self, message: &Json);
    /// Shows the small preview here, above the other windows and without the focus. The first call makes the window; it shows when its page is ready, and `ClipboardEvent::ThumbReady` tells it.
    fn show_thumb(&self, place: Rect);
    /// Hides the small preview. It is off the screen when this returns, so a screenshot does not have it.
    fn hide_thumb(&self);
    fn post_thumb(&self, message: &Json);
    fn protection(&self) -> &dyn Protection;
}

#[derive(Clone, Debug, PartialEq)]
pub enum ClipboardEvent {
    /// The clipboard has a new content.
    Changed,
    TogglePanel,
    ToggleRecording,
    Screenshot(ScreenArea),
    /// The region that the user selected for a screenshot, in screen places. None: the user gave up.
    RegionChosen(Option<Rect>),
    Settings(Box<ClipboardSettings>),
    /// A message of the page as JSON text.
    Message(String),
    /// The panel lost the focus and did not get it back at once.
    Left,
    /// The panel cannot work. The text says why.
    PanelFailed(String),
    MenuChoice(String, usize),
    SavePath(String, PathBuf),
    /// A message of the page of the screenshot editor as JSON text.
    EditorMessage(String),
    /// The user closed the window of the screenshot editor.
    EditorClosed,
    /// The screenshot editor cannot work. The text says why.
    EditorFailed(String),
    /// The page of the small preview runs.
    ThumbReady,
    /// A message of the page of the small preview as JSON text.
    ThumbMessage(String),
    /// The small preview cannot work. The text says why.
    ThumbFailed(String),
    /// The program ends. The host saves its files.
    Stop,
}

/// A list file and what this run knows about it. The first file has the normal entries, the second the secret entries.
struct ListFile {
    path: PathBuf,
    is_unsaved: bool,
    /// The file could not be read, or another program wrote it: this run does not replace it.
    is_blocked: bool,
    /// The file after the last read or write of this run.
    seen: FileState,
}

/// The small preview that shows now.
struct Thumb {
    /// The entry of the screenshot.
    id: String,
    place: Rect,
    remaining_ms: i64,
    /// The next look at the pointer.
    tick_at: u64,
}

pub struct ClipboardHost {
    system: Rc<dyn ClipboardSystem>,
    settings: ClipboardSettings,
    store: ClipboardStore,
    lists: [ListFile; 2],
    pictures: PictureFolder,
    copies: PictureCopies,
    is_open: bool,
    /// The panel stays when another window gets the focus. This is not saved.
    keeps_open: bool,
    anchor: (i32, i32),
    /// The window that was active before the panel. A paste goes there.
    target: Option<WindowId>,
    sent_icons: HashSet<String>,
    /// The content of the last own write, and the time until its event is not a new copy.
    own: Option<(String, u64)>,
    /// A region selection runs. This program was active when it started.
    region: Option<Source>,
    unlocked_until: u64,
    wrong_count: u32,
    retry_at: u64,
    save_at: Option<u64>,
    cleanup_at: u64,
    edit_at: Option<u64>,
    refocus_at: Option<u64>,
    /// The panel closes at this time after a copy.
    close_at: Option<u64>,
    /// The screenshot editor shows a secret picture, so its result is a secret too.
    is_editor_secret: bool,
    /// The result of the editor that waits for the place of its file.
    editor_result: Option<Vec<u8>>,
    thumb: Option<Thumb>,
    kept: Option<Kept>,
}

/// The picture of all monitors behind the last screenshot. The system has its pixels, in memory only and never in a file: a full screen can show private things that the user left out of the screenshot. It goes away after `ScreenshotFrameMinutes`, at the next screenshot, and when its entry is gone. While it is here, the editor can change the part of the screen.
struct Kept {
    frame: Frame,
    /// The part that the screenshot took.
    chosen: Rect,
    /// The entry of the screenshot. None while the user selects the region.
    id: Option<String>,
    drop_at: u64,
}

impl ClipboardHost {
    /// `folder` has the two list files and the folder of the pictures, `copies` is the folder for the copies for editors.
    pub fn new(system: Rc<dyn ClipboardSystem>, settings: ClipboardSettings, folder: &Path, copies: PathBuf) -> ClipboardHost {
        let list = |name: &str| ListFile { path: folder.join(name), is_unsaved: false, is_blocked: false, seen: None };
        let mut host = ClipboardHost {
            settings,
            store: ClipboardStore::default(),
            lists: [list("clipboard-history.json"), list("clipboard-secrets.json")],
            pictures: PictureFolder::new(folder.join("clipboard-images")),
            copies: PictureCopies::new(copies),
            is_open: false,
            keeps_open: false,
            anchor: (0, 0),
            target: None,
            sent_icons: HashSet::new(),
            own: None,
            region: None,
            kept: None,
            unlocked_until: 0,
            wrong_count: 0,
            retry_at: 0,
            save_at: None,
            cleanup_at: system.ticks() + CLEANUP_MS,
            edit_at: None,
            refocus_at: None,
            close_at: None,
            is_editor_secret: false,
            editor_result: None,
            thumb: None,
            system,
        };
        host.copies.clean();
        host.load(0);
        host.load(1);
        let pictures = &mut host.pictures;
        // An entry without its picture file is of no use.
        host.store.clips.retain(|clip| clip.picture.as_ref().is_none_or(|picture| pictures.know(&picture.hash)));
        if host.trim() + host.expire() > 0 {
            host.save_soon();
        }
        host
    }

    fn load(&mut self, number: usize) {
        let list = &mut self.lists[number];
        list.seen = state_of(&list.path);
        match read_list(&list.path, self.system.protection()) {
            Ok(content) => self.store.load(&content.unwrap_or(Json::Null), number == 1),
            Err(problem) => {
                // The file gets another name, so the next save does not destroy it.
                let mut aside = list.path.as_os_str().to_owned();
                aside.push(format!(".unreadable-{}", self.system.time_name().replace(['-', ' '], "")));
                let is_moved = std::fs::rename(&list.path, &aside).is_ok();
                list.is_blocked = !is_moved;
                list.seen = None;
                self.system.log(&format!("{problem}. {}", if is_moved { format!("It has the name {} now", aside.to_string_lossy()) } else { "It is not replaced in this run".to_string() }));
                self.system.tell("A file of the clipboard history could not be read. The log has the details.");
            }
        }
    }

    pub fn on_event(&mut self, event: ClipboardEvent) {
        match event {
            ClipboardEvent::Changed => self.on_change(),
            ClipboardEvent::TogglePanel if self.is_open => self.close(true),
            ClipboardEvent::TogglePanel => self.open(""),
            ClipboardEvent::ToggleRecording => {
                self.set_setting("Paused", if self.settings.is_paused { "0" } else { "1" });
                self.system.tell(if self.settings.is_paused { "Clipboard recording is paused" } else { "Clipboard recording is on" });
            }
            ClipboardEvent::Screenshot(area) => self.take_screenshot(area),
            ClipboardEvent::RegionChosen(part) => {
                if let Some(source) = self.region.take() {
                    match (part, self.kept.take()) {
                        (Some(part), Some(kept)) => self.finish_screenshot(kept.frame, part, source),
                        _ => self.drop_frame(),
                    }
                }
            }
            ClipboardEvent::Settings(settings) => {
                self.use_settings(*settings);
                self.check_frame();
            }
            ClipboardEvent::Message(text) => {
                if let Ok(message) = Json::parse(&text) {
                    self.on_message(&message);
                }
            }
            ClipboardEvent::Left if !self.keeps_open => self.close(false),
            ClipboardEvent::Left => {}
            ClipboardEvent::PanelFailed(problem) => {
                self.is_open = false;
                self.sent_icons.clear();
                self.system.log(&problem);
                self.system.tell(&format!("The clipboard panel does not work: {problem}"));
            }
            ClipboardEvent::MenuChoice(id, line) => self.on_menu(&id, line),
            ClipboardEvent::SavePath(id, path) => {
                let has_ending = path.extension().is_some_and(|extension| extension.eq_ignore_ascii_case("png"));
                let path = if has_ending { path } else { PathBuf::from(format!("{}.png", path.display())) };
                let is_of_editor = id == EDITOR_SAVE;
                let bytes = if is_of_editor { self.editor_result.take().ok_or("the editor has no result".to_string()) } else { self.picture_bytes(&id) };
                match bytes.and_then(|bytes| write_whole(&path, &bytes)) {
                    Ok(()) if is_of_editor => self.tell_editor("Saved"),
                    Ok(()) => {}
                    Err(problem) => self.warn("The picture could not be saved", &problem),
                }
            }
            ClipboardEvent::EditorMessage(text) => self.on_editor_message(&text),
            ClipboardEvent::EditorClosed => self.forget_editor(),
            ClipboardEvent::EditorFailed(problem) => {
                self.forget_editor();
                self.warn("The screenshot editor does not work", &problem);
            }
            ClipboardEvent::ThumbReady => {
                // The time starts when the user can see the preview.
                let seconds = self.settings.thumb_seconds;
                if let Some(thumb) = &mut self.thumb {
                    thumb.remaining_ms = seconds as i64 * 1000;
                    self.system.show_thumb(thumb.place);
                }
            }
            ClipboardEvent::ThumbMessage(text) => {
                if let Ok(message) = Json::parse(&text) {
                    if message.text_of("type") == "command" {
                        self.on_thumb_command(message.text_of("id"));
                    }
                }
            }
            ClipboardEvent::ThumbFailed(problem) => {
                self.thumb = None;
                self.warn("The small preview of a screenshot does not work", &problem);
            }
            ClipboardEvent::Stop => {
                // The next run does not know the deletes that the user can still take back, so their pictures go now.
                self.store.removed.clear();
                self.save();
            }
        }
    }

    /// Milliseconds until `tick` has work again.
    pub fn next_tick(&self) -> u64 {
        let frame_at = self.kept.as_ref().filter(|kept| kept.id.is_some()).map(|kept| kept.drop_at);
        [Some(self.cleanup_at), self.save_at, self.edit_at, self.refocus_at, self.close_at, frame_at, self.thumb.as_ref().map(|thumb| thumb.tick_at)].into_iter().flatten().min().unwrap_or(0).saturating_sub(self.system.ticks())
    }

    /// Does the work whose time came.
    pub fn tick(&mut self) {
        let now = self.system.ticks();
        let is_due = |time: Option<u64>| time.is_some_and(|time| time <= now);
        if is_due(self.close_at) {
            self.close_at = None;
            if !self.keeps_open {
                self.close(true);
            }
        }
        if is_due(self.refocus_at) {
            self.refocus_at = None;
            if self.is_open {
                self.system.focus_panel();
            }
        }
        if is_due(self.edit_at) {
            for (bytes, is_secret) in self.copies.take_changed() {
                if let Some(picture) = self.system.picture_of(bytes) {
                    self.add_picture(&picture, "Edited picture", Source::default(), if is_secret { "manual" } else { "" });
                }
            }
            self.edit_at = self.copies.is_watching().then_some(now + EDIT_CHECK_MS);
        }
        if let Some(thumb) = self.thumb.as_mut().filter(|thumb| thumb.tick_at <= now) {
            thumb.remaining_ms = thumb_remaining(thumb.remaining_ms, is_inside(thumb.place, self.system.pointer()));
            thumb.tick_at = now + THUMB_TICK_MS;
            if thumb.remaining_ms <= 0 {
                self.hide_thumb();
            }
        }
        if self.kept.as_ref().is_some_and(|kept| kept.id.is_some() && kept.drop_at <= now) {
            self.drop_frame();
        }
        if self.cleanup_at <= now {
            self.cleanup_at = now + CLEANUP_MS;
            // A delete that is too old to take back: its pictures go with the next save.
            let is_forgotten = self.store.forget_old_deletes(self.system.now());
            if self.expire() > 0 || is_forgotten {
                self.changed();
            }
        }
        if is_due(self.save_at) {
            self.save();
        }
    }

    fn use_settings(&mut self, settings: ClipboardSettings) {
        if settings == self.settings {
            return;
        }
        let old = std::mem::replace(&mut self.settings, settings);
        if self.trim() + self.expire() > 0 {
            self.save_soon();
        }
        if old.encrypt_history != self.settings.encrypt_history {
            self.lists[0].is_unsaved = true;
            self.save();
        }
        if self.is_open && (old.opens_at_mouse, old.has_two_panes) != (self.settings.opens_at_mouse, self.settings.has_two_panes) {
            self.place();
        }
        self.post_state();
    }

    fn set_setting(&mut self, name: &str, value: &str) {
        if let Err(problem) = self.system.save_setting(name, value) {
            self.warn("The setting could not be saved", &problem);
            return;
        }
        let mut settings = self.settings.clone();
        match name {
            "Paused" => settings.is_paused = value == "1",
            "TwoPanes" => settings.has_two_panes = value == "1",
            _ => settings.opens_at_mouse = value == "mouse",
        }
        self.use_settings(settings);
    }

    fn open(&mut self, select: &str) {
        if let Some(window) = self.system.window_behind() {
            self.target = Some(window);
        }
        self.anchor = self.system.pointer();
        self.close_at = None;
        self.is_open = true;
        self.place();
        self.post_state();
        self.system.post(&object([("type", "show".into()), ("id", select.into())]));
    }

    fn place(&self) {
        let (area, scale) = self.system.work_area(self.anchor);
        self.system.show_panel(place_for(self.anchor, area, scale, self.settings.opens_at_mouse, self.settings.has_two_panes));
    }

    fn close(&mut self, returns_focus: bool) {
        if self.is_open {
            self.is_open = false;
            self.system.hide_panel(self.target.filter(|_| returns_focus));
            self.system.post(&object([("type", "hide".into())]));
        }
    }

    /// The clipboard event with this content comes from Haribol: it is not a new copy.
    fn note_own(&mut self, content: &str) {
        self.own = Some((content.to_string(), self.system.ticks() + OWN_WRITE_MS));
    }

    fn is_own(&mut self, content: &str) -> bool {
        let is_own = self.own.as_ref().is_some_and(|(own, until)| own == content && self.system.ticks() < *until);
        if is_own {
            self.own = None;
        }
        is_own
    }

    fn is_excluded(&self, source: &Source) -> bool {
        self.settings.excluded_programs.contains(&source.name.to_lowercase())
    }

    fn on_change(&mut self) {
        if self.settings.is_paused {
            return;
        }
        let (kind, text) = match self.system.content() {
            Content::Nothing => return,
            Content::Other => return self.on_picture(),
            Content::Files(text) => ("file", text),
            Content::Text(text) => (kind_of(&text), text),
        };
        if text.trim_matches([' ', '\t', '\r', '\n']).is_empty() || text.encode_utf16().count() > MAX_TEXT || self.is_own(&text) {
            return;
        }
        let source = self.system.source();
        if self.is_excluded(&source) {
            return;
        }
        let secret = if kind != "file" && self.settings.detect_secrets { sensitive_text::kind_of(&text).unwrap_or_default() } else { "" };
        self.store.add(kind, &text, source, self.system.now(), secret, None);
        self.trim();
        self.changed();
    }

    fn on_picture(&mut self) {
        if self.settings.image_limit == 0 {
            return;
        }
        let source = self.system.source();
        if self.is_excluded(&source) {
            return;
        }
        let Some(picture) = self.system.picture() else { return };
        if !self.is_own(&picture.info.hash) {
            self.add_picture(&picture, "Picture", source, "");
        }
    }

    fn take_screenshot(&mut self, area: ScreenArea) {
        // The preview of the screenshot before must not be in the new one.
        self.hide_thumb();
        // A hotkey does nothing while the user selects a region.
        if self.region.is_some() {
            return;
        }
        let source = self.system.active_source();
        // The picture of the screen is taken now, before a selection starts, so the moment is not lost.
        self.kept = None;
        let Some(frame) = self.system.capture() else {
            self.system.tell("The screenshot did not work");
            return;
        };
        let part = match area {
            ScreenArea::Region => {
                match self.system.select_region(&frame) {
                    Ok(()) => {
                        self.region = Some(source);
                        self.kept = Some(Kept { chosen: frame.bounds, frame, id: None, drop_at: u64::MAX });
                    }
                    Err(problem) => {
                        self.drop_frame();
                        self.warn("The screenshot did not work", &problem);
                    }
                }
                return;
            }
            ScreenArea::Window => frame.active,
            ScreenArea::Monitor => monitor_at(&frame.parts, frame.pointer),
        };
        match part {
            Some(part) => self.finish_screenshot(frame, part, source),
            None => {
                self.drop_frame();
                self.system.tell("The screenshot did not work");
            }
        }
    }

    /// Cuts the screenshot from the picture of the screen, puts it on the clipboard and records it.
    fn finish_screenshot(&mut self, frame: Frame, part: Rect, source: Source) {
        let Some(picture) = self.system.frame_part(part) else {
            self.drop_frame();
            self.system.tell("The screenshot did not work");
            return;
        };
        self.note_own(&picture.info.hash);
        if let Err(problem) = self.system.write_picture(&picture.bytes) {
            self.warn("The screenshot is not on the clipboard", &problem);
        }
        self.on_screenshot(&picture, source, frame, part);
    }

    fn drop_frame(&mut self) {
        self.kept = None;
        self.system.drop_frame();
    }

    /// Forgets the picture of the screen when its entry is gone or the setting says to keep none.
    fn check_frame(&mut self) {
        let is_gone = |kept: &Kept| kept.id.as_ref().is_some_and(|id| self.settings.frame_minutes == 0 || self.store.find(id).is_none());
        if self.kept.as_ref().is_some_and(is_gone) {
            self.drop_frame();
        }
    }

    /// Records the screenshot and does what the settings say. `frame` is the picture of the screen that it came from.
    fn on_screenshot(&mut self, picture: &Picture, source: Source, frame: Frame, chosen: Rect) {
        let Some(id) = self.add_picture(picture, "Screenshot", source, "") else { return self.drop_frame() };
        if self.settings.frame_minutes == 0 {
            self.drop_frame();
        } else {
            self.kept = Some(Kept { frame, chosen, id: Some(id.clone()), drop_at: self.system.ticks() + self.settings.frame_minutes * 60_000 });
        }
        let folder = self.settings.screenshot_folder.clone();
        if !folder.is_empty() {
            let path = Path::new(&folder).join(format!("Screenshot {}.png", self.system.time_name()));
            let saved = std::fs::create_dir_all(&folder).map_err(|error| error.to_string()).and_then(|()| write_whole(&path, &picture.bytes));
            if let Err(problem) = saved {
                self.warn(&format!("The screenshot could not be saved to {folder}"), &problem);
            }
        }
        match self.settings.after_screenshot {
            AfterScreenshot::Thumbnail => self.show_thumb(&id, picture),
            AfterScreenshot::Menu => {
                let editors = self.settings.editors.iter().map(|(name, _)| format!("Open in {}", name.replace('&', "&&")));
                let rest = ["Open in the default program", "Save as...", "", "Show in the clipboard panel", "Delete"].map(str::to_string);
                self.system.show_menu(std::iter::once("Edit".to_string()).chain(editors).chain(rest).collect(), &id);
            }
            AfterScreenshot::Edit => self.edit_picture(&id),
            AfterScreenshot::Editor => self.open_picture(&id, 1),
            AfterScreenshot::Panel if !self.is_open => self.open(&id),
            _ => {}
        }
    }

    /// The first line is "Edit", then come the editors and the rest.
    fn on_menu(&mut self, id: &str, line: usize) {
        let Some(line) = line.checked_sub(1) else { return self.edit_picture(id) };
        match line.checked_sub(self.settings.editors.len()) {
            None => self.open_picture(id, line + 1),
            Some(0) => self.open_picture(id, 0),
            Some(1) => self.save_picture_as(id),
            Some(3) => self.open(id),
            Some(4) => self.remove(&[id.into()]),
            _ => {}
        }
    }

    /// The small preview of a new screenshot in a corner of the monitor with the pointer. It takes no focus.
    fn show_thumb(&mut self, id: &str, picture: &Picture) {
        let commands = thumb_commands(&self.settings.thumb_commands, &self.settings.editors);
        let (area, scale) = self.system.work_area(self.system.pointer());
        let place = thumb_place(area, scale, self.settings.thumb_corner, (picture.info.width, picture.info.height), commands.len());
        let lines: Vec<Json> = commands.iter().map(|(id, label)| object([("id", id.as_str().into()), ("label", label.as_str().into())])).collect();
        self.system.show_thumb(place);
        self.system.post_thumb(&object([("type", "show".into()), ("url", self.system.preview(&picture.bytes).into()), ("commands", lines.into())]));
        self.thumb = Some(Thumb { id: id.to_string(), place, remaining_ms: self.settings.thumb_seconds as i64 * 1000, tick_at: self.system.ticks() + THUMB_TICK_MS });
    }

    fn hide_thumb(&mut self) {
        if self.thumb.take().is_some() {
            self.system.hide_thumb();
            self.system.post_thumb(&object([("type", "hide".into())]));
        }
    }

    /// A button of the small preview. A click on its picture is "edit".
    fn on_thumb_command(&mut self, command: &str) {
        let Some(thumb) = &self.thumb else { return };
        let id = thumb.id.clone();
        self.hide_thumb();
        if self.store.find(&id).is_none() {
            return;
        }
        match command {
            "edit" => self.edit_picture(&id),
            "copy" => {
                self.write(&id, "");
            }
            "saveAs" => self.save_picture_as(&id),
            "panel" => self.open(&id),
            "delete" => self.remove(&[id.as_str().into()]),
            other => {
                if let Some(number) = editor_number(other) {
                    self.open_picture(&id, number);
                }
            }
        }
    }

    /// Opens the picture of the entry in the screenshot editor. A secret picture needs the password first: then the panel opens and asks for it.
    fn edit_picture(&mut self, id: &str) {
        let Some(clip) = self.store.find(id).filter(|clip| clip.picture.is_some()) else { return };
        let is_secret = clip.is_secret();
        if is_secret && !self.is_unlocked() {
            return self.open(id);
        }
        match self.picture_bytes(id) {
            Ok(bytes) => {
                self.is_editor_secret = is_secret;
                self.editor_result = None;
                let (area, scale) = self.system.work_area(self.system.pointer());
                self.system.show_editor(editor_place(area, scale));
                let address = |bytes: &[u8]| Json::from(format!("data:image/png;base64,{}", base64(bytes)));
                // With the picture of the screen behind the screenshot the page gets all of it, and the screenshot is its crop.
                let full = self.kept.as_ref().filter(|kept| kept.id.as_deref() == Some(id)).and_then(|kept| Some((self.system.frame_part(kept.frame.bounds)?, frame_message(&kept.frame, kept.chosen))));
                // The page keeps its shapes when the same entry comes again.
                self.system.post_editor(&match full {
                    Some((screen, frame)) => object([("type", "picture".into()), ("id", id.into()), ("url", address(&screen.bytes)), ("frame", frame)]),
                    None => object([("type", "picture".into()), ("id", id.into()), ("url", address(&bytes))]),
                });
            }
            Err(problem) => self.warn("The picture could not be opened in the screenshot editor", &problem),
        }
    }

    fn on_editor_message(&mut self, text: &str) {
        match Json::parse(text) {
            // The result is a text and no object, so a large picture costs less time in the page.
            Ok(Json::Text(result)) => {
                if let Some((result_use, encoded)) = editor_result(&result) {
                    self.on_editor_result(result_use, encoded);
                }
            }
            Ok(message) if message.text_of("type") == "close" => {
                self.forget_editor();
                self.system.close_editor();
            }
            _ => {}
        }
    }

    /// `Done` and `Copy` store the result as a new entry and put it on the clipboard; the entry of the first picture stays. `SaveAs` writes a file.
    fn on_editor_result(&mut self, result_use: ResultUse, encoded: &str) {
        let Some(picture) = from_base64(encoded).and_then(|bytes| self.system.picture_of(bytes)) else { return self.tell_editor("The result could not be read") };
        if result_use == ResultUse::SaveAs {
            self.system.ask_path(&format!("Picture {}.png", self.system.time_name()), EDITOR_SAVE);
            self.editor_result = Some(picture.bytes);
            return;
        }
        if self.add_picture(&picture, "Edited picture", Source::default(), if self.is_editor_secret { "manual" } else { "" }).is_none() {
            return;
        }
        self.note_own(&picture.info.hash);
        let written = self.system.write_picture(&picture.bytes);
        if let Err(problem) = &written {
            self.own = None;
            self.system.log(&format!("The result of the editor is not on the clipboard: {problem}"));
        }
        if result_use == ResultUse::Done {
            self.forget_editor();
            self.system.close_editor();
        } else {
            self.tell_editor(if written.is_ok() { "Copied. The result is also in the clipboard history" } else { "The result is in the clipboard history, but the clipboard is busy" });
        }
    }

    /// A short text in the status line of the editor page.
    fn tell_editor(&self, text: &str) {
        self.system.post_editor(&object([("type", "notice".into()), ("text", text.into())]));
    }

    /// The window of the editor is gone, or goes now.
    fn forget_editor(&mut self) {
        self.is_editor_secret = false;
        self.editor_result = None;
    }

    fn picture_bytes(&self, id: &str) -> Result<Vec<u8>, String> {
        let picture = self.store.find(id).and_then(|clip| clip.picture.as_ref()).ok_or("the picture is not in the history")?;
        self.pictures.read(&picture.hash, self.system.protection())
    }

    /// Opens a copy of the picture. The first editor has the number 1; 0 is the default program.
    fn open_picture(&mut self, id: &str, editor: usize) {
        let program = editor.checked_sub(1).and_then(|place| self.settings.editors.get(place)).map(|(_, program)| program.clone());
        let is_secret = self.store.find(id).is_some_and(|clip| clip.is_secret());
        let name = format!("Clipboard {}", self.system.time_name());
        let opened = self.picture_bytes(id).and_then(|bytes| self.copies.add(&bytes, &name, is_secret)).and_then(|path| self.system.open(program.as_deref(), &path));
        match opened {
            Ok(()) => self.edit_at = Some(self.system.ticks() + EDIT_CHECK_MS),
            Err(problem) => self.warn("The picture could not be opened. Check the setting ImageEditors", &problem),
        }
    }

    fn save_picture_as(&self, id: &str) {
        self.system.ask_path(&format!("Picture {}.png", self.system.time_name()), id);
    }

    /// Records a picture and answers its id. None when the file could not be written.
    fn add_picture(&mut self, picture: &Picture, caption: &str, source: Source, secret: &str) -> Option<String> {
        let info = &picture.info;
        if let Err(problem) = self.pictures.save(&info.hash, &picture.bytes, !secret.is_empty() || self.settings.encrypt_history, self.system.protection()) {
            self.warn("The picture could not be saved in the history", &problem);
            return None;
        }
        let id = self.store.add("image", &format!("{caption} {} x {}", info.width, info.height), source, self.system.now(), secret, Some(info.clone()));
        self.trim();
        self.changed();
        Some(id)
    }

    fn warn(&self, text: &str, problem: &str) {
        self.system.log(&format!("{text}: {problem}"));
        self.system.tell(text);
    }

    fn trim(&mut self) -> usize {
        self.store.trim(self.settings.history_limit, None) + self.store.trim(self.settings.image_limit.max(1), Some("image"))
    }

    fn expire(&mut self) -> usize {
        self.settings.secret_keep.map_or(0, |seconds| self.store.expire(self.system.now(), seconds))
    }

    /// Both files: a change of one entry can move another one out of the other file.
    fn save_soon(&mut self) {
        self.lists.iter_mut().for_each(|list| list.is_unsaved = true);
        self.save_at = Some(self.system.ticks() + SAVE_DELAY_MS);
    }

    fn changed(&mut self) {
        self.check_frame();
        self.save_soon();
        self.post_state();
    }

    fn save(&mut self) {
        self.save_at = None;
        for number in 0..2 {
            let is_secret = number == 1;
            let list = &mut self.lists[number];
            if !list.is_unsaved || list.is_blocked {
                continue;
            }
            list.is_unsaved = false;
            // The first secret makes the file of the secrets.
            if is_secret && !list.path.exists() && !self.store.has_secrets() && self.store.password.is_none() {
                continue;
            }
            // The AutoHotkey version of Haribol uses the same files. When it runs too, its entries must not be lost.
            if state_of(&list.path) != list.seen {
                list.is_blocked = true;
                self.system.log(&format!("Another program changed {}, so this run does not write it", list.path.display()));
                self.system.tell("Another program changed the clipboard history. New entries are not saved until Haribol starts again.");
                continue;
            }
            match write_list(&list.path, &self.store.content(is_secret), is_secret || self.settings.encrypt_history, self.system.protection()) {
                Ok(()) => list.seen = state_of(&list.path),
                Err(problem) => {
                    // The next change tries again.
                    list.is_unsaved = true;
                    self.system.log(&problem);
                }
            }
        }
        // The pictures belong to the lists on the disk, so they stay when a list was not written.
        if self.lists.iter().any(|list| list.is_blocked || list.is_unsaved) {
            return;
        }
        let mut wanted = self.store.pictures();
        if self.settings.encrypt_history {
            wanted.values_mut().for_each(|is_protected| *is_protected = true);
        }
        if let Err(problem) = self.pictures.sync(&wanted, self.system.protection()) {
            self.system.log(&problem);
        }
    }

    fn is_unlocked(&self) -> bool {
        self.store.password.is_none() || self.system.ticks() < self.unlocked_until
    }

    /// The entries for the page.
    fn post_state(&mut self) {
        if !self.is_open {
            return;
        }
        let settings = &self.settings;
        let flag = |value: bool| Json::from(i32::from(value));
        let page_settings = object([
            ("openAt", if settings.opens_at_mouse { "mouse" } else { "edge" }.into()),
            ("twoPanes", flag(settings.has_two_panes)),
            ("paused", flag(settings.is_paused)),
            ("keepOpen", flag(self.keeps_open)),
            ("hasPassword", flag(self.store.password.is_some())),
            ("unlocked", flag(self.is_unlocked())),
            ("editors", settings.editors.iter().map(|(name, _)| name.as_str().into()).collect::<Vec<Json>>().into()),
        ]);
        let clips: Vec<Json> = self.store.clips.iter().map(|clip| clip.for_page()).collect();
        // The last delete that the user can take back: its number and how many entries. The number 0: there is none.
        let (number, count) = self.store.removed.last().map_or((0, 0), |removal| (removal.number, removal.clips.len()));
        let undo = object([("number", number.into()), ("count", (count as u64).into())]);
        self.system.post(&object([("type", "state".into()), ("clips", clips.into()), ("groups", self.store.groups.clone().into()), ("settings", page_settings), ("undo", undo)]));
        // The page keeps the icons, so each program costs time only once.
        for clip in &self.store.clips {
            let program = &clip.source.path;
            if !program.is_empty() && self.sent_icons.insert(program.clone()) {
                if let Some(address) = self.system.icon(program) {
                    self.system.post(&object([("type", "icon".into()), ("program", program.as_str().into()), ("url", address.into())]));
                }
            }
        }
    }

    fn on_message(&mut self, message: &Json) {
        let (kind, id) = (message.text_of("type"), message.text_of("id"));
        let clip = self.store.find(id).cloned();
        let fields = message.get("fields");
        let changes_secret = kind == "update" && fields.is_some_and(|fields| fields.get("text").is_some() || fields.get("secret").is_some());
        // With a password, a secret opens only after the page sends the password ("unlock") and repeats the message.
        if clip.as_ref().is_some_and(|clip| clip.is_secret()) && (SECRET_MESSAGES.contains(&kind) || changes_secret) && !self.is_unlocked() {
            self.system.post(&object([("type", "locked".into()), ("then", message.clone()), ("wrong", 0.into())]));
            return;
        }
        match (kind, clip) {
            ("close", _) => self.close(true),
            ("paste", Some(_)) => self.paste(id, message.text_of("text")),
            ("copy", Some(_)) => self.copy(id),
            ("image", Some(clip)) if clip.picture.is_some() => {
                let address = self.picture_bytes(id).map(|bytes| self.system.preview(&bytes)).unwrap_or_default();
                self.system.post(&object([("type", "image".into()), ("id", id.into()), ("url", address.into())]));
            }
            ("open", Some(clip)) if clip.picture.is_some() => {
                self.close(false);
                self.open_picture(id, message.number_of("editor").unwrap_or(0.0) as usize);
            }
            ("saveAs", Some(clip)) if clip.picture.is_some() => {
                self.close(false);
                self.save_picture_as(id);
            }
            ("edit", Some(clip)) if clip.picture.is_some() => {
                self.close(false);
                self.edit_picture(id);
            }
            ("reveal", Some(clip)) => self.system.post(&object([("type", "secret".into()), ("id", id.into()), ("text", clip.text.into())])),
            ("update", Some(_)) => {
                if let Some(fields @ Json::Object(_)) = fields {
                    self.store.change(id, fields);
                    self.changed();
                }
            }
            ("remove", _) => self.remove(message.get("ids").and_then(Json::list).unwrap_or_default()),
            ("clear", _) => {
                if self.store.clear_unprotected(self.system.now()) > 0 {
                    self.changed();
                }
            }
            ("undo", _) => self.undo(),
            ("groups", _) => {
                if let Some(groups) = message.get("groups").and_then(Json::list) {
                    self.store.groups = groups.to_vec();
                    self.changed();
                }
            }
            ("setting", _) => {
                let value = message.get("value");
                match message.text_of("key") {
                    "OpenAt" => self.set_setting("OpenAt", if value.and_then(Json::text) == Some("mouse") { "mouse" } else { "edge" }),
                    name @ ("TwoPanes" | "Paused") => self.set_setting(name, if is_true(value) { "1" } else { "0" }),
                    _ => {}
                }
            }
            ("settings", _) => {
                self.close(false);
                self.system.show_settings();
            }
            ("keepOpen", _) => self.keeps_open = is_true(message.get("value")),
            ("unlock", _) => self.unlock(message.text_of("password"), message.get("then")),
            ("lock", _) => {
                self.unlocked_until = 0;
                self.post_state();
            }
            ("password", _) => self.set_password(message.text_of("current"), message.text_of("next")),
            _ => {}
        }
    }

    /// A delete of the user. The user can take it back (`undo`).
    fn remove(&mut self, ids: &[Json]) {
        if self.store.delete_where(self.system.now(), |clip| ids.iter().any(|id| id.text() == Some(&clip.id))) > 0 {
            self.changed();
        }
    }

    /// Takes the last delete of the user back. The cleanup of old secrets and the limits work at once, so the undo brings back nothing that they remove.
    fn undo(&mut self) {
        if self.store.undo(self.system.now()) > 0 {
            self.expire();
            self.trim();
            self.changed();
        }
    }

    /// Puts the entry on the clipboard, or the changed text of it. False when it did not work.
    fn write(&mut self, id: &str, text: &str) -> bool {
        self.write_entry(id, text).is_ok()
    }

    /// As write, with the problem.
    fn write_entry(&mut self, id: &str, text: &str) -> Result<(), String> {
        let Some(clip) = self.store.find(id).cloned() else { return Err("the entry is gone".to_string()) };
        let written = match &clip.picture {
            Some(picture) if text.is_empty() => {
                self.note_own(&picture.hash);
                self.picture_bytes(id).and_then(|bytes| self.system.write_picture(&bytes))
            }
            _ => {
                let content = if text.is_empty() { &clip.text } else { text };
                self.note_own(content);
                let paths: Vec<&str> = content.lines().filter(|path| !path.is_empty()).collect();
                if text.is_empty() && clip.kind == "file" && !paths.is_empty() { self.system.write_files(&paths) } else { self.system.write_text(content) }
            }
        };
        if let Err(problem) = &written {
            self.own = None;
            self.warn("The entry is not on the clipboard", problem);
        }
        written
    }

    /// "Copy" of the panel (the button, the menu, Ctrl+C): the page shows a check or a short problem. Then the panel closes, unless the user keeps it open, and the focus goes back to the window of the user, so Ctrl+V pastes there.
    fn copy(&mut self, id: &str) {
        match self.write_entry(id, "") {
            Ok(()) => {
                self.system.post(&object([("type", "copied".into()), ("id", id.into())]));
                if !self.keeps_open {
                    self.close_at = Some(self.system.ticks() + COPIED_CLOSE_MS);
                }
            }
            Err(problem) => self.system.post(&object([("type", "copyFailed".into()), ("id", id.into()), ("problem", problem.into())])),
        }
    }

    /// `text` is the changed text of "Paste as", or empty.
    fn paste(&mut self, id: &str, text: &str) {
        if !self.write(id, text) {
            return;
        }
        // First the paste, then the hide: only the active program may give the focus to another window.
        let is_pasted = self.target.is_some_and(|window| self.system.paste_into(window));
        if !self.keeps_open {
            self.close(false);
        }
        if !is_pasted {
            self.system.tell("The entry is on the clipboard. Paste it with Ctrl+V");
        } else if self.keeps_open {
            self.refocus_at = Some(self.system.ticks() + REFOCUS_MS);
        }
    }

    fn is_password(&self, password: &str) -> bool {
        let Some(saved) = &self.store.password else { return false };
        !password.is_empty() && self.hash_of(password, &saved.salt).is_ok_and(|hash| hash == saved.hash)
    }

    fn hash_of(&self, password: &str, salt: &str) -> Result<String, String> {
        self.system.protection().password_hash(password, &from_base64(salt).ok_or("the salt is not Base64")?).map(|hash| base64(&hash))
    }

    /// Checks the password. Each wrong one makes the wait before the next try longer, up to 30 seconds, and in this time also the right one is refused.
    fn try_password(&mut self, password: &str) -> bool {
        if self.system.ticks() < self.retry_at {
            return false;
        }
        if self.is_password(password) {
            (self.wrong_count, self.retry_at) = (0, 0);
            return true;
        }
        self.wrong_count += 1;
        self.retry_at = self.system.ticks() + (500 << self.wrong_count.min(6)).min(30_000);
        false
    }

    fn unlock(&mut self, password: &str, then: Option<&Json>) {
        let then = then.filter(|then| matches!(then, Json::Object(_)));
        if self.store.password.is_some() {
            if !self.try_password(password) {
                let wait = self.retry_at.saturating_sub(self.system.ticks());
                self.system.post(&object([("type", "locked".into()), ("then", then.cloned().unwrap_or("".into())), ("wrong", 1.into()), ("waitMs", wait.into())]));
                return;
            }
            self.unlocked_until = self.system.ticks() + self.settings.unlock_minutes * 60_000;
        }
        self.post_state();
        if let Some(then) = then.filter(|then| then.text_of("type") != "unlock") {
            self.on_message(then);
        }
    }

    /// Sets, changes or removes (`next` is empty) the password. A change needs the current password.
    fn set_password(&mut self, current: &str, next: &str) {
        let answer = |is_ok: bool| object([("type", "passwordResult".into()), ("ok", i32::from(is_ok).into())]);
        if self.store.password.is_some() && !self.try_password(current) {
            self.system.post(&answer(false));
            return;
        }
        let made = if next.is_empty() {
            Ok(None)
        } else {
            self.system.protection().salt().and_then(|salt| {
                let salt = base64(&salt);
                self.hash_of(next, &salt).map(|hash| Some(Password { salt, hash }))
            })
        };
        match made {
            Ok(password) => self.store.password = password,
            Err(problem) => {
                self.system.log(&problem);
                self.system.post(&answer(false));
                return;
            }
        }
        self.unlocked_until = self.system.ticks() + self.settings.unlock_minutes * 60_000;
        self.lists[1].is_unsaved = true;
        self.save();
        self.system.post(&answer(true));
        self.post_state();
    }
}

/// The three actions. The host does the work on its own thread.
pub struct ClipboardModule {
    pub send: Rc<dyn Fn(ClipboardEvent)>,
}

impl Module for ClipboardModule {
    fn id(&self) -> &'static str {
        "Clipboard"
    }

    fn actions(&self) -> Vec<Action> {
        let simple = |name: &'static str, description: &'static str, event: ClipboardEvent| {
            let send = self.send.clone();
            Action { name, description, params: Vec::new(), handler: Box::new(move |_| {
                send(event.clone());
                Ok(true)
            }) }
        };
        let send = self.send.clone();
        vec![
            simple("ToggleClipboardPanel", "Open or close the clipboard panel", ClipboardEvent::TogglePanel),
            simple("ToggleClipboardRecording", "Pause or continue clipboard recording", ClipboardEvent::ToggleRecording),
            Action {
                name: "TakeScreenshot",
                description: "Take a screenshot of a region, the active window or the monitor with the pointer. It goes to the clipboard and its history",
                params: vec![Param::optional("area", "region")],
                handler: Box::new(move |invocation| {
                    let area = match invocation.text("area").trim().to_lowercase().as_str() {
                        "region" => ScreenArea::Region,
                        "window" => ScreenArea::Window,
                        "monitor" => ScreenArea::Monitor,
                        other => return Err(format!("TakeScreenshot: the area is region, window or monitor, not '{other}'")),
                    };
                    send(ClipboardEvent::Screenshot(area));
                    Ok(true)
                }),
            },
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::clipboard_files::tests::{TestFolder, TestProtection};
    use std::cell::{Cell, RefCell};

    /// All monitors of the tests, the monitor with the pointer, the active window, and a region that the user selects.
    const SCREEN: Rect = Rect { left: 0, top: 0, width: 3000, height: 1000 };
    const MONITOR: Rect = Rect { left: 0, top: 0, width: 1920, height: 1000 };
    const WINDOW: Rect = Rect { left: 100, top: 100, width: 300, height: 200 };
    const REGION: Rect = Rect { left: 150, top: 120, width: 40, height: 30 };

    struct FakeSystem {
        /// True while the system keeps a picture of all monitors.
        has_frame: Cell<bool>,
        ticks: Cell<u64>,
        content: RefCell<Content>,
        picture: RefCell<Option<Picture>>,
        source: RefCell<Source>,
        posted: RefCell<Vec<Json>>,
        /// The messages for the pages of the editor and of the small preview.
        posted_views: RefCell<Vec<Json>>,
        pointer: Cell<(i32, i32)>,
        /// What the host asked the system to do, in order.
        done: RefCell<Vec<String>>,
        can_paste: Cell<bool>,
        /// Another program holds the clipboard: each write fails.
        is_busy: Cell<bool>,
    }

    impl FakeSystem {
        fn note(&self, text: impl Into<String>) {
            self.done.borrow_mut().push(text.into());
        }

        fn write_as(&self, note: String) -> Result<(), String> {
            if self.is_busy.get() {
                return Err("another program holds the clipboard".to_string());
            }
            self.note(note);
            Ok(())
        }

        fn last(&self, kind: &str) -> Option<Json> {
            self.posted.borrow().iter().rev().find(|message| message.text_of("type") == kind).cloned()
        }

        /// The types of the messages for the editor and the small preview since the last call.
        fn take_views(&self) -> Vec<Json> {
            self.posted_views.take()
        }
    }

    impl ClipboardSystem for FakeSystem {
        fn now(&self) -> i64 {
            (self.ticks.get() / 1000) as i64
        }
        fn ticks(&self) -> u64 {
            self.ticks.get()
        }
        fn time_name(&self) -> String {
            "2026-12-27 14-05-09".to_string()
        }
        fn content(&self) -> Content {
            self.content.borrow().clone()
        }
        fn source(&self) -> Source {
            self.source.borrow().clone()
        }
        fn active_source(&self) -> Source {
            Source { name: "Active".to_string(), path: String::new() }
        }
        fn picture(&self) -> Option<Picture> {
            self.picture.borrow().clone()
        }
        fn picture_of(&self, bytes: Vec<u8>) -> Option<Picture> {
            Some(picture(bytes[0]))
        }
        fn capture(&self) -> Option<Frame> {
            self.has_frame.set(true);
            let part = |kind, rect| crate::clipboard_views::ScreenPart { kind, rect };
            Some(Frame { bounds: SCREEN, parts: vec![part(crate::clipboard_views::PartKind::Window, WINDOW), part(crate::clipboard_views::PartKind::Monitor, MONITOR)], active: Some(WINDOW), pointer: self.pointer.get() })
        }
        /// The whole screen is picture 8, the region of the tests is picture 2, the window and the monitor are picture 9.
        fn frame_part(&self, part: Rect) -> Option<Picture> {
            self.has_frame.get().then(|| picture(if part == SCREEN { 8 } else if part == REGION { 2 } else { 9 }))
        }
        fn drop_frame(&self) {
            self.has_frame.set(false);
        }
        fn select_region(&self, _frame: &Frame) -> Result<(), String> {
            self.note("region");
            Ok(())
        }
        fn write_text(&self, text: &str) -> Result<(), String> {
            self.write_as(format!("text {text}"))
        }
        fn write_files(&self, paths: &[&str]) -> Result<(), String> {
            self.write_as(format!("files {}", paths.join("|")))
        }
        fn write_picture(&self, bytes: &[u8]) -> Result<(), String> {
            self.write_as(format!("picture {}", bytes[0]))
        }
        fn preview(&self, bytes: &[u8]) -> String {
            format!("preview {}", bytes[0])
        }
        fn paste_into(&self, window: WindowId) -> bool {
            self.note(format!("paste {window}"));
            self.can_paste.get()
        }
        fn open(&self, program: Option<&str>, path: &Path) -> Result<(), String> {
            self.note(format!("open {} {}", program.unwrap_or("-"), path.display()));
            Ok(())
        }
        fn ask_path(&self, name: &str, _id: &str) {
            self.note(format!("ask {name}"));
        }
        fn show_menu(&self, lines: Vec<String>, _id: &str) {
            self.note(format!("menu {}", lines.join("|")));
        }
        fn icon(&self, _program: &str) -> Option<String> {
            Some("icon".to_string())
        }
        fn tell(&self, text: &str) {
            self.note(format!("tell {text}"));
        }
        fn show_settings(&self) {
            self.note("settings".to_string());
        }
        fn log(&self, _text: &str) {}
        fn save_setting(&self, name: &str, value: &str) -> Result<(), String> {
            self.note(format!("setting {name}={value}"));
            Ok(())
        }
        fn window_behind(&self) -> Option<WindowId> {
            Some(77)
        }
        fn pointer(&self) -> (i32, i32) {
            self.pointer.get()
        }
        fn work_area(&self, _point: (i32, i32)) -> (Rect, f64) {
            (Rect { left: 0, top: 0, width: 1000, height: 800 }, 1.0)
        }
        fn show_panel(&self, place: Rect) {
            self.note(format!("show {}", place.left));
        }
        fn hide_panel(&self, focus: Option<WindowId>) {
            self.note(format!("hide {focus:?}"));
        }
        fn focus_panel(&self) {
            self.note("focus");
        }
        fn post(&self, message: &Json) {
            self.posted.borrow_mut().push(message.clone());
        }
        fn show_editor(&self, place: Rect) {
            self.note(format!("editor {}", place.left));
        }
        fn close_editor(&self) {
            self.note("close editor");
        }
        fn post_editor(&self, message: &Json) {
            self.posted_views.borrow_mut().push(message.clone());
        }
        fn show_thumb(&self, place: Rect) {
            self.note(format!("thumb {} {}", place.left, place.top));
        }
        fn hide_thumb(&self) {
            self.note("hide thumb");
        }
        fn post_thumb(&self, message: &Json) {
            self.posted_views.borrow_mut().push(message.clone());
        }
        fn protection(&self) -> &dyn Protection {
            &TestProtection
        }
    }

    fn picture(number: u8) -> Picture {
        Picture { bytes: vec![number; 20], info: PictureInfo { hash: format!("{number:x}").repeat(64), width: 4, height: 3 } }
    }

    struct Scene {
        folder: TestFolder,
        system: Rc<FakeSystem>,
        host: ClipboardHost,
    }

    fn host_in(folder: &Path, system: &Rc<FakeSystem>, settings: &[(&str, &str)]) -> ClipboardHost {
        let settings = ClipboardSettings::read(|name| settings.iter().find(|(known, _)| *known == name).map(|(_, value)| value.to_string()));
        ClipboardHost::new(system.clone(), settings, folder, folder.join("copies"))
    }

    fn scene(name: &str, settings: &[(&str, &str)]) -> Scene {
        let folder = TestFolder::new(&format!("clipboard-host-{name}"));
        let source = Source { name: "Code".to_string(), path: "C:\\Code.exe".to_string() };
        let system = Rc::new(FakeSystem { has_frame: Cell::new(false), ticks: Cell::new(1_000_000), content: RefCell::new(Content::Nothing), picture: RefCell::default(), source: RefCell::new(source), posted: RefCell::default(), posted_views: RefCell::default(), pointer: Cell::new((10, 10)), done: RefCell::default(), can_paste: Cell::new(true), is_busy: Cell::new(false) });
        let host = host_in(&folder.0, &system, settings);
        Scene { folder, system, host }
    }

    impl Scene {
        fn copy(&mut self, text: &str) {
            self.system.content.replace(Content::Text(text.to_string()));
            self.host.on_event(ClipboardEvent::Changed);
        }

        fn copy_picture(&mut self, number: u8) {
            self.system.content.replace(Content::Other);
            self.system.picture.replace(Some(picture(number)));
            self.host.on_event(ClipboardEvent::Changed);
        }

        fn wait(&mut self, milliseconds: u64) {
            self.system.ticks.set(self.system.ticks.get() + milliseconds);
            self.host.tick();
        }

        fn say(&mut self, message: &str) {
            self.host.on_event(ClipboardEvent::Message(message.to_string()));
        }

        fn texts(&self) -> Vec<&str> {
            self.host.store.clips.iter().map(|clip| clip.text.as_str()).collect()
        }

        fn take_done(&self) -> Vec<String> {
            self.system.done.take()
        }
    }

    #[test]
    fn copies_are_recorded_saved_and_loaded_again() {
        let mut scene = scene("record", &[]);
        scene.copy("one");
        scene.copy("  \n");
        scene.copy(&"x".repeat(MAX_TEXT + 1));
        scene.copy("Pa$sw0rd");
        scene.copy_picture(1);
        assert_eq!(scene.texts(), ["Picture 4 x 3", "Pa$sw0rd", "one"]);
        assert_eq!(scene.host.next_tick(), SAVE_DELAY_MS);
        let path = scene.folder.0.join("clipboard-history.json");
        assert!(!path.exists());
        scene.wait(SAVE_DELAY_MS);
        assert!(std::fs::read_to_string(&path).unwrap().contains("one") && !std::fs::read_to_string(scene.folder.0.join("clipboard-secrets.json")).unwrap().contains("Pa$sw0rd"));
        let again = host_in(&scene.folder.0, &scene.system, &[]);
        let mut entries: Vec<_> = again.store.clips.iter().map(|clip| (clip.text.as_str(), clip.secret.as_str())).collect();
        entries.sort();
        assert_eq!(entries, [("Pa$sw0rd", "password"), ("Picture 4 x 3", ""), ("one", "")]);
    }

    #[test]
    fn paused_excluded_and_old_copies_do_not_stay() {
        let mut scene = scene("limits", &[("ExcludedPrograms", "KeePass.exe"), ("SecretKeep", "10m"), ("ImageLimit", "0")]);
        scene.system.source.replace(Source { name: "keepass".to_string(), path: String::new() });
        scene.copy("from a password manager");
        scene.system.source.replace(Source::default());
        scene.copy_picture(1);
        assert!(scene.texts().is_empty());
        scene.copy("Pa$sw0rd");
        scene.host.on_event(ClipboardEvent::ToggleRecording);
        scene.copy("while paused");
        assert_eq!((scene.texts(), scene.take_done()), (vec!["Pa$sw0rd"], vec!["setting Paused=1".to_string(), "tell Clipboard recording is paused".to_string()]));
        scene.wait(600_000);
        assert!(scene.texts().is_empty());
    }

    #[test]
    fn a_file_that_cannot_be_read_or_that_another_program_wrote_is_not_replaced() {
        let mut scene = scene("files", &[]);
        let path = scene.folder.0.join("clipboard-history.json");
        scene.copy("one");
        scene.copy_picture(1);
        scene.wait(SAVE_DELAY_MS);
        std::fs::write(&path, "changed by another program").unwrap();
        scene.host.store.clear_unprotected(0);
        scene.host.store.removed.clear();
        scene.copy("two");
        scene.wait(SAVE_DELAY_MS);
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "changed by another program");
        assert!(scene.folder.0.join("clipboard-images").join(format!("{}.png", "1".repeat(64))).exists(), "its pictures stay too");
        let again = host_in(&scene.folder.0, &scene.system, &[]);
        assert!(again.store.clips.is_empty() && !path.exists());
        assert_eq!(std::fs::read_to_string(scene.folder.0.join("clipboard-history.json.unreadable-20261227140509")).unwrap(), "changed by another program");
    }

    #[test]
    fn the_user_can_take_a_delete_back_with_its_picture() {
        let mut scene = scene("undo", &[]);
        let (list, file) = (scene.folder.0.join("clipboard-history.json"), scene.folder.0.join("clipboard-images").join(format!("{}.png", "1".repeat(64))));
        let undo_of = |scene: &Scene| scene.system.last("state").and_then(|state| state.get("undo").map(Json::write)).unwrap_or_default();
        scene.copy("one");
        scene.copy_picture(1);
        scene.copy("two");
        scene.host.on_event(ClipboardEvent::TogglePanel);
        assert_eq!(undo_of(&scene), r#"{"number":0,"count":0}"#);
        // The page says which entries go. The file loses them, the picture file stays for the undo.
        scene.say(r#"{"type":"remove","ids":["c1","c2"]}"#);
        scene.wait(SAVE_DELAY_MS);
        assert_eq!((scene.texts(), undo_of(&scene).as_str(), std::fs::read_to_string(&list).unwrap().contains("\"one\""), file.exists()), (vec!["two"], r#"{"number":1,"count":2}"#, false, true));
        scene.say(r#"{"type":"undo"}"#);
        scene.wait(SAVE_DELAY_MS);
        assert_eq!((scene.texts(), undo_of(&scene).as_str(), std::fs::read_to_string(&list).unwrap().contains("\"one\"")), (vec!["two", "Picture 4 x 3", "one"], r#"{"number":0,"count":0}"#, true));
        assert_eq!(scene.host.picture_bytes("c2").map(|bytes| bytes.len()), Ok(20));
        scene.say(r#"{"type":"undo"}"#);
        assert_eq!(scene.texts().len(), 3, "an undo with nothing to take back does nothing");
        // "Delete the history" is one delete. After the time it cannot come back, and the picture file goes.
        scene.say(r#"{"type":"clear"}"#);
        assert_eq!((scene.texts().len(), undo_of(&scene).as_str()), (0, r#"{"number":2,"count":3}"#));
        scene.wait(crate::clipboard::UNDO_SECONDS as u64 * 1000 - CLEANUP_MS);
        assert!(file.exists());
        scene.wait(CLEANUP_MS);
        scene.wait(SAVE_DELAY_MS);
        scene.say(r#"{"type":"undo"}"#);
        assert_eq!((scene.texts().len(), undo_of(&scene).as_str(), file.exists()), (0, r#"{"number":0,"count":0}"#, false));
        // The end of the program forgets the deletes, so no picture stays without its entry.
        scene.copy_picture(1);
        scene.wait(SAVE_DELAY_MS);
        scene.say(r#"{"type":"clear"}"#);
        scene.wait(SAVE_DELAY_MS);
        assert!(file.exists());
        scene.host.on_event(ClipboardEvent::Stop);
        assert!(!file.exists() && scene.host.store.removed.is_empty());
    }

    #[test]
    fn an_undo_brings_no_old_secret_and_no_entry_over_the_limit_back() {
        let mut scene = scene("undo-rules", &[("HistoryLimit", "50")]);
        scene.copy("Pa$sw0rd");
        // Five minutes before the secret gets too old the user deletes it, and takes the delete back when it is too old.
        scene.wait(86_400_000 - 300_000);
        assert_eq!(scene.texts(), ["Pa$sw0rd"]);
        scene.say(r#"{"type":"remove","ids":["c1"]}"#);
        scene.wait(400_000);
        assert_eq!(scene.host.store.removed.len(), 1);
        scene.say(r#"{"type":"undo"}"#);
        assert!(scene.texts().is_empty() && scene.host.store.removed.is_empty());
        // A delete of a secret keeps it a secret: it comes back as one, and the file of the normal entries never has it.
        scene.copy("Pa$sw0rd");
        scene.say(r#"{"type":"remove","ids":["c2"]}"#);
        scene.say(r#"{"type":"undo"}"#);
        scene.wait(SAVE_DELAY_MS);
        assert!(scene.host.store.clips[0].is_secret() && !std::fs::read_to_string(scene.folder.0.join("clipboard-history.json")).unwrap().contains("Pa$sw0rd"));
        // The limit counts after an undo too: the oldest entry goes, as with a new copy.
        scene.say(r#"{"type":"remove","ids":["c2"]}"#);
        scene.host.store.removed.clear();
        for number in 0..50 {
            scene.copy(&format!("text {number}"));
        }
        scene.say(r#"{"type":"remove","ids":["c3"]}"#);
        scene.copy("one more");
        scene.say(r#"{"type":"undo"}"#);
        assert_eq!((scene.texts().len(), scene.texts().last().copied()), (50, Some("text 1")));
    }

    #[test]
    fn a_paste_goes_to_the_window_from_before_and_is_no_new_copy() {
        let mut scene = scene("paste", &[]);
        scene.copy("one");
        scene.copy("two");
        scene.host.on_event(ClipboardEvent::TogglePanel);
        let state = scene.system.last("state").unwrap();
        assert_eq!((state.get("clips").and_then(Json::list).map(<[Json]>::len), scene.system.last("icon").is_some(), scene.system.last("show").is_some()), (Some(2), true, true));
        scene.say(r#"{"type":"paste","id":"c1"}"#);
        assert_eq!(scene.take_done(), ["show 620", "text one", "paste 77", "hide None"]);
        scene.copy("one");
        assert_eq!(scene.texts(), ["two", "one"], "the own write is no new copy");
        // With the panel kept open the focus comes back to it.
        scene.host.on_event(ClipboardEvent::TogglePanel);
        scene.say(r#"{"type":"keepOpen","value":true}"#);
        scene.host.on_event(ClipboardEvent::Left);
        scene.say(r#"{"type":"paste","id":"c1","text":"ONE"}"#);
        scene.wait(REFOCUS_MS);
        scene.system.can_paste.set(false);
        scene.say(r#"{"type":"copy","id":"c2"}"#);
        scene.say(r#"{"type":"paste","id":"c2"}"#);
        scene.host.on_event(ClipboardEvent::TogglePanel);
        assert_eq!(scene.take_done(), ["show 620", "text ONE", "paste 77", "focus", "text two", "text two", "paste 77", "tell The entry is on the clipboard. Paste it with Ctrl+V", "hide Some(77)"]);
    }

    #[test]
    fn copy_puts_each_kind_on_the_clipboard_shows_a_check_and_closes_the_panel_by_its_setting() {
        let mut scene = scene("copy", &[]);
        scene.copy("plain text");
        scene.copy("https://example.com/fake");
        scene.system.content.replace(Content::Files("C:\\fake\\one.txt\nC:\\fake\\two.txt".to_string()));
        scene.host.on_event(ClipboardEvent::Changed);
        scene.copy_picture(5);
        scene.copy("Pa$sw0rd");
        scene.host.on_event(ClipboardEvent::TogglePanel);
        scene.take_done();
        let copied = |scene: &Scene| scene.system.last("copied").map(|message| message.text_of("id").to_string());
        // Text: the page gets the check, the panel closes a moment later and gives the focus back.
        scene.say(r#"{"type":"copy","id":"c1"}"#);
        assert_eq!((scene.take_done(), copied(&scene)), (vec!["text plain text".to_string()], Some("c1".to_string())));
        assert!(scene.host.next_tick() <= COPIED_CLOSE_MS);
        scene.wait(COPIED_CLOSE_MS);
        assert_eq!(scene.take_done(), ["hide Some(77)"]);
        // The own write is no new copy: the entry does not move.
        scene.copy("plain text");
        assert_eq!(scene.texts(), ["Pa$sw0rd", "Picture 4 x 3", "C:\\fake\\one.txt\nC:\\fake\\two.txt", "https://example.com/fake", "plain text"]);
        // With the panel kept open it stays. A link, the files, the picture and a secret without a password.
        scene.host.on_event(ClipboardEvent::TogglePanel);
        scene.say(r#"{"type":"keepOpen","value":true}"#);
        for id in ["c2", "c3", "c4", "c5"] {
            scene.say(&format!(r#"{{"type":"copy","id":"{id}"}}"#));
            assert_eq!(copied(&scene).as_deref(), Some(id));
        }
        scene.wait(COPIED_CLOSE_MS);
        assert_eq!(scene.take_done(), ["show 620", "text https://example.com/fake", "files C:\\fake\\one.txt|C:\\fake\\two.txt", "picture 5", "text Pa$sw0rd"]);
        // A busy clipboard: a short problem for the page and a notice, and the panel stays.
        scene.say(r#"{"type":"keepOpen","value":false}"#);
        scene.system.is_busy.set(true);
        scene.system.posted.take();
        scene.say(r#"{"type":"copy","id":"c1"}"#);
        scene.wait(COPIED_CLOSE_MS);
        let failed = scene.system.last("copyFailed").unwrap();
        assert_eq!((failed.text_of("id"), failed.text_of("problem"), copied(&scene)), ("c1", "another program holds the clipboard", None));
        assert_eq!(scene.take_done(), ["tell The entry is not on the clipboard"]);
        // With a password a locked secret asks for it first and copies nothing.
        scene.system.is_busy.set(false);
        scene.say(r#"{"type":"password","current":"","next":"open"}"#);
        scene.say(r#"{"type":"lock"}"#);
        scene.take_done();
        scene.say(r#"{"type":"copy","id":"c5"}"#);
        assert!(scene.system.last("locked").is_some() && scene.take_done().is_empty());
    }

    #[test]
    fn a_secret_needs_the_password() {
        let mut scene = scene("password", &[]);
        scene.copy("Pa$sw0rd");
        scene.host.on_event(ClipboardEvent::TogglePanel);
        scene.say(r#"{"type":"reveal","id":"c1"}"#);
        assert_eq!(scene.system.last("secret").unwrap().text_of("text"), "Pa$sw0rd");
        scene.say(r#"{"type":"password","current":"","next":"open"}"#);
        scene.say(r#"{"type":"lock"}"#);
        scene.system.posted.take();
        scene.say(r#"{"type":"reveal","id":"c1"}"#);
        scene.say(r#"{"type":"update","id":"c1","fields":{"secret":false}}"#);
        assert!(scene.system.last("secret").is_none() && scene.host.store.clips[0].is_secret());
        let then = scene.system.last("locked").unwrap().get("then").unwrap().write();
        scene.say(r#"{"type":"unlock","password":"wrong"}"#);
        assert_eq!(scene.system.last("locked").unwrap().number_of("waitMs"), Some(1000.0));
        // Also the right password waits now.
        scene.say(r#"{"type":"unlock","password":"open"}"#);
        scene.say(r#"{"type":"password","current":"open","next":""}"#);
        assert!(!scene.host.is_unlocked() && scene.host.store.password.is_some());
        scene.wait(1000);
        scene.say(&format!(r#"{{"type":"unlock","password":"open","then":{then}}}"#));
        assert!(scene.host.is_unlocked() && !scene.host.store.clips[0].is_secret(), "the message from before runs after the unlock");
        scene.wait(5 * 60_000);
        assert!(!scene.host.is_unlocked());
    }

    #[test]
    fn a_screenshot_goes_to_the_history_and_to_an_editor() {
        let mut scene = scene("screenshot", &[("Paused", "1"), ("ImageLimit", "0"), ("ImageEditors", "A & B=ab.exe"), ("ScreenshotAfter", "menu")]);
        let folder = scene.folder.0.join("saved");
        scene.host.settings.screenshot_folder = folder.display().to_string();
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Region));
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Region));
        scene.copy("a text in between");
        scene.copy_picture(3);
        assert!(scene.texts().is_empty(), "a picture on the clipboard is not the screenshot");
        scene.host.on_event(ClipboardEvent::RegionChosen(Some(REGION)));
        scene.host.on_event(ClipboardEvent::RegionChosen(Some(REGION)));
        assert_eq!((scene.texts(), scene.host.store.clips[0].source.name.as_str()), (vec!["Screenshot 4 x 3"], "Active"));
        assert_eq!(scene.take_done(), ["region", "picture 2", "menu Edit|Open in A && B|Open in the default program|Save as...||Show in the clipboard panel|Delete"]);
        assert!(folder.join("Screenshot 2026-12-27 14-05-09.png").exists());
        // The user gives up: nothing is recorded, and the next selection can start.
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Region));
        scene.host.on_event(ClipboardEvent::RegionChosen(None));
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Region));
        assert!(scene.system.has_frame.get());
        scene.host.on_event(ClipboardEvent::RegionChosen(None));
        assert_eq!((scene.host.store.clips.len(), scene.take_done(), scene.system.has_frame.get()), (1, vec!["region".to_string(), "region".to_string()], false));
        scene.host.on_event(ClipboardEvent::MenuChoice("c1".to_string(), 1));
        let copy = scene.folder.0.join("copies").join("Clipboard 2026-12-27 14-05-09.png");
        assert_eq!(scene.take_done(), [format!("open ab.exe {}", copy.display())]);
        std::fs::write(&copy, [5; 30]).unwrap();
        scene.host.settings.image_limit = 5;
        scene.wait(EDIT_CHECK_MS);
        assert_eq!(scene.texts(), ["Edited picture 4 x 3", "Screenshot 4 x 3"]);
        let target = scene.folder.0.join("chosen");
        scene.host.on_event(ClipboardEvent::SavePath("c1".to_string(), target.clone()));
        assert_eq!(std::fs::read(target.with_extension("png")).unwrap(), [2; 20]);
        scene.host.on_event(ClipboardEvent::MenuChoice("c1".to_string(), 6));
        assert_eq!(scene.texts(), ["Edited picture 4 x 3"]);
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Window));
        assert_eq!((scene.texts()[0], scene.take_done()[0].as_str()), ("Screenshot 4 x 3", "picture 9"));
    }

    fn types(messages: &[Json]) -> Vec<&str> {
        messages.iter().map(|message| message.text_of("type")).collect()
    }

    /// The result text of the editor page for a picture of these bytes.
    fn result(result_use: &str, number: u8) -> ClipboardEvent {
        ClipboardEvent::EditorMessage(Json::from(format!("png|{result_use}|{}", base64(&[number; 20]))).write())
    }

    #[test]
    fn the_editor_gets_a_picture_and_its_result_is_a_new_entry() {
        let mut scene = scene("editor", &[]);
        scene.copy("a text");
        scene.copy_picture(1);
        scene.host.on_event(ClipboardEvent::TogglePanel);
        scene.say(r#"{"type":"edit","id":"c1"}"#);
        scene.say(r#"{"type":"edit","id":"c2"}"#);
        assert_eq!(scene.take_done(), ["show 620", "hide None", "editor 50"]);
        let sent = scene.system.take_views();
        assert_eq!((types(&sent), sent[0].text_of("id"), sent[0].text_of("url")), (vec!["picture"], "c2", format!("data:image/png;base64,{}", base64(&[1; 20])).as_str()));
        // A copy: the result is in the history and on the clipboard, and its clipboard event is no second entry.
        scene.host.on_event(result("copy", 7));
        scene.copy_picture(7);
        assert_eq!((scene.texts(), scene.take_done()), (vec!["Edited picture 4 x 3", "Picture 4 x 3", "a text"], vec!["picture 7".to_string()]));
        assert_eq!(scene.system.take_views()[0].text_of("text"), "Copied. The result is also in the clipboard history");
        // A file: the bytes wait for the place.
        scene.host.on_event(result("saveAs", 8));
        let target = scene.folder.0.join("edited");
        scene.host.on_event(ClipboardEvent::SavePath(EDITOR_SAVE.to_string(), target.clone()));
        assert_eq!((std::fs::read(target.with_extension("png")).unwrap(), scene.take_done(), scene.texts().len()), (vec![8; 20], vec!["ask Picture 2026-12-27 14-05-09.png".to_string()], 3));
        assert_eq!(scene.system.take_views()[0].text_of("text"), "Saved");
        // Other texts do nothing, and "done" closes the window.
        scene.host.on_event(ClipboardEvent::EditorMessage(r#""png|done|not Base64""#.to_string()));
        scene.host.on_event(ClipboardEvent::EditorMessage(r#""gif|done|QUJD""#.to_string()));
        assert_eq!((types(&scene.system.take_views()), scene.take_done().len()), (vec!["notice"], 0));
        scene.host.on_event(result("done", 9));
        scene.host.on_event(ClipboardEvent::EditorMessage(r#"{"type":"close"}"#.to_string()));
        assert_eq!((scene.texts().len(), scene.take_done()), (4, vec!["picture 9".to_string(), "close editor".to_string(), "close editor".to_string()]));
    }

    #[test]
    fn a_secret_picture_needs_the_password_for_the_editor_and_its_result_is_a_secret() {
        let mut scene = scene("editor-secret", &[("ScreenshotAfter", "edit")]);
        scene.copy_picture(1);
        scene.host.on_event(ClipboardEvent::TogglePanel);
        scene.say(r#"{"type":"update","id":"c1","fields":{"secret":true}}"#);
        scene.say(r#"{"type":"password","current":"","next":"open"}"#);
        scene.say(r#"{"type":"lock"}"#);
        scene.say(r#"{"type":"edit","id":"c1"}"#);
        assert!(scene.system.last("locked").is_some() && scene.system.take_views().is_empty());
        scene.say(r#"{"type":"unlock","password":"open","then":{"type":"edit","id":"c1"}}"#);
        assert_eq!(types(&scene.system.take_views()), ["picture"]);
        scene.host.on_event(result("copy", 7));
        assert_eq!(scene.host.store.clips.iter().map(|clip| clip.secret.as_str()).collect::<Vec<_>>(), ["manual", "manual"]);
        // After the window closed, a result is no secret any more. A screenshot opens in the editor at once.
        scene.host.on_event(ClipboardEvent::EditorClosed);
        scene.take_done();
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Monitor));
        assert_eq!((scene.take_done(), scene.host.store.clips[0].secret.as_str(), scene.system.take_views().last().map(|message| message.text_of("id").to_string())), (vec!["picture 9".to_string(), "editor 50".to_string()], "", Some("c3".to_string())));
    }

    #[test]
    fn a_screenshot_shows_a_small_preview_for_a_time() {
        let mut scene = scene("thumb", &[("ThumbnailCommands", "edit, delete, editor1, editor2"), ("ThumbnailSeconds", "2")]);
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Window));
        // 248 * 3 / 4 is 186, so the picture has its largest height, 170. With the padding and the buttons the window is 220 high.
        assert_eq!(scene.take_done(), ["picture 9", "thumb 720 564"]);
        let sent = scene.system.take_views();
        let commands: Vec<&str> = sent[0].get("commands").and_then(Json::list).unwrap().iter().map(|command| command.text_of("label")).collect();
        assert_eq!((types(&sent), sent[0].text_of("url"), commands), (vec!["show"], "preview 9", vec!["Edit", "Delete", "Open in Paint"]));
        assert_eq!(scene.host.next_tick(), THUMB_TICK_MS);
        // The page is ready later: the time starts again.
        scene.wait(1000);
        scene.host.on_event(ClipboardEvent::ThumbReady);
        for _ in 0..9 {
            scene.wait(THUMB_TICK_MS);
        }
        // The time does not run while the pointer is over the preview, and the preview stays a moment after that.
        scene.system.pointer.set((800, 600));
        for _ in 0..20 {
            scene.wait(THUMB_TICK_MS);
        }
        scene.system.pointer.set((10, 10));
        for _ in 0..7 {
            scene.wait(THUMB_TICK_MS);
        }
        assert_eq!(scene.take_done(), ["thumb 720 564"]);
        scene.wait(THUMB_TICK_MS);
        assert_eq!((scene.take_done(), types(&scene.system.take_views())), (vec!["hide thumb".to_string()], vec!["hide"]));
        scene.host.on_event(ClipboardEvent::ThumbMessage(r#"{"type":"command","id":"delete"}"#.to_string()));
        assert_eq!(scene.texts(), ["Screenshot 4 x 3"], "a preview that is gone runs no command");
        // The preview goes away before the next screenshot, and a command works on the entry of the newest one.
        scene.system.picture.replace(None);
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Monitor));
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Region));
        assert_eq!(scene.take_done(), ["picture 9", "thumb 720 564", "hide thumb", "region"]);
        scene.host.on_event(ClipboardEvent::RegionChosen(Some(REGION)));
        scene.host.on_event(ClipboardEvent::ThumbMessage(r#"{"type":"command","id":"editor1"}"#.to_string()));
        let copy = scene.folder.0.join("copies").join("Clipboard 2026-12-27 14-05-09.png");
        assert_eq!(scene.take_done(), ["picture 2".to_string(), "thumb 720 564".to_string(), "hide thumb".to_string(), format!("open mspaint.exe {}", copy.display())]);
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Window));
        scene.host.on_event(ClipboardEvent::ThumbMessage(r#"{"type":"command","id":"delete"}"#.to_string()));
        assert_eq!(scene.texts(), ["Screenshot 4 x 3"]);
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Window));
        scene.take_done();
        scene.system.take_views();
        scene.host.on_event(ClipboardEvent::ThumbMessage(r#"{"type":"command","id":"edit"}"#.to_string()));
        assert_eq!((scene.take_done(), types(&scene.system.take_views())), (vec!["hide thumb".to_string(), "editor 50".to_string()], vec!["hide", "picture"]));
    }

    #[test]
    fn the_editor_gets_the_full_screen_of_the_last_screenshot_for_a_time() {
        let mut scene = scene("frame", &[("ScreenshotAfter", "nothing"), ("ScreenshotFrameMinutes", "2")]);
        let edit = |scene: &mut Scene, id: &str| {
            scene.host.on_event(ClipboardEvent::EditorClosed);
            scene.host.edit_picture(id);
            scene.system.take_views().pop().unwrap()
        };
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Region));
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Window));
        assert_eq!(scene.take_done(), ["region"], "a hotkey does nothing while the user selects");
        scene.host.on_event(ClipboardEvent::RegionChosen(Some(REGION)));
        // The page gets all monitors (picture 8), and the screenshot is a part of it.
        let sent = edit(&mut scene, "c1");
        assert_eq!((sent.text_of("id"), sent.text_of("url")), ("c1", format!("data:image/png;base64,{}", base64(&[8; 20])).as_str()));
        assert_eq!(sent.get("frame").unwrap().write(), r#"{"chosen":{"x":150,"y":120,"width":40,"height":30},"areas":[{"kind":"window","x":100,"y":100,"width":300,"height":200},{"kind":"monitor","x":0,"y":0,"width":1920,"height":1000}]}"#);
        // Another picture has no full screen. A new screenshot takes the place of the one before.
        scene.copy_picture(5);
        assert!(edit(&mut scene, "c2").get("frame").is_none());
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Monitor));
        assert!(edit(&mut scene, "c1").get("frame").is_none());
        let sent = edit(&mut scene, "c3");
        assert_eq!(sent.get("frame").and_then(|frame| frame.get("chosen")).map(Json::write).as_deref(), Some(r#"{"x":0,"y":0,"width":1920,"height":1000}"#));
        // After the time the system forgets it, and the editor gets the screenshot as it is.
        scene.wait(2 * 60_000 - 1);
        assert!(scene.system.has_frame.get());
        scene.wait(1);
        assert!(!scene.system.has_frame.get());
        let sent = edit(&mut scene, "c3");
        assert_eq!((sent.get("frame").is_none(), sent.text_of("url")), (true, format!("data:image/png;base64,{}", base64(&[9; 20])).as_str()));
        // It goes away with its entry, and with the setting 0 it is never kept.
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Window));
        assert!(scene.system.has_frame.get());
        scene.host.remove(&["c3".into()]);
        assert!(!scene.system.has_frame.get());
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Window));
        let mut settings = scene.host.settings.clone();
        settings.frame_minutes = 0;
        scene.host.on_event(ClipboardEvent::Settings(Box::new(settings)));
        assert!(!scene.system.has_frame.get());
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Monitor));
        assert!(!scene.system.has_frame.get());
    }

    #[test]
    fn a_new_encryption_setting_changes_the_files() {
        let mut scene = scene("encrypt", &[]);
        scene.copy("one");
        scene.copy_picture(1);
        scene.wait(SAVE_DELAY_MS);
        let mut settings = scene.host.settings.clone();
        settings.encrypt_history = true;
        scene.host.on_event(ClipboardEvent::Settings(Box::new(settings)));
        assert!(std::fs::read_to_string(scene.folder.0.join("clipboard-history.json")).unwrap().contains("protected"));
        assert!(scene.folder.0.join("clipboard-images").join(format!("{}.bin", "1".repeat(64))).exists());
    }
}
