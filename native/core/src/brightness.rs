//! The brightness of the monitors: the actions `ChangeBrightness` and `SetBrightness`. Only this core has them, not the AutoHotkey version.
//! A monitor answers slowly (often 50 ms and more), so an action only sends an `Order`. The backend runs `Dimmer::run` on a thread of its own with all orders that wait there: many fast steps become one new value for each monitor.

use crate::action_text::Param;
use crate::actions::{Action, Invocation, Module};
use crate::Rect;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::rc::Rc;

/// The name of the module and of its page in the settings window.
pub const MODULE: &str = "Brightness";
/// A value that this module wrote or read counts this long. After that the user can have used the buttons of the monitor, so it is read again.
const KEEP_MS: u64 = 3000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Target {
    /// The monitor at this place, the one under the mouse.
    At(i32, i32),
    All,
    /// The number of a monitor from 1, in the order of the system.
    Number(usize),
}

/// Percent of the range of the monitor.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wish {
    Set(i32),
    Change(i32),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Order {
    pub target: Target,
    pub wish: Wish,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Screen {
    /// The name of the system, the same until the monitors change.
    pub name: String,
    pub bounds: Rect,
}

/// The brightness as the monitor counts it, from 0 to `most`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Level {
    pub now: u32,
    pub most: u32,
}

/// The monitors of the operating system. Each call can be slow. An error is a sentence for the user.
pub trait Screens {
    /// The monitors that are on now. The other calls use a name of the newest list.
    fn list(&mut self) -> Vec<Screen>;
    fn read(&mut self, name: &str) -> Result<Level, String>;
    fn write(&mut self, name: &str, value: u32) -> Result<(), String>;
}

/// What the user sees after some orders.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Report {
    /// One line for each monitor, and the percent of the first one for the bar.
    Changed(String, u8),
    Problem(String),
}

struct Known {
    percent: i32,
    level: Level,
    at: u64,
}

#[derive(Default)]
pub struct Dimmer {
    known: HashMap<String, Known>,
    /// The problems that the user saw, each with its monitor. A monitor that works again can tell a new one.
    told: HashSet<(String, String)>,
}

fn holds(bounds: &Rect, x: i32, y: i32) -> bool {
    (bounds.left..bounds.left + bounds.width).contains(&x) && (bounds.top..bounds.top + bounds.height).contains(&y)
}

fn percent_of(level: Level) -> i32 {
    ((f64::from(level.now) * 100.0 / f64::from(level.most.max(1))).round() as i32).clamp(0, 100)
}

fn value_of(percent: i32, most: u32) -> u32 {
    (f64::from(percent) * f64::from(most) / 100.0).round() as u32
}

/// The value after all wishes, one after the other, as if each one was done alone.
fn follow(start: i32, wishes: &[Wish]) -> i32 {
    wishes.iter().fold(start, |percent, wish| match wish {
        Wish::Set(value) => *value,
        Wish::Change(step) => percent.saturating_add(*step),
    }.clamp(0, 100))
}

impl Dimmer {
    /// Does all orders with at most one new value for each monitor. `now` is a time in milliseconds.
    pub fn run(&mut self, screens: &mut dyn Screens, orders: &[Order], now: u64) -> Vec<Report> {
        let list = screens.list();
        self.known.retain(|name, _| list.iter().any(|screen| screen.name == *name));
        let mut wishes: BTreeMap<usize, Vec<Wish>> = BTreeMap::new();
        let mut problems = Vec::new();
        for order in orders {
            let places: Vec<usize> = match order.target {
                Target::All => (0..list.len()).collect(),
                Target::At(x, y) => list.iter().position(|screen| holds(&screen.bounds, x, y)).into_iter().collect(),
                Target::Number(number) => (1..=list.len()).contains(&number).then(|| number - 1).into_iter().collect(),
            };
            if let (Target::Number(number), true) = (order.target, places.is_empty()) {
                problems.extend(self.tell("", format!("There is no monitor {number}")));
            }
            for place in places {
                wishes.entry(place).or_default().push(order.wish);
            }
        }
        let mut lines = Vec::new();
        for (place, wishes) in wishes {
            let name = &list[place].name;
            let label = if list.len() > 1 { format!("Monitor {}: ", place + 1) } else { String::new() };
            match self.change(screens, name, &wishes, now) {
                Ok(percent) => {
                    self.told.retain(|(known, _)| known != name);
                    lines.push((format!("{label}{percent} %"), percent as u8));
                }
                Err(problem) => {
                    self.known.remove(name);
                    problems.extend(self.tell(name, format!("{label}{problem}")));
                }
            }
        }
        let mut reports = Vec::new();
        if let Some((_, first)) = lines.first() {
            reports.push(Report::Changed(lines.iter().map(|(line, _)| line.as_str()).collect::<Vec<_>>().join("\n"), *first));
        }
        // Two notes cannot show at the same time, so a problem comes last and stays.
        if !problems.is_empty() {
            reports.push(Report::Problem(problems.join("\n")));
        }
        reports
    }

