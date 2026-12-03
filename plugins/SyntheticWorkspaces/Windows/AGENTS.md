# Synthetic Workspaces Windows Backend

## Purpose

- Own Windows-only window discovery, observed snapshots, classification, native window events, reconciliation timing, placement, desktop covers, focus, special-window state, unsupported-window offscreen handling, keyboard input, state-file replacement, and the native overview host for Synthetic Workspaces.

## Ownership

- `WindowBackend.ahk` reads top-level Windows metadata and assigns one canonical class with a diagnostic reason.
- `MonitorBackend.ahk` reads active monitor device paths through QueryDisplayConfig, falls back to device name plus geometry, and selects the pointer or primary monitor.
- `WindowEventService.ahk` owns WinEvent hooks and the low-rate reconciliation timer.
- `WorkspacePlacementBackend.ahk` applies prepared window state, z-order bands, covers, focus, verification, conditional rollback, and emergency restore.
- `OffscreenHelper.ahk` makes one bounded non-activating offscreen move attempt in a separate AutoHotkey process.
- `InputBackend.ahk` owns conditional AHK key callbacks, layout-independent physical scan-code reads, the temporary pass-through observer, the input clock and physical repair timer, and session-lock notifications.
- `StateFileBackend.ahk` owns UTF-8 file reads, same-folder temporary files, flush and close, atomic replacement, replacement-failure recovery, and the save timer.
- `DiagnosticsFileBackend.ahk` owns per-run JSONL files, UTC timestamps, queued UTF-8 output, retry, and exit flushing.
- `OverviewHost.ahk` owns topmost borderless overview WebViews, full monitor bounds, non-activating dim layers, fixed JSON callbacks, app-icon PNG conversion, state-push timing, and a separate diagnostic channel with nonblocking delivery checks.
- `ThumbnailCaptureHelper.cpp` captures one window frame in a separate process. `ThumbnailCaptureWorker.ahk` owns its asynchronous local pipe, packet validation, deadline, and cleanup. `THUMBNAIL_CAPTURE_HELPER.md` owns the build, limits, and fixture checks.

## Local Contracts

