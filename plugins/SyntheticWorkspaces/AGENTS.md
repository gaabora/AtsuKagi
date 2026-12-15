# Synthetic Workspaces Engine

## Purpose

- Own feature-specific portable model, service, geometry, identity, persistence, overview control, and CapsLock session code for synthetic workspaces.
- Own child platform backends behind the portable service boundary.

## Ownership

- `WorkspaceModel.ahk` owns stable workspace identity, directional slot mapping, active workspace state, published model revision, and separated runtime window state containers.
- `WorkspaceService.ahk` owns the default in-memory model, direction-to-workspace action resolution, service and suspend lifecycle delegation, and explicit missing-capability errors.
- `RuntimeWindowCache.ahk` owns complete live window records, stable session runtime IDs, and indexes by HWND, runtime ID, and workspace.
- `WorkspaceGeometry.ahk` owns normalized freeform rectangles, reachable placement, monitor selection, and temporary missing-monitor projection without platform calls.
- `WorkspaceTiles.ahk` validates split trees, maps their window identities, and computes tile frames within a monitor work area without platform calls.
- `WindowIdentityMatcher.ahk` owns profile priority, live-window uniqueness, match confidence, automatic stable rules, and session labels without platform calls.
- `WorkspaceStateSchema.ahk` owns schema version 1, the complete default state, detached validation, reference namespaces, and model creation. Action pins require the host action-ID map during validation.
- `WorkspaceStateStore.ahk` owns complete-candidate load, committed snapshots, 250 ms save debounce, write blocking after invalid load, and save-error diagnostics through an injected file backend.
- `WorkspacePersistence.ahk` connects live identity to saved profiles, workspace assignments, normalized placements, slot changes, and profile-based focus history.
- `SettingsDescriptor.ahk` owns the shared plugin metadata and fixed slot appearance defaults. `SettingsService.ahk` owns read-only settings snapshots and strict name/color edits through the same state store as the runtime.
- `CapsLockSession.ahk` owns the portable CapsLock session, direction masks, fixed 100 ms stability rule, tap/legacy arbitration, and both switch modes.
- `InputBindings.ahk` resolves configured CapsLock actions and the exact bindings owned by the app router.
- `OverviewInputBindings.ahk` validates extra confirm/back keys, retains Enter/Escape, and builds centrally dispatched overview navigation bindings and visible hints.
- `OverviewRuntime.ahk` owns overview lifecycle, safe snapshots, monotonic bridge revisions, idempotent typed requests, focus capture, 50 ms combined state pushes, and separate 10 ms live activity updates.
- `ThumbnailCache.ahk` owns portable image refresh timing, capture job generations, and the bounded in-memory image cache.
- `ThumbnailCoordinator.ahk` arms only visible overview cards, queues size and policy changes, validates current targets, and stops its worker and timer on shutdown or failure.
- `WorkspaceDiagnostics.ahk` owns the bounded in-memory action journal, safe scalar fields, injected monotonic time, detached diagnostic snapshots, and a separate per-record output callback.
- `WorkspaceRuntime.ahk` owns initial refresh, event-driven cache updates, focus history, light reconciliation repair, guarded switch transactions, owner-group assignment, conditional rollback state, suspend recovery, and stale HWND removal.
- The top-level `plugins/SyntheticWorkspaces.ahk` file delegates the shared descriptor and owns public actions, app suspend/resume hooks, runtime status, and app-exit lifecycle.
- `Windows/` owns Windows snapshots, classification, native event hooks, reconciliation timing, placement, desktop covers, focus, special-window state, the bounded offscreen helper, AppUserModelID reads, and cached app icons.
- `ui/` owns the separate overview Svelte page, its local bundle, and its JavaScript command controller, not the settings frontend.
- `ui-v2/` owns the optional TypeScript and Svelte overview. It does not replace `ui/` or the settings frontend.

## Local Contracts

