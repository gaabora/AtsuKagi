# Device Input Plan

## Goal and scope

Give each input device its own controls and action bindings. The same key on two devices can run two different actions.

Start with internal Haribol events. Add output to other apps later. Internal virtual buttons do not need a virtual OS device or a kernel driver.

Support standard keyboard, mouse, and HID input first. Add device profiles for data that needs a custom format. Treat MIDI as a separate input and output protocol.

This document owns device identity, device input, report mapping, capture modes, input recovery, and future MIDI support. Workspace commands remain owned by the workspace plans.

## Current prototype

- ✅ Add a standalone AHK v2 window in `DeviceInputPrototype.ahk`.
- ✅ Share the native window through `includes/DeviceInputWindow.ahk`. Keep `DeviceInputPrototype.ahk` as the standalone observer launcher and add `plugins/DeviceInput.ahk` for app action bindings.
- ✅ Keep Win32 Raw Input calls in `includes/WindowsRawInputBackend.ahk`.
- ✅ Add `includes/WindowsHidInputBackend.ahk` for present HID interface enumeration, metadata, and direct asynchronous input reads.
- ✅ Show Windows device names when available and stable row numbers for the current window. Keep VID:PID, usage, session handle, and device path in selected-row details and reports.
- ✅ Observe keyboard down/up events, mouse buttons and wheel data, and HID report bytes. Keep scan-code flags, including E0 and E1.
- ✅ Add manual recording start/pause, a device filter, refresh, and clipboard reports. Watch selected starts recording that row and clears old events.
- ✅ Refresh devices every second and after registered device-change events. Keep disconnected rows, mark new and returned rows, and pause recording when the watched path leaves.
- ✅ Add Find by unplug. Save the connected paths when the search starts, mark rows that leave, and keep the marks after they return.
- ✅ Add Find by button. Show all candidate sources with input counts and wait for a manual choice. Do not select the first source automatically.
- ✅ Exclude standard mouse input by default. Keep mouse input and mouse movement as separate options.
- ✅ Show separate Raw Input and HID interface counts, a Listed by column, process session ID, console session ID, and an RDP notice.
- ✅ Add Read HID for one selected interface. Use read access with sharing and overlapped ReadFile; keep pending buffers until completion after cancellation.
- ✅ Keep the last 100 backend errors in reports, even when visible events are cleared. Keep Raw Input device skips in a separate latest-scan count with at most five examples, not in the event stream.
- ✅ Put the selected input result first in reports. Include direct read request count, received packet count, and elapsed time when the read stops.
- ✅ Add explicit K20 USB mode control in `includes/WindowsK20ModeBackend.ahk`, with a checked target and firmware, a saved recovery record, and manual USB return controls. Report version 3 includes mode and recovery state.
- ✅ Add `includes/K20InputProfile.ahk` for named button and wheel events from checked K20 USB raw reports. Keep byte parsing and held state separate from Windows calls and action dispatch. Report version 4 includes control IDs and a separate raw report history.
- ✅ Add a native binding editor with input learning, named actions, value fields, and Save and use. The user confirmed that the simple K20 screen and assignments work. Detailed failure checks remain open.
- ✅ Add a shared screen for standard keyboards, mouse buttons and wheels, standard HID controls, and the checked K20 profile. Show names, input types, Refresh, and last named input. Keep the full inventory and HEX in Diagnostics.
- ✅ Add `includes/DeviceInputProfile.ahk` for control state and `includes/WindowsHidReportParser.ahk` for read-only Windows HID parsing. Use capability data and data indices, with no guessed vendor fields. These new paths still need device checks.
- ✅ Store assignments per input path in version 2 of the binding file. Read existing K20 records and convert them only after a successful save. Report version 7 includes active sessions, input identity, profiles, and raw packet history.
- ✅ Add a separate HID profile editor with explicit bit fields, optional packet selectors and direction codes, four report samples, and draft-only bit suggestions. Add absolute-axis steps and threshold buttons with dead zone and hysteresis. The new editor still needs hardware checks.
- ✅ Add Send a key to the assignment editor and a draft button from four samples for HID inputs with no standard fields. These features use the Windows input APIs and do not install a driver.
- ✅ Group input collections by Windows Container ID. Keep unknown groups separate. Add independent active sessions and HID readers. Selecting another device keeps running sessions active; Start adds a group and Stop device stops only that group. These paths still need hardware checks.
- ✅ Add a local main-keyboard proof with a separate physical group, observed F6/F7/F8 press and release, a 30-second limit, and invalidation after loss or identity change. This is preparation only; ordinary key suppression is not implemented.
- ✅ Fix device-list refresh races after sleep or reconnect. Publish complete inventory rows, render from one snapshot, and prevent nested home updates. Selection and profile opening skip missing paths. Sleep and Bluetooth reconnect still need a manual check after this fix.
- ✅ Use direct device instance IDs for USB parent lookup. Include parent IDs and CONFIGRET codes in lookup errors instead of treating a failed lookup as a Bluetooth connection.
- ✅ Keep SetupAPI and CfgMgr32 loaded for the script lifetime. Unloading them between native calls can invalidate device-node IDs and cause `CR_INVALID_DEVNODE` (5).
- ✅ Confirm K20 USB firmware lookup, raw-mode switching, and direct input on Windows 10.0.19044, AHK 2.0.24 x64, with admin rights in local session 2. Firmware was `HUION_T21h_230511`; the report contained 54 packets with report ID 8 and length 12, with no backend errors. The user confirmed normal keys returned after the USB recovery steps.
- ✅ Confirm K20 raw input with normal rights in local session 2: the user's report showed `admin=0`, 115 direct HID packets, and no backend errors. The earlier normal-mode report also showed keyboard and HID input with normal rights after USB recovery.
- ✅ Confirm named K20 controls through Direct HID with normal rights. The user's version 4 report showed all 19 button IDs, 20 presses and 20 releases, 28 positive and 18 negative wheel steps, 101 received packets, no backend errors, and no queue drops. Wheel reports preserved held buttons; repeated button masks did not add presses. The final held mask was zero.
- ✅ Confirm held-button reset on pause and USB disconnect. Pause released buttons 11, 15, and 16 with marked reset events. A separate disconnect report released buttons 14, 15, 17, and 18 after Windows error 1167, stopped recording, cleared the profile, and left a zero held mask. USB recovery stayed pending with disconnect recorded.
- Physical checks remain open for named controls through Raw Input, physical button positions and wheel direction, RDP input, Bluetooth, Flirc, and recovery after app restart or failure.

