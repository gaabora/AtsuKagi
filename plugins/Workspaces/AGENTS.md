# Workspaces

Eight workspaces and an overview, without a panel, tray, tiles or wallpaper. It is the small replacement of `SyntheticWorkspaces`; only one of the two can run. `../Workspaces.ahk` has the settings, keys, the state file and the event hook.

- `WorkspaceSwitcher.ahk`: which window belongs to which workspace, and the switch. No operating system call.
- `WorkspaceWindows.ahk`: the Windows part. Another system needs a class with the same methods.
- `WorkspaceOverview.ahk`: the map, the drags and the commands of the menus. Windows draws the live pictures (DWM thumbnails).
- `WorkspaceView.ahk`: the transparent web window above the pictures, its messages and the window icons. It makes the window with `lib/WebViewHost.ahk`; the page gets no host function and talks only through messages.
- `ui/`: the page of that window, made of `@karatala/ui` with the KoMandir theme: names, icons, outlines, dimming, menus, the search, the settings and the hint line. `ui/src/Center.svelte` is the control center in the middle of the map, `ui/src/model.ts` has the logic without DOM, `ui/src/host.ts` the list of messages. `ui/dist` is in Git: run `bun run build` in `ui/` after a change.
- The geometry of a drag is in `lib/WindowShape.ahk`. Its settings are the ones of WinDrag, read at each open of the overview.

## Rules

