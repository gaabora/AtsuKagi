// The state of the panel: the entries that Haribol! sent, the filters and the selection. Each change of an entry is a message to Haribol!, and the new state comes back.
import { listen, send, type ClipFields, type LastDelete, type SecretRequest } from "../host.ts";
import { changeText, matchesQuery, type TextChange } from "./text.ts";
import type { Clip, ClipGroup, KindFilter, PanelSettings } from "./types.ts";

/** "all", "favorites", "pinned", "secrets" or a group id. */
export type Collection = string;
/** The password dialog: to open a secret, or to set, change or remove the password. */
export type PasswordAsk = { mode: "unlock"; then?: SecretRequest; wrong: boolean; waitMs: number } | { mode: "set"; wrong: boolean };

/** The bar with "Undo" stays this long after a delete. */
const undoBarMs = 8000;
/** The note after a copy stays this long, and longer when the copy did not work. */
export const copiedNoteMs = 1500;
export const copyFailedNoteMs = 5000;
/** What Haribol! answered to the last copy: the check on the Copy button and a short note. */
export type CopyNote = { id: string; ok: boolean; text: string };
const groupColors = ["#c86dd7", "#e8a33d", "#2aabee", "#ef7272", "#5fb878", "#9aa0a6"];

export class ClipboardModel {
  clips = $state<Clip[]>([]);
  groups = $state<ClipGroup[]>([]);
  settings = $state<PanelSettings>({ openAt: "edge", twoPanes: false, paused: false, keepOpen: false, hasPassword: false, unlocked: true, editors: [] });
  query = $state("");
  kind = $state<KindFilter>("all");
  collection = $state<Collection>("all");
  selectedId = $state<string | null>(null);
  /** Selection mode: more than one entry for paste together or delete. */
  marked = $state<Set<string>>(new Set());
  selectionMode = $state(false);
  previewOpen = $state(false);
  /** The texts of secret entries that the user asked to see. They go away when the panel hides. */
  revealed = $state<Map<string, string>>(new Map());
  icons = $state<Map<string, string>>(new Map());
  /** Previews of the pictures by entry id. "" when Haribol! could not read the file. */
  images = $state<Map<string, string>>(new Map());
  private asked = new Set<string>();
  passwordAsk = $state<PasswordAsk | null>(null);
  now = $state(Date.now());
  /** Goes up at each open of the panel, so the view can take the focus. */
  shown = $state(0);
  /** The last delete that Haribol! can take back. Haribol! keeps the deleted entries, not the page. */
  lastDelete = $state<LastDelete>({ number: 0, count: 0 });
  copyNote = $state<CopyNote | null>(null);
  private copyTimer: ReturnType<typeof setTimeout> | undefined;
  /** True for some seconds after a delete: the bar with "Undo" shows. */
  undoOffered = $state(false);
  private undoTimer: ReturnType<typeof setTimeout> | undefined;

  /** Pinned entries first, then by time of the last copy. */
  readonly visible = $derived.by(() => {
    const list = this.clips.filter(clip => this.inCollection(clip, this.collection) && (this.kind === "all" || clip.kind === this.kind) && matchesQuery(clip, this.query));
    return list.sort((first, second) => Number(second.pinned) - Number(first.pinned) || second.copiedAt - first.copiedAt);
  });

  readonly selected = $derived(this.visible.find(clip => clip.id === this.selectedId) ?? this.visible[0] ?? null);

