//! The icons that other programs put into the tray, for the tray island. `windows/src/tray_host.rs` receives their messages; the rules are here.
//! Only the calls of the programs (`Shell_NotifyIcon`, `NOTIFYICONDATA`) are documented by Microsoft. The message between them and the taskbar is not: its layout is the one that `Notice::parse` reads.

use std::sync::Arc;

pub const NIM_ADD: u32 = 0;
pub const NIM_MODIFY: u32 = 1;
pub const NIM_DELETE: u32 = 2;
pub const NIM_SETVERSION: u32 = 4;
const NIF_MESSAGE: u32 = 0x01;
pub const NIF_ICON: u32 = 0x02;
const NIF_TIP: u32 = 0x04;
const NIF_STATE: u32 = 0x08;
const NIF_GUID: u32 = 0x20;
const NIF_SHOWTIP: u32 = 0x80;
const NIS_HIDDEN: u32 = 1;
/// The first number of the message.
const SIGNATURE: u32 = 0x3475_3423;

const WM_MOUSEMOVE: u32 = 0x0200;
const WM_LBUTTONDOWN: u32 = 0x0201;
const WM_LBUTTONUP: u32 = 0x0202;
const WM_LBUTTONDBLCLK: u32 = 0x0203;
const WM_RBUTTONDOWN: u32 = 0x0204;
const WM_RBUTTONUP: u32 = 0x0205;
const WM_MBUTTONDOWN: u32 = 0x0207;
const WM_MBUTTONUP: u32 = 0x0208;
const WM_CONTEXTMENU: u32 = 0x007B;
const NIN_SELECT: u32 = 0x0400;
const NIN_POPUPOPEN: u32 = 0x0406;
const NIN_POPUPCLOSE: u32 = 0x0407;

/// One call of a program: SHELLTRAYDATA with a NOTIFYICONDATAW. The handles in it have 32 bits, also from a 64 bit program.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Notice {
    pub command: u32,
    pub window: u32,
    pub id: u32,
    pub flags: u32,
    pub callback: u32,
    pub icon: u32,
    pub tip: String,
    state: u32,
    state_mask: u32,
    version: u32,
    guid: [u8; 16],
}

impl Notice {
    /// None for another message. A field beyond the end of a short message is empty.
    pub fn parse(bytes: &[u8]) -> Option<Notice> {
        let number = |place: usize| bytes.get(place..place + 4).map_or(0, |part| u32::from_le_bytes([part[0], part[1], part[2], part[3]]));
        // The data of the program begin after two numbers.
        const DATA: usize = 8;
        if bytes.len() < DATA + 24 || number(0) != SIGNATURE {
            return None;
        }
        let units: Vec<u16> = bytes.get(DATA + 24..(DATA + 280).min(bytes.len())).unwrap_or_default().as_chunks::<2>().0.iter().map(|pair| u16::from_le_bytes(*pair)).take_while(|unit| *unit != 0).collect();
        let mut guid = [0u8; 16];
        if let Some(part) = bytes.get(DATA + 936..DATA + 952) {
            guid.copy_from_slice(part);
        }
        Some(Notice {
            command: number(4),
            window: number(DATA + 4),
            id: number(DATA + 8),
            flags: number(DATA + 12),
            callback: number(DATA + 16),
            icon: number(DATA + 20),
            tip: String::from_utf16_lossy(&units),
            state: number(DATA + 280),
            state_mask: number(DATA + 284),
            version: number(DATA + 800),
            guid,
        })
    }

    fn guid(&self) -> Option<[u8; 16]> {
        (self.flags & NIF_GUID != 0 && self.guid != [0; 16]).then_some(self.guid)
    }
}

