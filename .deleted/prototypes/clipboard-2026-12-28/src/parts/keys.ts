// Keyboard map shared by all variants. Most keys work while the search box has focus, as in EcoPaste.
import type { ClipboardModel } from "../model/clipboard.svelte";

export interface KeyTargets { focusSearch(): void; openMenu?(): void }

/** Returns true when the key was used. `horizontal` adds Left and Right for the strip variant. */
export function handleClipKey(model: ClipboardModel, event: KeyboardEvent, targets: KeyTargets, horizontal = false): boolean {
  const ctrl = event.ctrlKey || event.metaKey;
  const inSearch = event.target instanceof HTMLInputElement;
  const searchEmpty = !model.query;
  const id = model.selected?.id;
  // The strip also takes Left and Right. In a list, Left and Right stay with the search text.
  const back = horizontal ? ["ArrowLeft", "ArrowUp"] : ["ArrowUp"];
  const next = horizontal ? ["ArrowRight", "ArrowDown"] : ["ArrowDown"];
  if (back.includes(event.key) || next.includes(event.key)) { model.move(next.includes(event.key) ? 1 : -1); return true; }
  if (event.key === "PageDown" || event.key === "PageUp") { model.move(event.key === "PageDown" ? 5 : -5); return true; }
  if ((event.key === "Home" || event.key === "End") && (!inSearch || searchEmpty)) { model.moveToEdge(event.key === "End"); return true; }
  if (event.key === "Enter") { model.paste(id); return true; }
  if (ctrl && /^[1-9]$/.test(event.key)) { model.pasteNumber(Number(event.key)); return true; }
  if (event.key === " " && (!inSearch || searchEmpty)) { model.previewOpen = !model.previewOpen; return true; }
  if (event.key === "Escape") {
    if (model.previewOpen) model.previewOpen = false;
    else if (model.query) model.setQuery("");
    else model.status = "Esc closes the panel.";
    return true;
  }
  if (event.key === "Delete" && id && (!inSearch || searchEmpty)) { model.remove(id); return true; }
  if (ctrl && event.key.toLowerCase() === "d" && id) { model.toggleFavorite(id); return true; }
  if (ctrl && event.key.toLowerCase() === "t" && id) { model.togglePinned(id); return true; }
  if (ctrl && event.key.toLowerCase() === "p") { model.windowPinned = !model.windowPinned; model.status = model.windowPinned ? "The panel stays open after paste." : "The panel closes after paste."; return true; }
  if (ctrl && event.key.toLowerCase() === "f") { targets.focusSearch(); return true; }
  if (ctrl && event.key.toLowerCase() === "c" && id && (!inSearch || !window.getSelection()?.toString())) { model.copy(id); return true; }
  if ((event.key === "ContextMenu" || (event.shiftKey && event.key === "F10")) && targets.openMenu) { targets.openMenu(); return true; }
  return false;
}

export const shortcutList: { keys: string; action: string }[] = [
  { keys: "↑ ↓", action: "Select" },
  { keys: "Enter", action: "Paste" },
  { keys: "Ctrl+1..9", action: "Paste entry 1..9" },
  { keys: "Space", action: "Preview" },
  { keys: "Ctrl+D", action: "Favorite" },
  { keys: "Ctrl+T", action: "Pin entry" },
  { keys: "Ctrl+P", action: "Keep panel open" },
  { keys: "Del", action: "Delete" },
  { keys: "Menu", action: "Entry menu" },
  { keys: "Esc", action: "Close preview, clear search, close" },
];
