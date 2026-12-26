# native

The Rust version of the Haribol core. Haribol does not use it yet: the AutoHotkey version is still the working app. Features move here one at a time.

## Ownership

- `core/` is the portable part. Never call an operating system here. Its unit tests run on every system.
  - `lib.rs`: the window state, the table in memory, and the `WindowReader` trait.
  - `keys.rs`: the keys, mouse buttons and wheel steps by the names of the config file. A key number is only an identity inside Haribol.
  - `hotkey.rs`: the hotkey text (`#Enter`, `<^>!X`, `*~!Shift`, `F13 Up`, `CapsLock & W`).
  - `input.rs`: the hotkey engine. A backend gives it each key event; it answers block or pass, the hotkeys that fire, and if a mask key or a replay of a held-back key is needed. Hotkeys are subscriptions (`subscribe`, `unsubscribe`) and can change at any time. A capture (`begin_capture`) tells an action the release of its hotkey key or a press of the cancel key.
  - `action_text.rs`: the action text (`Name(value, name=value, Other(1))`). It follows `includes/ActionFormat.ahk`.
  - `actions.rs`: the `Module` trait and the action registry. A module is what the AutoHotkey version calls a plugin; it is compiled into the program.
  - `general.rs`: `IfThenElse`, `RemapKeyTo`, `Run`, `DoNothing`, and the `KeySender` and `Launcher` traits that a backend implements.
  - `config.rs`: the text of `config.ini` and its encodings.
  - `window_actions.rs`: the Window Manager module (`MinimizeWindow`, `CloseWindow`, `ToggleWindowMaximized`, `ToggleWindowOnTop`, `ToggleWindowTransparency`, `ToggleWindowFrame`, `ToggleWindowFullScreen`, and the condition `IsMouseOverWindowTitlebar`), the `window` parameter (`active` or `cursor`), and the `WindowControl` trait that a backend implements.
  - `drag.rs`: the WinDrag module (`EnterWindowMovingMode`, `EnterWindowResizingMode`), the frame arithmetic of a drag, and the `DragController` that runs one drag at a time.
  - `text_locale.rs`: `SwitchKeyboardLayout` (the next layout, or a language number such as `0x0409`) and the `LayoutControl` trait that a backend implements.
  - `workspaces.rs`: the first part of Workspaces (`Switcher`: which window is on which of the eight workspaces, the switch, a window on all workspaces; the actions `SwitchWorkspace`, `SwitchToNextWorkspace`, `SwitchToPrevWorkspace`, `MoveWindowToWorkspace`, `GoWithWindowToWorkspace`, `GoWithWindowToNextWorkspace`, `GoWithWindowToPrevWorkspace`) and the `WorkspaceWindows` trait. No backend implements it yet and `haribol` does not add the module.
  - `runtime.rs`: joins hotkeys and actions (`bind`, `unbind`, `bind_config`, `fire`) and has `ToggleAppSuspend`.
- `windows/` is the Windows backend. Its native functions are written by hand, so the build downloads nothing.
  - `api.rs` and `lib.rs` read the windows and receive their events. They only read.
  - `window_api.rs` and `window_control.rs` find the window of an action and change it. This is the only place that changes a window. A new function that moves, shows or focuses a window needs its own step and the approval of the user.
  - `input_api.rs`, `key_codes.rs` and `input.rs` run the keyboard and mouse hooks and send keys.
  - `launch.rs` starts programs for `Run`: first as a program with arguments, then as a document or an address.
  - `layout.rs` posts the keyboard layout request to the control that has the keyboard.
  - `selftest.rs` and `bin/selftest.rs` check the hooks and the window actions on a real desktop.
  - `bin/haribol.rs` is the core as a console program. `bin/window_probe.rs` prints the read times and prints no window titles.

## Local Contracts

