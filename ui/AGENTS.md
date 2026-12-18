# New Settings Frontend

## Purpose

- Own the new Svelte settings interface that will replace `includes/ui/`. It uses the KoMandir controls from `vendor/shared` (karatala-ts).
- It covers General, Plugins, plugin pages with fields and actions, Reset All, Browse for sound files, hotkey fields and the hotkey recorder, global search, the Hotkeys and Logs pages, Synthetic Workspaces status and the 3 x 3 workspace map, and Automations. `includes/ui/` stays the default settings window. `[GENERAL] SettingsUi=svelte` (General > Settings window) makes `includes/AKGui.ahk` open `ui/dist/index.html` instead.

## Ownership

- `package.json`, `vite.config.ts`, `svelte.config.js`, `tsconfig.json`, and `bunfig.toml` own the Bun, Vite, Svelte 5, type-check, and test setup. Versions follow `vendor/shared/demo/package.json`.
- `src/main.ts` owns startup, bridge selection, and the global `window.SettingsPageBridge` entry. `src/App.svelte` owns the window, navigation, the reveal highlight, UI scale, and `window._onAhkHotkeyRecorded`. `src/context.ts` shares the store and the recorder with child components.
- `src/host/HostBridge.ts` owns the typed AHK host calls. It is a port of `includes/ui/classes/AhkHostBridge.js`.
- `src/host/BrowserMockBridge.ts` and `src/host/fixtures.ts` own the browser preview host and its example data, ported from `includes/ui/dev/browser.js` and `fixtures.js`.
- `src/settings/` owns payload types, the settings store with atomic saves, AHK color conversion, and hotkey text helpers (`hotkeys.ts`).
- `src/fields/SettingsField.svelte` owns the mapping from one field descriptor to a control.
- `src/pages/` owns the General, Plugins, plugin, and Hotkeys pages, field sections, and plugin actions.
- `src/hotkeys/` owns the hotkey control, the recorder model and window, and the assign and remove flows. `src/overlays/` owns the single confirmation popover.
- `src/search/` owns search ranking and the title bar search box. `src/logs/` owns the Logs page.
- `src/workspaces/` owns the Synthetic Workspaces panel. `src/automations/` owns automation rules (pure), the page model, and the editor.
- `src/theme.ts` owns the light and dark KoMandir palettes (KoMandir Light and Commander). `src/styles.css` owns document defaults and shared page classes.

## Local Contracts

