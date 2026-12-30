//! The clipboard history in memory, its settings and the place of its panel. It follows `plugins/Clipboard/ClipboardStore.ahk` and the settings of `plugins/Clipboard.ahk`.
//! The list has the newest entry first. A favorite or pinned entry is protected: the limit and the cleanup never remove it.

use crate::clipboard_views::Corner;
use crate::json::{object, Json};
use crate::options::is_on_text;
use crate::Rect;
use std::collections::HashMap;

/// Sizes of the panel for a screen at 100 %.
const WIDTH: i32 = 380;
const WIDE_WIDTH: i32 = 960;
const MOUSE_HEIGHT: i32 = 620;

/// The file of a picture, by its SHA-256 as 64 hex digits, and its size in pixels.
#[derive(Clone, Debug, PartialEq)]
pub struct PictureInfo {
    pub hash: String,
    pub width: i32,
    pub height: i32,
}

/// The program that copied. The name has no `.exe`. Both are empty when the system does not tell.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Source {
    pub name: String,
    pub path: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Clip {
    pub id: String,
    /// text, link, color, code, file or image.
    pub kind: String,
    /// The text of an image is only a caption. The text of files has one path in each line.
    pub text: String,
    pub source: Source,
    /// Seconds since 1970, UTC.
    pub copied_at: i64,
    pub copy_count: i64,
    pub is_favorite: bool,
    pub is_pinned: bool,
    /// The ids of the groups.
    pub groups: Vec<Json>,
    pub note: String,
    /// Empty, or the kind of the secret.
    pub secret: String,
    pub picture: Option<PictureInfo>,
}

impl Clip {
    pub fn is_secret(&self) -> bool {
        !self.secret.is_empty()
    }

    fn is_protected(&self) -> bool {
        self.is_favorite || self.is_pinned
    }

    /// The fields without the id, for a file and for the page.
    fn fields(&self) -> Vec<(String, Json)> {
        let mut fields = vec![
            ("kind", Json::from(self.kind.as_str())),
            ("text", self.text.as_str().into()),
            ("source", self.source.name.as_str().into()),
            ("program", self.source.path.as_str().into()),
            ("copiedAt", (self.copied_at as f64).into()),
            ("copyCount", (self.copy_count as f64).into()),
            ("favorite", i32::from(self.is_favorite).into()),
            ("pinned", i32::from(self.is_pinned).into()),
            ("groups", self.groups.clone().into()),
            ("note", self.note.as_str().into()),
            ("secret", self.secret.as_str().into()),
        ];
        if let Some(picture) = &self.picture {
            fields.extend([("image", picture.hash.as_str().into()), ("width", picture.width.into()), ("height", picture.height.into())]);
        }
        fields.into_iter().map(|(name, value)| (name.to_string(), value)).collect()
    }

    /// The entry for the page. A secret entry goes without its text.
    pub fn for_page(&self) -> Json {
        let mut fields = self.fields();
        if self.is_secret() {
            fields.retain(|(name, _)| name != "text");
            fields.push(("length".to_string(), (self.text.encode_utf16().count() as f64).into()));
        }
        fields.push(("id".to_string(), self.id.as_str().into()));
        Json::Object(fields)
    }

