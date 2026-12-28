//! What the guard knows. The guard is a small second program: when Haribol ends by force, it brings the hidden windows back.
//! Haribol tells it one line of text before each change, through a pipe. The system closes the pipe when Haribol ends in any way, so the guard only reads. A last line `done` means that Haribol brought all windows back itself.

use crate::{Rect, WindowId};

/// A window as it was before the stash changed it.
#[derive(Clone, Debug, PartialEq)]
pub struct Before {
    pub window: WindowId,
    /// The process of the window and its start time. Another program can get the number of a closed window later, and it must not be moved.
    pub process: (u32, u64),
    pub frame: Rect,
    pub maximized: bool,
    pub opacity: Option<u8>,
}

/// One line for the guard.
#[derive(Clone, Debug, PartialEq)]
pub enum Line {
    /// Workspaces keeps windows away from the screen. None: all windows that are away. The self test names its own window.
    Away(Option<WindowId>),
    Stashed(Before),
    /// The window left the stash.
    Free(WindowId),
    /// Nothing new. Haribol finds out with it whether the guard still runs.
    Ping,
    Done,
}

impl Line {
    pub fn text(&self) -> String {
        match self {
            Line::Away(None) => "away all".to_string(),
            Line::Away(Some(window)) => format!("away {window}"),
            Line::Stashed(before) => {
                let (frame, opacity) = (before.frame, before.opacity.map_or("-".to_string(), |opacity| opacity.to_string()));
                format!("stash {} {} {} {} {} {} {} {} {opacity}", before.window, before.process.0, before.process.1, frame.left, frame.top, frame.width, frame.height, u8::from(before.maximized))
            }
            Line::Free(window) => format!("free {window}"),
            Line::Ping => "ping".to_string(),
            Line::Done => "done".to_string(),
        }
    }

    pub fn parse(text: &str) -> Option<Line> {
        let words: Vec<&str> = text.split_whitespace().collect();
        Some(match words[..] {
            ["away", "all"] => Line::Away(None),
            ["away", window] => Line::Away(Some(window.parse().ok()?)),
            ["stash", window, process, started, left, top, width, height, maximized, opacity] => Line::Stashed(Before {
                window: window.parse().ok()?,
                process: (process.parse().ok()?, started.parse().ok()?),
                frame: Rect { left: left.parse().ok()?, top: top.parse().ok()?, width: width.parse().ok()?, height: height.parse().ok()? },
                maximized: maximized == "1",
                opacity: if opacity == "-" { None } else { Some(opacity.parse().ok()?) },
            }),
            ["free", window] => Line::Free(window.parse().ok()?),
            ["ping"] => Line::Ping,
            ["done"] => Line::Done,
            _ => return None,
        })
    }
}

/// Everything that a forced end would leave behind. Haribol keeps it too, for a new guard when the old one is gone.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Record {
    pub away: Option<Option<WindowId>>,
    pub stashed: Vec<Before>,
    pub is_done: bool,
}

impl Record {
    pub fn add(&mut self, line: Line) {
        match line {
            Line::Away(window) => self.away = Some(window),
            // The first state counts: a later one is already a state of the stash.
            Line::Stashed(before) => {
                if !self.has(before.window) {
                    self.stashed.push(before);
                }
            }
            Line::Free(window) => self.stashed.retain(|before| before.window != window),
            Line::Ping => {}
            Line::Done => self.is_done = true,
        }
    }

    pub fn has(&self, window: WindowId) -> bool {
        self.stashed.iter().any(|before| before.window == window)
    }

    /// The lines that tell this record to a new guard.
    pub fn lines(&self) -> Vec<Line> {
        self.away.map(Line::Away).into_iter().chain(self.stashed.iter().cloned().map(Line::Stashed)).collect()
    }

    /// Reads the lines until the pipe closes. A forced end can cut the last line, so a line without its end does not count.
    pub fn read(mut input: impl std::io::BufRead) -> Record {
        let mut record = Record::default();
        let mut text = String::new();
        while !record.is_done && input.read_line(&mut text).is_ok_and(|length| length > 0) {
            if let Some(line) = text.strip_suffix('\n').and_then(Line::parse) {
                record.add(line);
            }
            text.clear();
        }
        record
    }
}

