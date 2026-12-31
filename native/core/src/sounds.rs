//! Short sounds: the own ones of Haribol, which are computed here from a few notes, and WAV files of the user. A `Sounds` of the system plays them.
//! There are no sound files in the project, so there is no license to keep.

use crate::action_text::Param;
use crate::actions::{Action, Module};
use std::rc::Rc;

/// The names of the own sounds, in the order of the settings page.
pub const OWN_SOUNDS: [&str; 7] = ["click", "done", "failed", "on", "off", "low", "high"];
/// A larger file is no short sound.
pub const MAX_FILE: u64 = 20 * 1024 * 1024;
const RATE: u32 = 44_100;

/// Plays one sound at a time: a new one ends the old one. No function waits for the sound.
pub trait Sounds {
    /// `name` is an own sound or the path of a WAV file, `volume` a percent. The backend tells the user about a file that it cannot play.
    fn play(&self, name: &str, volume: u32);
    fn stop(&self);
}

/// One note: when it starts and how long it is in milliseconds, its frequency and its strength from 0 to 1.
type Note = (u32, u32, f32, f32);

fn notes_of(name: &str) -> Option<&'static [Note]> {
    Some(match name {
        "click" => &[(0, 28, 1800.0, 0.5)],
        "done" => &[(0, 130, 880.0, 0.45), (80, 200, 1318.5, 0.45)],
        "failed" => &[(0, 150, 311.1, 0.55), (120, 240, 233.1, 0.55)],
        "on" => &[(0, 110, 587.3, 0.5), (70, 190, 880.0, 0.5)],
        "off" => &[(0, 110, 880.0, 0.5), (70, 190, 587.3, 0.5)],
        "low" => &[(0, 180, 392.0, 0.55)],
        "high" => &[(0, 180, 784.0, 0.45)],
        _ => return None,
    })
}

/// Sound in the memory. The samples of the channels take turns, each from -1 to 1.
#[derive(Clone, Debug, PartialEq)]
pub struct Wave {
    pub channels: u16,
    pub rate: u32,
    pub samples: Vec<f32>,
}

/// An own sound by its name.
pub fn own_sound(name: &str) -> Option<Wave> {
    let notes = notes_of(name)?;
    let count_of = |milliseconds: u32| (RATE * milliseconds / 1000) as usize;
    let length = notes.iter().map(|note| count_of(note.0 + note.1)).max().unwrap_or(0);
    let mut samples = vec![0.0f32; length];
    for (start, duration, frequency, strength) in notes {
        let count = count_of(*duration);
        for (idx, sample) in samples[count_of(*start)..].iter_mut().take(count).enumerate() {
            let (time, place) = (idx as f32 / RATE as f32, idx as f32 / count as f32);
            // A soft start, then the note fades. Without them each end of a note is a crack.
            let shape = (time / 0.004).min(1.0) * (1.0 - place).powi(2);
            let angle = std::f32::consts::TAU * frequency * time;
            *sample += strength * shape * (angle.sin() * 0.8 + (2.0 * angle).sin() * 0.2);
        }
    }
    Some(Wave { channels: 1, rate: RATE, samples })
}

