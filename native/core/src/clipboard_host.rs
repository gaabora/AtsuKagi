//! The clipboard history at work: it records copies, takes screenshots, answers the page of the panel and saves the files. It follows `plugins/Clipboard.ahk`.
//! The backend runs one `ClipboardHost` on its own thread, because a large picture needs time, and gives it each `ClipboardEvent`. All calls of the system are in the trait `ClipboardSystem`.

use crate::action_text::Param;
use crate::actions::{Action, Module};
use crate::clipboard::{is_true, kind_of, place_for, AfterScreenshot, ClipboardSettings, ClipboardStore, Password, PictureInfo, Source};
use crate::clipboard_files::{read_list, state_of, write_list, write_whole, FileState, PictureCopies, PictureFolder, Protection};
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
/// The user has this long to select a region of the screen. A picture on the clipboard in this time is the screenshot.
const REGION_MS: u64 = 60_000;
const EDIT_CHECK_MS: u64 = 2000;
/// A longer text is not recorded. It counts UTF-16 units.
const MAX_TEXT: usize = 200_000;
/// These messages of the page read or change a secret, so they need the password when one is set.
const SECRET_MESSAGES: [&str; 6] = ["paste", "copy", "reveal", "image", "open", "saveAs"];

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
    /// The active window, or the monitor with the pointer.
    fn screen(&self, area: ScreenArea) -> Option<Picture>;
    /// Starts the region selection of the system. The picture comes to the clipboard when the user is done.
    fn start_region(&self) -> Result<(), String>;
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
    fn protection(&self) -> &dyn Protection;
}

