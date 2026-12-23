# Application Core

## Purpose

- Own application startup support, configuration defaults, plugin registration, action dispatch, GUI hosting, and Windows constants.

## Ownership

- `AKApp.ahk` owns application orchestration and public action/plugin registries.
- `AKPlugin.ahk` owns plugin metadata and the plugin-to-app bridge.
- `InputRouter.ahk` owns portable input contexts, held state, consumed key cycles, release guards, and action dispatch through an injected callback.
- `AKGui.ahk` owns the AHK side of the settings WebView.
- `SettingsWindowBounds.ahk` owns the settings window bounds file and fits saved bounds into a current monitor work area.
- `defaultConfig.ahk` owns shipped configuration defaults.
- `ActionFormat.ahk` owns the action text (`Name(value, name=value)`, quotes, nested actions), the check of values against the parameter descriptions, the `window` parameter, and the parameter fields for the settings pages. Nothing else reads or writes this text; `ui/src/settings/actionText.ts` follows it.
- `ActionMigration.ahk` converts old "Hovered" action names at startup in `[HOTKEYS]`, tray settings, `automations.json` and `device-input-bindings.json`. Before a file changes, its copy goes to `settings-backups/` beside the config. A file that it cannot read stays as it is, and Logs says so.
- `DeviceInputWindow.ahk` owns the grouped device screen, separate diagnostics and K20 USB return windows, and one input backend per host. Selection does not stop other running devices. It defers device action calls to a timer.
- `DeviceInputSessions.ahk` owns independent input sessions, profile lifetime, per-source arming, source loss, and control routing.
- `DeviceInputBindings.ahk` owns checked-device binding rules, target matching, enable state, and the pending action queue without OS calls.
- `DeviceInputBindingsWindow.ahk` owns press-to-learn assignments for the selected input, named action choices, action value fields, and Save and use. It keeps the opened or learned source path when another screen changes the current selection. Send a key uses the existing `RemapKeyTo` action and offers single keys in a list.
- `WindowsDeviceInputBindingStore.ahk` owns JSON reads and complete-file replacement for `device-input-bindings.json` beside the active app config.
- `WindowsRawInputBackend.ahk` owns Raw Input observation, Windows device names, session data, merged input inventory, and error history for the device window.
- `WindowsHidInputBackend.ahk` owns present HID enumeration, read-only metadata, and separate asynchronous readers with separate buffers and cancellation state.
- `WindowsK20ModeBackend.ahk` owns the explicit K20 USB raw-mode request, checked device and firmware match, and saved manual USB recovery state.
- `K20InputProfile.ahk` owns K20 USB raw report decoding and held-button state. It has no OS calls or action dispatch.
- `DeviceInputProfile.ahk` owns keyboard, mouse button, wheel, and parsed HID control state without OS calls. It filters repeated presses, keeps held buttons per source, and marks reset releases.
- `WindowsHidReportParser.ahk` owns read-only HID capability reads and native report decoding. It keeps HID.dll loaded and frees each saved preparsed-data block after input stops.
- `HidUserProfile.ahk` owns profile validation, explicit bit fields, packet selectors, direction codes, absolute-axis steps, threshold buttons, and reset state without OS calls.
- `HidProfileWindow.ahk` owns profile drafts, report samples, bit candidates, and axis rule forms. Add learned button uses one stable bit from four reports in the same live session. It adds a draft only for an input with no standard fields. The draft keeps the sampled report ID and pressed value. Preview never sends HID output or changes K20 mode.
- `DeviceInputProtection.ahk` owns the in-memory main-keyboard proof. It does not block input or certify a driver.
- `DeviceInputProtectionWindow.ahk` owns the local main-keyboard check UI and the explicit unavailable state for ordinary key blocking.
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
- Group interfaces only by a nonzero Windows Container ID. Keep unknown groups separate by path. Never merge by product name or VID:PID. Keep exact interface paths and instance IDs for assignments and active source checks.
- Publish a new device inventory only after its path and handle rows are ready. Render the home list from one inventory snapshot. Block timer and nested home renders during GUI updates, then restore the previous Critical state in finally. A device can leave while a selection or profile window opens; skip paths absent from that operation's snapshot.
- Keep the main screen small: physical device choice, Start, Stop all, Stop device, named input, assignments, Profiles, Key protection, K20 return, and Diagnostics. Start adds a device; Stop all and app suspend stop all sessions. Profiles and assignments can use different inputs of one group. Keep paths and HEX in Diagnostics or the separate profile editor. Hide optional action values under More options.
- Standard keyboard and mouse sources use their own Raw Input handles and paths. Mouse selection is explicit; pointer motion cannot become an assignment. Standard HID parsing uses capability report IDs, link collections, usages, and data indices. Keep state separate for each report ID. Read signed relative values at their stated bit size. Keep absolute values as values; do not invent action steps or thresholds.
- Generic HID parsing does not guess vendor-page fields or value arrays. The profile editor can define explicit fields in reports up to 256 bytes: report ID, bit offset and width, signed value, button value, and an optional packet selector. Direction codes are explicit. Four report samples can suggest candidate bits but never save a rule. Match custom fields to current capability metadata and the reported device version. A mismatch keeps report preview available and leaves actions off until user review and save.
- Profiles support up to 128 fields and 64 axis rules. Absolute steps use a first-sample baseline, a positive unit size, optional wrap, and saved remainder. Threshold rules use center, dead zone, and release hysteresis. Stop clears threshold holds with synthetic releases. A burst over 64 steps stops the source and reports the rule name. Removed custom controls lose only their own assignments after a successful profile save.
- Device bindings match the checked path, OS instance ID, profile, and input layout. K20 keeps its physical USB instance and checked firmware. The version 2 file keeps assignments and an optional profile per path. Read version 1 K20 data without writing; convert it only after a successful save. Selection shows a group's assignments and keeps other sessions active. Editing disarms all actions; Cancel leaves them off until Start. Each queued action keeps its own source identity.
- Startup never enables actions or changes K20 mode. Start checks the selected input and starts input plus saved actions. Save and use enables saved actions after editing. Both wait for known held buttons to be released. Editing, learning, pause, source loss, app suspend, and exit disable actions and clear pending commands. Cancel leaves actions stopped. Reset releases must never call bound actions.
- Start can resume a pending K20 reader without another mode request only after fresh physical USB and firmware checks, before any observed disconnect. After a disconnect, finish the USB return first. Listing and app startup never request a mode change.
- Action labels and value fields come from `AKApp.GetAvailableActionDefinitions`; validate names with `IsActionAvailable`. New assignments store separate action names and parameter arrays; keep existing action strings readable. Run actions through `RunActionWithResult` outside HID callbacks and Critical polling. A failed action, full queue, or command older than one second stops device actions until Start. The queue holds at most 128 commands; the 25 ms dispatch timer handles at most eight commands or eight ms of work per turn.
- Input callbacks only queue learning results, named input labels, and format errors. Update native GUI controls and show user-facing errors from the flush timer.
- Raw Input parsing and direct HID polling keep Critical state while native parser data is in use. Dispatch actions only from the separate timer. Direct readers rotate with at most eight packets per reader and an eight ms soft budget per poll. Keep stopped reader buffers until cancellation completes. Removing one reader must not stop other readers.
- A main-keyboard proof requires a separate known local physical group and observed press/release of F6, F7, and F8 from its keyboard paths. RDP, missing identity, the same physical group, device loss, and stale proof cannot qualify. Loss or identity changes of the main keyboard or target clear the proof. Proof stays in memory and expires after 30 seconds.
- Ordinary key suppression remains unavailable. No driver, UAC helper, trial, or recovery watchdog is implemented yet. Do not present the primary-keyboard proof as working capture. The user accepts an external driver only if its device scope and recovery are suitable; the choice of a paid alternative is still pending. Interception's reconnect limit does not meet the recovery requirement.
- Closing the hosted home screen hides it and keeps active input working. Stop or the `PauseDeviceInput` action stops it. Closing Diagnostics only hides Diagnostics. Closing the standalone home exits its process. Keep include files free of startup statements so compiled and script hosts share the same window class.
- Raw Input device skips stay in a latest-scan count with at most five examples, separate from the event and error streams. Reports show the selected input result before the full inventory.
- Changes to plugin descriptors, action dispatch, or settings payloads must remain compatible across `AKApp.ahk`, `AKPlugin.ahk`, and `ui/`.
- A plugin action may set `trayLabel` in its descriptor to add an unsuspended tray command that still runs through central action dispatch.
- App suspend calls optional `BeforeAppSuspend()` plugin hooks before hotkeys suspend and optional `AfterAppResume()` hooks after hotkeys resume; hook failures are logged and shown without an AutoHotkey error window.
- `AKApp.RegisterInputRouter` registers one app-owned router and its binding owner. The native binder skips owned bindings, and saved hotkey changes refresh routed action strings.
- `AKApp.RegisterKeyLayout` registers one key layout (Swap Buttons Handler). While it is active, `BindHotkey` registers a configured hotkey on the physical keys that now send its key, one native variant per `HotIf` condition, and keeps the configured name as the binding key. `_turnOffHotkey` turns off every variant before it removes the binding. A moved hotkey runs its action with `_translatedRuns`, so `A_ThisHotkey` stays the physical name for actions that wait for the physical release. Overview right-button bindings and router-owned keys are not moved. Recorded hotkeys go through `LogicalHotkeyForRecording`.
- `AKApp.RefreshInputOwnedHotkeys` changes only native bindings whose router ownership changed, including the two app control keys. It must not reconfigure the router, rebind unchanged keys, rebuild settings, or run startup validation. Full settings changes can still use the full rebind path.
- Workspace input lets an alternate prefix own only eligible WASD cycles. Normal modifier events still pass through. The native backend tracks missed releases separately from observed releases.
- `AKApp.SetAppHotkeysSuspended` is the common suspend/resume path for manual suspend and hotkey recording. Recording also calls `SetInputRecording` to block new workspace ownership.
- Logical context cleanup must retain consumed key-up guards until the corresponding physical keys are up.
- A normal consumed key release must not rebuild native app bindings when router ownership is unchanged. Restore a deferred configured binding only after its old ownership and release guards end.
- Register and disable hotkeys in the recorded `HotIf` context, or explicitly in the global context. Do not inherit the caller's condition. Remove assigned-hotkey bookkeeping only after native disabling succeeds. A failed disable keeps its entry and diagnostic log.
- The optional workspace overview v2 supplies a native condition for its configured right-button gesture. Leave other gestures and windows alone. Use that same condition when disabling a binding. Only matching app control bindings need a condition update after plugin startup.
- Router contexts may have an injected foreground predicate. Physical seeding and temporary input loss cancel gestures without removing those context definitions; explicit close and disable still remove ownership.
- Stopping hotkey recording refreshes routed bindings, including the currently open overview context.
- Plugin debug overrides are stored in `[PLUGIN_DEBUG]`; missing plugin entries inherit `[GENERAL].DebugLevel`, and loaded plugins apply level changes without reload.
- `AKBase.outputDebugLine` applies the instance debug threshold before writing to either `OutputDebug` or the settings log buffer.
- Central action dispatch logs each action start at debug level with its hotkey plus active and hovered window context.
- `AKApp.GetActionProblems(text)` is the one check of an action: name, unknown or repeated parameter names, types, limits, options, required values, and nested actions. Saving hotkeys, tray settings, automations and device assignments, binding at startup, and each call use it. Save replies keep `error` and `problems` and add `parameterProblems` (`parameter`, `path` such as `handler.size`, `message`). At startup a hotkey with a wrong action is not bound and goes to Logs; the others work. An unchanged wrong hotkey does not stop the user from saving other settings.
- `_callActionHandlerWithResult` is the one place where `window=cursor` becomes a window handle, right before the action and for each nested action. Without a window there the action is skipped and logged. A handle that code passes in a parameter array goes on unchanged.
- Settings pages get `params` (keys of config fields), `target` and `firstArgChoices` of each action; `firstArgChoices` comes from the options of a required first parameter. The hints `defaultLabel`, `rowText`, `condition` and `choices` of a parameter are only for the form (`PLUGIN_API.md`). The callback `CheckAction(text)` runs `GetActionProblems` for a text that is not saved yet. The General page has the actions of `GeneralHandlers`.
- Central action dispatch catches runtime failures, logs full technical details, and shows a user-readable styled notification instead of allowing an AutoHotkey error window.
- `AKApp.RunActionWithResult` uses the same central dispatch and returns structured success or failure data while allowing a caller to suppress the visible failure notification.
- `AKApp.RunActionWithResult` preserves a returned action result map when it contains its own `ok` field.
- `AKApp.RunActionWithResult` accepts an optional parameter array as its third argument. This keeps values from GUI fields, including commas, separate from action-string parsing.
- `AKApp.GetAvailableActionDefinitions` returns registered action labels, descriptions, and parameter metadata for native action forms.
- `AKApp.GetAvailableActionNames` is the public source for complete automation action suggestions and validation.
- `AKApp.RegisterTrayMenuExtension` owns plugin tray submenus. Providers return menu item data and callbacks, and `AKApp` builds and refreshes the native menus when a submenu opens.
- `TrayIconActions.ahk` owns clicks and the wheel on the tray icon. Each gesture, alone or with one held modifier, is one `[GENERAL]` setting `Tray<modifier><gesture>` with `none`, `settings`, `overview`, or an action text as in `[HOTKEYS]`; `AKApp.SaveGeneralSetting` rejects an unknown action. By default a click shows the workspace overview and a double click opens settings. A click waits for the double click time only when that double click has an action. Windows sends no wheel messages to a tray icon, so wheel hotkeys are on only while the pointer is over the icon. The right button always opens the menu.
- Settings automation callbacks delegate through `AKApp` to the loaded `Automations` plugin and return JSON strings to the WebView.
- `[GENERAL] SettingsUi` picks the settings page: `legacy` (default) opens `includes/ui/settings.html`; `svelte` opens the build of the root `ui/` folder, `ui/dist/index.html`. Both are served from `https://ahk.localhost/` and use the same callbacks and `SettingsPageBridge` protocol. Compiled builds carry `ui/dist` as exe resources (the `Haribol: Build (EXE)` task builds `ui/` first). Without the build or the resources, AKGui logs a warning and opens the legacy page. The choice applies the next time settings open.
- `AKGui.ShowSettings` accepts an optional page ID and one-time page request so a tray command can open a specific editor without keeping forced navigation state.
- Remember the settings window's last normal outer screen bounds on close, normal reload, and exit. Never save a minimized or maximized frame. Store one validated value in `<config path>.settings-window.ini`, not in the settings form or main config. Restore on the saved monitor when it still intersects the window; otherwise use the pointer monitor or primary monitor. Fit the window into the work area, including negative monitor coordinates and a smaller screen.
- `AKApp` calls `OnPluginsReady()` once after all dynamic plugins and their actions are registered, before hotkeys are bound.
- Plugin creation, configuration, and `_init()` failures stay inside `AKApp.AddPlugin`: report the error without a modal dialog, do not publish the failed instance, and continue loading other plugins and binding hotkeys.
- Disabled plugins have no related settings page, navigation item, or search result. The common Plugins page remains available. Apply this rule immediately after a saved disable, even when runtime shutdown still needs reload.
- Synthetic Workspaces settings use a lightweight descriptor and one app-owned state store while enabled. Reading settings must not construct the window engine or load disabled workspace state. The loaded plugin shares that store through its persistence service.
- Refresh existing settings after startup and on reopening without activating it during a background refresh. Preserve the current view and edits; move to Plugins only if the selected plugin page was disabled.
- Automatic debug settings open only after dynamic plugins and hotkey binding finish. Do not create a visible settings window from the app constructor while workspace restoration is still running.
- Plugin startup reports its current step until success or failure. Synthetic Workspaces must not appear stopped while its constructor or initialization is still running.
- Hotkey binding and rebinding must not clear startup logs. Keep technical startup errors until the user clears the log.
- The optional `--startup-trace` argument writes startup stages, full startup errors, and a completion marker to stdout for a diagnostic launch. No flag means no extra stdout output; trace output failures must not stop startup.
- Workspace settings callbacks accept only a typed appearance request, a reset workspace ID, or the `overview`/`restore` command allowlist. Return safe status data without native handles or private paths; run window actions through central dispatch.
- The workspace settings snapshot includes cached exclusion counts by reason while the plugin runs. This does not start window discovery from settings.
- Workspace window actions leave the settings WebView callback before execution. `AKGui` accepts one request ID, runs the command from a one-shot timer, rechecks availability through the app method, and posts the real result through a typed WebView message. A queue reply is not action success. Closing settings cancels a queued request; an already-running request stays busy until completion and cannot reply to a replacement view.
- Workspace action availability follows the current runtime, not only the saved plugin-enable switch. A pending disable must not remove recovery before reload.
- A busy workspace engine or overview command gives Open overview a fixed retry message. Busy alone does not disable Open overview or Restore all windows. If the action fails, use the new availability and safe status before the generic error. Keep raw error details in Logs.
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
- `tests/DeviceInputProfileTests.ahk`, `tests/DeviceInputRoutingTests.ahk`, and `tests/DeviceInputBackendTests.ahk` check prepared events, fake sessions, and packet buffers without device access. They do not replace the manual hardware checks.
- `tests/InputRouterTests.ahk` checks context priority, binding order, stable and release commits, pass-through, physical repair, and cleanup with fake input.
- `tests/SyntheticWorkspacesInputIntegrationTests.ahk` checks configured action ownership, plugin/router/service dispatch, recording hooks, and failure cleanup.
- `tests/AKAppTests.ahk` checks settings bounds with fake monitor areas and window states and a test-owned settings bounds file.
- Load-check the complete app with `/Validate /ErrorStdOut=UTF-8 /include tests/CliWarnings.ahk Haribol!.ahk` without starting its UI or services. Reject any warning output.

## Child DOX Index

- [`ui/AGENTS.md`](ui/AGENTS.md): settings WebView frontend and bundled frontend dependencies.
