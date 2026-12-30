//! Makes the icon files of Haribol again when one of their SVG files changed, so a build always has the icons of the current drawings.
//! The program loads `assets/app.ico` and `assets/disabled.ico` at its start. `tools/app-icons.ts` of the shared repository makes them from `app-icons.json`; it writes only a file that changed.
//! A build never fails because of the icons: without Bun, the tool or the `sharp` package it gives a warning, and the old icon files stay.

use std::path::Path;
use std::process::Command;

/// The files that the icons come from, from the Haribol root. A new source in `app-icons.json` goes here too.
const SOURCES: [&str; 5] = ["app-icons.json", "assets/app.svg", "assets/app-small.svg", "assets/disabled.svg", "assets/disabled-small.svg"];
const OUTPUTS: [&str; 2] = ["assets/app.ico", "assets/disabled.ico"];
const TOOL: &str = "vendor/shared/tools/app-icons.ts";

fn main() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join("..");
    println!("cargo:rerun-if-changed=build.rs");
    for file in SOURCES.iter().chain(&OUTPUTS).chain(&[TOOL]) {
        println!("cargo:rerun-if-changed={}", root.join(file).display());
    }
    if !root.join(TOOL).is_file() {
        println!("cargo:warning=The icons are not made again: {TOOL} is not there. Update the shared repository.");
        return;
    }
    match Command::new("bun").arg(TOOL).current_dir(&root).output() {
        Ok(output) if output.status.success() => {}
        Ok(output) => {
            let message = String::from_utf8_lossy(&output.stderr);
            println!("cargo:warning=The icons are not made again: {}", message.trim().replace('\n', " "));
        }
        Err(error) => println!("cargo:warning=The icons are not made again: Bun did not start ({error})."),
    }
}
