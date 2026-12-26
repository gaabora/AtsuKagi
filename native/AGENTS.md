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
  - `workspaces.rs`: Workspaces. `Switcher` knows which window is on which of the eight workspaces and follows `plugins/Workspaces/WorkspaceSwitcher.ahk`: the switch, a window or a program on all workspaces, the windows of a program that started again (by title), the layout of each set of monitors, focus events and requests, the swap, and the state text. `WorkspacesModule` has the actions `SwitchWorkspace`, `SwitchToNextWorkspace`, `SwitchToPrevWorkspace`, `MoveWindowToWorkspace`, `GoWithWindowToWorkspace`, `GoWithWindowToNextWorkspace`, `GoWithWindowToPrevWorkspace`. A backend implements `WorkspaceWindows`.
  - `dock.rs`: the dock of Workspaces without its window. `Requests` are the windows of other workspaces that wanted the focus, `Reveal` decides when the dock comes and goes, `Order` makes the entries, and `Layout` and `Frame` give the places of the panel and the icons. It follows `plugins/Workspaces/WorkspaceDock.ahk`.
  - `overview.rs`: the map of the eight workspaces without its window: the plane, the camera, the place of a workspace and of a window on the map, and the picture of a window with its frame and its clip. It follows the geometry of `plugins/Workspaces/WorkspaceOverview.ahk`. It also makes the list of the windows on the map (`items`) and the state message for the page (`Map::state`). `OverviewModule` has the action `ToggleWorkspaceOverview`.
  - `map_drag.rs`: a drag on the map of the workspaces. `MapDrag::on_move` tells what changes with one move of the pointer, and `MapDrag::landings` what each real window gets at the end. It follows the drag part of `plugins/Workspaces/WorkspaceOverview.ahk`.
  - `png.rs`: a PNG picture as a `data:` address for a page, without compression, written by hand. The overview sends the icons of the windows this way.
  - `snap.rs`: the magnet of a moving window: which edge of the screen or of another window takes it, and the visible edges of the windows of a desktop. It follows `lib/WindowEdgeSnap.ahk`.
  - `shape.rs`: the new shape of a window that the user drags: move, resize with the two nearest edges, the neighbors on the same line, room for a quick position, tiles. It follows `lib/WindowShape.ahk`.
  - `json.rs`: JSON text for the messages between Haribol and its pages, written by hand. An object keeps the order of its fields.
  - `runtime.rs`: joins hotkeys and actions (`bind`, `unbind`, `bind_config`, `fire`) and has `ToggleAppSuspend`.
- `windows/` is the Windows backend. Its native functions are written by hand, so the build downloads nothing.
  - `api.rs` and `lib.rs` read the windows and receive their events. They only read.
  - `window_api.rs` and `window_control.rs` find the window of an action and change it. This is the only place that changes a window. A new function that moves, shows or focuses a window needs its own step and the approval of the user.
  - `input_api.rs`, `key_codes.rs` and `input.rs` run the keyboard and mouse hooks and send keys.
  - `launch.rs` starts programs for `Run`: first as a program with arguments, then as a document or an address.
  - `layout.rs` posts the keyboard layout request to the control that has the keyboard.
  - `workspace_windows.rs` is the Windows part of Workspaces and follows `plugins/Workspaces/WorkspaceWindows.ahk`. `workspace_events.rs` sends the focus and title events, a tick every 5 s, and `Quit` at Ctrl+C or a close of the console.
  - `paint_api.rs` and `paint.rs` draw a picture with transparency (GDI+) and show it through a layered window. They follow `lib/LayeredPaint.ahk`. `dock_window.rs` is the window of the dock in its own thread: it reads the pointer and the clicks, draws the frames, and hears when a window flashes on the taskbar.
  - `thumbnail.rs`: live pictures of windows (DWM thumbnails), as `lib/WindowThumbnail.ahk`.
  - `web_view.rs`: a WebView2 control inside a window of Haribol, with the COM calls written by hand. It follows `lib/WebViewHost.ahk` and uses the loader `lib/WebViewToo-main/Lib/64bit/WebView2Loader.dll` of the project.
  - `tray_icon.rs`: the icon of the workspaces in the tray: an arrow towards the active workspace, in its color (`TrayIcon` in `[Workspaces]`, on by default). Its thread has a hidden window; a click sends `InputMessage::Tray`. The shape and the texts are in `haribol-core/src/tray.rs`. It follows `plugins/Workspaces/WorkspaceTray.ahk`. Not here: `Hide this icon` of the menu, because the core does not write the config file.
  - `overview_window.rs`: the workspace overview. Its thread owns a black window with the live pictures and, above it, a transparent window with the page `plugins/Workspaces/ui/dist/index.html`. `OverviewHost` is its side in the main thread: it reads the scene from the switcher, opens and closes the map, and does what the page asks. It follows `plugins/Workspaces/WorkspaceOverview.ahk` and `WorkspaceView.ahk`. It also has the Windows side of the drags on the map, and the commands `tile` and `place`.
  - `selftest.rs` and `bin/selftest.rs` check the hooks and the window actions on a real desktop.
  - `bin/haribol.rs` is the core as a console program. `bin/window_probe.rs` prints the read times and prints no window titles.

