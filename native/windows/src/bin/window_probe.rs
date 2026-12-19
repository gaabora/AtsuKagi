//! Measures how fast the windows can be read, and if events alone keep the table in memory correct. Read-only.
//! Usage: window-probe [seconds to listen, default 10]. It prints counts and times, never titles.

use haribol_core::{WindowReader, WindowTable};
use haribol_windows::{is_top_level, use_real_pixels, WindowEvents, WindowsReader};
use std::collections::{BTreeMap, HashSet};
use std::time::{Duration, Instant};

fn report(name: &str, mut times: Vec<Duration>) {
    if times.is_empty() {
        println!("{name}: no samples");
        return;
    }
    times.sort();
    let ms = |time: Duration| time.as_secs_f64() * 1000.0;
    println!("{name}: median {:.3} ms, min {:.3}, max {:.3}, samples {}", ms(times[times.len() / 2]), ms(times[0]), ms(times[times.len() - 1]), times.len());
}

fn main() {
    let seconds = std::env::args().nth(1).and_then(|text| text.parse().ok()).unwrap_or(10);
    use_real_pixels();
    let reader = WindowsReader;

    let mut all_times = Vec::new();
    for _ in 0..40 {
        let started = Instant::now();
        let count = reader.read_all().len();
        all_times.push(started.elapsed());
        assert!(count > 0, "Windows returned no window");
    }
    let windows = reader.read_all();
    let shown: Vec<_> = windows.iter().filter(|window| window.visible && !window.cloaked && !window.title.is_empty()).map(|window| window.id).collect();
    println!("windows: {} top-level, {} shown with a title", windows.len(), shown.len());
    report("read all top-level windows", all_times);
    let mut shown_times = Vec::new();
    for _ in 0..40 {
        let started = Instant::now();
        for id in &shown {
            reader.read_window(*id);
        }
        shown_times.push(started.elapsed());
    }
    report("read the shown windows", shown_times);

    // Subscribe first, then read: a change between the two steps is an event, not a loss.
    let events = WindowEvents::subscribe();
    if !events.is_complete() {
        println!("WARNING: Windows refused a part of the event subscription");
    }
    let mut table = WindowTable::default();
    table.load(reader.read_all());
    let (mut received, mut changed, mut refresh_times) = (0usize, 0usize, Vec::new());
    let deadline = Instant::now() + Duration::from_secs(seconds);
    while Instant::now() < deadline {
        let batch = events.wait(deadline.saturating_duration_since(Instant::now()));
        received += batch.len();
        let unique: HashSet<_> = batch.into_iter().collect();
        for id in unique {
            if !table.contains(id) && !is_top_level(id) {
                continue;
            }
            let started = Instant::now();
            let state = reader.read_window(id);
            if table.refresh(id, state) {
                changed += 1;
            }
            refresh_times.push(started.elapsed());
        }
    }
    println!("events in {seconds} s: {received}, window refreshes {}, real changes {changed}", refresh_times.len());
    report("refresh one window after an event", refresh_times);
    let differences = table.differences(&reader.read_all());
    let mut by_field: BTreeMap<&str, usize> = BTreeMap::new();
    for (_, field) in &differences {
        *by_field.entry(field).or_default() += 1;
    }
    println!("table of {} windows against a fresh read: {} differences {:?}", table.len(), differences.len(), by_field);
    let on_screen = differences.iter().filter(|(id, _)| shown.contains(id)).count();
    println!("differences of the shown windows: {on_screen}");
}
