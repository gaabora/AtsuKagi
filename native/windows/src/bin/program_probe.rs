//! Measures how long the list of the programs takes. Read-only.
//! Usage: program-probe [folder] [depth, default 2]. It prints counts and times, never names.

use haribol_core::programs::{join, scan, Folder, Programs, Rule};
use haribol_windows::programs::{read_details, system_apps};
use std::time::Instant;

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let started = Instant::now();
    let apps = system_apps().unwrap_or_else(|problem| {
        println!("WARNING: {problem}");
        Vec::new()
    });
    let with_target = apps.iter().filter(|app| !app.target.is_empty()).count();
    let with_arguments = apps.iter().filter(|app| app.has_arguments).count();
    println!("apps of the system: {}, {with_target} with a file, {with_arguments} with arguments, {} ms", apps.len(), started.elapsed().as_millis());

    let Some(path) = arguments.first() else {
        return;
    };
    let depth = arguments.get(1).and_then(|text| text.parse().ok()).unwrap_or(2);
    let folder = Folder { path: path.clone(), depth, types: vec!["exe".to_string()], shows: true };
    let started = Instant::now();
    let (found, closed) = scan(&folder);
    println!("folder: {} programs, {} folders did not open, {} ms", found.len(), closed.len(), started.elapsed().as_millis());
    let mut programs = join(apps, found);
    let started = Instant::now();
    programs.iter_mut().for_each(read_details);
    let described = programs.iter().filter(|program| !program.description.is_empty()).count();
    println!("together: {}, {described} with a description, details {} ms", programs.len(), started.elapsed().as_millis());
    let mut settings = Programs::default();
    settings.folders.push(folder);
    for text in ["hide icon:none", "hide name:unins", "hide name~:help|readme"] {
        let hidden = Rule::parse(text).map(|rule| settings.preview(&rule, None, &programs).len());
        println!("{text}: {hidden:?}");
    }
}