- Return `managed`, `owned-dialog`, `global`, `shell`, `ignored`, or `unsupported` with a non-empty reason.
- Native `WS_CHILD` windows are not workspace windows. Filter their native events before runtime delivery; accessibility child-object IDs are a different check. Direct child snapshots are ignored before app identity, icon, or other expensive metadata reads.
- Keep real top-level owned dialogs under the normal rules. Do not exclude an entire application or guess rendering roles from its class name.
- Restore `DetectHiddenWindows` after every enumeration attempt.
- An optional discovery progress callback reports the current operation and window count before native metadata reads. Diagnostics must not change classification or read window content.
- Use non-blocking responsiveness checks and never wait on a target window.
- Read AppUserModelID from the window property store and report a clear reason when it is missing or unavailable.
- Read the explicit DWM border color only on request for a v2 overview card with a matching PID. Return an empty string for unsupported reads, no border, or the system default. Never set a real border from the overview.
- Cache one extracted icon per executable path and destroy owned icon handles on close. The v2 window backend asks Windows for a 48 px icon first; if that extraction fails, keep the normal extracted icon. Read `resizable` from the native sizing-frame style without sending a message to the window.
- Every snapshot reads current window identity and state. A known ignored structural result can skip app path/name, process-token, AppUserModelID, icon, and app-rule reads only after the current PID, class, title, owner, visibility, styles, and geometry are read. Keep internal-check failure and shell priority; visible managed and unsupported windows still read fresh app metadata. Do not retain AppUserModelID or process-access results across snapshots. Batched `ReadWindowSnapshots` reads one stack inventory and one monitor inventory, but returns a fresh classified snapshot or zero for each requested HWND.
- `ReadGeometryEventSnapshot` reads only the known target and accepts its cached stack rank. Use it for ordinary geometry events outside a transaction. Keep fresh stack ranks for stack events, normal reads, and transaction verification.
- Do not read process command lines until an advanced identity rule enables that data.
- Test the thumbnail helper only on test-owned windows. It uses one Windows Graphics Capture frame for the given HWND and PID, leaves Windows capture indicators on, and writes compressed pixels to an in-memory pipe only. Do not use screen capture or a window-paint fallback.
- Launch only the fixed local helper if present. Never wait for capture output in Haribol. Recheck the live PID and detectable display protection only for tracked thumbnail windows; unknown affinity is not proof of permission. Drop late, invalid, or disallowed frames.
- Keep `WindowBackend.ahk` and `WindowEventService.ahk` read-only; only `WorkspacePlacementBackend.ahk` and `OffscreenHelper.ahk` may mutate windows.
- Stop every timer, unhook every WinEvent hook, and free every native callback during cleanup.
- Keep reconciliation at 1500 ms and allow later switch transactions to pause it.
- Keep one non-activating process-owned cover per monitor and remove every cover when band verification is unsafe.
- Paint existing and new desktop covers with the committed workspace color. Repaint in place without moving, raising, or activating a cover. Do not change the system wallpaper.
- Preserve original topmost and minimized state for suspend, disable, reload, exit, rollback, and emergency cleanup.
- Keep a contiguous normal cover band in place only when it is below all visible active normal windows. If it is split or covers an active window, move the local covers together below the lowest visible active normal window before sending foreign placement. Do not depend on Windows raising that window to expose it. Send inactive normal windows below the lowest local cover. Submit each band bottom-up and never anchor one foreign window to another that can still move. Verify that every cover stays normal and keep all band, geometry, and focus checks.
- Place the shell band first. Queue special topmost windows below its lowest shell window so a late foreign request cannot rise above the shell. When the explicit focus target reaches the foreground, raise only the local shell band again without activation; do not repeat foreign placement requests. Keep `SWP_ASYNCWINDOWPOS` and the full read-back checks; an already-set topmost bit is not proof that a queued request finished. Reject a closed or non-topmost shell anchor.
- Keep a per-transaction undo journal across the initial apply and its repair; rollback changes a property only while its current value still matches the applied value.
- A v2 resize queues geometry only for the selected, still-current resizable root. It does not reorder or focus any window. Require exact physical read-back. If placement fails, restore only a known anchored result while the target identity and guard still match. If an async write may still arrive or the frame is unrelated, keep the fail-closed path and do not write geometry through generic rollback.
- Restoring a responsive unsupported window returns its HWND so the runtime can refresh its geometry before planning.
- Native event requests coalesce through a 50 ms reconciliation timer; cleanup stops both reconciliation timers.
- Native WinEvent callbacks only filter and queue events. Deliver them through a bounded non-reentrant worker, keep create/destroy order, and coalesce repeated property events only within a window lifetime. Queue overflow or callback failure must block a transaction commit.
- Invoke the optional batch-complete callback once after a delivered batch, while its delivery guard is still active. A failed batch callback is an event-delivery failure. Cleanup releases the callback. This boundary combines portable identity and save scheduling, not native window-state checks.
- Transaction barriers drain captured events before apply and before commit. Keep real state-change guards and external geometry intent; do not clear a stale flag to force success. Queued inactive-window activation uses the existing reconciliation request outside event delivery.
- Keep native CREATE and SHOW events distinct so restoring a known window is not treated as a new window.
- `VerifyPlan` keeps its boolean result and resets `LastVerificationError` for each call. Failures name the property, runtime window where known, and expected and actual state without native handles or private paths. Stack and focus diagnostics can include the canonical class, executable name, and native window class, but not a title or process ID.
- `ApplyPlan` distinguishes a rejected native focus request from an accepted request whose target has not reached the foreground. `WaitForPlan` keeps one 250 ms confirmation deadline. It repeats read-back and can do one guarded local shell raise after delayed focus. It must not resend foreign placement or focus, or wait on a foreign window. Run the transaction callback after every verification, including success, before a delayed shell raise, and before each retry after yielding. Check the deadline again after a callback; do not start a later read or accept a late success. A read or callback already in progress cannot be interrupted. Stop at once if the callback returns false. Callback errors follow normal transaction cleanup.
- For an explicit switch or stack repair, use the same z-order scan as stack verification to sample whether a destination window is above, below, or missing from the cover band. Send only the relation and runtime ID to diagnostics, not the native ranks or handles.
- Input uses dynamic AHK callbacks, not a permanent low-level hook. Stable commits check raw physical state; repair debounce must not keep a released chord eligible.
- Input `Stop()` retains key-up guards until physical release and then unregisters; `Close()` performs final process-exit cleanup. Every timer, observer, callback, and WTS notification has a cleanup path.
- An accepted native down owns its matching up before the logical down callback runs. Transfer that pending ownership to the router on delivery; blocked or stopped delayed callbacks drain without starting a gesture. Missing-callback repair and final cleanup clear pending native keys without inventing a tap. `HasReleaseGuards()` includes native and router guards; `GetPendingNativeKeys()` returns a detached snapshot for the app binder.
- Never move a non-responsive window from the main process; start the helper once when available, stop it after 500 ms, report an unavailable or rejected move, and do not remove covers only because its move was rejected.
- State-file writes must flush and close the complete temporary file before `ReplaceFileW` or initial `MoveFileExW`. Never truncate the previous state file. Expose a recovery artifact when replacement fails, and remove only backend-owned successful temporary backups.
- Keep the local state JSON and backend temporary/recovery files out of source control.
- File diagnostics resolve their directory once and create a unique file with `CREATE_NEW`. Never overwrite or remove earlier logs. Keep `logs/` out of source control. Add UTC milliseconds and a session ID to each safe journal record.
- Queue records without inline serialization or disk writes. Use one 100 ms timer and batches of at most 128 queued records. Bound the queue at 4096 records and report overflow with a `log.gap` count. Permit live readers; on a failed or partial write, retain unwritten bytes and retry after 1000 ms without a dialog or a changed workspace result. Close every native file handle.
- Close drains queued output until completion or the first failure, then cancels the timer and exit callback. The fallback exit callback returns zero and must not cancel process exit. Do not promise saved output after a forced process termination or an unavailable disk.
- Overview resources use the dedicated `workspace-overview.invalid` origin and three packaged assets with explicit MIME and CSP. Select the fixed `ui` or `ui-v2` directory from the host profile, not from requests. Remove vendor `gui` and `global` proxies; reject external navigation, frames, popups, and downloads.
- The overview fills each selected monitor's full bounds, including the taskbar area. In single-monitor mode, other-monitor dim layers fill only the work area and do not activate. In all-monitor mode, the pointer-monitor view opens with focus and other views show without activation. Do not dim any monitor in this mode. In v2, keep physical monitor views on their existing monitors when only the pointer monitor changes.
- Keep one overview session, command controller, and set of model revisions for all views. Give each view its own `previewMonitor` rectangle in display pushes and command replies. Do not change the shared snapshot or revision to add that rectangle. Dispatch overview keyboard actions only to the foreground view when one has focus. Hide and close every view together, including after a partial open failure.
- Include work-area bounds in each view's `previewMonitor`. For a positional drop, `ResizeWorkspaceWindow`, or `StageWorkspaceLayout`, pass the exact sender view bounds as trusted context, separate from the JSON body. Reject a changed monitor instead of placing a window on a fallback screen. Only v2 exposes resize and layout staging.
- Keep every overview/dim HWND in the internal-window predicate. `IsOpenViewWindow` only matches open overview WebViews, not dim layers or hidden views. Hide removes dim layers; Close removes WebView handlers, callbacks, controller, timers, and owned icon-conversion resources.
- Mutation command scope includes callback execution and reply JSON, including error replies. Always end it in finally. State-only requests do not start a mutation scope. Close clears both scope callbacks. Reply serialization timing must not change command results.
- V2 draft-edit callbacks also skip the native command scope. A refused v2 native Close leaves the view open. At apply, verify the exact target frames; do not retry an uncertain partial resize as a normal move.
- The optional overview timing callback reports WebView creation and document-ready durations without handles, titles, or paths. Failed timing reports must not change host behavior. The plugin also logs total opening duration at debug level.
- Overview diagnostics use a separate cached payload, receiver, and timer. Diagnostic updates must not change model revisions, rebuild the grid, or cancel a model push. Hide cancels scheduled sends but keeps the cached diagnostics and shared in-memory journal; Close clears host-owned delivery state and ignores late promise results.
- Live activity has its own cached payload and 10 ms timer, separate from state and diagnostics. Deliver it through the same nonblocking acknowledgement check. Hide cancels its pending send; Close also clears its cache. Activity must not cancel a state or diagnostic push.
- A separate thumbnail channel sends only capped JPEG data or clear messages for the open session. Send to views that show the relevant runtime card, replay in-memory images after the card or document becomes ready, and clear the session cache on Hide or Close. Do not include image bytes in normal state, replies, or diagnostics.
- A v2 view also keeps the last 16 sent frame IDs and generations in insertion order across Hide. Hide revokes display permission. During verified replay for the current session, reuse a matching generation without sending the JPEG again or changing the order. A receiver cache miss may request one full resend for the same current session and frame. Clear or forget removes that generation and older entries, including in hidden views. Evicting a JPEG from the host transport cache is not a clear in v2. Close or a new document clears the retained list.
- In v2, sending state does not replay cached JPEGs inline. Replay at most two missing visible frames per timer turn, stop on busy until the idle update, and cancel the timer on hide or close. Process explicit revocations separately.
- State, input, and diagnostic delivery check a boolean JavaScript receiver acknowledgement through promise handlers without waiting. Failures write only fixed safe details to the shared journal and do not retry or change window state. Report diagnostic-channel failure only once per host lifetime to prevent a feedback loop. Diagnostic clock and journal failures must not break normal delivery.
- `GetDiagnosticTimeMs()` reads the 64-bit Windows monotonic clock for the shared journal. `SendInput` keeps its immediate boolean result and can pass an optional physical key ID to JavaScript; this delivery acknowledgement is not proof that a workspace command committed.
- Extra overview letter keys use fixed physical scan codes. Retain old configured aliases until backend cleanup so an in-flight key-up remains guarded. Notify the plugin when release guards drain so normal app bindings return.
- Temporary input blocking and physical seeding must not erase an open overview's context definitions. Full disable and close still remove logical ownership.