    fn change(&mut self, screens: &mut dyn Screens, name: &str, wishes: &[Wish], now: u64) -> Result<i32, String> {
        let (start, level) = match self.known.get(name).filter(|known| now.saturating_sub(known.at) < KEEP_MS) {
            Some(known) => (known.percent, known.level),
            None => {
                let level = screens.read(name)?;
                (percent_of(level), level)
            }
        };
        let percent = follow(start, wishes);
        let value = value_of(percent, level.most);
        if value != level.now {
            screens.write(name, value)?;
        }
        self.known.insert(name.to_string(), Known { percent, level: Level { now: value, ..level }, at: now });
        Ok(percent)
    }

    /// The problem, when the user did not see it yet.
    fn tell(&mut self, name: &str, problem: String) -> Option<String> {
        self.told.insert((name.to_string(), problem.clone())).then_some(problem)
    }
}

pub struct BrightnessModule {
    /// The place of the mouse.
    pub pointer: Rc<dyn Fn() -> Option<(i32, i32)>>,
    /// Gives the order to the thread of the backend and does not wait.
    pub send: Rc<dyn Fn(Order)>,
}

fn target_of(text: &str, pointer: &dyn Fn() -> Option<(i32, i32)>) -> Result<Target, String> {
    match text.trim().to_ascii_lowercase().as_str() {
        "" | "cursor" => pointer().map(|(x, y)| Target::At(x, y)).ok_or_else(|| "the place of the mouse is not known now".to_string()),
        "all" => Ok(Target::All),
        number => number.parse().ok().filter(|number| *number > 0).map(Target::Number).ok_or_else(|| format!("monitor must be cursor, all or a number from 1, not \"{text}\"")),
    }
}

fn number_of(call: &Invocation, name: &str, least: i32) -> Result<i32, String> {
    let text = call.text(name);
    text.trim().parse().ok().filter(|number| (least..=100).contains(number)).ok_or_else(|| format!("{name} must be a whole number from {least} to 100, not \"{text}\""))
}

