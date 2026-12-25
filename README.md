# Haribol!

Haribol! is portable utility that combines window manager, virtual desktops, dynamic hotkeys manager, keyboard layout switching, touch gesture simulation, and small everyday workflow shortcuts on Windows.

It is built around a plugin system, but you do not need to think about plugins to start using it. Run the script, open Settings from the tray icon, and enable only the parts you want.

## Why Use It

- Move, resize, maximize, minimize, pin windows with keyboard and mouse shortcuts like in KDE but even more flexible.
- Switch virtual desktops faster and move windows between them.
- Convert mistyped text between keyboard layouts.
- Use mouse-driven gesture actions.
- Run app actions from schedules, short intervals, idle state, battery state, power source, and window conditions.
- Keep hotkeys and plugin enable/disable settings in one config file and one settings window.
- See startup diagnostics, logs, and config problems in the built-in UI.

## Quick Start

1. Install AutoHotkey v2.
2. Run [Haribol!.ahk](Haribol!.ahk).
3. Find the tray icon and open `Settings` from the tray menu.
4. Adjust plugins, hotkeys, sounds, and theme settings.
5. Reload the app from the tray menu or use the configured reload hotkey.

Notes:

- The repo already includes [VirtualDesktopAccessor.dll](VirtualDesktopAccessor.dll), so virtual desktop actions can work without an extra download.
- A compiled build can be produced with the workspace `build` task if you want an `.exe`.

## Configuration Basics

- [ACTION_CATALOG.md](ACTION_CATALOG.md): action reference.
- [PLUGIN_API.md](PLUGIN_API.md): plugin authoring guide.
- [BLOCKLIST_GUIDE.md](BLOCKLIST_GUIDE.md): how to switch hotkeys and actions off in some windows.

## Plugin Overview

| Plugin | Purpose | Status |
|---|---|---|
| `WindowManager` | Minimize, maximize, fullscreen, on-top, transparency, window info | Stable |
| `WindowResizeDialog` | Numeric and keyboard-driven window resizing and positioning | Stable |
| `KDEMoverSizer` | Drag-based moving/resizing with snapping and axis lock | Stable |
| `VirtualDesktopManager` | Switch desktops, move windows between desktops, rename desktops | Stable |
| `SyntheticWorkspaces` | Group windows into eight workspaces on the same Windows desktop | Optional; live MVP checks remain |
| `TouchGesturesSimulator` | Mouse-driven touch gesture simulation | Stable |
| `TextLocaleManager` | Keyboard layout switching and text layout conversion | Stable |
| `Automations` | Scheduled and conditional actions, battery monitoring, OSD tools, and safe window tasks | Available |
| `ControlSurface` | On-screen picture of a hardware control surface; its buttons run Haribol actions from a Zone file | New; mouse only, no MIDI yet |
| `TextToSpeech` | Windows SAPI speech support placeholder | Experimental |
| `SwapButtonsHandler` | Future mouse button remapping | Experimental |
| `ShellMessageHook` | Low-level shell window event hooks | Experimental |
| `RDPWindowHandler` | RDP-specific window handling | Experimental |


## Example Hotkeys

These examples come from the current default config.

| Hotkey | Action | What it does |
|---|---|---|
| `Win+Left Click` | `EnterWindowMovingMode` | Move the window under the cursor |
| `Win+Right Click` | `IfThenElse(IsMouseOverWindowTitlebar, MinimizeWindow(window=cursor), EnterWindowResizingMode)` | Minimize from title bar, otherwise resize |
| `Win+Middle Click` | `IfThenElse(IsMouseOverWindowTitlebar, CloseWindow(window=cursor), ToggleWindowMaximized(window=cursor))` | Close or maximize hovered window |
| `Win+Enter` | `ToggleWindowMaximized` | Toggle maximize on the active window |
| `Ctrl+Win+Alt+Space` | `ToggleWindowTransparency` | Toggle transparency on the active window |
| `Win+WheelUp` | `IfThenElse(IsMouseOverWindowTitlebar, GoWithWindowToPrevDesktop(window=cursor), GoToPrevDesktop)` | Switch desktop, or move with hovered window |
| `CapsLock` | `SwitchKeyboardLayout()` | Switch current keyboard layout |
| `Ctrl+CapsLock` | `SwitchSelectedTextLayout()` | Convert selected text using a supported installed layout pair |
| `RButton` | `EnterGestureMode(fingers=1, movingThreshold=4)` | Right-button gesture mode, off in the windows of the list NoRightClickGesture |
| `XButton2` | `EnterGestureMode(4, 4, ToggleTaskView)` | Four-finger gesture mode with Task View fallback |