## Work Guidance

- Keep Win32 and Windows-specific AHK calls inside this folder.

## Verification

- `tests/SyntheticWorkspacesRuntimeTests.ahk` checks classification with fake snapshots and checks that this backend has no mutating window calls.
- `tests/SyntheticWorkspacesEventTests.ahk` checks native event coverage and cleanup statically, and checks runtime behavior with fake events and snapshots.
- `tests/SyntheticWorkspacesSwitchTests.ahk` checks the placement contract statically and the portable transaction through a fake placement backend.
- `tests/SyntheticWorkspacesGeometryTests.ahk` checks real monitor inventory without window mutation.
- `tests/SyntheticWorkspacesDiscoveryProbe.ahk` reads native window metadata only, with progress output and a parent-process timeout. It must not start the workspace engine, hooks, input, covers, or placement operations.
- `tests/SyntheticWorkspacesPerformanceProbe.ahk --cli` measures one cold native scan and three warm scans with aggregate counts and phase times only. Launch it hidden with a 30-second parent timeout; keep the app-state hash unchanged. It starts no hooks, input, window engine, or GUI and writes no workspace state. Do not compare its summary-only timing directly with the discovery probe's per-window progress output.
- Its `--cli --logical` mode measures service startup, one simulated move with preserved foreground, and projection without UI icons. Saved state is read into memory. Placement, events, host, timers, and file writes use one fake backend. Output contains only phase names, times, and counts. This mode does not measure real placement or WebView cost.
- `tests/SyntheticWorkspacesReadOnlyRuntimeProbe.ahk` combines native read-only discovery with the saved state read into memory and fake placement/events. It may run logical services but must not write app files, register native hooks, take input, move windows, or show a GUI.
- `tests/SyntheticWorkspacesPlacementTests.ahk` uses real window operations only on test-created HWNDs and small cover areas. Use an interactive Windows session for foreground checks.
- Its separate `--foreign-owner-cli` mode also checks the normal bands with two independent foreign queues and one delayed process, and tests initial placement when the active window raise has no effect. It covers an inactive owner/dialog group, delayed placement acknowledgement, one real guarded runtime move, and a delayed already-topmost foreign window below a local shell. Scoped snapshots keep the real owner relationship. It uses only non-activating tool windows and small covers, and does not run the suite's focus-changing cases. Foreign samples have a bounded lifetime and checked owned-process cleanup.
- `tests/SyntheticWorkspacesWindowsContractTests.ahk` checks event mapping and verification diagnostics with fake native reads only. It must not create windows or start hooks.
- Run automated checks when the user authorizes tests.
- `tests/SyntheticWorkspacesInputBackendTests.ahk` checks native callback registration, observer and timer cleanup, scan-code pass-through and suppression, and suspended key-up with controlled physical snapshots.
- `tests/SyntheticWorkspacesFastTapTests.ahk` checks down/up predicate ordering, callback handoff, blocked input, repeat, repair, stop, cleanup, and pending-key snapshots without starting native input or showing windows.
- `tests/SyntheticWorkspacesStateStoreTests.ahk` checks native UTF-8 replacement, a locked destination, retry, timer cancellation, and close/reopen using test-owned files.
- `tests/SyntheticWorkspacesFileLogTests.ahk` checks the native writer and timer using only test-owned temporary files and one bounded child process for normal-exit flushing. It must not start input, window placement, or the working app.
- `tests/SyntheticWorkspacesOverviewHostTests.ahk` checks full monitor bounds, per-view state and focus routing, security callbacks, cleanup, timers, v2 warm replay and invalidation, and a native 48 px PNG without showing an overview.
- The host suite also checks the independent diagnostic timer and payload, safe delivery failures, boolean acknowledgements, late-result cleanup, and nonblocking vendor promise rejection with fake WebViews.
- `tests/SyntheticWorkspacesOverviewSmoke.ahk --cli` uses a real hidden WebView and sample data; no real workspace or application window is moved.
- `tests/SyntheticWorkspacesThumbnailCaptureSmoke.cpp` checks the standalone helper on small non-activating test windows. Follow `THUMBNAIL_CAPTURE_HELPER.md`. The check decodes JPEGs in memory and needs separate approval to show the windows.
- `tests/SyntheticWorkspacesThumbnailWorkerTests.ahk` uses test-owned hidden writers to check local pipe validation, deadlines, and cancellation without capturing a desktop window.
- `tests/SyntheticWorkspacesCommandSmoke.ahk --cli` also connects the production queue, runtime, persistence, and reply JSON with fake native hooks, placement, and writes. Keep the 501-record sample hidden and the foreground and app-state hash unchanged.

## Child DOX Index

- No child DOX files.
