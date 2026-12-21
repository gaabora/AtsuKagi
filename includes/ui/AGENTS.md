# Settings Frontend

## Purpose

- Own the HTML, CSS, and JavaScript settings interface hosted by `AKGui.ahk`.

- This old settings UI and its code in `AKGui.ahk` (`SettingsUi=legacy`) stay. Do not delete it, move it to `.deleted/`, or change it. The new Svelte UI is in `ui/`.

## Ownership

- `settings.html` and `settings.css` own the page shell and styling.
- `app.js` owns frontend startup and the global bridge entrypoint.
- `classes/` owns reusable settings controllers and renderers.
- `Pages/` owns page-level orchestration.
- `vendor/` owns bundled third-party frontend assets.
- `dev/` owns the Bun browser preview with mock examples and read-only real settings snapshots; the root `package.json` exposes `bun run dev`.

## Local Contracts

- Host calls must remain compatible with callbacks registered in `includes/AKGui.ahk`.
- Workspace window actions use deferred request IDs and completion messages. Do not start a second WebView inside a synchronous settings host callback.
- Dynamic control IDs and `data-*` attributes are contracts shared by renderers, controllers, and page logic.
- The Plugins page exposes enable state and per-plugin log levels; enable changes require reload, while log-level changes apply immediately.
- Disabled plugins have no related settings page, navigation item, or search result, including in older browser snapshots. Keep their enable switches on Plugins. Hiding a selected plugin page returns to Plugins without a host action.
- The dynamically rendered General page includes global notification appearance controls backed by `[GENERAL]`.
- New runtime-loaded frontend files must be represented in compiled-build resource directives in `Haribol!.ahk`.
- Browser preview scripts are development-only and must not be added to compiled resources or the production HTML.
- `app.js` can pass `window.settingsDevHostBridge` to `SettingsPage`; an absent value selects the normal AHK bridge.
- Automation styles are scoped to the Automations section, support both themes, and use its content width for compact layouts. Its editor footer stays visible within the page scroll area.
- Synthetic Workspaces uses its standard plugin page for status, eight workspace name/color rows, window action buttons, and descriptor-backed global settings. Missing snapshot data is unavailable, not example data.
- Windows UI in `vendor/windows-ui.min.css` is the base visual system. Do not give individual features separate palettes or reskin standard controls. Use `SettingsUi` and shared layout rules for missing components; keep vendored files unchanged unless an upstream defect requires a separate decision.
- Editable fields use the shared Windows UI button surface for a lighter background across settings pages.
- The title bar has a non-draggable global search for settings, action names and descriptions, and assigned hotkeys. Results open the page, reveal the target, and highlight it.

## Work Guidance

- Prefer delegated event handling for dynamically rendered controls.
- Keep state serialization and rendering concerns in their existing classes.

## Verification

- Run automated checks only when the user authorizes them.

## Child DOX Index

- [`classes/AGENTS.md`](classes/AGENTS.md): reusable frontend controllers, bridges, serializers, and renderers.
- [`Pages/AGENTS.md`](Pages/AGENTS.md): page-level settings behavior.
- [`vendor/AGENTS.md`](vendor/AGENTS.md): bundled third-party frontend files.
- [`dev/AGENTS.md`](dev/AGENTS.md): local browser preview server, example data, and mock host behavior.
