//! The voices of the system through the library `tts`. This is the only file that uses the library, so another one can take its place. It has no Windows calls of its own.
//! One own thread has the engine, because the start and the first words of a text take time. The engine starts at the first phrase or when somebody asks for the voices.
//! The library has the queue: each part keeps its voice, and a part starts when the one before it ends.

use haribol_core::speech::{choose_voice, Phrase, Speaker, Voice};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex, PoisonError};
use tts::Tts;

pub enum SpeechEvent {
    /// The installed voices are known now.
    Voices,
    /// A sentence for the user. The same sentence comes only once.
    Problem(String),
}

enum Command {
    Speak(Phrase, u64),
    /// A short phrase about an action: the number of the phrase or stop before it, and its own number.
    Feedback(Phrase, u64, u64),
    Stop,
    ReadVoices,
}

#[derive(Default)]
struct Shared {
    /// The number of the newest phrase or stop. An older phrase that is not spoken yet is dropped.
    newest: AtomicU64,
    /// The number of the newest short phrase about an action. It never drops a phrase that the user asked for.
    newest_feedback: AtomicU64,
    is_broken: AtomicBool,
    voices: Mutex<Option<Vec<Voice>>>,
}

pub struct SystemSpeaker {
    commands: mpsc::Sender<Command>,
    shared: Arc<Shared>,
}

/// The value of the library for a percent. 50 % is its least value, 100 % its normal one, and 600 % its greatest. On Windows this is the real factor.
fn rate_of(percent: u32, least: f32, normal: f32, most: f32) -> f32 {
    let factor = percent as f32 / 100.0;
    let rate = if factor < 1.0 { normal - (normal - least) * (1.0 - factor) * 2.0 } else { normal + (most - normal) * (factor - 1.0) / 5.0 };
    rate.clamp(least, most)
}

/// The engine on its thread.
struct Engine {
    tts: Tts,
    voices: Vec<tts::Voice>,
    known: Vec<Voice>,
}

impl Engine {
    fn start() -> Result<Engine, tts::Error> {
        let tts = Tts::default()?;
        let voices = tts.voices()?;
        let known = voices.iter().map(|voice| Voice { name: voice.name(), language: voice.language().to_string() }).collect();
        Ok(Engine { tts, voices, known })
    }

    /// Gives the parts to the queue of the library. `is_newest` turns false when another phrase or a stop came. The answer has the problems with the voices.
    fn speak(&mut self, phrase: &Phrase, is_newest: impl Fn() -> bool) -> Result<Vec<String>, tts::Error> {
        self.tts.stop()?;
        let (least, normal, most) = (self.tts.min_rate(), self.tts.normal_rate(), self.tts.max_rate());
        self.tts.set_rate(rate_of(phrase.settings.rate, least, normal, most))?;
        let (silent, loud) = (self.tts.min_volume(), self.tts.max_volume());
        self.tts.set_volume(silent + (loud - silent) * phrase.settings.volume as f32 / 100.0)?;
        let mut problems = Vec::new();
        for (language, text) in &phrase.parts {
            if !is_newest() {
                self.tts.stop()?;
                break;
            }
            let (voice, problem) = choose_voice(*language, &phrase.settings, &self.known);
            problems.extend(problem);
            if let Some(voice) = voice.and_then(|voice| self.voices.iter().find(|known| known.name() == voice.name)) {
                self.tts.set_voice(voice)?;
            }
            self.tts.speak(text.as_str(), false)?;
        }
        Ok(problems)
    }
}

