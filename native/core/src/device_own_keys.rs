//! The key combinations and the media keys of one device only for Haribol: which key events the programs do not get. A trial, off by default.
//! A keyboard hook does not know the device of a key. But the source of the modifier key before it is known in time (Win of Win+D), and so is the report before a media key (`device-order` measured both). A single ordinary key has no such sign, so it always passes.
//! At any doubt a key passes: no source, two sources, old data. A release follows its press: a swallowed press has a swallowed release, a passed one passes.
//! No operating system calls. The backend gives the key events of its hook and the reports of the devices, in the order in which they come.

use crate::device_bindings::chord_id;
use crate::device_input::path_key;
use crate::keys::{Key, ModifierKind};
use std::collections::{BTreeMap, BTreeSet};
use std::time::{Duration, Instant};

/// The hook waits at most this long for a source that is not known yet.
pub const LONGEST_WAIT: Duration = Duration::from_millis(5);
/// A modifier key without a source after this time has none.
const SOURCE_AGE: Duration = Duration::from_millis(50);
/// A media key belongs to a report that is not older than this.
const REPORT_AGE: Duration = Duration::from_millis(50);
/// After this time without a sign a held modifier key can be a lost release, for example after sleep.
const OLDEST_MODIFIER: Duration = Duration::from_secs(10);
/// A held key repeats sooner than this. A later press is a new one: the release got lost.
const REPEAT_AGE: Duration = Duration::from_secs(2);

/// What the backend does with one key event.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Verdict {
    /// The event goes on as if this module did not exist.
    Pass,
    /// The source is not known yet. Read the waiting reports and ask again, at most for `LONGEST_WAIT`; then `give_up`.
    Wait,
    /// The programs do not get the event.
    Swallow(Swallowed),
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Swallowed {
    /// The path of the device, the control and its new state. A media key has none, because its report tells the same.
    pub control: Option<(String, String, bool)>,
    /// The programs think that these modifier keys are down. Release them there now, with the mask key first, so that no menu opens and no action gets them. Their real release is swallowed later.
    pub lift: Vec<Key>,
}

struct Modifier {
    key: Key,
    /// The last press.
    at: Instant,
    /// The path of the chosen device that holds it.
    path: Option<String>,
    /// Another device holds it too, or a press came whose device is not clear.
    is_shared: bool,
    /// A press has no source yet.
    is_waiting: bool,
    /// The programs got its release already.
    is_lifted: bool,
}

struct Down {
    /// The last press or repeat.
    at: Instant,
    /// The path and the name of a combination. None: a media key.
    control: Option<(String, String)>,
}

#[derive(Default)]
pub struct OwnKeys {
    /// `path_key` of the chosen inputs. Empty: off.
    chosen: BTreeSet<String>,
    modifiers: Vec<Modifier>,
    /// The reports of pressed media keys, and if each one is of a chosen input.
    reports: Vec<(Instant, bool)>,
    swallowed: BTreeMap<Key, Down>,
    /// Keys whose press the programs got. Their repeats pass too.
    passed: BTreeSet<Key>,
}

pub fn is_media(key: Key) -> bool {
    ["Browser_", "Volume_", "Media_", "Launch_"].iter().any(|start| key.name().starts_with(start))
}

impl OwnKeys {
    /// Chooses the inputs. An empty set turns all off; keys that are swallowed now still get a swallowed release.
    pub fn choose(&mut self, paths: &BTreeSet<String>) {
        self.chosen = paths.iter().map(|path| path_key(path)).collect();
        self.modifiers.retain(|modifier| modifier.is_lifted);
        self.reports.clear();
        self.passed.clear();
    }

    pub fn is_on(&self) -> bool {
        !self.chosen.is_empty()
    }

    /// False: no event can matter now.
    pub fn is_needed(&self) -> bool {
        self.is_on() || !self.swallowed.is_empty() || !self.modifiers.is_empty()
    }

    fn is_chosen(&self, path: Option<&str>) -> bool {
        path.is_some_and(|path| self.chosen.contains(&path_key(path)))
    }