See the full list in [includes/defaultConfig.ahk](includes\defaultConfig.ahk).

## Synthetic Workspaces

Open `Settings > Plugins` and check that `Synthetic Workspaces` is enabled. Its settings page is hidden when the plugin is off. Start from `Settings > Synthetic Workspaces > Open overview`. These workspaces group real windows; they do not replace Windows virtual desktops.

- With `CapsLock workspace input` on (the default), press CapsLock first, then hold a physical WASD direction for 100 ms. For example, W selects the top workspace and W+D selects the top right. Release all direction keys before the next choice. CapsLock+Space opens or closes the overview. A CapsLock tap still runs its configured action on release; the default is to switch keyboard layout.
- In the overview, WASD changes the selection. Enter or E confirms; Escape or Q goes back. E and Q can be changed or removed. To use only the settings button or your own workspace hotkeys, turn off `CapsLock workspace input`.
- For the **new overview**, enable `Use the new workspace overview` and reload when ready. It is off by default. Each cell shows one workspace on the monitor under the pointer. To see a separate map per monitor, turn on `Show overview on all monitors`.
- In the new overview, drag a card to move it. Right-drag resizes a supported window; the gesture is configurable. These edits are a draft. Choosing a workspace or window, or closing the overview, applies the draft to the destination first. Other workspaces get their new positions when you enter them. Snapping and tiling are off by default. To use tiles, enable `Enable window tiling in the new overview`, reload, then turn tiling on for a workspace in Control Center.
- `Hide windows of other workspaces` chooses how windows of other workspaces are hidden. `Move outside the screen` (the default) moves them past the desktop edge with the same size; maximized windows are minimized. `Color cover` keeps them on screen below one color cover per monitor. Reload Haribol after a change. Hidden windows still show in the taskbar and Alt+Tab; choosing one there switches to its workspace.
- To change the ring around the last active window, open `Control Center > Window outline`, choose the window, then pick its color. `Reset to automatic color` uses the window border color if available, then an icon color, then a fallback. A custom color stays with a unique window profile. If Haribol cannot identify the window, the choice lasts only for this session. This does not change the real window border.

