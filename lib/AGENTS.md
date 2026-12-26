# Shared Libraries

## Purpose

- Own reusable AHK helpers, configuration parsing, notifications, JSON support, and bundled external libraries.

## Ownership

- Application-specific orchestration belongs in `includes/`.
- Feature-specific behavior belongs in `plugins/`.
- `WebViewToo-main/` is a vendored WebView dependency.

## Local Contracts

- Shared helpers must remain compatible with all callers and AutoHotkey v2.
- Avoid adding application state to general-purpose library modules.
- `GetWindowsRelease()` centralizes the Windows release distinction used by version-specific runtime assets.
- `AtomicFile.ahk` replaces a whole text file through a flushed temporary file in the same folder. The caller gives the encoding. A failed write throws, keeps the old file, and removes the temporary file, or keeps it when the caller passes `&failedPath`. Use it for every new state or settings file. `WindowsDeviceInputBindingStore` still has its own writer, because it keeps failed data in a fixed `.pending` file.
- `WebViewHost.ahk` is the one place for the setup of a WebView window: the loader path (`LoaderSettings`), the browser features that are off, the pages that the window may open, and the map of host functions that the page gets (`Create`, or `Limit` for a view that a test supplies). It removes the open `gui` and `global` objects that WebViewToo adds by itself, also at each navigation, and refuses frames, new windows and downloads. Make each new WebView window with it and do not call `WebViewGui` or `AddCallbackToScript` directly. It does not include WebViewToo, so a test can give its own `WebViewGui`.
- `SvgPicture.ahk` reads the simple SVG icons of `assets` and draws them with GDI+ (`Asset(name).Draw`). The rules for the files are in `assets/AGENTS.md`. Keep it the same as `native/core/src/svg.rs`.
- `IniFile.ahk` saves through `AtomicFile`, keeps the encoding that `IniRead` uses for the file (UTF-16 with a byte order mark, or the system code page), and does not write when the text is the same as the last loaded or saved text.
- `WindowInfo.ahk` answers read-only window questions that plugins share: cloaked state, raw DWM frame, the monitor at a point, and the list of all monitors with their work areas (`Monitors`). `includes/WindowLists.ahk` owns the named lists of the window classes of Windows itself. Use these functions and do not write a new copy of a cloaked read, a DWM frame read or a monitor loop. A copy that must be different has one comment line that says why. `tests/WindowInfoTests.ahk` checks these functions.
- `WindowEdgeSnap.ahk` chooses the nearest guide on one axis in visible-frame coordinates, without OS calls. Break ties with the screen guide first, then the lower guide position, then the leading window edge. `VisibleEdges` lists only the parts of window edges that no higher window covers.
- `WindowShape.ahk` computes the new rectangle of a dragged window: move, resize, quick position, and the neighbors on the same line, without OS calls. The workspace overview uses it. WinDrag still has its own older resize and quick position code; change the logic here first and move WinDrag to it when the user accepts the result.
- `LayeredPaint.ahk` is the one place for antialiased drawing with an alpha for each pixel into a layered window: GDI+ start, round boxes (`AddRoundBox`), the pictures of icons with their alpha (`IconBitmap`), and `LayeredCanvas` (fill, gradient, rim, shadow, lines with round ends, picture, text, `Commit` with `UpdateLayeredWindow`, and `Icon` for an HICON of the picture). The window borders, the dock, the stash handles and the workspace tray icon use it. A GDI+ bitmap on a buffer of AHK keeps using that buffer, also its clone, so `IconBitmap` copies the pixels into memory of GDI+.
- `WindowThumbnail.ahk` is the one place for live pictures of windows (DWM thumbnails): `Register`, `Release`, `SourceSize`, `Show` (place, part of the window, opacity) and `Fit` (the largest box with the shape of the window). The overview and the dock use it. A picture also shows on a layered window. A window that never painted on the screen has an empty picture; a minimized window has a white card. The class is not named `Thumbnail`, because AHK names have no case and a variable `thumbnail` would hide it.
- `Animation.ahk` has the easing curves (`EaseOut`, `EaseIn`, `EaseInOut`, `Spring`, `Bounce`), `Now` in milliseconds with fractions, and `Play`, which waits until the end and paces each frame with `DwmFlush`. Each animation follows the Windows setting "Show animations in Windows" (`Enabled`). A window that animates on a timer uses the curves and `Now` and stops its timer when nothing moves.
- `WindowLook.ahk`: `WindowIcons.Of` gives the icon of a window, or the 48 pixel icon of its program; `WindowIcons.OfProgram(path)` gives that icon by the path of the program file, also without a window; `WindowColors` gives the color of a window: auto (the main hue of the icon, made bright enough), picked from a picture of the window, or an own color from the color dialog of Windows. One color for each program (process name in lower case), in `window-colors.ini` next to the script: a line `program=RRGGBB` for an own color, `program=RRGGBB picked` for a picked one, no line for auto. `Set(windowHwnd, color, source := "own")` and `SetProgram(program, color, source := "own")` take 0xRRGGBB or "auto" and "own" or "picked"; `Saved()` returns a copy, program -> {Color, Source}; `SourceOf(program)` returns "auto", "own" or "picked". `WindowColors.AddMenu` adds the same Color submenu to each menu of a window, and its picker saves "picked". `Listeners` get the window after a change, or 0 after `SetProgram`. `WindowIcons.Url(icon, size)` gives the PNG data address of an icon for a web page (the overview).
- `Notify.Show` supports configurable content padding, maximum width, rounded radius, and rounded-card borders; rounded regions target HWNDs directly, and borderless cards must not apply the DWM frame shadow.

## Work Guidance

- Match existing library APIs and keep changes narrowly scoped because these files have broad call surfaces.

## Verification

- Do not run automated tests under the current repository-wide user preference.

## Child DOX Index

- [`WebViewToo-main/AGENTS.md`](WebViewToo-main/AGENTS.md): bundled third-party WebView library and examples.