/// The pixels of an icon: red, green, blue and alpha, the top line first. A copy, because the program can destroy its icon at any time.
#[derive(Debug, PartialEq, Eq)]
pub struct Picture {
    pub side: i32,
    pub pixels: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrayIcon {
    pub window: u32,
    id: u32,
    guid: Option<[u8; 16]>,
    callback: u32,
    pub picture: Option<Arc<Picture>>,
    pub tip: String,
    /// The program took the icon away for some time.
    is_off: bool,
    version: u32,
    shows_tip: bool,
    /// The file name of the program in lower case.
    program: String,
}

/// What the user does over an icon.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Gesture {
    Click,
    DoubleClick,
    RightClick,
    MiddleClick,
    Move,
    /// The pointer rests on the icon, and it goes away again.
    Rest,
    Leave,
}

impl TrayIcon {
    /// The name of the icon in the setting `HiddenIcons`. It must be the same after a new start of the program, so it has no window number.
    pub fn key(&self) -> String {
        match self.guid {
            Some(guid) => format!("{}#{}", self.program, guid.iter().map(|byte| format!("{byte:02x}")).collect::<String>()),
            None => format!("{}#{}", self.program, self.id),
        }
    }

    /// The first line of its text, or the name of its program.
    pub fn name(&self) -> &str {
        let line = self.tip.lines().map(str::trim).find(|line| !line.is_empty());
        line.unwrap_or_else(|| self.program.strip_suffix(".exe").unwrap_or(&self.program))
    }

    /// The text under the pointer. None: the program shows a window of its own, or there is no text.
    pub fn tip(&self) -> Option<&str> {
        (!self.tip.trim().is_empty() && (self.version < 4 || self.shows_tip)).then(|| self.tip.trim())
    }

    /// The messages for the window of the icon: number, wparam and lparam, in the form of the version that the program asked for.
    pub fn messages(&self, gesture: Gesture, point: (i32, i32)) -> Vec<(u32, usize, isize)> {
        let is_new = self.version >= 3;
        let (events, late): (&[u32], u32) = match gesture {
            Gesture::Click => (&[WM_LBUTTONDOWN, WM_LBUTTONUP], NIN_SELECT),
            Gesture::DoubleClick => (&[WM_LBUTTONDBLCLK, WM_LBUTTONUP], NIN_SELECT),
            Gesture::RightClick => (&[WM_RBUTTONDOWN, WM_RBUTTONUP], WM_CONTEXTMENU),
            Gesture::MiddleClick => (&[WM_MBUTTONDOWN, WM_MBUTTONUP], 0),
            Gesture::Move => (&[WM_MOUSEMOVE], 0),
            Gesture::Rest => (&[], if self.version >= 4 { NIN_POPUPOPEN } else { 0 }),
            Gesture::Leave => (&[], if self.version >= 4 { NIN_POPUPCLOSE } else { 0 }),
        };
        if self.callback == 0 {
            return Vec::new();
        }
        let encode = |event: u32| {
            if self.version >= 4 {
                let place = (point.0 as u32 & 0xFFFF) | (point.1 as u32 & 0xFFFF) << 16;
                (self.callback, place as usize, (event | (self.id & 0xFFFF) << 16) as i32 as isize)
            } else {
                (self.callback, self.id as usize, event as isize)
            }
        };
        events.iter().copied().chain((is_new && late != 0).then_some(late)).map(encode).collect()
    }
}

/// The icons in the order in which they came.
#[derive(Clone, Debug, Default)]
pub struct TrayIcons {
    icons: Vec<TrayIcon>,
}

