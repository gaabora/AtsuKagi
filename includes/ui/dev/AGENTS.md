# Browser Settings Preview

## Purpose

- Run the real settings frontend in a browser without AutoHotkey.

## Ownership

- `server.ts` owns the Bun static server, development script injection, and file-change events.
- `fixtures.js` owns small example settings payloads and automation scenarios.
- `browser.js` owns `BrowserMockBridge`, preview controls, browser storage, and draft restore.
- `server.ts` exposes the generated root `_debug.js` state through `/__dev/state` as parsed JSON. Never execute its script or expose other repository files.

## Local Contracts

- Listen on `127.0.0.1:3000` and serve only files inside `includes/ui/`, including resolved symbolic links.
- Keep the original classic script order. Reload the page after UI file changes without bundling production scripts.
- Inject development scripts only into the server response, before `app.js`. Do not add them to packaged WebView resources.
- Use the same `SettingsPage` and controllers as the application through its optional host bridge parameter.
- Store mock data in scenario-specific `localStorage` keys and editor state in scenario-specific `sessionStorage` keys.
- Restore the initial draft snapshot as well as its current edits, so Cancel still detects changes after reload. Read and restore scroll position from `.settings-page-shell`.
- Browser run, test, OSD, and window commands are simulations. Never call AHK, execute shell commands, or change real application files.
- Example payloads are UI fixtures, not a second scheduler or host validation implementation.
- The window-highlights example exposes the Window Manager active and on-top border controls without restarting the application or changing its config.
- `source=debug` uses real General, plugin, hotkey, and log payloads with simulated automation examples. Browser saves stay in source-specific storage; a changed snapshot replaces its prior settings copy. Snapshot regeneration triggers live reload.
- Keep browser-only helpers out of the production controller lifecycle.

## Work Guidance

- General settings, plugin settings and switches, and hotkey edits use the mock host; system actions and native file browsing remain simulated.
- Native hotkey recording returns a Manual Setup hint without using AHK. The save-error scenario also rejects hotkey removal so the confirmation error can be checked.
- Restart the development server after changing `server.ts`.

## Verification

## Child DOX Index

- No child DOX files.
