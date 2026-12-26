# Static Assets

## Purpose

- Own icons and static binary assets packaged or loaded by the application.

## Ownership

- Keep filenames stable when referenced by AHK source or build directives.
- `eye.png` is the transparent fake screensaver exit control used by `WindowsFakeScreensaver`.
- `workspace-tray-arrow.svg` and `workspace-overview-button.svg` are vector copies of the tray arrow and the overview button of the dock, with the colors at the top of each file. The program does not load them: it draws both icons in code (`plugins/Workspaces/AGENTS.md`), so change both places together.

## Local Contracts

- Binary replacements must preserve the expected file type and runtime path.

## Work Guidance

## Verification

## Child DOX Index

- No child DOX files.
