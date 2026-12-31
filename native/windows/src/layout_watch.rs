//! Watches the keyboard layout of the active window for the feedback rules. Windows has no event for it that reaches every program, so a thread looks. It runs only while a rule for a layout exists.

use crate::layout::WindowsLayouts;
use haribol_core::text_locale::{layout_name, LayoutControl};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::time::Duration;

const LOOK_EVERY: Duration = Duration::from_millis(100);

/// The thread ends when this value is dropped.
pub struct LayoutWatch(#[allow(dead_code)] mpsc::Sender<()>);

/// A new layout, or None: the same one, the first one, or no active window.
fn change(known: &mut Option<u32>, now: Option<u32>) -> Option<u32> {
    let before = known.replace(now.or(*known)?);
    now.filter(|now| before.is_some_and(|before| before != *now))
}

impl LayoutWatch {
    /// `on_change` gets the short name of the new layout, such as `RUS`, on the thread of the watch.
    pub fn start(on_change: impl Fn(String) + Send + 'static) -> LayoutWatch {
        let (alive, end) = mpsc::channel();
        std::thread::spawn(move || {
            let mut known = None;
            loop {
                if let Some(layout) = change(&mut known, WindowsLayouts.current()) {
                    on_change(layout_name(layout));
                }
                if end.recv_timeout(LOOK_EVERY) == Err(RecvTimeoutError::Disconnected) {
                    return;
                }
            }
        });
        LayoutWatch(alive)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_new_layout_is_a_change() {
        let mut known = None;
        let seen = [None, Some(1), Some(1), None, Some(1), Some(2), None, Some(1)].map(|now| change(&mut known, now));
        assert_eq!(seen, [None, None, None, None, None, Some(2), None, Some(1)]);
    }
}