    /// An entry of a file. None when a field that it needs is missing or wrong.
    fn read(saved: &Json, id: String, is_secret: bool) -> Option<Clip> {
        let text = |name: &str| match saved.get(name) {
            Some(Json::Text(text)) => Some(text.clone()),
            // The AutoHotkey version can write a text of digits as a number.
            Some(Json::Number(number)) => Some(number.to_string()),
            _ => None,
        };
        let whole = |name: &str| saved.number_of(name).filter(|number| number.fract() == 0.0).map(|number| number as i64);
        let (kind, content) = (text("kind")?, text("text")?);
        let picture = if kind == "image" { Some(PictureInfo { hash: text("image")?, width: whole("width")? as i32, height: whole("height")? as i32 }) } else { None };
        // An entry in the wrong file keeps the protection of the file it came from.
        let secret = match text("secret").unwrap_or_default() {
            _ if !is_secret => String::new(),
            secret if secret.is_empty() => "manual".to_string(),
            secret => secret,
        };
        Some(Clip {
            id,
            kind,
            text: content,
            source: Source { name: text("source").unwrap_or_default(), path: text("program").unwrap_or_default() },
            copied_at: whole("copiedAt").unwrap_or(0),
            copy_count: whole("copyCount").unwrap_or(1),
            is_favorite: is_true(saved.get("favorite")),
            is_pinned: is_true(saved.get("pinned")),
            groups: saved.get("groups").and_then(Json::list).unwrap_or_default().to_vec(),
            note: text("note").unwrap_or_default(),
            secret,
            picture,
        })
    }
}

/// True for the values that a page or a file means as "yes".
pub fn is_true(value: Option<&Json>) -> bool {
    match value {
        Some(Json::Bool(value)) => *value,
        Some(Json::Number(number)) => *number != 0.0,
        Some(Json::Text(text)) => is_on_text(text),
        _ => false,
    }
}

/// The salt and the hash of the password for secret entries, both in Base64.
#[derive(Clone, Debug, PartialEq)]
pub struct Password {
    pub salt: String,
    pub hash: String,
}

/// The user can take a delete back for this time, in seconds.
pub const UNDO_SECONDS: i64 = 600;
/// The store keeps not more than this number of deletes.
pub const UNDO_DELETES: usize = 20;

/// The entries of one delete of the user, newest first, until the user takes it back or its time ends.
pub struct Removal {
    /// The number of this delete in this run. The page knows a new delete by it.
    pub number: u64,
    /// Seconds since 1970, as `Clip::copied_at`.
    pub at: i64,
    pub clips: Vec<Clip>,
}

#[derive(Default)]
pub struct ClipboardStore {
    pub clips: Vec<Clip>,
    pub groups: Vec<Json>,
    pub password: Option<Password>,
    /// The deletes that the user can take back, the last one at the end. In memory only: the files never have them, and the end of the program forgets them.
    pub removed: Vec<Removal>,
    last_removal: u64,
    last_id: u64,
}

impl ClipboardStore {
    fn new_id(&mut self) -> String {
        self.last_id += 1;
        format!("c{}", self.last_id)
    }

    /// Records a copy and answers its id. The same content again moves the old entry to the top.
    pub fn add(&mut self, kind: &str, text: &str, source: Source, now: i64, secret: &str, picture: Option<PictureInfo>) -> String {
        let same = self.clips.iter().position(|clip| clip.kind == kind && match (&picture, &clip.picture) {
            (Some(new), Some(old)) => new.hash == old.hash,
            _ => clip.text == text,
        });
        let clip = match same {
            Some(place) => {
                let mut clip = self.clips.remove(place);
                clip.copied_at = now;
                clip.copy_count += 1;
                clip.source = source;
                clip
            }
            None => Clip { id: self.new_id(), kind: kind.to_string(), text: text.to_string(), source, copied_at: now, copy_count: 1, is_favorite: false, is_pinned: false, groups: Vec::new(), note: String::new(), secret: secret.to_string(), picture },
        };
        let id = clip.id.clone();
        self.clips.insert(0, clip);
        id
    }

    pub fn find(&self, id: &str) -> Option<&Clip> {
        self.clips.iter().find(|clip| clip.id == id)
    }