- Keep it small. Before you add a check or a repair, show in a log or a test that it is needed. When a fix does not help, remove it.
- No window cache and no regular check. `Read` lists the visible windows at each switch, which took 24 ms for 33 windows (2026-12-19). A window that is not known yet belongs to the active workspace.
- A hidden window moves right by `AWAY` and keeps its size. The stacking order never changes, so nothing restacks windows.
- Moves use SWP_ASYNCWINDOWPOS: a slow program never holds the switch. The plan after a move uses `_hidden`, not the position that Windows reports, because the move can still be on its way.
- The snap distance is in pixels of the map, because the hand works on the map. The resize resistance is in pixels of the desktop.
- A drag changes only the size of the real window. `MoveWindow` sets its place at the end.
- There is one page window for the whole run (`Prepare`, about 0.6 s, 3 s after the start). Its start waits for messages, so a key can run `Open` in it: `_isPreparing` stops a second page, which the overview would forget on the screen above all windows. `Open` does nothing until the page is made.
- The page gets all pointer and key events. For a drag it only tells that a button went down; then AutoHotkey reads the pointer itself, so a drag does not wait for messages.
- The quick position key sets place and size. With the sticky key too, the windows at that place make room. There is no tile mode and nothing is stored: tiles are windows that touch.
- A window that is wholly behind a larger one comes above it on the map (`_liftCovered`), so the user can take it. The desktop does not change: the picture fades with the zoom. A window that the user drags goes to the top on the desktop too (`Raise`).
- The search (`F`) looks in title, program file and workspace name. The results are in stacking order, and the map dims the other windows.
- The settings of the control center come from the plugin descriptors (`_readOptions`): all settings of Workspaces with a `control`, and the snapping of WinDrag. A new setting needs no code in the page.
- The menu has no command for a thing that a click does. The place icons are drawn from the same numbers that Haribol! gets.
- A new mouse or key action needs its hint in `hintsFor`.
- Windows cannot round a live picture. The 4 px frame of the page covers its square corners, so the picture of a window is 4 px smaller on each side, and the frame leaves out the higher windows itself (`framesOf`). During the zoom this inset goes to zero.
- Frames: white or grey for the last active window, the border color of WindowManager for a window that is always on top, both for both, dark for the others. The accent color marks the window that a click opens (`goal`): the one under the pointer, else the last active one of that workspace. A maximized or fullscreen window has no frame and no inset, unless it is always on top or the goal. Only the current workspace and one with a color have an outline.
- The page draws two or three frames later than Windows moves a live picture. So the name and frame of a dragged window are live pictures too: the page draws them in a strip below the screen, and `_placeSprites` moves them in the same step as the window. The web window is therefore higher than the screen. With a second monitor below, that strip would be visible there.
- In a drag, the picture of the window and these sprites are in a transparent window above the page (`_liftHwnd`), so the dimming, outlines and names of the page never cover a part of it. At the end the picture goes back below the page; the window goes when the page has drawn the name again.
- Windows that overlap share one plate with their icons in the row (`overlapsOf`, `Group`). The frame of the goal is visible as a whole, also behind higher windows, so a plate icon under the pointer shows its window.
- `Tools.svelte` has the buttons of the window under the pointer and of its workspace. The set of window buttons is a setting (`WINDOW_BUTTONS`). The workspace toolbar has a place of its own in the row (`workspaceTools`), because between the workspaces are only 10 px.
- A swap of two workspaces changes only the numbers: the user stays with the same windows, so no window moves.
- A click on a minimized window restores it and stays in the overview.
- A window on all workspaces has the home 0. `Read` gives it the active workspace and `Everywhere`, so all other code treats it as a window of the active workspace. Its focus never switches.
- A narrow, high window has its buttons in a column (`windowTools`).
- Each set of monitors has its layout: every 5 s `Snapshot` keeps each normal window in shares of the work area of its monitor (`layout` lines in the state file). After a change of the monitors and at the start, `Relayout` gives a known set its own layout back and a new set the shares of the old one. A window without a layout outside every monitor comes to the nearest edge. Snapshot does nothing while the monitors differ from the last known set, because Windows has moved the windows then.
- The two pins (keep on top, all workspaces) and the move to another workspace are in the "More" menu of a window. "More" is the first button. A column has the reverse order: Close at the top, "More" at the bottom. A pin has its own button only while it is on, or when its setting asks for one (`windowButtons`).
- An icon in the row at the bottom of a workspace (`Place.inRow`) gets no window buttons, because they would lie on other icons. Its name is above the row, in the middle of its group. While the pointer is anywhere on the row, the icons on the windows of that workspace fade out, except the icon of the window under the pointer; they come back 150 ms after the pointer leaves, so a short way between icons does not blink. An icon takes a press like its window: left moves, right resizes.
- A label never lies on a higher window. A minimized or fully covered window has its icon in the row at the bottom of its workspace. An owned window without a title gets no label: it is a shadow.
- Names and colors of workspaces are `look` lines in the state file.
- When a window of another program gets the focus while the overview is open (the task manager, Alt+Tab, the taskbar), the overview closes and does not change the focus (`Close(0, 0, true)`), because it is above all windows.
- The taskbar, the windows it owns (tooltips, thumbnails), the start menu, and the switcher of Alt+Tab with the empty `ForegroundStaging` window that Windows focuses before and after it (`IsShell`, the built-in window lists Taskbar, Tray, StartMenu and AltTab of `includes/WindowLists.ahk`) belong to no workspace. A focus on them never switches: a right click in the tray gives the taskbar the focus first.
- The only event is the change of the active window. Ignore it when that window no longer has the focus, else the old workspace comes back. Every event still becomes the last known focus, in order, and the hook also gets windows of Haribol (its tray menu, its settings): a window that Windows picks itself after a hidden, minimized, closed, or cloaked window had the focus is not a choice of the user, so the focus goes back to the active workspace. After the taskbar or Alt+Tab the window before it counts, so minimizing with a taskbar button does not switch, and a window chosen with Alt+Tab switches to its workspace.
- Windows does not let Haribol (no admin rights) move a window of a program that runs as administrator: `SetWindowPos` gives error 5. Then `WorkspaceWindows.MoveAsAdmin` sends the move as WM_COPYDATA to `AdminMover.ahk`, which runs with the highest rights through the scheduled task "Haribol admin mover" and only calls `SetWindowPos` with move flags. Workspaces runs the task at start and again when the helper is missing (at most every 30 s); the helper ends a minute after Haribol. The user makes the task once with admin rights; without it, such windows stay on all workspaces.
- When a program closes and starts again, its new windows get the workspaces of its old windows back, in the order they closed (`gone` lines: workspace, process id, name of the program file and window class, place in the layout of the monitors, title). An old window with the same title wins, so many VS Code windows go back to their own workspaces, and the window also gets its old place. A `home` line has the same fields: after a reboot every handle is new, so `Restore` turns the homes of closed windows into `gone` entries. Only a window of another process counts, so a new window of a running program stays on the active workspace. When such a window gets the focus, the user goes to its workspace.
- An exit (not a reload) brings every window back to the screen. The windows of the active workspace come above the others in their order, without always on top, and its last active window gets the focus.
- The state file is written at most once a minute and at exit. After a crash, windows that are outside the screen and not in the file come back on the active workspace.

## Verification

- `bun run check` and `bun test` in `ui/`. `bun build.ts --example <folder>` builds the page with an example map for a normal browser.
- `tests/WorkspacesTests.ahk --cli` uses a desktop in memory, and one real window outside the monitors. The look of the overview and the focus need a live check.
