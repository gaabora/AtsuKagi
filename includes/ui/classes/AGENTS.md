# Settings Classes

## Purpose

- Own focused frontend controllers, host bridges, form serialization, and dynamic settings renderers.

## Ownership

- Keep each class responsible for one settings concern.
- `SettingsUi.js` owns shared field metadata, dialog shells and keyboard focus guards, day selection, weekly grids, and Windows UI control markup preparation.
- `SettingsSearchController.js` owns the local search index, result ranking, and keyboard selection. It uses current field values and hotkey assignments with the loaded page descriptions.
- `AhkHostBridge.js` is the frontend boundary for AHK callbacks.
- `AutomationsController.js` owns the custom automation list, editor, validation, preview, and compact weekly timetable.
- `SyntheticWorkspacesController.js` owns workspace status, eight keyed name/color rows, per-row save errors, and the two explicit window action buttons. Keep focused drafts during state pushes and roll back only fields not changed after a failed request.
- Renderer classes own generated markup contracts consumed by `SettingsPage`.

## Local Contracts

- Preserve public methods called by `SettingsPage.js` and global bridge code.
- Use bundled Windows UI buttons, text inputs, select wrappers, checkboxes, switches, and dialog markup. Shared additions use library theme variables and live outside feature-specific CSS.
- Settings fields must associate their visible label and help text with the actual control. Numeric zero must stay visible.
- Hotkey controls use separate assign and remove buttons in one visual group. Remove opens a shared confirmation dialog; Cancel and Escape leave the assignment unchanged. Failed saves keep the dialog and show the error.
- The hotkey remove control keeps the compact pill and its short divider. Its separate button must not change the badge appearance.
- Escape closes the hotkey recorder even when focus is outside its modal. A confirmation above it handles Escape first. During recording, a plain Escape cancels unless risky hotkeys are explicitly allowed.
- `HotkeyRecorderController` owns its dialog open and close state and keyboard focus. Recording calls go through `AhkHostBridge`; the browser bridge supports Manual Setup and explains why native recording is unavailable.
- When a plugin action has `firstArgChoices`, the recorder must ask for that command before saving. Keep any later arguments when editing an existing shortcut.
- Search matches words and text parts in any order and accepts readable or raw AHK hotkeys. Exact titles and key combinations rank first. Arrow keys select, Enter opens, Escape closes, and Ctrl+K focuses search. Results use escaped text and make no host changes.
- Plugin pages without fields have no Reset All button; pages without fields or actions show an empty-state message.
- Plugin page rendering and search omit disabled plugins. Remove stale page and navigation nodes when a later payload disables a plugin. Workspace loading status shows the current safe startup step and leaves window actions unavailable until ready.
- Host return values must be normalized before page code relies on them.
- `AhkHostBridge.runSyntheticWorkspaceSettingsAction` returns a Promise for the typed completion message, not the queue reply. Register the pending request before calling the host, require its matching acknowledgement, ignore unknown or duplicate result IDs, and clear pending timers on success, failure, or the 20-second timeout. A missing result channel must not fall back to inline execution.
- Workspace appearance calls use stable workspace IDs and exact name/color fields. Use the shared color picker; an empty custom color opens with `data-color-default` rather than white. Snapshot mode disables all workspace writes and actions.
- Workspace status, error, and action-reason text must not repeat the same trimmed message. Keep error alerts and distinct explanations, including read-only help; hide empty message blocks.
- Show automatic workspace exclusion counts by safe reason. The editable rules use normal plugin fields. Do not list native handles, titles, or paths.
- `AhkHostBridge` owns JSON-normalized load, save, run, test, enable, disable, toggle, and OSD calls for `Automations`.
- `AutomationsController` consumes one-time `automation` page requests and opens Edit or Extend by stable automation ID.
- Automations use compact cards with the title and enable switch on the first row, without Enabled or Off badges. The When, Only if, Do this editor uses the same switch; new rules start enabled.
- Scheduler controls expand below the Scheduler settings button. The automation controller keeps the original plugin slots and their controls inside this panel; the page renderer must find these nested slots.
- The scheduler panel keeps action hotkey assignments in a separate collapsed Actions and hotkeys group.
- Simple schedule fields edit the existing five-field cron value; custom schedules remain unchanged until the user edits them. Interval and idle inputs show seconds but store milliseconds.
- Action names have readable labels. The command field keeps support for existing parameter strings; simple popup commands also expose selector and key inputs.
- Discard, delete, and run-without-conditions prompts use in-page dialogs with focus guards. A changed draft needs confirmation before Cancel closes it.
- Keep `_mode` and `_schedule` editor data out of persisted automation records, together with condition UI IDs.
- Command edits must update the action picker, popup parameter fields, and validation messages without replacing the focused command input.
- Weekly timetable cells support pointer painting and native keyboard activation. Their `aria-pressed` state follows the selection.
- The next-check preview compares valid schedule and interval triggers and skips entries past their stop date. It is an estimate, not the scheduler runtime state.
- Keep structured automation UI out of the generic scalar plugin-field renderer.
- Plugin list state includes `debugLevels` overrides and `globalDebugLevel`; `-1` in the selector means inherit the global level.

## Work Guidance

- Reuse existing DOM and binding helpers instead of adding parallel event systems.

## Verification

- In the browser snapshot preview, check hotkey remove Cancel, Escape, accept, and save-error behavior on fields and plugin actions. Check Manual Setup and return focus after closing the recorder.
- Check search by a key combination, AHK key text, name parts, and description words. Check keyboard selection, empty results, collapsed targets, and changed automation drafts in both themes and a narrow window.

## Child DOX Index

- No child DOX files.
