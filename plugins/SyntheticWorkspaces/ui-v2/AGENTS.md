# Workspace Overview v2

## Purpose

- Own the optional Svelte and TypeScript workspace overview. The first overview and the settings page do not use these files.

## Ownership

- `Overview.svelte` and `overview-shell.css` own nine fixed cells, viewport geometry, keyed cards, controls, and preview visuals.
- `protocol.ts` defines and checks typed host packets. `entry.ts` registers the existing `window.WorkspaceOverview` receiver methods and mounts the view.
- `controller.ts` owns the current state, commands, local selection, drag preview, and journal. `geometry.ts` uses portable screen and cell coordinates.
- `dev.ts` serves the built page on localhost. `dev-fixture.ts` provides fake windows, monitor data, images, and command replies in the browser. Neither file ships with the WebView.
- `thumbnails.ts` parks at most 16 decoded images in FIFO order and shows up to 48 active images under a separate 48 MiB limit. Only an exact current-session frame or reuse token permits display. Closing parks the cache; a clear frame, Off, record removal, or forget command revokes image data.
- `overview.html`, `overview.js`, and `overview.css` are the only shipped WebView assets. `build.mjs` generates the last two from local sources and tools.

## Local Contracts

- Keep the legacy frontend, bridge names, command routing, and WebView security policy separate. No runtime network, remote code, or extra native privileges.
- Fill the monitor view with a colored 3-by-3 grid. The center holds controls. Keep the eight screen maps free of arrows, extra monitor boxes, or permanent action buttons.
- For each workspace on this monitor, mark the active window or the first visible window in focus history. Do not mark an arbitrary card with no focus history. The color ring and keyboard selection are separate. Scale icons to at most 24 CSS pixels and 45% of the card without enlarging the source.
- Move snap stays off when the host does not enable it. Screen and neighbor snap have separate flags.
- Keep keyboard input under the native router. Back leaves window selection first. Closing a clean overview and view-only selection still work when window changes are disabled.
- Move or resize only supported windows on freeform monitor cells. Send one session-pinned stage command on release. Right resize requires the exact configured modifier, stays in one workspace/monitor, and holds the opposite edges in place. The response and shared pushes show the draft, not native placement.
- Show the shared draft count in Control Center. Choosing a workspace or window applies the draft to the selected destination, and closing applies it to the current workspace. The host keeps a refused draft and leaves the overview open. Keep one transient preview until the staged card is ready, do not show a duplicate card, and honor reduced motion.

## Work Guidance

- From this folder, run `bun run build` with local esbuild 0.28.2, Svelte 5.57.1 and clean karatala-ts at `da0fd4b9f8882d29e1feb078665dfaaf910d7407`. Use `HARIBOL_KARATALA_DIR` and `HARIBOL_OVERVIEW_TOOLCHAIN_DIR` to point to a compatible local checkout and toolchain. The build does not contact the network.
- Run `bun run dev` and open `http://127.0.0.1:3002/` in a browser. Use `?screen=right` for the other monitor, `?focus=shell` to use only focus history, `?snap=on` for guides, `?delay=800&result=reject` for a delayed refusal to apply, or `?busy=1200` for an initial busy state. Stage replies have no artificial delay. F2 reopens a closed sample; reloading the tab resets it. The browser has no connection to real windows, settings, or captures.

## Verification

- Run `bun run test` for portable geometry, typed packets, and thumbnail cache rules. The isolated WebView smoke checks the actual view and safe host bridge with sample data.

## Child DOX Index

- No child DOX files.
