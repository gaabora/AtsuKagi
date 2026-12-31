# Haribol panel plan

Status: this plan describes the panel of the old SyntheticWorkspaces plugin. The panel was removed on 2026-12-26, so no step below is in the program now: "Was done" means done in the removed code. The user chose the first step of a new panel on 2026-12-30: each part at its own place. The windows stay in the dock, and the clock and the tray are islands of the Rust version (`native/AGENTS.md`, "Islands"). The setting `JoinClock` makes one island of the two. The other forms (one bar, islands in a row) can come later from the same parts.

## Goal

A panel that is between the Windows taskbar and a dock. It shows the windows of the active workspace, groups of windows from the other workspaces, custom button bars, and a tray. Every part can be configured. When the panel is complete, Haribol can run as the Windows shell instead of Explorer.

## Decisions

- The first panel lived in the old SyntheticWorkspaces plugin, which was removed on 2026-12-26; its code (`PanelRuntime.ahk`, `Windows/PanelHost.ahk`, `panel-ui/`) is in the Git history before that change. A new panel needs the `Workspaces` plugin.
- Until Haribol is the shell, the panel runs next to the Windows taskbar. It does not hide the Windows taskbar.
- Window clicks must be predictable: a click on a window button activates the window; a click on the button of the window that is already active minimizes it; a click on a minimized window restores it. A click on a window of another workspace switches to that workspace and activates the window.
- Menus (window actions, the list of a workspace group) are native Windows menus, so the panel window can stay thin.
- Button bars use the toolbar file of KoMandir, the user's own file manager (source: the `folder-sync` folder of the KoMandir repository in `bun`, files `src/toolbar-file.ts`, `src/file-manager/toolbar.ts`, `src/file-manager/commands.ts`). The file is `{"default": layout, "current": layout}`; the panel uses `current`, else `default`. A layout has `display` (icons, text or both), `items` (command ids, or groups `{id, label, icon, commands, hidden}` that open a menu) and `appearance` (by id or `group:` id: `display`, and `row` top or bottom; without a row, items after the first half go to the bottom row when there are more than 4). Programs use the KoMandir custom command form: `commands` is a list of `{id, label, icon, tooltip, executable, arguments, workingDirectory, windowMode, iconSource}`, and an item names one as `custom:` id. Haribol adds `action` (a Haribol action, the same text as in a hotkey) in place of `executable`. KoMandir icon catalog names are not known here: then the program icon shows. The file is `panel-toolbar.json` next to `config.ini`; `panel-toolbar.example.json` shows the form.
- Tray: re-implement the tray host from public Microsoft documentation of `Shell_NotifyIcon`, `NOTIFYICONDATA` and the `TaskbarCreated` message. ManagedShell (Apache-2.0) is a reference for behavior only. bbLean is GPL: do not copy its code.

## Steps

1. Panel core (was in work when the panel was removed)
   - The windows of the active workspace, with icon and title. The active window is marked, a minimized window is dimmed, a window that does not respond is marked.
   - Other workspaces: one group button for each workspace that has windows (color, label, count, the first icons). A click opens a menu of its windows. Settings can also show their windows in the panel, or hide them.
   - A 3 x 3 map of the 8 workspaces: a click switches.
   - A clock.
   - A right-click menu on a window: restore, minimize, maximize, move to a workspace, close.
   - Settings: on or off, edge (bottom, top, left, right), size, monitors (primary or all), reserve screen space (app bar), auto-hide, titles.
2. Button bars in the KoMandir form
   - Was done: the file, built-in commands `overview` and `settings`, Haribol actions, programs with an argument list, working folder and window mode, groups as menus, icons from programs, icon files and symbols, two rows in a panel of 56 px or more.
   - Next: an editor in the panel, and a file dropped on the bar adds a button.
3. Tray
   - Simple part: keyboard layout, volume, network, Haribol status, a button that opens the hidden icons of the Windows taskbar.
   - Real icons of other programs: an own `Shell_TrayWnd` window that gets `Shell_NotifyIcon` messages through `WM_COPYDATA`, forwards them to the Explorer tray while Explorer runs, and announces itself with `TaskbarCreated`. Then icon clicks, tooltips, balloons as Haribol notifications.
   - Was done (setting `PanelTrayIcons`, off by default, not yet checked live): `PanelTray.ahk` keeps the icons by the Shell_NotifyIcon rules; `Windows/PanelTrayHost.ahk` reads SHELLTRAYDATA (NOTIFYICONDATAW with 32-bit handles), keeps a copy of each icon, raises its window above the Explorer taskbar every 500 ms, sends every message on to Explorer with a 2 s timeout, and sends clicks in the form of the icon version (version 4: point in wParam, event and id in lParam, then NIN_SELECT or WM_CONTEXTMENU).
   - Next: the simple part, balloons as notifications, the icon rectangle query (WM_COPYDATA kind 3) answered with the panel button.
4. Shell mode: start Haribol as the user shell, hide the Explorer taskbar when Explorer runs, desktop and launcher.

## Later

- Window previews on hover.
- Group buttons of one app (several windows of one program in one button).
- Reorder buttons by drag.
- Windows of the monitor only, on each monitor.
