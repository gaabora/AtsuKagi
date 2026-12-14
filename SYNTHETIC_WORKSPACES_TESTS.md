# Synthetic Workspaces Verification

<a id="test-1"></a>
## TEST-1: Use of this document

This document contains verification scenarios only. It does not define product behavior. Each group links to its owning specification.

Do not run these checks while editing planning documents. Run them only when the user asks to verify an implementation.

When a specification changes, update the linked checks in this file. If wording conflicts, the owning specification is authoritative.

<a id="test-2"></a>
## TEST-2: MVP completion gate

The MVP gate passes only when:

- [ ] Every MVP input check in [`TEST-3`](#test-3) passes.
- [ ] Every MVP state and switching check in [`TEST-4`](#test-4) passes.
- ✅ Every MVP persistence and identity check in [`TEST-5`](#test-5) passes.
- [ ] Every MVP overview check in [`TEST-6`](#test-6) passes in the current full application. Component and sample checks do not replace this run.
- [ ] Every static and integration check in [`TEST-7`](#test-7) passes.
- [ ] No unresolved MVP-blocking decision remains in [`INPUT-3`](SYNTHETIC_WORKSPACES_INPUT.md#input-3), [`STATE-2`](SYNTHETIC_WORKSPACES_STATE.md#state-2), [`STATE-8`](SYNTHETIC_WORKSPACES_STATE.md#state-8), or [`OVERVIEW-2`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-2).

<a id="test-3"></a>
## TEST-3: MVP input checks

Canonical behavior: [`INPUT-2`](SYNTHETIC_WORKSPACES_INPUT.md#input-2) through [`INPUT-7`](SYNTHETIC_WORKSPACES_INPUT.md#input-7).

### Backend feasibility gate

- ✅ Dynamic AHK callbacks can observe and consume every managed CapsLock down/up sequence without blocking unowned WASD or Space.
- ✅ A low-level-hook prototype is not required because dynamic callbacks passed every backend feasibility case.
- ✅ Suspend, reload, focus change, and a missed key-up cannot leave a managed key suppressed.

Feasibility evidence (2026-07-25): [`SyntheticWorkspacesCapsLockPrototype.ahk`](SyntheticWorkspacesCapsLockPrototype.ahk) passed all 12 physical-key checklist cases. Hidden startup, cleanup, and locked-log smoke checks also passed.

### Chords and commit

- ✅ CapsLock tap runs the approved configured tap action.
- ✅ In `while-held` mode, `CapsLock+W` held unchanged for 100 ms switches North once.
- ✅ `CapsLock+W+D` and `CapsLock+D+W` held unchanged for 100 ms switch North East once.
- ✅ Both direction press orders and release orders produce the same diagonal result.
- ✅ Changing a valid mask before 100 ms restarts the timer and does not switch the earlier mask.
- ✅ Keeping one valid chord held after its switch does not repeat.
- ✅ Releasing all direction keys rearms another switch without requiring CapsLock release.
- ✅ An invalid mask cancels only its timer; a later stable valid mask can still switch during the same CapsLock hold.
- ✅ In `on-release` mode, no direction switches while CapsLock is held and CapsLock release switches once to the last valid mask.
- ✅ Every cardinal and diagonal mapping reaches the correct slot.
- ✅ A direction held before CapsLock remains application input and is ignored by that session.
- ✅ W released before D starts a separate gesture and is not merged into a diagonal.
- ✅ `CapsLock+W+Space` does not toggle the overview and does not stop later direction gestures.
- [ ] `CapsLock+Space` opens or closes the overview, sends no Space, and locks other Caps-mode actions until CapsLock release.
- [ ] Keys still held from opening do not navigate the overview.
- ✅ An unbound `CapsLock+Q` passes Q through and does not run the CapsLock tap action.
- ✅ Keyboard auto-repeat does not dispatch an extra workspace action.

### Legacy and pass-through

- ✅ Alt then CapsLock and CapsLock then Alt follow the approved exact legacy rule.
- ✅ Ctrl then CapsLock and CapsLock then Ctrl follow the approved exact legacy rule.
- ✅ Alt and Ctrl both held before CapsLock run no legacy or tap action, and their key-up events pass through.
- ✅ WASD and Space reach normal applications when no owning context is active.
- [ ] Closing the overview releases its logical input ownership.
- ✅ A consumed key remains guarded until its physical key-up after a context closes.
- ✅ A native-accepted down keeps its matching up callback eligible before the logical down callback runs. Blocking, stop, repair, and cleanup do not invent a tap or leave that pending ownership behind.
- ✅ Ordinary CapsLock sessions and active overview key releases do not rebuild native app bindings. A configured native binding returns once after its old ownership ends and the last consumed key-up guard drains.
- [ ] `workspace-system` toggle works from every overview subcontext unless hotkey recording owns input.

Input implementation evidence (2026-11-29): `tests/RunAllTests.ahk` passed 209 checks across 27 suites. Input adds 28 session checks, 23 router checks, 15 Windows backend checks, and 10 plugin/core integration checks. The native checks use actual scan-code HotIf callbacks and a test-owned edit window, with controlled physical snapshots. They verify suppression, pass-through, suspended key-up, deferred cleanup, and a stable diagonal through backend, router, and session. The separate prototype hardware evidence above remains valid; automated input checks do not claim hardware key injection. `Haribol!.ahk` also passed `/Validate` without starting the app. The input route for CapsLock+Space and the opening-key guard are tested, but opening/closing the actual overview and navigation through its live subcontexts remain Stage 4 integration checks.

Binding regression evidence (2026-11-30): 135 checks passed in six affected suites: app host (36), input integration (22), overview input (9), CapsLock session (28), router (23), and plugin (17). Each suite passed its strict load check without warnings. Integration checks call the native backend's release-notification and key-alias logic without starting input or registering hotkeys. They cover ordinary taps, rearmed direction gestures, held overview keys, changed scan-code/virtual-key aliases, repeated configuration, missing native bindings, and one backend-stop refresh. The app-host check calls native `Hotkey` disabling on a test-owned variant that stays disabled in an always-false context, and checks that a failed disable retains its entry. These checks send no keys, change no focus, and do not restart the user app.

Fast-tap regression evidence (2026-12-01): a failing check first reproduced accepted native down, then up-predicate evaluation before the down callback. The corrected backend passed 19 focused checks without starting native input. The 24 input integration checks also cover disabling input and closing overview during that pending native phase. The full safe run passed 406 checks in 21 suites, with clean suite and application load checks. This proves prepared event ordering, not physical hardware timing. The running user app was not restarted.

<a id="test-4"></a>
## TEST-4: MVP state, window, and switching checks

Canonical behavior: [`STATE-2`](SYNTHETIC_WORKSPACES_STATE.md#state-2) through [`STATE-7`](SYNTHETIC_WORKSPACES_STATE.md#state-7).

### Cover feasibility gate

- ✅ A prototype can keep normal inactive windows below one non-activating cover per monitor and active windows above the cover.
- ✅ Haribol! shell UI stays above the active application band.
- ✅ Normal activation and z-order changes can be detected and repaired without trapping a window.
- ✅ A failed stack operation removes every cover and leaves all manageable windows reachable.
- ✅ A controllable topmost window loses topmost only while its assigned workspace is inactive, then regains it when that workspace becomes active.
- ✅ A controllable non-blocklisted fullscreen window minimizes while its assigned workspace is inactive, then returns to its prior fullscreen state when that workspace becomes active.
- ✅ A non-responsive topmost window keeps its size, focus state, minimized state, and topmost state while one bounded non-activating helper-process attempt moves it fully outside the virtual desktop without blocking the main process.
- ✅ Every cover remains in place while a window is unsupported; a rejected offscreen move stops retrying and reports that the window may remain above its cover.
- ✅ When the window responds again, its saved geometry returns before normal workspace handling resumes, and its saved topmost state returns only on its assigned active workspace.

Feasibility evidence (2026-07-26): [`SyntheticWorkspacesCoverPrototype.ahk`](SyntheticWorkspacesCoverPrototype.ahk) passed the manual cover, shell band, WinEvent repair, topmost, fullscreen, offscreen, failure recovery, and cleanup checks. The frozen topmost window moved fully outside the virtual desktop while the bounded helper was stopped at its timeout; the main panel stayed usable, every cover remained, and all observed state checks passed.

### Model and events

- [ ] The default model contains exactly eight stable workspaces and a valid one-to-one slot map.
- [ ] A direction action selects the workspace currently mapped to its slot.
- [ ] A new normal window joins the active workspace.
- [ ] A saved matching profile may assign a new window to its saved workspace.
- [ ] An owned dialog follows its root owner through assignment and z-order changes.
- [ ] The cache follows normal create, destroy, focus, title, state, and geometry changes.
- [ ] Reconciliation repairs a missed event without high-rate full-property polling.
- [ ] Unsupported windows keep a visible diagnostic reason.

### Switching and recovery

- ✅ Switching refreshes and saves old geometry before restoring destination geometry.
- ✅ Only active managed workspace windows are above the cover after a successful switch.
- ✅ Last-active focus restores when valid.
- ✅ Missing last-active focus uses the next safe runtime focus entry.
- ✅ A session-only window can be last-active during the current run.
- ✅ A failed verification keeps the previous committed active workspace.
- ✅ An unexpected event during apply causes one bounded refresh and replan or a safe rollback.
- ✅ Delayed native confirmation keeps the transaction guard and pending state active, without a second apply inside the wait. External changes, stop, timeout, and event-delivery failure cannot force a commit or replace the original event-delivery error.
- ✅ A 140-event harmless burst settles before apply and during confirmation without a second native apply. An already-queued draft size does not force a retry. A real geometry change at the tail still blocks commit. A pending queue alone cannot confirm placement, and repeated native verification waits until event delivery settles.
- ✅ Rollback does not overwrite a newer external window change.
- ✅ Normal visible z-order is inactive owner groups, covers, active owner groups, and Haribol! shell UI; successfully moved unsupported windows stay outside the virtual desktop.
- [ ] Suspend, reload, disable, and exit remove every cover and temporary topmost change.
- [ ] Emergency tray restore works while normal hotkeys are suspended.
- ✅ Emergency restore makes every manageable window reachable.

Focused native evidence (2026-12-01): `SyntheticWorkspacesPlacementTests.ahk --foreign-owner-cli` checks test-owned windows in a separate process, including a real owner/dialog relation. With an imposed 150 ms delay, immediate verification fails and bounded confirmation succeeds. A real runtime move then commits the whole group with one apply and one model revision, without changing foreground focus. No production owner-order change was needed for these checks. This does not identify the window from an earlier live-session failure or complete the full-application gate.

Event-queue regression evidence (2026-12-14): the safe run passed 602 checks in 20 suites. The hidden draft and tile command checks passed 17 and 22 checks. The application load check reported no warnings, and the workspace-state hash stayed unchanged. Known property-event reads avoid a stack inventory but still detect current PID, classification, flags, and geometry. No working app restart, real input, or real placement was tested. The live Telegram size refusal from the December 4 log remains to be checked in the user session.

Topmost race evidence (2026-12-01): the recorded live failure was a shell window below a managed topmost application window after both repair attempts. A separate native sample reproduced a delayed already-topmost foreign request overtaking the local shell after early verification had succeeded. After relative anchoring, all four non-activating native samples passed, foreground stayed unchanged, child-process cleanup passed, and the saved-state hash stayed unchanged. The 31 fake Windows-contract checks also cover focus raising a foreign window, local shell reassertion without activation, failed reassertion, and no repeated foreign requests. Real native focus was not tested in this block. The one 250 ms confirmation window, read-back, event guards, and one repair limit remain.

Normal cover band and repair evidence (2026-12-01): the safe run passed 586 AHK checks and 64 frontend checks, including 36 Windows contract checks, 76 guarded switch checks, and five non-activating native samples. The new native sample delays one of two independent foreign processes. Both inactive roots finish below the covers and stay there after the delay; foreground does not change and both children exit. Fake checks also reverse queue completion and start with split covers. The runtime keeps foreground and records safe active-window state before and after repair. In one read-only logical sample with 570 windows, the simulated move went from 236 to 203 ms after the identity change. Native window placement was fake in that timing sample. The working app was not restarted, and the saved-state hash did not change. This does not close the live desktop gate.

Startup cover regression evidence (2026-12-02): both the fake and native placement samples failed before the fix when an active window started below the covers and its raise request did not move it. After the fix, the fake placement check passed with one and two covers. The native sample passed with two small test-owned covers and a foreign window, no change of foreground, and checked cleanup. The safe run passed 588 AHK checks and the application load check. The working app was not restarted and its saved-state hash was unchanged. Live startup remains to be checked after reload.

### Geometry and monitors

- ✅ Freeform geometry restores from normalized work-area coordinates.
- ✅ Every restored titlebar stays reachable.
- ✅ A missing monitor uses the documented temporary fallback without deleting its saved placement.
- ✅ Reconnecting the monitor restores the original saved placement when the user did not replace it.

Engine verification evidence (2026-11-29): `tests/RunAllTests.ahk` passed 133 checks across 23 suites. The engine checks include 19 switch tests, 12 geometry and monitor-inventory tests, 10 geometry/runtime tests, and 12 real Windows placement tests. The real Windows checks use only test-created windows, small cover areas, and a separate frozen test process. They cover native bands, topmost, minimize/restore, conditional rollback, helper timeout and recovery, focus, hook cleanup, and the service/runtime/backend path through A/B switching, Suspend, emergency restore, Resume, and Stop. Foreground checks ran in the interactive user session. Monitor removal, work-area changes, and reconnect are simulated by the geometry/runtime tests; no physical monitor was disconnected. The actual tray-menu click, full-app reload/exit, full-display fullscreen presentation, and compiled helper packaging remain part of the final integration gate.

<a id="test-5"></a>
## TEST-5: MVP persistence and identity checks

Canonical behavior: [`STATE-8`](SYNTHETIC_WORKSPACES_STATE.md#state-8) through [`STATE-11`](SYNTHETIC_WORKSPACES_STATE.md#state-11).

- ✅ The generated default contains exactly eight valid mapped workspaces.
- ✅ Workspace assignment, slot map, freeform geometry, and focus history survive restart.
- ✅ HWND, PID, and runtime record IDs never appear as persistent identity.
- ✅ One window matching tied top profiles becomes ambiguous instead of using file order.
- ✅ One profile matching several live windows becomes ambiguous.
- ✅ Two different VS Code projects can use different explicit profiles.
- ✅ A fragile current-title draft is not saved automatically as stable identity.
- ✅ Broad app visual rules never receive workspace placement or focus history.
- ✅ Every saved focus and layout-order profile belongs to its workspace.
- ✅ No second persisted template index can disagree with `profileOrder`.
- ✅ Invalid JSON or invalid references leave the previous in-memory model active.
- ✅ A failed save leaves the previous JSON file valid.
- ✅ An unsupported schema version fails clearly without a guessed migration.

Automated evidence: `SyntheticWorkspacesIdentityTests.ahk` (18), `SyntheticWorkspacesStateSchemaTests.ahk` (28), `SyntheticWorkspacesStateStoreTests.ahk` (25), and `SyntheticWorkspacesPersistenceTests.ahk` (13). Project matching and restart use simulated window metadata, including changed HWND, PID, and launch order. Atomic replacement, UTF-8, locked-file failure, and timer cleanup use real test-owned files. Full application reload remains in the integration gate.

<a id="test-6"></a>
## TEST-6: MVP overview checks

Canonical behavior: [`OVERVIEW-2`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-2) through [`OVERVIEW-5`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-5), [`OVERVIEW-9`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-9), and [`OVERVIEW-10`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-10).

- ✅ The overview opens at the bounds selected by decision `UI-D01`.
- ✅ In pointer-only mode, other monitors keep showing the active workspace, and the dim setting controls only their dim layer.
- ✅ In all-monitor mode, each sample monitor gets a separate view without dimming. Views close together. A fake foreground check routes keys only to the active view.
- ✅ Directional cells use their workspace colors without arrow badges. The frontend keeps the custom name instead of a badge.
- ✅ The grid always contains nine equal cells.
- ✅ Eight slots and the center Control Center stay in the correct cells.
- ✅ The Control Center is not a ninth workspace.
- ✅ Each cell maps only its own monitor, with no monitor labels or boxes. Window size and position scale to the full cell, whose edges clip the window.
- ✅ Close, Copy, and Clear view are icon buttons with accessible labels and tooltips.
- [ ] Confirm the monitor modes and keyboard focus on a real multi-monitor desktop.
- ✅ Active workspace, active window, and inactive last-active window use different non-color-only markers.
- ✅ Ambiguous and unsupported windows have visible markers.
- ✅ A click on a workspace opens it even if it has windows. A click on a window opens that window. Keyboard selection still sends the typed focus or switch command.
- ✅ Direction navigation chooses the expected cell or nearest window.
- ✅ Choosing a window switches and focuses through one state transaction.
- ✅ Test clean close with an eligible captured window, a missing window, a different foreground app, and a refused focus request. The hidden WebView check uses 501 sample records: the refusal leaves the overview closed and switching enabled, with no full scan, placement, or save. It then switches to another workspace.
- ✅ A valid legacy cross-workspace drop changes assignment. In v2, the drop changes only the draft; leaving the overview applies the assignment.
- ✅ An ambiguous drop remains session-only instead of saving guessed identity.
- ✅ A pending drop leaves the confirmed model unchanged and keeps one card at the drop point. A rejected drop returns the card to its confirmed position and shows the reason.
- ✅ In the legacy overview, a normal window can move within one workspace or to another one with the exact freeform rectangle. The fake native backend checks focus, inactive cover order, and rollback when placement is not confirmed. The hidden WebView checks that the bridge hands off the card without a gap.
- ✅ The hidden v2 WebView and the fake native command smoke check stage-only move and resize, close or select to apply, and delayed placement until entry to another workspace. A rejected apply keeps the draft open.
- [ ] Check freeform drops and snap guides on the real desktop. Check that the chosen workspace opens with the requested frames and that an inactive workspace stays covered.
- ✅ The visible model matches the newest host revision.
- ✅ Stale replies cannot undo a newer accepted action.
- ✅ Closing the overview removes every overview input context.
- ✅ Configurable extra confirm/back keys default to E/Q, keep Enter/Escape, reject conflicts, and pass through outside overview ownership.
- ✅ Stopped or missing switching capability blocks drag, focus, and switching before host commands, while view-only selection and closing stay available. A stopped-state reason is not hidden by an older command error.
- ✅ Opening performs no full window scan. A legacy drop settles captured events before revision validation. One guarded full scan validates the selection and builds the plan before separate read-back. Repair still takes a new scan.
- ✅ Title, preview geometry, focus, appearance, and message updates change only the display revision. Clicks and drops use a separate command revision; disappearance, native-window reuse, source assignment, slot, session, and support changes still reject old commands.
- ✅ A move checks its expected runtime identity and source again after the fresh window read, before changing assignments.
- ✅ The overview journal separates action input, local selection, sent requests, confirmed assignment, rejection, and elapsed time. Host diagnostics use a separate bounded channel without changing model revisions or replacing grid nodes; Copy uses the displayed text, Clear view does not restore old records, and history survives reopen.
- ✅ Separate live busy activity blocks Move, Focus, and Switch during preparation, apply, cleanup, and saving without changing revisions. The queued final state arrives before idle. Temporary busy activity does not cancel a drag. A release while busy sends nothing and shows a reason. A release after an unrelated state update uses the current revision only after the target checks.
- ✅ Repeated frontend updates share one animation frame. Selection and availability updates preserve grid nodes; Journal updates use one separate 50 ms timer without delaying commands.
- ✅ Overview open and close use targeted native binding changes without restarting the configured CapsLock backend or rebuilding all settings. Consumed and native-accepted key cycles remain guarded until release.
- ✅ Command scope defers background reconciliation, full model pushes, and journal output through reply JSON. Queued events still update observed state and pass the transaction barriers; state projection cannot nest.
- ✅ Each enabled run gets a new diagnostic JSONL file without changing older logs. File output works without settings or overview, retains records beyond the memory limit, permits live readers, retries blocked and partial writes, and records queue loss. Normal exit flushes pending records without cancelling exit.

Automated evidence: the complete AHK runner passed 347 checks in 35 suites, including 17 overview-controller checks, 13 host checks, 9 overview-input checks, and native E/Q plus requested-focus coverage. `SyntheticWorkspacesOverviewUiTests.js` passed 31 checks. `SyntheticWorkspacesOverviewSmoke.ahk --cli --capture` passed 18 checks in a real hidden WebView: grid and monitor previews, literal titles, input hints, safe host objects, typed sample move/focus, state pushes, and cleanup. Host monitor/dim tests use injected multi-monitor data; native foreground tests use only test-owned windows. The running user application was not reloaded, and the final full-application gate remains open.

Focused revision evidence (2026-12-01): 27 overview-controller checks, 40 frontend checks, and the 23-check hidden WebView smoke passed. The smoke uses different display and command revision values, so a command sent with the display revision fails. The running user application was not restarted.

Action-journal evidence (2026-12-01): 10 journal checks, 34 overview-controller checks, 27 host checks, 67 switch checks, and 54 frontend checks passed. The hidden overview smoke passed 32 checks, including visible journal delivery, preserved grid and focus, safe text, a fake clipboard, Clear view, and retained history. The separate hidden settings-action smoke also passed 22 checks. No user windows, real keyboard input, saved workspace state, or real clipboard were changed. The live-session failure is not considered fixed by these diagnostic checks.

Busy and render evidence (2026-12-01): 35 controller, 28 host, and 62 frontend checks passed. The real hidden overview WebView passed 38 checks, including live busy controls and 100 unchanged pushes combined into one frame with zero grid rebuilds; that frame took 0.50 ms in this sample. The separate hidden settings-action smoke passed 22 checks. Focus and saved-state hash stayed unchanged. These sample timings are not the total overview opening time in the user app.

Per-run file evidence (2026-12-01): the safe AHK run passed 525 checks across 23 suites, including 9 native file-log checks, 11 journal checks, and 22 plugin checks. Suite and complete-application load checks were clean. File checks use temporary files, a real output timer, shared and exclusive readers, an imposed short write, and a hidden child process for normal-exit flushing. Plugin checks cover startup failure and shutdown without the native workspace engine. The working app was not restarted. These checks verify logging, not the unresolved live switching delay or hidden-window report.

Simplified overview evidence (2026-12-01): 64 frontend checks, 525 safe AHK checks, and 48 checks in two hidden WebView samples passed. The sample move verifies one fresh full scan after startup and one apply and commit. The tests reject a reused selection without placement or disabling switching. The working app was not restarted and its saved-state hash did not change. The full-application gate stays open until live pointer actions, focus and placement, and timings are checked in the user's session.

<a id="test-7"></a>
## TEST-7: Static and integration checks

Canonical boundaries: [`PLAN-4`](SYNTHETIC_WORKSPACES_PLAN.md#plan-4), [`STATE-3`](SYNTHETIC_WORKSPACES_STATE.md#state-3), and [`OVERVIEW-9`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-9).

- [ ] Descriptor action names match public plugin methods.
- [ ] Default bindings and action catalog names match the implemented actions.
- [ ] Every bridge method name matches between AHK and JavaScript.
- [ ] Every event callback, timer, hotkey, hook, GUI, and context has a cleanup path.
- [ ] Every WebView asset exists in compiled resources.
- [ ] Backend capability failures are explicit.
- [ ] Portable model code contains no direct Windows or AHK input calls.
- [ ] Portable state-store code contains no direct filesystem replacement calls.
- [ ] WebView messages cannot launch raw file paths or arbitrary action strings.
- [ ] No unrelated TODO or FIXME comment was removed.
- [ ] The final DOX pass is complete.

### Main settings page

Canonical behavior: the main application settings in [`OVERVIEW-5`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-5).

- ✅ Disabled plugin pages, navigation items, and search results are absent; the common Plugins page remains available.
- ✅ The enabled page shows loading until startup completes and remains available after a startup failure, without reading disabled-plugin state.
- ✅ Five global options keep their saved values and scalar types when the plugin is enabled again.
- ✅ Startup completion and settings reopen refresh page data without losing current drafts, selection, focus, or scroll position.
- ✅ Hotkey binding keeps full startup errors in Logs instead of clearing them.
- ✅ Identical status, error, and action-reason text appears once. Distinct errors and read-only help remain visible, and empty message blocks are hidden.
- ✅ Original background engine failures reach Logs without duplicate reports or raw technical details in UI state. Diagnostic callbacks cannot change runtime recovery.
- ✅ Eight rows use stable workspace IDs, fixed direction badges, custom names/colors, and inherited defaults after reset.
- ✅ Appearance edits preserve assignments, geometry, profiles, layouts, focus history, and slot mapping.
- ✅ Invalid requests, invalid saved state, busy switching, and failed writes do not publish a partial appearance change.
- ✅ Failed appearance writes retain queued committed geometry. Nested saves cannot replace a newly saved appearance with old values.
- ✅ Host pushes and delayed replies keep newer drafts, focus, and text selection. Errors remain beside the matching row.
- ✅ Overview and restore use only the checked command allowlist and central dispatch. Disabled, stopped, failed, and read-only states block unavailable actions.
- ✅ Window actions run after the settings callback returns. Only their matching completion message resolves the request; queue acceptance, stale replies, failure, timeout, and settings close do not report false success.
- ✅ A pending plugin disable hides its settings page at once and keeps central/tray recovery available until reload stops the running engine.
- ✅ Browser examples remain separate from real snapshots. Old snapshots do not gain invented workspace data.
- ✅ Child rendering surfaces do not cancel startup restoration on geometry/create/destroy events. Real dialog and main-window changes remain guarded without class-name exceptions.
- ✅ Native child-window events do not reach runtime metadata queries; a direct child snapshot avoids app identity and icon reads.
- ✅ Closing a partially started service cleans its runtime and prevents later startup steps from publishing it as running.
- ✅ Native callbacks never reenter metadata reads. Queued changes during verification block stale commits; queue order, bounds, failure, activation, and cleanup are checked.

Evidence (2026-11-30): 368 AHK checks passed across 20 safe suites, including 17 settings-service, 34 app-host, 44 switch, and 16 Windows contract checks. Every suite load check and the complete app `/Validate` check passed without warnings or errors. The browser/settings suites passed 32 Node checks, and the overview frontend passed 31. Settings, lifecycle, and transaction tests use fake files, windows, or native reads; they do not move user windows. Tests cover disabled-page removal, scalar values, loading/error states, quiet refresh, narrow callbacks, central action gating, partial-start cleanup, queued event order and bounds, read-back barriers, deferred activation, and failure recovery.

Browser checks cover saved appearance, reset, inline failures, disabled-page navigation and search, loading, enable/disable, and the real read-only snapshot. With user approval, both a traced launch and a normal launch started all 14 enabled plugins and completed settings WebView creation and state delivery. The fresh application snapshot reported workspace runtime and switching enabled with no startup errors. Native read-only discovery and logical-runtime probes also passed before these launches. This verifies startup with the current user environment, not the full input, tray, reload/exit, multi-monitor, or compiled-build integration gate; those checks remain open.

Deferred-action evidence (2026-12-01): app-host tests passed 44 checks, including queue-only callbacks, one pending job, typed IDs and completion envelopes, availability changes, close cancellation, safe errors, and reentry prevention. Browser/settings tests passed 40 Node checks. `SyntheticWorkspacesSettingsActionSmoke.ahk --cli` passed 22 checks with a real hidden settings WebView, production queue and JavaScript bridge, and two successive creations of a real hidden overview WebView. Each request completed once, settings stayed responsive, both windows stayed hidden, and the foreground window did not change. The smoke uses sample state and separate temporary profiles, not the running app or user windows. Restricted-launch attempts stalled during initial renderer setup and were not counted as passes; the normal-session check passed.

Stopped-state and read-count regression evidence (2026-12-01): the safe AHK run passed 424 checks across 21 suites, including 52 switch, 22 overview, 20 plugin, and 15 overview-host checks. All suite and complete-app load checks were clean. Browser/settings tests passed 43 checks and overview JavaScript passed 37. The real hidden overview smoke passed 23 checks, including stopped-state controls and view-only selection; the hidden settings-action smoke passed 22. Foreground focus did not change. The current real settings snapshot was also checked in the browser: its repeated failure text appears once. Read-count assertions use fake native backends; they do not claim a measured speedup of the user's live application. Debug logs now record total overview opening, WebView creation, and document-ready durations. The user app was not restarted, and its earlier unlogged failure cannot be recovered from the saved snapshot; its root cause still needs a new recorded failure.

Stability and speed regression evidence (2026-12-01): the final safe AHK run passed 503 checks across 22 suites, including 72 switch, 19 runtime, and 31 Windows-contract checks. All suite, application, and performance-probe load checks were clean. Browser/settings passed 43 checks and overview JavaScript passed 62. The new busy-activation test failed before the fix, then passed without nested placement or a false runtime error. No working application restart, user-window mutation, real keyboard input, or real clipboard access was used.

Performance evidence uses the same summary-only native probe before and after the metadata change, with the same 587 windows and classification counts. The warm median changed from 209.05 to 100.22 ms; the cold scan changed from 367.60 to 129.31 ms. Expensive metadata calls changed from 570 to 67 per scan because structurally ignored windows no longer need them; managed and unsupported metadata stays fresh. A separate read-only logical probe measured startup at 445.70 ms, a simulated move at 415.12 ms, and projection without UI icons at 11.08 ms. Placement, events, host, timers, and file writes were fake in that logical probe. These measurements do not prove full live command or cold WebView opening speed. The current full-application gate remains open.

Command-pipeline evidence (2026-12-01): a new live log still showed a 9391 ms overview switch and a 14578 ms move. Overview input configuration took 2297-4657 ms and rebuilt all hotkeys and settings. The move's native operation ended at 2891 ms; a separate background repair also ran before its reply. The earlier isolated read timing did not cover this integration cost.

After targeted binding refresh, native event batching, deferred candidate capture, and command/reply scopes, the final safe AHK run passed 513 checks in 22 suites with clean suite and application load checks. The hidden overview and settings-action checks passed 38 and 22 checks. The new `SyntheticWorkspacesCommandSmoke.ahk --cli` passed 10 checks through a real hidden WebView, production native-event queue logic, runtime, persistence, command callback, and reply JSON. Its final 501-record event burst took 94 ms with one identity pass and zero inline save captures. The sample move took 250 ms with two fresh full reads, one apply, one model revision, and one immediate committed save capture. An event and a background reconciliation attempt during reply JSON did not start another transaction. Native hooks, placement, and file writes were fake; foreground stayed unchanged, cleanup passed, and the real saved-state hash stayed unchanged. This is not a new speed measurement of the user's live desktop. The working app was not restarted and the full-application gate stays open.

<a id="test-8"></a>
## TEST-8: Later feature checks

These checks do not block the current MVP.

### WinDrag

Canonical behavior: [`INPUT-8`](SYNTHETIC_WORKSPACES_INPUT.md#input-8).

- [ ] A pre-held quick-position modifier is active at drag start.
- [ ] Live quick-modifier down/up changes update drag behavior.
- [ ] The quick modifier remains pass-through.
- [ ] Rejected or blocklisted wildcard starts preserve normal mouse input without replay.
- [ ] Required prefix and quick modifier cannot be configured as the same key.

### Layouts, swap, and settings

Canonical behavior: the later part of [`STATE-7`](SYNTHETIC_WORKSPACES_STATE.md#state-7) and [`OVERVIEW-6`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-6).

- [ ] Each template applies separately per workspace and monitor.
- [ ] Slot swaps keep the complete workspace identity together.
- [ ] Direction badges and untouched defaults follow slots after a swap.
- [ ] Custom names and colors move with workspace identities.
- [ ] In-cell move and resize previews match committed geometry.
- [ ] With test-owned Windows apps, try to shrink a window already at its minimum size. A confirmed refusal or safe partial resize restores the original frame and keeps switching enabled. An unchanged frame after a queued resize does not prove that the request has finished: keep the safety stop until a bounded native acknowledgement can be proved. Do not mark this live case complete from fake tests.
- ✅ The hidden v2 smoke passes with one and two monitors. It checks a new session on the same WebView, reuse of an authorized image without another transfer or decode, invalidation, and a typed move and resize with fake windows. The old overview also passes with one and two monitors. The working app was not restarted.
- [ ] Profiled drops survive restart.
- [ ] Session-only drops do not save runtime identity.
- [ ] Host rejection rolls back only the matching optimistic change.
- [ ] Tied top app visual rules report a conflict and use the built-in default.

### Control Center and One-Hand Control

Canonical behavior: [`OVERVIEW-7`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-7) and [`OVERVIEW-8`](SYNTHETIC_WORKSPACES_OVERVIEW.md#overview-8).

- [ ] Search can switch workspaces, focus windows, run registered actions, and open saved launches.
- [ ] Quick-launch records survive restart and cannot execute unsaved WebView text.
- [ ] Launch arguments round-trip spaces, empty values, embedded quotes, and trailing backslashes.
- [ ] Deleted quick-launch entries remove stale pins.
- [ ] Provider enable settings change the active result sources.
- [ ] One-Hand labels always match the active router mapping.
- [ ] Clickable actions and held-key highlighting follow the active overview context.
