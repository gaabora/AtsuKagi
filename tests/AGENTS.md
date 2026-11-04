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

## Local Contracts

- Run tests only when the user asks, as required by the repository-wide preference.
- Keep temporary test artifacts out of tracked source.

## Work Guidance

- When test changes are requested, match the existing AutoHotkey v2 and Yunit style.
- Individual `*Tests.ahk` files should support direct windowed execution and `--cli` stdout execution.

## Verification

- Use `AutomationsTests.ahk --cli` through the configured AHK v2 runtime when the user requests automation tests. Read every PASS or FAIL line; the Yunit stdout adapter does not return a failure exit code.

## Child DOX Index

- No child DOX files.
