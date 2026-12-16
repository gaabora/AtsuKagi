# Synthetic Workspaces: Recovery and asynchronous placement

The Dec 15 log shows a 165 s overview open, a resize followed by a failed native apply, and 11 stack repairs that took 421 to 1829 ms. The startup transaction took 1093 ms. Discovery and planning cost more than native apply. The log does not identify which WebView call caused the long open.

## 1. Make startup and failures safe

- ✅ Stop ordinary stack repair from writing old window frames. A same-monitor geometry change with stable identity and flags updates the repair rather than stopping switching. Fake-window checks cover an external change during apply and native maximize/restore on an inactive workspace. Native return of a maximized window to a reconnected monitor remains open; do not simulate it by resizing.

- ✅ Keep live window rectangles at startup. Read saved assignments and layouts, but do not replay old rectangles or tile frames during startup. Checked with saved rectangles and tiles that differ from live test windows.
- ✅ Use the frame read after a maximized window returns to normal for the second resize check. Keep PID, owner, and exact final-frame checks. Checked with a fake native backend.
- ✅ Hide the overview and release its transition and input state if placement stops the engine. A recoverable refusal still keeps the draft open. Checked with a fake host.
- ✅ Remove synchronous renderer waits from warm opening. Time WebView creation, opening state dispatch and native Show separately. Checked a fake renderer that does not reply and warm image reuse in a hidden WebView.
- [ ] Measure first visible paint separately from opening state delivery and native Show on the real desktop.

## 2. Queue only the latest window changes

- [ ] Render drag and resize from local view state. Give edits a revision and a window identity. Send them without waiting for native moves.
- [ ] After about 2 s without an edit, queue changed frames. On exit or desk selection, put the target desk first and apply behind the overview. Run other desks in bounded background batches after reveal. Supersede obsolete edits. Verify a concurrent edit and a closed or reused window.
  - After a committed overview exit, background reconciliation can try one scoped same-size move per pass after a two-second delay. It checks the cover bands and does not change focus or stack order. Resizes, maximized windows and tile edits still wait for workspace entry. Editing while the overview remains open does not start native placement.
- [ ] Plan from the event cache and the affected workspace groups. Recheck each target before writing, and verify exact results without a full scan on each switch. Rebuild the cache on lost events or recovery.
  - A settled native event queue can now use a targeted preflight of known eligible windows and unsupported roots. A changed identity or topology sends the switch back to full discovery. Native read-back and event barriers remain in place.
- ✅ Keep a failed window result separate from the rest of the batch. Report its operation, reason and duration. Stop only when cover or window state is unsafe. Do not retry an uncertain native write.
  - Native window-state apply errors now include the operation and runtime window identity. Per-window timing and batch isolation are still open.
  - ✅ Add read-only target preflight and keep switching enabled if an outdated request is cancelled before any native apply. Fake tests cover two refused attempts followed by a successful user switch, reused PID, an unresponsive target, and a changed frame.
  - ✅ Treat refused foreground activation separately from placement. Keep foreground and log the refusal; continue native placement verification. An uncertain queued write or failed verification after apply still uses the safety stop.
  - ✅ A refused overview draft no longer locks the overview: a tile that cannot be applied is dropped and logged, and the next Close discards the draft. Title and executable text changes keep the cached switch path. A background stack repair waits while the overview is open and keeps a foreground that the user chose. Fake tests cover each case; a live check is still open.
  - ✅ Add the `InactiveWindowHandling` strategy behind the placement backend: `offscreen` (default) or `cover`, applied after reload. Offscreen mode writes hidden and destination frames in one `DeferWindowPos` batch with the undo journal, read-back and barriers. It needs no covers or inactive band. Maximized and fullscreen inactive windows are minimized. A hidden window that comes back gets a scoped move that never stops switching. Restore paths and startup return hidden windows. Fake-backend tests cover the plan, the batch, no cover band, no repair after a raise, the scoped move, minimize, desired-frame protection, startup, emergency restore and unchanged cover mode. Real desktop checks, mixed-DPI monitors and thumbnails of hidden windows are still open.
  - ✅ Permit another switch after an explicitly confirmed rollback and cache read-back. Keep the failed destination uncommitted and report `transaction.recovered`. Native fake tests cover exact undo versus partial, unconfirmed and reused targets. Runtime tests prove that a plain rollback boolean does not resume switching. Recovery removes covers; the next switch recreates them.

## 2a. Simplified placement core (Dec 15, user decision)