  /** Starts to listen to Haribol! and tells it that the page is ready. */
  connect(): void {
    listen(message => {
      if (message.type === "state") {
        this.clips = message.clips;
        this.groups = message.groups;
        this.settings = message.settings;
        this.offerUndo(message.undo);
        this.now = Date.now();
        if (!message.settings.unlocked) this.hideSecrets();
        if (!this.groups.some(group => group.id === this.collection) && !["all", "favorites", "pinned", "secrets"].includes(this.collection)) this.collection = "all";
      } else if (message.type === "show") {
        this.query = ""; this.kind = "all"; this.collection = "all"; this.selectedId = message.id || null; this.previewOpen = false; this.setSelectionMode(false);
        this.now = Date.now();
        this.shown += 1;
      } else if (message.type === "image") {
        this.images = new Map(this.images).set(message.id, message.url);
      } else if (message.type === "hide") {
        this.hideSecrets();
        clearTimeout(this.copyTimer);
        this.copyNote = null;
        this.passwordAsk = null;
      } else if (message.type === "secret") {
        this.revealed = new Map(this.revealed).set(message.id, message.text);
      } else if (message.type === "locked") {
        this.passwordAsk = { mode: "unlock", then: message.then, wrong: message.wrong, waitMs: message.waitMs };
      } else if (message.type === "passwordResult") {
        this.passwordAsk = message.ok ? null : { mode: "set", wrong: true };
      } else if (message.type === "icon") {
        this.icons = new Map(this.icons).set(message.program, message.url);
      } else if (message.type === "copied") {
        this.showCopyNote({ id: message.id, ok: true, text: "Copied" });
      } else if (message.type === "copyFailed") {
        this.showCopyNote({ id: message.id, ok: false, text: `Not copied: ${message.problem}` });
      }
    });
    send({ type: "ready" });
  }

  /** Forgets the texts and pictures of the secret entries. */
  private hideSecrets(): void {
    if (this.revealed.size) this.revealed = new Map();
    const secretIds = this.clips.filter(clip => clip.sensitive && this.asked.has(clip.id)).map(clip => clip.id);
    if (!secretIds.length) return;
    const images = new Map(this.images);
    for (const id of secretIds) { images.delete(id); this.asked.delete(id); }
    this.images = images;
  }

  /** Asks for the preview of a picture, once for each entry. */
  loadImage(id: string): void {
    if (this.asked.has(id)) return;
    this.asked.add(id);
    send({ type: "image", id });
  }

  openImage(id: string, editor: number): void {
    send({ type: "open", id, editor });
  }

  /** Opens the picture in the screenshot editor of Haribol!, a window of its own. */
  editImage(id: string): void {
    send({ type: "edit", id });
  }

  saveImageAs(id: string): void {
    send({ type: "saveAs", id });
  }

  private inCollection(clip: Clip, collection: Collection): boolean {
    if (collection === "all") return true;
    if (collection === "favorites") return clip.favorite;
    if (collection === "pinned") return clip.pinned;
    if (collection === "secrets") return clip.sensitive;
    return clip.groups.includes(collection);
  }

  group(id: string): ClipGroup | undefined {
    return this.groups.find(group => group.id === id);
  }

  /** The text of the entry, also of a secret one that the user asked to see. */
  textOf(clip: Clip): string {
    return clip.sensitive ? this.revealed.get(clip.id) ?? "" : clip.text;
  }

