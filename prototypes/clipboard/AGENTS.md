# Clipboard manager UI prototype

## Purpose

- A browser-only prototype of the Haribol clipboard history window, with four layout variants to choose from. It uses the KoMandir controls from `vendor/shared` (karatala-ts). It does not read the real clipboard and does not talk to AHK.
- Ideas come from EcoPaste (https://github.com/ayangweb/EcoPaste, Apache-2.0) and Rememory (https://github.com/hpavlo/Rememory). Only ideas are taken. No code, text or images are copied from them.
- When a variant is chosen, the real UI moves to a Clipboard plugin (for example `plugins/Clipboard/ui/`), with a host bridge like `ui/src/host/`. This folder then moves to `.deleted/`.

## Ownership

- `src/model/` owns the entry types (`types.ts`), example data (`fixtures.ts`), pure text helpers (`text.ts`: time labels, search, "Paste as" case changes) and the history model (`clipboard.svelte.ts`: filters, selection, favorites, pins, groups, paste and delete as status messages).
- `src/parts/` owns parts that all variants share: entry body (`ClipContent`), program badge, search box, entry menu (`ClipMenu`), Space preview, keyboard map (`keys.ts`) and MDI icon paths (`icons.ts`).
- `src/variants/` owns the four layouts and their short descriptions (`catalog.ts`):
  - A. Popup (`PopupVariant`): small card list at the mouse or caret; group chips on top (EcoPaste).
  - B. Side panel (`SidebarVariant`): full-height panel at the right edge with a tab rail, tag chips, hover actions and a selection mode (Rememory).
  - C. Two panes (`CommanderVariant`): KoMandir-like window with collections, compact rows and a detail pane with edit, note, groups and "Paste as".
  - D. Bottom strip (`StripVariant`): wide strip above the taskbar with big cards in one row.
- `src/App.svelte` owns the prototype page: the variant chooser, the mock desktop, "Simulate copy", "Reset examples", the theme switch and the status line.
- The theme comes from `../../ui/src/theme.ts` (KoMandir Commander and KoMandir Light). `src/styles.css` repeats the document defaults of `ui/src/styles.css`.

## Local Contracts

- Shared behavior for all variants: search has focus when the panel opens; Up and Down select; Enter pastes; Ctrl+1..9 pastes entry 1..9; Space opens the preview; Ctrl+D favorite; Ctrl+T pin entry; Ctrl+P keeps the panel open after paste; Del deletes; the Menu key or a right click opens the entry menu; Esc closes the preview, then clears the search, then closes the panel. Variant D adds Left and Right; variant C adds F4 (edit).
- Pinned entries stay at the top. A repeated copy moves the old entry to the top and counts the copies. "Delete all" keeps favorites and pinned entries.
- Sensitive entries (passwords, tokens) are masked until "Show value" and are not searched.
- The page URL keeps the variant (`?variant=popup|sidebar|commander|strip`). `localStorage` key `haribol.clipboard.prototype.theme` keeps the theme.
- Use the KoMandir controls and the shared input style of `controls.css`. Follow `vendor/shared/docs/UI_GUIDE.md`.
- `vite build` writes `dist/index.html`, `dist/assets/clipboard.js` and `dist/assets/clipboard.css` with relative paths and one classic deferred script, so `dist/index.html` opens from disk. `dist/` and `node_modules/` are not in Git.

## Work Guidance

- Keep host-specific work (clipboard capture, paste into the previous window, program icons, the caret position) out of this folder. It belongs to the future plugin and its OS wrappers.

## Verification

- `bun install`, then `bun run check` must report 0 errors and 0 warnings.
- `bun run build` must finish without errors.
- `bun run dev` serves the page on `127.0.0.1:3230`. Or open `dist/index.html` in a browser. Check each variant, the keys above, the entry menu with "Paste as" and "Groups", Space preview, selection mode in B, edit in C, the light theme and "Simulate copy".

## Child DOX Index

- No child DOX files.