- ✅ A failed check after apply no longer rolls back windows or workspace assignments and no longer stops switching. `placement.partial` logs the reason (`94c4951`).
- ✅ One apply pass replaces the two-attempt transaction. No preflight refusal, replan, or WaitForPlan gate (`84c9c50`).
- ✅ Events during a pass only update the cache. A failed shell raise is logged, not fatal. Stack repair runs at most once per second (`b9c0888`).
- ✅ Each window that a switch hides gets one thumbnail request before apply (`8d0fcdc`).
- [ ] Check on the real desktop: switching under active foreign windows (browser, Electron), overview draft apply, maximized windows in offscreen mode, and the native `PlacementTests` suite after the move to FinishPlan.

## 3. Separate the overview from native placement

- [ ] Keep a warm WebView in an independent process. Close and release its input and topmost windows even if the placement worker does not answer. Test a stalled worker, a stalled renderer and cleanup on exit. Keep the existing host until this path passes.
  - ✅ Add the standalone process worker and bounded PID-checked local pipe. Hidden native tests cover opening the real view, local close without parent polling, warm HWND reuse, shutdown and a broken parent channel. Pipe tests cover Unicode, queue limits and wrong peer PID.
  - [x] Step 1: Haribol-side proxy (`OverviewProcessProxy.ahk`) with the host methods, no waiting, answers from the worker report, listed engine commands only. Fake-channel tests in `tests/SyntheticWorkspacesOverviewProxyTests.ahk`.
  - [x] Step 2: the worker forwards every engine command with a request ID and its send time, waits for the reply only in its own process (1.5 s), and on no answer hides its topmost windows, reports `closed` and returns `engine-timeout` to the view. Haribol refuses a command older than 1.5 s, so a command that the worker gave up never runs late. A window close is the engine command `CloseWorkspaceOverview`, so Haribol still applies the drafts. The worker reports its windows, foreground and editor focus on change. Hidden smoke: real proxy, pipe and worker.
  - [x] Step 3: thumbnails. Haribol still captures them (one place for the capture rules) and sends each frame as a `thumbnail` packet; the worker host checks session, IDs and JPEG data itself. When the pipe queue is nearly full, the newest frame of each window waits in the proxy (at most 64) and Pump sends it later, so a flood never breaks the channel and commands keep room. TODO: warm frames for the zoom cover in the process.
  - [x] Step 4: focus and the desktop transition. Haribol calls AllowSetForegroundWindow for the worker on open. For a switch the proxy sends `transition-begin` and waits (fade time + 1.2 s) for `transition-ready` with the cover windows; Haribol then checks the window stack itself (`FindStackAnchor` with the worker PID) for every placement and raises the cover after a focus change (`RepairStack`). A refused or late cover is revealed at once and the switch stops, as with the local overview. Warm thumbnails for the zoom cover come with step 3. Not checked on the real desktop yet.
  - [x] Step 5: setting `OverviewInSeparateProcess` (needs `UseOverviewV2`), off by default, reload to apply. The plugin starts the worker after startup and gives it the overview only when it reports ready (`OverviewRuntime.UseHost`, only while the overview is closed). When the worker does not start in 10 s or breaks, the local overview takes over again. Until step 4 the proxy has no transition methods, so a switch from the process overview runs without a transition. Not checked on the real desktop yet.
  - [ ] Connect asynchronous command replies, trusted sending-monitor context, thumbnail permissions and native transition barriers to the main engine. The prototype explicitly refuses engine actions and is not enabled in the plugin. A parent-stalled close is tested; a fully stalled renderer and production input ownership are not yet tested.

## 4. Reveal the destination without fading through black

- [ ] Stretch the cached destination map to fill the monitor. When the target desk is ready, briefly blur or dissolve the map into the actual desktop. Use the desk color as a fallback and blend brightness without a black frame. Respect reduced motion and leave no cover on timeout.
- [ ] Try disabling native DWM transitions per window on test windows only. Restore the original values and measure the result. Do not change global Windows settings or assume an app's own animations stop.

## Follow-up

- [ ] Define shared decoration requests for focus outlines, shadows and guides. Keep native drawing and window tracking behind an OS adapter. Test cost, input pass-through and window cleanup before adding effects to every window.
- [ ] Optional UI Access build, so Haribol can also move the DWM ghost of a window that does not respond. The details and conditions are in [`PLAN-7`](SYNTHETIC_WORKSPACES_PLAN.md#plan-7).
- [ ] Add app and class rules for placement, resize, hide method, previews and native transitions after collecting failure reasons. Keep safe defaults.

Measure input response, first visible transition frame, target apply, time to reveal and background queue delay separately. Aim for a response within one frame and ordinary target placement within 100 ms before animation. These are targets, not verified performance. Do not restart the working app for automated tests.
