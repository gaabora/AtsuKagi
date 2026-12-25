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
- `IniFile.ahk` saves through `AtomicFile`, keeps the encoding that `IniRead` uses for the file (UTF-16 with a byte order mark, or the system code page), and does not write when the text is the same as the last loaded or saved text.
- `WindowInfo.ahk` answers read-only window questions that plugins share: cloaked state, raw DWM frame, the monitor at a point, and the list of all monitors with their work areas (`Monitors`). `includes/WindowLists.ahk` owns the named lists of the window classes of Windows itself. Use these functions and do not write a new copy of a cloaked read, a DWM frame read or a monitor loop. A copy that must be different has one comment line that says why: Synthetic Workspaces corrects frames outside the monitors in `WindowFrameReader.ahk`, and three of its checks must tell a failed cloaked read from a window that is not cloaked. `tests/WindowInfoTests.ahk` checks these functions.
- `WindowEdgeSnap.ahk` chooses the nearest guide on one axis in visible-frame coordinates, without OS calls. Break ties with the screen guide first, then the lower guide position, then the leading window edge. `VisibleEdges` lists only the parts of window edges that no higher window covers.
- `WindowShape.ahk` computes the new rectangle of a dragged window: move, resize, quick position, and the neighbors on the same line, without OS calls. The workspace overview uses it. WinDrag still has its own older resize and quick position code; change the logic here first and move WinDrag to it when the user accepts the result.
- `Notify.Show` supports configurable content padding, maximum width, rounded radius, and rounded-card borders; rounded regions target HWNDs directly, and borderless cards must not apply the DWM frame shadow.

## Work Guidance

- Match existing library APIs and keep changes narrowly scoped because these files have broad call surfaces.

## Verification

- Do not run automated tests under the current repository-wide user preference.

## Child DOX Index

- [`WebViewToo-main/AGENTS.md`](WebViewToo-main/AGENTS.md): bundled third-party WebView library and examples.