Run `DeviceInputPrototype.ahk` with AutoHotkey v2 for standalone observation. Open Device input from the Haribol tray menu for action bindings. Both use the same native window class. Input readers only observe input. K20 mode control is a separate explicit action that can stop its normal shortcuts. The device code does not change drivers or request admin rights. User-selected Haribol actions keep their normal app behavior.

Raw Input registers keyboard and mouse collections plus the HID usages found in its own device list. A separate SetupAPI scan lists present HID interfaces exposed by Windows, including interfaces absent from the Raw Input list. Auto refresh updates both scans. If an entire scan fails, keep its previous list and report the failure. An interface that cannot be opened for metadata stays listed with an error.

The Listed by column in Diagnostics shows Raw Input, HID list, or Raw + HID. Merge these inventory rows only by the full interface path, ignoring case. The home screen groups those rows by Windows Container ID. Unknown containers remain separate. Do not merge or group by name or VID:PID.

HID list means an interface was found, not that it can be read. Some collections reject access or produce no input. A vendor collection can use a custom format. The prototype does not claim full HID, Bluetooth, or K20 support.

### RDP and Windows sessions

Show the process session, the active console session, and remote-session state in the window and report. These values can explain why physical PnP devices and the Raw Input list differ. Admin rights do not join sessions or add missing Raw Input sources.

In RDP, start with Find by unplug to find a physical device in the HID interface list. Read HID is a separate attempt to open its reports from the current session. Windows or a vendor driver can still deny that read. Do not stop a service, move sessions, or change a driver as an automatic fallback.

### Direct HID input

1. Select a connected row marked HID list or Raw + HID. Use its name, unplug marks, path, and VID:PID to check the target.
2. Click Read HID. The prototype opens only that collection with GENERIC_READ and shared read/write access. It does not request write access or send feature/output reports.
3. Read the input report length from HID capabilities. Use one overlapped ReadFile request at a time. Poll its completion without waiting on the GUI thread. Do not poll HidD_GetInputReport.
4. Press buttons or turn the dial. Events are marked Direct HID. Do not also record Raw Input events from the same action while this route is active.
5. Pause recording, select a different source, start a find operation, or exit the host to cancel the read. Closing the standalone window exits it; closing the hosted window only hides it. Keep pending OVERLAPPED and report buffers until the canceled request completes. Retired requests are checked without blocking the GUI.
6. On device loss, stop the read and keep the row for diagnosis. Reconnect requires an explicit new recording action.
7. If open, capability lookup, or input reading fails, show the error and keep it in the report. A successful open with no received packets is still not proof that this interface carries the requested buttons.

Watch selected uses Raw Input if that exact path is listed there; otherwise it starts direct HID reading. Read HID selects the direct route even for a Raw + HID row. Watch all records Raw Input sources only and does not open all HID devices.

K20 USB raw input was confirmed on its vendor collection with the firmware and Windows setup listed above. In normal firmware mode, other collections may carry its controls. Try input collections one at a time. Standard keyboard and mouse interfaces may be owned by Windows. If direct access is denied or sends no button data, keep the report before choosing a different backend.

