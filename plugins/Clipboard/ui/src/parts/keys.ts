// The keys of the panel. Most keys work while the search box has focus.
import type { ClipboardModel } from "../model/clipboard.svelte";

export interface KeyTargets { focusSearch(): void; openMenu?(): void }

/** Returns true when the key was used. */
export function handleClipKey(model: ClipboardModel, event: KeyboardEvent, targets: KeyTargets): boolean {
  const ctrl = event.ctrlKey || event.metaKey;
  const inSearch = event.target instanceof HTMLInputElement;
  const searchEmpty = !model.query;
  const id = model.selected?.id;
  // Left and Right stay with the search text.
  if (event.key === "ArrowUp" || event.key === "ArrowDown") { model.move(event.key === "ArrowDown" ? 1 : -1); return true; }
  if (event.key === "PageDown" || event.key === "PageUp") { model.move(event.key === "PageDown" ? 5 : -5); return true; }
  if ((event.key === "Home" || event.key === "End") && (!inSearch || searchEmpty)) { model.moveToEdge(event.key === "End"); return true; }
  if (event.key === "Enter") { model.paste(id); return true; }
  if (ctrl && /^[1-9]$/.test(event.key)) { model.pasteNumber(Number(event.key)); return true; }
  if (event.key === " " && (!inSearch || searchEmpty)) { model.previewOpen = !model.previewOpen; return true; }
  if (event.key === "Escape") {
    if (model.previewOpen) model.previewOpen = false;
    else if (model.query) model.setQuery("");
    else model.close();
    return true;
  }
  if (event.key === "Delete" && id && (!inSearch || searchEmpty)) { model.remove(id); return true; }
  if (ctrl && event.key.toLowerCase() === "d" && id) { model.toggleFavorite(id); return true; }
  if (ctrl && event.key.toLowerCase() === "t" && id) { model.togglePinned(id); return true; }
  if (ctrl && event.key.toLowerCase() === "p") { model.toggleKeepOpen(); return true; }
  if (ctrl && event.key.toLowerCase() === "f") { targets.focusSearch(); return true; }
  if (ctrl && event.key.toLowerCase() === "c" && id && (!inSearch || !window.getSelection()?.toString())) { model.copy(id); return true; }
  if ((event.key === "ContextMenu" || (event.shiftKey && event.key === "F10")) && targets.openMenu) { targets.openMenu(); return true; }
  return false;
}
