# Settings Pages

## Purpose

- Own page-level settings UI orchestration.

## Ownership

- `SettingsPage.js` coordinates navigation, controllers, rendering, and autosave behavior.

## Local Contracts

- Preserve compatibility with `SettingsDom`, renderer output, and `AhkHostBridge`.
- State application must not trigger unintended persistence callbacks.
- Background state refresh uses `preserveView` to keep the selected page, drafts, focus, and scroll position. A disabled selected plugin page returns to Plugins. Keep the exact incoming payload for replay; filter only the displayed page list.
- Apply the Synthetic Workspaces controller after the standard plugin page slots exist. Keep its global scalar settings in the normal form renderer.
- `SettingsPage` accepts an optional host bridge; its default is `AhkHostBridge`. Browser development passes a mock with the same methods.
- Apply shared `SettingsUi.prepare` to generated settings markup before refreshing controllers.
- Selecting a page closes the floating navigation and its overlay on narrow screens.
- Search navigation uses live DOM targets, opens ancestor details and scheduler settings, focuses the control, and highlights its row. It asks before discarding a changed automation draft when opening scheduler settings.
- Hotkey removal updates the host before it clears the field or action assignment. Search uses the updated assignments after a successful edit.
- Plugin enable and debug-level controls must restore their prior values when an atomic host save fails.

## Work Guidance

- Keep lower-level rendering and serialization logic in `../classes/`.

## Verification

## Child DOX Index

- No child DOX files.
