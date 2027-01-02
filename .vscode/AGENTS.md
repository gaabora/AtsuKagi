# Editor Configuration

## Purpose

- Own workspace launch, task, and editor settings.

## Ownership

- Treat these files as developer-local workflow configuration.
- Build and launch entries must point at repository-owned scripts and artifacts.
- `Haribol: Build (AutoHotkey)` first runs `Haribol: Build (browser)` (`bun install` and `bun run build:browser` in `ui/`), because `Haribol!.ahk` adds `ui/dist` files as compiled resources and `ui/dist` is not in Git. Bun must be on PATH.
- The `Haribol: Test (AutoHotkey)` task runs `tests/RunAllTests.ahk` for combined CLI output.
- Task names, launch entries and package commands use the form `Owner: Action (variant)` and the names of `vendor/shared/docs/PROJECT_LAYOUT.md`, the same in all projects. Names with `AutoHotkey` and `Dev (desktop)` belong to the AutoHotkey version; the other desktop names belong to the Rust version. `Haribol: Setup` runs `ui/scripts/setup.sh` (Linux, macOS) or `ui/scripts/setup.ps1` (Windows). It installs the missing programs that `ui/scripts/setup.conf` names (Rust on all systems; the C++ build tools and WebView2 on Windows, a C++ compiler on Linux) and Bun. AutoHotkey is not in the list, because its tasks use the path in `settings.json`. Then it runs `bun run setup` in `ui/`: that downloads the submodules at the commits that the repository records, installs the locked packages of `ui/` and of the repository root again and builds the settings UI. `Haribol: Setup (check only)` changes nothing. It keeps a submodule that has local commits or changed files and reports it. `ui/scripts/setup.sh`, `setup.ps1` and `setup.ts` are copies of `tools/project-setup.*` in karatala-ts; keep the copies equal.
- `Haribol: Check (file sizes)` runs `bun run check:sizes` in `ui/`. It warns when a known large source file grows. `line-limits.json` in the repository root records the line count of each listed file; the package script passes `..` so the paths start at the repository root. Raise a number only on purpose, in the same commit that explains why; lower it after a split. No check, test or build script runs it. `ui/scripts/line-limits.ts` is a copy of `tools/line-limits.ts` in karatala-ts; keep the copies equal.
- The tasks of the Rust version run `cargo` in `native/` and need Rust on PATH. On Windows they build, test and run the whole Rust core. On Linux and macOS there is no backend yet, so there each task builds or tests only the portable part (`-p haribol-core`); `Test (real desktop)` runs its tests, and the tasks that start the program only tell that it needs Windows. The `detail` text of each task says this. All tasks use the normal folder of cargo: `native/target/release` for the release and `native/target/debug` for the debug build, the tests and clippy. Do not give a task another `--target-dir`: `Open (built program)` starts `native/target/release/haribol.exe` as it is, so another folder would make it old. Windows locks a running exe: a release build with changed code fails while the haribol of this folder runs, so end it first. A debug build works at that time.
- The problem matcher `$rustc` comes from the extension rust-analyzer. Its base folder is `native/`, because cargo prints paths from there.
- The launch entries of the Rust version need the extension CodeLLDB (type `lldb`, the same on all three systems). Its `cargo` field builds the program and finds its path, also the test program with a changing name. On Linux and macOS the entries for `haribol` and the self test debug the tests of `haribol-core`. A breakpoint in `haribol` also stops its keyboard and mouse hooks, so the input of the whole computer is slow until the program goes on, and Windows can take the hooks away. Debug with `watch only` first, and end `live` with the exit of the tray icon and not with Stop: only a normal end brings the windows back.
- The tasks `Dev (desktop, watch only)` and `Dev (desktop, live)` build all programs of the core first and then start `haribol.exe` itself, not `cargo run`: that would build only one program without `haribol-guard`, and an end of cargo can end all its child programs, the guard too.
- `Haribol: Dev (desktop, watch only)` holds no key back and runs no action. `Haribol: Dev (desktop, live)` holds the hotkeys back, runs the actions and moves windows: start it only when the AutoHotkey version does not use the same hotkeys and its Workspaces plugin is off (see `native/AGENTS.md`).
- Build-group task entries may include run/test helpers so they appear in the Ctrl+Shift+B picker.

## Local Contracts

- Preserve user-specific changes already present in the workspace.

## Work Guidance

- Keep commands compatible with the Windows and PowerShell-based workspace.

## Verification

## Child DOX Index

- No child DOX files.