/// So much of a window must be on a screen, so that the user can take it with the mouse.
const REACH: i32 = 60;

/// The frame, or the nearest place on a screen when the user could not reach the window there, for example because its monitor is gone.
pub fn reachable(frame: Rect, work_areas: &[Rect]) -> Rect {
    let is_reachable = |area: &Rect| {
        let shared = (frame.left + frame.width).min(area.left + area.width) - frame.left.max(area.left);
        shared >= REACH.min(frame.width) && frame.top >= area.top - REACH / 2 && frame.top <= area.top + area.height - REACH / 2
    };
    if work_areas.iter().any(is_reachable) {
        return frame;
    }
    let placed = |area: &Rect| {
        let (width, height) = (frame.width.min(area.width), frame.height.min(area.height));
        Rect { left: frame.left.clamp(area.left, area.left + area.width - width), top: frame.top.clamp(area.top, area.top + area.height - height), width, height }
    };
    let distance = |place: &Rect| i64::from((place.left - frame.left).abs()) + i64::from((place.top - frame.top).abs());
    work_areas.iter().map(placed).min_by_key(distance).unwrap_or(frame)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn before(window: WindowId, left: i32) -> Before {
        Before { window, process: (4321, 133_000_000_000_000_000), frame: Rect { left, top: -8, width: 800, height: 600 }, maximized: true, opacity: Some(200) }
    }

    #[test]
    fn each_line_comes_back_as_it_was() {
        for line in [Line::Away(None), Line::Away(Some(77)), Line::Stashed(before(5, -1920)), Line::Stashed(Before { opacity: None, maximized: false, ..before(6, 0) }), Line::Free(5), Line::Ping, Line::Done] {
            assert_eq!(Line::parse(&line.text()), Some(line));
        }
        for bad in ["", "stash 5 1", "away", "free x", "stash 1 2 3 4 5 6 7 1 300"] {
            assert_eq!(Line::parse(bad), None, "{bad}");
        }
    }

    #[test]
    fn a_forced_end_leaves_the_windows_that_are_still_stashed_with_their_first_state() {
        let text = [Line::Away(None), Line::Stashed(before(5, 10)), Line::Stashed(before(6, 20)), Line::Stashed(before(5, 3000)), Line::Free(6), Line::Ping].map(|line| line.text() + "\n").concat();
        let record = Record::read(text.as_bytes());
        assert_eq!(record, Record { away: Some(None), stashed: vec![before(5, 10)], is_done: false });
        let mut again = Record::default();
        record.lines().into_iter().for_each(|line| again.add(line));
        assert_eq!(again, record, "a new guard gets the same record");
    }

    #[test]
    fn a_cut_or_unknown_line_does_not_count() {
        assert_eq!(Record::read("away all\nnonsense\nfree 5\naway 12".as_bytes()).away, Some(None));
        assert!(!Record::read("away all\ndone".as_bytes()).is_done);
        assert!(Record::read("away all\ndone\n".as_bytes()).is_done);
        assert_eq!(Record::read("".as_bytes()), Record::default());
    }

    #[test]
    fn a_window_comes_back_to_a_screen_that_exists() {
        let screens = [Rect { left: 0, top: 0, width: 1920, height: 1040 }, Rect { left: 1920, top: 0, width: 1280, height: 984 }];
        let frame = |left, top, width, height| Rect { left, top, width, height };
        // Maximized, over two screens, and mostly outside but still in reach: they stay.
        for good in [frame(-8, -8, 1936, 1056), frame(1700, 100, 800, 600), frame(-700, 100, 800, 600), frame(10, 10, 30, 30)] {
            assert_eq!(reachable(good, &screens), good);
        }
        assert_eq!(reachable(frame(-1920, 100, 800, 600), &screens), frame(0, 100, 800, 600));
        assert_eq!(reachable(frame(3400, 2000, 1600, 1200), &screens), frame(1920, 0, 1280, 984));
        assert_eq!(reachable(frame(100, -600, 800, 600), &screens), frame(100, 0, 800, 600));
        assert_eq!(reachable(frame(5000, 0, 10, 10), &[]), frame(5000, 0, 10, 10));
    }
}
