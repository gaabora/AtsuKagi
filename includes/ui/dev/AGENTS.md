# Browser Settings Preview

## Purpose

- Run the real settings frontend in a browser without AutoHotkey.

## Ownership

- `server.ts` owns the Bun static server, development script injection, and file-change events.
- `fixtures.js` owns small example settings payloads, automation scenarios, and workspace running/disabled/loading/startup-error examples.
- `browser.js` owns `BrowserMockBridge`, preview controls, browser storage, and draft restore.
- `browser.test.js` checks the read-only snapshot boundary and example-mode storage with fake browser services.
- `server.ts` exposes the generated root `_debug.js` state through `/__dev/state` as parsed JSON. Never execute its script or expose other repository files.

## Local Contracts

- Listen on `127.0.0.1:3001` and serve only files inside `includes/ui/`, including resolved symbolic links. Do not stop another application to free port 3000.
- Keep the original classic script order. Reload the page after UI file changes without bundling production scripts.
- Inject development scripts only into the server response, before `app.js`. Do not add them to packaged WebView resources.
- Use the same `SettingsPage` and controllers as the application through its optional host bridge parameter.
- Store mock data in scenario-specific `localStorage` keys and editor state in scenario-specific `sessionStorage` keys.
- Restore the initial draft snapshot as well as its current edits, so Cancel still detects changes after reload. Read and restore scroll position from `.settings-page-shell`.
- Browser run, test, OSD, and window commands are simulations. Never call AHK, execute shell commands, or change real application files.
- Example payloads are UI fixtures, not a second scheduler or host validation implementation.
- Workspace appearance examples save only in browser storage. The save-error scenario keeps previous values; overview and restore commands are simulated and never affect real windows. A real snapshot never gets workspace rows from these examples.
- The disabled workspace example shows Plugins instead of a workspace page. Loading examples show a startup step with unavailable window actions. Preview refresh must follow the same disabled-page and preserve-view rules as the WebView.
- The window-highlights example exposes the Window Manager active and on-top border controls without restarting the application or changing its config.
- `source=debug` displays the real General, plugin, hotkey, and log snapshot with its file modification time. It is read-only and must not load edited settings or drafts from browser storage. Missing or invalid snapshots show an error, not examples or cached settings. Automation rules are unavailable because the snapshot does not include them. Snapshot regeneration triggers live reload; it is not a live AHK connection.
- Keep browser-only helpers out of the production controller lifecycle.

## Work Guidance

- In example mode, General settings, plugin settings and switches, and hotkey edits use the mock host; system actions and native file browsing remain simulated. Snapshot mode rejects saves and simulated actions before any data changes.
- Native hotkey recording returns a Manual Setup hint without using AHK. The save-error scenario also rejects hotkey removal so the confirmation error can be checked.
- Restart the development server after changing `server.ts`.

## Verification

- Run `node --test includes/ui/dev/browser.test.js` after changes to snapshot loading or the browser bridge. Check both the read-only snapshot and the editable example mode in the browser.
- Run `node --test includes/ui/dev/synthetic-workspaces.test.js` for controller draft, save, reset, failure, and shared color-picker checks.
- The workspace suite also checks the real AHK bridge with a fake message channel: queue acknowledgement is not completion, early messages wait for acknowledgement, and errors, duplicates, unknown IDs, and timeouts cannot leave pending requests.
- Keep regression checks for repeated workspace messages, separate error explanations, and preserved read-only help.
## Child DOX Index

- No child DOX files.