impl TrayIcons {
    /// Does one call of a program. `picture` is the copy of its icon, `program` the file name of the program. The answer is the one for the program: false for an icon that is not here.
    pub fn apply(&mut self, notice: &Notice, picture: Option<Arc<Picture>>, program: &str) -> bool {
        let guid = notice.guid();
        let place = self.icons.iter().position(|icon| match guid {
            Some(guid) => icon.guid == Some(guid),
            None => icon.window == notice.window && icon.id == notice.id,
        });
        match (notice.command, place) {
            (NIM_DELETE, Some(place)) => {
                self.icons.remove(place);
                true
            }
            (NIM_SETVERSION, Some(place)) => {
                self.icons[place].version = notice.version;
                true
            }
            (NIM_ADD | NIM_MODIFY, _) => {
                // A change of an icon that came before Haribol started adds it here too, when it can show.
                if place.is_none() && notice.command == NIM_MODIFY && picture.is_none() {
                    return false;
                }
                let place = place.unwrap_or_else(|| {
                    self.icons.push(TrayIcon { window: notice.window, id: notice.id, guid, callback: 0, picture: None, tip: String::new(), is_off: false, version: 0, shows_tip: false, program: program.to_ascii_lowercase() });
                    self.icons.len() - 1
                });
                let icon = &mut self.icons[place];
                if notice.command == NIM_ADD {
                    // A program that started again has a new window and the same GUID.
                    (icon.window, icon.id) = (notice.window, notice.id);
                }
                if notice.flags & NIF_MESSAGE != 0 {
                    icon.callback = notice.callback;
                }
                if notice.flags & NIF_ICON != 0 {
                    icon.picture = picture;
                }
                if notice.flags & NIF_TIP != 0 {
                    icon.tip = notice.tip.clone();
                    icon.shows_tip = notice.flags & NIF_SHOWTIP != 0;
                }
                if notice.flags & NIF_STATE != 0 && notice.state_mask & NIS_HIDDEN != 0 {
                    icon.is_off = notice.state & NIS_HIDDEN != 0;
                }
                true
            }
            _ => false,
        }
    }

    /// A program that ended without a word leaves its icons. True when one went away.
    pub fn forget_closed(&mut self, is_open: impl Fn(u32) -> bool) -> bool {
        let count = self.icons.len();
        self.icons.retain(|icon| is_open(icon.window));
        self.icons.len() != count
    }

    /// The icons that can show.
    pub fn shown(&self) -> Vec<TrayIcon> {
        self.icons.iter().filter(|icon| !icon.is_off && icon.picture.is_some()).cloned().collect()
    }
}

/// A list of icons by their keys: the setting `HiddenIcons`, the icons behind the arrow, and `IconOrder`, the order of the icons.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct IconKeys(Vec<String>);

impl IconKeys {
    pub fn parse(text: &str) -> IconKeys {
        IconKeys(text.split('|').map(|key| key.trim().to_ascii_lowercase()).filter(|key| !key.is_empty()).collect())
    }

    /// No file name can have the sign `|`.
    pub fn text(&self) -> String {
        self.0.join("|")
    }

    fn place(&self, key: &str) -> Option<usize> {
        self.0.iter().position(|known| known == key)
    }

    pub fn set(&mut self, key: &str, is_in: bool) {
        self.0.retain(|known| known != key);
        if is_in {
            self.0.push(key.to_string());
        }
    }

    /// The new order after a drop. `hidden` and `shown` are the keys on both sides with the moved icon at its new place, which is `moved`: the side (true for the hidden one) and the place there. An icon of a program that is closed stays behind the icon that was before it.
    pub fn arrange(&mut self, hidden: &[String], shown: &[String], moved: (bool, usize)) {
        let at = if moved.0 { moved.1 } else { hidden.len() + moved.1 };
        let keys: Vec<&String> = hidden.iter().chain(shown).collect();
        let Some(moved) = keys.get(at).copied() else {
            return;
        };
        let mut list: Vec<String> = Vec::new();
        for (place, key) in keys.iter().enumerate() {
            // Two icons of a program can have the same key. They stay together, at the place of the moved one.
            if (*key != moved || place == at) && !list.contains(key) {
                list.push(key.to_string());
            }
        }
        for (place, key) in self.0.iter().enumerate() {
            if !list.contains(key) {
                let before = self.0[..place].iter().rev().find(|known| *known != moved);
                let after = before.and_then(|before| list.iter().position(|known| known == before)).map_or(0, |place| place + 1);
                list.insert(after, key.clone());
            }
        }
        self.0 = list;
    }
}