- `vendor/shared` is a Git submodule of karatala-ts (https://github.com/karatala/karatala-ts, branch `dev`). Update it with `git submodule update --remote vendor/shared`, then run `bun install` and the checks below. Packages come from `vendor/shared/packages` through `file:` dependencies: `@karatala/ui` (the KoMandir controls, named `Ui*.svelte`), `@karatala/ui-theme`, and `@karatala/karatala-ts` (`dom-input/hover-input`). Keep one Svelte runtime: `vite.config.ts` dedupes `svelte`, `@karatala/ui`, and `@karatala/karatala-ts`. Do not copy or change vendored package code here.
- Call `provideKomandirUiHost` at the root before children. Install `installHoverInput` once per document. The document root has `data-karatala-theme="komandir"`.
- Host method names and arguments must match the callbacks in `includes/AKGui.ahk`. Keep the `AhkHostBridge` result normalization: JSON text, plain error text, objects, and truthy values. Bridge methods return Promises; a thrown host call counts as a failed save.
- Workspace actions keep the deferred protocol: register the request ID before the host call, require the matching queue reply, wait for the `synthetic-workspace-settings-result` message, ignore unknown or repeated IDs, and time out after 20 seconds.
- `window.SettingsPageBridge` keeps the `includes/ui/app.js` protocol: `applyState(state, { preserveView })`, `refresh()`, and `appendLogs(entries)`. It is installed before mount, so an early state push is kept. AHK reports recorded keys through `window._onAhkHotkeyRecorded({ raw, display })`. AKGui can switch to this UI without a protocol change.
- The bridge is `AhkHostBridge` when `window.chrome.webview.hostObjects` exists, otherwise `BrowserMockBridge`. The mock never calls AHK; simulated actions are written to the Logs page. It stores data in `localStorage` key `haribol.ui.preview.v2.<scenario>`. Scenarios: `save-error` (every save and hotkey removal fails), `empty`, `long`, `invalid`, `workspaces-disabled`, `workspaces-error`, `workspaces-loading`. Key recording is not available in the preview; use Manual Setup.
- Saves are atomic per field: the store shows the new value, calls the host, and restores the old value with an error under the field when the host rejects it. Switches send booleans. Text, number, range, select, color, and hotkey fields send strings, as the current WebView does.
- Plugin log level `-1` means "use the global level" and removes the override. Plugin enable changes need an app reload. Disabled plugins have no navigation item, page, or search result. A hidden selected page returns to Plugins.
- `switch` and `checkbox` controls use `Switch`. `select` uses `Dropdown`. `color` has a text box (six hex digits with `0x`, `#`, or no prefix; empty means the default, shown as the placeholder) and `ColorPicker`; a saved color keeps the format of the stored value, else of the default (`0xRRGGBB`, `#RRGGBB`, or `RRGGBB`). Labels point at their controls, and controls point at their descriptions (`aria-describedby`). `hotkey` fields open the recorder; removal asks first and saves an empty value. Browse opens the AHK audio file dialog for `StartupSound` and `NotificationSound` only.
- Plugin action hotkeys match by exact action name (the old page used a substring match). An action with `firstArgChoices` needs a chosen command before saving; other arguments of the handler are kept. Removing an action hotkey calls the host first and changes the list only after success.
- Reset All asks first, then saves each field's default where it differs. Hotkeys of actions stay assigned. Pages without fields have no Reset All.
- Search ranks exact key combinations first, then title matches. Ctrl+K focuses it; Enter opens the target, which is focused, scrolled to the center, and highlighted for 2 seconds.
- The Logs page tells the host when it is active (`SetLogPageActive`). The buffer keeps the last 500 lines.
- Synthetic Workspaces shows the eight workspaces as the 3 x 3 map of the overview: `nw n ne / w - e / sw s se`, placed by the `slot` of each workspace from the host. The middle cell is the Control Center: it holds no workspace and keyboard moves skip it. Up and Down move to the same field of the next cell; Left and Right do too at the edge of the text. Each cell has a color band, kept as room for a wallpaper preview later. Below 460 px of panel width the map becomes one column. Workspace names and colors save on change. A failed save rolls back only fields that did not change after the request. One save per row is queued. A successful save must return `settings.workspaces`. The panel is removed while the plugin is disabled, and queued saves are dropped.
- Automations follow `includes/ui/classes/AutomationsController.js`: the same validation texts, cron previews, weekly grid, and page requests (`state.pageRequest` with kind `automation`). Leaving the page or the editor with a changed draft asks first through `store.leaveGuard`.
- A range input gets its value after `min`, `max`, and `step`. An early value is clamped to the default 0 to 100 range. A number box beside the slider takes a typed value; both are clamped to min and max, snapped to the step, and shown with the decimals of the step (`src/settings/range.ts`).
- The window has no native caption (`-Caption` in AKGui). The KoMandir `WindowTitleBar` is the drag area through `-webkit-app-region`; its buttons and the search box are not draggable.
- `vite build` writes `dist/index.html`, `dist/assets/settings.js`, and `dist/assets/settings.css`, with relative paths (`base: "./"`) and no hash in the names. The script is one classic deferred IIFE, like the overview pages: a compiled Haribol! serves exe resources without a Content-Type, and WebView2 refuses module scripts without one. A deferred script runs before `DOMContentLoaded`, when AKGui pushes the first state. AKGui opens the page as `https://ahk.localhost/ui/dist/index.html` through WebViewToo (folder mapping in script mode, exe resources when compiled). Without a build it logs a warning and opens the legacy page. `dist/` and `node_modules/` are not in Git. `Haribol!.ahk` adds the three `dist/` files as compiled resources, and the VS Code `Haribol: Build (EXE)` task builds `ui/` first; a new output file must be added to both. In an exe, WebViewToo serves them by path (`UI\DIST\...`, HTML as type 23, the rest as RCDATA).

## Work Guidance

- Use prepared KoMandir controls and their props. Local import names may stay short (`Button` for `UiButton.svelte`). An icon button is `UiButton` with `variant="icon"` and a `label`; `filled={false}` makes it plain, `tone="close"` makes a close button. Plain layout markup may arrange them. Follow `vendor/shared/docs/UI_GUIDE.md` for text, layout, and color rules.
- Keep host calls in `src/host/` and save logic in models and the store. Components receive data and callbacks.
- Keep pure rules (hotkey text, search ranking, cron, validation) in plain `.ts` files so tests can run them without a DOM.
- Write JSON and TOML files without a byte order mark; Vite cannot read a `package.json` that starts with one.

## Verification

- `bun install`, then `bun run check` (svelte-check) must report 0 errors and 0 warnings.
- `bun test` runs the unit tests in `src/**/*.test.ts`. `test/svelte-preload.ts` compiles `*.svelte.ts` modules so models with runes can be tested; `test/fake-bridge.ts` is a host whose calls succeed unless a test replaces them.
- `bun run build` must finish without errors.
- `bun run dev` starts the preview on `127.0.0.1:3220`; `bunx vite preview` serves the build. Check navigation, search with Ctrl+K, a hotkey field (Manual Setup, save, remove), an action with command choices on Synthetic Workspaces, Reset All, a workspace color, an automation edit with the weekly grid, Logs, light and dark theme (General > Theme), and `?scenario=save-error` rollback. Use Reset examples to clear stored preview data.

## Child DOX Index

- No child DOX files.
