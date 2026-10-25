# Settings Classes

## Purpose

- Own focused frontend controllers, host bridges, form serialization, and dynamic settings renderers.

## Ownership

- Keep each class responsible for one settings concern.
- `AhkHostBridge.js` is the frontend boundary for AHK callbacks.
- `AutomationsController.js` owns the custom automation list, editor, validation, preview, and compact weekly timetable.
- Renderer classes own generated markup contracts consumed by `SettingsPage`.

## Local Contracts

- Preserve public methods called by `SettingsPage.js` and global bridge code.
- Host return values must be normalized before page code relies on them.
- `AhkHostBridge` owns JSON-normalized load, save, run, test, enable, disable, toggle, and OSD calls for `Automations`.
- `AutomationsController` consumes one-time `automation` page requests and opens Edit or Extend by stable automation ID.
- Automations use cards at all widths and a When, Only if, Do this editor. Scheduler controls stay behind the Scheduler settings button.
- Simple schedule fields edit the existing five-field cron value; custom schedules remain unchanged until the user edits them. Interval and idle inputs show seconds but store milliseconds.
- Action names have readable labels. The command field keeps support for existing parameter strings; simple popup commands also expose selector and key inputs.
- Discard, delete, and run-without-conditions prompts use in-page dialogs with focus guards. A changed draft needs confirmation before Cancel closes it.
- Keep `_mode` and `_schedule` editor data out of persisted automation records, together with condition UI IDs.
- Keep structured automation UI out of the generic scalar plugin-field renderer.
- Plugin list state includes `debugLevels` overrides and `globalDebugLevel`; `-1` in the selector means inherit the global level.

## Work Guidance

- Reuse existing DOM and binding helpers instead of adding parallel event systems.

## Verification

## Child DOX Index

- No child DOX files.
