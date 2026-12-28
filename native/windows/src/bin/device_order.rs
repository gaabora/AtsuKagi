//! Measures if the source of a key is known before the keyboard hook must answer (`device_order.rs` of the library). It holds no key back and shows only keys of the chosen device.
//! Usage: device-order <vendor:product, for example 3151:3020> [seconds, default 30]

use std::time::Duration;

fn main() {
    let words: Vec<String> = std::env::args().skip(1).collect();
    let Some(ids) = words.first() else {
        println!("Usage: device-order <vendor:product, for example 3151:3020> [seconds, default 30]");
        std::process::exit(2);
    };
    let seconds = words.get(1).and_then(|text| text.parse().ok()).unwrap_or(30u64).min(600);
    println!("Press the special buttons of the device {ids} for {seconds} seconds, each one about 10 times. All keys work as always.");
    match haribol_windows::device_order::measure(ids, Duration::from_secs(seconds)) {
        Ok(lines) => lines.iter().for_each(|line| println!("{line}")),
        Err(problem) => {
            println!("{problem}");
            std::process::exit(1);
        }
    }
}
