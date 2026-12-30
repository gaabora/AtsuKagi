//! Short messages for the user: a tip near the pointer, a notice, and a menu of choices. Each operating system has its own windows for them.

/// Shows text to the user. A tip and a notice never take the keyboard focus.
pub trait Notices {
    /// A small text near the pointer that goes away after this time.
    fn tip(&self, text: &str, milliseconds: u32);
    /// The same tip at the text cursor of the program that has the keyboard. It is near the pointer when the program does not tell where its text cursor is.
    fn tip_at_caret(&self, text: &str, milliseconds: u32) {
        self.tip(text, milliseconds);
    }
    /// A larger text that the user has time to read.
    fn info(&self, text: &str);
    /// A note in the corner of the screen. A click on it closes it and runs `on_click`, on a thread of the backend.
    fn note(&self, title: &str, text: &str, milliseconds: u32, on_click: Box<dyn FnOnce() + Send>);
    /// The same note with a bar under its text, and without an action for a click.
    fn note_with_bar(&self, title: &str, text: &str, milliseconds: u32, _bar: Bar) {
        self.note(title, text, milliseconds, Box::new(|| {}));
    }
    /// A menu at the pointer. An empty line is a separator. The answer is the place of the chosen line, or None when the user closes the menu.
    fn choose(&self, lines: &[&str]) -> Option<usize>;
}

/// A part of a whole, for example the charge of the battery, as a bar in a note.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Bar {
    /// From 0 to 100.
    pub percent: u8,
    pub urgency: Urgency,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Urgency {
    Normal,
    Warning,
    Critical,
}

impl Urgency {
    /// 0xRRGGBB, the colors of `plugins/Automations/WindowsAutomationOsd.ahk`.
    pub fn color(self) -> u32 {
        match self {
            Urgency::Normal => 0x4CC2FF,
            Urgency::Warning => 0xF5A524,
            Urgency::Critical => 0xE5484D,
        }
    }
}

/// A text for one line of a note: a long title of a window gets three dots at its end.
pub fn short(text: &str, limit: usize) -> String {
    if text.chars().count() <= limit {
        return text.to_string();
    }
    text.chars().take(limit.saturating_sub(3)).collect::<String>().trim_end().to_string() + "..."
}

/// The look of a card, from the settings `Notification...` of the section `GENERAL`. Sizes are at 96 DPI, fonts in points.
#[derive(Clone, Debug, PartialEq)]
pub struct CardLook {
    /// Two letters: `b` or `t` for the bottom or the top, and `l`, `c` or `r` for the side. `ct` is the middle of the screen.
    pub position: String,
    pub milliseconds: u32,
    pub font: String,
    pub title_points: i32,
    pub text_points: i32,
    pub padding: (i32, i32),
    pub max_width: i32,
    pub radius: i32,
    pub has_border: bool,
}

impl CardLook {
    /// A missing or wrong value gives the default of the AutoHotkey version.
    pub fn read(get: impl Fn(&str) -> Option<String>) -> CardLook {
        let text = |name: &str| get(name).map(|text| text.trim().to_string()).filter(|text| !text.is_empty());
        let number = |name: &str, default: i32, least: i32, most: i32| text(name).and_then(|text| text.parse::<i32>().ok()).unwrap_or(default).clamp(least, most);
        CardLook {
            position: text("NotificationPosition").map(|text| text.to_ascii_lowercase()).filter(|text| ["br", "bc", "bl", "tr", "tc", "tl", "ct"].contains(&text.as_str())).unwrap_or_else(|| "br".to_string()),
            milliseconds: number("NotificationDurationMs", 2500, 500, 60_000) as u32,
            font: text("NotificationFontFace").unwrap_or_else(|| "Segoe UI".to_string()),
            title_points: number("NotificationTitleFontSize", 11, 6, 72),
            text_points: number("NotificationMessageFontSize", 10, 6, 72),
            padding: (number("NotificationPaddingX", 18, 0, 200), number("NotificationPaddingY", 12, 0, 200)),
            max_width: number("NotificationMaxWidth", 520, 120, 4000),
            radius: number("NotificationCornerRadius", 10, 0, 100),
            has_border: get("NotificationShowBorder").is_none_or(|text| crate::options::is_on_text(&text)),
        }
    }

    /// The left top corner of a card of this size in the work area. `gap` is the space to the edges.
    pub fn place(&self, area: crate::Rect, size: (i32, i32), gap: i32) -> (i32, i32) {
        let middle = (area.left + (area.width - size.0) / 2, area.top + (area.height - size.1) / 2);
        if self.position == "ct" {
            return middle;
        }
        let left = if self.position.ends_with('l') { area.left + gap } else if self.position.ends_with('r') { area.left + area.width - size.0 - gap } else { middle.0 };
        (left, if self.position.starts_with('t') { area.top + gap } else { area.top + area.height - size.1 - gap })
    }
}

/// The lines of a text that is not wider than `width`. A word that is too long alone gets its own line and is cut there.
pub fn wrap(text: &str, width: f64, width_of: &mut dyn FnMut(&str) -> f64) -> Vec<String> {
    let mut lines = Vec::new();
    for source in text.lines() {
        let mut line = String::new();
        for word in source.split_whitespace() {
            let longer = if line.is_empty() { word.to_string() } else { format!("{line} {word}") };
            if !line.is_empty() && width_of(&longer) > width {
                lines.push(std::mem::replace(&mut line, word.to_string()));
            } else {
                line = longer;
            }
        }
        lines.push(line);
    }
    lines
}

/// For tests and for a system without notice windows: it shows nothing and chooses nothing.
pub struct NoNotices;

impl Notices for NoNotices {
    fn tip(&self, _text: &str, _milliseconds: u32) {}
    fn info(&self, _text: &str) {}
    fn note(&self, _title: &str, _text: &str, _milliseconds: u32, _on_click: Box<dyn FnOnce() + Send>) {}
    fn choose(&self, _lines: &[&str]) -> Option<usize> {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_card_has_its_look_and_place_from_the_settings() {
        let look = CardLook::read(|_| None);
        assert_eq!((look.position.as_str(), look.milliseconds, look.font.as_str(), look.padding, look.has_border), ("br", 2500, "Segoe UI", (18, 12), true));
        let look = CardLook::read(|name| match name {
            "NotificationPosition" => Some("TC".to_string()),
            "NotificationDurationMs" => Some("100".to_string()),
            "NotificationShowBorder" => Some("0".to_string()),
            _ => Some("wrong".to_string()),
        });
        assert_eq!((look.position.as_str(), look.milliseconds, look.max_width, look.has_border), ("tc", 500, 520, false));
        let area = crate::Rect { left: 100, top: 0, width: 1000, height: 800 };
        let place = |position: &str| CardLook { position: position.to_string(), ..look.clone() }.place(area, (200, 100), 10);
        assert_eq!([place("br"), place("bc"), place("tl"), place("ct")], [(890, 690), (500, 690), (110, 10), (500, 350)]);
    }

    #[test]
    fn a_long_text_goes_to_the_next_line_between_words() {
        let mut width_of = |text: &str| text.chars().count() as f64;
        assert_eq!(wrap("one two three\n\nlongestword x", 8.0, &mut width_of), ["one two", "three", "", "longestword", "x"]);
    }

    #[test]
    fn a_long_line_gets_three_dots() {
        assert_eq!((short("Plan", 4).as_str(), short("Заметка дня", 10).as_str(), short("ab cdefgh", 6).as_str()), ("Plan", "Заметка...", "ab..."));
    }
}
