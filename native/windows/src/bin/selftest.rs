//! Runs the checks of `selftest.rs` on the real desktop. Usage: selftest [input] [windows]. Without a word it runs both.
//! The exit code is 1 when a check fails.

use haribol_windows::selftest::{run_input, run_windows};

fn main() {
    let words: Vec<String> = std::env::args().skip(1).collect();
    let wanted = |word: &str| words.is_empty() || words.iter().any(|given| given == word);
    let mut all_passed = true;
    for (word, run) in [("input", run_input as fn() -> (Vec<String>, bool)), ("windows", run_windows)] {
        if wanted(word) {
            let (lines, passed) = run();
            lines.iter().for_each(|line| println!("{line}"));
            all_passed &= passed;
        }
    }
    println!("{}", if all_passed { "self test passed" } else { "self test FAILED" });
    std::process::exit(if all_passed { 0 } else { 1 });
}
