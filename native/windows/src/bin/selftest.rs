//! Runs the checks of `selftest.rs` on the real desktop. Usage: selftest [input] [windows] [web] [devices] [speech]. Without a word it runs all of them.
//! The exit code is 1 when a check fails.

use haribol_windows::selftest::{run_devices, run_input, run_speech, run_web, run_windows};

fn main() {
    haribol_windows::use_real_pixels();
    let words: Vec<String> = std::env::args().skip(1).collect();
    // The guard check starts this program a second time and ends it by force.
    if words.first().is_some_and(|word| word == haribol_windows::selftest::VICTIM) {
        return haribol_windows::selftest::run_victim(&words[1..]);
    }
    // The clipboard check starts this program in a window station of its own.
    if words.first().is_some_and(|word| word == haribol_windows::selftest::CLIPBOARD_STATION) {
        return haribol_windows::selftest::run_clipboard_station(&words[1..]);
    }
    let wanted = |word: &str| words.is_empty() || words.iter().any(|given| given == word);
    let mut all_passed = true;
    // The key check runs first, because Windows treats a process that sent keys in another way (`set_topmost`), and Haribol sends keys all the time.
    for (word, run) in [("input", run_input as fn() -> (Vec<String>, bool)), ("windows", run_windows), ("web", run_web), ("devices", run_devices), ("speech", run_speech)] {
        if wanted(word) {
            let (lines, passed) = run();
            lines.iter().for_each(|line| println!("{line}"));
            all_passed &= passed;
        }
    }
    println!("{}", if all_passed { "self test passed" } else { "self test FAILED" });
    std::process::exit(if all_passed { 0 } else { 1 });
}
