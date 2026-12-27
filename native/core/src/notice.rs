//! Short messages for the user: a tip near the pointer, a notice, and a menu of choices. Each operating system has its own windows for them.

/// Shows text to the user. A tip and a notice never take the keyboard focus.
pub trait Notices {
    /// A small text near the pointer that goes away after this time.
    fn tip(&self, text: &str, milliseconds: u32);
    /// A larger text that the user has time to read.
    fn info(&self, text: &str);
    /// A menu at the pointer. An empty line is a separator. The answer is the place of the chosen line, or None when the user closes the menu.
    fn choose(&self, lines: &[&str]) -> Option<usize>;
}

/// For tests and for a system without notice windows: it shows nothing and chooses nothing.
pub struct NoNotices;

impl Notices for NoNotices {
    fn tip(&self, _text: &str, _milliseconds: u32) {}
    fn info(&self, _text: &str) {}
    fn choose(&self, _lines: &[&str]) -> Option<usize> {
        None
    }
}
