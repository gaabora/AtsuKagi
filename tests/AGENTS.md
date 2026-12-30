- `WorkspacePageTests.ahk` sends the commands of the overview page as JSON to the real handlers of `WorkspaceOverview` and `Workspaces` (quick panel, rule card, no workspace, no window, a broken expression). The example page has its own handlers, so a new command of the page gets a test here too.
- `WorkspacesTests.ahk --cli` ends with a FAIL line on an error that no test catches (for example in a timer of the dock) or after 120 s, so the run does not wait on a dialog.
# Test Sources

## Purpose

- Own Yunit-based test sources, test helpers, and the bundled Yunit framework.

## Ownership

- Tests should describe existing production contracts without introducing runtime dependencies.
- `Yunit/` is bundled third-party test infrastructure.
- `RunAllTests.ahk` runs all suites through Yunit stdout mode for CLI/task output.
- `RunAllTestsGui.ahk` opens each suite in Yunit window mode for manual GUI review.
- Never use the runners, or a suite that sends real input or shows or focuses windows, while the user works on this desktop. Read a suite first and run suites by name. `WindowManagerTests.ahk` shows windows or takes the focus, and both runners include it.
- `HotkeyExclusionsTests.ahk` checks the window matcher, the exclusions of hotkeys, their saves, the shared window lists and the binding with fake windows and a fake `Hotkey`/`HotIf`. It sets no hotkey and reads no window.
- `ClipboardTests.ahk` checks the clipboard history in memory, the finder of secrets, the two files with a test protection in its own temp folder, the place of the panel, of the screenshot editor and of the small preview, the commands and the time of the preview, the result text of the editor, and the real Windows encryption and password hash. It reads no clipboard, shows no window and sends no input.
- `ThemeFilesTests.ahk` checks theme names and theme files in its own temp folder.
- `WebViewHostTests.ahk` checks the limits of `lib/WebViewHost.ahk` with a fake WebView and no window: only the listed host functions, no open `gui` or `global` object after each navigation, the allowed pages, and no frames, new windows or downloads. It also reads the two settings pages and fails when a page calls a host function that `AKGui` does not list.
- `WindowInfoTests.ahk` checks `lib/WindowInfo.ahk` on the real monitors and on one hidden window of its own: the monitor list with work areas, the monitor at a point, and the answers for a failed read. It shows no window and sends no input.
- `CliWarnings.ahk` sends default load warnings to stdout without changing the main script path. `RunAllTests.ahk` injects it for validation and execution, and skips a suite if its load check reports a warning or error.
- Scripts that tests, probes, or Haribol start as their own process use `#NoTrayIcon`. `Yunit.ahk` has it for every suite. A stopped process leaves its icon in the notification area until the pointer goes over it. Only the main program has an icon.
- `CliWarningsTests.ahk` uses small test-owned scripts to check warning capture and unchanged script paths and arguments.
- `AutomationsTests.ahk` checks the descriptor, cron parsing, and scheduler with fake time, idle state, battery access, and action execution. It must not start timers or perform real system actions.
- `DeviceInputProfileTests.ahk` checks portable controls, HID field and axis rules, button learning from prepared reports, and primary-keyboard proof. It must not read devices or block input.
- `DeviceInputRoutingTests.ahk` checks device action queues, diagnostics disconnect handling, and editor source ownership with fake services. It must not create visible windows or run app actions.
- `DeviceInputBackendTests.ahk` checks native packet decoding with prepared buffers and fake constructors. It must not enumerate devices, open HID readers, or change K20 mode.
- `WindowManagerTests.ahk` checks color and focus policy with fakes, merges location events, and checks moving, resizing, reusing, and cleaning up a real overlay on its own temporary GUI. It also simulates a denied owner and checks the separate border. It must not change user windows, focus, hotkeys, or config.
- `WinDragTests.ahk` checks the plugin descriptor and pure edge-snap rules with sample coordinates, without showing guides or moving windows.
- `ActionFormatTests.ahk` checks the action text (positions, names, quotes, nesting, writing back), values against descriptions, and finding the window with a fake window source. `ActionCatalogTests.ahk` compares the action descriptions of all plugins with their methods, checks the default hotkeys, and fails when `ACTION_CATALOG.md` is not up to date; it creates no plugin.
- `TouchGesturesSimulatorTests.ahk` checks the finger limit, the touch radius and the action of a click without a move with a fake; it reads no button and sends no touch.
- `TrayIconActionsTests.ahk` checks tray clicks, held keys, wheel hotkeys, the window that an action gets, and value checks with a fake app, timers, pointer, windows and hotkeys. It adds no tray icon and no hook.

