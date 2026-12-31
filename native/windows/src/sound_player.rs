//! Plays the short sounds of `haribol_core::sounds`. One own thread reads the files and gives the sound to Windows, so nobody waits for it. A new sound ends the old one.

use haribol_core::sounds::{own_sound, read_wave, write_wave, Sounds, MAX_FILE};
use std::ffi::c_void;
use std::path::{Path, PathBuf};
use std::sync::mpsc;

/// The sound is in the memory, the call does not wait for its end, and Windows plays no sound of its own in the place of a wrong one.
const FROM_MEMORY: u32 = 0x0004 | 0x0001 | 0x0002;

#[link(name = "winmm")]
extern "system" {
    fn PlaySoundW(sound: *const c_void, module: isize, flags: u32) -> i32;
}

enum Command {
    Play(String, u32),
    Stop,
}

pub struct SoundPlayer(mpsc::Sender<Command>);

/// The bytes of a WAV file with this volume. A path without a drive starts in `folder`.
fn bytes_of(name: &str, volume: u32, folder: &Path) -> Result<Vec<u8>, String> {
    if let Some(wave) = own_sound(name) {
        return Ok(write_wave(&wave, volume));
    }
    let path = folder.join(name);
    let problem = |reason: String| format!("Cannot play {}: {reason}", path.display());
    let size = std::fs::metadata(&path).map_err(|error| problem(error.to_string()))?.len();
    if size > MAX_FILE {
        return Err(problem("the file is too large for a short sound".to_string()));
    }
    let bytes = std::fs::read(&path).map_err(|error| problem(error.to_string()))?;
    Ok(write_wave(&read_wave(&bytes).map_err(problem)?, volume))
}

fn stop_all() {
    unsafe { PlaySoundW(std::ptr::null(), 0, 0) };
}

fn work(commands: mpsc::Receiver<Command>, folder: &Path, tell: impl Fn(String)) {
    // Windows reads these bytes while it plays, so they live until the next sound.
    let mut playing: Vec<u8> = Vec::new();
    let mut told: Vec<String> = Vec::new();
    while let Ok(first) = commands.recv() {
        // Only the newest command counts.
        let command = commands.try_iter().last().unwrap_or(first);
        let next = match &command {
            Command::Stop => Ok(Vec::new()),
            Command::Play(name, volume) => bytes_of(name, *volume, folder),
        };
        stop_all();
        match next {
            Ok(bytes) => playing = bytes,
            Err(problem) => {
                playing.clear();
                if !told.contains(&problem) {
                    told.push(problem.clone());
                    tell(problem);
                }
            }
        }
        // A computer without a sound device plays nothing, and that is no problem to tell.
        if !playing.is_empty() {
            unsafe { PlaySoundW(playing.as_ptr().cast(), 0, FROM_MEMORY) };
        }
    }
    stop_all();
}

impl SoundPlayer {
    /// `tell` gets a sentence about a file that cannot be played, one time for each problem, on the thread of the player.
    pub fn start(folder: PathBuf, tell: impl Fn(String) + Send + 'static) -> SoundPlayer {
        let (sender, commands) = mpsc::channel();
        std::thread::spawn(move || work(commands, &folder, tell));
        SoundPlayer(sender)
    }
}

impl Sounds for SoundPlayer {
    fn play(&self, name: &str, volume: u32) {
        let _ = self.0.send(Command::Play(name.to_string(), volume));
    }

    fn stop(&self) {
        let _ = self.0.send(Command::Stop);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// It plays nothing: only the way to the bytes.
    #[test]
    fn a_sound_is_an_own_one_or_a_file_of_the_folder() {
        let folder = std::env::temp_dir().join(format!("haribol-sound-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        std::fs::write(folder.join("bell.wav"), write_wave(&own_sound("low").unwrap(), 100)).unwrap();
        std::fs::write(folder.join("song.wav"), b"ID3 a song").unwrap();
        assert_eq!(bytes_of("click", 40, &folder).unwrap(), write_wave(&own_sound("click").unwrap(), 40));
        assert!(bytes_of("bell.wav", 40, &folder).unwrap().starts_with(b"RIFF"));
        assert!(bytes_of("song.wav", 40, &folder).unwrap_err().ends_with("it is not a WAV file"));
        assert!(bytes_of("missing.wav", 40, &folder).unwrap_err().starts_with("Cannot play "));
        std::fs::remove_dir_all(&folder).unwrap();
    }
}