fn work(commands: mpsc::Receiver<Command>, shared: &Shared, on_event: impl Fn(SpeechEvent)) {
    let mut engine: Option<Engine> = None;
    // The last phrase is one that the user asked for.
    let mut is_for_user = false;
    let mut told: Vec<String> = Vec::new();
    let mut tell = |problem: String| {
        if !told.contains(&problem) {
            told.push(problem.clone());
            on_event(SpeechEvent::Problem(problem));
        }
    };
    for command in commands {
        let is_newest = |number: u64| shared.newest.load(Ordering::Relaxed) == number;
        let is_newest_feedback = |number: u64| shared.newest_feedback.load(Ordering::Relaxed) == number;
        match (&command, engine.as_ref()) {
            (Command::Speak(_, number), _) if !is_newest(*number) => continue,
            (Command::Feedback(_, number, own), _) if !is_newest(*number) || !is_newest_feedback(*own) => continue,
            // The user still listens to a text.
            (Command::Feedback(..), Some(engine)) if is_for_user && engine.tts.is_speaking().unwrap_or(false) => continue,
            (Command::Stop, None) => continue,
            _ => {}
        }
        if !matches!(command, Command::ReadVoices) {
            is_for_user = matches!(command, Command::Speak(..));
        }
        // The library uses `unwrap` in some places. Its panic must not end the speech for the rest of the run.
        let result = catch_unwind(AssertUnwindSafe(|| -> Result<Vec<String>, tts::Error> {
            let engine = match &mut engine {
                Some(engine) => engine,
                None => {
                    let started = engine.insert(Engine::start()?);
                    *shared.voices.lock().unwrap_or_else(PoisonError::into_inner) = Some(started.known.clone());
                    on_event(SpeechEvent::Voices);
                    started
                }
            };
            match &command {
                Command::Speak(phrase, number) => engine.speak(phrase, || is_newest(*number)),
                Command::Feedback(phrase, number, own) => engine.speak(phrase, || is_newest(*number) && is_newest_feedback(*own)),
                Command::Stop => engine.tts.stop().map(|_| Vec::new()),
                Command::ReadVoices => Ok(Vec::new()),
            }
        }));
        let failure = match result {
            Ok(Ok(problems)) => {
                shared.is_broken.store(false, Ordering::Relaxed);
                problems.into_iter().for_each(&mut tell);
                continue;
            }
            Ok(Err(error)) => error.to_string(),
            Err(_) => "the speech library stopped".to_string(),
        };
        // The next phrase tries a new start.
        engine = None;
        shared.is_broken.store(true, Ordering::Relaxed);
        tell(format!("The voice of the system does not work, so Haribol cannot speak: {failure}"));
    }
    if let Some(engine) = &mut engine {
        let _ = engine.tts.stop();
    }
}

impl SystemSpeaker {
    /// `on_event` runs on the thread of the voice.
    pub fn start(on_event: impl Fn(SpeechEvent) + Send + 'static) -> SystemSpeaker {
        let (commands, receiver) = mpsc::channel();
        let shared = Arc::new(Shared::default());
        let thread_shared = shared.clone();
        std::thread::spawn(move || work(receiver, &thread_shared, on_event));
        SystemSpeaker { commands, shared }
    }

    fn next_number(&self) -> u64 {
        self.shared.newest.fetch_add(1, Ordering::Relaxed) + 1
    }
}

impl Speaker for SystemSpeaker {
    fn speak(&self, phrase: Phrase) {
        let _ = self.commands.send(Command::Speak(phrase, self.next_number()));
    }

    fn speak_feedback(&self, phrase: Phrase) {
        let own = self.shared.newest_feedback.fetch_add(1, Ordering::Relaxed) + 1;
        let _ = self.commands.send(Command::Feedback(phrase, self.shared.newest.load(Ordering::Relaxed), own));
    }

    fn stop(&self) {
        self.next_number();
        let _ = self.commands.send(Command::Stop);
    }

    fn voices(&self) -> Vec<Voice> {
        let known = self.shared.voices.lock().unwrap_or_else(PoisonError::into_inner).clone();
        known.unwrap_or_else(|| {
            let _ = self.commands.send(Command::ReadVoices);
            Vec::new()
        })
    }

    fn is_available(&self) -> bool {
        !self.shared.is_broken.load(Ordering::Relaxed)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_percent_is_the_factor_of_the_speed_on_windows() {
        for (percent, rate) in [(50, 0.5), (75, 0.75), (100, 1.0), (200, 2.0), (300, 3.0), (900, 6.0)] {
            assert!((rate_of(percent, 0.5, 1.0, 6.0) - rate).abs() < 0.001, "{percent}");
        }
        // A system where the normal value is 0.
        assert_eq!([50, 100, 600].map(|percent| rate_of(percent, -100.0, 0.0, 100.0)), [-100.0, 0.0, 100.0]);
    }
}
