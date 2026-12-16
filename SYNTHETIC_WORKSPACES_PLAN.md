# Synthetic Workspaces Plan

<a id="plan-1"></a>
## PLAN-1: Status

- This document is the entry point for the synthetic workspaces plan.
- The first implementation targets Windows and AutoHotkey.
- Current MVP scope and progress live in [`SYNTHETIC_WORKSPACES_MVP.md`](SYNTHETIC_WORKSPACES_MVP.md).
- The source direction comes from [`ROADMAP.md`](ROADMAP.md) and the `one-left` notes in [`TODO.txt`](TODO.txt).

<a id="plan-2"></a>
## PLAN-2: One source of truth

Each topic has one owning document. Edit a rule only in its owner. Other documents must link to the owning section instead of copying the rule.

| Topic | Owning document |
|---|---|
| Product goal, document ownership, shared architecture, delivery order, and deferred product work | This document |
| MVP scope, progress, and stage gates | [`SYNTHETIC_WORKSPACES_MVP.md`](SYNTHETIC_WORKSPACES_MVP.md) |
| Keyboard and mouse input, CapsLock sessions, router contexts, and WinDrag integration | [`SYNTHETIC_WORKSPACES_INPUT.md`](SYNTHETIC_WORKSPACES_INPUT.md) |
| Workspace and window state, switching, layouts, identity, persistence, and recovery | [`SYNTHETIC_WORKSPACES_STATE.md`](SYNTHETIC_WORKSPACES_STATE.md) |
| Overview UI, settings, Control Center, One-Hand Control, and WebView bridge | [`SYNTHETIC_WORKSPACES_OVERVIEW.md`](SYNTHETIC_WORKSPACES_OVERVIEW.md) |
| Recovery, asynchronous placement, and transition redesign | [`SYNTHETIC_WORKSPACES_RECOVERY_PLAN.md`](SYNTHETIC_WORKSPACES_RECOVERY_PLAN.md) |
| Manual and future automated verification | [`SYNTHETIC_WORKSPACES_TESTS.md`](SYNTHETIC_WORKSPACES_TESTS.md) |

Rules for this document set:

- Stable section IDs such as `INPUT-5` and `STATE-6` are link targets.
- A decision and its status live in the document that owns the affected behavior.
- The MVP document links to required sections and does not repeat their behavior.
- The tests document checks behavior but does not define new behavior.
- If a test and a specification disagree, fix the test or resolve the specification decision. Do not create a second rule.
- Do not hard-wrap Markdown text at a fixed line width.

<a id="plan-3"></a>
## PLAN-3: Product goal

Add eight synthetic workspaces around a central Control Center:

```text
North West    North        North East
West          Control      East
South West    South        South East
```

Synthetic workspaces do not use native Windows virtual desktops. Haribol! owns assignment, saved geometry, focus history, layout, overview, and switching behavior.

The first version must work well on Windows. Operating-system calls stay behind small interfaces so the behavior model and stored data can later move to C++ or Rust and receive macOS and Linux backends.

