//! Text to speech (plugin `TextToSpeech`): the actions, the settings and all rules about languages and voices, without a voice of its own.
//! A `Speaker` of the system speaks. Text with more than one script is split, so that each part gets a voice of its language: "time is 19:23. время 19:23. 時刻は19:23です" has three parts.
//! The spoken text never goes to the log: `hide_spoken_text` takes it out of every line.

use crate::action_text::Param;
use crate::actions::{Action, Module};
use crate::cron::time_digits;
use crate::notice::Notices;
use crate::text_locale::TextSelection;
use std::rc::Rc;

/// The part of the config file, and the name of the plugin.
pub const SECTION: &str = "TextToSpeech";
/// A longer text is cut here. This is about six minutes of speech.
const MAX_CHARS: usize = 5000;
/// A part of a long text ends at the first end of a sentence after this many characters, and at any space after twice as many. So the voice starts soon and stops soon.
const CHUNK_CHARS: usize = 200;
const TIP_MS: u32 = 1500;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Language {
    Russian,
    English,
    Japanese,
}

impl Language {
    pub const ALL: [Language; 3] = [Language::Russian, Language::English, Language::Japanese];

    /// The value of the setting `Language`, and the start of the language of a voice, for example of `ru-RU`.
    pub fn code(self) -> &'static str {
        match self {
            Language::Russian => "ru",
            Language::English => "en",
            Language::Japanese => "ja",
        }
    }

    fn name(self) -> &'static str {
        match self {
            Language::Russian => "Russian",
            Language::English => "English",
            Language::Japanese => "Japanese",
        }
    }

    /// The language of a letter by its script. None: a digit, a sign, a space, or a letter of another script.
    fn of(character: char) -> Option<Language> {
        match character {
            '\u{0400}'..='\u{052F}' | '\u{1C80}'..='\u{1C8F}' | '\u{2DE0}'..='\u{2DFF}' | '\u{A640}'..='\u{A69F}' => Some(Language::Russian),
            '×' | '÷' => None,
            'a'..='z' | 'A'..='Z' | '\u{00C0}'..='\u{024F}' | '\u{1E00}'..='\u{1EFF}' => Some(Language::English),
            '々' | '\u{3041}'..='\u{30FF}' | '\u{31F0}'..='\u{31FF}' | '\u{3400}'..='\u{4DBF}' | '\u{4E00}'..='\u{9FFF}' | '\u{F900}'..='\u{FAFF}' | '\u{FF66}'..='\u{FF9F}' => Some(Language::Japanese),
            _ => None,
        }
    }
}

/// A voice that the system has. `language` is a tag such as `ru-RU`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Voice {
    pub name: String,
    pub language: String,
}

impl Voice {
    pub fn speaks(&self, language: Language) -> bool {
        self.language.split(['-', '_']).next().is_some_and(|start| start.eq_ignore_ascii_case(language.code()))
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SpeechSettings {
    pub is_on: bool,
    /// The language of the time, of a text without letters, and of a part whose own language has no voice.
    pub language: Language,
    /// The chosen voices in the order of `Language::ALL`. An empty name is `auto`.
    pub voices: [String; 3],
    /// Percent of the normal speed.
    pub rate: u32,
    pub volume: u32,
}

impl SpeechSettings {
    pub fn read(get: impl Fn(&str) -> Option<String>) -> SpeechSettings {
        let number = |name: &str, default: u32, least: u32, most: u32| get(name).and_then(|text| text.trim().parse::<u32>().ok()).unwrap_or(default).clamp(least, most);
        let voice = |name: &str| get(name).map(|text| text.trim().to_string()).filter(|text| !text.eq_ignore_ascii_case("auto")).unwrap_or_default();
        let language = get("Language").unwrap_or_default();
        SpeechSettings {
            is_on: get("Enabled").is_none_or(|text| crate::options::is_on_text(&text)),
            language: Language::ALL.into_iter().find(|known| known.code().eq_ignore_ascii_case(language.trim())).unwrap_or(Language::Russian),
            voices: [voice("VoiceRussian"), voice("VoiceEnglish"), voice("VoiceJapanese")],
            rate: number("Rate", 100, 50, 300),
            volume: number("Volume", 100, 0, 100),
        }
    }
}

/// The voice for a language, and a sentence for the user when it is not the wanted one.
pub fn choose_voice<'a>(language: Language, settings: &SpeechSettings, voices: &'a [Voice]) -> (Option<&'a Voice>, Option<String>) {
    let own = |language: Language| {
        let wanted = &settings.voices[language as usize];
        let found = voices.iter().find(|voice| !wanted.is_empty() && voice.name == *wanted);
        let problem = (!wanted.is_empty() && found.is_none()).then(|| format!("The voice \"{wanted}\" is not installed, so another voice speaks."));
        (found.or_else(|| voices.iter().find(|voice| voice.speaks(language))), problem)
    };
    let (found, problem) = own(language);
    if found.is_some() {
        return (found, problem);
    }
    let other = own(settings.language).0.or(voices.first());
    (other, Some(format!("No {} voice is installed. The speech settings of the system can add one.", language.name())))
}

/// One phrase in its parts. The parts are spoken in their order.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Phrase {
    pub parts: Vec<(Language, String)>,
    pub settings: SpeechSettings,
}