- Keep the eight slot IDs exact: `n`, `ne`, `e`, `se`, `s`, `sw`, `w`, and `nw`.
- Keep workspace IDs stable and separate from slot IDs.
- Keep observed, desired, and pending runtime window state in separate maps.
- Public plugin actions must delegate to `SyntheticWorkspaceService`.
- Missing workspace or overview runtimes must fail clearly instead of reporting success.
- Stopping during service startup must clean an already-starting runtime and cancel the remaining startup steps. Do not publish the service as running after such cancellation.
- Startup reports safe stage names through the optional host callback. Native discovery progress reports counts and operation names, not window handles, process IDs, titles, or paths. Missing or failed diagnostics callbacks must not change startup behavior.
- Portable files must not call `WinGet*`, `WinMove`, `DllCall`, or other platform APIs.
- A switch commits the active workspace and one model revision only after apply and read-back verification; it permits one refresh and repair pass.
- Pass the committed active workspace color to the placement backend after a verified switch or state change. Use the current slot default when there is no override. A color change alone does not run placement or change focus.
- Runtime busy state covers selected-window preparation, the transaction, cleanup, and saving. Publish its sequence, phase, attempt, and switching capability outside model revisions. Reject nested window actions; defer inactive-window activation through reconciliation while busy. Send a queued complete state before the final idle activity update.
- Overview opening, commands, reply JSON, and state projection pause background reconciliation. The command can still run its own guarded transaction. Keep live busy activity through reply construction; defer model and journal output until the command ends. State projection is non-reentrant. Do not pause native event capture or remove transaction barriers.
- Keep ignored and unavailable windows in the live cache, but omit them from new placement and rollback plans, including offscreen moves. Do not assign them through an overview action. Recheck temporary exclusions on window changes. Settings show counts by safe reason and separate user rules. Guarded refresh may retain a freshly confirmed structural exclusion. Keep fresh identity, classification, and read-back checks for planned windows.
- A background inventory repair can skip the full switch when the native stack verifies and eligible IDs, roles, owner groups, and assignments still match the committed plan. Monitor and saved placement changes still replan. Use the normal debounced save after a background repair, not a blocking save.
- Only visible, responsive Haribol shell windows that are not minimized or cloaked take part in the shell band. Keep other shell windows in the cache without making their lifetime a placement or repair dependency. Plan a new shell band when a shell window becomes eligible or leaves it. Verify the identities of windows that were included in the plan.
- After a successful apply, an optional placement wait confirms delayed native results, including the requested foreground window. Keep the same plan, transaction guard, pending entries, and event checks during this bounded wait. A real external change, stop, or event-delivery failure stops the wait. Keep the later read-back and commit barriers.
- During that wait, unfinished event delivery is separate from transaction staleness. A pending queue prevents confirmation, but an ordinary batch limit alone does not force a retry. Trace pending and settled queue counts without recording individual input or private window data.
- Transaction events must reflect a relevant state change. Ignore unchanged notifications and non-focus events for excluded windows. Keep a distinct show event for expected restoration, and keep real creation, disappearance, external geometry, and unexpected focus changes guarded.
- Switch errors identify the failed attempt and phase. Use current event or backend verification details, not a reason from an earlier attempt. Diagnostics use runtime IDs rather than native handles or private paths.
- `WorkspaceRuntime.OnFailure` reports the original changed failure through a best-effort callback. The plugin logs it once and also checks an existing failure when settings read runtime status. Settings and overview payloads keep a safe stopped reason, not the technical error.
- The plugin reports overview busy status during a workspace transaction or an overview command scope. Busy status does not mean switching is stopped.
- Pending window properties keep the transaction ID, runtime record ID, prior value, and expected value, and one cleanup path clears them.
- Emergency restore disables switching until a successful resume refresh.
- Activating a managed window from an inactive workspace switches through the same guarded transaction.
- Keep original window intent across the one repair pass, and let the placement backend keep an undo journal across both attempts. During the repair refresh, retain the first safe apply's expected rectangles for the same runtime records. Clear those entries before marking the new plan. A different rectangle remains an external change.
- Reconcile stack bands after relevant native events. Ignore tooltip-only changes. A background stack repair preserves the current foreground if it is in the active workspace, global, or outside workspace control. Activation of an inactive window still uses the normal switch path.
- While a background repair applies, a direct workspace request keeps only the last requested destination. Run it through a fresh guarded switch after successful repair cleanup. Discard it on failure, restore, or stop. Do not queue nested move, focus, resize, or overview commands.
- Outside a transaction, a geometry event for a known normal active root can update just that record when the new snapshot keeps the same identity, owner, flags, and monitor. Reuse its last stack rank for this read only. Batch publication and saving without rematching profiles or requesting stack repair. Keep full handling for changed or uncertain state, stack events, and every transaction.
- Keep missing-monitor placement until the user changes the projected window. An unchanged projection must return to its original monitor when that monitor returns.
- Reject a new ordinary root on a workspace and monitor occupied by a managed fullscreen root, including one temporarily minimized by the engine. Let topmost windows and owned dialogs enter. Route a new ordinary window to the most recently used available workspace; if none is free, leave its current assignment.
- At normal shutdown, read the current visible, non-minimized and non-cloaked frames without applying a switch. Save those placements for stable profiles and remove only temporary changes caused by the engine.
- Store state in `synthetic-workspaces.json` beside the active config. Never export HWND, PID, runtime IDs, or observed, desired, and pending maps.
- Use a profile only for one live root and one highest-priority match. Weak, fragile, and ambiguous assignments remain session-only and keep identity diagnostics for the overview.
- Reuse the root list from the current match pass when checking each automatic profile for uniqueness. Keep ignored and owned windows in the cache and keep their identity results. Build the owner lookup only when a current rule needs it.
- Reused HWNDs with a different known PID receive a new runtime record. A changed stable profile must not inherit the previous profile's placement or session assignment guard.
- Change workspace membership through `AssignWorkspace` so live records and the workspace index stay in sync during moves, persistence restore, and rollback. Workspace queries return detached arrays. Overview projection uses those groups; keep the complete cache for discovery and recovery.
- At startup keep live window rectangles. Restore workspace assignments and read layouts without placing saved rectangles or tiles. A later explicit switch can apply its layout. Save immediately only after a committed switch, assignment, or slot swap; debounce geometry and focus updates.
- Native event batches update each observed record and focus immediately, then combine profile resolution, deferred-save scheduling, and publication once per batch. Ignored-only changes do not rebuild profiles or save data. A settled explicit drain flushes pending identity work before command validation; native batch failures keep the existing commit failure path.
- Ordinary save requests queue a capture callback, not a fully built candidate. Build and validate the latest committed data once at the save deadline; retry capture while a transaction or overview command is busy. Immediate committed saves cancel old captures. Failed appearance writes retain the prior capture; stop and store close cancel every remaining timer. When switching is disabled, use the prior committed state, not post-failure observed geometry.
- Do not capture or save post-failure window geometry while switching is disabled. A disk error must not undo a verified desktop switch.
- An invalid saved file keeps the last valid state and blocks writes until a valid explicit load. Keep timer-write errors visible until a successful load or write.
- Stop flushes queued committed state, cancels the save timer, and closes the file backend. A later Start reopens saving and restores the slot-map callback.
- Workspace input uses `App.InputRouter` and central `RunAction` dispatch. Keep configured tap and exact Alt/Ctrl actions; do not invent missing legacy bindings.
- `WorkspaceInputEnabled`, `WorkspaceSwitchMode`, and `WorkspaceSwitchModifier` are descriptor-backed settings. CapsLock is the default. Alt+Shift or Ctrl+Left Alt changes only the WASD prefix. The modifier keys pass through and the legacy CapsLock actions stay available. Gesture logs contain only the selected modifier, result, and optional slot or cancel reason, not typed keys. Turning input off stops new ownership and restores native bindings after old consumed cycles end.
- Ordinary CapsLock taps, direction gestures, and active overview key releases do not rebind all app hotkeys. During an explicit input change, defer restoration only for configured native bindings kept by release guards. Preserve that pending restore across repeated configuration and clear it before one release-time refresh or backend cleanup.
- Opening and closing the overview changes only its context and affected native bindings. Keep the configured CapsLock session and backend running. Extra-key release and backend stop use the same targeted ownership refresh, including pending native downs; do not rebuild all settings from these paths.
- Overview navigation owns bare keys only. Leave app shortcuts with modifiers or custom prefixes assigned. Keep the release guard for a bare key even if a modifier goes down before that key goes up. Live workspace input settings request a targeted native binding refresh.
- Binding ownership includes native key-down acceptance that has not reached the logical router yet. Use backend guard and pending-key snapshots when disabling input or closing overview before that callback runs.
- Overview navigation runs through `NavigateSyntheticWorkspaceOverview` and central action dispatch. Keep JavaScript keyboard handling passive to avoid double actions.
- `OverviewConfirmKeys` and `OverviewBackKeys` add E/Q by default without removing Enter/Escape. Empty settings remove extras; conflicting command and WASD keys fail clearly. `DimOtherMonitorsInOverview` is enabled by default.
- `OverviewOnAllMonitors` is off by default. When on, the host opens one view per monitor with no dim layers and one shared overview session. A setting change applies on the next open and does not rebind hotkeys.
- `OverviewSnapEnabled` and `OverviewSnapThreshold` affect only v2. Both screen and window snapping are off by default, or at a zero distance. The work-area limit remains on; WinDrag and the old overview keep their own settings.
- `OverviewFadeToBlackMs` and `OverviewRevealDesktopMs` set separate v2 durations from 0 to 500 ms in 10 ms steps. Start each at 150 ms. Use new values on the next exit, without rebinding input. Zero skips the fade, not the opaque placement barrier.
- `OverviewTransitionMode` chooses Fade through black or Zoom workspace map. Zoom uses already available policy-checked card images. It does not capture, store, or send a monitor image. The opaque barrier and verified reveal still apply.
- `OverviewTilingEnabled` is off by default, needs a reload, and works only with v2. Each workspace and monitor has its own layout. A `StageWorkspaceLayout` request edits the shared draft after checking its session, revision, monitor, window identities, and calculated frames. No native read or save occurs on stage.
- Keep one guarded transaction for a selected workspace window, including restoration from minimized state. A drop preserves overview foreground focus. Closing without a choice or draft is not a switch. Use the captured window or a safe active-workspace fallback for one best-effort focus request. Do not steal focus from another app or use a full scan, placement plan, rollback, or save. A declined request must not reject the close or stop switching.
- Opening overview uses the event-driven cache without a full refresh. Commands that apply native changes require enabled switching and a settled bounded event drain. Use the same first guarded scan to validate selection and build the plan. Reject a stale selection before placement without disabling switching. Keep repair refresh, read-back, and event barriers. Stopped overview still permits state reads and closing.
- Overview `modelRevision` orders complete display snapshots. `commandRevision` guards commands with session, availability, slot mapping, and live preview-window identity and assignment. Titles, geometry previews, focus markers, colors, and messages do not invalidate a command. At drop, the frontend checks its pinned session and source and the visible destination before using the latest revision.
- V2 projects focus history and an eligible stack-order fallback per workspace. The view selects one visible window from that order if actual focus is outside the visible cards. The focus ring does not own keyboard selection.
- A v1 move still applies at drop. Pass the expected runtime ID and trusted work-area pin into the fresh move check. Reject a reused native window or a changed source workspace before placement. Keep its size and do not activate it.
- A v2 move or resize only edits one overview-local draft shared across its WebViews. Validate the session, cached card, trusted sending monitor, freeform status, and requested frame without reading live windows, draining captured events, or calling persistence. A move keeps the displayed size; a resize keeps its displayed workspace and anchored edges. Update projected assignment and geometry at once. Keep the first native source and frame pin through later edits, including edits over already deferred geometry.
- A maximized v2 card can move between workspaces on its own monitor without changing its native rectangle or saved normal frame. A resize or Restore window size stages a normal window; apply it only on entry to the selected workspace. Keep maximized cards out of tile trees.
- On a healthy v2 Close, workspace switch, or window focus, apply the complete draft through one runtime call before hiding. Close stays on the current workspace and uses the captured window only if the draft leaves it there. A refusal keeps the draft open. Internal Hide, Stop, or a safety close while switching is disabled discards the draft without applying it.
- A verified apply may change membership needed for safe cover placement. Write physical positions and sizes only for the selected workspace. Keep deferred geometry in memory outside observed and saved frames until a guarded entry to the target workspace. Roll back only exact native results that still belong to the same window. An unknown late or partial resize must not start another geometry write.
- Commit tile layout state only after the guarded apply. Recompute the full eligible tile group on entry to the selected workspace. Tile frames must not replace the last freeform frame. Persist only stable profile leaves, not live window IDs. Keep floating windows in normal z-order above tiles on entry, without making them globally topmost.
- `IsWinDragSnapCandidate` is a read-only optional plugin check. It excludes internal surfaces, unsupported and ignored windows, and managed windows on inactive workspaces. Do not use it to start or refresh the workspace runtime. Exclude native guide HWNDs from workspace discovery and event input.
- Keep the last 300 diagnostic records across overview hide and reopen. Record action input, command results, transaction phases, delivery failures, and safe session/startup stages, not ordinary typing, pointer movement, unchanged snapshots, or routine scans. Never save diagnostics in workspace state.
- The plugin connects the direct per-record callback to the Windows file backend before service construction. Each run with the plugin enabled gets a new JSONL file in `logs/` beside the active config. Keep earlier files. File output must not depend on settings, overview, the 300-row memory limit, or the app debug level. Record startup failure and normal shutdown; close the writer after service cleanup, before its fallback exit callback.
- Diagnostic delivery uses its own sequence and 50 ms timer, separate from both model revisions and state pushes. An append changes memory and schedules work only. Failed clocks, observers, or output must not change command results, guards, or focus. Missing time is unknown, not zero.
- Correlate requests and transactions with explicit detached context. Record final window assignment after commit or rollback; a requested or optimistic move is not a confirmed move. Keep command IDs, phase times, attempts, and safe failure reasons, without titles, native IDs, or paths.
- Explicit action timing separates native refresh, cache update, identity matching, plan preparation, read-back, saving, overview projection, and input configuration. Routine scans remain quiet. Stack repair records its trigger without private window data.
- Time v2 host open, thumbnail scheduling, and input setup separately. Host timing does not measure the first rendered card or image.
- For a warm v2 open, verify cached image references through the thumbnail coordinator before first state delivery. Do not send image bytes inline or skip capture policy, identity, or protection checks.
- A v2 user exit asks the host for an opaque cover before it checks and places windows. Do not start a second exit while the cover is preparing. Refusal keeps the overview and draft; when a cover cannot start, a clean close can still hide without trying to restore focus. Internal cleanup does not animate.
- After verification and native cleanup, start the v2 desktop reveal before the same synchronous save. The reveal cannot change the switch result, write order, or busy guard. The journal records time to black and time under black separately from the transaction and save.
- Explicit workspace switches and background stack repairs log a destination count and safe window identities before apply and after confirmed read-back. Link `repair.before` and `repair.after` to the same transaction, attempt, and trigger. Record the visible, minimized, and cloaked flags, monitor intersection, and the sampled relation to the covers when known. Use the existing snapshots and verification scans. These fields do not measure screen pixels or overlap from other windows.
- Overview action bindings pass their configured key ID through central dispatch only to label diagnostics. This is not a keyboard observer. The plugin also sends diagnostic batches to the existing app logger, with detailed phases at DEBUG and failures at ERROR.
- Exclude overview and dim HWNDs from the cache, focus history, and inactive-window activation. Keep global CapsLock input available when the overview is not foreground, but pass ordinary typing through.
- Host snapshots contain no HWND, PID, executable paths, native icon handles, or captured frames. Bridge requests use current runtime IDs, strict fields, request IDs, and revisions. Capture bytes use the separate bounded thumbnail channel.
- `SetWorkspaceThumbnailMode` resolves the selected visible runtime window to an exact app identity in the host. The overview sees an opaque app token and current mode, never the private match data. Apply the mode only after an atomic save. A mode update changes display state and not placement or the command revision.
- V2 `SetWindowOutlineColor` checks the open session, command revision, and current managed root. Recheck a unique match before saving the profile outline. An ambiguous window keeps its choice in its live record only. Neither setting nor resetting the ring may apply a draft, focus a window, or change its native border.
- Image work uses one detached capture job at a time, only for a visible card in the open overview. The default keeps the old verified image during resize and waits 350 ms after the last visible size change. Closing cancels the capture and keeps the safe cache. Observe the latest size when reopening. The optional slow mode also runs only while visible. Forget closed, protected, or disallowed records even when the overview is hidden. Stop the native worker before clearing the cache.
- An overview session ID resets local selection to the active workspace after every reopen. Surface state-store errors with a safe user message, not private paths.
- Appearance edits save a complete validated candidate before changing the live model and publishing its revision. Keep all other state and queued committed geometry after a failed appearance save. Reject edits during a switch, and do not capture post-failure observed geometry.
- The state store blocks nested saves while an atomic write is active. Appearance writes can preserve a previous pending save on failure; normal timer-write failure keeps its existing cancel-and-report behavior.