    /// The system tells which device pressed a modifier key. None: a program sent it.
    pub fn on_source(&mut self, kind: ModifierKind, path: Option<&str>) {
        let is_chosen = self.is_chosen(path);
        for modifier in self.modifiers.iter_mut().filter(|modifier| modifier.key.modifier_kind() == Some(kind)) {
            modifier.is_waiting = false;
            match (&modifier.path, path) {
                (None, Some(path)) if is_chosen && !modifier.is_shared => modifier.path = Some(path.to_string()),
                (Some(known), Some(path)) if known == path => {}
                _ => modifier.is_shared = true,
            }
        }
    }

    /// A device sent a report with a pressed media key.
    pub fn on_report(&mut self, path: Option<&str>, now: Instant) {
        self.reports.retain(|(at, _)| now.saturating_duration_since(*at) < REPORT_AGE);
        if self.is_on() {
            self.reports.push((now, self.is_chosen(path)));
        }
    }

    /// A key event of the hook. `may_swallow` is false while something else needs the keys. Nothing changes when the answer is `Wait`.
    pub fn on_key(&mut self, key: Key, is_pressed: bool, now: Instant, may_swallow: bool) -> Verdict {
        if key.is_sided_modifier() {
            return self.on_modifier(key, is_pressed, now);
        }
        if !is_pressed {
            self.passed.remove(&key);
            return match self.swallowed.remove(&key) {
                Some(down) => Verdict::Swallow(Swallowed { control: down.control.map(|(path, id)| (path, id, false)), lift: Vec::new() }),
                None => Verdict::Pass,
            };
        }
        if let Some(down) = self.swallowed.get_mut(&key).filter(|down| now.saturating_duration_since(down.at) < REPEAT_AGE) {
            down.at = now;
            return Verdict::Swallow(Swallowed::default());
        }
        if !self.is_on() || self.passed.contains(&key) {
            return Verdict::Pass;
        }
        let verdict = if !may_swallow {
            Verdict::Pass
        } else if is_media(key) {
            self.media(now)
        } else {
            self.chord(key, now)
        };
        match &verdict {
            Verdict::Wait => {}
            Verdict::Pass => self.give_up(key),
            Verdict::Swallow(swallowed) => {
                self.swallowed.insert(key, Down { at: now, control: swallowed.control.clone().map(|(path, id, _)| (path, id)) });
            }
        }
        verdict
    }

    /// The source did not come in time: the press passes, and so do its repeats and its release.
    pub fn give_up(&mut self, key: Key) {
        self.swallowed.remove(&key);
        self.passed.insert(key);
    }

    /// The programs did not get the releases of `lift`, so they must get the real ones.
    pub fn undo_lift(&mut self) {
        self.modifiers.iter_mut().for_each(|modifier| modifier.is_lifted = false);
    }

    fn on_modifier(&mut self, key: Key, is_pressed: bool, now: Instant) -> Verdict {
        let place = self.modifiers.iter().position(|modifier| modifier.key == key);
        match (place, is_pressed) {
            (Some(place), true) => {
                let modifier = &mut self.modifiers[place];
                (modifier.at, modifier.is_waiting) = (now, true);
                // The programs see the key as down again, so the next release must reach them.
                if std::mem::take(&mut modifier.is_lifted) {
                    modifier.is_shared = true;
                }
            }
            (None, true) if self.is_on() => self.modifiers.push(Modifier { key, at: now, path: None, is_shared: false, is_waiting: true, is_lifted: false }),
            (Some(place), false) if self.modifiers.remove(place).is_lifted => return Verdict::Swallow(Swallowed::default()),
            _ => {}
        }
        Verdict::Pass
    }

    fn media(&mut self, now: Instant) -> Verdict {
        self.reports.retain(|(at, _)| now.saturating_duration_since(*at) < REPORT_AGE);
        if self.reports.is_empty() {
            return Verdict::Wait;
        }
        // Reports of two devices at the same time do not tell whose key this is.
        let is_own = std::mem::take(&mut self.reports).iter().all(|(_, is_chosen)| *is_chosen);
        if is_own { Verdict::Swallow(Swallowed::default()) } else { Verdict::Pass }
    }