## Local Contracts

- Follow the repository test permission rule. Safe automated checks do not need a new request. Get approval for tests that affect the working desktop.
- CLI runners must reject parse errors and missing PASS output even when AutoHotkey returns exit code zero.
- CLI load warnings must fail the suite through captured output, not open a modal dialog or start that suite's test windows.
- Native foreground and keyboard checks need a short period without external mouse or keyboard input. Do not count an interrupted focus check as a pass or repeat it while the user is working.
- Keep temporary test artifacts out of tracked source.
- `DescriptorTestHelpers.ahk` routes AHK warnings to stdout so they cannot block tests with a warning dialog. Runtime and syntax errors also need `/ErrorStdOut` at launch.
- `DescriptorTestHelpers.ahk` and `CliWarnings.ahk` use the default warning set, with optional local/global name-shadow checks off. Keep unset-variable and unreachable-code warnings enabled.
- On Windows, launch the AHK GUI executable with `Start-Process -WindowStyle Hidden -Wait`, redirect stdout and stderr, and read both files plus the exit code. A plain PowerShell `&` call can return before the GUI process finishes. Do not treat missing PASS/FAIL output as success.
- Start every suite and every load check with `tests/Run-Suite.ps1` (`powershell -File tests/Run-Suite.ps1 NameTests.ahk`, or `-Validate Haribol!.ahk`). It adds `/ErrorStdOut` and `CliWarnings.ahk`, runs hidden, stops the script after 120 s and fails on a warning, an error or no PASS. Never start AutoHotkey for a test or a check in another way: a warning or error dialog then opens on the user's desktop and waits there. A new suite also includes `CliWarnings.ahk` (or `DescriptorTestHelpers.ahk`) itself, so a direct start sends its warnings to stdout too.
- A file that leaves a library to the main script (for example `lib/WebViewHost.ahk` and WebViewToo) gets small stand-in classes in the suite that includes it (`WebViewGui`, `WebViewCtrl`), as `WebViewHostTests.ahk` and `HotkeyModesTests.ahk` do.

## Work Guidance

- When test changes are requested, match the existing AutoHotkey v2 and Yunit style.
- Individual `*Tests.ahk` files should support direct windowed execution and `--cli` stdout execution.

## Verification

- Use `AutomationsTests.ahk --cli` through the configured AHK v2 runtime when the user requests automation tests. Read every PASS or FAIL line; the Yunit stdout adapter does not return a failure exit code.
- Use `WindowManagerTests.ahk --cli` when window-border tests are requested. Read all PASS/FAIL results and the geometry timing line.
- Run the affected suites through `--cli` after user approval. Native foreground tests need an interactive Windows session.
- `AKAppTests.ahk` also checks that structured action parameters, action metadata, DeviceInput dispatch call sites, and settings frontend resources stay in place.
- `AKAppTests.ahk` uses fake plugins to check that startup failures do not publish a failed instance or block later plugins. These checks must not start the real application or show notifications.
- `AKAppTests.ahk` also checks disabled-page exclusion, saved scalar types, startup stages, and settings refresh after startup and reopening.
- `AKAppTests.ahk` checks native hotkey disabling with a test-owned F24 variant that starts disabled and uses an always-false context. It must not send keys or take focus. A failed disable must keep its bookkeeping entry.
- `AKAppTests.ahk` checks that an action text with the name of a plain function that is not registered does not call the function, is not bound or saved, and gives the unknown-action message.
- `AKAppTests.ahk` writes the plugin list file in its own temp folder and checks that a write to a file that another program holds keeps the old file, leaves no temporary file, and does not reload.

## Child DOX Index

- No child DOX files.
