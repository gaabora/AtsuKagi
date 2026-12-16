# Workspace Overview v2

## Purpose

- Own the optional Svelte and TypeScript workspace overview. The first overview and the settings page do not use these files.

## Ownership

- `Overview.svelte` and `overview-shell.css` own nine fixed cells, viewport geometry, keyed cards, controls, and preview visuals.
- `protocol.ts` defines and checks typed host packets. `entry.ts` registers the existing `window.WorkspaceOverview` receiver methods and mounts the view.
- `controller.ts` owns the current state, commands, local selection, drag preview, and journal. `geometry.ts` uses portable screen and cell coordinates. `tile-layout.ts` owns split trees, tile and divider frames, and edge targets.
- `dev.ts` serves the built page or compiles a source preview in memory on localhost. `dev-fixture.ts` provides fake windows, monitor data, images, and command replies in the browser. Neither file ships with the WebView.
- `thumbnails.ts` parks at most 48 decoded images in FIFO order under a 48 MiB limit. Active images have the same limits. Only an exact current-session frame or reuse token permits display. Apply verified references in a synchronous DOM update before showing a warm view. Cold frames still use the normal frame channel. Closing parks the cache; a clear frame, Off, record removal, or forget command revokes image data.
- `zoom.ts` scales the map to and from one workspace cell. For the native zoom cover, it paints a small local map from cards and exact allowed frame generations. It never captures the screen or waits for new images.
- `overview.html`, `overview.js`, and `overview.css` are the only shipped WebView assets. `build.mjs` generates the last two from local sources and tools.

## Local Contracts

