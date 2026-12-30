# Hotkey modes (leader key menus): plan

Status: steps 1 to 4 are done in both versions (✅ below); step 5, the live run, waits for the owner. Code: `plugins/HotkeyModes.ahk` with `plugins/HotkeyModes/`, `native/core/src/hotkey_modes.rs`, the mode in `native/core/src/input.rs`, `native/windows/src/mode_menu.rs`, and the pages in `ui/src/hotkeys/modes/`. Browser preview: the menu page `/hotkey-mode.html` (`&theme=light`), the clickable sample `/?scenario=hotkey-mode`, and the page Hotkey Modes with `?scenario=default` (invented data).

Where the result differs from the first plan: the menu has no Auto view; mouse buttons are never mode keys (a click ends the mode); the other hotkeys of the app stay on and give their keys to the mode; the menu is in the middle of the monitor of the active window, not near the pointer.

## What the user gets

- A hotkey such as `Alt+F1` enters a mode. While the mode is on, a small mini keyboard shows near the pointer or at the center of the active monitor: the keys of the mode are lit and carry the names of their actions, the other keys are dim.
- A key of the mode runs its action and the mode ends. A key can also open a deeper mode (`W` › Send to › `3`), and Backspace goes one level up.
- Escape ends the mode, and nothing runs. Any other key also ends the mode (see "Other keys" below).

## Config

One new section, so the old `[HOTKEYS]` lines stay as they are and both versions read the same text:

```ini
[HOTKEYS]
!F1=EnterHotkeyMode(Windows)

[HOTKEY_MODES]
Windows.E=ToggleWindowMaximized
Windows.F=ToggleWindowFullScreen
Windows.W=EnterHotkeyMode(Windows.SendTo)
Windows.SendTo.1=MoveWindowToWorkspace(1)
Windows.@title=Windows
Windows.@timeout=0
```

- A mode is a name; a dot makes a deeper level. A key is the key name of the hotkey format (`E`, `1`, `F5`, `Space`, `;` written as `vkBA`), with modifiers if wanted (`+E` is Shift+E inside the mode).
- `EnterHotkeyMode(name)` is a normal action, so any hotkey, a device button, a tray click or an automation can open a mode, and the action editor and the conflict check already know it.
- Options start with `@`: `@title`, `@timeout` (milliseconds, 0 = none, at most 600000), `@other` (`leave` or `pass`, see below), `@show` (`always`, `never`, or a delay in ms up to 5000), `@view` (`keyboard` or `list`). A next level takes the options of its top mode, but not its title.
- A wrong line is a sentence in the log and on the settings page; the other lines work. Escape, Backspace, modifiers alone and mouse buttons cannot be mode keys.

## Enter and leave

- Enter: the action starts the mode and the overlay. If the mode is on already, the same hotkey leaves it (a toggle), so the user is never stuck.
- Modifiers still held from `Alt+F1`: the mode waits for nothing. The first key press is read without the modifiers that were down when the mode started, until each of them goes up once. So `Alt+F1` then `E` works with Alt still held, and `Alt` up alone does nothing. A modifier that is pressed again inside the mode counts (`+E`).
- Leave: after an action, Escape, another key, the timeout (if set), a click outside, a focus change to another window of another program, the lock screen, Suspend, a config reload, and the end of Haribol.

## Modifier layers (Shift + E)

- A level can have keys with a modifier (`Windows.+M=MinimizeOtherWindows`). Each modifier set is a layer: the plain keys, the Shift keys, and so on.
- While the modifier of a layer is held, the menu shows that layer at once: its keys are lit and named, the plain keys go quiet. When it goes up, the plain keys come back. The modifier key itself is lit in the menu ("2 more") when its layer has keys, and a click on it switches the layer (for the mouse).
- A modifier alone never leaves the mode and is swallowed only if it has a layer; otherwise it goes to the program as usual.
- Held modifiers after the entry: the rule above stays. A modifier that was down at the entry (the Alt of `Alt+F1`) is shown as held and is ignored until it goes up once, so it never opens its own layer by accident. So a mode that `Shift+F1` enters gets its Shift layer only after Shift went up and down again. A modifier that was not down at the entry (Shift after `Alt+F1`) opens its layer at once, even while Alt is still held.
- A key with a modifier that has no layer (Ctrl + E when the mode has no Ctrl keys) is an other key: it ends the mode.
- AutoHotkey: the InputHook sees the modifier state in `OnKeyDown`; the overlay gets the layer from `GetKeyState` on each modifier change (`KeyOpt` with `N` on the modifiers). Rust: the engine already tracks the modifiers; the layer is part of the mode state.

## The menu

