//! Short messages for the user: a tip near the pointer, a notice, and a menu of choices. Each operating system has its own windows for them.

/// Shows text to the user. A tip and a notice never take the keyboard focus.
pub trait Notices {
    /// A small text near the pointer that goes away after this time.
    fn tip(&self, text: &str, milliseconds: u32);
    /// A larger text that the user has time to read.
    fn info(&self, text: &str);
    /// A note in the corner of the screen. A click on it closes it and runs `on_click`, on a thread of the backend.
    fn note(&self, title: &str, text: &str, milliseconds: u32, on_click: Box<dyn FnOnce() + Send>);
    /// A menu at the pointer. An empty line is a separator. The answer is the place of the chosen line, or None when the user closes the menu.
    fn choose(&self, lines: &[&str]) -> Option<usize>;
}

/// A text for one line of a note: a long title of a window gets three dots at its end.
pub fn short(text: &str, limit: usize) -> String {
    if text.chars().count() <= limit {
        return text.to_string();
    }
    text.chars().take(limit.saturating_sub(3)).collect::<String>().trim_end().to_string() + "..."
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
    fn a_long_line_gets_three_dots() {
        assert_eq!((short("Plan", 4).as_str(), short("Заметка дня", 10).as_str(), short("ab cdefgh", 6).as_str()), ("Plan", "Заметка...", "ab..."));
    }
}
