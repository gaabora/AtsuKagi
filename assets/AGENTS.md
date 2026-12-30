# Static Assets

## Purpose

- Own icons and static binary assets packaged or loaded by the application.

## Ownership

- Keep filenames stable when referenced by AHK source or build directives.
- `eye.png` is the transparent fake screensaver exit control used by `WindowsFakeScreensaver`.
- `app.ico` is the icon of Haribol and `disabled.ico` its copy for the tray while Haribol is off: the lower part of a tilaka, gold in a red circle or white in a black one. The sources are `app.svg` and `disabled.svg` for the sizes 40, 48, 64, 128 and 256, and `app-small.svg` and `disabled-small.svg` with thicker lines for 16, 20, 24 and 32. Never edit the `.ico` files by hand: `tools/app-icons.ts` of the shared repository (karatala-ts) makes both, with all nine sizes, from `app-icons.json` in the Haribol root. After a change of an SVG run `bun vendor/shared/tools/app-icons.ts` in the Haribol root (it needs `bun install` there once, for the `sharp` package). A build of the Rust version does this itself: `native/windows/build.rs` runs the tool when an SVG, `app-icons.json` or an icon file changed, and gives a warning when it cannot. The AutoHotkey version has no build, so run the command by hand for it. A running Haribol keeps the icons that it loaded at its start. Commit the new `.ico` files with their SVG files.
- `workspace-tray-arrow.png` (the tray arrow) and `workspace-overview-button.png` (the overview button of the dock) have eight pictures, one for each workspace, of 128 pixels with 8 empty pixels around each. The upper row is the fixed part; the lower row is white and gets the color of the workspace (`LayeredCanvas.DrawWorkspacePicture`, and `draw_workspace_picture` in the Rust core, which has the files in its build). The `.svg` files of the same names are the sources: edit them, then export the PNG again, as the note in each file says.

## Local Contracts

- Binary replacements must preserve the expected file type and runtime path.

## Work Guidance

## Verification

## Child DOX Index

- No child DOX files.
