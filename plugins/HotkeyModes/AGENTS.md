# Hotkey Modes

## Purpose

- A hotkey opens a menu of keys (a mode); one key of the menu runs its action. The config section is `[HOTKEY_MODES]`, the action is `EnterHotkeyMode(mode)`. The plan and its state are in `../../HOTKEY_MODES_PLAN.md`.

## Ownership

- `../HotkeyModes.ahk` owns the mode while it is on: the InputHook, the watch timer (clicks, another window, timeout, watchdog), the menu window, and the settings callbacks `GetModesJson` and `SaveModesJson`.
- `HotkeyModeTable.ahk` owns the reading and the checks of the section and the run of one mode (`HotkeyModeRun`), without OS input. `native/core/src/hotkey_modes.rs` is the same in Rust: keep both the same, with the same texts.
- `HotkeyModeMenu.ahk` owns the menu window: `ui/dist/hotkey-mode.html` in a WebView window that takes no focus, on the monitor of the active window.

## Local Contracts

- Lines: `Mode.Key=Action`, `Mode.+Key=Action` for a layer, `Mode.Key=EnterHotkeyMode(Mode.Sub)` for a next level, and options `@title`, `@view` (keyboard, list), `@timeout` (ms, at most 600000), `@other` (leave, pass), `@show` (always, never, or a delay in ms up to 5000). A next level takes the options of its top mode, not its title.
- A wrong line is a sentence, and the other lines work. Escape, Backspace, modifiers alone and mouse buttons are not mode keys. A cycle of next levels is refused. The settings page saves the whole section, only when every line is valid.
- While a mode is on, its keys reach no program. Escape leaves; another key leaves and reaches no program, or with `@other=pass` it reaches the program. The modifiers that were down at the entry do not count until they go up once. A click, another window, the timeout, the watchdog (60 s), suspend, a reload and the end of the app end the mode. The key up of the entry key always goes through.
- The other hotkeys of the app stay on: `AKApp._runHotkeyAction` gives their keys to the mode through `App.HotkeyModeFilter`. The same entry hotkey while its mode is on ends the mode.
- The keys work also when the menu window is late or broken. Nothing may stay held or blocked after the end, also after an error.

## Verification

- `tests/HotkeyModesTests.ahk` checks the table, the run, the keys, the exits and the save with a fake hook, a fake menu and fake input. Run it only with `tests/Run-Suite.ps1`.
- `cargo test -p haribol-core --lib` checks `hotkey_modes.rs`, the mode in `InputEngine` and `GetHotkeyModes`/`SaveHotkeyModes` of `settings_page.rs`.
- A live run with real keys only after a yes of the owner.

## Child DOX Index

- No child DOX files.
