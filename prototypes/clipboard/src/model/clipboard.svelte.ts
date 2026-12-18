// The clipboard history model of the prototype. It keeps the entries, the filters and the selection.
// In the app, the host bridge will give the entries and do paste, copy and delete; here every action only writes a status line.
import { exampleClips, exampleGroups, simulatedCopies } from "./fixtures";
import { changeText, firstLine, matchesQuery, type TextChange } from "./text";
import type { Clip, ClipGroup, KindFilter } from "./types";

/** "all", "favorites", "pinned" or a group id. */
export type Collection = string;

export class ClipboardModel {
  clips = $state<Clip[]>(exampleClips());
  groups = $state<ClipGroup[]>(structuredClone(exampleGroups));
  query = $state("");
  kind = $state<KindFilter>("all");
  collection = $state<Collection>("all");
  selectedId = $state<string | null>(null);
  /** Rememory selection mode: more than one entry for paste together or delete. */
  marked = $state<Set<string>>(new Set());
  selectionMode = $state(false);
  previewOpen = $state(false);
  windowPinned = $state(false);
  paused = $state(false);
  revealed = $state<Set<string>>(new Set());
  status = $state("Ready. Try the arrow keys, Enter, Ctrl+1..9, Space and the right mouse button.");
  now = $state(Date.now());
  private simulated = 0;

  /** Pinned entries first, then by time of the last copy. */
  readonly visible = $derived.by(() => {
    const list = this.clips.filter(clip => this.inCollection(clip, this.collection) && (this.kind === "all" || clip.kind === this.kind) && matchesQuery(clip, this.query));
    return list.sort((first, second) => Number(second.pinned) - Number(first.pinned) || second.copiedAt - first.copiedAt);
  });

  readonly selected = $derived(this.visible.find(clip => clip.id === this.selectedId) ?? this.visible[0] ?? null);

  private inCollection(clip: Clip, collection: Collection): boolean {
    if (collection === "all") return true;
    if (collection === "favorites") return clip.favorite;
    if (collection === "pinned") return clip.pinned;
    return clip.groups.includes(collection);
  }

  countIn(collection: Collection): number {
    return this.clips.filter(clip => this.inCollection(clip, collection)).length;
  }

  group(id: string): ClipGroup | undefined {
    return this.groups.find(group => group.id === id);
  }

  select(id: string): void {
    this.selectedId = id;
  }

  move(delta: number): void {
    const list = this.visible;
    if (!list.length) return;
    const idx = Math.max(0, list.findIndex(clip => clip.id === this.selected?.id));
    this.selectedId = list[Math.min(list.length - 1, Math.max(0, idx + delta))].id;
  }

  moveToEdge(last: boolean): void {
    const list = this.visible;
    if (list.length) this.selectedId = list[last ? list.length - 1 : 0].id;
  }

  setQuery(text: string): void {
    this.query = text;
    this.selectedId = null;
  }

  setKind(kind: KindFilter): void {
    this.kind = kind;
    this.selectedId = null;
  }

  setCollection(collection: Collection): void {
    this.collection = collection;
    this.selectedId = null;
  }

  private find(id: string | undefined): Clip | undefined {
    return id ? this.clips.find(clip => clip.id === id) : undefined;
  }

  /** Paste goes to the window that was active before the panel opened. A pasted entry moves to the top. */
  paste(id = this.selected?.id, change: TextChange = "plain"): void {
    const ids = this.selectionMode && this.marked.size ? [...this.marked] : id ? [id] : [];
    const clips = ids.map(entry => this.find(entry)).filter((clip): clip is Clip => !!clip);
    if (!clips.length) return;
    const text = clips.length > 1 ? `${clips.length} entries, joined with new lines` : clips[0].kind === "image" || clips[0].kind === "file" ? firstLine(clips[0]) : changeText(clips[0].text, change);
    for (const clip of clips) { clip.copiedAt = Date.now(); clip.copyCount += 1; }
    this.now = Date.now();
    const shown = clips.length === 1 && clips[0].sensitive ? "(hidden value)" : `"${text.length > 60 ? text.slice(0, 60) + "…" : text}"`;
    this.status = `Paste${change === "plain" ? "" : ` as ${change}`} into the previous window: ${shown}${this.windowPinned ? "" : ". The panel closes."}`;
    this.marked = new Set();
  }