/// Reads a WAV file: whole numbers of 8, 16, 24 or 32 bits, or fractions of 32 bits.
pub fn read_wave(bytes: &[u8]) -> Result<Wave, String> {
    let number = |place: usize, size: usize| bytes.get(place..place + size).map(|part| part.iter().rev().fold(0u32, |sum, byte| sum << 8 | u32::from(*byte)));
    if bytes.get(0..4) != Some(b"RIFF") || bytes.get(8..12) != Some(b"WAVE") {
        return Err("it is not a WAV file".to_string());
    }
    let (mut place, mut format) = (12, None);
    while let (Some(name), Some(size)) = (bytes.get(place..place + 4), number(place + 4, 4)) {
        let start = place + 8;
        if name == b"fmt " {
            let (Some(mut kind), Some(channels), Some(rate), Some(bits)) = (number(start, 2), number(start + 2, 2), number(start + 4, 4), number(start + 14, 2)) else { break };
            // The long form has its real kind later.
            if kind == 0xFFFE {
                kind = number(start + 24, 2).unwrap_or(0);
            }
            format = Some((kind, channels as u16, rate, bits));
        } else if name == b"data" {
            let Some((kind, channels, rate, bits)) = format.filter(|(_, channels, rate, _)| (1..=8).contains(channels) && (1000..=400_000).contains(rate)) else { break };
            // Some programs write a wrong size when they stop early.
            let data = &bytes[start..bytes.len().min(start.saturating_add(size as usize))];
            let samples: Vec<f32> = match (kind, bits) {
                (1, 8) => data.iter().map(|byte| (f32::from(*byte) - 128.0) / 128.0).collect(),
                (1, 16) => data.chunks_exact(2).map(|part| f32::from(i16::from_le_bytes([part[0], part[1]])) / 32_768.0).collect(),
                (1, 24) => data.chunks_exact(3).map(|part| i32::from_le_bytes([0, part[0], part[1], part[2]]) as f32 / 2_147_483_648.0).collect(),
                (1, 32) => data.chunks_exact(4).map(|part| i32::from_le_bytes([part[0], part[1], part[2], part[3]]) as f32 / 2_147_483_648.0).collect(),
                (3, 32) => data.chunks_exact(4).map(|part| f32::from_le_bytes([part[0], part[1], part[2], part[3]])).map(|sample| if sample.is_finite() { sample } else { 0.0 }).collect(),
                _ => return Err("this kind of WAV file is not supported. Save it as PCM with 16 bits".to_string()),
            };
            return Ok(Wave { channels, rate, samples });
        }
        // A part with an odd size has one more byte.
        place = start.saturating_add(size as usize).saturating_add(size as usize % 2);
    }
    Err("the WAV file is damaged".to_string())
}

/// A WAV file in the memory with 16 bits. The ear hears half of the volume at about a quarter of the strength.
pub fn write_wave(wave: &Wave, volume: u32) -> Vec<u8> {
    let gain = (volume.min(100) as f32 / 100.0).powi(2);
    let size = wave.samples.len() as u32 * 2;
    let mut bytes = Vec::with_capacity(44 + size as usize);
    bytes.extend(b"RIFF");
    bytes.extend((36 + size).to_le_bytes());
    bytes.extend(b"WAVEfmt ");
    bytes.extend(16u32.to_le_bytes());
    bytes.extend(1u16.to_le_bytes());
    bytes.extend(wave.channels.to_le_bytes());
    bytes.extend(wave.rate.to_le_bytes());
    bytes.extend((wave.rate * u32::from(wave.channels) * 2).to_le_bytes());
    bytes.extend((wave.channels * 2).to_le_bytes());
    bytes.extend(16u16.to_le_bytes());
    bytes.extend(b"data");
    bytes.extend(size.to_le_bytes());
    for sample in &wave.samples {
        bytes.extend((((sample * gain).clamp(-1.0, 1.0) * 32_767.0).round() as i16).to_le_bytes());
    }
    bytes
}

/// An own sound, or a path that ends with `.wav`.
pub fn check_sound(name: &str) -> Result<(), String> {
    let is_file = name.get(name.len().saturating_sub(4)..).is_some_and(|end| end.eq_ignore_ascii_case(".wav"));
    if is_file || OWN_SOUNDS.contains(&name) { Ok(()) } else { Err(format!("\"{name}\" is no sound. Use {} or a WAV file", OWN_SOUNDS.join(", "))) }
}

pub struct SoundModule {
    pub sounds: Rc<dyn Sounds>,
    /// The volume of the settings as it is now. None: Haribol makes no sound now.
    pub volume: Rc<dyn Fn() -> Option<u32>>,
}

