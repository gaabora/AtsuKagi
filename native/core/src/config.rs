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

    pub fn get(&self, section: &str, key: &str) -> Option<&str> {
        self.section(section).iter().find(|(known, _)| known.eq_ignore_ascii_case(key)).map(|(_, value)| value.as_str())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sections_keep_their_lines_in_order() {
        let ini = Ini::parse("; a comment\n[GENERAL]\nDebugLevel=4\nSuspendAppHotkey = ^#!Esc\n\n[HOTKEYS]\n>!;=RemapKeyTo(NumpadSub)\n#Esc=Run(\"scrnsave.scr /s\")\n>!.=RemapKeyTo(NumpadDot)\n");
        assert_eq!(ini.get("general", "suspendapphotkey"), Some("^#!Esc"));
        assert_eq!(ini.section("HOTKEYS"), [(">!;".to_string(), "RemapKeyTo(NumpadSub)".to_string()), ("#Esc".to_string(), "Run(\"scrnsave.scr /s\")".to_string()), (">!.".to_string(), "RemapKeyTo(NumpadDot)".to_string())]);
        assert!(ini.section("Missing").is_empty());
        assert_eq!(ini.get("HOTKEYS", "F1"), None);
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