    /// Sets the fields that the user can change. Other names are ignored.
    pub fn change(&mut self, id: &str, fields: &Json) {
        let Some(clip) = self.clips.iter_mut().find(|clip| clip.id == id) else { return };
        if let Some(value) = fields.get("favorite") {
            clip.is_favorite = is_true(Some(value));
        }
        if let Some(value) = fields.get("pinned") {
            clip.is_pinned = is_true(Some(value));
        }
        if let Some(note) = fields.get("note").and_then(Json::text) {
            clip.note = note.to_string();
        }
        if let Some(text) = fields.get("text").and_then(Json::text) {
            clip.text = text.to_string();
        }
        if let Some(groups) = fields.get("groups") {
            clip.groups = groups.list().unwrap_or_default().to_vec();
        }
        if let Some(value) = fields.get("secret") {
            if !is_true(Some(value)) {
                clip.secret.clear();
            } else if clip.secret.is_empty() {
                clip.secret = "manual".to_string();
            }
        }
    }

    /// Removes the entries for which the answer is true, and tells how many.
    pub fn remove_where(&mut self, matches: impl Fn(&Clip) -> bool) -> usize {
        let before = self.clips.len();
        self.clips.retain(|clip| !matches(clip));
        before - self.clips.len()
    }

    /// Removes the oldest entries that are not protected, until not more than `limit` of them stay. With a kind it counts and removes only entries of that kind.
    pub fn trim(&mut self, limit: usize, kind: Option<&str>) -> usize {
        let (before, mut kept) = (self.clips.len(), 0);
        self.clips.retain(|clip| {
            if kind.is_some_and(|kind| clip.kind != kind) || clip.is_protected() {
                return true;
            }
            kept += 1;
            kept <= limit
        });
        before - self.clips.len()
    }

    /// Removes the secret entries that are older than this and not protected.
    pub fn expire(&mut self, now: i64, keep_seconds: i64) -> usize {
        self.remove_where(|clip| clip.is_secret() && !clip.is_protected() && now - clip.copied_at >= keep_seconds)
    }

    /// A delete of the user: removes the entries for which the answer is true, keeps them for `undo`, and tells how many.
    /// The limit and the cleanup of old secrets do not come here: nobody can take them back.
    pub fn delete_where(&mut self, now: i64, matches: impl Fn(&Clip) -> bool) -> usize {
        let (deleted, kept): (Vec<Clip>, Vec<Clip>) = std::mem::take(&mut self.clips).into_iter().partition(|clip| matches(clip));
        self.clips = kept;
        let count = deleted.len();
        if count > 0 {
            self.last_removal += 1;
            self.removed.push(Removal { number: self.last_removal, at: now, clips: deleted });
            let extra = self.removed.len().saturating_sub(UNDO_DELETES);
            self.removed.drain(..extra);
        }
        count
    }

    /// The delete of all entries that are not protected. The user can take it back.
    pub fn clear_unprotected(&mut self, now: i64) -> usize {
        self.delete_where(now, |clip| !clip.is_protected())
    }

    /// Forgets the deletes that are too old for `undo`. True when it forgot one: then their pictures can go.
    pub fn forget_old_deletes(&mut self, now: i64) -> bool {
        let before = self.removed.len();
        self.removed.retain(|removal| now - removal.at < UNDO_SECONDS);
        self.removed.len() != before
    }

    /// Takes the last delete back and tells how many entries came back. Each entry goes to its place by its time, with all its fields.
    pub fn undo(&mut self, now: i64) -> usize {
        self.forget_old_deletes(now);
        let Some(removal) = self.removed.pop() else { return 0 };
        let count = removal.clips.len();
        for clip in removal.clips {
            // After the entries of the same time, so entries of one delete keep their order.
            let place = self.clips.iter().position(|other| other.copied_at < clip.copied_at).unwrap_or(self.clips.len());
            self.clips.insert(place, clip);
        }
        count
    }

    /// The hash of each picture, with true when its entry is a secret. The pictures of the deletes that the user can take back are in it too, so their files stay as they are.
    pub fn pictures(&self) -> HashMap<String, bool> {
        let waiting = self.removed.iter().flat_map(|removal| &removal.clips);
        waiting.chain(&self.clips).filter_map(|clip| Some((clip.picture.as_ref()?.hash.clone(), clip.is_secret()))).collect()
    }

