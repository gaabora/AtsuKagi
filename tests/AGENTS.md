# Test Sources

## Purpose

- Own Yunit-based test sources, test helpers, and the bundled Yunit framework.

## Ownership

- Tests should describe existing production contracts without introducing runtime dependencies.
- `Yunit/` is bundled third-party test infrastructure.
- `RunAllTests.ahk` runs all suites through Yunit stdout mode for CLI/task output.
- `RunAllTestsGui.ahk` opens each suite in Yunit window mode for manual GUI review.
- `CliWarnings.ahk` sends default load warnings to stdout without changing the main script path. `RunAllTests.ahk` injects it for validation and execution, and skips a suite if its load check reports a warning or error.
- `CliWarningsTests.ahk` uses small test-owned scripts to check warning capture and unchanged script paths and arguments.
- `SyntheticWorkspacesSwitchTests.ahk` uses fake snapshot and placement backends and must not create covers, move real windows, or change real focus.
- `AutomationsTests.ahk` checks the descriptor, cron parsing, and scheduler with fake time, idle state, battery access, and action execution. It must not start timers or perform real system actions.
- `DeviceInputProfileTests.ahk` checks portable controls, HID field and axis rules, button learning from prepared reports, and primary-keyboard proof. It must not read devices or block input.
- `DeviceInputRoutingTests.ahk` checks device action queues, diagnostics disconnect handling, and editor source ownership with fake services. It must not create visible windows or run app actions.
- `DeviceInputBackendTests.ahk` checks native packet decoding with prepared buffers and fake constructors. It must not enumerate devices, open HID readers, or change K20 mode.
- `WindowManagerTests.ahk` checks color and focus policy with fakes, merges location events, and checks moving, resizing, reusing, and cleaning up a real overlay on its own temporary GUI. It also simulates a denied owner and checks the separate border. It must not change user windows, focus, hotkeys, or config.
- `WinDragTests.ahk` checks the plugin descriptor and pure edge-snap rules with sample coordinates, without showing guides or moving windows.
- `SyntheticWorkspacesGeometryRuntimeTests.ahk` uses simulated monitor changes; `SyntheticWorkspacesGeometryTests.ahk` also reads real monitor inventory without mutation.
- Geometry runtime tests use fake windows to check moving a maximized draft, restoring its normal frame, fullscreen entry per monitor, and saving the latest visible placement at exit. `SyntheticWorkspacesWindowGroupProbe.ahk --cli` reads Telegram owner and shadow relations without changing windows, input, or focus.
- `SyntheticWorkspacesPlacementTests.ahk` owns and cleans every test HWND and process. Its real Windows checks use small test covers and require an interactive session for foreground focus.
- Its separate `--foreign-owner-cli` mode runs only non-activating foreign-process samples: an inactive owner/dialog group, a delayed native acknowledgement, a real runtime move, a delayed already-topmost foreign window below a local shell, and two independent normal-band queues. Keep the actual `owned-dialog` classification, assert one apply and one commit for the delayed move, and check that each child process ends. It does not run the normal suite's focus actions or start app-wide hooks.
- `SyntheticWorkspacesWindowsContractTests.ahk` checks native event mapping and placement verification reasons with fake backends, without windows, hooks, or focus changes.
- `SyntheticWorkspacesDiscoveryProbe.ahk` is a separate read-only native discovery probe, not a default test-runner suite. Launch it hidden with a parent timeout, collect progress and the completion marker, and stop only the test-owned process if it exceeds the limit. It must not start the workspace engine, hooks, input, covers, or placement.
- `SyntheticWorkspacesReadOnlyRuntimeProbe.ahk` is also outside the default runners. It reads native snapshots and saved state, uses fake placement/events and a memory-only writer, and must leave the state-file hash unchanged.
- `SyntheticWorkspacesPerformanceProbe.ahk --cli --guarded` compares full native inventory with fresh structural exclusion checks and reports retained counts. It measures read cost only, not a live switch.
- `SyntheticWorkspacesPerformanceProbe.ahk --cli` measures one cold native scan and three warm scans with aggregate counts and phase times. Its `--cli --logical` mode measures startup, a simulated move, and projection without UI icons, using native reads but fake placement, events, host, timers, and file writes. Both modes use a hidden child and a 30-second parent timeout; neither may change user windows, input, or saved state. Do not compare summary-only timings with per-window progress output from the discovery probe.
- `SyntheticWorkspacesInputTests.ahk` and `InputRouterTests.ahk` use fake clocks and input to check the portable session and router.
- `SyntheticWorkspacesInputIntegrationTests.ahk` uses fake app/backend services and an in-memory IniFile section to check binding ownership and cleanup. Its backend double inherits native key-alias reads and release-guard notification logic but never starts native input, hotkeys, or timers.
- `SyntheticWorkspacesInputBackendTests.ahk` uses real AHK callbacks and its own edit window, with controlled physical snapshots. These checks do not claim to generate hardware key input.
- `SyntheticWorkspacesFastTapTests.ahk` uses real backend/router methods with prepared physical state. It calls no native Start, hotkey registration, observer, or input injection, and uses no windows. Both default runners include it.
- `SyntheticWorkspacesIdentityTests.ahk` and `SyntheticWorkspacesStateSchemaTests.ahk` use portable records and validated state maps.
- `SyntheticWorkspacesStateStoreTests.ahk` uses fake clocks plus native file operations only on its own temporary files. `SyntheticWorkspacesPersistenceTests.ahk` uses fake windows and fresh runtimes, not the user's application session.
- `SyntheticWorkspacesOverviewTests.ahk` and `SyntheticWorkspacesOverviewInputTests.ahk` check portable commands, revisions, lifecycle, and configured extra keys without foreground changes.
- Runtime cache tests check workspace membership after assignment, rollback, HWND reuse, removal, and clear. Overview tests check that projection uses these groups without a full cache read.
- Switch and Windows contract tests check committed cover colors, inactive edits, failed switches, and repainting existing covers with fake window objects.
- `SyntheticWorkspacesDiagnosticsTests.ahk` checks the 300-record memory limit, injected timing, safe detached fields, complete private-path masking, and failed diagnostic callbacks. Both default runners include it.
- `SyntheticWorkspacesThumbnailTests.ahk` checks the resize delay, no default polling, visible-only slow refresh, stale jobs, and cache limits. It uses fake time and image data only. Both default runners include it.
- `SyntheticWorkspacesThumbnailWorkerTests.ahk` checks the real local asynchronous pipe with test-owned children but no windows or desktop pixels. It covers invalid output, the deadline, cancellation, and reuse. Both default runners include it.
- `SyntheticWorkspacesThumbnailCaptureSmoke.cpp` is a separate native check. It uses small non-activating test windows and reads the helper's JPEG only in memory. It checks size, known colors, overlap, protected, minimized and closed windows, a wrong PID, and unchanged foreground focus. Run only with desktop-test approval and pass the absolute path of the test-built helper. Do not add the test to the default runners.
- `SyntheticWorkspacesFileLogTests.ahk` checks new files per run, output beyond the memory limit without a view, shared and blocked readers, retry, partial writes, UTF-8, UTC time, bounded queue loss, and timer cleanup. It uses only temporary files. Its hidden exit-flush child has a three-second limit and owned-process cleanup; no real app, input, or workspace engine starts. Both default runners include it.
- Plugin file-log tests use an injected service or a constructor that fails before native service creation. They check normal shutdown and startup-failure records on temporary files, not user config or windows.
- Overview journal checks keep action input separate from ordinary typing, confirm actual assignments after failure or success, retain history after reopen, and require a separate diagnostic push without model revisions, scans, or grid replacement. The hidden WebView smoke uses a fake clipboard for Copy and checks Clear view, safe text, focus, and preserved grid nodes.
- Switch trace checks cover correlated request and transaction IDs, phase timing, final assignment after rollback, retry and emergency reasons, post-commit cleanup failure, and throwing diagnostics. Routine refresh and reconciliation must stay quiet.
- Overview tests also count full reads: opening uses none. The first guarded scan validates the selection and builds the plan before separate read-back. Event drain must settle before revision checks; busy, stopped, stale, and reused-window cases must not bypass host guards. Switch tests check original background-failure reports and callback failure isolation.
- Overview command tests use `commandRevision`, separate from display `modelRevision`. Display-only title, geometry, focus, appearance, and error updates must keep pending commands valid; structural changes must still reject them. The real sample WebView uses different counter values to catch incorrect frontend requests.
- Switch tests also simulate delayed placement confirmation, external events during the wait, bounded timeout, event-queue failure, stop, and fresh move identity/source checks. These tests use no native windows or real waits.
- Switch tests deliver 140 harmless events before apply and during confirmation. The native waiter runs with fake verification and windows, including an already-queued draft size. The same burst with an external geometry change at its tail must block commit. Contract tests forbid success or repeated native reads while event delivery is pending. Event and runtime tests reuse a cached rank but still detect fresh identity and state changes.
- Switch tests check that a background repair defers the last direct workspace request until cleanup and drops it on failure. Windows contract tests distinguish a late completed read from a new read after the deadline and still reject a late guard refusal.
- Switch tests remove a hidden Haribol window during read-back and check that hidden shell events do not request repair. Losing or reusing a planned visible shell window still invalidates that attempt.
- Switch tests compare a delayed requested rectangle with a different rectangle during repair, and check destination logs for an empty plan or a minimized window. Windows contract tests simulate an accepted focus request that arrives later, a rejected request, and the guarded local shell raise. No test in these cases takes real foreground focus.
- Windows contract tests simulate reverse foreign completion, split covers, and initial placement when the active window does not rise with one or two covers. The separate native placement sample reproduces the last case with two small test-owned covers, without changing focus. Switch tests check matching active-window records before and after repair. Identity tests check that the reusable root list excludes ignored and owned records without losing their results or hiding a conflicting unsupported root.
- Busy tests cover preparation, apply, cleanup, and saving; nested calls must not clear an outer busy state. Activity delivery has a separate timer and sequence, does not scan windows or change revisions, and sends queued final state before idle. Large ignored caches stay complete while placement and rollback omit ignored records. Batch read-back must still reject reused identities.
- Event tests count one profile resolution and save request per native batch, without losing the latest observed state. Store tests count candidate construction at the timer deadline, retained capture after a failed appearance save, busy retry, and close cancellation. Input tests require no full rebind or backend restart on overview transitions, while retaining native-down and release guards.
- `SyntheticWorkspacesSettingsTests.ahk` uses a fake file backend and fake runtime to check appearance saves without changing user windows or settings. Browser settings checks run separately in `includes/ui/dev/` with Node.
- `SyntheticWorkspacesOverviewHostTests.ahk` uses fake WebView/monitor objects plus native timer and icon checks, not visible app windows.
- `SyntheticWorkspacesOverviewUiTests.js` uses Node's built-in assertion module for frontend navigation, geometry, requests, and stale replies. Run it separately with a Node runtime; the AHK test runner has no Node dependency.
- `SyntheticWorkspacesOverviewSmoke.ahk --cli` checks real hidden WebView rendering and bridge calls against sample data only. Optional `--capture` writes a temp PNG; `--show` displays a non-activating sample, not the user's workspace state.
- The overview smoke uses an isolated temporary WebView profile and checks stopped-state controls and view-only selection. Sample overview payloads must include the explicit `switchingEnabled` capability.
- The hidden overview smoke checks that the Svelte grid fills the WebView, all buttons stay in Control Center, cells use their workspace colors, and unrelated previews stay intact after a move.
- The overview host, UI, and hidden smoke check monitor-scoped JPEG delivery, stale frame and session checks, unchanged card nodes, drag-image cleanup, and typed app refresh settings. They use made-up JPEGs or small sample images, not window captures.
- Run the hidden overview smoke with `--cli --all-monitors` to test two separate local WebViews for sample monitors. Check each map against its own monitor bounds, one shared command revision, unchanged real foreground focus, and closing both views from the second one. Do not combine this flag with `--show`.
- Run `SyntheticWorkspacesOverviewSmoke.ahk --cli --v2` for the separate TypeScript and Svelte overview. It checks that the first opening state reattaches the permitted warm image without a second transfer or decode, and sends one synthetic right-button resize through the real bridge with a fake target. It stays hidden with or without `--all-monitors`. Its timing covers the sample page, not the live desktop.
- Action-ready sample overviews also supply explicit live activity. Frontend and hidden WebView checks cover immediate busy status, preserved grid nodes, and one animation frame for 100 unchanged state pushes. Frontend checks cover direct pointer actions, drag through transient busy activity, release-point targeting, and rejection of changed drag sources. Fake focus-order checks must not be reported as native foreground tests.
- `SyntheticWorkspacesSettingsActionSmoke.ahk --cli` is a separate hidden two-WebView check, not a default runner suite. It uses production queue and JavaScript bridge code, an isolated temporary profile, and a sample overview. Launch it in the normal interactive Windows session with a parent timeout of 30 seconds; renderer setup can stall in a restricted child process. It must keep both windows hidden, preserve foreground focus, and never start the user app, input, or placement.
- `SyntheticWorkspacesCommandSmoke.ahk --cli` is a separate integrated hidden-WebView check with 501 in-memory window records, production event-queue delivery, runtime, persistence, command bridge, and reply JSON. Native hooks are not started; placement and file writes are fake. It injects an event and a reconciliation attempt during reply serialization and checks the pause, one full scan, one apply and revision, bounded capture work, unchanged foreground, and cleanup. Use a hidden normal-session child with a 30-second parent timeout and check the saved-state hash. Its timings are sample-pipeline timings, not live desktop performance.
- Add `--draft` to that command smoke to use the real v2 bridge and draft runtime with 501 sample windows. Check resize followed by move, zero scans and writes on stage, one apply for the current workspace on close, and a delayed apply on the next entry. The v2 UI smoke also checks both views, refused close, and selection of the deferred workspace.
- The same `--draft` run checks closing a clean overview when its one focus request is refused. It must keep switching enabled, avoid a full scan or save, and still permit the next real command through the fake placement backend.
- Add `--tiles` for the hidden v2 bridge with three nested tiles and a floating card. Check zero scans, writes, and placement on stage, target-only apply at exit, later entry, and restoration of freeform frames when tiling turns off. The geometry runtime and persistence suites use fake snapshots to check group rollback, stable saved profiles, and restore with the opt-in off.
- The same tile check changes and resets an outline through the real picker while the draft is open. The fake persistence and schema suites check unique versus session color, write failure, and reused window IDs.
- The tile check also saves the workspace name and color through the real bridge with an open draft and checks that no scan or placement occurs. The headless browser checks opening the gear, saving appearance, staging tiles, and closing only the popup.
- Add `--performance` to the hidden command smoke for 96 managed and 405 ignored sample records. It separates host command and reply JSON time from state-to-DOM and next-frame time in the WebView; no test result is a physical paint or a live desktop timing.
- Run `bun tests/SyntheticWorkspacesOverviewMotionSmoke.mjs` for an invalid tile drop, cold and warm previews, immediate switch dispatch, and a refused switch with normal and reduced motion. It uses only bundled view assets, fake bridge data, and an isolated headless browser. Set `HARIBOL_PLAYWRIGHT_DIR` and `HARIBOL_CHROMIUM_PATH` when using local Playwright and Chromium paths.
- Overview host tests check PNG alpha, masks and white pixels with test icons. Fake layers check the opaque barrier, group monitor bounds, refusal, zero duration, and cleanup. Switch tests check verified UI handoff before the unchanged synchronous save. Do not report their timings as a native desktop measurement.
- `SyntheticWorkspacesTransitionLayerSmoke.ahk` checks the Windows composition device with test-owned HWNDs that never become visible. It does not show the transition or change focus.

