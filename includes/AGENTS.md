# Application Core

## Purpose

- Own application startup support, configuration defaults, plugin registration, action dispatch, GUI hosting, and Windows constants.

## Ownership

- `AKApp.ahk` owns application orchestration and public action/plugin registries.
- `AKPlugin.ahk` owns plugin metadata and the plugin-to-app bridge.
- `InputRouter.ahk` owns portable input contexts, held state, consumed key cycles, release guards, and action dispatch through an injected callback.
- `AKGui.ahk` owns the AHK side of the settings WebView.
- `defaultConfig.ahk` owns shipped configuration defaults.
- `DeviceInputWindow.ahk` owns the simple K20 home screen, separate diagnostics and USB return windows, and one input backend per host. It defers device action calls to a timer.
- `DeviceInputBindings.ahk` owns checked-device binding rules, target matching, enable state, and the pending action queue without OS calls.
- `DeviceInputBindingsWindow.ahk` owns press-to-learn assignments, named action choices, action value fields, and Save and use.
- `WindowsDeviceInputBindingStore.ahk` owns JSON reads and complete-file replacement for `device-input-bindings.json` beside the active app config.
- `WindowsRawInputBackend.ahk` owns Raw Input observation, Windows device names, session data, merged input inventory, and error history for the device window.
- `WindowsHidInputBackend.ahk` owns present HID interface enumeration, read-only HID metadata, and one selected asynchronous input reader for the prototype.
- `WindowsK20ModeBackend.ahk` owns the explicit K20 USB raw-mode request, checked device and firmware match, and saved manual USB recovery state.
- `K20InputProfile.ahk` owns K20 USB raw report decoding and held-button state. It has no OS calls or action dispatch.
- `ui/` owns the settings frontend.

## Local Contracts