impl Module for SoundModule {
    fn id(&self) -> &'static str {
        crate::feedback::SECTION
    }

    fn actions(&self) -> Vec<Action> {
        let (sounds, volume) = (self.sounds.clone(), self.volume.clone());
        vec![Action {
            name: "PlaySound",
            description: "Play a short sound: one of the own sounds or a WAV file",
            params: vec![Param::required("name")],
            handler: Box::new(move |invocation| {
                let name = invocation.text("name");
                check_sound(name.trim()).map_err(|problem| format!("PlaySound: {problem}"))?;
                let volume = volume();
                if let Some(volume) = volume {
                    sounds.play(name.trim(), volume);
                }
                Ok(volume.is_some())
            }),
        }]
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::actions::{ActionRegistry, Trigger};
    use std::cell::{Cell, RefCell};

    /// Keeps the names and plays nothing.
    #[derive(Default)]
    pub(crate) struct SilentSounds {
        pub played: RefCell<Vec<(String, u32)>>,
    }

    impl Sounds for SilentSounds {
        fn play(&self, name: &str, volume: u32) {
            self.played.borrow_mut().push((name.to_string(), volume));
        }
        fn stop(&self) {}
    }

    #[test]
    fn each_own_sound_is_short_soft_and_not_cut() {
        for name in OWN_SOUNDS {
            let wave = own_sound(name).unwrap();
            let milliseconds = wave.samples.len() * 1000 / wave.rate as usize;
            assert!((20..=400).contains(&milliseconds), "{name}: {milliseconds} ms");
            let loudest = wave.samples.iter().fold(0.0f32, |most, sample| most.max(sample.abs()));
            assert!((0.2..=1.0).contains(&loudest), "{name}: {loudest}");
            // No crack at the start and at the end.
            assert!(wave.samples[0].abs() < 0.01 && wave.samples[wave.samples.len() - 1].abs() < 0.01, "{name}");
        }
        assert_eq!(own_sound("nothing"), None);
        assert_ne!(own_sound("on"), own_sound("off"));
    }

    #[test]
    fn the_volume_changes_the_strength() {
        let wave = Wave { channels: 2, rate: 8000, samples: vec![0.5, -0.5, 2.0, 0.0] };
        assert_eq!(read_wave(&write_wave(&wave, 0)).unwrap().samples, [0.0; 4]);
        let full = read_wave(&write_wave(&wave, 100)).unwrap();
        assert_eq!((full.channels, full.rate, full.samples.len()), (2, 8000, 4));
        assert!((full.samples[0] - 0.5).abs() < 0.001 && (full.samples[1] + 0.5).abs() < 0.001 && full.samples[2] > 0.99);
        assert!((read_wave(&write_wave(&wave, 50)).unwrap().samples[0] - 0.125).abs() < 0.001);
    }

    fn file(kind: u16, bits: u16, data: &[u8]) -> Vec<u8> {
        let mut bytes = b"RIFF\0\0\0\0WAVE".to_vec();
        // A part that nobody needs, with an odd size.
        bytes.extend(b"LIST\x03\0\0\0abc\0fmt \x10\0\0\0");
        bytes.extend(kind.to_le_bytes());
        bytes.extend(1u16.to_le_bytes());
        bytes.extend(22_050u32.to_le_bytes());
        bytes.extend([0; 6]);
        bytes.extend(bits.to_le_bytes());
        bytes.extend(b"data");
        bytes.extend((data.len() as u32 + 100).to_le_bytes());
        bytes.extend(data);
        bytes
    }

    #[test]
    fn files_with_other_numbers_are_read_and_damaged_ones_are_refused() {
        let samples = |kind, bits, data: &[u8]| read_wave(&file(kind, bits, data)).unwrap().samples;
        assert_eq!(samples(1, 8, &[128, 0, 192]), [0.0, -1.0, 0.5]);
        assert_eq!(samples(1, 16, &[0, 0x40, 0, 0x80, 7]), [0.5, -1.0]);
        assert_eq!(samples(1, 24, &[0, 0, 0x40]), [0.5]);
        assert_eq!(samples(1, 32, &[0, 0, 0, 0xC0]), [-0.5]);
        assert_eq!(samples(3, 32, &[0.25f32.to_le_bytes(), f32::NAN.to_le_bytes()].concat()), [0.25, 0.0]);
        assert!(read_wave(&file(85, 16, &[])).unwrap_err().contains("not supported"));
        assert!(read_wave(b"ID3 a song").unwrap_err().contains("not a WAV"));
        for length in 12..file(1, 16, &[]).len() - 1 {
            assert!(read_wave(&file(1, 16, &[])[..length]).is_err(), "{length}");
        }
    }

    #[test]
    fn the_action_plays_known_sounds_and_files() {
        let (sounds, volume) = (Rc::new(SilentSounds::default()), Rc::new(Cell::new(Some(40))));
        let now = volume.clone();
        let mut registry = ActionRegistry::default();
        registry.add_module(&SoundModule { sounds: sounds.clone(), volume: Rc::new(move || now.get()) }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        assert_eq!((run("PlaySound(done)"), run("PlaySound(\"C:\\My Sounds\\bell.WAV\")")), (Ok(true), Ok(true)));
        assert!(run("PlaySound(bell)").unwrap_err().contains("click, done, failed"));
        assert!(run("PlaySound(я)").is_err());
        volume.set(None);
        assert_eq!(run("PlaySound(done)"), Ok(false));
        assert_eq!(*sounds.played.borrow(), [("done".to_string(), 40), ("C:\\My Sounds\\bell.WAV".to_string(), 40)]);
    }
}
