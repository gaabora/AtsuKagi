//! Feedback for the result of an action (`[ActionFeedback]`): a sound, a tip or a card, and a spoken phrase. `ActionRegistry` makes the reports, the rules of the user decide what each report gives, and the main loop does it.
//! A change of the keyboard layout can have a rule too.

use crate::actions::{Outcome, Report, Source};
use crate::json::Json;
use std::collections::BTreeMap;

/// The part of the config file, and the name of the plugin.
pub const SECTION: &str = "ActionFeedback";
/// The rules when the config has no line `Rules`: only a failure gives feedback.
pub const DEFAULT_RULES: &str = r#"[{"when":"action","name":"","result":"failed","sound":"failed","show":"tip"}]"#;
const DEFAULT_VOLUME: u32 = 40;
/// The same result of the same action in this time counts as one: the wheel, a held key.
const QUIET_MS: u64 = 400;
/// A longer text is cut here.
const MAX_CHARS: usize = 300;
/// These actions make a sound themselves. "Done" of any action would cut it.
const SOUNDING: [&str; 4] = ["PlaySound", "Speak", "SpeakSelectedText", "SpeakCurrentTime"];

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum ResultKind {
    Done,
    Failed,
    On,
    Off,
}

impl ResultKind {
    fn of(outcome: &Outcome) -> ResultKind {
        match outcome {
            Outcome::Done => ResultKind::Done,
            Outcome::Failed(_) => ResultKind::Failed,
            Outcome::On => ResultKind::On,
            Outcome::Off => ResultKind::Off,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Place {
    /// Near the pointer.
    Tip,
    /// In the corner of the screen.
    Card,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum When {
    /// The name of an action, or empty for any action.
    Action(String, ResultKind),
    /// The name of a keyboard layout such as `ENG`, or empty for any layout.
    Layout(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Rule {
    pub when: When,
    /// An own sound, the path of a WAV file, or empty.
    pub sound: String,
    pub show: Option<Place>,
    /// Empty: a text that fits the result.
    pub text: String,
    /// What the voice says, or empty.
    pub speak: String,
}

impl Rule {
    /// `{"when":"action","name":"ToggleWindowOnTop","result":"on","sound":"on","show":"tip","text":"{name}","speak":""}` or `{"when":"layout","name":"RUS","sound":"low"}`.
    pub fn read(record: &Json) -> Result<Rule, String> {
        let text = |name: &str| record.text_of(name).trim().to_string();
        if !matches!(record, Json::Object(_)) {
            return Err("a rule must be an object".to_string());
        }
        let when = match text("when").as_str() {
            "layout" => When::Layout(text("name")),
            "" | "action" => When::Action(text("name"), match text("result").as_str() {
                "" | "done" => ResultKind::Done,
                "failed" => ResultKind::Failed,
                "on" => ResultKind::On,
                "off" => ResultKind::Off,
                other => return Err(format!("unknown result \"{other}\"")),
            }),
            other => return Err(format!("unknown kind of rule \"{other}\"")),
        };
        let show = match text("show").as_str() {
            "" | "none" => None,
            "tip" => Some(Place::Tip),
            "card" => Some(Place::Card),
            other => return Err(format!("unknown place \"{other}\"")),
        };
        let sound = text("sound");
        if !sound.is_empty() {
            crate::sounds::check_sound(&sound)?;
        }
        Ok(Rule { when, sound, show, text: text("text"), speak: text("speak") })
    }

    fn give(&self, name: &str, reason: &str) -> Given {
        let fill = |text: &str| {
            // The reason goes in last, so a `{name}` inside it stays as it is.
            let filled: String = text.replace("{name}", name).replace("{reason}", reason).trim().trim_end_matches(':').chars().take(MAX_CHARS).collect();
            Some(filled).filter(|filled| !filled.is_empty())
        };
        let usual = match self.when {
            When::Action(_, ResultKind::Failed) => "{name}: {reason}",
            When::Action(_, ResultKind::On) => "{name}: on",
            When::Action(_, ResultKind::Off) => "{name}: off",
            _ => "{name}",
        };
        let show = self.show.and_then(|place| Some((place, fill(if self.text.is_empty() { usual } else { &self.text })?)));
        Given { sound: Some(self.sound.clone()).filter(|sound| !sound.is_empty()), show, speak: fill(&self.speak) }
    }
}

/// What the user gets for one event.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Given {
    pub sound: Option<String>,
    pub show: Option<(Place, String)>,
    pub speak: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FeedbackSettings {
    pub is_on: bool,
    /// Percent. The action PlaySound uses it too.
    pub volume: u32,
    pub rules: Vec<Rule>,
    /// Rules that cannot be used, as sentences for the log. The other rules work.
    pub problems: Vec<String>,
}

impl FeedbackSettings {
    pub fn read(get: impl Fn(&str) -> Option<String>) -> FeedbackSettings {
        let text = get("Rules").filter(|text| !text.trim().is_empty()).unwrap_or_else(|| DEFAULT_RULES.to_string());
        let (mut rules, mut problems) = (Vec::new(), Vec::new());
        match Json::parse(&text).ok().as_ref().and_then(Json::list) {
            Some(records) => for (idx, record) in records.iter().enumerate() {
                match Rule::read(record) {
                    Ok(rule) => rules.push(rule),
                    Err(problem) => problems.push(format!("feedback rule {} is off: {problem}", idx + 1)),
                }
            },
            None => problems.push("the feedback rules are not a JSON list, so there is no feedback".to_string()),
        }
        FeedbackSettings {
            is_on: get("Enabled").is_none_or(|text| crate::options::is_on_text(&text)),
            volume: get("Volume").and_then(|text| text.trim().parse::<u32>().ok()).unwrap_or(DEFAULT_VOLUME).min(100),
            rules,
            problems,
        }
    }

    /// Somebody must watch the keyboard layout.
    pub fn wants_layouts(&self) -> bool {
        self.is_on && self.rules.iter().any(|rule| matches!(rule.when, When::Layout(_)))
    }

    /// The feedback for a new keyboard layout.
    pub fn for_layout(&self, layout: &str) -> Given {
        let fits = |rule: &&Rule, wanted: &str| matches!(&rule.when, When::Layout(name) if name.eq_ignore_ascii_case(wanted));
        let rule = self.rules.iter().find(|rule| fits(rule, layout)).or_else(|| self.rules.iter().find(|rule| fits(rule, "")));
        rule.filter(|_| self.is_on).map(|rule| rule.give(layout, "")).unwrap_or_default()
    }
}

/// The narrowest rule for a report. A rule with the name of the action that ran comes first, then one with the name of the outer action, then one for any action.
/// In each of them the exact result comes before "done", which is also good for on and off. Of two equal rules the first one wins.
pub fn choose_rule<'a>(rules: &'a [Rule], report: &Report) -> Option<&'a Rule> {
    let kind = ResultKind::of(&report.outcome);
    let score = |rule: &Rule| {
        let When::Action(name, wanted) = &rule.when else { return None };
        let by_name = if name.is_empty() {
            (kind == ResultKind::Failed || !SOUNDING.contains(&report.leaf.as_str())).then_some(0)
        } else if name.eq_ignore_ascii_case(&report.leaf) {
            Some(2)
        } else {
            name.eq_ignore_ascii_case(&report.action).then_some(1)
        }?;
        let by_result = if *wanted == kind { Some(1) } else { (*wanted == ResultKind::Done && kind != ResultKind::Failed).then_some(0) }?;
        Some((by_name, by_result))
    };
    let mut best = None;
    for (rule, score) in rules.iter().filter_map(|rule| Some((rule, score(rule)?))) {
        if best.is_none_or(|(_, known)| score > known) {
            best = Some((rule, score));
        }
    }
    best.map(|(rule, _)| rule)
}

/// The reason without the name of the action at its start, because the text has the label already.
fn short_reason<'a>(reason: &'a str, report: &Report) -> &'a str {
    let after = |name: &str| {
        let start = reason.get(..name.len()).filter(|start| start.eq_ignore_ascii_case(name))?;
        reason[start.len()..].strip_prefix(':').map(str::trim_start)
    };
    after(&report.leaf).or_else(|| after(&report.action)).unwrap_or(reason)
}

/// Turns reports into feedback, and remembers what came a moment ago.
#[derive(Default)]
pub struct Feedback {
    last: BTreeMap<(String, String, ResultKind), u64>,
    /// The last failure of each action of an automation.
    failures: BTreeMap<String, String>,
}

impl Feedback {
    /// `now` in milliseconds. `label_of` gives the name of an action for the user.
    pub fn on_report(&mut self, report: &Report, settings: &FeedbackSettings, now: u64, label_of: impl FnOnce(&str) -> String) -> Given {
        let kind = ResultKind::of(&report.outcome);
        let last = self.last.insert((report.action.clone(), report.leaf.clone(), kind), now);
        self.last.retain(|_, time| now.saturating_sub(*time) < QUIET_MS);
        // An automation can fail each second. The same failure counts one time until the action works again.
        let is_known = report.source == Source::Automation && match &report.outcome {
            Outcome::Failed(reason) => self.failures.insert(report.action.clone(), reason.clone()).as_ref() == Some(reason),
            _ => {
                self.failures.remove(&report.action);
                false
            }
        };
        if !settings.is_on || is_known || last.is_some_and(|time| now.saturating_sub(time) < QUIET_MS) {
            return Given::default();
        }
        let Some(rule) = choose_rule(&settings.rules, report) else { return Given::default() };
        let reason = match &report.outcome {
            Outcome::Failed(reason) => short_reason(reason, report),
            _ => "",
        };
        let mut given = rule.give(&label_of(&report.leaf), reason);
        // The automation has its own switch for a note about a failure.
        if report.is_told || (kind == ResultKind::Failed && report.source == Source::Automation) {
            given.show = None;
        }
        given
    }
}

/// What the test button of a rule gives: the real sound, text and phrase, with an invented reason.
pub fn test_rule(rule: &Rule, label_of: impl FnOnce(&str) -> String) -> Given {
    match &rule.when {
        When::Layout(name) => rule.give(if name.is_empty() { "ENG" } else { name }, ""),
        When::Action(name, _) => rule.give(&if name.is_empty() { "Action".to_string() } else { label_of(name) }, "the reason stands here"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settings(rules: &str) -> FeedbackSettings {
        FeedbackSettings::read(|name| (name == "Rules").then(|| rules.to_string()))
    }

    fn report(action: &str, leaf: &str, outcome: Outcome) -> Report {
        Report { action: action.to_string(), leaf: leaf.to_string(), outcome, source: Source::User, is_told: false }
    }

    fn failed(reason: &str) -> Outcome {
        Outcome::Failed(reason.to_string())
    }

    fn given(report: &Report, settings: &FeedbackSettings) -> Given {
        Feedback::default().on_report(report, settings, 0, |name| format!("<{name}>"))
    }

    #[test]
    fn by_default_only_a_failure_gives_feedback() {
        let settings = FeedbackSettings::read(|_| None);
        assert_eq!((settings.is_on, settings.volume, settings.problems.len(), settings.wants_layouts()), (true, 40, 0, false));
        let tip = given(&report("CloseWindow", "CloseWindow", failed("CloseWindow: the window does not answer")), &settings);
        assert_eq!(tip, Given { sound: Some("failed".into()), show: Some((Place::Tip, "<CloseWindow>: the window does not answer".into())), speak: None });
        for outcome in [Outcome::Done, Outcome::On, Outcome::Off] {
            assert_eq!(given(&report("CloseWindow", "CloseWindow", outcome), &settings), Given::default());
        }
        assert_eq!(settings.for_layout("ENG"), Given::default());
        let off = FeedbackSettings::read(|name| (name == "Enabled").then(|| "0".to_string()));
        assert_eq!(given(&report("CloseWindow", "CloseWindow", failed("no")), &off), Given::default());
    }

    #[test]
    fn the_narrowest_rule_wins() {
        let settings = settings(r#"[{"result":"done","speak":"any done"},{"result":"on","speak":"any on"},{"name":"IfThenElse","result":"on","speak":"outer on"},{"name":"IfThenElse","speak":"outer done"},
            {"name":"togglewindowontop","result":"done","speak":"leaf done"},{"name":"ToggleWindowOnTop","result":"off","speak":"leaf off"},{"name":"ToggleWindowOnTop","result":"off","speak":"second"},{"name":"CloseWindow"}]"#);
        let said = |action: &str, leaf: &str, outcome: Outcome| given(&report(action, leaf, outcome), &settings).speak.unwrap_or_default();
        assert_eq!(said("Run", "Run", Outcome::Done), "any done");
        assert_eq!(said("Run", "Run", Outcome::On), "any on");
        assert_eq!(said("Run", "Run", Outcome::Off), "any done");
        assert_eq!(said("Run", "Run", failed("x")), "");
        assert_eq!(said("IfThenElse", "ToggleWindowOnTop", Outcome::On), "leaf done");
        assert_eq!(said("IfThenElse", "ToggleWindowOnTop", Outcome::Off), "leaf off");
        assert_eq!(said("IfThenElse", "Run", Outcome::On), "outer on");
        assert_eq!(said("IfThenElse", "Run", Outcome::Off), "outer done");
        // A rule without any feedback makes an action silent.
        assert_eq!(said("CloseWindow", "CloseWindow", Outcome::Done), "");
        // A sound of its own is not cut by the rule for any action.
        assert_eq!(said("PlaySound", "PlaySound", Outcome::Done), "");
    }

    #[test]
    fn a_text_uses_the_label_and_the_reason() {
        let settings = settings(r#"[{"name":"A","result":"on","show":"card","speak":"{name} works"},{"name":"A","result":"off","show":"tip"},{"name":"B","result":"done","show":"tip","text":"Saved"},{"result":"failed","show":"tip","speak":"{reason}"}]"#);
        assert_eq!(given(&report("A", "A", Outcome::On), &settings), Given { sound: None, show: Some((Place::Card, "<A>: on".into())), speak: Some("<A> works".into()) });
        assert_eq!(given(&report("A", "A", Outcome::Off), &settings).show, Some((Place::Tip, "<A>: off".into())));
        assert_eq!(given(&report("B", "B", Outcome::Done), &settings).show, Some((Place::Tip, "Saved".into())));
        let failure = given(&report("IfThenElse", "Б", failed("ifthenelse: {name} is wrong")), &settings);
        assert_eq!((failure.show, failure.speak), (Some((Place::Tip, "<Б>: {name} is wrong".into())), Some("{name} is wrong".into())));
        assert_eq!(given(&report("C", "C", failed("")), &settings).show, Some((Place::Tip, "<C>".into())));
        assert_eq!(given(&report("C", "C", failed(&"я".repeat(900))), &settings).show.unwrap().1.chars().count(), MAX_CHARS);
    }

    #[test]
    fn many_runs_in_a_short_time_give_one_answer() {
        let settings = settings(r#"[{"result":"done","sound":"click"}]"#);
        let mut feedback = Feedback::default();
        let mut sounds = |action: &str, times: &[u64]| times.iter().filter(|time| feedback.on_report(&report(action, action, Outcome::Done), &settings, **time, str::to_string).sound.is_some()).count();
        // The wheel: a step each 30 ms for 3 seconds. A pause ends the run.
        assert_eq!(sounds("IncreaseWindowTransparency", &(0..100).map(|step| step * 30).collect::<Vec<_>>()), 1);
        assert_eq!(sounds("IncreaseWindowTransparency", &[3400, 4000]), 2);
        // Another action has its own time.
        assert_eq!(sounds("CloseWindow", &[4001]), 1);
        // On and off are two results.
        let toggles = [(0, Outcome::On), (100, Outcome::Off)].map(|(time, outcome)| Feedback::default().on_report(&report("T", "T", outcome), &settings, time, str::to_string).sound.is_some());
        assert_eq!(toggles, [true, true]);
    }

    #[test]
    fn a_failure_is_not_told_two_times() {
        let settings = FeedbackSettings::read(|_| None);
        let told = Report { is_told: true, ..report("Run", "Run", failed("no file")) };
        assert_eq!(given(&told, &settings), Given { sound: Some("failed".into()), ..Given::default() });
        // An automation each second: one sound until it works or fails in another way, and never a text.
        let automation = |outcome| Report { source: Source::Automation, ..report("Run", "Run", outcome) };
        let mut feedback = Feedback::default();
        let sounds: Vec<bool> = [failed("a"), failed("a"), failed("a"), failed("b"), Outcome::Done, failed("b")].into_iter().zip(0..).map(|(outcome, second)| {
            let given = feedback.on_report(&automation(outcome), &settings, second * 1000, str::to_string);
            assert_eq!(given.show, None);
            given.sound.is_some()
        }).collect();
        assert_eq!(sounds, [true, false, false, true, false, true]);
    }

    #[test]
    fn each_layout_can_have_its_sound() {
        let settings = settings(r#"[{"when":"layout","sound":"click"},{"when":"layout","name":"rus","sound":"low","show":"tip"},{"result":"failed","sound":"failed"}]"#);
        assert!(settings.wants_layouts());
        assert_eq!((settings.for_layout("ENG").sound.as_deref(), settings.for_layout("RUS").sound.as_deref()), (Some("click"), Some("low")));
        assert_eq!(settings.for_layout("RUS").show, Some((Place::Tip, "RUS".into())));
        // A rule for a layout is no rule for an action.
        assert_eq!(given(&report("rus", "rus", Outcome::Done), &settings), Given::default());
        assert_eq!(FeedbackSettings { is_on: false, ..settings }.for_layout("RUS"), Given::default());
    }

    #[test]
    fn a_wrong_rule_is_skipped_and_the_others_work() {
        let read = settings(r#"[1,{"result":"maybe"},{"show":"wall"},{"sound":"horn"},{"when":"moon"},{"sound":"C:\\a b\\bell.wav"}]"#);
        assert_eq!((read.rules.len(), read.problems.len()), (1, 5));
        assert!(read.problems[3].starts_with("feedback rule 4 is off: \"horn\" is no sound"), "{:?}", read.problems);
        assert_eq!((settings("[]").rules.len(), settings("[]").problems.len()), (0, 0));
        assert_eq!((settings("{").rules.len(), settings("{").problems.len()), (0, 1));
        assert_eq!(settings(" ").rules.len(), 1);
    }

    #[test]
    fn the_test_button_shows_the_text_of_the_rule() {
        let test = |text: &str| test_rule(&Rule::read(&Json::parse(text).unwrap()).unwrap(), |name| format!("<{name}>")).show.unwrap().1;
        assert_eq!(test(r#"{"result":"failed","show":"tip"}"#), "Action: the reason stands here");
        assert_eq!(test(r#"{"name":"Run","result":"done","show":"card"}"#), "<Run>");
        assert_eq!(test(r#"{"when":"layout","show":"card"}"#), "ENG");
    }
}