/// The icons on the hidden side and on the side that stays, by their place in `keys`. An icon without a saved place comes next to the arrow, which is between the two sides.
pub fn sides(keys: &[String], hidden: &IconKeys, order: &IconKeys) -> (Vec<usize>, Vec<usize>) {
    let (mut away, mut shown): (Vec<usize>, Vec<usize>) = (0..keys.len()).partition(|place| hidden.place(&keys[*place]).is_some());
    away.sort_by_key(|place| order.place(&keys[*place]).unwrap_or(usize::MAX));
    shown.sort_by_key(|place| order.place(&keys[*place]).map_or(0, |place| place + 1));
    (away, shown)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn message(command: u32, window: u32, id: u32, flags: u32, tip: &str) -> Vec<u8> {
        let mut bytes = vec![0u8; 8 + 956];
        let mut put = |place: usize, value: u32| bytes[place..place + 4].copy_from_slice(&value.to_le_bytes());
        for (place, value) in [(0, SIGNATURE), (4, command), (8, 956), (12, window), (16, id), (20, flags), (24, 0x8001), (28, 77)] {
            put(place, value);
        }
        for (place, unit) in tip.encode_utf16().enumerate() {
            bytes[32 + place * 2..34 + place * 2].copy_from_slice(&unit.to_le_bytes());
        }
        bytes
    }

    fn picture() -> Option<Arc<Picture>> {
        Some(Arc::new(Picture { side: 1, pixels: vec![1, 2, 3, 255] }))
    }

    fn with_version(mut bytes: Vec<u8>, version: u32) -> Vec<u8> {
        bytes[808..812].copy_from_slice(&version.to_le_bytes());
        bytes
    }

    fn icons(tip: &str, version: u32) -> TrayIcons {
        let mut icons = TrayIcons::default();
        assert!(icons.apply(&Notice::parse(&message(NIM_ADD, 5, 9, 7, tip)).unwrap(), picture(), "Chat.EXE"));
        assert!(icons.apply(&Notice::parse(&with_version(message(NIM_SETVERSION, 5, 9, 0, ""), version)).unwrap(), None, ""));
        icons
    }

    #[test]
    fn a_message_is_read_and_a_foreign_or_short_one_is_no_problem() {
        let notice = Notice::parse(&message(NIM_ADD, 5, 9, 7, "Чат: 2")).unwrap();
        assert_eq!((notice.window, notice.id, notice.callback, notice.icon, notice.tip.as_str()), (5, 9, 0x8001, 77, "Чат: 2"));
        assert_eq!(Notice::parse(&[0; 964]), None);
        assert_eq!(Notice::parse(&message(0, 1, 1, 1, "")[..20]), None);
        assert_eq!(Notice::parse(&message(0, 5, 1, 1, "abc")[..36]).unwrap().tip, "ab");
    }

    #[test]
    fn an_icon_comes_changes_hides_and_goes() {
        let mut icons = icons("Chat\nonline", 0);
        assert_eq!((icons.shown().len(), icons.shown()[0].name(), icons.shown()[0].key().as_str()), (1, "Chat", "chat.exe#9"));
        // Only the text changes.
        assert!(icons.apply(&Notice::parse(&message(NIM_MODIFY, 5, 9, NIF_TIP, "Away")).unwrap(), None, ""));
        assert_eq!((icons.shown()[0].name(), icons.shown()[0].picture.is_some()), ("Away", true));
        let mut off = message(NIM_MODIFY, 5, 9, NIF_STATE, "");
        off[288] = 1;
        off[292] = 1;
        icons.apply(&Notice::parse(&off).unwrap(), None, "");
        assert!(icons.shown().is_empty());
        assert!(icons.apply(&Notice::parse(&message(NIM_DELETE, 5, 9, 0, "")).unwrap(), None, ""));
        assert!(!icons.apply(&Notice::parse(&message(NIM_DELETE, 5, 9, 0, "")).unwrap(), None, ""));
    }

    #[test]
    fn a_change_of_an_unknown_icon_adds_it_only_with_a_picture() {
        let mut icons = TrayIcons::default();
        let change = Notice::parse(&message(NIM_MODIFY, 5, 9, 7, "x")).unwrap();
        assert!(!icons.apply(&change, None, "a.exe") && icons.apply(&change, picture(), "a.exe"));
        assert!(!icons.forget_closed(|window| window == 5) && icons.forget_closed(|_| false) && icons.shown().is_empty());
    }

    #[test]
    fn a_program_that_started_again_keeps_the_place_of_its_guid() {
        let mut icons = TrayIcons::default();
        for window in [5, 6] {
            let mut bytes = message(NIM_ADD, window, 1, 7 | NIF_GUID, "x");
            bytes[944] = 0xAB;
            icons.apply(&Notice::parse(&bytes).unwrap(), picture(), "a.exe");
        }
        assert_eq!((icons.shown().len(), icons.shown()[0].window), (1, 6));
        assert!(icons.shown()[0].key().starts_with("a.exe#ab00"));
    }

    #[test]
    fn a_click_has_the_form_of_the_version() {
        let old = icons("x", 0).shown().remove(0);
        assert_eq!(old.messages(Gesture::Click, (10, 20)), [(0x8001, 9, 0x201), (0x8001, 9, 0x202)]);
        assert_eq!((old.messages(Gesture::RightClick, (0, 0)).len(), old.messages(Gesture::Rest, (0, 0)).len(), old.tip()), (2, 0, Some("x")));
        let middle = icons("x", 3).shown().remove(0);
        assert_eq!(middle.messages(Gesture::RightClick, (0, 0))[2], (0x8001, 9, 0x7B));
        let new = icons("x", 4).shown().remove(0);
        // A monitor on the left of the primary one has negative places.
        assert_eq!(new.messages(Gesture::Click, (-2, 20))[2], (0x8001, 0x0014_FFFE, 0x0009_0400));
        assert_eq!((new.messages(Gesture::Rest, (0, 0)), new.tip()), (vec![(0x8001, 0, 0x0009_0406)], None));
    }

    fn keys(text: &str) -> Vec<String> {
        text.split_whitespace().map(str::to_string).collect()
    }

    #[test]
    fn hidden_icons_are_known_by_their_program() {
        let key = icons("x", 0).shown().remove(0).key();
        let mut hidden = IconKeys::parse(" | Other.exe#1 ");
        assert_eq!(hidden.place(&key), None);
        hidden.set(&key, true);
        hidden.set(&key, true);
        assert_eq!((hidden.text().as_str(), IconKeys::parse(&hidden.text()).place(&key)), ("other.exe#1|chat.exe#9", Some(1)));
        hidden.set(&key, false);
        assert_eq!(hidden.text(), "other.exe#1");
    }

    #[test]
    fn the_icons_have_the_saved_order_and_a_new_one_is_next_to_the_arrow() {
        let sides = |hidden: &str, order: &str| {
            let all = keys("a b c d e");
            let (hidden, shown) = sides(&all, &IconKeys::parse(hidden), &IconKeys::parse(order));
            let text = |places: Vec<usize>| places.into_iter().map(|place| all[place].as_str()).collect::<Vec<_>>().join(" ");
            (text(hidden), text(shown))
        };
        assert_eq!(sides("", ""), (String::new(), "a b c d e".to_string()));
        assert_eq!(sides("b|d", "d|e|x|a"), ("d b".to_string(), "c e a".to_string()));
    }

    #[test]
    fn a_drop_saves_the_order_and_a_closed_program_keeps_its_place() {
        let mut order = IconKeys::default();
        order.arrange(&keys("h"), &keys("b a c"), (false, 0));
        assert_eq!(order.text(), "h|b|a|c");
        // x and y are closed now. The icon c goes to the hidden side.
        let mut order = IconKeys::parse("x|h|a|y|c|b");
        order.arrange(&keys("c h"), &keys("a b"), (true, 0));
        assert_eq!(order.text(), "x|c|h|a|y|b");
        // The icon before a closed one moves away, and the closed one stays.
        let mut order = IconKeys::parse("a|b|y|c");
        order.arrange(&[], &keys("a c b"), (false, 2));
        assert_eq!(order.text(), "a|y|c|b");
        // Two icons with one key.
        let mut order = IconKeys::default();
        order.arrange(&[], &keys("t a b t"), (false, 3));
        assert_eq!(order.text(), "a|b|t");
    }
}