#[derive(Clone, Debug, PartialEq)]
pub enum ClipboardEvent {
    /// The clipboard has a new content.
    Changed,
    TogglePanel,
    ToggleRecording,
    Screenshot(ScreenArea),
    Settings(Box<ClipboardSettings>),
    /// A message of the page as JSON text.
    Message(String),
    /// The panel lost the focus and did not get it back at once.
    Left,
    /// The panel cannot work. The text says why.
    PanelFailed(String),
    MenuChoice(String, usize),
    SavePath(String, PathBuf),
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
    /// A region selection runs until this time, for this program.
    region: Option<(u64, Source)>,
    unlocked_until: u64,
    wrong_count: u32,
    retry_at: u64,
    save_at: Option<u64>,
    cleanup_at: u64,
    edit_at: Option<u64>,
    refocus_at: Option<u64>,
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
            unlocked_until: 0,
            wrong_count: 0,
            retry_at: 0,
            save_at: None,
            cleanup_at: system.ticks() + CLEANUP_MS,
            edit_at: None,
            refocus_at: None,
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
            ClipboardEvent::Settings(settings) => self.use_settings(*settings),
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
                if let Err(problem) = self.picture_bytes(&id).and_then(|bytes| write_whole(&path, &bytes)) {
                    self.warn("The picture could not be saved", &problem);
                }
            }
            ClipboardEvent::Stop => self.save(),
        }
    }

    /// Milliseconds until `tick` has work again.
    pub fn next_tick(&self) -> u64 {
        [Some(self.cleanup_at), self.save_at, self.edit_at, self.refocus_at].into_iter().flatten().min().unwrap_or(0).saturating_sub(self.system.ticks())
    }

    /// Does the work whose time came.
    pub fn tick(&mut self) {
        let now = self.system.ticks();
        let is_due = |time: Option<u64>| time.is_some_and(|time| time <= now);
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
        if self.cleanup_at <= now {
            self.cleanup_at = now + CLEANUP_MS;
            if self.expire() > 0 {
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
        let is_screenshot = self.region.as_ref().is_some_and(|(until, _)| self.system.ticks() < *until);
        if self.settings.is_paused && !is_screenshot {
            return;
        }
        let (kind, text) = match self.system.content() {
            Content::Nothing => return,
            Content::Other => return self.on_picture(is_screenshot),
            Content::Files(text) => ("file", text),
            Content::Text(text) => (kind_of(&text), text),
        };
        if self.settings.is_paused || text.trim_matches([' ', '\t', '\r', '\n']).is_empty() || text.encode_utf16().count() > MAX_TEXT || self.is_own(&text) {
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

    fn on_picture(&mut self, is_screenshot: bool) {
        if !is_screenshot && self.settings.image_limit == 0 {
            return;
        }
        let source = self.system.source();
        if !is_screenshot && self.is_excluded(&source) {
            return;
        }
        let Some(picture) = self.system.picture() else { return };
        if self.is_own(&picture.info.hash) {
            return;
        }
        match self.region.take().filter(|_| is_screenshot) {
            Some((_, source)) => self.on_screenshot(&picture, source),
            None => {
                self.add_picture(&picture, "Picture", source, "");
            }
        }
    }

    fn take_screenshot(&mut self, area: ScreenArea) {
        let source = self.system.active_source();
        if area == ScreenArea::Region {
            self.region = Some((self.system.ticks() + REGION_MS, source));
            if let Err(problem) = self.system.start_region() {
                self.region = None;
                self.warn("The screenshot did not work", &problem);
            }
            return;
        }
        let Some(picture) = self.system.screen(area) else {
            self.system.tell("The screenshot did not work");
            return;
        };
        self.note_own(&picture.info.hash);
        if let Err(problem) = self.system.write_picture(&picture.bytes) {
            self.warn("The screenshot is not on the clipboard", &problem);
        }
        self.on_screenshot(&picture, source);
    }

    /// Records the screenshot and does what the settings say.
    fn on_screenshot(&mut self, picture: &Picture, source: Source) {
        let Some(id) = self.add_picture(picture, "Screenshot", source, "") else { return };
        let folder = self.settings.screenshot_folder.clone();
        if !folder.is_empty() {
            let path = Path::new(&folder).join(format!("Screenshot {}.png", self.system.time_name()));
            let saved = std::fs::create_dir_all(&folder).map_err(|error| error.to_string()).and_then(|()| write_whole(&path, &picture.bytes));
            if let Err(problem) = saved {
                self.warn(&format!("The screenshot could not be saved to {folder}"), &problem);
            }
        }
        match self.settings.after_screenshot {
            AfterScreenshot::Menu => {
                let editors = self.settings.editors.iter().map(|(name, _)| format!("Open in {}", name.replace('&', "&&")));
                let rest = ["Open in the default program", "Save as...", "", "Show in the clipboard panel", "Delete"].map(str::to_string);
                self.system.show_menu(editors.chain(rest).collect(), &id);
            }
            AfterScreenshot::Editor => self.open_picture(&id, 1),
            AfterScreenshot::Panel if !self.is_open => self.open(&id),
            _ => {}
        }
    }

    fn on_menu(&mut self, id: &str, line: usize) {
        match line.checked_sub(self.settings.editors.len()) {
            None => self.open_picture(id, line + 1),
            Some(0) => self.open_picture(id, 0),
            Some(1) => self.save_picture_as(id),
            Some(3) => self.open(id),
            Some(4) => self.remove(&[id.into()]),
            _ => {}
        }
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
        self.system.post(&object([("type", "state".into()), ("clips", clips.into()), ("groups", self.store.groups.clone().into()), ("settings", page_settings)]));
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
            ("copy", Some(_)) => {
                self.write(id, "");
            }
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
            ("reveal", Some(clip)) => self.system.post(&object([("type", "secret".into()), ("id", id.into()), ("text", clip.text.into())])),
            ("update", Some(_)) => {
                if let Some(fields @ Json::Object(_)) = fields {
                    self.store.change(id, fields);
                    self.changed();
                }
            }
            ("remove", _) => self.remove(message.get("ids").and_then(Json::list).unwrap_or_default()),
            ("clear", _) => {
                if self.store.clear_unprotected() > 0 {
                    self.changed();
                }
            }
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

    fn remove(&mut self, ids: &[Json]) {
        if self.store.remove_where(|clip| ids.iter().any(|id| id.text() == Some(&clip.id))) > 0 {
            self.changed();
        }
    }

    /// Puts the entry on the clipboard, or the changed text of it. False when it did not work.
    fn write(&mut self, id: &str, text: &str) -> bool {
        let Some(clip) = self.store.find(id).cloned() else { return false };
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
        written.is_ok()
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

    struct FakeSystem {
        ticks: Cell<u64>,
        content: RefCell<Content>,
        picture: RefCell<Option<Picture>>,
        source: RefCell<Source>,
        posted: RefCell<Vec<Json>>,
        /// What the host asked the system to do, in order.
        done: RefCell<Vec<String>>,
        can_paste: Cell<bool>,
    }

    impl FakeSystem {
        fn note(&self, text: impl Into<String>) {
            self.done.borrow_mut().push(text.into());
        }

        fn last(&self, kind: &str) -> Option<Json> {
            self.posted.borrow().iter().rev().find(|message| message.text_of("type") == kind).cloned()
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
        fn screen(&self, _area: ScreenArea) -> Option<Picture> {
            Some(picture(9))
        }
        fn start_region(&self) -> Result<(), String> {
            self.note("region");
            Ok(())
        }
        fn write_text(&self, text: &str) -> Result<(), String> {
            self.note(format!("text {text}"));
            Ok(())
        }
        fn write_files(&self, paths: &[&str]) -> Result<(), String> {
            self.note(format!("files {}", paths.join("|")));
            Ok(())
        }
        fn write_picture(&self, bytes: &[u8]) -> Result<(), String> {
            self.note(format!("picture {}", bytes[0]));
            Ok(())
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
            (10, 10)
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
        let system = Rc::new(FakeSystem { ticks: Cell::new(1_000_000), content: RefCell::new(Content::Nothing), picture: RefCell::default(), source: RefCell::new(source), posted: RefCell::default(), done: RefCell::default(), can_paste: Cell::new(true) });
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
        scene.host.store.clear_unprotected();
        scene.copy("two");
        scene.wait(SAVE_DELAY_MS);
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "changed by another program");
        assert!(scene.folder.0.join("clipboard-images").join(format!("{}.png", "1".repeat(64))).exists(), "its pictures stay too");
        let again = host_in(&scene.folder.0, &scene.system, &[]);
        assert!(again.store.clips.is_empty() && !path.exists());
        assert_eq!(std::fs::read_to_string(scene.folder.0.join("clipboard-history.json.unreadable-20261227140509")).unwrap(), "changed by another program");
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
        let mut scene = scene("screenshot", &[("Paused", "1"), ("ImageLimit", "0"), ("ImageEditors", "A & B=ab.exe")]);
        let folder = scene.folder.0.join("saved");
        scene.host.settings.screenshot_folder = folder.display().to_string();
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Region));
        scene.copy("a text in between");
        scene.copy_picture(2);
        assert_eq!((scene.texts(), scene.host.store.clips[0].source.name.as_str()), (vec!["Screenshot 4 x 3"], "Active"));
        assert_eq!(scene.take_done(), ["region", "menu Open in A && B|Open in the default program|Save as...||Show in the clipboard panel|Delete"]);
        assert!(folder.join("Screenshot 2026-12-27 14-05-09.png").exists());
        scene.copy_picture(3);
        assert_eq!(scene.host.store.clips.len(), 1, "the next picture is no screenshot");
        scene.host.on_event(ClipboardEvent::MenuChoice("c1".to_string(), 0));
        let copy = scene.folder.0.join("copies").join("Clipboard 2026-12-27 14-05-09.png");
        assert_eq!(scene.take_done(), [format!("open ab.exe {}", copy.display())]);
        std::fs::write(&copy, [5; 30]).unwrap();
        scene.host.settings.image_limit = 5;
        scene.wait(EDIT_CHECK_MS);
        assert_eq!(scene.texts(), ["Edited picture 4 x 3", "Screenshot 4 x 3"]);
        let target = scene.folder.0.join("chosen");
        scene.host.on_event(ClipboardEvent::SavePath("c1".to_string(), target.clone()));
        assert_eq!(std::fs::read(target.with_extension("png")).unwrap(), [2; 20]);
        scene.host.on_event(ClipboardEvent::MenuChoice("c1".to_string(), 5));
        assert_eq!(scene.texts(), ["Edited picture 4 x 3"]);
        scene.host.on_event(ClipboardEvent::Screenshot(ScreenArea::Window));
        assert_eq!((scene.texts()[0], scene.take_done()[0].as_str()), ("Screenshot 4 x 3", "picture 9"));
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
