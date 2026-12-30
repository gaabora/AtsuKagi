# Feature Plugins

## Purpose

- Own dynamically loaded top-level feature classes that extend `AKPlugin` and expose user-callable actions.
- Own feature-specific submodules included by those top-level plugins.

## Ownership

- Each top-level plugin owns its descriptor, configuration defaults, action implementation, and private helpers.
- Feature subdirectories own internal model, service, and backend modules and are not separate dynamic plugins.
- Shared dispatch, metadata processing, blocklists, and settings integration belong in `includes/`.
- `dynamicPlugins.ahk` at the repository root is generated from this directory and is not hand-maintained as plugin source.

## Local Contracts

- Plugin filenames, class names, and descriptor `plugin.id` values must match.
- Public actions must be declared in `__DescribePlugin()` and keep signatures compatible with configured action strings.
- Plugin tray submenus must use `AKApp.RegisterTrayMenuExtension`; plugins must not rebuild `A_TrayMenu`.
- Window-mutating actions must resolve and validate target HWNDs and respect the applicable blocklist contract.
- `WindowResizeDialog.ahk` owns the numeric resize dialog and its focused directional-key controls; `WindowManager.ahk` must not duplicate that action or dialog state.
- The resize dialog key layout, move modifier, step modifier, default precision mode, and pixel step sizes are descriptor-backed plugin settings.
- Resize-dialog directional input must support held horizontal and vertical keys together for diagonal resize and move operations, with modifiers evaluated while the keys are held.
- Directional input applies one immediate step, then waits for the configured repeat delay before repeating at the configured polling interval.
- `WindowManager.SetWindowBorderColor` uses the native DWM border attribute when supported and an event-driven, click-through owned border overlay when the native call is unavailable.
- If Windows refuses an owned border, Window Manager uses a separate click-through border only while the target has focus. It skips the border if both attempts fail. Windows destroys an owned border together with its owner, so each update first checks that the border window still exists, and forgets the border if not.
- Window Manager can highlight the active window with the Windows accent or a custom color. Active color takes priority while focused; focus loss restores the requested on-top color or the original native border. Settings apply live, and suspend and exit release active highlighting.
- A moved window has no border until it rests and no mouse button is down (`HideBorderWhileMoving`, on by default). Without that option a location event moves the border at once, without a timer: WinDrag holds all timers back during a drag, and a timer is late in other drags too. The focus event only queues work. The overlay is painted (GDI+, `UpdateLayeredWindow`, alpha for each pixel) only after a size or color change; a move only moves it. A round outline lies on the square corner of the window, so the window looks round. `WindowBorderStyle` is outline, glow or shadow; a glow or a shadow fades out around the window.
- Border work runs `Critical` from each timer, setting change and `SetWindowBorderColor`, so a timer cannot run inside Destroy or Show of other border work. The location callback still comes at once; it only touches borders in `_fallbackBorders`, so a border leaves that Map before its Destroy. `tests/WindowManagerTests.ahk` T13 checks the interruption.
- A border with a corner radius is around the window, because Windows 10 cannot round the window itself. On a side at the edge of a monitor it is inside and square.
- Window Stash draws its handles with `LayeredCanvas`: a round tab with a gradient of the window color (`HandleColorSource` window, the default) or of `HandleColor` (fixed), a light rim and a grip line. The pull fades it through the opacity of `Commit`. A right click on a handle has Unstash and the Color submenu of `WindowColors`; a color change paints all handles again. Moves of a stashed window play by time with `Animation.Play` (EaseOut), so a slow window does not make the move longer. The ghost rectangle has the window color too when the source is window.
- Any plugin that applies a temporary border through `SetWindowBorderColor` must reset it through the same action so the Windows 10 fallback is cleaned up.
- `WindowManager.ToggleWindowOnTop` must refuse enabling top-most state for maximized or fullscreen windows, while still allowing an existing top-most state to be disabled.
- Mouse-driven plugins must extract the base key from `A_ThisHotkey` before calling key-state APIs.
- WinDrag drag loops run under `Critical` (`_runDrag`), so no timer (a window check, a stack repair) stops the window during a drag. Start each new drag loop through `_runDrag`.
- WinDrag sends the dragged window its frame with SWP_ASYNCWINDOWPOS and keeps one frame on its way (`_sendDragFrame`); `_finishDragFrames` waits for the last one before a snap zone or an undo.
- WinDrag drag loops write the window only when the pointer or a modifier key changes, and pause 1 to 2 ms between reads. Do not use AHK `Sleep` there: it takes about 15 ms and makes a drag less smooth.
- WinDrag `DebugLog` (off by default) writes `logs\windrag-<date>.log` through `lib/DragTrace.ahk`: each step with its parts, a stall of the drag thread, the state each second, and the window position 0.7 s after the drag. Keep window titles out of it.
- WinDrag snaps to edges only while a modifier of the drag hotkey is down. When the user releases all of them, the window follows the pointer without guides until the mouse button is up.
- WinDrag moves use the nearest screen or neighbor guide on each axis in visible-frame pixels. Only take neighbor edges on the pointer's monitor that no window above covers and that are next to the moving window (an edge of a covered window made the drag stop and jump with no visible reason). The guide line is as long as the two windows, not the screen; windows outside every monitor (the other workspaces) give no edges. While a guide is selected, draw a click-through, non-activating line and remove it when the drag ends. Keep resize gestures and existing snap zone actions separate.
- `VirtualDesktopManager` selects its versioned accessor DLL through shared `GetWindowsRelease()` detection.
- `VirtualDesktopManager.LoopFirstAndLast` is a descriptor-backed setting that controls whether previous/next navigation wraps at the desktop boundaries.
- `VirtualDesktopManager` shows `Desktop N` after desktop-change events on Windows 10, where native desktop-name feedback is absent.
- `TextLocaleManager` automatic text conversion supports exact standard US QWERTY KLID `00000409` and standard Russian KLID `00000419`; variants and ambiguous same-language HKL matches must skip safely.
- `TextLocaleManager.SwitchSelectedTextLayout()` validates a compatible installed pair, the exact final HKL, and the target window before pasting; explicit layout names must use the same validation.
- `TextLocaleManager.SwitchKeyboardLayout()` uses `INPUTLANGCHANGE_FORWARD` for its no-argument next-layout action and the exact resolved active HKL for named switching.
- `TextLocaleManager` gives a window the layout of its rule each time it becomes active (`LayoutRules`, a JSON list of `window` pattern and `layout`; `DefaultLayout` for the other windows, empty: they keep their layout). The windows of `WindowLists.BUILT_IN` and of Haribol get none. `ShowTypingTip` shows the layout and Caps Lock at the first letter in a window, after a pause of 5 seconds and after a change of Caps Lock; its `InputHook` lets all keys pass and collects no text. `native/core/src/auto_layout.rs` has the same rules: change both.
- `Automations` stores user records in `automations.json` beside the active config, stores battery samples in `automation-history.sqlite3`, and keeps interval values in milliseconds with a first-release minimum of `1000 ms`.
- `DeviceInput` opens grouped device controls through `ShowDeviceInput` and stops every session through `PauseDeviceInput`. Its shared tray extension is registered in `OnPluginsReady`; callbacks use central action dispatch. Create the input backend only when opened. App suspend stops all input and actions; resume needs Start. Profiles, parallel sessions, binding policy, primary-keyboard proof, and native windows remain in `includes/`. Ordinary key suppression remains unavailable until its driver and recovery helper are verified.
- `ControlSurface` shows an on-screen picture of a hardware control surface through `ToggleControlSurface` and a tray item. Its page runs the shared control surface core; the plugin only reads the user Surface and Zone files and runs the action texts that the page sends through central action dispatch. It creates the window at the first opening and destroys it at close and at app suspend. See `ControlSurface/AGENTS.md`.
- `Rachana` sends `RachanaCommand` and `RachanaControl` to the running Rachana score editor: one synchronous POST to its loopback control API with short timeouts. It reads the session token from `<profile>\tmp\open-session.json` (standard folder `%LOCALAPPDATA%\Rachana`, or the `ProfileFolder` setting for a portable Rachana) and reads it again after status 403. After a failed connection it skips requests for 2 seconds and shows the same failure at most one time in 3 seconds. Rachana owns Zones, modifiers and hold rules; the plugin keeps no surface state and never starts Rachana.
- `MetricsLogger` collects local system, app, and drive metrics only when enabled. Its tray action opens the local history report.
- `SwapButtonsHandler` swaps or changes keys and mouse buttons by rules; it has no rules by default.
- `HotkeyModes` opens a menu of keys with `EnterHotkeyMode(mode)` from `[HOTKEY_MODES]`; one key runs its action. See `HotkeyModes/AGENTS.md`.
- Use AutoHotkey v2 syntax and existing plugin naming conventions.

