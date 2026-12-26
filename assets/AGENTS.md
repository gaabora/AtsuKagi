# Static Assets

## Purpose

- Own icons and static binary assets packaged or loaded by the application.

## Ownership

- Keep filenames stable when referenced by AHK source or build directives.
- `eye.png` is the transparent fake screensaver exit control used by `WindowsFakeScreensaver`.
- `workspace-tray-arrow.png` (the tray arrow) and `workspace-overview-button.png` (the overview button of the dock) have eight pictures, one for each workspace, of 128 pixels with 8 empty pixels around each. The upper row is the fixed part; the lower row is white and gets the color of the workspace (`LayeredCanvas.DrawWorkspacePicture`, and `draw_workspace_picture` in the Rust core, which has the files in its build). The `.svg` files of the same names are the sources: edit them, then export the PNG again, as the note in each file says.

## Local Contracts

- Binary replacements must preserve the expected file type and runtime path.

## Work Guidance

## Verification

## Child DOX Index

- No child DOX files.