    pub fn has_secrets(&self) -> bool {
        self.clips.iter().any(Clip::is_secret)
    }

    /// The content of the history file, or of the file of the secret entries. Ids are not saved.
    pub fn content(&self, is_secret: bool) -> Json {
        let clips: Vec<Json> = self.clips.iter().filter(|clip| clip.is_secret() == is_secret).map(|clip| Json::Object(clip.fields())).collect();
        if is_secret {
            let password = self.password.as_ref().map_or(Json::from(""), |password| object([("salt", password.salt.as_str().into()), ("hash", password.hash.as_str().into())]));
            return object([("clips", clips.into()), ("password", password)]);
        }
        object([("clips", clips.into()), ("groups", self.groups.clone().into())])
    }

    /// Adds the content of one file. An entry with a missing or wrong field is left out.
    pub fn load(&mut self, content: &Json, is_secret: bool) {
        if is_secret {
            self.password = content.get("password").map(|saved| Password { salt: saved.text_of("salt").to_string(), hash: saved.text_of("hash").to_string() }).filter(|password| !password.salt.is_empty() && !password.hash.is_empty());
        } else if let Some(groups) = content.get("groups").and_then(Json::list) {
            self.groups = groups.to_vec();
        }
        for saved in content.get("clips").and_then(Json::list).unwrap_or_default() {
            let id = self.new_id();
            self.clips.extend(Clip::read(saved, id, is_secret));
        }
        // The two files load one after the other, so their entries mix here. Equal times keep their order.
        self.clips.sort_by_key(|clip| std::cmp::Reverse(clip.copied_at));
    }
}

fn trimmed(text: &str) -> &str {
    text.trim_matches([' ', '\t', '\r', '\n'])
}

fn starts_with_any_case(text: &str, start: &str) -> bool {
    text.get(..start.len()).is_some_and(|part| part.eq_ignore_ascii_case(start))
}

/// The kind of a copied text: link, color, code or text.
pub fn kind_of(text: &str) -> &'static str {
    const CODE_WORDS: [&str; 18] = ["function", "class", "def", "import", "from", "const", "let", "var", "return", "if", "for", "while", "public", "private", "static", "#include", "using", "package"];
    let text = trimmed(text);
    let is_link = ["http://", "https://", "www."].iter().any(|start| text.len() > start.len() && starts_with_any_case(text, start));
    if is_link && !text.contains(char::is_whitespace) {
        return "link";
    }
    if is_color(text) {
        return "color";
    }
    // Code has more than one line, and lines that end as code does or start with a code word.
    let line_ends = text.matches('\n').count();
    if line_ends > 0 {
        let ends = text.split('\n').filter(|line| ["{", "}", ";", "=>", ")", ":"].iter().any(|end| line.trim_end_matches([' ', '\t', '\r']).ends_with(end))).count();
        let words = text.split('\n').filter(|line| {
            let line = line.trim_start_matches([' ', '\t']);
            CODE_WORDS.iter().any(|word| line.strip_prefix(word).is_some_and(|rest| !rest.starts_with(|letter: char| letter.is_ascii_alphanumeric() || letter == '_')))
        }).count();
        if (ends + words) * 2 > line_ends {
            return "code";
        }
    }
    "text"
}

fn is_color(text: &str) -> bool {
    if let Some(digits) = text.strip_prefix('#') {
        return matches!(digits.len(), 3 | 6 | 8) && digits.chars().all(|digit| digit.is_ascii_hexdigit());
    }
    let Some((name, rest)) = text.split_once('(') else { return false };
    let Some(numbers) = rest.strip_suffix(')') else { return false };
    ["rgb", "rgba", "hsl", "hsla"].iter().any(|known| known.eq_ignore_ascii_case(name)) && !numbers.is_empty() && numbers.chars().all(|sign| sign.is_ascii_digit() || sign.is_whitespace() || ".,%/".contains(sign))
}