## Local Contracts

- Two versions have the same behavior while the port goes on: the AutoHotkey plugins and this core. A change of behavior in a ported part goes into both in the same piece of work: `plugins/Workspaces/*.ahk` and `lib/WindowShape.ahk`, `lib/WindowEdgeSnap.ahk` on one side, the files here that say `It follows` on the other side. When the second version cannot change now, add a line to `## Not ported yet` at the end of this file: what changed, in which file, and the date. A change of only the look of the page (`plugins/Workspaces/ui/src`) needs nothing here, because both versions load the same built page. A new or changed message between the page and the host (`ui/src/host.ts`) is a change of behavior.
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
- A dragged window goes to the edges of the work area and of the other windows of the screen (`DragController::snap`, `DragDesk`), with the settings of WinDrag and the rules of `shape.rs`. In a resize the second direction opens after `ResizeAxisThreshold` pixels. All of it works on the visible frame, without the invisible border of Windows. A moved window that the user lets go at an edge of the work area gets the place of that zone (`zone_at`, `Zones`): a half, a quarter, the whole area, or it is minimized. Not in a drag yet: the guide lines, the quick position, the sticky neighbors, the preview of a zone, the old frame of a window that leaves a zone, and the size tip. Escape puts the window back.
- In the self test, a first own window that the process made after it sent keys did not go on top, although Windows answered success. Windows of other programs were not affected. So the self test runs `windows` before `input`, and Haribol must check this when it gets its own on-top windows.
- The engine looks for a lost release of a modifier key only after 2 seconds without events and never during a send.
- `haribol` without `--live` only observes: no key is held back and no action runs. Keep this the default while the AutoHotkey version is the working app. One key must have one owner: before `--live`, remove the same hotkeys from the AutoHotkey version.
- `bind` refuses a hotkey with an unknown key or an action with a problem, so `haribol` skips the hotkeys of actions that are still only in AutoHotkey and prints them.
- The user does not want the Windows virtual desktops or their action names (`GoToDesktop`, `MoveWindowToDesktop` and the others of `VirtualDesktopManager`). Do not add them, also not as other names for the workspace actions.
- Workspaces moves windows only with `--live`: at the start it reads `workspaces-native.state` beside the config file and arranges the windows, and at Ctrl+C it brings every window back and writes the file. Without `--live` the actions only match. The AutoHotkey Workspaces plugin and this one must never run together: both hide windows at the same place (`AWAY`, 20000 pixels to the right), and each would show the windows that the other one hid.
- A workspace change follows the AutoHotkey version: first show, then hide; the stacking order never changes; moves are posted. Before you change the logic of `Switcher`, read the same place in `WorkspaceSwitcher.ahk` and its notes in `plugins/Workspaces/AGENTS.md`.
- The window list `AllWorkspaces` of `[BLOCKLISTS]` is read once at the start and only its `exe:` entries count.
- The dock runs only with `--live` and `DockEnabled` of `[Workspaces]`. Its thread owns the window, the canvas and the icons and never touches the switcher. The main thread gives it a `DockScene` after each message that can change the windows; the dock answers with `InputMessage::Dock`. With `FocusRequests` a window of another workspace that takes the focus by itself, or flashes on the taskbar, stays there and asks in the dock; a click on it brings the user to its workspace.
- The dock window never takes the focus (`WS_EX_NOACTIVATE`) and its empty pixels let the clicks through. It uses the class `STATIC`, so it gets only posted messages; that is enough for the clicks. If the flash message of the shell does not arrive, the cause can be that Windows sends it and does not post it.
- The dock has only the Icons view. Its first button opens the overview (`DockOverviewButton`). Not in the dock yet: the Stage view, the live picture of a window, the menu of an icon, the glass, the colors of windows and workspaces, the mark at the edge while requests wait, and the 48 pixel icon of a program. The slide and the bounce use own curves, not the ones of `Animation`.
- `haribol` and `selftest` ask Windows for real pixels on every monitor (`use_real_pixels`), so the places of the dock and of the windows are true on a scaled monitor.
- A page in a web view talks to Haribol through messages only (`chrome.webview.postMessage` and `WebView::post`). It gets no host object. It may open only the pages that `allows_page` allows; frames, new windows and downloads are always refused. The method numbers in `web_view.rs` are places in the WebView2 interfaces: take a new one from `lib/WebViewToo-main/Lib/WebView2.ahk` or the WebView2 documents, never by a guess. `web_view.rs` is for 64 bit Windows only (a rectangle goes to a function as its address).
- A web view belongs to the thread that made it, and that thread must read its messages. The main thread of `haribol` waits on a channel and reads no messages, so a window with a page needs its own thread, like the dock.
- The overview runs only with `--live`. The action `ToggleWorkspaceOverview` only sends `InputMessage::ToggleOverview`, because the switcher is busy while an action runs; the main loop opens the map. The page sends each wish as a JSON message, the overview thread passes it on as `InputMessage::Overview`, and `OverviewHost::on_event` does it. To close, the main thread first switches the workspace and then tells the thread to zoom to it, so the windows move behind the map.
- A drag on the map: the page only tells that a button went down (`press`). Then the thread of the map reads the pointer, the button, Esc, the quick key and the sticky key for each frame of the screen and sends `OverviewEvent::Hand` when something changed. The main thread asks `MapDrag` for the step, gives the real windows their new size at most each 40 ms, and sends the new places of the pictures back (`OverviewCommand::Drag`). The picture of the dragged window is in a third window above the page (`lift`); it takes the pointer, so it goes away after the drag, at the latest 500 ms after it when the page does not say `settled`. At the end the main thread changes its own list of the windows and does not read the desktop again, because a real window needs some time for its new place.
- The settings of a drag are the ones of WinDrag: `EnableSnapping`, `SnappingDistance`, `SnapToWindows`, `SnapToWindowsDistance`, `ResizeAxisThreshold`, `QuickPositionHotkey`, `StickyResizeModifier`. A hotkey of only modifier signs names its key: `<^` is `LCtrl`.
- Not in the overview yet: `everywhereProgram`, the settings in the middle of the map (the core does not write the config file), a corner by two direction keys, and a close of the map when a workspace hotkey runs while it is open. Nobody has checked a drag on a real desktop: the tests check the rules of a drag without a window, and the self test only checks that the page loads.
- Not here yet: the workspace tray icon, `ToggleProgramEverywhere`, the helper that moves windows of programs that run as administrator, layout names and the layout tooltip, the other window actions, the named window lists, the on-top border, hotkey exclusions by window, a tray icon, saving the config. The codes of the sign keys (`;`, `[`) are the places of the US layout.

