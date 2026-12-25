# Editor Configuration

## Purpose

- Own workspace launch, task, and editor settings.

## Ownership

- Treat these files as developer-local workflow configuration.
- Build and launch entries must point at repository-owned scripts and artifacts.
- `Haribol: Build (EXE)` first runs `Haribol: Build (settings UI)` (`bun install` and `bun run build` in `ui/`), because `Haribol!.ahk` adds `ui/dist` files as compiled resources and `ui/dist` is not in Git. Bun must be on PATH.
- The default `Haribol: Test` task runs `tests/RunAllTests.ahk` for combined CLI output.
- Task names use the form `Owner: Action (variant)`. `Haribol: Setup` runs `bun run setup` in `ui/`: it downloads the submodules at the commits that the repository records, installs the locked packages again and builds the settings UI. It keeps a submodule that has local commits or changed files and reports it. `ui/scripts/setup.ts` is a copy of `tools/project-setup.ts` in karatala-ts; keep the copies equal.
- `Haribol: Check (file sizes)` runs `bun run lines` in `ui/`. It warns when a known large source file grows. `line-limits.json` in the repository root records the line count of each listed file; the package script passes `..` so the paths start at the repository root. Raise a number only on purpose, in the same commit that explains why; lower it after a split. No check, test or build script runs it. `ui/scripts/line-limits.ts` is a copy of `tools/line-limits.ts` in karatala-ts; keep the copies equal.
- Build-group task entries may include run/test helpers so they appear in the Ctrl+Shift+B picker.

## Local Contracts

- Preserve user-specific changes already present in the workspace.

## Work Guidance

- Keep commands compatible with the Windows and PowerShell-based workspace.

## Verification

## Child DOX Index

- No child DOX files.