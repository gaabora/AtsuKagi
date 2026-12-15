# Synthetic Workspaces: Recovery and asynchronous placement

The Dec 15 log shows a 165 s overview open, a resize followed by a failed native apply, and 11 stack repairs that took 421 to 1829 ms. The startup transaction took 1093 ms. Discovery and planning cost more than native apply. The log does not identify which WebView call caused the long open.

## 1. Make startup and failures safe

- ✅ Keep live window rectangles at startup. Read saved assignments and layouts, but do not replay old rectangles or tile frames during startup. Checked with saved rectangles and tiles that differ from live test windows.
- ✅ Use the frame read after a maximized window returns to normal for the second resize check. Keep PID, owner, and exact final-frame checks. Checked with a fake native backend.
- ✅ Hide the overview and release its transition and input state if placement stops the engine. A recoverable refusal still keeps the draft open. Checked with a fake host.
- [ ] Remove synchronous renderer waits from opening. Time WebView creation, pre-show work, native show and first paint separately. Simulate a renderer that never replies.

## 2. Queue only the latest window changes

- [ ] Render drag and resize from local view state. Give edits a revision and a window identity. Send them without waiting for native moves.
- [ ] After about 2 s without an edit, queue changed frames. On exit or desk selection, put the target desk first and apply behind the overview. Run other desks in bounded background batches after reveal. Supersede obsolete edits. Verify a concurrent edit and a closed or reused window.
- [ ] Plan from the event cache and the affected workspace groups. Recheck each target before writing, and verify exact results without a full scan on each switch. Rebuild the cache on lost events or recovery.
- [ ] Keep a failed window result separate from the rest of the batch. Report its operation, reason and duration. Stop only when cover or window state is unsafe. Do not retry an uncertain native write.

## 3. Separate the overview from native placement

- [ ] Keep a warm WebView in an independent process. Close and release its input and topmost windows even if the placement worker does not answer. Test a stalled worker, a stalled renderer and cleanup on exit. Keep the existing host until this path passes.

## 4. Reveal the destination without fading through black

- [ ] Stretch the cached destination map to fill the monitor. When the target desk is ready, briefly blur or dissolve the map into the actual desktop. Use the desk color as a fallback and blend brightness without a black frame. Respect reduced motion and leave no cover on timeout.
- [ ] Try disabling native DWM transitions per window on test windows only. Restore the original values and measure the result. Do not change global Windows settings or assume an app's own animations stop.

## Follow-up

- [ ] Define shared decoration requests for focus outlines, shadows and guides. Keep native drawing and window tracking behind an OS adapter. Test cost, input pass-through and window cleanup before adding effects to every window.
- [ ] Add app and class rules for placement, resize, hide method, previews and native transitions after collecting failure reasons. Keep safe defaults.

Measure input response, first visible transition frame, target apply, time to reveal and background queue delay separately. Aim for a response within one frame and ordinary target placement within 100 ms before animation. These are targets, not verified performance. Do not restart the working app for automated tests.