- Haribol is not a copy of AutoHotkey. Do not add the `Send` syntax (`{Blind}`, `{vkE8}`), script variables such as `A_ThisHotkey`, or other parts of a script language. An action gets a `Trigger` with the key of its hotkey. `RemapKeyTo` takes one key name and the optional `keepModifiers`.
- The hooks run in their own thread, which does nothing else. The hook only asks the engine and puts the result into a channel. Actions and key sending run in the thread that reads the channel. Never run an action or wait inside a hook: Windows removes a slow hook without a message.
- A `Condition` of a hotkey runs inside the hook. It must be fast and must not wait.
- Haribol marks the events that it sends (`SIGNATURE` in `input.rs`). The hooks let them pass and do not give them to the engine.
- A blocked press always has a blocked release. A hotkey with a blocked key while Alt or Win is down asks for the mask key, or the release of Alt or Win opens a menu.
- `RemapKeyTo` without `keepModifiers` sends one block: the releases of the held modifier keys, the key, and the presses of the same modifier keys.
- After `RemapKeyTo` presses Alt or Win again, it sends the mask key, or the later release of Alt or Win by the user opens a menu.
- A window action does nothing and answers false when there is no window or the class of the window is in `[GENERAL] BlocklistGlobalWindowClasses`. `ToggleWindowOnTop` refuses a maximized window but can always end the on-top state. It accepts `BorderColor` and draws no border yet.
- Each change of a window is a posted request (`PostMessageW`, `ShowWindowAsync`, `SWP_ASYNCWINDOWPOS`), so a window that does not answer cannot stop Haribol. A style change is not posted, so `change_style` refuses a window that does not answer.
- `ToggleWindowFullScreen` removes the title bar and the size border and maximizes the window, as the AutoHotkey version does. It keeps the old state only in memory.
- `IsMouseOverWindowTitlebar` measures from the window under the pointer. The AutoHotkey version measured from the active window.
- A drag runs in the main thread, not in the hook and not in a loop of its own. The action only starts it. The hook sends the pointer moves while `PointerWatch` is on and the end of the capture; `next_message` joins waiting pointer moves into the newest one. Each frame is computed from the start of the drag.
- A drag has no snapping, no preview, no quick position and no sticky resize yet. Escape puts the window back.
- In the self test, a first own window that the process made after it sent keys did not go on top, although Windows answered success. Windows of other programs were not affected. So the self test runs `windows` before `input`, and Haribol must check this when it gets its own on-top windows.
- The engine looks for a lost release of a modifier key only after 2 seconds without events and never during a send.
- `haribol` without `--live` only observes: no key is held back and no action runs. Keep this the default while the AutoHotkey version is the working app. One key must have one owner: before `--live`, remove the same hotkeys from the AutoHotkey version.
- `bind` refuses a hotkey with an unknown key or an action with a problem, so `haribol` skips the hotkeys of actions that are still only in AutoHotkey and prints them.
- The user does not want the Windows virtual desktops or their action names (`GoToDesktop`, `MoveWindowToDesktop` and the others of `VirtualDesktopManager`). Do not add them, also not as other names for the workspace actions.
- Not here yet: layout names and the layout tooltip, the other window actions, the named window lists, the on-top border, hotkey exclusions by window, a tray icon, saving the config. The codes of the sign keys (`;`, `[`) are the places of the US layout.

## Verification

Run in this folder:

```powershell
cargo test
cargo run --release --bin haribol -- --config ..\config.ini
cargo run --release --bin selftest
cargo run --release --bin window-probe -- 30
```

- `cargo test` changes nothing on the desktop: the tests of `windows/` only check tables and sizes and install no hook.
- `selftest input` presses F24 itself, two times. The programs get one F24 and one F23. It checks that the hooks find the hotkey, hold the key back and send the other key. `selftest windows` shows one small own window for about a second, runs the window actions and a drag without real input on it and never touches a window of another program.
- `haribol --live` changes the input of the working desktop. Ask the user before a run.
- Checked on 2026-12-25 on Windows: `cargo test`, `selftest input` and `selftest windows` passed. Nobody has checked a key that a person presses, a window of another program, `Run`, `SwitchKeyboardLayout`, a drag with a real mouse, or `haribol --live`.

The output goes to `native/target/`, which is not in Git.

## Measured on 2026-12-19 (477 top-level windows, 34 shown)

- Read all windows: Rust 302 ms, AHK 509 ms. Read the shown windows: Rust 22-24 ms, AHK 41 ms. Almost all of the time is inside Windows, so another language alone makes a read only about 1.7 times faster.
- Refresh one window after its event: 0.5 ms. After 20 and 30 s of events, the table and a fresh read had no difference for the shown windows, and one closed window was left in the table. The events, not the language, remove the long reads.
