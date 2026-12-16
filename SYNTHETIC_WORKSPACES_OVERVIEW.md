# Synthetic Workspaces Overview Specification

<a id="overview-1"></a>
## OVERVIEW-1: Ownership

This document is the only source of truth for:

- The 3 by 3 overview WebView.
- Workspace and window presentation.
- Overview navigation and pointer interaction.
- Workspace and window settings.
- Control Center, quick launch, widgets, and search.
- One-Hand Control.
- The overview WebView bridge and revision rules.

Input ownership and context timing are defined in [`SYNTHETIC_WORKSPACES_INPUT.md`](SYNTHETIC_WORKSPACES_INPUT.md). Workspace state and persistence are defined in [`SYNTHETIC_WORKSPACES_STATE.md`](SYNTHETIC_WORKSPACES_STATE.md).

<a id="overview-2"></a>
## OVERVIEW-2: Overview decisions

This table is the only place that tracks overview decision status.

| ID | Status | MVP blocker | Decision or recommended result |
|---|---|---|---|
| `UI-D01` | Chosen | Yes | By default open only on the pointer monitor. The all-monitor option opens a separate overview on each screen. Never show a combined map. |
| `UI-D02` | Chosen | No | Use the [other-monitor display rule](#overview-2-other-monitors). |
| `UI-D03` | Chosen | Yes | Use colored window rectangles for the first overview, not live thumbnails. |
| `UI-D04` | Chosen | Yes | Use the fixed [slot-to-arrow mapping](#overview-2-direction). Each arrow is both the slot badge and its default name. |
| `UI-D05` | Chosen | Yes | Use the initial colors from the same [slot mapping](#overview-2-direction). |
| `UI-D06` | Chosen | No | Ship `none` and one predictable lightness-step same-app color preset. |
| `UI-D07` | Chosen | No | Custom icons accept `.ico`, `.png`, or an icon extracted from a selected executable. |
| `UI-D08` | Open | No | Confirm the first Control Center providers and the clock/date plus current-workspace widgets. |
| `UI-D09` | Chosen | No | `One-Hand Control` is the user name and internal name. |
| `UI-D10` | Open | No | Approve one key-to-action map for each One-Hand router context in [`OVERVIEW-8`](#overview-8). Safe means that one key cannot run two actions in the same context and destructive actions use confirmation. |

<a id="overview-2-other-monitors"></a>
### Other monitors

In pointer-monitor mode, other monitors keep showing the active workspace. `DimOtherMonitorsInOverview` controls their dim layer and is enabled by default. `OverviewOnAllMonitors` is off by default. If enabled, each monitor gets a separate grid with no dim layer. Views share one overview session and close together. Only the pointer view initially takes focus. Keys go to the focused view.

<a id="overview-2-direction"></a>
### Direction badges, default names, and colors

This table is the only slot-to-arrow and default-color mapping:

| Slot | Arrow | Direction label | Initial color |
|---|---|---|---|
| `n` | ⬆️ | Top | `#49A84A` |
| `ne` | ↗️ | Top Right | `#8DA63E` |
| `e` | ➡️ | Right | `#D48A33` |
| `se` | ↘️ | Bottom Right | `#D25B42` |
| `s` | ⬇️ | Bottom | `#C84C61` |
| `sw` | ↙️ | Bottom Left | `#8556B4` |
| `w` | ⬅️ | Left | `#3D70C4` |
| `nw` | ↖️ | Top Left | `#3F97A2` |

Display rules:

- In settings, the arrow is the fixed direction badge and the default name. A custom name appears next to the badge.
- In the overview grid, show custom names only. Do not draw the direction arrows or their backgrounds.
- Use the direction label for the tooltip and accessible label.
- The colors may be tuned later without changing the slot-to-arrow mapping.

<a id="overview-3"></a>
## OVERVIEW-3: Host, grid, and focus lifecycle

### Host and grid

- Use a separate borderless `WebViewGui`, not the settings WebView.
- Open each view at its own monitor's full bounds according to `UI-D01`.
- Use a full-screen CSS Grid with three equal columns and three equal rows. Do not put margins, gaps, controls, or the Journal around it.
- Put the Close action, status, key hints, and Journal in the middle Control Center cell. Use icon buttons with accessible labels and tooltips for Close, Copy, and Clear view.
- Give each workspace cell stable `data-slot` and `data-workspace-id` values.
- Each workspace cell is a full map of the view's monitor. Draw only windows that intersect this monitor. Clip a window at the cell edges if it spans two screens. Do not draw smaller monitor boxes or labels.
- Use Pointer Events for mouse and touch interaction and support keyboard focus.
- Add every frontend asset to compiled-build resources.

### Focus lifecycle

- Capture the current foreground managed window before activating the overview.
- Exclude overview, cover, and other Haribol! shell windows from workspace focus history and inactive-window activation policy.
- Opening the overview does not change `activeWorkspaceId`.
- Choosing a window closes the overview and makes workspace switch plus focus one state transaction.
- Closing without a choice or pending draft is not a workspace switch. Try to return focus to the captured window if it is still eligible on the active workspace. Otherwise use the safe focus order from [`STATE-6`](SYNTHETIC_WORKSPACES_STATE.md#state-6).
- Keep another application's foreground. If focus cannot be safely returned or Windows refuses the request, close the overview and keep switching enabled. Do not scan the desktop, reorder windows, or save a layout just to return focus. A workspace choice or pending draft still uses the guarded apply path.
- Remove every overview input context even when close or focus restore fails.
- Opening keys cannot navigate the overview until the transition guard in [`INPUT-5`](SYNTHETIC_WORKSPACES_INPUT.md#input-5) clears.

<a id="overview-4"></a>
## OVERVIEW-4: Workspace and window display

### Workspace cell

Each workspace cell shows:

- A custom workspace name when set. Use the direction name in the accessible label when no custom name is set.
- Resolved workspace color.
- Window count in the accessible label.
- Active-workspace state.
- Urgent or unsupported-window marker when needed.
- Window rectangles at the scale of the full cell.

The active workspace has an Active label. Use compact spacing and background fills, with no decorative borders. Keep a keyboard focus outline.

### Window rectangle

Each rectangle shows as space allows:

- Solid resolved base color.
- App icon.
- Display title.
- App name in the tooltip.
- Same-app instance marker such as `2/3`.
- Ambiguous or unsupported marker.

Visual states:

- The real active window has an Active label.
- The last-active window in each inactive workspace has a Last used label.
- Other windows may be dimmed but stay readable.
- Color is never the only active, warning, or error signal.

<a id="overview-5"></a>
## OVERVIEW-5: MVP interaction

### Workspace and window selection

- Overview focus starts on the active workspace.
- `W`, `A`, `S`, and `D` move between the 3 by 3 cells.
- `Enter` on a nonempty workspace enters its window-selection level. On an empty workspace it switches directly.
- Inside a workspace, direction keys choose the nearest window in that direction by rectangle-center geometry.
- `Enter` on a window switches to its workspace and focuses it.
- `Escape` goes back one level and then closes the overview.
- Keep `Enter` and `Escape` available. `OverviewConfirmKeys` and `OverviewBackKeys` add comma-separated single keys, with physical `E` and `Q` as defaults. Empty values remove only the extra keys. Reject overlaps between confirm, back, and WASD navigation.
- Extra keys act only while the overview has foreground focus. The global CapsLock overview toggle remains available when focus is elsewhere.
- Clicking a workspace opens that workspace, empty or not. Clicking a window opens its workspace and focuses that window. Close is in the Control Center. Keyboard navigation keeps both selection levels.
- Search and configuration keys are not active in the MVP.

### Basic window movement

- A normal window can be dragged within its workspace cell or to another cell in the same overview view.
- The UI keeps drag state local until a valid drop.
- Use the release point, original grab offset, and snap guides to pick the destination rectangle. A valid drop sends one host command with the workspace, monitor, and physical frame rectangle.
- The host persists the move only under the identity rules in [`STATE-9`](SYNTHETIC_WORKSPACES_STATE.md#state-9).
- An ambiguous or session-only window may move for the current session without guessed persistent identity.
- Keep one pending card at the drop point while it waits. In the old overview, a drop requests an immediate move. In v2, it changes only the [shared draft](#overview-13). A rejected drop returns the visual to the last accepted preview and shows the reason.
- A stopped engine leaves the overview available for viewing and closing, but disables drag, focus, and workspace switching. The host enforces the same rule before expensive reads. Send an explicit switching capability in every overview snapshot.
- Opening uses the event-driven window cache. Before a mutating command, settle captured window events and then compare its command revision. Use the first guarded scan for both selection validation and planning. A move must still refer to the same runtime window and source workspace after this scan. Keep the separate read-back and bounded repair.
- Positional drops move windows without resizing them. Tiled drops are separate work in [`OVERVIEW-6`](#overview-6).

### Main application settings

- Show the Synthetic Workspaces settings page only while the plugin is enabled. Hide disabled plugin pages, navigation items, and search results. The common Plugins page remains available to enable them.
- Keep the enabled plugin's page available while it starts or after startup fails. Reading this page must not start window services or load disabled-plugin state.
- Show the current plugin state and a safe failure message. Use a loading state and the current startup step until registration finishes, not a false stopped state. Keep technical details in Logs.
- Show each distinct explanation once, even when status, error, and disabled-action reason contain the same text. Preserve a separate action error or read-only explanation when it differs.
- Refresh an open settings window after startup and when it is opened again. Keep the selected page, drafts, focus, and scroll position unless that page was disabled; then show Plugins.
- Automatic debug settings open after plugin startup and hotkey binding, not during workspace restoration.
- A saved disable takes effect after reload. Hide its settings page at once, but keep central recovery and its tray command available while the engine is still running.
- Show eight rows in fixed direction order. Each row edits the stable workspace ID's custom name and color and can reset these two fields. An empty value uses the current slot default.
- Keep the existing CapsLock input, switch timing, extra confirm/back keys, and other-monitor dim settings on this page. Add a switch for pointer-only or all-monitor overview, applied on the next open without rebinding hotkeys.
- Open overview and Restore all windows run only after a button click and through central action dispatch. Disable unavailable actions and show the reason.
- Defer these actions until the settings WebView callback returns, then send the actual result by request ID. A queue acknowledgement is not a successful action. Closing settings cancels work that has not started and prevents replies from updating a replacement settings window.
- Save name and color with the complete current state. Preserve assignments, profiles, geometry, layouts, focus history, and slot mapping. Publish the appearance only after a successful write.
- A failed appearance write keeps queued committed geometry available for a later save. An invalid state file blocks appearance edits without replacing that file.
- This page does not implement slot swapping, layout templates, window rules, or inactive-window handling modes. Overview toolbars and their keyboard commands stay outside the MVP.

<a id="overview-6"></a>
## OVERVIEW-6: Later drag, snap, and settings

This section is outside the current MVP.

### Workspace settings

Later keyboard commands must:

- Use one approved key to open settings for the selected workspace or window.
- Use one approved key to enter window move mode.
- Avoid navigation and command conflicts inside one router context.

Each workspace cell receives a toolbar on hover or keyboard focus:

- Dedicated drag handle for slot swapping.
- Edit custom name and color.
- Choose a layout.
- Reset name, color, and layout to current slot defaults.

Dragging a workspace starts only from its handle. A valid slot drop swaps the complete workspace identity according to decision `ST-D03` in [`STATE-2`](SYNTHETIC_WORKSPACES_STATE.md#state-2).

### Window movement and snap

- Dragging inside one workspace cell moves or resizes a freeform rectangle or chooses a template slot.
- Show candidate snap zones before drop.
- Apply one valid drop as one host transaction.
- A profiled window persists through its unique profile.
- Create an automatic profile only for a unique stable candidate.
- Show a session-only warning instead of saving a guessed assignment.

### Window settings

Window quick settings include:

- Display-only custom title that never changes the real application title.
- Display-title format using safe known fields.
- Custom icon with app-icon fallback.
- Solid base color.
- Same-app color preset.
- Advanced identity rule.
- Reset visual overrides.

### Color picker

- Reuse existing local color-picker behavior when useful.
- Show the selected color as a large blurred preview.
- Keep the exact hex value visible and editable.
- Keep text readable over light and dark colors.
- Save only a valid selected color.

<a id="overview-7"></a>
## OVERVIEW-7: Control Center

### Base controls

The middle cell is focusable and clearly named Control Center. It shows the Close action, status, key hints, and Journal. It does not yet have search, launch, pin, or widget behavior.

### Later full Control Center

The collapsed middle cell may show:

- Search field.
- Current time and date.
- Active workspace name.
- Small list of pinned actions or launches.

Selecting it may expand the Control Center over the overview while keeping a clear Back action.

First planned search providers:

- Registered Haribol! actions.
- Workspace names and direction badges.
- Open managed windows.
- Manually saved quick-launch entries.

Users can enable or disable each provider.

Search results carry typed IDs. JavaScript never sends an arbitrary action or shell command string for execution.

### Quick-launch entries

A saved entry contains:

- Stable ID.
- Display name.
- Executable path.
- Separate argument array.
- Optional working directory.
- Optional icon.

The UI supports create, edit, delete, pin, unpin, and run. A host-side validator checks a record before save and again before launch. Deleting an entry removes stale pins.

The platform launcher accepts only a validated saved record, passes the executable separately where possible, and does not use a command shell. The Windows backend serializes the argument array with CreateProcess-compatible rules for spaces, empty values, embedded quotes, and trailing backslashes. Launch paths and arguments stay local and are absent from normal diagnostics.

Built-in widgets are clock/date and current-workspace status. Do not design a public widget API before a real third widget needs it.

<a id="overview-8"></a>
## OVERVIEW-8: One-Hand Control

This section is outside the current MVP.

The source keyboard shape is:

```text
Q W E R T
A S D F G
Z X C V B
```

The old notes suggest actions such as Quit, Window, Run, Top or Tile, App, Space, Drag, Find, Grid, Overlap, and Color. These labels are ideas, not an approved safe binding map.

Required behavior:

- Render a small keyboard overlay inside the overview.
- Show only actions valid for the current focus level.
- Make each shown key clickable.
- Highlight held physical keys.
- Read labels and actions from the active input-router mappings.
- Hide or dim actions that cannot run for the selected item.
- Show a short description on hover or focus.
- Keep destructive actions clearly separate and use existing confirmation rules.

The overlay follows real router contexts: `overview-space`, `overview-window`, `overview-move`, `overview-settings`, and `overview-search`. It must not keep a second action map.

<a id="overview-9"></a>
## OVERVIEW-9: WebView bridge

### MVP commands

- `GetWorkspaceOverviewState`
- `SwitchWorkspace`
- `FocusWorkspaceWindow`
- `MoveWorkspaceWindow`
- `CloseWorkspaceOverview`

### Later commands

- `SwapWorkspaceSlots`
- `UpdateWorkspace`
- `CreateWindowProfile`
- `UpdateWindowProfile`
- `DeleteWindowProfile`
- `UpdateAppVisualRule`
- `CreateQuickLaunchEntry`
- `UpdateQuickLaunchEntry`
- `DeleteQuickLaunchEntry`
- `SearchControlCenter`
- `RunControlCenterResult`

Final names follow existing bridge style.

Bridge rules:

- Use JSON for structured input and output.
- Include a monotonic `modelRevision` in every full state and pushed update.
- Include a separate monotonic `commandRevision` for session, open/enabled state, slot mapping, and live preview-window identity and workspace assignment. Window titles, preview geometry, focus markers, appearance, messages, and model publication alone must not change this revision.
- Send live activity through a separate sequence with `busy`, `phase`, `attempt`, and `switchingEnabled`. It does not change either revision. Combine host activity sends with a 10 ms timer and send queued final state before idle activity.
- Give each mutation a unique `requestId` and `basedOnRevision` from `commandRevision`, not from the display revision. At drop, use the latest revision only if the overview session, window identity and source slot, and the workspace at the actual release point still match the displayed targets.
- Return the same request ID and the resulting revision in success or error.
- Reject a stale mutation when it could overwrite newer host state.
- JavaScript ignores older revisions and applies only confirmed assignments.
- Validate every slot ID, workspace ID, runtime record ID, profile ID, app-rule ID, quick-launch ID, and typed search result ID on the host.
- Never trust an HWND from JavaScript. Resolve a runtime record against the current cache.
- Return structured success or error data.
- Throttle event pushes and combine repeated geometry updates.
- Do not expose raw file execution or arbitrary action strings to WebView messages.

<a id="overview-10"></a>
## OVERVIEW-10: UI state and failure rules

- The host is the source of truth after every accepted or rejected mutation.
- UI drag and settings state stays local until a command is accepted.
- A failed command leaves confirmed assignments unchanged and shows the error linked to its `requestId`.
- A stale reply cannot undo a newer accepted change.
- A new view selection clears the old local command error, but keeps any current host warning.
- A failed WebView command does not change persisted state.
- Opening or closing the overview cannot change the active application unexpectedly.
- Overview close always removes its router contexts.
- Show a short wait reason while updating workspaces or waiting for the current command. Move, Focus, and Switch need a current state capability, a known live capability, and idle activity. Temporary busy updates keep an active drag. A drop while still busy shows an error and does not queue a command. View selection remains available.
- Combine repeated view updates into one animation frame. Keep grid nodes when only selection or availability changes. Combine Journal text updates with one 50 ms timer. These timers must not delay commands or replace native verification.
- Opening and closing overview must not rebuild all app hotkeys or all settings. Update only overview context and affected native bindings, with consumed key-up and pending native-down guards intact. Keep an enabled CapsLock backend and session running.
- Keep background repairs and full model or journal output outside mutation command and reply construction. Process required native events at the existing barriers. Resume combined output after the reply exists, and prevent nested state projection.

### Action journal

- Show a Journal in the Control Center, collapsed by default, with Copy and Clear view controls and a scroll area. Keep at most 300 rows and preserve manual scroll position.
- Record only action-related input: overview navigation, selection, buttons, and drag start, drop, or cancellation. Do not record ordinary typing, pointer movement, or unrelated controls.
- Distinguish local selection, sent requests, confirmed results, rejection, retry, and rollback. Show the request and transaction IDs, safe window identity, source and destination workspace, actual final assignment, and phase and total durations. Show unknown time as unknown.
- Split explicit action timings into native refresh, cache update, identity, plan, read-back, saving, overview projection, WebView setup, and input configuration. Keep frontend render counts and elapsed render time separate from total command time.
- Retain the host journal and local view history across overview hide and reopen. Clear view hides earlier rows without clearing the main application log. No diagnostic data belongs in the saved workspace file.
- Use a separate diagnostic sequence and delivery channel. Journal updates must not change either state revision, replace the workspace grid, or take focus.
- Keep host records in bounded memory, with an injected monotonic clock. Forward batches to the existing application log. Errors in diagnostics must not change the result of a workspace command.
- Also write safe host records to a new `logs/synthetic-workspaces-<UTC date-time>-<session>.jsonl` file beside the active config for each run with the plugin enabled. Keep earlier files. File output works without settings or overview, is separate from the memory limit and app debug level, and includes startup, shutdown, UTC milliseconds, sequence, and elapsed time. Queue output for timer batches; retry a busy file without a dialog. Normal exit makes a final write attempt; forced termination or an unavailable disk can lose pending records.
- Include asynchronous state/input delivery failures. A receiver acknowledgement confirms only delivery, not a completed workspace action. Do not retry failed delivery from its own diagnostic record.
- Do not include window titles, HWNDs, PIDs, file paths, full native snapshots, or arbitrary payloads in host records. Use runtime IDs and app names. Render all diagnostic text as text, not HTML.

<a id="overview-11"></a>
## OVERVIEW-11: Full-screen overview refresh

The optional v2 grid includes outline settings, freeform placement, and optional tile layouts. Window thumbnails use the local capture helper when available. Keep the host lifecycle, keyboard ownership, typed requests, and failure rules above. See [`PLAN-10`](SYNTHETIC_WORKSPACES_PLAN.md#plan-10) for progress.

### Grid and shared UI

- Use each monitor's full bounds, including the taskbar area, in the chosen [monitor mode](#overview-2-other-monitors). Opening a view does not change the active workspace. Follow the [grid and view rules](#overview-3).
- Fill the eight workspace cells with their resolved workspace colors. A cell maps only its own monitor, with window positions and sizes at about one third per axis.
- Use one copy of Svelte 5 and pin the shared `karatala-ts` checkout used by nearby apps. Use `@karatala/ui-komandir` controls and the KoMandir theme in the Control Center. Keep workspace geometry, placement, and request rules local to Haribol!. Ship `overview.html`, `overview.js`, and `overview.css` under the existing asset allowlist and content security policy. The production overview needs no network or developer server.
- Keep keyboard focus, active-state labels for assistive tools, and safe stopped-state messages. Do not use color as the only signal. Keep the input router as the only owner of overview keyboard commands.

### Windows and image delivery

- Fill the whole window rectangle with the captured window image. Show its title over the image and center the app icon in the rectangle. Use the same title and icon on a solid fallback when the image is not available.
- Downscale captures to the preview scale, at most about one third of the original width and height, and keep only compressed images in a bounded memory cache. Do not write images to disk, log them, or send them over the network. Test capture on sample windows first; do not capture protected content or wait on a non-responsive window. A closed or replaced window cannot inherit an old image.
- Set the refresh policy for an app in the Control Center, not by window title. The default is `On resize only`: take one initial image for a visible card, then one new image after its latest size has been stable for 350 ms. Keep the existing image while waiting. Compare width and height, not screen position. Closing the overview cancels capture, and reopening an unchanged card reuses its image. A size change made while closed is checked at the next visible preview. `Slow` adds one refresh every 30 seconds only while the preview is visible. `Off` stops capture and clears images for that app. A setting applies to all of its windows, but each window has its own image.
- Bundle verified warm references with the opening state, not image bytes. Queue that state before showing a warm WebView, but do not wait for the renderer. For a missing image, use a dark surface and a short fade when its first decoded frame arrives. Keep the old image until a replacement is ready. Replay missing frames in small timer batches after the grid opens. Send updates on a separate local channel with runtime IDs and a generation check. Patch only the affected window image; do not rebuild the grid or change command revisions. Bound both queued work and total image bytes.
- Outline the last-active window on each workspace, including the current one. Use the per-window override first, then an available explicit window border color, then a color from its app icon. If none are available, use a readable fallback. Set or reset the override in the Control Center. Persist it only for a unique window profile; otherwise keep it for this session.
- In v2, open **Control Center > Window outline** and choose a window from this monitor. Selection in this list does not focus or move a window. An accepted color edit updates open views without closing or applying the layout draft. Reset returns to the automatic color. Only the overview ring changes, not the native border.

### Drag, tiling, and motion

- Use Trellis as a reference for behavior only. Implement drag, tiling, and animation locally, with no Trellis code or dependency.
- Keep the full window rectangle, image, title, and centered icon under the pointer while dragging. Use a rounded 3 px colored outline on this drag image. Show the candidate placement in the destination before release.
- When snapping is enabled, align the visible frame to the nearest work-area edge or the extended edge of another movable window in the destination workspace and on the same monitor. Draw the chosen guides while dragging. Legacy snapping uses the WinDrag distances if available. V2 uses its own settings. Preserve window size and keep the rectangle inside the destination work area.
- Allow same-workspace and cross-workspace drops. With tiling off, show and commit the freeform rectangle relative to the target monitor. With tiling on for the destination workspace, show the tile target and affected order. A drop uses the destination's layout mode. Keep the previous freeform positions when tiling is turned off again. The initial template choice remains in [`STATE-7`](SYNTHETIC_WORKSPACES_STATE.md#state-7).
- Validate the session, source window, destination workspace and monitor, layout, and rectangle. In v2 the command on drop only stages the edit. The guarded native move happens when the user leaves the overview, not during the gesture.
- Animate visual positions without delaying commands or stealing pointer capture. Release the pointer on drop but keep the pending visual until the confirmed card can take its place in the same frame. Use short transform animations with a reduced-motion mode. Do not animate repeated unchanged data.

<a id="overview-12"></a>
## OVERVIEW-12: Optional TypeScript overview

- `OverviewInSeparateProcess` (test, off by default) runs the new overview in its own AutoHotkey process. The overview then closes on its own when Haribol does not answer in 1.5 s. When the process does not start or breaks, the local overview takes over. Haribol still captures the thumbnails and sends them to the process. The zoom cover has no warm thumbnails there yet.
- `UseOverviewV2` selects the new local page at app load. The old overview and the settings WebView keep their own JavaScript. The new page uses Bun for build and tests, with no server during use.
- Request a 48 px native icon for the new overview. Prefer the large fallback when this size is not available. Keep transparent PNG data in a bounded memory cache and preserve both alpha and legacy masks.
- Keep an open WebView and a small set of decoded previews in memory after hide. A new overview session still needs current state. Do not show a parked image until the host checks the live window, capture policy, protection, and exact generation. A clear packet revokes the image. Never store these images on disk.
- `OverviewResizeGesture` selects the right mouse button alone, with Alt, Ctrl, or Shift, or Off. It does not change desktop shortcuts outside the new view.
- A resize starts on a normal resizable window in a freeform cell. Drag the selected edge or corner while the other edges stay fixed. Keep preview motion inside the monitor work area. On release, `ResizeWorkspaceWindow` stages the proposed frame with the current preview frame, workspace, window and session IDs. The sending view supplies the trusted monitor work area. The gesture does not change the native window or its focus.
- Use short transform motion and a clear destination or resize outline. Do not import Trellis code or CSS. Respect reduced motion and leave confirmed placement unchanged until read-back succeeds.
- In v2, show the current or most recent eligible window on each workspace in the current monitor view. Use stack order when no eligible history remains. Draw the focus ring separately from keyboard selection. Center the icon and limit its display size to 40 CSS px. Scale it down further in small cards.
- Send the exit command immediately. The Windows host makes one opaque layer per monitor and verifies coverage before placement. Fade uses black. Zoom scales the current workspace into the grid on open and scales the selected workspace map out on exit. DirectComposition reveals the real desktop from the synthetic map, or from the workspace color if no map is ready. No desktop capture is used.
- After successful placement and cleanup, hide the overview and reveal the desktop with the same layers before waiting for the existing save. On refusal, reveal the unchanged overview and draft instead. The layer does not take input or focus.
- In the overview settings, set Cover or zoom and Reveal desktop independently from 0 to 500 ms in 10 ms steps. Both default to 150 ms. A duration of zero or disabled Windows animation skips the fade but keeps the opaque barrier. Log cover preparation and placement hold separately.
- V2 snapping is off by default. A separate setting controls snapping to nearby windows and the work area, with a threshold in desktop pixels. Keep the work-area limit active even when snapping is off. Do not change the old overview or WinDrag policy.
- Use `bun run dev` in `plugins/SyntheticWorkspaces/ui-v2` for a loopback-only browser preview. It serves the production view with test data and a mock of the typed bridge. It supports delays, refusal, and both monitors without any live desktop data or commands. The native package does not include that bridge.

<a id="overview-13"></a>
## OVERVIEW-13: Shared layout draft and apply on exit

- Share one in-memory v2 draft across all open views. A move or resize only updates cards. Keep each window's original native frame and source pin when it is edited again. Do not read the desktop, move windows, save the layout, or capture new previews for draft edits. A draft can display the same image at the proposed size.
- Selecting a workspace or window applies the draft and opens the selection. Closing with the button, the top-level Back key, or the overview toggle applies it to the current workspace without switching. Back still leaves the window-selection level first. The Control Center shows how many windows have draft edits.
- Keep the view and draft on a rejected apply while switching is still available. Hide after a successful apply. A forced close during suspend, stop, or recovery does not apply the draft. A stopped engine still lets the user close the view.
- Apply the chosen workspace's layout before revealing it. Assignments needed for safe cover placement are part of that transaction. Other physical positions and sizes wait until their workspace opens in the current app run. Confirm current identity and monitor before applying a delayed rectangle. Save its geometry only after verification. Do not move inactive windows in a background timer just to catch them up.
- The old overview and settings frontend keep their earlier behavior. Keep the existing WebView bridge.

<a id="overview-14"></a>
## OVERVIEW-14: Split tiles and floating cards

- `OverviewTilingEnabled` is a separate opt-in setting for v2. It is off by default and needs a reload. Use the gear in a workspace cell to select tiles or freeform for this monitor. This change stays in the draft. Enabling does not dock existing windows on its own.
- The gear also opens name and color settings. Saving or resetting appearance changes only that workspace and does not apply the layout draft. Back closes the popup without leaving the overview.
- An edge drop splits that tile, even if the workspace already has tiles on both sides. A center drop swaps two tiles in the same workspace. A card outside the tree can float at the center. Alt+drag leaves the card floating over the current layout. Use the existing right-drag gesture to resize a floating card.
- A plain move or resize that the UI sends without a tile tree, such as a maximized card or a drop outside the tiles, floats over the tiles of its source or destination workspace. Only a window that still has a tile must leave the tree first.
- A maximized card dropped on a tile is restored to normal and takes the tile. Dropped anywhere else, it stays maximized. Drag it to another workspace to keep it maximized, right-drag to stage a normal size, or use Restore window size in Window outline. A fullscreen root blocks new ordinary windows only on its monitor.
- Drag a divider to change the ratio of its two branches. Keep other splits and windows in place. Show a temporary placement cue and use transforms for affected cards. No thumbnail capture, native placement, or save starts during a move or divider drag. Send one `StageWorkspaceLayout` request on release.
- Keep roots and frames in the shared draft. The host checks the session, revision, monitored work area, known windows, and minimum size, then calculates the tile rectangles. On exit, apply the selected workspace first. Other workspaces use the layout when the user enters them. Turning tiling off restores the prior freeform frames when available. See [`STATE-7`](SYNTHETIC_WORKSPACES_STATE.md#state-7).
- Start the Bun preview with `?tiles=on` to try a sample with two initial tiles. It uses no real windows. Tabs and zoom are not part of this layout.