- One keyboard component for the menu and for the mini keyboard of the hotkey editor (`ui/src/hotkeys/KeyboardBoard.svelte`): the same compact keyboard with Ctrl, Win, Alt and Shift on both sides, in two looks.
- In the menu a key of the mode is tinted by its group (window, desktops, close, more keys) with the theme colors of the category icons; the key name is at the top left, the second layout letter small beside it, and the action name inside the key, up to two lines. A key that opens a deeper level has a `›` mark. Keys with nothing to do are flat and quiet, but readable.
- `@view`: `keyboard` (the default) or `list` (only the keys of the mode, by group, for a small menu). A keyboard that does not fit the monitor gets smaller.
- Inside a key the action name is the main text, at the left; the key letter is quiet at the top right with the Russian letter smaller beside it; the `›` of a next level is at the bottom right. Groups are the plugins of the actions.
- The window takes no focus and is above the others: `WS_EX_NOACTIVATE` in both versions, a page window of the kind `Overlay` in Rust. It opens hidden at the start, and it shows only after the page has drawn and sent its size, so there is no white flash. The keys work also when the menu is late.

## Keys inside the mode

- The keys of the mode are swallowed: no program gets them.
- Escape is swallowed.
- Other keys: by default (`@other=leave`) the key ends the mode and is swallowed too, so a typo types nothing. With `@other=pass` the key ends the mode and goes to the program, as in Vim-like leader keys. The sample shows `leave`.
- Mouse buttons: a click ends the mode and goes to the program. Mouse buttons are never mode keys.
- Key repeat of a mode key does not run the action again.

## Safety: the keyboard is never left blocked

- AutoHotkey: the mode is an `InputHook("L0 I1")` with `VisibleText` and `VisibleNonText` false (the keys are swallowed), `KeyOpt("{All}", "N")` for `OnKeyDown`/`OnKeyUp`, and the modifiers visible (`V N`). A key of `@other=pass` is sent again after the end. An InputHook ends by itself with `Stop()`, a timeout or the end key, and Windows takes the hook away if the script hangs (LowLevelHooksTimeout), so no key stays blocked. The other hotkeys of the app stay on, but `AKApp._runHotkeyAction` gives their keys to the mode (`HotkeyModeFilter`), so the order of the hooks does not matter.
- Rust core: a new state of the engine in `input.rs`, next to `capture`: `mode: Option<ModeState>`. Each press is matched against the table of the level; the outcome says block, fire, or leave. The engine already answers "block or pass" for each event, so no second hook is needed. A watchdog in the main loop ends a mode that is on for more than 60 seconds without a key, even with `@timeout=0`, and logs it.
- A key that is down when the mode starts (the `F1` of `Alt+F1`): its release goes to the program as usual, never swallowed alone.

## Layouts

- Mode keys are keys, not letters: `E` is the key with E on the US keyboard, also in the Russian layout (AHK takes vk45 for `E`; the Rust engine uses virtual keys). The overlay shows the Latin letter large and the letter of the active layout small in the corner (the sample shows the Russian one).

## Exclusions and conflicts

- The hotkey that enters a mode has its exclusions as any other hotkey (`[HOTKEY_EXCLUSIONS]`). A mode has no list of its own: once it is on, it works everywhere until it ends.
- Conflicts: inside one level a key can have one entry (the settings page blocks the second, the host checks again). The keys of a mode never conflict with normal hotkeys, because those are off while the mode is on.
- A mode that enters itself, or a chain without an end, is refused on save (a cycle check over `EnterHotkeyMode` lines).

## Settings page

- A page "Hotkey modes" (or a tab of Hotkeys): a list of modes, each with its entry hotkey, title and options as segments (`@other`: leave · pass; `@show`: always · after · never).
- The editor is the mini keyboard itself: click a key, choose the action in the action editor that the Hotkeys page uses, or "Deeper mode". The lit keys and their names look as in the overlay, so the user sees what they will get. Drag a binding to another key to move it (done; "Move to another key" does the same from the keyboard, two keys with actions change places, and Undo takes the last move back).
- The recorder of the entry hotkey is the normal one.

## What AutoHotkey offers, and what it does not

- `InputHook` with `KeyOpt` and `OnKeyDown`: the base of the mode (above). It sees keys by VK/SC, so layouts are no problem.
- Hotkey with `&` (`CapsLock & E`): only two keys, no menu, and the first key must be held. Not enough.
- AHK has no key sequence (`KeySequence` is a Qt name; AHK has no such hotkey). Sequences like `Alt+F1, E` are exactly what the InputHook gives.

## Steps

1. ✅ Core: `[HOTKEY_MODES]` reading, the cycle check and the action `EnterHotkeyMode`, with tests in both versions (no input).
2. ✅ Engine: the mode state in `input.rs` and the InputHook in AHK, with the safety rules above and tests that feed events, never real keys.
3. ✅ Menu window: a WebView window without focus with `ui/dist/hotkey-mode.html`, on the monitor of the active window.
4. ✅ Settings page with the keyboard editor (`HotkeyModesPanel.svelte`).
5. A live run only with the owner's yes.
