# Synthetic Workspaces State Specification

<a id="state-1"></a>
## STATE-1: Ownership

This document is the only source of truth for:

- Workspace and window state.
- Window discovery, classification, events, and cache repair.
- Workspace switching, desktop covers, focus, and recovery.
- Layout and monitor geometry.
- Stable window identity.
- Persisted data, validation, load, and save.

Input timing is owned by [`SYNTHETIC_WORKSPACES_INPUT.md`](SYNTHETIC_WORKSPACES_INPUT.md). Overview presentation and commands are owned by [`SYNTHETIC_WORKSPACES_OVERVIEW.md`](SYNTHETIC_WORKSPACES_OVERVIEW.md).

<a id="state-2"></a>
## STATE-2: Workspace model and decisions

### Terms

- **Slot**: one fixed position in the 3 by 3 direction grid, such as `ne`.
- **Workspace**: a stable logical space with its own ID, windows, custom settings, layout, and focus history.
- **Slot map**: the current one-to-one mapping from each fixed slot to a workspace ID.
- **Runtime window record**: live state for one current top-level window. It is not a persistent identity.
- **Window profile**: saved state for one logical window, including its match rule, workspace, placement, and unique visual overrides.
- **App visual rule**: a broad style rule that may match several windows but never owns placement or focus history.
- **Active window**: the real foreground window in the active workspace.
- **Last-active window**: the valid window that should receive focus when its workspace becomes active.

### Invariants