### K20 operating modes

The [Linux K20 driver source](https://github.com/torvalds/linux/blob/master/drivers/hid/bpf/progs/Huion__KeydialK20.bpf.c) describes firmware mode and raw/tablet mode. Firmware mode sends buttons on the keyboard collection and dial events on the multi-axis collection. Raw mode sends controls through the vendor collection with report ID 8 and a 12-byte report; the other input paths become silent.

Zero packets on the vendor collection alone does not prove that the input reader failed. The prototype does not infer device mode from zero packets. It confirms raw input only after a direct report with ID 8 and length 12. VID:PID alone is not a safe match for mode commands.

The [huion-switcher source](https://github.com/whot/huion-switcher) uses string 201 for firmware and string 200 for raw mode. String 200 changes device state even though the API name says read. Do not probe descriptor indices during listing or generic input reading. The Windows adapter uses `HidD_GetIndexedString` with a 252-byte buffer. This access path was confirmed on the K20 USB setup listed above. It does not try other indices or replace a driver if access fails.

The user accepted physical USB return. No software return command is confirmed. Pause, closing the mode window, and exiting the prototype do not restore normal K20 input. A failed string 200 response also leaves mode unknown, because the device may have received the request.

### K20 raw-mode workflow

1. Connect K20 by USB and click Start. One matching K20 is selected for you. If several are connected, select the one you want. The screen states that normal-key return needs USB unplug and K20 power off.
2. Start checks the physical USB parent, actual HID IDs, product name `Huion Keydial_K20`, vendor collection, and firmware string 201. Firmware must match `HUION_T21h_` plus a six-digit date. It opens the reader and saves the target and pending return flag in `DeviceInputPrototype.k20-recovery.ini` before requesting string 200. A failed check or save sends no mode request.
3. Press buttons and turn the wheel. Only report ID 8 with 12 bytes confirms raw input. Diagnostics contains the interface list, events, HEX, and Copy report. A failed mode response can still require USB return.
4. To return, click Restore K20 keys. Unplug USB, turn K20 off, reconnect to the same port, turn it on, and check its normal keys. Click Keys work now. Confirmation needs an observed disconnect, the saved path and physical USB parent, and the user's normal-key check. Keep the record file after clearing its pending flag.

Stop cancels input and actions; it does not restore normal keys. Start can resume reading before a disconnect, with fresh USB and firmware checks and no second mode request. After a disconnect, finish normal-key return first. App startup never changes mode or enables actions. If disconnect happened while the app was closed, repeat the return steps with the window open. An unreadable record blocks new mode requests. The confirmed USB result does not prove support for other firmware, Bluetooth, or every Windows session.

USB parent lookup uses `CM_Get_Device_ID_Size`, `CM_Get_Device_IDW`, and `CM_Get_Parent` on the selected device node. It does not depend on the optional name-property reader. A failed lookup reports the API result and visited IDs. A USB mismatch reports the actual USB parent ID. These cases do not prove Bluetooth use. Once USB identity is checked, the report keeps its ID and selected path even if later firmware access fails.

The Windows backend uses `#DllLoad` with system DLL paths to keep SetupAPI and CfgMgr32 loaded until script exit. Device-node IDs need the same loaded library state across calls. A read-only native lookup reproduced error 5 when the DLLs were loaded and unloaded for each call; keeping them loaded let the same node return its ID. The user's AHK report then confirmed USB identity, firmware lookup, and raw input.

### K20 named controls

Click Start to check K20 and read its raw controls. Diagnostics also permits Read HID or Raw Input observation of a checked vendor path. Only the active recording route supplies named events, so a packet is not decoded twice.

The profile requires the checked path, a supported firmware ID, product name `Huion Keydial_K20`, IDs `256C:0069`, vendor usage `FF00:0001`, and 12 input bytes. It accepts report ID 8 with header bytes 2 and 3 equal to 1. Unknown headers, button bits, wheel codes, and report types stay as HEX with an Unknown K20 report label. No commands are sent by the profile.

The button packet type is E0. Its three button bytes are read as a little-endian mask with 19 known bits. Each changed bit emits one event; releases come before new presses in a combined update. Unchanged masks do not emit repeat presses. The first mask is compared with all buttons released. The wheel packet type is F1; code 1 means a relative step of +1 and code 2 means -1. Code 0 emits no step. Wheel reports do not replace the held-button mask. Equal consecutive wheel reports remain separate steps.

Examples in the Input column:

```text
K20.Button01 press value=1
K20.Button01 release value=0
K20.WheelPositive step value=1
K20.WheelNegative step value=-1
```

Button IDs run from `K20.Button01` to `K20.Button19` in report bit order. These names do not state a physical key position or a keyboard shortcut. Wheel direction names follow the signed protocol value; clockwise and counterclockwise labels need a physical check. The event object keeps `path`, `tick`, `controlId`, `state`, `value`, `synthetic`, and `reason`. The profile only emits controls. The separate binding layer can route real events to app actions when enabled.

Pause, source changes, device loss, profile changes, relevant backend errors, and exit clear held buttons. Reset releases have `synthetic=true` and a reason; the Input column marks them as reset. Clearing the visible event history keeps held state and clears the raw report history. It does not invent new presses for keys that are still held.

Recognized packets produce named events in the main list. Idle and repeated button-state packets stay only in raw history. Copy report keeps the last 400 K20 packets separately under K20 RAW REPORTS, including unknown packets. Both Windows input backends copy report bytes before the source buffer can be reused. The decoder has no OS calls, so the same profile logic can move to a future native backend.

The user's version 4 report confirmed all 19 button IDs with press and release events, overlapping button holds, separate positive and negative wheel steps, and wheel movement while a button stayed held. Raw history and named events also showed that repeated held-button masks did not add new presses. This check used Direct HID with normal rights; the final held mask was zero.

The user also confirmed reset releases with held buttons during pause and USB disconnect. The disconnect report showed Windows error 1167, four marked reset releases, stopped recording, no active profile, and no held buttons. The saved USB return flag stayed set until the separate recovery workflow is finished.

Remaining manual checks: resume or reconnect and check a fresh press. Check named events through Raw Input, unknown report handling, physical key positions and rotation direction, and main-keyboard separation while the K20 profile is active.

### Device action assignments

✅ The normal screen shows device name and input type, Refresh, Start, Stop, last named input, and saved assignments. Full inventory and capture tools are in Diagnostics. The editor learns a real press or wheel step and uses named actions plus value fields.

1. Open Haribol tray > Device input > Open device controls. Select the input and click Start. One connected K20 button interface can be selected for you; other inputs need a manual choice.
2. Click Add assignment. Press a button on the selected device or turn its wheel. Choose an action. Fill in its values if needed. Optional values are under More options.
3. Click Save and use. Release held buttons. The assignment is active. Select its row and click Change to edit it. Remove clears that row.

Example: choose Go to desktop and enter `2` in desktop Number. Do not write `GoToDesktop(2)` in the editor.

Opening the editor stops actions and clears pending commands. Save and use enables actions; Cancel leaves them stopped until Start. Stop, app suspend, device loss, failed actions, and stale or full command queues disable actions. Resume needs Start. Closing the hosted home screen keeps running input active. Closing Diagnostics only hides it. Stop does not restore normal K20 keys; use Restore K20 keys.

Several inputs can be active at the same time. Windows Container ID groups inputs of one physical device; unknown inputs stay separate by path. Changing the selected group shows its assignments and keeps other sessions running. Start adds supported inputs of that group. Stop device stops that group; Stop all and the tray stop action stop all sessions. A K20 group uses the checked vendor profile rather than recording its silent keyboard inputs. The current mode/recovery controller supports one K20 raw-mode target at a time; other standard devices can run beside it.

Keyboard input uses its Raw Input source path, scan code, virtual key, and E0/E1 flags. Repeated key-down packets do not repeat an action. Mouse input supports five buttons and both wheel axes; pointer motion cannot become an assignment. Normal keys and mouse input still reach other apps. A main-keyboard event cannot enter another source's assignments. Flirc keyboard input can use this path, but a physical check is still needed.

Standard HID parsing uses capability data and `HidP_GetData` to match report IDs, link collections, usages, and data indices. Button state is kept per report ID. Relative fields produce signed direction events. Absolute values can feed saved axis rules. Vendor fields need explicit user rules. Reports over 256 bytes and native value arrays remain outside the parser. K20 keeps its separate checked mode and USB return rules.

The plugin creates one input backend when first opened. Use the source script or a new compiled build; an older EXE does not contain these changes. Do not hand-edit generated `dynamicPlugins.ahk`. The standalone viewer cannot assign app actions.

`device-input-bindings.json` beside the active config stores schema version 2 and a map of records. Each keeps its path, OS instance ID, input layout, assignments, and optional user profile. K20 uses its checked USB instance and firmware. Version 1 records become version 2 only on a successful save. Actions store names and parameter arrays; old action strings remain readable. A complete pending file replaces the destination after writing succeeds. Failed pending data is kept. Invalid files block saves and actions and are not overwritten. Runtime enable state and main-keyboard proof are not saved. Git ignores binding and pending files.

Real events enter a separate queue. A 25 ms timer calls `AKApp.RunActionWithResult` outside input callbacks, with at most eight commands or eight ms of work per turn. A full 128-command queue, a command older than one second, or a failed action disables actions. Synthetic reset releases never run assignments. The exact checked target must match; another device or USB port cannot inherit assignments. Window actions use normal active or hovered window context when called.

✅ Basic K20 use is confirmed by the user. New checks: keep existing K20 assignments through version 2 saving; assign different actions to the same key on two keyboards; check Flirc, media buttons, a standard HID button, signed relative fields, and multiple report IDs. Switch devices and restart to check separate records with actions off. Check unknown formats, invalid files, target mismatch, Cancel, Stop, disconnect, suspend, and action failures. Also check action values, text with commas, both wheel directions, Change, Remove, and K20 USB return. These checks remain open.

### Find a device by unplugging it

1. Open Diagnostics and click Find by unplug. This pauses recording and saves the current connected paths.
2. Unplug the device or disconnect its Bluetooth link. Wait for the next list update or click Refresh devices at the top left.
3. The rows stay visible. Their Connection column shows Disconnected and Found by shows Unplugged. The first found row is selected and brought into view.
4. Reconnect the device. A row with the same path shows Reconnected and Unplug + return. If the path changed, a separate row shows New; do not assume it is the same device based only on its name.
5. Select a connected device row and click Watch selected, or use Read HID for an explicit direct read attempt. Press buttons or turn the dial. Click Pause recording, then Copy report.

One physical device can have several input rows. Try another marked input row if the first row sends no events. Refresh keeps the rows and selection; it does not clear the evidence of an unplug.

### Find a device by its input

Click Find by button and press a button on the device. Raw Input candidate rows show Button input and a count. Select the correct source and click Watch selected to record. The search stays active until a recording starts or Stop finding is clicked. No source is selected automatically. This search does not open HID interfaces; use Find by unplug and Read HID when a source is absent from Raw Input.

Keyboard and mouse release events do not add candidates. Standard mouse and pointer input is excluded unless Include mouse input is checked. Watch selected enables that option when a mouse row is chosen on purpose. Include mouse movement also requires mouse input to be allowed.

A vendor HID report can still come from mouse software or from a device that sends data while idle. Input counts show active sources, not proof that the user pressed a button. Use Find by unplug when the source is unclear.

Windows can provide a generic name such as HID Keyboard Device. The row number and unplug marks help tell such rows apart. Name lookup is read-only and stays inside the Windows backend. It uses device properties and a limited parent search, with a type label if the name is not available.

The window keeps the last 400 events. A pending queue holds up to 400 events and counts further dropped events. Raw Input HID packet previews show up to 32 reports and 256 bytes per report. Direct HID previews show up to 256 bytes per report. Clipped previews are marked. The backend error list keeps the last 100 entries and limits identical repeated messages to one per five seconds. Clearing events keeps this error list. Logs stay in memory until the user copies a report.

Raw Input device skips are separate from both streams. Each scan keeps its returned device count, skipped count, and at most five examples with the device type and failed API stage. A Windows error code of zero stays visible as zero; do not invent an access-denied reason. Repeated device skips must not fill the event list or replace direct HID errors.

Report version 7 includes SELECTED INPUT, K20 mode, active sessions with group and source identity, held controls, user field and axis counts, and the last 120 HID packets per active source. Diagnostic K20 observer history stays separate. Direct readers count ReadFile requests and received packets. A successful open with zero read requests is different from a read that received zero packets.

Session handles and row numbers are for diagnosis only. HID rows without Raw Input use handle 0; direct events use their path. The window updates handles after a reconnect and does not restart a lost source. Path and VID:PID alone are not a complete long-term identity. Standard parsing, explicit vendor fields, OS container grouping, parallel readers, and the checked K20 profile are present. Safe ordinary-key capture remains open work.

## Shared input model

Use this flow:

```text
OS input backend -> device event -> device profile -> internal control -> binding -> Haribol action
MIDI input backend -------------> device event -----------------------> binding -> Haribol action
                                                                            |
                                                          future keyboard or MIDI output backend
```

- A device event carries a device identity, connection session, source type, monotonic time, control code, value, and press/release/repeat state where available.
- A control can be a button, dial step, absolute axis, or relative movement. Keep axes as values until a rule turns them into steps or gestures.
- A device profile turns source data into named controls, such as `K20.Button01`, `K20.DialClockwise`, or `Remote.Play`.
- A binding connects a control or a recognized gesture to an action. Use `AKApp.RunActionWithResult` for app actions and its central error handling.
- Internal control IDs are separate from AHK hotkey strings and OS key codes.
- Keep pressed keys and modifiers per device. Cross-device chords must be an explicit binding choice.
- Clear held controls and gesture state on disconnect, suspend, backend failure, or profile change. Cancel pending holds and send release events to affected bindings.
- Tag app output and prevent it from triggering the same input rule again when the backend can identify it.

Example: a dial step can switch a workspace directly. It does not first need to send F13 and then catch F13 through a global hotkey.

## HID profiles and learning

✅ The profile editor and axis rule engine are implemented. Hardware checks remain open.

Open Profiles for the selected device. Select its HID input and click Read for preview. Add a HID field with a name, report ID, bit offset, bit width, and type. Bit offsets include the report ID byte, so the next byte starts at bit 8. Signed fields use two's complement. A packet selector can match one byte, such as byte 1 equal to 224. Leave selector byte at -1 when it is not needed. Relative direction codes are optional and explicit.

The four sample buttons capture released, pressed, released again, and pressed again reports from the same live session. If exactly one stable bit matches and the input has no standard fields, Add learned button creates a draft with the sampled report ID and pressed value. Review it and click Save profile. If several bits match, use Add HID field to review them. Counters can still match. Profiles support up to 128 fields, 64 axis rules, 32 bits per field, and 256 report bytes. K20's checked built-in fields cannot be replaced in this editor.

For an absolute axis, move it once and open Add axis rule, or select a custom absolute field. Steps need Units per step; the first value only sets the baseline. Wrap range is optional. Threshold buttons need Center, Dead zone, and Release margin. Example: center 0, dead zone 100, margin 20 presses above 100 and releases at 80 or below. Positive and negative buttons are separate controls. An axis burst over 64 steps stops its source and reports the rule.

Save profile stops the edited input. Click Start on the main screen, then Add assignment and move or press the new control. Saving uses the complete-file replacement rule above. Input metadata and reported device version are saved with custom field rules; a mismatch keeps preview available and leaves actions off until review and save. Deleting a custom control removes its own saved assignments only after the profile save succeeds.

Still needed: check real vendor packets and multiplexed selectors, direction codes, first-sample axis state, dead zone, hysteresis, wrap, held threshold reset, failed saves, and input format mismatch. Preview and profile edits must not change drivers or write device reports.

1. Select a physical device and an input collection. Standard collections use the common keyboard, mouse, or HID parser.
2. Read the HID report descriptor where the OS allows it. Use report IDs, usage pages, usages, bit offsets, sizes, ranges, and signed values to read fields.
3. Record idle data, press and release a button, then repeat. For a dial, record turns in both directions.
4. Show which fields changed. Ignore counters and other changing fields only after repeated samples confirm their role.
5. Let the user name the control and check its press, release, hold, repeat, or dial behavior before saving.
6. If a report uses a vendor format, allow a device profile with an explicit field rule. Do not guess that every changed byte is a key.

Profiles must match report layout and device version where available. A USB profile must not silently apply to a different Bluetooth layout. Keep unknown reports available for diagnosis.

For Flirc, keyboard events represent its stored IR-to-key assignments. Two remote buttons mapped to the same key cannot be told apart from that key alone. Learning original IR codes would need a separate supported Flirc interface.

For K20, check USB and Bluetooth separately, with the Huion software active and inactive. Do not assume that keys sent by vendor software keep the physical device identity. A shared vendor service can also serve other Huion products.

## Device identity and primary keyboard

- Group input collections by physical device using OS identity data. One device can expose several keyboard, mouse, and vendor collections.
- Store VID:PID with serial number or other stable OS identity when available. Do not select a device by VID:PID alone.
- If two devices have no unique stable ID, ask the user to identify them again. Never apply a blocking rule to an uncertain match.
- Let the user select a primary keyboard and confirm it by typing a short prompted sequence on that keyboard.
- Check that it is a different physical device from the capture target. A second collection from the same keyboard is not a recovery device.
- A count of keyboard entries, a virtual keyboard, or an RDP input source does not prove that a local recovery keyboard works.

## Capture modes and admin helper

For supported inputs, click Add assignment, use the device button, choose Send a key, and select a key such as Enter or F13. Haribol sends one press to the active app through its existing `RemapKeyTo` action. Windows may block this output to apps running with higher rights. Windows still receives any normal key sent by the hardware. K20 raw mode changes the hardware output in its firmware. Other devices can use this approach only if their own firmware offers a similar mode and an input path remains open.

Ordinary key suppression is not implemented. Key protection currently checks only a separate main keyboard in the local session. Press and release F6, F7, then F8 on that keyboard. The proof expires after 30 seconds and clears on disconnect or identity change. The same physical group and unverified or virtual input cannot qualify. No UAC helper, trial, heartbeat, or kernel fail-open path is claimed by this check.

The user accepts an external driver if recovery and scope are suitable. Interception was not selected because of its documented reconnect ID exhaustion. The signed Windows Keyboard & Mouse Filter alternative has a one-hour demo and a paid full version. The user decision about that dependency is pending. No driver was installed or enabled. This stage remains open until a suitable driver, helper, trial restore, and failure checks are complete.

| Mode | Behavior |
|---|---|
| Observe | Read events. Keep normal input active. This is the normal prototype mode. K20 raw mode is a separate explicit action. |
| Bind and pass | Run Haribol actions and keep normal input active. |
| Bind and block | Run Haribol actions and suppress supported normal input from the selected device. Require a working recovery path. |
| Device-specific takeover | Use a known device adapter when vendor software or a conflicting collection must be stopped. Show the exact affected device and software first. |

Raw Input can identify sources but cannot suppress a selected keyboard globally. Do not join a low-level keyboard hook to Raw Input by timing and present that as reliable device blocking. The self test of the Rust core measured why: the hook must answer before Raw Input tells of the key, and a key that the hook holds back never comes to Raw Input (see "Device input backends" in `native/AGENTS.md`).

Disabling a PnP device can also stop the raw reports that Haribol needs. Stopping a vendor service, disabling a keyboard child collection, and disabling a whole USB or Bluetooth device are different operations. A device adapter must prove that its read path stays active before it offers takeover. Do not replace or remove drivers as a generic input method.

Keep the main app at normal rights. Start a small helper through UAC only for a selected operation that needs admin rights. Canceling UAC leaves the old state active. Reading input does not need a general admin restart.

The helper must accept a small set of commands through access-controlled local IPC. Recheck device identity and the protected primary device in the helper. Do not accept arbitrary commands, executable paths, class-wide filters, or a user-supplied shell command.

## Recovery rules before blocking

1. Confirm a separate primary keyboard with recent input. Confirm the target and every affected collection.
2. Start recovery before changing the input path. Keep exact device IDs and old states in a recovery record. Change only the selected device scope.
3. Use a short trial that restores the old state unless the user confirms. The helper watches app heartbeats and primary-keyboard presence. Capture must release on app failure, primary-device loss, or helper connection loss.
4. A driver-based capture path must pass normal input when its owner connection closes. An app watchdog alone cannot cover helper or driver failure.
5. Keep a mouse-accessible release control and a recovery action on the protected keyboard. Do not rely only on a key from the captured device.
6. Recheck identity, primary input, and recovery after reconnect or sleep. Do not restore blocking automatically from a stale handle.
7. Check and repair pending recovery records at the next helper start. Do not enable a device that was disabled before Haribol changed it.

Do not offer a blocking or PnP takeover mode until recovery works for that backend. Keyboard presence alone cannot guarantee recovery from every hardware or OS failure.

## Future output and platforms

- ✅ (Rust version: hold, double press and combinations; a dial step can end a combination) Start gestures with explicit rules for tap, hold, double tap, button chords, and dial movement. Add only the gesture types needed by real devices.
- MIDI input becomes internal controls: Note On/Off, CC, and other supported messages. Handle Note On with zero velocity as Note Off. Keep channel and endpoint identity.
- MIDI output is separate from input. A virtual MIDI port and a virtual HID keyboard are different features. Prevent routes that feed output back into themselves and release held notes when a route stops.
- Sending a key to an app and creating a visible virtual keyboard are separate operations. Add OS devices only when an output use case needs them.
- Windows adapters may use Raw Input, available HID access, a supported keyboard filter, and a narrow admin helper. Check the actual Windows version and driver support.
- macOS adapters must check IOHID access, input permissions, and available device capture. Linux adapters must check evdev, hidraw, permissions, and uinput where output is needed.
- HIDAPI is an option for accessible USB/Bluetooth HID reports. It is not a common API for global keyboard suppression or MIDI.
- C++ or Rust can own the future portable control and binding engine. Keep OS calls, device access, privilege changes, and output behind separate adapters. Choose the language after the input prototype shows the needed APIs.

## Delivery and checks

✅ Automated checks cover portable key state, HID fields and axes, main-keyboard proof, per-source action queues, editor source ownership, and native packet buffers in `tests/DeviceInputProfileTests.ahk`, `tests/DeviceInputRoutingTests.ahk`, and `tests/DeviceInputBackendTests.ahk`. These 36 checks use prepared data and fake services. They do not access real devices, change K20 mode, or prove hardware recovery. The main app and standalone launcher also pass a warning-free load check.

1. **Observe real devices:** use the current prototype with Flirc and K20. Check names and generic-name fallback, list refresh with recording paused, unplug and return marks, stable row selection, manual source choice after button search, default mouse exclusion, source separation, down/up events, dial data, and USB/Bluetooth differences. Compare session data and both source counts in RDP and at the console. Try Read HID on selected K20 input collections; check access-denied errors, packet bytes, no duplicate Raw Input events, idle GUI response, pause, switching between readers, unplug during a pending read, reconnect, error report retention, and exit. Check K20 firmware lookup, rejected targets, no mode request on failed checks or recovery-save failure, report 8 after a raw request, failure with unknown mode, USB return, and pending recovery after app restart. Check normal typing throughout. Pending physical check.
2. **Create internal controls:** ✅ Add standard controls, vendor bit fields, editable profiles, axis rules, OS physical grouping, and several active sources. Implementation is present; manual checks remain for real packets, axis rules, parallel devices, source isolation, and disconnect recovery.
3. **Run actions:** ✅ Connect K20 and standard controls to central actions with saved per-device records. Basic K20 use is confirmed. Check generic paths and version 1 data conversion. Check that the main keyboard cannot trigger another device's assignments. Check suspend and failure cleanup.
4. **Add safe blocking where supported:** Physical grouping and the primary-keyboard proof are implemented as preparation only. Ordinary-key suppression is not implemented. Resolve the driver dependency, then add the helper, trial restore, and a verified fail-open backend. Check UAC cancel, owner/helper failure, primary unplug, target unplug, reconnect, and sleep before enabling normal use.
5. **Add gestures and MIDI:** (✅ gestures, Rust version; MIDI and output adapters are open) add the requested gesture rules, MIDI input, and output adapters. Check press/release and note cleanup, loops, and device loss.
6. **Add native backends:** move the shared model to C++ or Rust and add each OS adapter with clear capability reporting. Reuse saved control names and binding behavior where their meaning is the same. The model and the Windows adapter are in the Rust core `native/`, with a Svelte page in `ui/src/devices/`; the plan for macOS and Linux is under "Device input backends" in `native/AGENTS.md`.

## Technical references

- [Microsoft Container ID grouping](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/devpkey-device-containerid) defines the OS grouping used by the device screen.
- [AutoHotInterception known issues](https://github.com/evilC/AutoHotInterception#known-issues) documents the reconnect limit. [Windows Keyboard & Mouse Filter](https://github.com/titanfyre/Windows-Keyboard-Mouse-Filter) documents its signed demo, limits, and full-version licensing.
- [Microsoft HID input parsing](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/hidpi/nf-hidpi-hidp_getdata), [button capabilities](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/hidpi/ns-hidpi-_hidp_button_caps), and [value capabilities](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/hidpi/ns-hidpi-_hidp_value_caps) define standard input fields and data indices.
- [Microsoft Raw Input model](https://learn.microsoft.com/en-us/windows/win32/inputdev/about-raw-input) and [Raw Input registration flags](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-rawinputdevice).
- [Microsoft Raw Input registration scope](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-registerrawinputdevices): one receiver window per device class in one process. The `DeviceInput` plugin owns one shared device window and backend in the app; do not create a second registration owner in that process.
- [Microsoft keyboard and mouse HID clients](https://learn.microsoft.com/en-us/windows-hardware/drivers/hid/keyboard-and-mouse-hid-client-drivers).
- [Microsoft device-interface lookup](https://learn.microsoft.com/en-us/windows/win32/api/setupapi/nf-setupapi-setupdigetdeviceinterfacedetailw) and [device property lookup](https://learn.microsoft.com/en-us/windows/win32/api/cfgmgr32/nf-cfgmgr32-cm_get_devnode_propertyw) support the Windows name lookup.
- [Microsoft HID collection access](https://learn.microsoft.com/en-us/windows-hardware/drivers/hid/opening-hid-collections), [HID report reads](https://learn.microsoft.com/en-us/windows-hardware/drivers/hid/obtaining-hid-reports), and [HID capabilities](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/hidpi/ns-hidpi-_hidp_caps).
- [Microsoft indexed HID strings](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/hidsdi/nf-hidsdi-hidd_getindexedstring), [huion-switcher source](https://github.com/whot/huion-switcher), and [K20 firmware and report format](https://github.com/torvalds/linux/blob/master/drivers/hid/bpf/progs/Huion__KeydialK20.bpf.c) support the separate K20 mode adapter. The Windows hardware result is recorded under Current prototype.
- [AHK DllCall library lifetime](https://www.autohotkey.com/docs/v2/lib/DllCall.htm#load) and [#DllLoad](https://www.autohotkey.com/docs/v2/lib/_DllLoad.htm) explain how to keep native libraries loaded between calls.
- [Microsoft asynchronous read completion](https://learn.microsoft.com/en-us/windows/win32/api/ioapiset/nf-ioapiset-getoverlappedresult), [I/O cancellation](https://learn.microsoft.com/en-us/windows/win32/api/ioapiset/nf-ioapiset-cancelioex), and [Raw Input list limitations in RDP](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getrawinputdevicelist).
- [Microsoft PnPUtil operations](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax) and [Virtual HID Framework](https://learn.microsoft.com/en-us/windows-hardware/drivers/hid/virtual-hid-framework--vhf-).
- [HIDAPI](https://github.com/libusb/hidapi) and [Windows MIDI Services](https://microsoft.github.io/MIDI/). Check installed support before choosing a MIDI API.
- [Flirc input model](https://docs.flirc.io/flirc-usb/Introduction/How%20Flirc%20Works/) and [K20 Bluetooth driver source for Linux](https://github.com/Triforcey/huion-keydial-mini-uinput).
