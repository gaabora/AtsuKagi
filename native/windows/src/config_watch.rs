//! Looks at the config file once a second and tells the main thread when another program changed it. The settings page of the AutoHotkey version and a text editor both write the file.

use crate::input::InputMessage;
use haribol_core::config::FileWatch;
use std::path::PathBuf;
use std::sync::mpsc;
use std::time::{Duration, SystemTime};

const LOOK_EVERY: Duration = Duration::from_secs(1);

/// The time and the size of the file. None: it is not there now, for example while a program replaces it.
fn state_of(path: &PathBuf) -> Option<(SystemTime, u64)> {
    let facts = std::fs::metadata(path).ok()?;
    Some((facts.modified().ok()?, facts.len()))
}

/// Starts the thread. It ends when the main thread is gone.
pub fn start(path: PathBuf, sender: mpsc::Sender<InputMessage>) {
    let mut watch = FileWatch::new(state_of(&path));
    std::thread::spawn(move || loop {
        std::thread::sleep(LOOK_EVERY);
        let state = state_of(&path);
        if state.is_some() && watch.look(state) && sender.send(InputMessage::ConfigChanged).is_err() {
            return;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_changed_file_sends_one_message() {
        let path = std::env::temp_dir().join(format!("haribol-config-watch-test-{}.ini", std::process::id()));
        std::fs::write(&path, "[A]\n").unwrap();
        let (sender, receiver) = mpsc::channel();
        start(path.clone(), sender);
        std::fs::write(&path, "[A]\nkey=1\n").unwrap();
        assert_eq!(receiver.recv_timeout(Duration::from_secs(10)), Ok(InputMessage::ConfigChanged));
        assert!(receiver.recv_timeout(Duration::from_millis(2500)).is_err());
        std::fs::remove_file(&path).unwrap();
    }
}
