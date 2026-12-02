# Workspace Overview Frontend

## Purpose

- Own the separate Synthetic Workspaces overview page.

## Ownership

- `overview.html` owns the document, security policy, and Svelte mount point.
- `OverviewShell.svelte` owns the nine fixed grid cells and the Control Center with shared KoMandir buttons.
- `overview-shell.css` owns full-cell screen maps, window cards, outlines, and the drag image.
- `overview-controller.js` owns the slot previews, local selection, pointer drag state, typed host requests, and revision-safe replies.
- `overview-entry.js` mounts the shell before starting the controller. See `OVERVIEW_BUILD.md` for the local build and dependency pins.
- `overview.js` and `overview.css` are generated WebView assets. Change their sources, then rebuild these two files together.

## Local Contracts

- Use the slot colors and accessible direction names from `SYNTHETIC_WORKSPACES_OVERVIEW.md`. Do not draw direction badges. Use labeled KoMandir icon buttons for the obvious Control Center commands.
- A native projection has `previewMonitor` with its full screen bounds. Map only windows that intersect that screen into the full cell. Clip windows at the cell edges. Pointer and keyboard selection use the same visible windows. Do not show miniature monitor boxes or labels.
- Fill the viewport with exactly three equal rows and three equal columns. Do not place controls or spacing outside the grid. The focusable Control Center has Close, status, hints, and Journal controls. It is not a ninth workspace.
- The Control Center has a collapsed App thumbnails panel when the view has an identified app. List one choice per opaque app ID. Apply Off, On resize, or visible-only slow refresh through the typed `SetWorkspaceThumbnailMode` command and existing busy checks. Do not expose paths or native IDs.
- Native input owns keyboard actions. JavaScript receives actions from the host and must not dispatch the same key a second time.
- Enter and Escape remain available. The host supplies additional confirm and back keys, with E and Q as defaults.
- Enter on a nonempty workspace enters window selection. Enter on a window switches and focuses it; an empty workspace switches directly.
- A click on a workspace opens it, empty or not. A click on a window opens that window. Keep the keyboard focus outline separate from the last-active window outline. Put the window title above its center icon.
- Keep drag state local until one valid same- or cross-workspace drop in this view. Project the release point and grab offset into full monitor coordinates. Preserve the native frame size, clamp the position to the work area, and show guides for the nearest valid snap. Only place cards marked `canPlace`. Prevent browser image drag.
- Keep the presentation of a dropped card at the proposed position until the host replies. Hide its matching card while the drag image is visible. Transfer to the latest confirmed card without a blank frame. Animate a correction or a rejected drop back to the confirmed card, except with reduced motion. Do not write an optimistic assignment into the model. Remove the drag image if the window or overview session disappears.
- Window mutations require an explicit `switchingEnabled` value of `true` or `1`. A missing, false, or zero value blocks drag, focus, and workspace-switch requests, including commands already being selected when a stopped-state push arrives. Keep view-only selection, Back, and Close available. Show the stopped-state reason before an older command error.
- `WorkspaceOverview.receiveActivity({sequence, busy, phase, attempt, switchingEnabled})` carries live engine status outside workspace state and both revisions. Require known activity, both switching capabilities, and idle status before window actions. Allow one local action request at a time and show a short wait reason. Keep an existing drag during temporary busy updates. If the engine is still busy at release, show the reason and do not queue the drop. Accept valid older activity as a no-op; an idle update must not override a stopped workspace snapshot.
- Activity updates change only controls, window action attributes, and the visible status. They do not replace the grid, append a journal row, clear a real error, or change either revision. Cancelling an existing user drag may record its reason.
- Never send an HWND, raw executable path, arbitrary action string, or script text to the host.
- Ignore older model revisions. Rejections leave confirmed assignments unchanged.
- `modelRevision` orders full display snapshots. Commands use `commandRevision` in `basedOnRevision`; this revision changes only for the open session, switching capability, slot mapping, or live window identity, source workspace, and support status. At drop, use the latest revision only if the session, exact window and source slot, and destination under the pointer still match.
- Require both revision fields in host snapshots. Clear an old local command error when the user makes a new view selection; keep current host warnings visible.
- Keep the Journal collapsed by default and outside workspace model state. It holds at most 300 combined local and host rows and survives Hide/Show. Record only overview action inputs, local selections, sent commands, confirmed host results, and drag start/drop/cancel reasons. Never record passive keys or each pointer move.
- `WorkspaceOverview.receiveDiagnostics(snapshot)` updates only the Journal. Merge host rows by sequence, map host time through `nowMs`, and keep the last seen host sequence after Clear view so old rows do not return. Journal changes must not change either revision or take focus.
- `WorkspaceOverview.receiveThumbnail(frame)` accepts only a capped JPEG data URI or a clear for the current open session, runtime record ID, and generation. Apply it in place behind the icon and title without a grid rebuild, focus change, revision change, or Journal entry. Drag ghosts copy the current image; an Off mode, image clear, or hidden session also removes their image.
- Copy and Clear view are local user actions, not host commands. Copy uses the clipboard API or a user-gesture fallback and restores focus. Preserve Journal scroll while the user reads older rows. Confirm on a focused overview button activates that button, including Journal controls, rather than a workspace command.
- Combine view updates into one animation frame. Keep the Svelte slot nodes and Control Center controls mounted. Rebuild a preview only when its display data changes and never during an active pointer gesture. Update local selection in place. Combine Journal text updates with one 50 ms timer. Neither timer delays command dispatch. `getRenderStats()` returns detached render counts and times; slow frames can add a local timing row without scheduling another grid render.
- Treat window titles and application metadata as text, not HTML.
- Ship only `overview.html`, `overview.css`, and `overview.js` as compiled app resources. Do not include source files or build tools in the WebView asset allowlist.

## Work Guidance

- Use Svelte and the pinned local karatala-ts packages for shared controls. The shipped overview uses no network, remote assets, or developer server.
- Run `bun run build` from this folder to regenerate the two overview assets with the local toolchain. See `OVERVIEW_BUILD.md` for setup.
- Keep labels short and readable, including warnings and keyboard hints.

## Verification

- `tests/SyntheticWorkspacesOverviewUiTests.js` checks portable UI navigation, preview geometry, typed requests, revision handling, and bounded Journal updates with fake DOM and clipboard objects, without starting the user's application.

## Child DOX Index

- No child DOX files.