The exact runtime model and switch behavior are owned by [`STATE-2`](SYNTHETIC_WORKSPACES_STATE.md#state-2) through [`STATE-7`](SYNTHETIC_WORKSPACES_STATE.md#state-7).

<a id="plan-4"></a>
## PLAN-4: Shared architecture

The names below describe responsibilities. They do not require one class or file per row.

| Layer or role | Responsibility | Canonical details |
|---|---|---|
| `SyntheticWorkspaces` plugin | Public actions, simple settings, and service lifecycle | [`STATE-3`](SYNTHETIC_WORKSPACES_STATE.md#state-3) |
| `WorkspaceService` and `LayoutEngine` | Portable workspace rules, cached state, transactions, focus, layouts, and geometry math | [`STATE-2`](SYNTHETIC_WORKSPACES_STATE.md#state-2) through [`STATE-7`](SYNTHETIC_WORKSPACES_STATE.md#state-7) |
| `WorkspaceStateStore` and `WindowIdentityMatcher` | Portable validation, persisted state, matching, and ambiguity handling | [`STATE-8`](SYNTHETIC_WORKSPACES_STATE.md#state-8) through [`STATE-11`](SYNTHETIC_WORKSPACES_STATE.md#state-11) |
| `InputRouter` | Portable contexts, held state, chord matching, consumption records, and dispatch | [`INPUT-4`](SYNTHETIC_WORKSPACES_INPUT.md#input-4) through [`INPUT-7`](SYNTHETIC_WORKSPACES_INPUT.md#input-7) |
| Windows input backend | AHK hotkeys or hooks, physical key reads, and input suppression | [`INPUT-4`](SYNTHETIC_WORKSPACES_INPUT.md#input-4) |
| Windows window backend | Window discovery, events, geometry, stacking, focus, monitor data, covers, and icons | [`STATE-3`](SYNTHETIC_WORKSPACES_STATE.md#state-3) through [`STATE-7`](SYNTHETIC_WORKSPACES_STATE.md#state-7) |
| Platform persistence backend | Temporary-file write, flush, and safe replacement | [`STATE-11`](SYNTHETIC_WORKSPACES_STATE.md#state-11) |
| Platform launcher | Direct launch of validated saved entries without a command shell | [`OVERVIEW-7`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-7) |
| Overview host and frontend | WebView lifecycle, rendering, input contexts, validated commands, and UI-only drag state | [`OVERVIEW-3`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-3) through [`OVERVIEW-10`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-10) |

Portable workspace code must not call `WinGet*`, `WinMove`, `DllCall`, `GetKeyState`, read `A_ThisHotkey`, replace files directly, or launch shell command strings. Platform backends report missing capabilities instead of pretending an operation succeeded.

<a id="plan-5"></a>
## PLAN-5: Delivery order

1. Resolve blocking decisions and prove the two high-risk parts: CapsLock input handling and desktop-cover z-order.
2. Complete the linked stages in [`SYNTHETIC_WORKSPACES_MVP.md`](SYNTHETIC_WORKSPACES_MVP.md).
3. Run the MVP gate in [`TEST-2`](SYNTHETIC_WORKSPACES_TESTS.md#test-2) only when the user asks for implementation verification.
4. Plan later features from their canonical later sections. Do not copy them into a second checklist before their work starts.
5. Update public docs and complete the final DOX pass after the implementation works.

Build the MVP as useful vertical stages. Do not leave the input layer, model, or backend disconnected for several phases.

See [`PLAN-10`](#plan-10) for the approved overview and performance work on top of the existing overview.

<a id="plan-6"></a>
## PLAN-6: Work outside the MVP

The scope boundary is owned only by [`MVP-9`](SYNTHETIC_WORKSPACES_MVP.md#mvp-9). This section does not keep a second list.

<a id="plan-7"></a>
## PLAN-7: Deferred product directions

These items are outside the current design:

- More or fewer than eight slots.
- Multiple workspace tags on one window.
- A separate active workspace for every monitor.
- Native macOS and Linux backends.
- Live DWM thumbnails or video previews.
- Process suspension.
- A complete popup and focus-policy editor.
- A public widget SDK.
- Web, file, calculator, clipboard, and plugin search providers.
- Complex gradients for windows or workspaces.
- Many automatic color-family algorithms.
- Full icon editing or image cropping.
- A universal one-hand overlay for every app mode.
- UI Automation based identity.
- Cloud sync.
- Automatic arrangement of strict tiles outside the overview (a new window gets a tile, a closed window gives its space away, a window moved by hand goes back). The code exists behind the setting `StrictTilesAutoArrange`, off by default. The user wants windows to stay predictable and to change only when they arrange them, so do not turn it on or extend it before the user asks again.
- A UI Access build of Haribol, to move the DWM ghost of a window that does not respond. The ghost belongs to `dwm.exe`, so a normal or administrator process gets "access denied" for a move (see `plugins/SyntheticWorkspaces/Windows/AGENTS.md`). A process with `uiAccess="true"` in its manifest can control windows of a higher integrity level. Windows requires three things: the manifest flag, an Authenticode signature with a certificate that the machine trusts (a self-signed certificate in the local Trusted Root store is enough for one machine), and an install path in a protected folder such as `Program Files`. AutoHotkey uses the same method for its `_UIA` builds. First check with the probe `tests/SyntheticWorkspacesHungWindowProbe.ahk` under a UI Access interpreter that `SetWindowPos` on the ghost then works. A UI Access process also needs care: it can send input to elevated windows, so its install folder must not be writable by the user.

<a id="plan-8"></a>
## PLAN-8: Existing code to reuse carefully

| Source | Use |
|---|---|
| `includes/AKApp.ahk` | Action catalog, central dispatch, logging, and error handling |
| `includes/AKGui.ahk` | WebView creation, callback registration, JSON injection, and script updates |
| `includes/HotkeyRecorder.ahk` | Reference for normalized Windows input handling, but not an always-running router |
| `plugins/WindowResizeDialog.ahk` | Reference for contextual wildcard WASD state and diagonal input |
| `plugins/WinDrag.ahk` | `SetWindowPos`, visible-frame, snap-zone, and neighboring-window ideas, but not private helpers |
| `plugins/WindowStash.ahk` | Monitor change, work-area, clamping, and invisible-border ideas |
| `plugins/WindowManager.ahk` | Window enumeration, visible-frame fallback, border highlighting, and WinEvent patterns |
| `plugins/ShellMessageHook.ahk` | Reference for create, destroy, and activate events; it is incomplete and needs repair before reuse |
| `lib/jsongo.ahk` | JSON conversion |
| Existing color picker and local icons | Generic UI behavior and assets, while the overview bridge stays separate from settings |

<a id="plan-9"></a>
## PLAN-9: Completion and document updates

- MVP progress is recorded only in [`SYNTHETIC_WORKSPACES_MVP.md`](SYNTHETIC_WORKSPACES_MVP.md).
- When an MVP step is complete, replace its unchecked marker with `✅`.
- When every MVP step and gate is complete, start the MVP document header with `# ✅ COMPLETED:`.
- When the full synthetic workspaces plan is complete, start this document header with `# ✅ COMPLETED:`.
- Update `README.md`, `ACTION_CATALOG.md`, plugin descriptors, settings, and `ROADMAP.md` only when related implementation exists.
- Update every affected `AGENTS.md` and Child DOX Index during the final DOX pass.

<a id="plan-10"></a>
## PLAN-10: Overview and performance work

- ✅ Keep live records grouped by workspace for overview projection and active-workspace capture. Automated checks cover assignment, rollback, record removal, and HWND reuse in [`STATE-5`](SYNTHETIC_WORKSPACES_STATE.md#state-5).
- ✅ Use the active workspace color for native desktop covers. Automated checks use fake windows to check default colors, active and inactive edits, and failed switch attempts in [`STATE-6`](SYNTHETIC_WORKSPACES_STATE.md#state-6).
- ✅ Port the overview to Svelte and shared `karatala-ts` UI. The hidden WebView checks the edge-to-edge 3 by 3 grid, Control Center, stable keyboard and pointer input, and local assets in [`OVERVIEW-11`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-11).
- ✅ Show one full screen map per overview view. Hidden WebView checks cover both monitor modes, no inset maps or direction badges, and labeled icon controls in [`OVERVIEW-3`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-3).
- ✅ Add the bounded image queue and cache. Fake-clock tests check one initial job, one job after a size change, no default polling, and rejection of late frames.
- ✅ Prove the [Windows capture prototype](plugins/SyntheticWorkspaces/Windows/THUMBNAIL_CAPTURE_HELPER.md) with test-owned windows. Eight native checks passed, including frame content and size, resize, a covered window, protected and unavailable targets, and unchanged focus. Haribol does not launch the helper yet.
- ✅ Connect cached window images and per-app refresh settings in [`OVERVIEW-11`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-11). The queue, pipe, settings, and hidden WebView checks cover bounded background work, updates after resize, Off, and stable grid nodes.
- [ ] Check the full thumbnail path after an approved restart of the real app. Verify that cached images do not slow workspace switches.
- ✅ Add configurable last-active outline colors in [`OVERVIEW-11`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-11). A hidden WebView checks the picker and reset while a tile draft is open. Fake windows check unique profile saves, session-only choices, and stale records.
- ✅ Add freeform drops and alignment guides in [`OVERVIEW-11`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-11). Automated checks cover same- and cross-workspace moves, delayed confirmation, rollback, exact positions, and the shared nearest-edge rule. Native WinDrag guides ignore inactive workspace windows.
- [ ] Check freeform drops and WinDrag guides on live windows after a reload. Check the inactive workspace cover and watch for a jump when the overview hands off the pending card.
- ✅ Add opt-in tiled drops, split ratios, and floating placement in [`OVERVIEW-14`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-14). Automated checks cover staged changes, delayed entry, and freeform restoration.
- ✅ Measure the draft command and view update separately in the hidden v2 sample: 96 managed windows and 405 ignored. In two runs the host took 95-97 ms, including 22-23 ms for state JSON and 23-24 ms for reply JSON. From receipt, the view took 5-33 ms to update the DOM and 18-59 ms to reach the next frame callback. No full or single-window reads, placement, or saves occurred on stage. These are sample times, not physical paint or live desktop times. Keep the fresh identity, verification, and rollback checks on apply in [`STATE-6`](SYNTHETIC_WORKSPACES_STATE.md#state-6).
- [ ] With an approved desktop test, check actual cover colors and the overview on real monitors without changing the saved assignments.

<a id="plan-11"></a>
## PLAN-11: Optional overview v2 MVP

- ✅ Add a separate overview in `plugins/SyntheticWorkspaces/ui-v2`. Use Bun, TypeScript, Svelte, and pinned `karatala-ts` controls. Keep the existing overview and settings sources unchanged.
- ✅ Read real 48 px app icons when available and keep a small memory-only preview cache across normal reopens. Tests confirm that the same authorized frame needs no second image transfer or decode.
- ✅ Support guarded freeform move and resize with a drop preview and short transitions. Tests cover the right-button gesture, original frame, exact read-back, safe refusal, and rollback without taking focus.
- ✅ Measure cold and warm opens in a hidden WebView. The sample grid with new session state took 1235-1484 ms cold and 47-63 ms warm. The first warm image took 93-110 ms from open. These are sample times, not live desktop times.
- [ ] After a reload, check physical mouse input, real app size limits, and cold and warm timings in the user session. Keep template tiling and a settings UI rewrite outside this step.

<a id="plan-12"></a>
## PLAN-12: Browser preview and v2 polish

- ✅ Run the production v2 view on a local Bun test bridge. Verify monitor-specific focus rings, compact icons, a move, and a delayed refusal in the browser without live windows.
- ✅ Give v2 its own snap switch and threshold. Keep it off by default. Keep the old overview and WinDrag settings unchanged.
- ✅ Stop capture when the overview is hidden. On visible resize wait 350 ms before capture; keep the prior frame. Deliver cached v2 frames separately from state.
- ✅ Update plain same-monitor geometry events without a desktop pass. Tests keep full handling for changed monitor, identity, and window state. Keep guarded placement checks.
- ✅ Save settings window bounds per app config. Check negative coordinates, missing monitors, and close/exit paths without changing the user settings.
- [ ] After an ordinary app reload, measure input and switch time again in the user session and check settings bounds on real monitors.
- ✅ Add and check nested tile insertion, divider motion, and floating cards in [the v2 browser preview](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-14). The preview uses sample windows and no Trellis code or CSS.
- ✅ Check a refused tile drop in headless Edge. A narrow tile refuses the split, keeps the prior draft and frame, and sends no command. The card returns with one animation in normal mode and none with reduced motion.

<a id="plan-13"></a>
## PLAN-13: Edit in the overview, apply on exit

- ✅ Keep one draft shared by the v2 monitor views. Tests check repeated edits, stale requests, and zero scans, placement, or saves on stage.
- ✅ Apply on selection and on a normal close. Tests check one guarded target transaction, rejection while the view stays open, and no apply during recovery.
- ✅ Apply the destination first; leave the other edited frames pending in memory for entry. The integrated hidden test checks the next entry. Keep the old JS paths and the WebView transport unchanged.
- [ ] After a normal app reload, measure freeform input and apply time with real windows. Leave the separate tiling setting off by default. Check the opt-in with real windows, including delayed placement on entry, an app that refuses its tile size, and freeform restoration after turning the layout off.