impl Module for BrightnessModule {
    fn id(&self) -> &'static str {
        MODULE
    }

    fn actions(&self) -> Vec<Action> {
        let action = |name, description, param: Param, wish: fn(&Invocation) -> Result<Wish, String>| {
            let (pointer, send) = (self.pointer.clone(), self.send.clone());
            Action { name, description, params: vec![param, Param::optional("monitor", "cursor")], handler: Box::new(move |call| {
                send(Order { wish: wish(call)?, target: target_of(&call.text("monitor"), pointer.as_ref())? });
                Ok(true)
            }) }
        };
        vec![
            action("ChangeBrightness", "Make a monitor brighter or darker by one step", Param::optional("step", "10"), |call| number_of(call, "step", -100).map(Wish::Change)),
            action("SetBrightness", "Give a monitor this brightness", Param::required("value"), |call| number_of(call, "value", 0).map(Wish::Set)),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::actions::{ActionRegistry, Trigger};
    use std::cell::RefCell;

    /// Monitors side by side, each 100 wide, with their level. None: the monitor does not answer.
    #[derive(Default)]
    struct Fake {
        levels: Vec<Option<Level>>,
        reads: usize,
        writes: Vec<(String, u32)>,
    }

    impl Fake {
        fn with(levels: &[(u32, u32)]) -> Fake {
            Fake { levels: levels.iter().map(|(now, most)| (*most > 0).then_some(Level { now: *now, most: *most })).collect(), ..Fake::default() }
        }
    }

    impl Screens for Fake {
        fn list(&mut self) -> Vec<Screen> {
            (0..self.levels.len()).map(|place| Screen { name: place.to_string(), bounds: Rect { left: place as i32 * 100, top: 0, width: 100, height: 100 } }).collect()
        }

        fn read(&mut self, name: &str) -> Result<Level, String> {
            self.reads += 1;
            self.levels[name.parse::<usize>().unwrap()].ok_or_else(|| "no answer".to_string())
        }

        fn write(&mut self, name: &str, value: u32) -> Result<(), String> {
            self.writes.push((name.to_string(), value));
            self.levels[name.parse::<usize>().unwrap()].as_mut().ok_or("no answer")?.now = value;
            Ok(())
        }
    }

    fn change(step: i32) -> Order {
        Order { target: Target::At(50, 50), wish: Wish::Change(step) }
    }

    #[test]
    fn many_fast_steps_are_one_new_value() {
        let (mut dimmer, mut screens) = (Dimmer::default(), Fake::with(&[(40, 80), (10, 100)]));
        let reports = dimmer.run(&mut screens, &[change(10), change(10), change(-5)], 0);
        assert_eq!(reports, [Report::Changed("Monitor 1: 65 %".into(), 65)]);
        assert_eq!((screens.reads, screens.writes.as_slice()), (1, [("0".to_string(), 52)].as_slice()));
    }

    #[test]
    fn a_step_never_leaves_the_range_and_a_step_back_works_at_once() {
        let (mut dimmer, mut screens) = (Dimmer::default(), Fake::with(&[(95, 100)]));
        // Two steps over the end are not counted: the way back starts at 100.
        assert_eq!(dimmer.run(&mut screens, &[change(10), change(10), change(-10)], 0), [Report::Changed("90 %".into(), 90)]);
        assert_eq!(dimmer.run(&mut screens, &[change(-100), change(-100)], 0), [Report::Changed("0 %".into(), 0)]);
        // At the end nothing is sent, but the user sees the value.
        let count = screens.writes.len();
        assert_eq!(dimmer.run(&mut screens, &[change(-10)], 0), [Report::Changed("0 %".into(), 0)]);
        assert_eq!(screens.writes.len(), count);
        assert_eq!(dimmer.run(&mut screens, &[change(i32::MAX), change(i32::MAX)], 0), [Report::Changed("100 %".into(), 100)]);
    }

    #[test]
    fn small_steps_of_a_coarse_monitor_add_up() {
        let (mut dimmer, mut screens) = (Dimmer::default(), Fake::with(&[(5, 10)]));
        for time in 0..5 {
            dimmer.run(&mut screens, &[change(2)], time);
        }
        assert_eq!((screens.reads, screens.levels[0].unwrap().now), (1, 6));
    }

    #[test]
    fn after_a_pause_the_monitor_is_read_again() {
        let (mut dimmer, mut screens) = (Dimmer::default(), Fake::with(&[(50, 100)]));
        dimmer.run(&mut screens, &[change(10)], 0);
        // The user turned it down with the buttons of the monitor.
        screens.levels[0] = Some(Level { now: 20, most: 100 });
        assert_eq!(dimmer.run(&mut screens, &[change(10)], KEEP_MS), [Report::Changed("30 %".into(), 30)]);
    }

    #[test]
    fn all_monitors_change_and_one_without_an_answer_is_told_once() {
        let (mut dimmer, mut screens) = (Dimmer::default(), Fake::with(&[(50, 100), (0, 0), (20, 100)]));
        let all = Order { target: Target::All, wish: Wish::Set(70) };
        let changed = Report::Changed("Monitor 1: 70 %\nMonitor 3: 70 %".into(), 70);
        let problem = Report::Problem("Monitor 2: no answer".into());
        assert_eq!(dimmer.run(&mut screens, &[all], 0), [changed.clone(), problem.clone()]);
        assert_eq!(dimmer.run(&mut screens, &[all], 0), std::slice::from_ref(&changed));
        // It answers for some time, so the next problem is news again.
        screens.levels[1] = Some(Level { now: 1, most: 100 });
        dimmer.run(&mut screens, &[all], 0);
        screens.levels[1] = None;
        assert_eq!(dimmer.run(&mut screens, &[all], KEEP_MS), [changed, problem]);
        assert_eq!(dimmer.run(&mut screens, &[Order { target: Target::Number(4), ..all }], 0), [Report::Problem("There is no monitor 4".into())]);
        // The mouse is on no monitor: nothing to do and nothing to say.
        assert_eq!(dimmer.run(&mut screens, &[Order { target: Target::At(-5, 0), ..all }], 0), []);
    }

    #[test]
    fn the_actions_send_an_order_and_name_a_wrong_value() {
        let sent = Rc::new(RefCell::new(Vec::new()));
        let orders = sent.clone();
        let mut registry = ActionRegistry::default();
        registry.add_module(&BrightnessModule { pointer: Rc::new(|| Some((7, 8))), send: Rc::new(move |order| orders.borrow_mut().push(order)) }).unwrap();
        let run = |text: &str| registry.run(text, &Trigger::default());
        for text in ["ChangeBrightness", "ChangeBrightness(-5, all)", "SetBrightness(70, 2)", "SetBrightness(value=0, monitor=Cursor)"] {
            assert_eq!(run(text), Ok(true), "{text}");
        }
        assert_eq!(*sent.borrow(), [
            Order { target: Target::At(7, 8), wish: Wish::Change(10) },
            Order { target: Target::All, wish: Wish::Change(-5) },
            Order { target: Target::Number(2), wish: Wish::Set(70) },
            Order { target: Target::At(7, 8), wish: Wish::Set(0) },
        ]);
        for text in ["SetBrightness(101)", "SetBrightness(-1)", "ChangeBrightness(much)", "ChangeBrightness(5, left)", "ChangeBrightness(5, 0)"] {
            assert!(run(text).is_err(), "{text}");
        }
        assert_eq!(sent.borrow().len(), 4);
    }
}