- Keep the legacy frontend, bridge names, command routing, and WebView security policy separate. No runtime network, remote code, or extra native privileges.
- Fill the monitor view with a colored 3-by-3 grid. The center holds shared controls. A workspace gear appears on pointer hover or keyboard focus. Its popup saves or resets name and color through the shared appearance store and stages tile mode for this monitor. Escape closes only the popup. Keep the maps free of arrows and extra monitor boxes.
- For each workspace on this monitor, mark the active window or the first visible window in focus history. If no eligible history remains, use the host's stack order. Do not guess from the list of cards. The color ring and keyboard selection are separate. Scale icons to at most 40 CSS pixels and 45% of the card without enlarging the source.
- Clip the contents of a card to its own round corners. Draw the last-active ring outside that clip. Let the ring overlap the image by 1 CSS pixel so rounded edges do not leave a gap.
- Keep a dark preview surface behind a missing image. Fade the first decoded image in over 150 ms. A warm image or a replacement for a visible frame must not flash or repeat the fade. Turn motion off with reduced motion.
- Control Center can set or reset the last-active ring for a supported visible card without focusing or moving its window. Keep unsupported cards on the map, not in the color picker. Use the confirmed custom color, then an explicit window border, then a color from its loaded app icon, then a light fallback. Keep keyboard and drag marks separate. Sample only needed app icons at 16 px and cache up to 32 colors in memory; do not sample window content.
- A temporary color or reset does not become a saved setting when a unique profile becomes available. Show Save to profile for that case only. Use `?outline=profile` in the browser fixture for a temporary color on Terminal and a temporary reset on Reader, both ready to save.
- Move snap stays off when the host does not enable it. Screen and neighbor snap have separate flags.
- Keep keyboard input under the native router. Back leaves window selection first. Closing a clean overview and view-only selection still work when window changes are disabled.
- A card that Haribol cannot move (`isUnavailableCard`: unsupported, or not placeable now, for example hung, elevated or minimized) shows only a dashed round outline in its color, below all other cards (`paintOrder`), with no image, title or icon. It takes no pointer input, so it does not hide or block the cards below it.
- Move or resize only supported cards. Right resize requires the configured modifier, stays in one workspace and monitor, and holds the opposite edges in place. In a tiled cell a resize of a tiled card takes it out of its tile, and it floats at the new size. A divider changes the split ratio. A card can hang partly outside the work area while it stays reachable (`isReachable`: the top edge inside, at least 64 px inside horizontally and 40 px above the bottom). A move shrinks a resizable card that is larger than the work area to the work area size (`fitToWorkArea`); the host checks both rules again.
- A maximized card moves to another workspace on this monitor without changing its frame. Right-drag stages a normal size. Restore window size in Window outline stages the stored normal frame. Do not dock maximized cards. Refuse drops into a fullscreen workspace only on the occupied monitor, unless the moved window is topmost.
- A scoped snapshot with `tileEditingEnabled` permits `StageWorkspaceLayout`. Send one request on release or toggle, with the session, monitor, changed split trees, and an optional moved card. Send exact frames only for a floating card. The host checks and computes tile frames. A layout enabled with an empty tree starts with all existing cards floating.
- A maximized card that can resize may dock to a tile; the host restores it first. Elsewhere it keeps its maximized frame.
- A gesture that the UI refuses before it sends a command calls the host callback `ReportOverviewRefusal` with the session, the gesture (`move`, `resize`, `divider`) and a fixed code from `refusalCode`. Never send the message text, a title or a frame.
- Each workspace cell has a tiling badge in its lower-left corner (`tilingMode`): blue when tiles are on, gray for a fixed template, and shown on hover for freeform. A click on a freeform badge stages tiles with up to four recent placeable windows of this monitor (`autoTileRoot`); other windows float (tile mode "overlap"). A click on a blue badge stages strict tiles (tile mode "strict", purple badge): every placeable window of the monitor takes a tile (ddToStrict splits the largest tile). A click on a purple badge turns tiles off. Each tile update sends the mode of its workspace. When the plugin setting is off, the badge is disabled and its tooltip names the setting.
- While a drag has no valid drop target, the ghost has a red dashed outline and the status line shows the reason from `noTargetReason`. Release uses the same reason. Each reason maps to a fixed code in `refusalCode`.
- During a resize gesture the dragged card shows the resize cursor for the edge or corner that moves (`resizeCursor`). A resize gesture on a card that cannot resize here does not start: the status line and a short notice at the pointer show the reason from `resizeBlock` (window not responding, fixed layout, or resize not allowed), and the host gets the code `resize-blocked`. When the resize gesture is on, the card tooltip adds the same reason.
- Dock to an edge to split a tile; use its center to swap tiles in the same cell. A card dropped on the center of its own tile leaves the tile and floats there. A card from outside the tile tree can float at the center. Every refused gesture shows its reason in a notice at the pointer for about 3 s, so a card never jumps back without a reason. Alt+drag floats anywhere in the tiled work area. A divider shows only a local preview until release. Do not send a command on hover or change the shared draft during a cancelled gesture.
- A divider stops where a tile on either side reaches 160 x 64 px. The dividers beyond that tile are pushed; the others keep their place on screen (moveSeam). A double-click on a divider makes both sides the same size (evenSeam).
- Strict tiles (strict-tiles.ts) follow the documented behavior of the Trellis layout engine; do not copy Trellis code, its license is non-commercial. A drag in a strict cell never floats. The source tile closes on the first target and the other cards move aside in the preview. Hit test on the tree without the moving card, in this order: the outer frame band (8 px) docks beside the whole group, a seam (6 px) inserts between its two sides, the outer 28% of a tile splits it, the middle swaps a tiled card or splits the target for a card from outside. A new target must stay the same for 150 ms before the preview changes; release uses the target under the pointer. Esc flies the card back. A resize of a tiled card moves the dividers at its moved edges (esizeTiled). The host refuses a floating placement into a strict workspace.
- Keep the full dragged card attached to the pointer. Draw the placement cue separately so snapping and tile changes do not pull the card away. Keep the last tile near the divider to avoid flicker. Move affected cards with transforms; do not capture another image. Settle the dragged card into the staged position or back to its original card on refusal. Use no motion when reduced motion is enabled.
- Show the shared draft count in Control Center. Choosing a workspace or window applies the draft to the selected destination, and closing applies it to the current workspace. The host keeps a refused draft and leaves the overview open. Keep one transient preview until the staged card is ready, do not show a duplicate card, and honor reduced motion.
- Send exit commands immediately. Do not draw a second shade in the WebView. The Windows host owns opacity, coverage verification, and the final reveal. Draft edits do not start a transition.

## Work Guidance

- From this folder, run `bun run build` with local esbuild 0.28.2, Svelte 5.57.1 and clean karatala-ts at `da0fd4b9f8882d29e1feb078665dfaaf910d7407`. Use `HARIBOL_KARATALA_DIR` and `HARIBOL_OVERVIEW_TOOLCHAIN_DIR` to point to a compatible local checkout and toolchain. The build does not contact the network.
- Run `bun run dev` and open `http://127.0.0.1:3002/` in a browser. Use `?screen=right` for the other monitor, `?focus=shell` to use only focus history, `?snap=on` for guides, `?delay=800&result=reject` for a delayed refusal to apply, or `?busy=1200` for an initial busy state. Stage replies have no artificial delay. F2 reopens a closed sample; reloading the tab resets it. The browser has no connection to real windows, settings, or captures.
- Use `bun run dev --source` with the same local tool paths to see source edits without changing shipped assets. Add `?tiles=on` to start Projects with two tiles. Drop a third sample card on an edge, drag the divider, or Alt+drag a card into a floating position. Use `HARIBOL_OVERVIEW_DEV_PORT` to keep an existing preview open.
- Add `?zoom=on` to preview zoom in the browser fixture. F2 reopens a closed sample. The browser does not show the native desktop reveal.

## Verification

- Run `bun run test` for portable geometry, typed packets, and thumbnail cache rules. The isolated WebView smoke checks the actual view and safe host bridge with sample data.

## Child DOX Index

- No child DOX files.
