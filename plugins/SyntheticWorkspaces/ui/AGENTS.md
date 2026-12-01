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
- Never send an HWND, raw executable path, arbitrary action string, or script text to the host.
- Ignore older model revisions. A rejected request may undo only its own local pending change.
- `modelRevision` orders full display snapshots. Commands use `commandRevision` in `basedOnRevision`; this revision changes only for the open session, switching capability, slot mapping, or live window identity, source workspace, and support status. Titles, preview geometry, focus markers, and messages do not invalidate commands. A drag keeps its starting command revision.
- Require both revision fields in host snapshots. Clear an old local command error when the user makes a new view selection; keep current host warnings visible.
- Treat window titles and application metadata as text, not HTML.
- Keep all frontend files in compiled-build resources.

## Work Guidance

- Use local assets only. Do not add frontend packages for this small page.
- Keep labels short and readable, including warnings and keyboard hints.

## Verification

- `tests/SyntheticWorkspacesOverviewUiTests.js` checks portable UI navigation, preview geometry, typed requests, and revision handling without starting the user's application.

## Child DOX Index

- No child DOX files.
