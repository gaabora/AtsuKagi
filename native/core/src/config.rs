//! The text of the config file: sections in brackets and `key=value` lines. A line that starts with `;` is a comment.

/// Reads the bytes of a text file: UTF-16 or UTF-8 with a byte order mark, or UTF-8 without one.
pub fn decode(bytes: &[u8]) -> String {
    let pairs = |chunk: &[u8], little: bool| if little { u16::from_le_bytes([chunk[0], chunk[1]]) } else { u16::from_be_bytes([chunk[0], chunk[1]]) };
    match bytes {
        [0xFF, 0xFE, rest @ ..] => String::from_utf16_lossy(&rest.as_chunks::<2>().0.iter().map(|chunk| pairs(chunk, true)).collect::<Vec<u16>>()),
        [0xFE, 0xFF, rest @ ..] => String::from_utf16_lossy(&rest.as_chunks::<2>().0.iter().map(|chunk| pairs(chunk, false)).collect::<Vec<u16>>()),
        [0xEF, 0xBB, 0xBF, rest @ ..] => String::from_utf8_lossy(rest).into_owned(),
        _ => String::from_utf8_lossy(bytes).into_owned(),
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Section {
    pub name: String,
    /// The lines in file order. The key is the text before the first `=`.
    pub entries: Vec<(String, String)>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Ini {
    pub sections: Vec<Section>,
}

impl Ini {
    pub fn parse(text: &str) -> Ini {
        let mut sections: Vec<Section> = Vec::new();
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with(';') {
                continue;
            }
            if line.starts_with('[') && line.ends_with(']') {
                sections.push(Section { name: line[1..line.len() - 1].trim().to_string(), entries: Vec::new() });
                continue;
            }
            if let (Some(section), Some((key, value))) = (sections.last_mut(), line.split_once('=')) {
                section.entries.push((key.trim().to_string(), value.trim().to_string()));
            }
        }
        Ini { sections }
    }

    /// The entries of a section, or an empty list. Upper and lower case of the name are the same.
    pub fn section(&self, name: &str) -> &[(String, String)] {
        self.sections.iter().find(|section| section.name.eq_ignore_ascii_case(name)).map_or(&[], |section| &section.entries)
    }

    /// A new value for a key, after the same change of the file.
    pub fn set(&mut self, section: &str, key: &str, value: &str) {
        let place = self.sections.iter().position(|known| known.name.eq_ignore_ascii_case(section)).unwrap_or_else(|| {
            self.sections.push(Section { name: section.to_string(), entries: Vec::new() });
            self.sections.len() - 1
        });
        let entries = &mut self.sections[place].entries;
        match entries.iter_mut().find(|(known, _)| known.eq_ignore_ascii_case(key)) {
            Some(entry) => entry.1 = value.to_string(),
            None => entries.push((key.to_string(), value.to_string())),
        }
    }

    pub fn remove(&mut self, section: &str, key: &str) {
        for known in self.sections.iter_mut().filter(|known| known.name.eq_ignore_ascii_case(section)) {
            known.entries.retain(|(name, _)| !name.eq_ignore_ascii_case(key));
        }
    }

    pub fn get(&self, section: &str, key: &str) -> Option<&str> {
        self.section(section).iter().find(|(known, _)| known.eq_ignore_ascii_case(key)).map(|(_, value)| value.as_str())
    }
}

/// Tells when a file changed and is quiet again. Another program can write a file in more than one step, so a change counts only when two looks in a row find the same state.
pub struct FileWatch<State> {
    known: State,
    seen: State,
}

impl<State: Clone + PartialEq> FileWatch<State> {
    /// `state` is anything that differs after a change, for example the time and the size of the file.
    pub fn new(state: State) -> FileWatch<State> {
        FileWatch { known: state.clone(), seen: state }
    }

    /// One look. True once for each change.
    pub fn look(&mut self, state: State) -> bool {
        let is_quiet = state == self.seen;
        self.seen = state;
        if !is_quiet || self.seen == self.known {
            return false;
        }
        self.known = self.seen.clone();
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_file_change_counts_once_and_only_when_the_file_is_quiet() {
        let mut watch = FileWatch::new(1);
        assert_eq!([1, 2, 3, 3, 3, 4, 3, 3, 5, 5].map(|state| watch.look(state)), [false, false, false, true, false, false, false, false, false, true]);
    }

    #[test]
    fn sections_keep_their_lines_in_order() {
        let ini = Ini::parse("; a comment\n[GENERAL]\nDebugLevel=4\nSuspendAppHotkey = ^#!Esc\n\n[HOTKEYS]\n>!;=RemapKeyTo(NumpadSub)\n#Esc=Run(\"scrnsave.scr /s\")\n>!.=RemapKeyTo(NumpadDot)\n");
        assert_eq!(ini.get("general", "suspendapphotkey"), Some("^#!Esc"));
        assert_eq!(ini.section("HOTKEYS"), [(">!;".to_string(), "RemapKeyTo(NumpadSub)".to_string()), ("#Esc".to_string(), "Run(\"scrnsave.scr /s\")".to_string()), (">!.".to_string(), "RemapKeyTo(NumpadDot)".to_string())]);
        assert!(ini.section("Missing").is_empty());
        assert_eq!(ini.get("HOTKEYS", "F1"), None);
        let mut ini = ini;
        ini.set("general", "debuglevel", "1");
        ini.set("New", "Key", "a");
        assert_eq!((ini.get("GENERAL", "DebugLevel"), ini.get("New", "Key"), ini.section("GENERAL").len()), (Some("1"), Some("a"), 2));
    }

    #[test]
    fn text_files_are_read_in_three_encodings() {
        let text = "[A]\nключ=значение\n";
        let utf16: Vec<u8> = [0xFF, 0xFE].into_iter().chain(text.encode_utf16().flat_map(u16::to_le_bytes)).collect();
        let utf8_marked: Vec<u8> = [0xEF, 0xBB, 0xBF].into_iter().chain(text.bytes()).collect();
        for bytes in [utf16, utf8_marked, text.as_bytes().to_vec()] {
            assert_eq!(Ini::parse(&decode(&bytes)).get("A", "ключ"), Some("значение"));
        }
    }
}
