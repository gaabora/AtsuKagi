# Workspace Overview Frontend

## Purpose

- Own the separate Synthetic Workspaces overview page.

## Ownership

- `overview.html` owns the nine-cell page shell and visible controls.
- `overview.css` owns equal grid cells, monitor previews, window rectangles, and non-color state markers.
- `overview.js` owns local selection, pointer drag state, typed host requests, and revision-safe replies.

## Local Contracts

- Use the slot badges and colors from `SYNTHETIC_WORKSPACES_OVERVIEW.md`.
- Keep the center as a focusable Control Center placeholder, not a ninth workspace.
- Native input owns keyboard actions. JavaScript receives actions from the host and must not dispatch the same key a second time.
- Enter and Escape remain available. The host supplies additional confirm and back keys, with E and Q as defaults.
- Enter on a nonempty workspace enters window selection. Enter on a window switches and focuses it; an empty workspace switches directly.
- Pointer and keyboard activation use the same typed host commands.
- Keep drag state local until one valid cross-workspace drop. Resolve state from the host after each accepted or rejected command.
- Window mutations require an explicit `switchingEnabled` value of `true` or `1`. A missing, false, or zero value blocks drag, focus, and workspace-switch requests, including commands already being selected when a stopped-state push arrives. Keep view-only selection, Back, and Close available. Show the stopped-state reason before an older command error.
- `WorkspaceOverview.receiveActivity({sequence, busy, phase, attempt, switchingEnabled})` carries live engine status outside workspace state and both revisions. Require known activity, both switching capabilities, and idle status before window actions. Unknown, busy, or disabled activity blocks new requests and cancels an active drag without queuing or rebasing it. Accept valid older activity as a no-op; an idle update must not override a stopped workspace snapshot.
- Activity updates change only controls, window action attributes, and the visible status. They do not replace the grid, append a journal row, clear a real error, or change either revision. Cancelling an existing user drag may record its reason.
- Never send an HWND, raw executable path, arbitrary action string, or script text to the host.
- Ignore older model revisions. A rejected request may undo only its own local pending change.
- `modelRevision` orders full display snapshots. Commands use `commandRevision` in `basedOnRevision`; this revision changes only for the open session, switching capability, slot mapping, or live window identity, source workspace, and support status. Titles, preview geometry, focus markers, and messages do not invalidate commands. A drag keeps its starting command revision.
- Require both revision fields in host snapshots. Clear an old local command error when the user makes a new view selection; keep current host warnings visible.
- Keep the visible Journal outside workspace model state. It holds at most 300 combined local and host rows and survives Hide/Show. Record only overview action inputs, local selections, sent commands, confirmed host results, and drag start/drop/cancel reasons. Never record passive keys or each pointer move.
- `WorkspaceOverview.receiveDiagnostics(snapshot)` updates only the Journal. Merge host rows by sequence, map host time through `nowMs`, and keep the last seen host sequence after Clear view so old rows do not return. Journal changes must not change either revision or take focus.
- Copy and Clear view are local user actions, not host commands. Copy uses the clipboard API or a user-gesture fallback and restores focus. Preserve Journal scroll while the user reads older rows. Confirm on a focused overview button activates that button, including Journal controls, rather than a workspace command.
- Combine view updates into one animation frame. Rebuild grid nodes only after monitor, workspace display, or pending move data changes; update local selection in place. Combine Journal text updates with one 50 ms timer. Neither timer delays command dispatch. `getRenderStats()` returns detached render counts and times; slow frames can add a local timing row without scheduling another grid render.
- Treat window titles and application metadata as text, not HTML.
- Keep all frontend files in compiled-build resources.

## Work Guidance

- Use local assets only. Do not add frontend packages for this small page.
- Keep labels short and readable, including warnings and keyboard hints.

## Verification

- `tests/SyntheticWorkspacesOverviewUiTests.js` checks portable UI navigation, preview geometry, typed requests, revision handling, and bounded Journal updates with fake DOM and clipboard objects, without starting the user's application.

## Child DOX Index

- No child DOX files.