  pasteNumber(number: number): void {
    const clip = this.visible[number - 1];
    if (clip) { this.selectedId = clip.id; this.paste(clip.id); }
  }

  copy(id: string): void {
    const clip = this.find(id);
    if (clip) this.status = `Copied to the clipboard: ${clip.sensitive ? "(hidden value)" : firstLine(clip).slice(0, 60)}`;
  }

  toggleFavorite(id: string): void {
    const clip = this.find(id);
    if (!clip) return;
    clip.favorite = !clip.favorite;
    this.status = clip.favorite ? "Added to Favorites. Cleanup does not remove favorites." : "Removed from Favorites.";
  }

  togglePinned(id: string): void {
    const clip = this.find(id);
    if (!clip) return;
    clip.pinned = !clip.pinned;
    this.status = clip.pinned ? "Pinned to the top of the list." : "Unpinned.";
  }

  toggleGroup(id: string, groupId: string): void {
    const clip = this.find(id);
    if (!clip) return;
    clip.groups = clip.groups.includes(groupId) ? clip.groups.filter(entry => entry !== groupId) : [...clip.groups, groupId];
  }

  addGroup(name: string): void {
    const colors = ["#c86dd7", "#e8a33d", "#2aabee", "#ef7272", "#9aa0a6"];
    const id = `group-${Date.now()}`;
    this.groups = [...this.groups, { id, name, color: colors[this.groups.length % colors.length] }];
    this.status = `Group "${name}" added.`;
  }

  remove(id: string): void {
    const ids = this.selectionMode && this.marked.size ? this.marked : new Set([id]);
    const list = this.visible;
    const idx = list.findIndex(clip => clip.id === id);
    this.clips = this.clips.filter(clip => !ids.has(clip.id));
    this.marked = new Set();
    const next = this.visible[Math.min(idx, this.visible.length - 1)];
    this.selectedId = next?.id ?? null;
    this.status = ids.size > 1 ? `${ids.size} entries deleted.` : "Entry deleted.";
  }

  setNote(id: string, note: string): void {
    const clip = this.find(id);
    if (clip) clip.note = note.trim() || undefined;
  }

  setText(id: string, text: string): void {
    const clip = this.find(id);
    if (clip) clip.text = text;
  }

  toggleRevealed(id: string): void {
    const next = new Set(this.revealed);
    if (next.has(id)) next.delete(id); else next.add(id);
    this.revealed = next;
  }

  toggleMarked(id: string): void {
    const next = new Set(this.marked);
    if (next.has(id)) next.delete(id); else next.add(id);
    this.marked = next;
  }

  setSelectionMode(on: boolean): void {
    this.selectionMode = on;
    this.marked = new Set();
  }

  clearUnprotected(): void {
    const before = this.clips.length;
    this.clips = this.clips.filter(clip => clip.favorite || clip.pinned);
    this.selectedId = null;
    this.status = `${before - this.clips.length} entries deleted. Favorites and pinned entries stay.`;
  }

  togglePaused(): void {
    this.paused = !this.paused;
    this.status = this.paused ? "Capture is paused. New copies are not saved." : "Capture is on.";
  }

  /** Plays the part of the host: a new copy comes in. A copy of known text moves the old entry to the top. */
  simulateCopy(): void {
    if (this.paused) { this.status = "Capture is paused, so the copy was not saved."; return; }
    const sample = simulatedCopies[this.simulated++ % simulatedCopies.length];
    const known = this.clips.find(clip => clip.text === sample.text);
    this.now = Date.now();
    if (known) { known.copiedAt = this.now; known.copyCount += 1; this.status = "Copied again: the entry moved to the top."; return; }
    this.clips = [{ id: `clip-new-${this.simulated}-${this.now}`, copiedAt: this.now, copyCount: 1, favorite: false, pinned: false, groups: [], ...sample }, ...this.clips];
    this.status = `New entry from ${sample.source.name}.`;
  }
}