## Verification

Run in this folder:

```powershell
cargo test
cargo run --release --bin haribol -- --config ..\config.ini
cargo run --release --bin selftest
cargo run --release --bin window-probe -- 30
```

- `cargo test` changes nothing on the desktop: the tests of `windows/` only check tables and sizes and install no hook.
- `selftest input` presses F24 itself, two times. The programs get one F24 and one F23. It checks that the hooks find the hotkey, hold the key back and send the other key. `selftest windows` shows one small own window for about a second, runs the window actions, a drag without real input, and the hide and show of Workspaces on it. It reads the list of the windows of the user but moves none of them and never touches a window of another program. It also shows the dock for a moment with the test window as its only icon and checks its place; the dock takes no focus. `selftest web` starts WebView2 in a window that never shows, with its data in the folder `haribol-selftest-webview` of the temporary folder, and checks messages in both directions and that another page is refused.
- `haribol --live` changes the input of the working desktop. Ask the user before a run.
- Checked on 2026-12-25 on Windows: `cargo test`, `selftest input` and `selftest windows` passed. Nobody has checked a key that a person presses, a window of another program, `Run`, `SwitchKeyboardLayout`, a drag with a real mouse, a workspace switch with real windows, or `haribol --live`.

The output goes to `native/target/`, which is not in Git.

## Measured on 2026-12-19 (477 top-level windows, 34 shown)

- Read all windows: Rust 302 ms, AHK 509 ms. Read the shown windows: Rust 22-24 ms, AHK 41 ms. Almost all of the time is inside Windows, so another language alone makes a read only about 1.7 times faster.
- Refresh one window after its event: 0.5 ms. After 20 and 30 s of events, the table and a fresh read had no difference for the shown windows, and one closed window was left in the table. The events, not the language, remove the long reads.

## Not ported yet

Changes of the AutoHotkey version that this core does not have yet. Take a line away when the core has the change.

- 2026-12-26, commit `33f66f8`, `plugins/Workspaces.ahk`, `WorkspaceOverview.ahk`, `WorkspaceDock.ahk`: the new setting `DockInOverview` (on by default). The dock stays above the open overview, a click on a window or a request there closes the overview and opens that window, and the overview button closes the overview. The map makes room for the dock: its zoom counts the screen without the dock strip (`_room`, `_mapZoom`, `_mapCamera`), and the grid is in the middle of the rest. The core hides the dock while the overview is open. The author said that nobody has checked this on a real desktop yet, so it can still change.
- 2026-12-26, commits `00e2ea7`, `9759318`, `a9a30ae`, `plugins/Workspaces/WorkspaceQuick.ahk`: the quick panel beside the workspaces of the overview. The state message has a new optional field `quick` (`rect`, `items`). The page has the new commands `quick`, `quick-add`, `quick-remove`, `quick-move`; `value` is the number of an item, or the number and a step. The icons of the items come as `icon` messages with the ids -1, -2 and so on. The panel is a strip as wide as the dock at the side opposite to the dock; in the mode `auto` only when the grid leaves that room. New settings: `QuickPanel` (auto, on, off) and `QuickItems` (JSON). Programs start through Explorer, so they do not get administrator rights. The author said that nobody has checked it on a real desktop yet.