/// The voice of the system. No function waits for the voice.
pub trait Speaker {
    /// Speaks a phrase. The phrase before it stops.
    fn speak(&self, phrase: Phrase);
    /// Speaks a short phrase about an action. It never stops a text that the user asked to hear: then nobody hears the short phrase. It stops another short phrase.
    fn speak_feedback(&self, phrase: Phrase);
    fn stop(&self);
    /// The installed voices as far as they are known. The first call only starts to read them.
    fn voices(&self) -> Vec<Voice>;
    /// False after the voice of the system could not start.
    fn is_available(&self) -> bool;
}

/// Splits a text by its scripts. Digits, signs and spaces stay with the part before them, and at the start with the first part.
/// `fallback` is the language of a text without letters. An empty text has no parts.
pub fn split_by_language(text: &str, fallback: Language) -> Vec<(Language, String)> {
    let mut parts: Vec<(Language, String)> = Vec::new();
    let mut start = String::new();
    for character in text.trim().chars() {
        match (Language::of(character), parts.last_mut()) {
            (None, None) => start.push(character),
            (None, Some((_, part))) => part.push(character),
            (Some(language), Some((known, part))) if *known == language => part.push(character),
            (Some(language), _) => {
                let mut part = std::mem::take(&mut start);
                part.push(character);
                parts.push((language, part));
            }
        }
    }
    if !start.is_empty() {
        parts.push((fallback, start));
    }
    parts
}

/// Cuts a long part between sentences.
fn chunks(text: &str) -> Vec<String> {
    let mut chunks = vec![String::new()];
    let (mut count, mut last) = (0, ' ');
    for character in text.chars() {
        let is_end = matches!(last, '。' | '！' | '？' | '\n') || (character.is_whitespace() && matches!(last, '.' | '!' | '?' | '…'));
        if (count >= CHUNK_CHARS && is_end) || (count >= 2 * CHUNK_CHARS && (character.is_whitespace() || matches!(last, '、' | '，'))) {
            chunks.push(String::new());
            count = 0;
        }
        if let Some(chunk) = chunks.last_mut() {
            chunk.push(character);
        }
        count += 1;
        last = character;
    }
    chunks.retain(|chunk| !chunk.trim().is_empty());
    chunks
}

/// The words for the time in Russian need the right form: 1 минута, 2 минуты, 5 минут.
fn russian_form(number: u32, forms: [&str; 3]) -> &str {
    match (number % 10, number % 100) {
        (_, 11..=14) => forms[2],
        (1, _) => forms[0],
        (2..=4, _) => forms[1],
        _ => forms[2],
    }
}

/// The sentence of `SpeakCurrentTime`.
pub fn time_sentence(hour: u32, minute: u32, language: Language) -> String {
    match language {
        Language::Russian => {
            let hours = format!("{hour} {}", russian_form(hour, ["час", "часа", "часов"]));
            if minute == 0 { format!("{hours} ровно") } else { format!("{hours} {minute} {}", russian_form(minute, ["минута", "минуты", "минут"])) }
        }
        Language::English => format!("It is {hour}:{minute:02}"),
        Language::Japanese if minute == 0 => format!("{hour}時です"),
        Language::Japanese => format!("{hour}時{minute}分です"),
    }
}

/// A line for the log without the text of the action `Speak`. The rest of the line goes too, because a problem can repeat a part of the text.
pub fn hide_spoken_text(line: &str) -> &str {
    const CALL: &[u8] = b"speak(";
    line.as_bytes().windows(CALL.len()).position(|part| part.eq_ignore_ascii_case(CALL)).map_or(line, |place| &line[..place + CALL.len()])
}

pub struct SpeechModule {
    pub speaker: Rc<dyn Speaker>,
    pub selection: Rc<dyn TextSelection>,
    pub notices: Rc<dyn Notices>,
    /// The settings as they are now.
    pub settings: Rc<dyn Fn() -> SpeechSettings>,
    /// Seconds from 1970-01-01 on the clock of the user.
    pub clock: fn() -> i64,
}