/// What happens after a screenshot. The picture is in the history and on the clipboard in any case.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum AfterScreenshot {
    /// The small preview in a corner of the screen.
    Thumbnail,
    Menu,
    /// The screenshot editor of Haribol.
    Edit,
    /// The first program of `ImageEditors`.
    Editor,
    Panel,
    Nothing,
}

/// The section `[Clipboard]` of the config file.
#[derive(Clone, Debug, PartialEq)]
pub struct ClipboardSettings {
    pub is_paused: bool,
    pub history_limit: usize,
    /// Zero records no pictures except the screenshots of Haribol.
    pub image_limit: usize,
    /// Program names in lower case and without `.exe`.
    pub excluded_programs: Vec<String>,
    pub encrypt_history: bool,
    pub detect_secrets: bool,
    /// None: secret entries stay.
    pub secret_keep: Option<i64>,
    pub unlock_minutes: u64,
    pub after_screenshot: AfterScreenshot,
    /// The command names of the small preview, with commas between them.
    pub thumb_commands: String,
    pub thumb_seconds: u64,
    /// The picture of all monitors behind a screenshot stays in memory this long. 0: it is not kept.
    pub frame_minutes: u64,
    pub thumb_corner: Corner,
    /// The name and the program of each editor for pictures.
    pub editors: Vec<(String, String)>,
    pub screenshot_folder: String,
    pub opens_at_mouse: bool,
    pub has_two_panes: bool,
}

impl ClipboardSettings {
    pub fn read(get: impl Fn(&str) -> Option<String>) -> ClipboardSettings {
        let text = |name: &str, default: &str| get(name).map_or_else(|| default.to_string(), |text| text.trim().to_string());
        let flag = |name: &str, default: bool| get(name).map_or(default, |text| is_on_text(&text));
        let number = |name: &str, default: usize, least: usize, most: usize| get(name).and_then(|text| text.trim().parse().ok()).unwrap_or(default).clamp(least, most);
        ClipboardSettings {
            is_paused: flag("Paused", false),
            history_limit: number("HistoryLimit", 500, 50, 2000),
            image_limit: number("ImageLimit", 100, 0, 500),
            excluded_programs: text("ExcludedPrograms", "KeePass.exe, KeePassXC.exe, 1Password.exe, Bitwarden.exe").split(',').map(|name| name.trim().to_lowercase()).filter(|name| !name.is_empty()).map(|name| name.strip_suffix(".exe").unwrap_or(&name).to_string()).collect(),
            encrypt_history: flag("EncryptHistory", false),
            detect_secrets: flag("DetectSecrets", true),
            secret_keep: match text("SecretKeep", "1d").to_lowercase().as_str() {
                "10m" => Some(600),
                "1h" => Some(3600),
                "1d" => Some(86400),
                "7d" => Some(604_800),
                "30d" => Some(2_592_000),
                _ => None,
            },
            unlock_minutes: number("SecretUnlockMinutes", 5, 1, 60) as u64,
            after_screenshot: match text("ScreenshotAfter", "thumbnail").to_lowercase().as_str() {
                "thumbnail" => AfterScreenshot::Thumbnail,
                "menu" => AfterScreenshot::Menu,
                "edit" => AfterScreenshot::Edit,
                "editor" => AfterScreenshot::Editor,
                "panel" => AfterScreenshot::Panel,
                _ => AfterScreenshot::Nothing,
            },
            thumb_commands: text("ThumbnailCommands", "edit, saveAs, panel, delete"),
            thumb_seconds: number("ThumbnailSeconds", 6, 2, 60) as u64,
            frame_minutes: number("ScreenshotFrameMinutes", 10, 0, 120) as u64,
            thumb_corner: Corner::read(&text("ThumbnailCorner", "bottomRight")),
            editors: editors(&text("ImageEditors", "Paint=mspaint.exe")),
            screenshot_folder: text("ScreenshotFolder", ""),
            opens_at_mouse: text("OpenAt", "edge").eq_ignore_ascii_case("mouse"),
            has_two_panes: flag("TwoPanes", false),
        }
    }
}

