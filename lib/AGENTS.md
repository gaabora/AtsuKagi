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
- `WindowEdgeSnap.ahk` chooses the nearest guide on one axis in visible-frame coordinates, without OS calls. Break ties with the screen guide first, then the lower guide position, then the leading window edge.
- `Notify.Show` supports configurable content padding, maximum width, rounded radius, and rounded-card borders; rounded regions target HWNDs directly, and borderless cards must not apply the DWM frame shadow.

## Work Guidance

- Match existing library APIs and keep changes narrowly scoped because these files have broad call surfaces.

## Verification

- Do not run automated tests under the current repository-wide user preference.

## Child DOX Index

- [`WebViewToo-main/AGENTS.md`](WebViewToo-main/AGENTS.md): bundled third-party WebView library and examples.