## Work Guidance

- Add only behavior required by the current Synthetic Workspaces MVP stage.
- Use AutoHotkey v2 and public PascalCase/private `_camelCase` names.

## Verification

- `tests/SyntheticWorkspacesModelTests.ahk` checks the workspace and slot invariants.
- `tests/SyntheticWorkspacesPluginTests.ahk` checks descriptor parity, slot resolution, delegation, lifecycle cleanup, and explicit missing capabilities.
- `tests/SyntheticWorkspacesRuntimeTests.ahk` checks runtime records, cache repair, classification, assignment, and the read-only backend boundary.
- Run automated checks when the user authorizes tests.
- `tests/SyntheticWorkspacesEventTests.ahk` checks event-driven cache updates, focus history, light reconciliation, identity/icon source contracts, and cleanup with fake events.
- `tests/SyntheticWorkspacesSwitchTests.ahk` checks guarded apply, verification, one repair, conditional rollback, owner groups, focus fallback, move actions, suspend, emergency restore, and platform boundaries with fake backends.
- `tests/SyntheticWorkspacesGeometryTests.ahk` checks portable geometry and read-only native monitor inventory; `tests/SyntheticWorkspacesGeometryRuntimeTests.ahk` checks placement through complete switch transactions with simulated monitor changes.
- `tests/SyntheticWorkspacesPlacementTests.ahk` checks the real Windows backend using only its own test windows, small cover areas, and a separate frozen test process.
- `tests/SyntheticWorkspacesInputTests.ahk` checks portable chord timing and legacy behavior; `tests/SyntheticWorkspacesInputIntegrationTests.ahk` checks configured actions and plugin/core lifecycle integration.
- `tests/SyntheticWorkspacesIdentityTests.ahk` checks match priority, ambiguity, project rules, fragile drafts, and session labels.
- `tests/SyntheticWorkspacesStateSchemaTests.ahk` checks strict shapes, detached defaults, persistent references, visual-only app rules, launches, pins, and invalid versions.
- `tests/SyntheticWorkspacesStateStoreTests.ahk` checks failed load and save, debounce, restart, native atomic replacement, locked files, UTF-8, and timer cleanup.
- `tests/SyntheticWorkspacesPersistenceTests.ahk` checks fresh-runtime restore, profile focus IDs, failed transactions, missing monitors, reused HWNDs, profile changes, and safe save lifecycle.
- `tests/SyntheticWorkspacesOverviewTests.ahk` checks typed commands, revisions, duplicate requests, preview data, state errors, and lifecycle with fake windows and host.
- `tests/SyntheticWorkspacesThumbnailTests.ahk` checks image scheduling, cache limits, and stale-job rejection with fake time and image data.
- `tests/SyntheticWorkspacesDiagnosticsTests.ahk` checks bounded journal memory, timing, detached snapshots, private-text masking, and callback failure isolation without native windows or real clocks.
- `tests/SyntheticWorkspacesFileLogTests.ahk` checks per-run files, independent output, blocked/shared readers, UTF-8, partial writes, bounded queue loss, timer cleanup, and process-exit flushing on temporary files. Plugin tests also check normal and failed-startup log cleanup without starting the real engine.
- `tests/SyntheticWorkspacesOverviewInputTests.ahk` checks extra keys, physical aliases, context seeding, and release cleanup without taking foreground focus.
- `tests/SyntheticWorkspacesSettingsTests.ahk` checks inactive and live appearance saves, reset, complete-state preservation, blocked loads, pending saves, and failed writes with fake files and windows.
- `tests/SyntheticWorkspacesOverviewSmoke.ahk --cli` checks the real hidden WebView and sample-only bridge operations. `--capture` writes a test PNG in the system temp folder; `--show` makes the sample visible without activation.

## Child DOX Index

- [`Windows/AGENTS.md`](Windows/AGENTS.md): Windows-only snapshots, native events, placement, covers, focus, and recovery.
- [`ui/AGENTS.md`](ui/AGENTS.md): overview rendering, local selection and drag, and revision-safe frontend requests.
- [`ui-v2/AGENTS.md`](ui-v2/AGENTS.md): optional Bun, TypeScript, and Svelte overview, gestures, and memory-only image reuse.