- Keep AutoHotkey v2 syntax and the existing public PascalCase/private `_camelCase` convention.
- Generic device input backends must not block normal input, write HID reports, or change drivers. HID listing and direct read access are separate states; list presence alone must not be shown as proof of input access.
- K20 mode control is a separate user action. Check the selected physical USB parent, actual product name, IDs, vendor collection, and firmware string 201 before requesting string 200. This request changes device mode. Do not use it during listing, generic reading, startup, or firmware checks. Do not probe other descriptor indices or change drivers.
- USB parent lookup reads each instance ID with `CM_Get_Device_IDW`. Keep parent failures distinct from a mismatched USB device; include the CONFIGRET code and visited parent IDs where available. Do not label an unknown parent as Bluetooth.
- `WindowsRawInputBackend.ahk` keeps SetupAPI and CfgMgr32 loaded with `#DllLoad` for the script lifetime. Device sets and device-node IDs must stay valid between native calls; do not depend on DllCall loading and unloading these libraries for each call.
- Save the K20 recovery target before the mode request. A failed request leaves mode unknown and keeps recovery pending. Confirm raw mode only after report ID 8 with 12 bytes. Pause and exit stop reading but do not restore the mode. Manual return needs USB unplug, K20 power off, reconnect, and user confirmation of normal input. Keep pending recovery across restart; do not enable raw mode again until recovery is confirmed.
- Direct HID reads keep report and OVERLAPPED buffers alive until I/O completes, including after cancellation. Pause, disconnect, and exit cancel the active read. Direct and Raw Input recording routes must not produce duplicate events.
- HID input events carry a separate copy of up to 256 report bytes and the full report length. Device profiles must not parse the display HEX or keep a reference to a reused read buffer.
- K20 named events require the checked path and supported firmware plus matching product, IDs, vendor usage, and input length. Decode only report 8 with 12 bytes, the expected header, and known button or wheel fields. Unknown reports stay visible. Button IDs use bit order, not a claim about physical key position. Wheel packets preserve held buttons; each wheel packet is a separate relative step.
- K20 control events keep source path, tick, control ID, state, signed value, and reset details. Repeated button masks do not emit repeated presses. Pause, source changes, device loss, relevant backend errors, and exit clear held state and emit marked reset releases. Main keyboard events do not enter the K20 profile. The standalone launcher only observes input; action bindings need the app host.
- Keep the normal device screen small: K20 choice, Start, Stop, saved assignments, normal-key return, and Diagnostics. Keep interface paths, HEX, mouse capture, and full inventories inside Diagnostics. Learn a button or wheel step directly; do not ask users to choose protocol events or write action syntax. Hide optional action values under More options.
- Device bindings match the checked interface path, physical USB instance, and firmware. Startup never enables actions or changes K20 mode. Start checks the selected K20 and starts input plus saved actions. Save and use enables saved actions after editing. Both wait for held buttons to be released. Editing, learning, pause, source loss, app suspend, and exit disable actions and clear pending commands. Cancel leaves actions stopped. Reset releases must never call bound actions.
- Start can resume a pending K20 reader without another mode request only after fresh physical USB and firmware checks, before any observed disconnect. After a disconnect, finish the USB return first. Listing and app startup never request a mode change.
- Action labels and value fields come from `AKApp.GetAvailableActionDefinitions`; validate names with `IsActionAvailable`. New assignments store separate action names and parameter arrays; keep existing action strings readable. Run actions through `RunActionWithResult` outside HID callbacks and Critical polling. A failed action, full queue, or command older than one second stops device actions until Start. The queue holds at most 128 commands; the 25 ms dispatch timer handles at most eight commands or eight ms of work per turn.
- Closing the hosted home screen hides it and keeps active input working. Stop or the `PauseDeviceInput` action stops it. Closing Diagnostics only hides Diagnostics. Closing the standalone home exits its process. Keep include files free of startup statements so compiled and script hosts share the same window class.
- Raw Input device skips stay in a latest-scan count with at most five examples, separate from the event and error streams. Reports show the selected input result before the full inventory.
- Changes to plugin descriptors, action dispatch, or settings payloads must remain compatible across `AKApp.ahk`, `AKPlugin.ahk`, and `ui/`.
- A plugin action may set `trayLabel` in its descriptor to add an unsuspended tray command that still runs through central action dispatch.
- App suspend calls optional `BeforeAppSuspend()` plugin hooks before hotkeys suspend and optional `AfterAppResume()` hooks after hotkeys resume; hook failures are logged and shown without an AutoHotkey error window.
- `AKApp.RegisterInputRouter` registers one app-owned router and its binding owner. The native binder skips owned bindings, and saved hotkey changes refresh routed action strings.
- `AKApp.SetAppHotkeysSuspended` is the common suspend/resume path for manual suspend and hotkey recording. Recording also calls `SetInputRecording` to block new workspace ownership.
- Logical context cleanup must retain consumed key-up guards until the corresponding physical keys are up.
- Router contexts may have an injected foreground predicate. Physical seeding and temporary input loss cancel gestures without removing those context definitions; explicit close and disable still remove ownership.
- Stopping hotkey recording refreshes routed bindings, including the currently open overview context.
- Plugin debug overrides are stored in `[PLUGIN_DEBUG]`; missing plugin entries inherit `[GENERAL].DebugLevel`, and loaded plugins apply level changes without reload.
- `AKBase.outputDebugLine` applies the instance debug threshold before writing to either `OutputDebug` or the settings log buffer.
- Central action dispatch logs each action start at debug level with its hotkey plus active and hovered window context.
- Central action dispatch catches runtime failures, logs full technical details, and shows a user-readable styled notification instead of allowing an AutoHotkey error window.
- `AKApp.RunActionWithResult` uses the same central dispatch and returns structured success or failure data while allowing a caller to suppress the visible failure notification.
- `AKApp.RunActionWithResult` preserves a returned action result map when it contains its own `ok` field.
- `AKApp.RunActionWithResult` accepts an optional parameter array as its third argument. This keeps values from GUI fields, including commas, separate from action-string parsing.
- `AKApp.GetAvailableActionDefinitions` returns registered action labels, descriptions, and parameter metadata for native action forms.
- `AKApp.GetAvailableActionNames` is the public source for complete automation action suggestions and validation.
- `AKApp.RegisterTrayMenuExtension` owns plugin tray submenus. Providers return menu item data and callbacks, and `AKApp` builds and refreshes the native menus when a submenu opens.
- Settings automation callbacks delegate through `AKApp` to the loaded `Automations` plugin and return JSON strings to the WebView.
- `AKGui.ShowSettings` accepts an optional page ID and one-time page request so a tray command can open a specific editor without keeping forced navigation state.
- `AKApp` calls `OnPluginsReady()` once after all dynamic plugins and their actions are registered, before hotkeys are bound.
- `AKBase.ShowInfo` supports `info`, `success`, `warning`, and `error` notification styles through its fourth parameter.
- `AKBase.ShowInfo` uses live `[GENERAL]` notification appearance settings; a timeout of `-1` uses `NotificationDurationMs`.
- The General settings page owns global notification position, typography, padding, width, corner radius, and border controls.
- `AKApp.ToolTip` owns the shared custom tooltip GUI behavior while preserving the existing text, position, timeout, and forced-ID API.
- `SkipIfBlocklisted` passthrough must preserve held mouse-button input so blocked applications can keep native drag behavior.
- Windows constants should be named and centralized instead of repeated as unexplained literals when broadly reused.

## Work Guidance

- Keep application orchestration in the core and feature-specific behavior in `plugins/`.
- Preserve script-mode and compiled-build resource paths.

## Verification

- `tests/SyntheticWorkspacesSwitchTests.ahk` checks generic descriptor tray actions and plugin suspend/resume hooks statically.
- Device input hardware checks are manual and listed in `../DEVICE_INPUT_PLAN.md`; direct HID access through RDP remains unverified until a physical check is done.
- `tests/InputRouterTests.ahk` checks context priority, binding order, stable and release commits, pass-through, physical repair, and cleanup with fake input.
- `tests/SyntheticWorkspacesInputIntegrationTests.ahk` checks configured action ownership, plugin/router/service dispatch, recording hooks, and failure cleanup.
- Load-check the complete app with `/Validate /ErrorStdOut=UTF-8 Haribol!.ahk` without starting its UI or services.

## Child DOX Index

- [`ui/AGENTS.md`](ui/AGENTS.md): settings WebView frontend and bundled frontend dependencies.
