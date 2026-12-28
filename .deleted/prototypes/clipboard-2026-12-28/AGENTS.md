# Clipboard manager UI prototype

## Purpose

- A browser-only prototype of the Haribol clipboard history window, with four layout variants to choose from. It uses the KoMandir controls from `vendor/shared` (karatala-ts). It does not read the real clipboard and does not talk to AHK.
- Ideas come from EcoPaste (https://github.com/ayangweb/EcoPaste, Apache-2.0) and Rememory (https://github.com/hpavlo/Rememory). Only ideas are taken. No code, text or images are copied from them.
- When a variant is chosen, the real UI moves to a Clipboard plugin (for example `plugins/Clipboard/ui/`), with a host bridge like `ui/src/host/`. This folder then moves to `.deleted/`.

## Ownership

- `src/model/` owns the entry types (`types.ts`), example data (`fixtures.ts`), pure text helpers (`text.ts`: time labels, search, "Paste as" case changes) and the history model (`clipboard.svelte.ts`: filters, selection, favorites, pins, groups, paste and delete as status messages).
- `src/parts/` owns parts that all variants share: entry body (`ClipContent`), details pane (`ClipDetails`: actions, full entry, edit with F4, note, groups, "Paste as"; used by C and by expanded B), program badge, search box, entry menu (`ClipMenu`), Space preview, keyboard map (`keys.ts`) and MDI icon paths (`icons.ts`).
- `src/variants/` owns the four layouts and their short descriptions (`catalog.ts`):
  - A. Popup (`PopupVariant`): small card list at the mouse or caret; group chips on top (EcoPaste).
  - B. Side panel (`SidebarVariant`): panel with a tab rail, tag chips, hover actions and a selection mode (Rememory). Two icon buttons in the title row (Rachana `UiComboButton`, list menu) choose: open at the right screen edge (full height) or next to the mouse; one pane or two panes. Ctrl+E switches panes too. Two panes show the list and `ClipDetails`. The active rail tab is a filled button.
  - C. Two panes (`CommanderVariant`): KoMandir-like window with collections, compact rows and a detail pane with edit, note, groups and "Paste as".
  - D. Bottom strip (`StripVariant`): wide strip above the taskbar with big cards in one row.
- `src/App.svelte` owns the prototype page: the variant chooser, the mock desktop, "Simulate copy", "Reset examples", the theme switch and the status line.
- The theme comes from `../../ui/src/theme.ts` and its `presets/`. Styles read the shared `--karatala-color-*` tokens (background, surface, text, muted, accent, field, selection, on-selection) and `--theme-workbench-raised` and `--theme-workbench-hover` from that file. `src/styles.css` repeats the document defaults of `ui/src/styles.css`.

## Local Contracts

- Shared behavior for all variants: search has focus when the panel opens; Up and Down select; Enter pastes; Ctrl+1..9 pastes entry 1..9; Space opens the preview; Ctrl+D favorite; Ctrl+T pin entry; Ctrl+P keeps the panel open after paste; Del deletes; the Menu key or a right click opens the entry menu; Esc closes the preview, then clears the search, then closes the panel. Variant D adds Left and Right; variant C and expanded B add F4 (edit); B adds Ctrl+E (one or two panes).
- Pinned entries stay at the top. A repeated copy moves the old entry to the top and counts the copies. "Delete all" keeps favorites and pinned entries.
- Sensitive entries (passwords, tokens) are masked until "Show value" and are not searched.
- The page URL keeps the variant (`?variant=popup|sidebar|commander|strip`). `localStorage` keys keep the theme (`haribol.clipboard.prototype.theme`) and the side panel settings (`haribol.clipboard.prototype.sidebarPlacement`: edge or mouse; `haribol.clipboard.prototype.sidebarExpanded`).
- Use the KoMandir controls and the shared input style of `controls.css`. The only Rachana control is `UiComboButton` from `@karatala/ui-rachana`: `src/main.ts` loads only its CSS files (`combo-button.css`, `combo-list.css`, `menu-list.css`), and `App.svelte` sets `data-appearance="rachana-dark"` on the root, which those rules need. Follow `vendor/shared/docs/UI_GUIDE.md`.
- `vite build` writes `dist/index.html`, `dist/assets/clipboard.js` and `dist/assets/clipboard.css` with relative paths and one classic deferred script, so `dist/index.html` opens from disk. `dist/` and `node_modules/` are not in Git.

## Work Guidance

- Keep host-specific work (clipboard capture, paste into the previous window, program icons, the caret position) out of this folder. It belongs to the future plugin and its OS wrappers.

## Verification

- `bun install`, then `bun run check` must report 0 errors and 0 warnings.
- `bun run build` must finish without errors.
- `bun run dev` serves the page on `127.0.0.1:3230`. Or open `dist/index.html` in a browser. Check each variant, the keys above, the entry menu with "Paste as" and "Groups", Space preview, selection mode in B, both places and both pane modes of B, edit in C and in expanded B, the light theme and "Simulate copy".

## Child DOX Index

- No child DOX files.
