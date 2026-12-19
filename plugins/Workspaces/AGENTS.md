# Workspaces

Eight workspaces and an overview, without a panel, tray, tiles or wallpaper. It is the small replacement of `SyntheticWorkspaces`; only one of the two can run. `../Workspaces.ahk` has the settings, keys, the state file and the event hook.

- `WorkspaceSwitcher.ahk`: which window belongs to which workspace, and the switch. No operating system call.
- `WorkspaceWindows.ahk`: the Windows part. Another system needs a class with the same methods.
- `WorkspaceOverview.ahk`: the map. Windows draws live pictures (DWM thumbnails).

## Rules

- Keep it small. Before you add a check or a repair, show in a log or a test that it is needed. When a fix does not help, remove it.
- No window cache and no regular check. `Read` lists the visible windows at each switch, which took 24 ms for 33 windows (2026-12-19). A window that is not known yet belongs to the active workspace.
- A hidden window moves right by `AWAY` and keeps its size. The stacking order never changes, so nothing restacks windows.
- Moves use SWP_ASYNCWINDOWPOS: a slow program never holds the switch. The plan after a move uses `_hidden`, not the position that Windows reports, because the move can still be on its way.
- The only event is the change of the active window. Ignore it when that window no longer has the focus, else the old workspace comes back.
- The state file is written at most once a minute and at exit. After a crash, windows that are outside the screen and not in the file come back on the active workspace.

## Verification

- `tests/WorkspacesTests.ahk --cli` uses a desktop in memory, and one real window outside the monitors. The look of the overview and the focus need a live check.