  isHidden(clip: Clip): boolean {
    return clip.sensitive && !this.revealed.has(clip.id);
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

  /** Paste goes to the window that was active before the panel opened. In selection mode the marked texts go together, one per line; secret entries are left out. */
  paste(id = this.selected?.id, change: TextChange = "plain"): void {
    if (this.selectionMode && this.marked.size) {
      const clips = this.visible.filter(clip => this.marked.has(clip.id) && !clip.sensitive && clip.kind !== "image");
      if (!clips.length) return;
      send({ type: "paste", id: clips[0].id, text: clips.map(clip => clip.text).join("\n") });
      this.setSelectionMode(false);
      return;
    }
    const clip = this.find(id);
    if (!clip) return;
    const changed = change === "plain" || clip.sensitive || clip.kind === "file" || clip.kind === "image" ? "" : changeText(clip.text, change);
    send(changed && changed !== clip.text ? { type: "paste", id: clip.id, text: changed } : { type: "paste", id: clip.id });
  }

  pasteNumber(number: number): void {
    const clip = this.visible[number - 1];
    if (clip) { this.selectedId = clip.id; this.paste(clip.id); }
  }

  copy(id: string): void {
    send({ type: "copy", id });
  }

  /** True for some time after Haribol! put this entry on the clipboard. */
  isCopied(id: string): boolean {
    return !!this.copyNote?.ok && this.copyNote.id === id;
  }

  private showCopyNote(note: CopyNote): void {
    clearTimeout(this.copyTimer);
    this.copyNote = note;
    this.copyTimer = setTimeout(() => this.copyNote = null, note.ok ? copiedNoteMs : copyFailedNoteMs);
  }

  private update(id: string, fields: ClipFields): void {
    send({ type: "update", id, fields });
  }

  toggleFavorite(id: string): void {
    const clip = this.find(id);
    if (clip) this.update(id, { favorite: !clip.favorite });
  }

  togglePinned(id: string): void {
    const clip = this.find(id);
    if (clip) this.update(id, { pinned: !clip.pinned });
  }

  toggleGroup(id: string, groupId: string): void {
    const clip = this.find(id);
    if (clip) this.update(id, { groups: clip.groups.includes(groupId) ? clip.groups.filter(entry => entry !== groupId) : [...clip.groups, groupId] });
  }

  /** Moves the entry to the encrypted file, or back. */
  toggleSecret(id: string): void {
    const clip = this.find(id);
    if (clip) this.update(id, { secret: !clip.sensitive });
  }

  setNote(id: string, note: string): void {
    this.update(id, { note: note.trim() });
  }

  setText(id: string, text: string): void {
    if (this.revealed.has(id)) this.revealed = new Map(this.revealed).set(id, text);
    this.update(id, { text });
  }

  addGroup(name: string): void {
    const trimmed = name.trim();
    if (!trimmed) return;
    const group = { id: `group-${Date.now().toString(36)}`, name: trimmed, color: groupColors[this.groups.length % groupColors.length] };
    send({ type: "groups", groups: [...this.groups, group] });
  }

  /** The entries stay; they only lose this group. */
  removeGroup(id: string): void {
    send({ type: "groups", groups: this.groups.filter(group => group.id !== id) });
    if (this.collection === id) this.setCollection("all");
  }

  /** Shows the bar with "Undo" for a new delete, and hides it when that delete is gone. */
  private offerUndo(next: LastDelete): void {
    const isNew = next.count > 0 && next.number !== this.lastDelete.number;
    this.lastDelete = next;
    if (!isNew && next.count > 0) return;
    clearTimeout(this.undoTimer);
    this.undoOffered = isNew;
    if (isNew) this.undoTimer = setTimeout(() => this.undoOffered = false, undoBarMs);
  }

  /** Asks Haribol! to bring the entries of the last delete back. Ctrl+Z works also after the bar is gone, while Haribol! keeps them. */
  undoDelete(): void {
    if (this.lastDelete.count) send({ type: "undo" });
  }

  remove(id: string): void {
    const ids = this.selectionMode && this.marked.size ? [...this.marked] : [id];
    const list = this.visible.filter(clip => !ids.includes(clip.id) || clip.id === id);
    const idx = list.findIndex(clip => clip.id === id);
    this.selectedId = (list[idx + 1] ?? list[idx - 1])?.id ?? null;
    this.marked = new Set();
    send({ type: "remove", ids });
  }

  /** Shows the text of a secret entry, or hides it again. */
  toggleRevealed(id: string): void {
    if (this.revealed.has(id)) { const next = new Map(this.revealed); next.delete(id); this.revealed = next; }
    else send({ type: "reveal", id });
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
    this.selectedId = null;
    send({ type: "clear" });
  }

  togglePaused(): void {
    send({ type: "setting", key: "Paused", value: !this.settings.paused });
  }

  setOpenAt(value: "edge" | "mouse"): void {
    send({ type: "setting", key: "OpenAt", value });
  }

  setTwoPanes(value: boolean): void {
    send({ type: "setting", key: "TwoPanes", value });
  }

  toggleKeepOpen(): void {
    this.settings.keepOpen = !this.settings.keepOpen;
    send({ type: "keepOpen", value: this.settings.keepOpen });
  }

  openSettings(): void {
    send({ type: "settings" });
  }

  close(): void {
    send({ type: "close" });
  }

  /** The answer of the password dialog in mode "unlock". */
  unlock(password: string): void {
    const then = this.passwordAsk?.mode === "unlock" ? this.passwordAsk.then : undefined;
    this.passwordAsk = null;
    send({ type: "unlock", password, then });
  }

  lock(): void {
    this.hideSecrets();
    send({ type: "lock" });
  }

  askNewPassword(): void {
    this.passwordAsk = { mode: "set", wrong: false };
  }

  /** The answer of the password dialog in mode "set". An empty next password removes the password. */
  setPassword(current: string, next: string): void {
    send({ type: "password", current, next });
  }
}