## Local Contracts

- Follow the repository test permission rule. Safe automated checks do not need a new request. Get approval for tests that affect the working desktop.
- CLI runners must reject parse errors and missing PASS output even when AutoHotkey returns exit code zero.
- CLI load warnings must fail the suite through captured output, not open a modal dialog or start that suite's test windows.
- Native foreground and keyboard checks need a short period without external mouse or keyboard input. Do not count an interrupted focus check as a pass or repeat it while the user is working.
- Keep temporary test artifacts out of tracked source.
- `DescriptorTestHelpers.ahk` routes AHK warnings to stdout so they cannot block tests with a warning dialog. Runtime and syntax errors also need `/ErrorStdOut` at launch.
- `DescriptorTestHelpers.ahk` and `CliWarnings.ahk` use the default warning set, with optional local/global name-shadow checks off. Keep unset-variable and unreachable-code warnings enabled.
- On Windows, launch the AHK GUI executable with `Start-Process -WindowStyle Hidden -Wait`, redirect stdout and stderr, and read both files plus the exit code. A plain PowerShell `&` call can return before the GUI process finishes. Do not treat missing PASS/FAIL output as success.

## Work Guidance

- When test changes are requested, match the existing AutoHotkey v2 and Yunit style.
- Individual `*Tests.ahk` files should support direct windowed execution and `--cli` stdout execution.

