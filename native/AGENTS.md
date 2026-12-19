# native

The first step of the Rust version of the Haribol backend. Haribol does not use it yet: it only reads windows and measures the speed.

- `core/` is the portable part: the window state, the table in memory, and the `WindowReader` trait. Never call an operating system here. Its unit tests run on every system.
- `windows/` reads the windows of Windows and receives their events. Its native functions are in `src/api.rs`, written by hand, so the build downloads nothing. They only read. A function that moves, shows or focuses a window needs its own step and the approval of the user.
- `window-probe` prints the read times, and compares the table that events keep with a fresh read. It prints no window titles.
- `is_top_level` is needed because events also come for child windows.

Run in this folder:

```powershell
cargo test
cargo run --release --bin window-probe -- 30
```

The output goes to `native/target/`, which is not in Git.

## Measured on 2026-12-19 (477 top-level windows, 34 shown)

- Read all windows: Rust 302 ms, AHK 509 ms. Read the shown windows: Rust 22-24 ms, AHK 41 ms. Almost all of the time is inside Windows, so another language alone makes a read only about 1.7 times faster.
- Refresh one window after its event: 0.5 ms. After 20 and 30 s of events, the table and a fresh read had no difference for the shown windows, and one closed window was left in the table. The events, not the language, remove the long reads.
