# Test Sources

## Purpose

- Own Yunit-based test sources, test helpers, and the bundled Yunit framework.

## Ownership

- Tests should describe existing production contracts without introducing runtime dependencies.
- `Yunit/` is bundled third-party test infrastructure.
- `RunAllTests.ahk` runs all suites through Yunit stdout mode for CLI/task output.
- `RunAllTestsGui.ahk` opens each suite in Yunit window mode for manual GUI review.
- `SyntheticWorkspacesSwitchTests.ahk` uses fake snapshot and placement backends and must not create covers, move real windows, or change real focus.
- `AutomationsTests.ahk` checks the descriptor, cron parsing, and scheduler with fake time, idle state, battery access, and action execution. It must not start timers or perform real system actions.
- `DeviceInputProfileTests.ahk` checks portable controls, HID field and axis rules, and primary-keyboard proof with prepared events. It must not read devices or block input.
- `DeviceInputRoutingTests.ahk` checks device action queues, diagnostics disconnect handling, and editor source ownership with fake services. It must not create visible windows or run app actions.
- `DeviceInputBackendTests.ahk` checks native packet decoding with prepared buffers and fake constructors. It must not enumerate devices, open HID readers, or change K20 mode.
- `WindowManagerTests.ahk` checks color and focus policy with fakes, merges location events, and checks moving, resizing, reusing, and cleaning up a real overlay on its own temporary GUI. It also simulates a denied owner and checks the separate border. It must not change user windows, focus, hotkeys, or config.

## Local Contracts

- Run tests only when the user asks, as required by the repository-wide preference.
- Keep temporary test artifacts out of tracked source.
- `DescriptorTestHelpers.ahk` routes AHK warnings to stdout so they cannot block tests with a warning dialog. Runtime and syntax errors also need `/ErrorStdOut` at launch.
- Keep optional local/global name-shadow warnings off. Keep unset-variable and unreachable-code warnings enabled.
- On Windows, launch the AHK GUI executable with `Start-Process -WindowStyle Hidden -Wait`, redirect stdout and stderr, and read both files plus the exit code. A plain PowerShell `&` call can return before the GUI process finishes. Do not treat missing PASS/FAIL output as success.

## Work Guidance

- When test changes are requested, match the existing AutoHotkey v2 and Yunit style.
- Individual `*Tests.ahk` files should support direct windowed execution and `--cli` stdout execution.

## Verification

- Use `AutomationsTests.ahk --cli` through the configured AHK v2 runtime when the user requests automation tests. Read every PASS or FAIL line; the Yunit stdout adapter does not return a failure exit code.
- Use `WindowManagerTests.ahk --cli` when window-border tests are requested. Read all PASS/FAIL results and the geometry timing line.

## Child DOX Index

- No child DOX files.