## Work Guidance

- Keep user actions small and delegate repeated mechanics to private helpers.
- One action covers the active window and the window under the cursor: its method takes `hwnd` and its descriptor has `ActionFormat.WindowParam()`. Do not add "Hovered" copies. `AKApp` finds the window; `UnstashHoveredWindow` stays separate because it finds a stashed window in its own way. Drags and gestures always use the window under the cursor and have `"target", "cursor"` instead.
- Document new configuration keys and action parameters in the descriptor. `"params"` lists every argument of the method in order, with the same defaults (see `PLUGIN_API.md`). Then run `scripts/UpdateActionCatalog.ahk` and `bun scripts/update-examples.ts` in `ui/`.

## Verification

- `tests/ActionCatalogTests.ahk` compares every action description with its method and checks that `ACTION_CATALOG.md` is up to date. A new plugin file goes into the list in `scripts/ActionCatalog.ahk`.
- Run automated checks only when the user authorizes them.

## Child DOX Index

- [`Automations/AGENTS.md`](Automations/AGENTS.md): automation validation, scheduling, persistence, battery monitoring, and Windows system adapters.
- [`Clipboard/AGENTS.md`](Clipboard/AGENTS.md): the clipboard history, its encrypted file for secrets, the side panel, the screenshot editor and the small preview after a screenshot, with their pages.
- [`ControlSurface/AGENTS.md`](ControlSurface/AGENTS.md): the on-screen control surface window, its page, Surface and Zone files.
- [`HotkeyModes/AGENTS.md`](HotkeyModes/AGENTS.md): hotkey modes, their section, the InputHook, the menu window, and the exits.
- [`MetricsLogger/AGENTS.md`](MetricsLogger/AGENTS.md): metrics sources, local history, and reports.
- [`SwapButtonsHandler/AGENTS.md`](SwapButtonsHandler/AGENTS.md): key and button rules, hotkeys that follow them, and input safety.
- [`Workspaces/AGENTS.md`](Workspaces/AGENTS.md): the small workspace plugin with switching and the overview.
