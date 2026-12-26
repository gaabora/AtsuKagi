# Static Assets

## Purpose

- Own icons and static binary assets packaged or loaded by the application.

## Ownership

- Keep filenames stable when referenced by AHK source or build directives.
- `eye.png` is the transparent fake screensaver exit control used by `WindowsFakeScreensaver`.
- `workspace-tray-arrow.svg` (the tray arrow) and `workspace-overview-button.svg` (the overview button of the dock) are read by the program at its start: `lib/SvgPicture.ahk`, and `native/core/src/svg.rs` in the Rust core. Change a color or a shape in the file and start Haribol again. The rules:
  - The viewBox is a square. Known elements: `g`, `path` (M L H V C Z), `rect`, `circle`, `ellipse`; with `transform`, `opacity` and colors as `#RRGGBB` or `none`. No gradients, text, clip paths or arcs. An unknown part is an error with its name, and a simple picture (or the one of the Rust build) takes the place of the file.
  - The variable `--desk` is the color of the workspace; its value in the file is for a workspace without a color. A variable with `-light` at the end is for such a workspace on a light taskbar.
  - `id="turn"`: drawn for workspace 1 (up), turned clockwise by 45 degrees for each next one. `id="workspace-N"` shows while workspace N is not active, `id="active-N"` while it is.

## Local Contracts

- Binary replacements must preserve the expected file type and runtime path.

## Work Guidance

## Verification

## Child DOX Index

- No child DOX files.
