# Static Assets

## Purpose

- Own icons and static binary assets packaged or loaded by the application.

## Ownership

- Keep filenames stable when referenced by AHK source or build directives.
- `eye.png` is the transparent fake screensaver exit control used by `WindowsFakeScreensaver`.
- `app.ico` is the icon of Haribol and `disabled.ico` its copy for the tray while Haribol is off: the lower part of a tilaka, gold in a red circle or white in a black one. The sources are `app.svg` and `disabled.svg` for the sizes 40, 48, 64, 128 and 256, and `app-small.svg` and `disabled-small.svg` with thicker lines for 16, 20, 24 and 32. After a change make the `.ico` files again from all nine sizes.
- `workspace-tray-arrow.png` (the tray arrow) and `workspace-overview-button.png` (the overview button of the dock) have eight pictures, one for each workspace, of 128 pixels with 8 empty pixels around each. The upper row is the fixed part; the lower row is white and gets the color of the workspace (`LayeredCanvas.DrawWorkspacePicture`, and `draw_workspace_picture` in the Rust core, which has the files in its build). The `.svg` files of the same names are the sources: edit them, then export the PNG again, as the note in each file says.

## Local Contracts

- Binary replacements must preserve the expected file type and runtime path.

## Work Guidance

## Verification

## Child DOX Index

- No child DOX files.