    fn chord(&mut self, key: Key, now: Instant) -> Verdict {
        let age = |modifier: &Modifier| now.saturating_duration_since(modifier.at);
        // Shift alone makes a capital letter, which is ordinary typing.
        let is_chord = self.modifiers.iter().any(|modifier| modifier.key.modifier_kind() != Some(ModifierKind::Shift));
        if !is_chord || self.modifiers.iter().any(|modifier| modifier.is_shared || age(modifier) > OLDEST_MODIFIER || modifier.is_waiting && age(modifier) >= SOURCE_AGE) {
            return Verdict::Pass;
        }
        if self.modifiers.iter().any(|modifier| modifier.is_waiting) {
            return Verdict::Wait;
        }
        let path = self.modifiers[0].path.clone();
        let Some(path) = path.filter(|path| self.modifiers.iter().all(|modifier| modifier.path.as_ref() == Some(path))) else { return Verdict::Pass };
        let kinds: Vec<ModifierKind> = self.modifiers.iter().filter_map(|modifier| modifier.key.modifier_kind()).collect();
        let lift = self.modifiers.iter_mut().filter_map(|modifier| (!std::mem::replace(&mut modifier.is_lifted, true)).then_some(modifier.key)).collect();
        Verdict::Swallow(Swallowed { control: Some((path, chord_id(&kinds, key), true)), lift })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MOUSE: &str = "Mouse-Keys";
    const MEDIA: &str = "Mouse-Media";
    const MAIN: &str = "Main-Keys";
    const WIN_D: &str = "Custom.Chord_Win_D";

    struct Scene {
        keys: OwnKeys,
        start: Instant,
    }

    fn key(name: &str) -> Key {
        Key::from_name(name).unwrap()
    }

    fn swallow() -> Verdict {
        Verdict::Swallow(Swallowed::default())
    }

    fn chord(id: &str, is_pressed: bool, lift: &[&str]) -> Verdict {
        Verdict::Swallow(Swallowed { control: Some((MOUSE.to_string(), id.to_string(), is_pressed)), lift: lift.iter().map(|name| key(name)).collect() })
    }

    impl Scene {
        fn new() -> Scene {
            let mut keys = OwnKeys::default();
            keys.choose(&[MOUSE, MEDIA].map(path_key).into());
            Scene { keys, start: Instant::now() }
        }

        fn at(&self, time: f64) -> Instant {
            self.start + Duration::from_secs_f64(time / 1000.0)
        }

        fn press(&mut self, name: &str, time: f64) -> Verdict {
            self.keys.on_key(key(name), true, self.at(time), true)
        }

        fn release(&mut self, name: &str, time: f64) -> Verdict {
            self.keys.on_key(key(name), false, self.at(time), true)
        }

        /// A modifier key of a device, with its source.
        fn hold(&mut self, name: &str, path: &str, time: f64) {
            assert_eq!(self.press(name, time), Verdict::Pass);
            self.keys.on_source(key(name).modifier_kind().unwrap(), Some(path));
        }
    }

    #[test]
    fn win_d_of_the_mouse_is_swallowed_with_its_repeats_and_releases() {
        // The usual time between the two keys, and the longest one that the measurement saw.
        for gap in [0.41, 1.55, 11.7] {
            let mut scene = Scene::new();
            scene.hold("LWin", MOUSE, 0.0);
            assert_eq!(scene.press("D", gap), chord(WIN_D, true, &["LWin"]));
            for time in [500.0, 533.0, 566.0] {
                assert_eq!(scene.press("D", time), swallow(), "a held button repeats and does nothing new");
            }
            assert_eq!(scene.release("D", 600.0), chord(WIN_D, false, &[]));
            assert_eq!(scene.release("LWin", 601.0), swallow(), "the programs got this release already");
            assert_eq!(scene.press("D", 602.0), Verdict::Pass);
        }
    }

    #[test]
    fn win_d_of_the_main_keyboard_stays() {
        let mut scene = Scene::new();
        scene.hold("LWin", MAIN, 0.0);
        assert_eq!([scene.press("D", 90.0), scene.press("D", 600.0), scene.release("D", 610.0), scene.release("LWin", 620.0)], [Verdict::Pass, Verdict::Pass, Verdict::Pass, Verdict::Pass]);
    }

    #[test]
    fn the_same_modifier_on_two_devices_lets_all_pass() {
        for (first, second) in [(MAIN, MOUSE), (MOUSE, MAIN)] {
            let mut scene = Scene::new();
            scene.hold("LWin", first, 0.0);
            scene.hold("LWin", second, 50.0);
            assert_eq!([scene.press("D", 50.5), scene.release("D", 180.0), scene.release("LWin", 181.0)], [Verdict::Pass, Verdict::Pass, Verdict::Pass]);
            assert_eq!([scene.press("E", 200.0), scene.release("LWin", 300.0)], [Verdict::Pass, Verdict::Pass]);
        }
        // Another modifier key of the main keyboard is a doubt too.
        let mut scene = Scene::new();
        scene.hold("LShift", MAIN, 0.0);
        scene.hold("LWin", MOUSE, 1.0);
        assert_eq!(scene.press("D", 2.0), Verdict::Pass);
    }

    #[test]
    fn win_of_the_main_keyboard_after_the_lift_does_not_stay_down() {
        let mut scene = Scene::new();
        scene.hold("LWin", MOUSE, 0.0);
        assert_eq!(scene.press("D", 1.0), chord(WIN_D, true, &["LWin"]));
        scene.hold("LWin", MAIN, 60.0);
        assert_eq!(scene.press("E", 70.0), Verdict::Pass);
        // The programs saw a new press, so both releases go to them.
        assert_eq!([scene.release("LWin", 130.0), scene.release("LWin", 200.0)], [Verdict::Pass, Verdict::Pass]);
        assert_eq!(scene.release("D", 201.0), chord(WIN_D, false, &[]));
    }

    #[test]
    fn a_source_that_is_not_known_waits_and_then_passes() {
        let mut scene = Scene::new();
        scene.press("LWin", 0.0);
        assert_eq!(scene.press("D", 1.0), Verdict::Wait);
        scene.keys.on_source(ModifierKind::Win, Some(MOUSE));
        assert_eq!(scene.press("D", 2.0), chord(WIN_D, true, &["LWin"]));
        let mut scene = Scene::new();
        scene.press("LWin", 0.0);
        assert_eq!(scene.press("D", 1.0), Verdict::Wait);
        scene.keys.give_up(key("D"));
        scene.keys.on_source(ModifierKind::Win, Some(MOUSE));
        assert_eq!([scene.press("D", 40.0), scene.release("D", 50.0), scene.release("LWin", 51.0)], [Verdict::Pass, Verdict::Pass, Verdict::Pass], "a passed press stays passed");
        scene.press("LWin", 100.0);
        assert_eq!(scene.press("D", 160.0), Verdict::Pass, "no source for a long time, so no wait");
        let mut scene = Scene::new();
        scene.press("LWin", 0.0);
        scene.keys.on_source(ModifierKind::Win, None);
        assert_eq!(scene.press("D", 1.0), Verdict::Pass, "a program sent Win");
    }

    #[test]
    fn a_media_key_needs_a_fresh_report_of_the_device_alone() {
        let mut scene = Scene::new();
        scene.keys.on_report(Some(MEDIA), scene.at(0.0));
        assert_eq!([scene.press("Browser_Home", 0.49), scene.press("Browser_Home", 500.0), scene.release("Browser_Home", 520.0)], [swallow(), swallow(), swallow()]);
        assert_eq!(scene.press("Browser_Home", 530.0), Verdict::Wait, "one report is for one press");
        scene.keys.on_report(Some(MAIN), scene.at(600.0));
        assert_eq!([scene.press("Volume_Up", 600.3), scene.press("Volume_Up", 900.0), scene.release("Volume_Up", 910.0)], [Verdict::Pass, Verdict::Pass, Verdict::Pass]);
        scene.keys.on_report(Some(MEDIA), scene.at(1000.0));
        scene.keys.on_report(Some(MAIN), scene.at(1001.0));
        assert_eq!(scene.press("Volume_Up", 1002.0), Verdict::Pass, "two devices at the same time");
        scene.release("Volume_Up", 1003.0);
        scene.keys.on_report(Some(MEDIA), scene.at(1100.0));
        assert_eq!(scene.press("Volume_Up", 1151.0), Verdict::Wait, "an old report");
    }

    #[test]
    fn single_keys_and_capital_letters_of_a_second_keyboard_pass() {
        let mut scene = Scene::new();
        assert_eq!([scene.press("A", 0.0), scene.release("A", 10.0)], [Verdict::Pass, Verdict::Pass]);
        scene.hold("LShift", MOUSE, 20.0);
        assert_eq!(scene.press("A", 30.0), Verdict::Pass);
        scene.release("A", 40.0);
        scene.hold("RCtrl", MOUSE, 50.0);
        assert_eq!(scene.press(";", 60.0), chord("Custom.Chord_Ctrl_Shift_vkBA", true, &["LShift", "RCtrl"]));
        assert_eq!(scene.press("C", 70.0), chord("Custom.Chord_Ctrl_Shift_C", true, &[]), "a second key of the same hold needs no second lift");
    }

    #[test]
    fn off_takes_nothing_new_but_keeps_the_releases_right() {
        let mut scene = Scene::new();
        scene.hold("LWin", MOUSE, 0.0);
        scene.press("D", 1.0);
        scene.keys.choose(&BTreeSet::new());
        assert!(!scene.keys.is_on() && scene.keys.is_needed());
        assert_eq!(scene.press("E", 2.0), Verdict::Pass);
        assert_eq!([scene.release("D", 3.0), scene.release("LWin", 4.0)], [chord(WIN_D, false, &[]), swallow()]);
        assert!(!scene.keys.is_needed());
        scene.keys.on_report(Some(MEDIA), scene.at(5.0));
        assert_eq!(scene.press("Browser_Home", 5.1), Verdict::Pass);
    }

    #[test]
    fn something_that_needs_the_keys_gets_them() {
        let mut scene = Scene::new();
        scene.hold("LWin", MOUSE, 0.0);
        let now = scene.at(1.0);
        assert_eq!(scene.keys.on_key(key("D"), true, now, false), Verdict::Pass);
        assert_eq!([scene.press("D", 2.0), scene.release("D", 3.0), scene.release("LWin", 4.0)], [Verdict::Pass, Verdict::Pass, Verdict::Pass]);
    }

    #[test]
    fn lost_releases_block_no_later_key() {
        let mut scene = Scene::new();
        scene.hold("LWin", MOUSE, 0.0);
        scene.press("D", 1.0);
        // The computer slept, and no release came. Now the main keyboard works.
        assert_eq!([scene.press("D", 3_600_000.0), scene.release("D", 3_600_010.0)], [Verdict::Pass, Verdict::Pass]);
        scene.hold("LWin", MAIN, 3_600_020.0);
        assert_eq!([scene.press("D", 3_600_030.0), scene.release("D", 3_600_040.0), scene.release("LWin", 3_600_050.0)], [Verdict::Pass, Verdict::Pass, Verdict::Pass]);
        scene.hold("LWin", MOUSE, 3_600_100.0);
        assert_eq!(scene.press("D", 3_600_101.0), chord(WIN_D, true, &["LWin"]), "the next press of the mouse works again");
    }

    #[test]
    fn a_failed_lift_gives_the_real_release_back() {
        let mut scene = Scene::new();
        scene.hold("LWin", MOUSE, 0.0);
        scene.press("D", 1.0);
        scene.keys.undo_lift();
        assert_eq!(scene.release("LWin", 130.0), Verdict::Pass);
    }
}
