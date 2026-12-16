# Haribol panel plan

## Goal

A panel that is between the Windows taskbar and a dock. It shows the windows of the active workspace, groups of windows from the other workspaces, custom button bars, and a tray. Every part can be configured. When the panel is complete, Haribol can run as the Windows shell instead of Explorer.

## Decisions

- The panel lives in the SyntheticWorkspaces plugin, because it needs the workspace runtime. `PanelRuntime.ahk` is portable (no platform calls). `Windows/PanelHost.ahk` owns the WebView window, the app bar, native menus and window commands. `panel-ui/` holds the Svelte view.
- Until Haribol is the shell, the panel runs next to the Windows taskbar. It does not hide the Windows taskbar.
- Window clicks must be predictable: a click on a window button activates the window; a click on the button of the window that is already active minimizes it; a click on a minimized window restores it. A click on a window of another workspace switches to that workspace and activates the window.
- Menus (window actions, the list of a workspace group) are native Windows menus, so the panel window can stay thin.
- Button bars work like the Total Commander button bar: each button has an icon, a command, parameters, a start folder and a tooltip. A button can open another bar as a menu. Bars are stored in their own JSON file.
- Tray: re-implement the tray host from public Microsoft documentation of `Shell_NotifyIcon`, `NOTIFYICONDATA` and the `TaskbarCreated` message. ManagedShell (Apache-2.0) is a reference for behavior only. bbLean is GPL: do not copy its code.

## Steps

1. Panel core (current step)
   - The windows of the active workspace, with icon and title. The active window is marked, a minimized window is dimmed, a window that does not respond is marked.
   - Other workspaces: one group button for each workspace that has windows (color, label, count, the first icons). A click opens a menu of its windows. Settings can also show their windows in the panel, or hide them.
   - A 3 x 3 map of the 8 workspaces: a click switches.
   - A clock.
   - A right-click menu on a window: restore, minimize, maximize, move to a workspace, close.
   - Settings: on or off, edge (bottom, top, left, right), size, monitors (primary or all), reserve screen space (app bar), auto-hide, titles.
2. Button bars like Total Commander: configuration file, editor, drop a file on a bar to add a button, icons from programs and icon files.
3. Tray
   - Simple part: keyboard layout, volume, network, Haribol status, a button that opens the hidden icons of the Windows taskbar.
   - Real icons of other programs: an own `Shell_TrayWnd` window that gets `Shell_NotifyIcon` messages through `WM_COPYDATA`, forwards them to the Explorer tray while Explorer runs, and announces itself with `TaskbarCreated`. Then icon clicks, tooltips, balloons as Haribol notifications.
4. Shell mode: start Haribol as the user shell, hide the Explorer taskbar when Explorer runs, desktop and launcher.

## Later

- Window previews on hover.
- Group buttons of one app (several windows of one program in one button).
- Reorder buttons by drag.
- Windows of the monitor only, on each monitor.
