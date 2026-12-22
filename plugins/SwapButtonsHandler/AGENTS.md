# Swap Buttons Handler

## Purpose

- Change keys and mouse buttons by rules, in every program or only in some, and let hotkeys follow the changed keys.

## Ownership

- `../SwapButtonsHandler.ahk` owns the rule hotkeys, held keys, the release watch, pause, and the settings callbacks.
- `SwapRules.ahk` owns rule parsing, checks, and the hotkey names for AKApp, without OS input. `ui/src/swap/rules.ts` has the same checks for the settings page.

## Local Contracts

- A rule is `{from, to, mode, apps, enabled}`. `swap` trades two keys, `remap` changes only `from`. An empty `apps` list means every program. Rules are saved as JSON in `[SwapButtonsHandler] Rules`, only when every rule is valid. No rules means no change to input.
- Refuse: unknown keys, a key changed to itself, Ctrl, Shift, Alt and Win, the left button anywhere except a swap with the right button, a left/right swap without a Suspend App hotkey, a rule that changes a key of the Suspend App hotkey, two rules on one physical key in overlapping programs, and circles of rules other than one swap. Check conflicts and circles only between rules without their own errors.
- Hotkeys follow the keys: a hotkey on XButton2 works on the physical button that now sends XButton2 (AKApp `RegisterKeyLayout`). A `~` hotkey loses `~` and the plugin presses the logical key. A wildcard hotkey of the app on the same physical name takes the key from the rule hotkey. `&` combinations and keys of the workspace router stay physical; the rule shows a warning.
- Every down that the plugin sends gets one up. Rule changes, pause, app suspend and exit release held keys. A 100 ms watch releases a key when its physical key is up or when a per-program rule leaves its program.
- Keys are sent with SendLevel 0, so no hotkey of the app and no rule reacts to them: no loops with hotkeys or `RemapKeyTo`.
- Suspend App and the `ToggleSwapRules` tray action turn all rules off and move hotkeys back.

## Verification

- `tests/SwapButtonsHandlerTests.ahk` checks rules, hotkey names, paired down and up, releases, saving, and pause with fake hotkeys and input. `tests/AKAppTests.ahk` checks moved bindings with disabled native hotkeys.
- Real input changes are manual: see the checks in the report of the change.

## Child DOX Index

- No child DOX files.
