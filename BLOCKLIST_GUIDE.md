# Windows where a hotkey or an action is off

Some programs need a key for themselves: a music editor needs the right mouse button, a terminal needs Ctrl+C. There are two ways to leave such windows alone:

- **Off in these windows**: one hotkey is off in the windows you choose. The program gets the key as if there is no hotkey.
- **Window lists**: named lists of windows that many hotkeys, and some plugins, can share.

## Switch one hotkey off in some windows

Open Settings > Hotkeys and click the pencil of the hotkey. The part "Off in these windows" has:

- **Check**: which window is compared.
  - `Auto`: the window the action works on. That is the window of the action (active or under the cursor); a drag or a gesture works under the cursor. An action without a window uses the keys: under the cursor for a mouse button or the wheel, else the active window.
  - `Under the cursor`, `Active`: always this window.
  - `Either`: one of the two is enough.
- **Programs**: "+ Add open window" shows the open programs, or type a name such as `notepad.exe`. "More conditions" adds a part of the title, a window class or a part of the program path.
- **Shared lists**: names of window lists.

The row of the hotkey then says for example "Off in: REAPER.exe".

Good to know:

- In such a window the real key goes to the program, with press, release, drag and double click.
- For `A & B` hotkeys the first key can stay taken, because other combinations can start with it.
- Hotkeys that Workspaces handles itself, and the Reload App and Suspend App hotkeys, work in every window.

### In config.ini

The section `[HOTKEY_EXCLUSIONS]` has the same keys as `[HOTKEYS]`. The value is JSON in one line. A hotkey without exclusions has no line here.

```ini
[HOTKEYS]
RButton=EnterGestureMode(fingers=1, movingThreshold=4)

[HOTKEY_EXCLUSIONS]
RButton={"check":"auto","lists":["NoRightClickGesture"],"windows":["exe:reaper.exe","title:Notes"]}
```

`check` is `auto`, `cursor`, `active` or `either`. The app writes letters that are not English as `\u041F`. A wrong text or an unknown list name goes to the Logs page, and the hotkey works.

## Window lists

Open Settings > Hotkeys > Window lists to add, rename, edit and delete lists. A row says which hotkeys use the list.

- A change works at once for all hotkeys that use the list.
- A new name goes to every hotkey that uses the list, also to the text of its action.
- A deleted list goes out of the hotkeys, so they work in its windows again. The question before it names these hotkeys.
- Lists that a plugin uses keep their name and cannot be deleted. Their windows can change.

In `config.ini` the lists are in the section `[BLOCKLISTS]`, one list per line, with commas between the windows:

```ini
[BLOCKLISTS]
NoMoveResize=Progman, Shell_TrayWnd
NoRightClickGesture=exe:REAPER.exe
Games=exe:game.exe, path:\Games\, title:Chess
```

| Entry | A window fits when |
|---|---|
| `exe:name.exe` | its program file has this name |
| `class:Name` or only `Name` | its window class has this name |
| `path:part` | the full path of its program contains this text |
| `title:part` | its title contains this text |

Upper and lower case are the same. One entry that fits is enough. An entry cannot contain a comma.

Built-in lists come with the app and hold the windows of Windows itself: `Desktop`, `Taskbar` (with the previews of its buttons), `Tray` (the window of the hidden tray icons), `StartMenu` (also search) and `AltTab`. They are not in `config.ini`, you cannot change, rename or delete them, and an update can change them. Hotkeys and actions use them as other lists. A new list cannot have their names.

Two lists belong to plugins: `NoMoveResize` (windows that Window Stash leaves alone) and `NoCtrlCHotkey` (windows where Text Locale Manager does not send Ctrl+C). The app adds them again when they are missing. A list with the name `Global` holds windows that no window action changes.

## Run another action in some windows

`SkipIfBlocklisted(list, action, fallback)` runs `fallback` when the window under the cursor is in the list, else `action`. To only switch a hotkey off, use "Off in these windows" instead.

```ini
#j=SkipIfBlocklisted(Games, GoToNextDesktop, ShowAppInfo)
```

## For plugin developers

```autohotkey
if (this.IsInBlocklist("NoMoveResize", hwnd))
  return
```

Without a window handle `IsInBlocklist` uses the window under the cursor. `includes/WindowPatterns.ahk` is the only code that compares windows with patterns; the exclusions of hotkeys use it too (`includes/HotkeyExclusions.ahk`).

## When it does not work

1. Look at the Logs page for a warning about the hotkey or the list name.
2. `ShowWindowInfo` (default `Win+Alt+I`) shows the class and the program of a window. Compare it with the entry.
3. Try `Either` for Check: then the active window and the window under the cursor both count.
4. Changes in the settings window work at once. After you change `config.ini` by hand, reload the app.

See also `ACTION_CATALOG.md` for the actions and `PLUGIN_API.md` for plugins.