If switching stops or you lose access to a window, use `Restore all windows` in the plugin settings or `Restore synthetic workspace windows` in the tray. This stops workspace switching so you can reach your windows, and it returns windows that were moved outside the screen. See the [workspace actions](ACTION_CATALOG.md#syntheticworkspaces) and the [remaining MVP checks](SYNTHETIC_WORKSPACES_MVP.md#mvp-8).

## Automations

Open `Settings`, then select `Automations`. You can add an automation from an example or build one from these parts:

- One or more five-field schedules or short intervals. Intervals are stored in milliseconds and start at `1000 ms` in this version.
- Optional idle, window, power, charging, or battery conditions. Top-level conditions use AND. Nested OR and NOT groups are also available.
- Any registered app action, such as `PreventSleep()` or `ShowLowBatteryOsd()`.
- Options for catch-up, run logging, error messages, and a concise tray row.

The weekly timetable uses a compact 7 by 24 grid. `Extend` adds temporary schedule triggers and requires an expiry date. The tray `Automations` submenu shows the next known run and lets you run, test, enable, disable, edit, or extend an automation by its stable ID.

Automation records are stored in `automations.json` beside the active config file. Battery trend samples are stored separately in `automation-history.sqlite3`. The fake screensaver action only draws black overlays and keeps the computer awake. It does not lock or secure the computer.

## Settings And Troubleshooting

Open `Settings` from the tray icon to manage:

- General app settings
- Theme values
- Enabled and disabled plugins
- Hotkeys
- Logs
- Problems detected during startup/config validation

If something does not work:

1. Open the `Problems` tab in Settings and fix invalid hotkeys or action names.
2. Open the `Logs` tab and check which plugins and actions were loaded.
3. Verify the target plugin is not listed in `GENERAL.DisabledPlugins`.
4. Check [BLOCKLIST_GUIDE.md](BLOCKLIST_GUIDE.md) if an action appears to do nothing in a specific app.
5. For virtual desktop actions, confirm [VirtualDesktopAccessor.dll](VirtualDesktopAccessor.dll) is present.

Useful built-in controls:

- Reload hotkey default: `Ctrl+Win+Alt+Backspace`
- Suspend hotkey default: `Ctrl+Win+Alt+Esc`
- Tray menu: `Settings`, `Reload`, `Disable`, `Exit`
- Automations tray submenu: next run, open settings, run or extend an automation, and optional pinned automation rows

## Browser UI Development

Install [Bun](https://bun.sh/) if it is not available. From the repository root, run:

```text
bun run dev
```

Open [the Automations preview](http://127.0.0.1:3001/?page=plugin-Automations). No package install or application build is needed. The server uses the same HTML, CSS, and JavaScript as the application. Save a UI file to reload the browser page automatically. Restart the command after changes to `includes/ui/dev/server.ts`.

To review real settings, generate `_debug.js` by opening application Settings with Debug or Trace logging enabled, then open [the read-only snapshot](http://127.0.0.1:3001/?source=debug&page=plugins) or choose `_debug.js` in the source selector. The server parses the saved state as JSON and never executes the generated script. The preview shows the snapshot time. General settings, plugin pages, hotkeys, and logs come from that file, not a live app connection. Saves and actions are disabled, browser edits are ignored, and automation rules are unavailable because the snapshot does not contain them. A missing or invalid snapshot shows an error instead of examples. Opening Settings again refreshes the snapshot and reloads the browser preview. The snapshot contains local settings and logs; do not publish it.

- In example mode, the preview bar selects normal data, an empty list, long text, an invalid rule, or a save error. It also switches the theme and resets the current example.
- Mock automation changes stay in browser storage. The open section, automation draft, timetable, and scroll position are restored after a page reload in the same tab.
- Run and Test only add simulated log entries. They do not run Windows commands. The preview has no scheduler and does not check real battery or window state.
- The mock host supports General and plugin settings and hotkey edits. Native input recording and file browsing require the application. Use F12 for browser developer tools.
- The development server listens only on `127.0.0.1:3001`. It serves files from `includes/ui/`, not the repository root. The only extra endpoint reads the known `_debug.js` snapshot; it cannot write app settings or call AHK.

The preview uses full-page live reload, not JavaScript module replacement. It keeps the existing classic scripts and does not add a production bundling step. For example, add `&scenario=long&theme=dark` to the preview URL to inspect long text in the dark theme.

The title bar search finds settings and actions by name, description, or assigned hotkey. For example, use `move window`, `drag anywhere`, `Win + Mouse Left`, or `#LButton`. Press Ctrl+K to focus search, use arrow keys to select a result, then press Enter to open its page and highlight the control. Search opens collapsed groups when needed. The remove button beside a hotkey asks for confirmation before it changes the assignment.

Window Manager has a Window highlights group. Active window highlighting is enabled by default and uses the Windows accent color. Turn off Use Windows accent color to set a custom color. The active color takes priority over an on-top border while the window has focus; the on-top color returns after focus changes. You can review these controls in [the window highlights example](http://127.0.0.1:3001/?scenario=window-highlights&page=plugin-WindowManager).

## Advanced Docs

- [ACTION_CATALOG.md](ACTION_CATALOG.md)
- [PLUGIN_API.md](PLUGIN_API.md)
- [BLOCKLIST_GUIDE.md](BLOCKLIST_GUIDE.md)
- [ROADMAP.md](ROADMAP.md)