- There are eight stable workspace records and eight fixed directional slots from [`INPUT-2`](SYNTHETIC_WORKSPACES_INPUT.md#input-2).
- The Control Center is not a ninth workspace.
- Stable workspace IDs do not change when slot positions change.
- A slot map contains every known slot exactly once and maps every workspace exactly once.
- Runtime state keeps observed, desired, and pending window properties separate.
- Runtime HWND, PID, and internal record IDs are never persistent identity.
- Synthetic workspaces never rename or move native Windows virtual desktops.

### Decisions

This table is the only place that tracks core workspace decision status.

| ID | Status | MVP blocker | Decision or recommended result |
|---|---|---|---|
| `ST-D01` | Chosen | Yes | Stable workspace IDs are separate from directional slots. |
| `ST-D02` | Chosen | Yes | A direction selects the workspace currently mapped to that slot. |
| `ST-D03` | Chosen | No | Swapping slots moves the complete workspace identity, including windows, custom name, custom color, layout, rules, and focus history. |
| `ST-D04` | Chosen | Yes | One workspace is active globally across all monitors for the MVP. |
| `ST-D05` | Chosen | Yes | A normal managed window belongs to exactly one workspace for the MVP. |
| `ST-D06` | Chosen | Yes | A taskbar or application activation request for an inactive window switches to that window's workspace. |
| `ST-D07` | Chosen | Yes | Use the MVP special-window policy in [`STATE-4`](#state-4-special). |
| `ST-D08` | Chosen | Yes | Synthetic workspaces and `VirtualDesktopManager` remain independent. |
| `ST-D09` | Chosen | No | Untouched default name, badge, and color follow the current slot, while custom overrides move with the workspace identity. Reset returns to the current slot default. |
| `ST-D10` | Open | No | Choose the first shipped tiling templates from the candidates in [`STATE-7`](#state-7). |
| `ST-D11` | Chosen | No | The global setting `InactiveWindowHandling` chooses `offscreen` (default) or `cover`. It applies after a reload. The platform backend owns each strategy, so each platform can add and benchmark its own modes, for example `minimize`. A unique-window-profile override is still a later option. |

<a id="state-3"></a>
## STATE-3: Public service and platform boundary

### Public actions

The `SyntheticWorkspaces` plugin declares actions and simple settings, starts and stops services, and contains no direct Win32 calls.

Suggested public actions:

- `SwitchSyntheticWorkspace(Slot)`
- `MoveWindowToSyntheticWorkspace(Slot, Hwnd:=0)`
- `MoveWindowAndSwitchSyntheticWorkspace(Slot, Hwnd:=0)`
- `ShowSyntheticWorkspaceOverview()`
- `HideSyntheticWorkspaceOverview()`
- `ToggleSyntheticWorkspaceOverview()`
- `NavigateSyntheticWorkspaceOverview(Action)` for `north`, `south`, `west`, `east`, `confirm`, or `back` while the overview is active.
- `DisableSyntheticWorkspaces()`
- `RestoreAllSyntheticWorkspaceWindows()`

Every action runs through the existing central dispatcher.

### Platform capabilities

| Capability | Windows/AHK implementation |
|---|---|
| Window enumeration | AHK window APIs through the window backend |
| Window events | WinEvent and shell events through one event service |
| Geometry | DWM visible frame with normal window-position fallback |
| Batch placement | `SetWindowPos` and deferred-window positioning when useful |
| Focus | Validated foreground and activation calls |
| Cover layer | One non-activating Haribol! GUI per monitor |
| App metadata | Icon, AppUserModelID, and optional guarded process launch-argument reads |
| Monitor identity | Display device identity with documented fallback |
| Persistence | JSON sidecar and Windows-safe atomic replacement |

Input capabilities are owned by [`INPUT-4`](SYNTHETIC_WORKSPACES_INPUT.md#input-4). Process-launch capability for later Control Center work is owned by [`OVERVIEW-7`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-7).

The portable model, identity matcher, layout math, validation, and overview protocol call only capability interfaces. A backend reports an unavailable operation explicitly.

<a id="state-4"></a>
## STATE-4: Runtime windows

### Runtime record

Each managed live window record contains:

- Internal runtime record ID.
- HWND and PID.
- Executable path and name.
- Window class.
- AppUserModelID when available.
- Current and normalized title.
- Owner, root owner, and popup relation.
- Observed geometry and monitor.
- Observed visible, minimized, maximized, fullscreen, topmost, cloaked, and stack state.
- Desired workspace, geometry, topmost state, and focus.
- Pending properties from the current transaction.
- Last focus time.
- Matched persistent profile ID when unambiguous.
- Resolved display title, icon, base color, and color preset.

### Classification

The backend classifies each top-level window and gives a diagnostic reason:

| Class | Meaning |
|---|---|
| `managed` | Normal window that can join a workspace |
| `owned-dialog` | Dialog that follows its root owner's workspace and stacking group |
| `global` | Window visible on every workspace by explicit rule |
| `shell` | Windows shell or Haribol! shell UI |
| `ignored` | Hidden, cloaked, tool, or other non-user window |
| `unsupported` | Window that cannot join normal operations and needs the unsupported-window fallback |

Native child windows are controls or rendering surfaces, not separate workspace windows. Reject `WS_CHILD` events before runtime delivery, even when the accessibility object ID is `OBJID_WINDOW` with child ID zero. A root-owner relation alone does not make a child window a dialog. Classify direct child snapshot requests as `ignored` without reading app identity or icons.

<a id="state-4-special"></a>
### MVP special-window policy

- Keep a window's saved topmost state while its assigned workspace is active. Temporarily clear topmost before placing it in an inactive workspace and restore topmost when its workspace becomes active. Classify the window as `unsupported` if this cannot be done safely.
- For a controllable fullscreen window that is not blocklisted, minimize it when its workspace becomes inactive and restore its previous fullscreen state when the workspace becomes active. Classify it as `unsupported` if minimize or restore fails.
- Classify protected, non-responsive, and higher-privilege windows as `unsupported`. Elevated Haribol can manage an elevated window when the remaining native checks pass. Do not focus, hide, minimize, or restore unsupported windows. Show an available app icon without bypassing capture protection.
- A managed fullscreen root blocks a new non-topmost root only on its workspace and monitor. Owned windows follow their root. A new ordinary window goes to the most recently used available workspace on that monitor, if one is free.
- Store the normal restore frame of a maximized window as its freeform placement. A same-monitor workspace move keeps the maximized frame and native state.
- Make one bounded non-activating helper-process attempt to move a non-responsive top-level window fully outside the virtual desktop without changing its size, focus, minimized state, or topmost state. Keep every monitor cover in place; the main process must not wait on the target window.
- If Windows rejects the offscreen move, stop retrying, keep the covers, and report that the window may remain visible above its cover.
- Recheck unsupported windows through low-rate reconciliation. When a window becomes controllable again, return it to normal workspace handling and restore its saved topmost state only when its assigned workspace is active.
- The global handling mode `InactiveWindowHandling` is `offscreen` (default) or `cover`. A unique-window-profile override with `inherit` is still a later option.
- In `offscreen` mode, a normal manageable inactive window moves fully outside the virtual desktop with the same size. A maximized or fullscreen inactive window is minimized and restored on entry, because Windows owns its frame. An already minimized window stays as it is. Unsupported windows keep the offscreen helper above.
- A hidden frame is never a user frame. Desired geometry, saved placements, focus and capture paths, the overview projection, the exit capture, and overview drafts keep the visible frame. The overview shows a hidden window at its desired frame.
- Hidden windows still show in the taskbar and Alt+Tab. Selecting one there activates it, and activation switches to its workspace.
- A later `pinned` rule may keep a window topmost and visible in the same position on every workspace. It is not part of the MVP.

Drag eligibility and workspace eligibility are different. Do not reuse a private WinDrag filter as the workspace filter.

### New-window defaults

- A dialog inherits its root owner's workspace.
- A normal unowned window starts in the active workspace.
- A window with one saved unambiguous profile uses that profile's workspace.
- If a profile points to an inactive workspace, apply decision `ST-D06`.
- Unsupported windows keep their workspace assignment, use the offscreen fallback when possible, and appear in diagnostics.

### Runtime focus and layout identity

- Keep runtime focus history by runtime record ID for every live managed root window, including ambiguous and session-only windows.
- A session-only window may be last-active and may keep a runtime template position during the current run.
- Persist only unambiguous profile IDs in focus history and layout order.
- After restart, resolve saved profile IDs to live runtime records, then append other live windows in stable session order.
- Never save HWND, PID, or a runtime record ID. One exception (user decision, Dec 16): the one-shot restart hand-off `synthetic-workspaces.handoff.json` beside the state file. A normal stop writes HWND, PID, process start time, window class, executable name, workspace and desired placement of each managed root window. The next start reads it once and deletes it, ignores it after 10 minutes, and accepts an entry only for the same live window (all five values match). The hand-off wins over a saved profile for that window. It is never part of `synthetic-workspaces.json` and is not a persistent identity.

<a id="state-5"></a>
## STATE-5: Window cache and events

- Native create, destroy, activate, title, state, and geometry events update the cached model.
- Keep a workspace index of assigned runtime IDs beside the full HWND and runtime-ID indexes. Assignment, rollback, HWND reuse, and removal must keep the index current. Overview projection reads one group per workspace without scanning the full cache. Keep unassigned and ignored records available to recovery and discovery.
- Native callbacks queue events and do not read full window metadata inline. A bounded worker preserves create/destroy order and combines repeated property events only within one window lifetime. A switch must check captured pending events before apply and commit; a queue failure cannot count as successful verification.
- Update observed window state per event, but combine full identity resolution, save scheduling, and publication once per delivered batch. Ignored-only events need no full profile or save rebuild. A settled command drain must flush pending identity work before revision validation.
- Record original background switch failures in the application log, including failures caught during stack repair or activation. Repeated handling of one failure must not create duplicate reports or change recovery behavior. Public UI payloads show a safe stopped reason instead of raw technical details.
- Read complete window snapshots, including owner and root owner.
- Read AppUserModelID with a clear unavailable result.
- Read command lines only for an enabled advanced identity rule and never log the full value.
- Extract and cache app icons through the window backend.
- Exclude covers, overview windows, and other Haribol! shell UI.
- Apply blocklist and unsupported-window policy before a window becomes managed.
- Every listener, hook, timer, and callback has a cleanup path.

Use a low-rate reconciliation scan, recommended every one or two seconds, to find missed events. Scan only properties needed to repair the model. Pause or reduce scanning while a switch transaction applies.

Native events during a placement pass only update observed state. They never stop, repeat or roll back the pass. A user move of a window that the pass does not move is kept. Only an event-delivery failure (a lost event, such as a queue overflow) stops switching. An error in the handling of one event skips that event, is logged as `event.handler-error` with its place in the code, and starts a full refresh.

<a id="state-6"></a>
## STATE-6: Workspace switching and recovery

### Transaction

A switch is one best-effort placement pass:

1. Validate the destination slot and resolve its current workspace ID.
2. Refresh the window cache from events (or a full scan when the event queue is not settled).
3. Commit workspace assignments in the model. Placement results never undo them.
4. Resolve owner groups, dialogs, unsupported windows, and monitor groups, and prepare geometry, z-order, topmost, cover, and focus operations.
5. Ask for one thumbnail of each visible window that the pass hides, windows that will be minimized first.
6. Deliver queued events, then apply the plan once. In `offscreen` mode one `DeferWindowPos` batch writes the hidden and destination frames without z-order or activation changes. In `cover` mode stack inactive groups, all covers as one band, active groups, and the Haribol! shell.
7. Focus the valid last-active window or the next valid entry in focus history, best effort. Raise the shell band after focus.
8. Check the result once and read the windows back, for the log and the cache only.
9. Commit `activeWorkspaceId`, focus history, layouts, and desired state. A window that refused its frame, closed, or does not respond is skipped in the apply step, so the other windows are still placed. It keeps the frame Windows gave it; `placement.partial` logs the reason. There is no retry, replan, rollback, or switching stop.
10. When the shell band or covers may be out of order, request one stack repair. Stack repair runs at most once per second, except after a monitor change or a saved-state restore.
11. Clear the pass guard through one cleanup path, schedule the state save, and publish one new model revision. The store writes the file about 250 ms later, when the runtime is idle, so the disk write does not hold the overview exit. Stop and Close still write at once.

Only an event-delivery failure still rolls back and stops switching, because the cache can no longer be trusted. Restore all stays a user action.
Each pending entry records the transaction ID, runtime record ID, property, prior value, and expected target. A failed transaction does not change or save `activeWorkspaceId`.

A successful native apply can return before Windows finishes an asynchronous operation, including a foreground change. Keep the guard and pending entries active while reading back the result. The Windows backend allows one 250 ms confirmation window per apply. Process captured events between checks. Stop waiting on a real external change, service stop, or event-delivery failure. Do not send the placement or focus request again during this wait. Keep the final read-back, commit barriers, and single repair limit. This window does not put a hard time limit on an individual native read or event callback.

An event batch that reaches its count or time limit is pending work, not proof that the window state changed. During confirmation, drain it in bounded slices before another native verification. A success needs both confirmed placement and a settled event queue. If events do not settle within the confirmation window, fail without sending the placement again. Actual changes, queue overflow, and failed delivery keep the normal failure path.

During the repair refresh, a late geometry event can match the rectangle already requested in the first safe apply. Keep that expected rectangle for its original runtime record until the new plan is ready. A different rectangle remains an external change. For an explicit workspace switch or background stack repair, log the destination count and observed window state before apply and after confirmed read-back, without adding a diagnostic desktop scan. Use runtime IDs and app names. The sampled cover relation is not proof that the window was visible to the user.

Busy state also covers the fresh selected-window check before the transaction and cleanup and saving after it. Do not accept another window action during these stages. Keep busy activity separate from model revisions and publish idle only after the final state is ready.

Pause background reconciliation while the overview opens, handles a command, projects state, or constructs its reply JSON. Keep native events and the command's own guarded transaction active. Release the pause on success, error, and stop; then resume pending combined work.

Keep ignored records in the complete cache, but exclude them from placement and rollback plans. Batch read-back can share one stack and monitor inventory; each planned window still needs fresh identity and state checks.

### Desktop covers

These rules apply in `cover` mode. In `offscreen` mode there are no covers:

- Stack verification does not check covers or inactive windows. A z-order change of a hidden window does not start a repair.
- When a hidden normal window is on a monitor again, a scoped background plan moves only that window back outside. It uses its desired frame and writes no focus, z-order, or other window state. A refusal is traced and does not stop switching. A hidden maximized or fullscreen window that is shown again starts a normal repair.
- Queued background frame moves are not used, because a background move would show an inactive window. A draft move of a normal window to another inactive workspace is applied in the same transaction to its hidden frame.

Cover mode rules:

- Create one non-activating cover per monitor.
- Covers belong to Haribol! and never enter workspace enumeration or focus history.
- Fill covers with the committed active workspace color. Use the current slot color when there is no override. A verified switch or a saved active-workspace color edit repaints covers without restacking or changing focus. Do not recolor for an inactive edit or an unverified destination.
- Treat a root owner and its owned dialogs as one stacking group.
- Keep every monitor cover in one contiguous band between inactive and active groups.
- Keep a contiguous cover band in place only when it is below all visible active normal windows. If the covers are split or above an active window, set their band below the lowest visible active normal window before sending foreign placement. Do not rely on raising that window to expose it. Place inactive normal windows below the lowest cover. Post each band bottom-up. Independent foreign queues must not use a moving foreign window as the boundary; order across independent queues is not guaranteed. Verify that covers are not topmost. Keep the selected foreground check and the full band checks.
- A background stack repair keeps the current foreground when it is on the active workspace, global, or outside workspace control. An inactive managed window activation still follows the separate switch rule. A foreground change during the repair is logged, not treated as a failure. A repair waits while the overview is open and runs once after it closes.
- Keep overview and other Haribol! shell UI above active application windows.
- Raise the local shell band before queuing foreign special-topmost windows below its lowest member. A delayed foreign request must keep this relative order, even when its topmost bit was already set. Once the explicit focus target reaches the foreground, raise only the local shell band again without activation; do not resubmit foreign placement. A delayed local raise needs the live transaction guard. Keep full read-back verification.
- Apply the special-window policy from [`STATE-4`](#state-4-special) outside the normal band.
- Keep covers in place when Windows rejects an unsupported offscreen move, and expose the failed window in diagnostics.
- If cover placement cannot be verified, remove all covers and stop synthetic mode.
- Process-owned covers disappear if the app crashes.

### Suspend and emergency restore

- Before app-wide hotkeys suspend, remove covers, clear temporary topmost changes, restore manageable windows, and release suppressing contexts.
- On resume, rebuild and verify the cache before covers may return.
- Keep `RestoreAllSyntheticWorkspaceWindows()` in an unsuspended tray path that does not depend on the input router.
- The emergency action removes covers, clears temporary topmost changes, makes every manageable window reachable, and disables switching.
- Reload and exit remove the covers and undo temporary window state changes. Save the latest visible frames first. Do not replay pre-launch rectangles on normal exit; only recover plugin-owned offscreen moves.
- In `offscreen` mode, emergency restore, the tray restore action, the plugin "Restore all windows" action, suspend, and normal shutdown return every hidden window that is still outside the desktop to its desired frame. If that frame is not on screen, the window goes to the middle of the primary monitor work area.
- Startup keeps live frames, with one exception: a visible manageable window fully outside every monitor returns on screen when it has a saved placement or a saved assignment. This recovers windows that were hidden before a crash.
- Disable synthetic mode when suspend cleanup or resume verification fails.

### Failure rules

- Never report a switch as complete when destination focus or stack verification fails.
- Do not hide unsupported windows from diagnostics.
- Keep covers and stop bounded offscreen retries when Windows rejects an unsupported move.
- A newer external window change wins over rollback.

<a id="state-7"></a>
## STATE-7: Layouts, monitors, and geometry

### MVP behavior

- The MVP requires `freeform` saved normalized rectangles.
- Save geometry relative to the monitor work area.
- In a legacy freeform overview drop, verify the live normal window, the sending view's work area, and the original frame size before moving it. Apply the requested position without resizing, switching desktops, or taking focus. Keep a target on an inactive workspace below its cover. Commit assignment and placement together only after read-back. If the window does not fit, reject the drop instead of resizing it.
- In overview v2, stage the proposed freeform frame without moving a native window. When the user leaves the overview, apply the selected workspace first. Keep other frame changes in memory until the user enters their workspace. Save geometry only after native verification. See [`OVERVIEW-13`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-13).
- Use a backend-provided stable monitor key, not only a numeric monitor index.
- Prefer a Windows display device path or stable device identity. Fall back to device name plus geometry signature.
- Keep every restored titlebar reachable and clamp unsafe geometry.
- If a saved monitor is absent, keep its saved placement unchanged and temporarily project the window onto the pointer or primary monitor.
- Replace an absent-monitor record only after the user moves the window or confirms the fallback.

### Opt-in split layout

- A split layout stores a tree for one workspace and monitor. Each split stores an axis and the first child's share in thousandths. Each leaf in saved state refers to a stable window profile. Do not persist a runtime window ID. Use the tree as the only order for split layouts; leave `profileOrder` empty there.
- A card outside the tree stays freeform and may overlap a tile. Keep the last freeform frame separate from the tile frame. If tiling is disabled for this cell, restore the previous freeform frame when it is still available.
- Keep session-only leaves in memory. Resolve saved leaves against current live profiles and work area on entry. Combine the geometry from one tree in the same guarded switch plan. Do not use a partial layout after a failed apply.

### Other templates

The exact shipped list is an open later decision. Current candidates are:

- `full`
- `two-columns`
- `two-rows`
- `four-grid`

Template rules:

- Use normalized rectangle math with explicit outer and inner gaps.
- Respect known minimum window sizes.
- Apply a template separately per workspace and monitor.
- Use workspace `profileOrder` as the only persisted template order.
- Append session-only runtime IDs in stable session order without saving them.
- Missing windows do not remove their saved profile order.
- Choose one clear policy for windows beyond the template slot count.
- A profiled window drop updates `profileOrder`; a session-only drop updates runtime order only.
- A `freeform` drop saves a normalized rectangle only when identity is stable.

Do not call private WinDrag or WindowStash helpers. Move only required geometry ideas behind shared layout or backend interfaces.

<a id="state-8"></a>
## STATE-8: Persistence decisions and boundaries

This table is the only place that tracks persistence decision status.

| ID | Status | MVP blocker | Decision or recommended result |
|---|---|---|---|
| `PS-D01` | Chosen | Yes | Store structured state in a versioned `synthetic-workspaces.json` beside the active config file. |
| `PS-D02` | Chosen | Yes | Write through a temporary file and replace the previous file atomically through the platform backend. |
| `PS-D03` | Open | No | Process launch-argument matching uses an app's launch arguments as an optional later identity condition. Keep it disabled by default unless the user enables such a rule in [`STATE-9`](#state-9). |

Runtime observed, desired, pending, HWND, PID, and runtime record IDs are never stored.

<a id="state-9"></a>
## STATE-9: Stable window identity

### Profile selection

1. Every condition inside one profile must match the live window.
2. Keep matching profiles at the highest numeric priority.
3. Use the profile only when exactly one highest-priority profile remains.
4. Mark a tie as ambiguous. File order and launch order are not tie-breakers.
5. Give automatic profiles a lower default priority than user profiles.
6. Mark a profile ambiguous when it matches several live top-level windows.
7. Return the match reason and confidence for diagnostics.

### Unique profiles

A unique window profile may contain:

- Stable profile ID, source (`auto` or `user`), and priority.
- Exact executable path or name.
- Exact window class.
- Exact AppUserModelID when available.
- Exact, contains, wildcard, or regular-expression title matcher.
- Title key matcher (`"mode": "key"`): the key that `SyntheticWorkspaceWindowTitleKey` reads from the title, such as the folder of a VS Code window. Compared without case.
- Optional contains or regular-expression process launch-argument matcher.
- Optional root-owner rule.
- One workspace assignment for the MVP.
- Monitor-specific normalized freeform geometry.
- Custom display title, title format, icon, and per-window color override.
- The v2 overview ring has its own optional `visuals.outlineColor` in a unique window profile. Store six RGB hex digits without `#`; omit the field for automatic color. A session choice stays with its runtime record and is not saved by later placement or matching.
- Later optional inactive-window handling override: `inherit`, `cover`, `minimize`, or `offscreen`.

Do not apply placement or workspace assignment from a profile that currently matches several windows.

### MVP identity behavior

- Use an existing profile when it matches one live window without a top-priority tie.
- Create an automatic profile only when stable fields identify one current window.
- Treat a matcher based only on the current exact title as fragile and keep it as a draft until confirmed.
- Apply weak, fragile, or ambiguous changes for the current session only and show `Not saved - define identity`.
- Give same-app ambiguous windows visible session labels such as `1 of 3`.
- Title tier, for apps with several windows (VS Code, browsers): a root with a title key that is unique among the live roots of its app gets an automatic title profile (executable, class and title key). The profile keeps the latest workspace and placement of its key, also while a stronger profile matches the window. A title profile matches only a root that no other profile matches, and only when its key is unique among the live roots. Two title profiles on one root is a tie. A title change never moves a window that already had a stable identity in this session. The per-app rules are data in `WindowTitleKey.ahk`: apps with a rule always get title profiles; other apps get them only while they have several windows. Up to 12 title profiles of closed windows stay per app; the oldest go first.
- Show a `Needs identity rule` marker.

### Later identity and visual tools

- Let the user build a rule from current executable, class, title, AppUserModelID, and optional process launch arguments.
- Show which current windows a draft rule matches before save.
- Let a user replace an automatic title matcher with a project, document, or process launch-argument rule.
- App visual rules may match several windows by grouping key, executable path or name, or AppUserModelID.
- App visual rules own only icon fallback, base color, and same-app color preset.
- Choose one highest-priority app visual rule. On a tie, report conflict and use the built-in default.
- A unique profile visual override wins over an app visual rule.
- App visual rules never store workspace assignment, geometry, focus history, or unique window title.

Process launch-argument inspection runs locally only for an enabled advanced rule. Store only the user-entered matcher, report access denial, and do not log full launch arguments or private local paths.

<a id="state-10"></a>
## STATE-10: Persisted schema and validation

Top-level schema version 1 contains:

| Field | Content |
|---|---|
| `schemaVersion` | Exact supported schema version |
| `activeWorkspaceId` | Last successfully committed active workspace |
| `slotMap` | The eight slot-to-workspace mappings |
| `workspaces` | Eight workspace records with custom values, layouts, and focus profile IDs |
| `windowProfiles` | Unique window match rules, assignment, placement, and unique visual overrides |
| `appVisualRules` | Broad app presentation defaults and per-app thumbnail mode |
| `quickLaunchEntries` | Later validated Control Center launch records |
| `controlCenter` | Later enabled provider IDs and typed pins |

A workspace record contains a stable ID, nullable custom name and color, layouts by monitor, and filtered focus-history profile IDs. A layout record contains a template ID, gaps, and one `profileOrder`. A window profile contains its match rule, one workspace ID, placements by monitor, and unique visuals. Quick-launch fields are defined in [`OVERVIEW-7`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-7).

An optional `thumbnailMode` on an app rule accepts `resize`, `slow`, or `off`. A thumbnail rule uses exactly one AppUserModelID or full executable path. An exact AppUserModelID rule takes priority over a path rule. Keep one mode per exact app identity. The saved file contains the mode, never the captured image.

`placementsByMonitor` maps stable monitor keys to normalized rectangles. Optional `preferredMonitorKey` identifies the last intended monitor and must refer to a saved placement. Keep this key during temporary missing-monitor projection.

The default-state generator creates all eight workspace records and the complete slot map.

Validation requires:

- Exactly the known eight slot keys and eight workspace records.
- Unique workspace IDs and a one-to-one slot map.
- An active workspace present in the workspace list and slot map.
- Unique profile, app-rule, and quick-launch IDs.
- Every reference to resolve in the correct namespace.
- One valid workspace ID per MVP window profile.
- Every persisted focus and layout-order profile to belong to the same workspace.
- `profileOrder` to be the only persisted template order.
- No duplicate profile in one monitor order or conflicting workspace orders.
- Pin type to be `action` or `quickLaunch` and its ID to exist in that namespace.
- Finite normalized geometry in allowed ranges.
- Valid template IDs, monitor keys, colors, title formats, priorities, and launch fields.
- Unsupported schema versions to fail without speculative migration code.

<a id="state-11"></a>
## STATE-11: Load and save

- Parse and validate a complete candidate before replacing the current in-memory model.
- Invalid JSON or invalid data leaves the previous valid model active.
- An invalid existing source blocks automatic writes until a corrected source passes an explicit load. A missing file uses the default state.
- Write a complete temporary file through the platform persistence backend.
- Flush and close the temporary file before replacement.
- Replace the old file atomically when the platform supports it.
- A failed save leaves the previous valid file unchanged.
- Debounce rapid UI geometry and color updates.
- For ordinary geometry and focus saves, debounce candidate capture and validation as well as file output. A busy transaction or overview command defers capture; an immediate committed save replaces older queued capture. Never capture partly applied observed state after switching stops.
- Keep a delayed-write error visible until a real write or load succeeds. Queueing a retry is not a successful write.
- Save immediately after a completed workspace switch, slot swap, assignment, or identity-rule edit.
- Never delete a missing monitor's saved placement during temporary fallback.
- Persist committed state only. Never persist a partly applied transaction.