/// Speaks a short text about an action. The text to speech must be on.
pub fn say_feedback(text: &str, settings: SpeechSettings, speaker: &dyn Speaker) {
    let parts = split_by_language(text, settings.language);
    if settings.is_on && text.chars().any(char::is_alphanumeric) {
        speaker.speak_feedback(Phrase { parts, settings });
    }
}

/// Gives a text to the speaker. False: there is nothing to say, or the voice did not start.
fn say(text: &str, settings: SpeechSettings, speaker: &dyn Speaker, notices: &dyn Notices) -> bool {
    if !text.chars().any(char::is_alphanumeric) {
        return false;
    }
    let short: String = text.chars().take(MAX_CHARS).collect();
    if short.len() < text.len() {
        notices.tip(&format!("The text is long: only the first {MAX_CHARS} characters are spoken"), TIP_MS);
    }
    let parts = split_by_language(&short, settings.language).into_iter().flat_map(|(language, part)| chunks(&part).into_iter().map(move |chunk| (language, chunk))).collect();
    speaker.speak(Phrase { parts, settings });
    speaker.is_available()
}

impl Module for SpeechModule {
    fn id(&self) -> &'static str {
        SECTION
    }

    fn actions(&self) -> Vec<Action> {
        // The settings, or None with a tip when the speech is off.
        let ready = {
            let (settings, notices) = (self.settings.clone(), self.notices.clone());
            Rc::new(move || {
                let settings = settings();
                if !settings.is_on {
                    notices.tip("Text to speech is off", TIP_MS);
                }
                settings.is_on.then_some(settings)
            })
        };
        let (text_ready, text_speaker, text_notices) = (ready.clone(), self.speaker.clone(), self.notices.clone());
        let (part_ready, part_speaker, part_notices, selection) = (ready.clone(), self.speaker.clone(), self.notices.clone(), self.selection.clone());
        let (time_speaker, time_notices, clock) = (self.speaker.clone(), self.notices.clone(), self.clock);
        let speaker = self.speaker.clone();
        vec![Action {
            name: "Speak",
            description: "Speak a text with the voices of the system",
            params: vec![Param::required("text")],
            handler: Box::new(move |invocation| Ok(text_ready().is_some_and(|settings| say(&invocation.text("text"), settings, text_speaker.as_ref(), text_notices.as_ref())))),
        }, Action {
            name: "SpeakSelectedText",
            description: "Speak the selected text of the active program",
            params: vec![],
            handler: Box::new(move |_| {
                let Some(settings) = part_ready() else { return Ok(false) };
                let selected = selection.copy()?;
                if selected.trim().is_empty() {
                    part_notices.tip("No selected text", TIP_MS);
                    return Ok(false);
                }
                Ok(say(&selected, settings, part_speaker.as_ref(), part_notices.as_ref()))
            }),
        }, Action {
            name: "SpeakCurrentTime",
            description: "Speak the time in the language of the settings",
            params: vec![],
            handler: Box::new(move |_| {
                let Some(settings) = ready() else { return Ok(false) };
                // The digits are the year, month, day, hour, minute and second.
                let digits = time_digits(clock());
                let number = |place: usize| digits.get(place..place + 2).and_then(|text| text.parse().ok()).unwrap_or(0);
                Ok(say(&time_sentence(number(8), number(10), settings.language), settings, time_speaker.as_ref(), time_notices.as_ref()))
            }),
        }, Action {
            name: "StopSpeaking",
            description: "Stop the voice",
            params: vec![],
            handler: Box::new(move |_| {
                speaker.stop();
                Ok(true)
            }),
        }]
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::actions::{ActionRegistry, Trigger};
    use std::cell::{Cell, RefCell};

    /// Keeps the phrases and says nothing.
    #[derive(Default)]
    pub(crate) struct SilentSpeaker {
        said: RefCell<Vec<Phrase>>,
        said_shortly: RefCell<Vec<Phrase>>,
        stops: Cell<u32>,
        is_broken: Cell<bool>,
    }

    impl Speaker for SilentSpeaker {
        fn speak(&self, phrase: Phrase) {
            self.said.borrow_mut().push(phrase);
        }
        fn speak_feedback(&self, phrase: Phrase) {
            self.said_shortly.borrow_mut().push(phrase);
        }
        fn stop(&self) {
            self.stops.set(self.stops.get() + 1);
        }
        fn voices(&self) -> Vec<Voice> {
            Vec::new()
        }
        fn is_available(&self) -> bool {
            !self.is_broken.get()
        }
    }

    #[derive(Default)]
    pub(crate) struct Fake {
        selected: RefCell<String>,
        tips: RefCell<Vec<String>>,
    }

    impl TextSelection for Fake {
        fn copy(&self) -> Result<String, String> {
            Ok(self.selected.borrow().clone())
        }
        fn paste(&self, _text: &str) -> Result<(), String> {
            Ok(())
        }
    }

    impl Notices for Fake {
        fn note(&self, _title: &str, _text: &str, _milliseconds: u32, _on_click: Box<dyn FnOnce() + Send>) {}
        fn tip(&self, text: &str, _milliseconds: u32) {
            self.tips.borrow_mut().push(text.to_string());
        }
        fn info(&self, _text: &str) {}
        fn choose(&self, _lines: &[&str]) -> Option<usize> {
            None
        }
    }

    pub(crate) fn module(speaker: &Rc<SilentSpeaker>, fake: &Rc<Fake>, settings: Rc<dyn Fn() -> SpeechSettings>) -> SpeechModule {
        // 2026-12-30 19:01:05.
        SpeechModule { speaker: speaker.clone(), selection: fake.clone(), notices: fake.clone(), settings, clock: || crate::cron::time_of((2026, 12, 30), 19, 1, 5) }
    }

    fn settings(lines: &[(&str, &str)]) -> SpeechSettings {
        SpeechSettings::read(|name| lines.iter().find(|(known, _)| *known == name).map(|(_, value)| value.to_string()))
    }

    fn split(text: &str) -> Vec<(&'static str, String)> {
        split_by_language(text, Language::Russian).into_iter().map(|(language, part)| (language.code(), part)).collect()
    }

    fn part(code: &'static str, text: &str) -> (&'static str, String) {
        (code, text.to_string())
    }

    #[test]
    fn a_text_splits_by_script_and_signs_stay_with_the_part_before_them() {
        assert_eq!(split("time is 19:23. время 19:23. 時刻は19:23です"), [part("en", "time is 19:23. "), part("ru", "время 19:23. "), part("ja", "時刻は19:23です")]);
        // Signs at the start go to the first part. Accents are letters of the same script.
        assert_eq!(split("  (1) \"Crème brûlée\" – ёлка"), [part("en", "(1) \"Crème brûlée\" – "), part("ru", "ёлка")]);
        assert_eq!(split("カタカナ、漢字々"), [part("ja", "カタカナ、漢字々")]);
        // No letters, and a script without a language of its own.
        assert_eq!(split("19:23"), [part("ru", "19:23")]);
        assert_eq!(split("2 × 3 α"), [part("ru", "2 × 3 α")]);
        assert_eq!(split(" \n "), []);
    }

    #[test]
    fn a_long_part_is_cut_between_sentences_and_loses_nothing() {
        let text = "Это предложение. ".repeat(60);
        let cut = chunks(&text);
        assert!(cut.len() > 3 && cut.iter().all(|chunk| chunk.chars().count() <= 2 * CHUNK_CHARS), "{cut:?}");
        assert!(cut[..cut.len() - 1].iter().all(|chunk| chunk.ends_with('.')));
        assert_eq!(cut.concat().trim_end(), text.trim_end());
        // Without a sentence end, any space is good. A number such as 3.14 is not a sentence end.
        assert!(chunks(&"слово ".repeat(200)).len() >= 2);
        assert_eq!(chunks(&"3.14".repeat(60)).len(), 1);
        assert_eq!(chunks("Коротко. И ясно."), ["Коротко. И ясно."]);
    }

    #[test]
    fn each_language_gets_its_voice_or_the_voice_of_the_settings() {
        let voice = |name: &str, language: &str| Voice { name: name.to_string(), language: language.to_string() };
        let voices = [voice("David", "en-US"), voice("Zira", "en-US"), voice("Irina", "ru-RU"), voice("Pavel", "ru-RU")];
        let chosen = |language: Language, settings: &SpeechSettings| {
            let (voice, problem) = choose_voice(language, settings, &voices);
            (voice.map(|voice| voice.name.clone()).unwrap_or_default(), problem.unwrap_or_default())
        };
        let auto = settings(&[("VoiceEnglish", "auto")]);
        assert_eq!(chosen(Language::Russian, &auto), ("Irina".to_string(), String::new()));
        assert_eq!(chosen(Language::English, &auto), ("David".to_string(), String::new()));
        let (name, problem) = chosen(Language::Japanese, &auto);
        assert!(name == "Irina" && problem.contains("No Japanese voice"));
        let own = settings(&[("VoiceEnglish", "Zira"), ("VoiceRussian", "Gone"), ("Language", "en")]);
        assert_eq!(chosen(Language::English, &own), ("Zira".to_string(), String::new()));
        assert_eq!(chosen(Language::Japanese, &own).0, "Zira");
        let (name, problem) = chosen(Language::Russian, &own);
        assert!(name == "Irina" && problem.contains("\"Gone\" is not installed"));
        assert!(matches!(choose_voice(Language::English, &auto, &[]), (None, Some(_))));
    }

    #[test]
    fn the_settings_have_limits() {
        let read = settings(&[("Enabled", "0"), ("Language", "JA"), ("Rate", "9000"), ("Volume", "none")]);
        assert_eq!((read.is_on, read.language, read.rate, read.volume), (false, Language::Japanese, 300, 100));
        let read = settings(&[]);
        assert_eq!((read.is_on, read.language, read.rate, read.volume), (true, Language::Russian, 100, 100));
    }

    #[test]
    fn the_time_has_the_right_words() {
        let russian = |hour, minute| time_sentence(hour, minute, Language::Russian);
        assert_eq!([russian(1, 1), russian(2, 22), russian(5, 11), russian(21, 5), russian(0, 0)], ["1 час 1 минута", "2 часа 22 минуты", "5 часов 11 минут", "21 час 5 минут", "0 часов ровно"]);
        assert_eq!(time_sentence(9, 5, Language::English), "It is 9:05");
        assert_eq!(time_sentence(9, 5, Language::Japanese), "9時5分です");
    }

    #[test]
    fn the_actions_give_phrases_to_the_speaker() {
        let (speaker, fake, is_on) = (Rc::new(SilentSpeaker::default()), Rc::new(Fake::default()), Rc::new(Cell::new(true)));
        let now = is_on.clone();
        let mut registry = ActionRegistry::default();
        registry.add_module(&module(&speaker, &fake, Rc::new(move || SpeechSettings { is_on: now.get(), ..settings(&[]) }))).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        let said = || speaker.said.borrow_mut().drain(..).flat_map(|phrase| phrase.parts).map(|(language, part)| (language.code(), part)).collect::<Vec<_>>();
        assert_eq!(run("Speak(\"Привет, world\")"), Ok(true));
        assert_eq!(said(), [part("ru", "Привет, "), part("en", "world")]);
        assert_eq!(run("SpeakCurrentTime"), Ok(true));
        assert_eq!(said(), [part("ru", "19 часов 1 минута")]);
        assert_eq!((run("Speak(...)"), run("SpeakSelectedText")), (Ok(false), Ok(false)));
        assert_eq!((said(), fake.tips.take()), (vec![], vec!["No selected text".to_string()]));
        fake.selected.replace("я".repeat(MAX_CHARS + 1));
        assert_eq!(run("SpeakSelectedText"), Ok(true));
        assert_eq!(said().iter().map(|(_, part)| part.chars().count()).sum::<usize>(), MAX_CHARS);
        assert!(fake.tips.take()[0].contains("only the first 5000"));
        speaker.is_broken.set(true);
        assert_eq!(run("Speak(one)"), Ok(false));
        is_on.set(false);
        said();
        assert_eq!((run("Speak(one)"), run("SpeakSelectedText"), run("SpeakCurrentTime"), said()), (Ok(false), Ok(false), Ok(false), vec![]));
        assert_eq!((run("StopSpeaking"), speaker.stops.get()), (Ok(true), 1));
    }

    #[test]
    fn feedback_is_no_phrase_of_the_user() {
        let speaker = SilentSpeaker::default();
        say_feedback("On top: включено", settings(&[]), &speaker);
        say_feedback("...", settings(&[]), &speaker);
        say_feedback("off", settings(&[("Enabled", "0")]), &speaker);
        assert_eq!((speaker.said.borrow().len(), speaker.said_shortly.borrow().len()), (0, 1));
        assert_eq!(speaker.said_shortly.borrow()[0].parts, [(Language::English, "On top: ".to_string()), (Language::Russian, "включено".to_string())]);
    }

    #[test]
    fn the_log_never_gets_the_spoken_text() {
        for line in ["Action started: hotkey=#T action=Speak(\"my secret\")", "skipped: #T = IfThenElse(IsX, speak(text=my, secret)): Speak: write the name of the value \"secret\""] {
            let hidden = hide_spoken_text(line);
            assert!(!hidden.contains("secret") && hidden.to_lowercase().ends_with("speak("), "{hidden}");
        }
        assert_eq!(hide_spoken_text("Action started: время SpeakCurrentTime()"), "Action started: время SpeakCurrentTime()");
    }
}
