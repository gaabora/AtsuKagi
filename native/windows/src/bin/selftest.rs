//! Runs the checks of `selftest.rs` on the real desktop. Usage: selftest [input] [windows] [web]. Without a word it runs all of them.
//! The exit code is 1 when a check fails.

use haribol_windows::selftest::{run_input, run_web, run_windows};

fn main() {
    haribol_windows::use_real_pixels();
    let words: Vec<String> = std::env::args().skip(1).collect();
    let wanted = |word: &str| words.is_empty() || words.iter().any(|given| given == word);
    let mut all_passed = true;
    // The window check runs first: on this Windows, a first own window made after the process sent keys does not go on top, although SetWindowPos answers success.
    for (word, run) in [("windows", run_windows as fn() -> (Vec<String>, bool)), ("web", run_web), ("input", run_input)] {
        if wanted(word) {
            let (lines, passed) = run();
            lines.iter().for_each(|line| println!("{line}"));
            all_passed &= passed;
        }
    }
    println!("{}", if all_passed { "self test passed" } else { "self test FAILED" });
    std::process::exit(if all_passed { 0 } else { 1 });
}
