# Synthetic Workspaces Engine

## Purpose

- Own feature-specific portable model, service, geometry, and CapsLock session code for synthetic workspaces.
- Own child platform backends behind the portable service boundary.

## Ownership

- `WorkspaceModel.ahk` owns stable workspace identity, directional slot mapping, active workspace state, published model revision, and separated runtime window state containers.
- `WorkspaceService.ahk` owns the default in-memory model, direction-to-workspace action resolution, service and suspend lifecycle delegation, and explicit missing-capability errors.
- `RuntimeWindowCache.ahk` owns complete live window records, stable session runtime IDs, and HWND indexes.
- `WorkspaceGeometry.ahk` owns normalized freeform rectangles, reachable placement, monitor selection, and temporary missing-monitor projection without platform calls.
- `WindowIdentityMatcher.ahk` owns profile priority, live-window uniqueness, match confidence, automatic stable rules, and session labels without platform calls.
- `WorkspaceStateSchema.ahk` owns schema version 1, the complete default state, detached validation, reference namespaces, and model creation. Action pins require the host action-ID map during validation.
- `WorkspaceStateStore.ahk` owns complete-candidate load, committed snapshots, 250 ms save debounce, write blocking after invalid load, and save-error diagnostics through an injected file backend.
- `WorkspacePersistence.ahk` connects live identity to saved profiles, workspace assignments, normalized placements, slot changes, and profile-based focus history.
- `CapsLockSession.ahk` owns the portable CapsLock session, direction masks, fixed 100 ms stability rule, tap/legacy arbitration, and both switch modes.
- `InputBindings.ahk` resolves configured CapsLock actions and the exact bindings owned by the app router.
- `WorkspaceRuntime.ahk` owns initial refresh, event-driven cache updates, focus history, light reconciliation repair, guarded switch transactions, owner-group assignment, conditional rollback state, suspend recovery, and stale HWND removal.
- The top-level `plugins/SyntheticWorkspaces.ahk` file owns the plugin descriptor, public actions, app suspend/resume hooks, and app-exit lifecycle.
- `Windows/` owns Windows snapshots, classification, native event hooks, reconciliation timing, placement, desktop covers, focus, special-window state, the bounded offscreen helper, AppUserModelID reads, and cached app icons.

## Local Contracts

- Keep the eight slot IDs exact: `n`, `ne`, `e`, `se`, `s`, `sw`, `w`, and `nw`.
- Keep workspace IDs stable and separate from slot IDs.
- Keep observed, desired, and pending runtime window state in separate maps.
- Public plugin actions must delegate to `SyntheticWorkspaceService`.
- Missing workspace or overview runtimes must fail clearly instead of reporting success.
- Portable files must not call `WinGet*`, `WinMove`, `DllCall`, or other platform APIs.
- A switch commits the active workspace and one model revision only after apply and read-back verification; it permits one refresh and repair pass.
- Pending window properties keep the transaction ID, runtime record ID, prior value, and expected value, and one cleanup path clears them.
- Emergency restore disables switching until a successful resume refresh.
- Activating a managed window from an inactive workspace switches through the same guarded transaction.
- Keep original window intent across the one repair pass, and let the placement backend keep an undo journal across both attempts.
- Reconcile stack bands after relevant native events. Ignore tooltip-only changes, and preserve external foreground focus during a stack repair.
- Keep missing-monitor placement until the user changes the projected window. An unchanged projection must return to its original monitor when that monitor returns.
- Store state in `synthetic-workspaces.json` beside the active config. Never export HWND, PID, runtime IDs, or observed, desired, and pending maps.
- Use a profile only for one live root and one highest-priority match. Weak, fragile, and ambiguous assignments remain session-only and keep identity diagnostics for the overview.
- Reused HWNDs with a different known PID receive a new runtime record. A changed stable profile must not inherit the previous profile's placement or session assignment guard.
- Restore saved window state through the guarded switch path. Save immediately only after a committed switch, assignment, or slot swap; debounce geometry and focus updates.
- Do not capture or save post-failure window geometry while switching is disabled. A disk error must not undo a verified desktop switch.
- An invalid saved file keeps the last valid state and blocks writes until a valid explicit load. Keep timer-write errors visible until a successful load or write.
- Stop flushes queued committed state, cancels the save timer, and closes the file backend. A later Start reopens saving and restores the slot-map callback.
- Workspace input uses `App.InputRouter` and central `RunAction` dispatch. Keep configured tap and exact Alt/Ctrl actions; do not invent missing legacy bindings.
- `WorkspaceInputEnabled` and `WorkspaceSwitchMode` are descriptor-backed settings. Turning input off stops new ownership and restores native bindings after old consumed cycles end.
- Keep overview command dispatch and its opening-key transition guard ready for the later overview host; do not report a missing overview runtime as an open window.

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

## Child DOX Index

- [`Windows/AGENTS.md`](Windows/AGENTS.md): Windows-only snapshots, native events, placement, covers, focus, and recovery.