/// `Paint=mspaint.exe; GIMP=C:\GIMP\gimp.exe` as names and programs. A part without a name gets the name of its program file.
pub fn editors(setting: &str) -> Vec<(String, String)> {
    setting.split(';').filter_map(|part| {
        let (name, program) = part.split_once('=').unwrap_or(("", part));
        let (name, program) = (name.trim(), program.trim_matches([' ', '\t', '"']));
        if program.is_empty() {
            return None;
        }
        let file = program.rsplit(['\\', '/']).next().unwrap_or(program);
        let name = if name.is_empty() { file.rsplit_once('.').map_or(file, |(name, _)| name) } else { name };
        Some((name.to_string(), program.to_string()))
    }).collect()
}

/// The rectangle of the panel: next to the pointer, or at the right edge of the work area.
pub fn place_for(anchor: (i32, i32), area: Rect, scale: f64, is_at_mouse: bool, is_wide: bool) -> Rect {
    let scaled = |size: i32| (f64::from(size) * scale).round() as i32;
    let width = area.width.min(scaled(if is_wide { WIDE_WIDTH } else { WIDTH }));
    let (right, bottom) = (area.left + area.width, area.top + area.height);
    if !is_at_mouse {
        return Rect { left: right - width, top: area.top, width, height: area.height };
    }
    let height = area.height.min(scaled(MOUSE_HEIGHT));
    Rect { left: anchor.0.min(right - width).max(area.left), top: anchor.1.min(bottom - height).max(area.top), width, height }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn picture(hash: &str) -> Option<PictureInfo> {
        Some(PictureInfo { hash: hash.to_string(), width: 10, height: 12 })
    }

    #[test]
    fn a_text_has_a_kind() {
        for (text, kind) in [("https://example.com/a", "link"), ("WWW.example.com", "link"), ("https://a b", "text"), ("https://", "text"), ("#FfF", "color"), ("#12345", "text"), ("rgba(1, 2, 3, .5)", "color"), ("hsl()", "text"), ("if (a) {\n  b();\n}", "code"), ("function a\nreturn b", "code"), ("one\ntwo\nthree", "text"), ("classes are\nletters go", "text"), ("a line;", "text")] {
            assert_eq!(kind_of(text), kind, "{text}");
        }
    }

    #[test]
    fn a_repeated_copy_moves_to_the_top_and_the_limit_keeps_protected_entries() {
        let mut store = ClipboardStore::default();
        let first = store.add("text", "a", Source::default(), 1, "", None);
        store.add("text", "b", Source::default(), 2, "", None);
        store.add("text", "A", Source::default(), 3, "", None);
        assert_eq!(store.add("text", "a", Source::default(), 4, "", None), first);
        assert_eq!((store.clips.len(), store.clips[0].copy_count, store.clips[0].copied_at), (3, 2, 4));
        let old = store.clips[2].id.clone();
        store.change(&old, &object([("pinned", true.into()), ("note", "n".into()), ("copyCount", 9.into())]));
        assert_eq!((store.trim(1, None), store.clips.len(), store.clips[1].note.as_str(), store.clips[1].copy_count), (1, 2, "n", 1));
        assert_eq!((store.clear_unprotected(5), store.clips.len()), (1, 1));
    }

    #[test]
    fn the_user_can_take_a_delete_back_for_some_time() {
        let mut store = ClipboardStore::default();
        for (time, text) in [(10, "a"), (20, "b"), (20, "c"), (30, "d"), (40, "e")] {
            store.add("text", text, Source::default(), time, if text == "d" { "password" } else { "" }, None);
        }
        store.add("image", "Picture 10 x 12", Source::default(), 50, "manual", picture("h"));
        let texts = |store: &ClipboardStore| store.clips.iter().map(|clip| clip.text.clone()).collect::<Vec<_>>().join(" ");
        let id_of = |store: &ClipboardStore, text: &str| store.clips.iter().find(|clip| clip.text == text).unwrap().id.clone();
        let (before, changed) = (texts(&store), id_of(&store, "b"));
        store.change(&changed, &object([("favorite", true.into()), ("note", "n".into()), ("groups", vec![Json::from("g")].into())]));
        // Two deletes. The second one has a secret, a picture, and two entries of the same time.
        assert_eq!((store.delete_where(100, |clip| clip.text == "a"), store.delete_where(100, |_| false)), (1, 0));
        assert_eq!(store.delete_where(110, |clip| clip.text != "e"), 4);
        assert_eq!((texts(&store).as_str(), store.removed.len(), store.removed[1].number, store.removed[1].clips.len()), ("e", 2, 2, 4));
        // The files do not have the deleted entries, but the picture stays, protected as before.
        assert!(!store.content(false).write().contains("\"b\"") && !store.has_secrets());
        assert_eq!(store.pictures(), HashMap::from([("h".to_string(), true)]));
        // A new copy comes in between. The last delete comes back first, each entry at its place with its fields.
        store.add("text", "f", Source::default(), 115, "", None);
        assert_eq!((store.undo(120), texts(&store).as_str()), (4, "f Picture 10 x 12 e d c b"));
        let back = store.find(&changed).unwrap();
        assert_eq!((back.is_favorite, back.note.as_str(), back.groups.len(), store.find(&id_of(&store, "d")).unwrap().secret.as_str()), (true, "n", 1, "password"));
        assert_eq!((store.undo(130), texts(&store).as_str(), store.undo(130)), (1, "f Picture 10 x 12 e d c b a", 0));
        assert_eq!(before, "Picture 10 x 12 e d c b a");
        // After the time a delete cannot come back, and its picture is not wanted any more.
        store.delete_where(200, |clip| clip.picture.is_some());
        assert!(!store.forget_old_deletes(200 + UNDO_SECONDS - 1) && store.forget_old_deletes(200 + UNDO_SECONDS));
        assert_eq!((store.undo(900), store.pictures().len()), (0, 0));
        store.delete_where(1000, |clip| clip.text == "a");
        assert_eq!(store.undo(1000 + UNDO_SECONDS), 0);
        // Only the last deletes stay.
        for time in 0..UNDO_DELETES as i64 + 3 {
            store.add("text", "again", Source::default(), 2000 + time, "", None);
            store.delete_where(2000 + time, |clip| clip.text == "again");
        }
        assert_eq!((store.removed.len(), store.removed[0].number), (UNDO_DELETES, 8));
    }

    #[test]
    fn secrets_go_to_their_own_file_and_get_old() {
        let mut store = ClipboardStore { groups: vec!["g".into()], password: Some(Password { salt: "s".to_string(), hash: "h".to_string() }), ..ClipboardStore::default() };
        store.add("text", "plain", Source { name: "Code".to_string(), path: "C:\\Code.exe".to_string() }, 10, "", None);
        store.add("text", "пароль", Source::default(), 20, "password", None);
        let page = store.clips[0].for_page();
        assert_eq!((page.get("text"), page.number_of("length"), page.text_of("id")), (None, Some(6.0), "c2"));
        let (plain, secret) = (store.content(false), store.content(true));
        assert!(!plain.write().contains("пароль") && !secret.write().contains("plain"));
        let mut loaded = ClipboardStore::default();
        loaded.load(&plain, false);
        loaded.load(&secret, true);
        assert_eq!((loaded.clips.len(), loaded.clips[0].secret.as_str(), &loaded.clips[1].source, &loaded.groups, &loaded.password), (2, "password", &store.clips[1].source, &store.groups, &store.password));
        assert_eq!((loaded.expire(100, 81), loaded.expire(100, 80), loaded.has_secrets()), (0, 1, false));
        // An entry in the file of the secrets stays a secret, and one in the other file is none.
        loaded.load(&plain, true);
        loaded.load(&secret, false);
        assert_eq!(loaded.clips.iter().map(|clip| (clip.text.as_str(), clip.secret.as_str())).collect::<Vec<_>>(), [("пароль", ""), ("plain", ""), ("plain", "manual")]);
    }

    #[test]
    fn pictures_have_their_own_limit() {
        let mut store = ClipboardStore::default();
        for (time, hash) in [(1, "a"), (2, "b"), (3, "c"), (4, "a")] {
            store.add("image", "Picture 10 x 12", Source::default(), time, "", picture(hash));
        }
        store.add("text", "plain", Source::default(), 5, "", None);
        assert_eq!((store.clips.len(), store.trim(2, Some("image"))), (4, 1));
        let id = store.clips[1].id.clone();
        store.change(&id, &object([("secret", 1.into())]));
        assert_eq!(store.pictures(), HashMap::from([("a".to_string(), true), ("c".to_string(), false)]));
        let mut loaded = ClipboardStore::default();
        loaded.load(&store.content(true), true);
        assert_eq!(loaded.clips[0].picture, picture("a"));
        loaded.load(&object([("clips", vec![object([("kind", "image".into()), ("text", "no file".into())])].into())]), false);
        assert_eq!(loaded.clips.len(), 1);
    }

    #[test]
    fn the_settings_have_the_defaults_of_the_other_version() {
        let settings = ClipboardSettings::read(|_| None);
        assert_eq!((settings.history_limit, settings.image_limit, settings.secret_keep, settings.unlock_minutes, settings.after_screenshot), (500, 100, Some(86400), 5, AfterScreenshot::Thumbnail));
        assert_eq!((settings.thumb_commands.as_str(), settings.thumb_seconds, settings.thumb_corner), ("edit, saveAs, panel, delete", 6, Corner { is_left: false, is_top: false }));
        assert_eq!((settings.excluded_programs[0].as_str(), settings.editors[0].0.as_str(), settings.detect_secrets, settings.is_paused), ("keepass", "Paint", true, false));
        let settings = ClipboardSettings::read(|name| Some(match name { "HistoryLimit" => "9", "SecretKeep" => "never", "OpenAt" => "mouse", "ImageEditors" => "\"C:\\My Tools\\edit.exe\";; Empty=", _ => "1" }.to_string()));
        assert_eq!((settings.history_limit, settings.secret_keep, settings.opens_at_mouse), (50, None, true));
        assert_eq!(settings.editors, [("edit".to_string(), "C:\\My Tools\\edit.exe".to_string())]);
        let settings = ClipboardSettings::read(|name| Some(match name { "ScreenshotAfter" => " Edit ", "ThumbnailSeconds" => "900", "ThumbnailCorner" => "topLeft", _ => "" }.to_string()));
        assert_eq!((settings.after_screenshot, settings.thumb_seconds, settings.thumb_corner, settings.thumb_commands.as_str()), (AfterScreenshot::Edit, 60, Corner { is_left: true, is_top: true }, ""));
    }

    #[test]
    fn the_panel_stays_in_the_work_area() {
        let area = Rect { left: 0, top: 0, width: 1920, height: 1040 };
        assert_eq!(place_for((5, 5), area, 1.0, false, false), Rect { left: 1540, top: 0, width: 380, height: 1040 });
        assert_eq!(place_for((1900, 1000), area, 1.0, true, false), Rect { left: 1540, top: 420, width: 380, height: 620 });
        assert_eq!(place_for((100, 50), area, 1.5, true, true), Rect { left: 100, top: 50, width: 1440, height: 930 });
        assert_eq!(place_for((-700, 0), Rect { left: -800, top: 0, width: 800, height: 600 }, 1.0, false, true), Rect { left: -800, top: 0, width: 800, height: 600 });
    }
}