## Verification

- Use `AutomationsTests.ahk --cli` through the configured AHK v2 runtime when the user requests automation tests. Read every PASS or FAIL line; the Yunit stdout adapter does not return a failure exit code.
- Use `WindowManagerTests.ahk --cli` when window-border tests are requested. Read all PASS/FAIL results and the geometry timing line.
- Run the affected suites through `--cli` after user approval. Native foreground tests need an interactive Windows session.
- `AKAppTests.ahk` also checks that workspace integration keeps structured action parameters, action metadata, DeviceInput dispatch call sites, and settings frontend resources.
- `AKAppTests.ahk` uses fake plugins to check that startup failures do not publish a failed instance or block later plugins. These checks must not start the real application or show notifications.
- `AKAppTests.ahk` also checks disabled-page exclusion, saved scalar types, safe loading and runtime status, strict appearance callbacks, centrally dispatched action allowlists, and settings refresh after startup and reopening.
- `AKAppTests.ahk` checks native hotkey disabling with a test-owned F24 variant that starts disabled and uses an always-false context. It must not send keys or take focus. A failed disable must keep its bookkeeping entry.
- Input integration tests keep modified app shortcuts outside overview ownership, even when a bare key cycle still has its release guard. Core tests confirm that native disabling does not inherit the caller's `HotIf` context.
- `AKAppTests.ahk` checks workspace action deferral, single-request bounds, request IDs, availability rechecks, safe error replies, close cancellation, running-job reentry, and the typed completion envelope with fake WebViews.

## Child DOX Index

- No child DOX files.
