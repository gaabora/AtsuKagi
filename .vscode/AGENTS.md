# Editor Configuration

## Purpose

- Own workspace launch, task, and editor settings.

## Ownership

- Treat these files as developer-local workflow configuration.
- Build and launch entries must point at repository-owned scripts and artifacts.
- `build exe` first runs `build settings ui` (`bun install` and `bun run build` in `ui/`), because `Haribol!.ahk` adds `ui/dist` files as compiled resources and `ui/dist` is not in Git. Bun must be on PATH.
- The default `test` task runs `tests/RunAllTests.ahk` for combined CLI output.
- Build-group task entries may include run/test helpers so they appear in the Ctrl+Shift+B picker.

## Local Contracts

- Preserve user-specific changes already present in the workspace.

## Work Guidance

- Keep commands compatible with the Windows and PowerShell-based workspace.

## Verification

## Child DOX Index

- No child DOX files.